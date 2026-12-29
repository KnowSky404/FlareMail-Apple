#if FLAREMAIL_REAL_V2
import Foundation
import Testing
@testable import FlareMailCore

// All session exchanges are injected synthetic actors, not URLSession or
// real mail. The final actual URLSession boundary's pure inspector is tested
// separately below with exact request descriptors and synthetic headers.
private let origin = try! SelfHostedOrigin("https://lineage-session.invalid:9443")
private let owner = "synthetic-owner"
private let draftID = "12345678-1234-4abc-8def-123456789abc"
private let revision = String(repeating:"a",count:64)
private let proof = CreateProof(operation:"1700000000.12345678-1234-4abc-8def-123456789abc",hash:String(repeating:"b",count:64))

private func draft(revision: String = revision) -> Composition.Selection {
    let identity = Composition.Identity(addressId:"address",domainId:"domain",name:"Owner",email:"owner@example.test",canSend:true,canReceive:true)
    return .init(version:1,target:.init(entityKind:"draft",id:draftID,folder:"drafts",addressId:"address",domainId:"domain"),ownerUserId:owner,
        revision:revision,archivedAt:nil,updatedAt:"2026-12-29T00:00:00.000Z",bodyRevision:nil,attachmentRevision:0,
        subject:"Synthetic",body:"Synthetic only",options:[identity],from:identity,to:[],cc:[],replyTo:[],hasBcc:true,attachments:[])
}
private func bytes(_ row: [String:Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject:row,options:[.sortedKeys,.withoutEscapingSlashes])
}
private func response(_ row: [String:Any],status: Int = 200) throws -> PREPasswordSession.Reply {
    .init(status:status,body:try bytes(["ok":true,"requestId":"fixture","data":row]))
}
private actor LineageRecorder {
    enum Behavior: Sendable { case healthy, unknown, inactive, status(Int), oversize, lost, foreign }
    let behavior: Behavior
    var signedIn = false
    var calls: [DraftLineageSessionTransport.Scope] = []
    var unexpected = 0
    let waiting: AsyncStream<Void>.Continuation?
    let release: AsyncStream<Void>?
    init(_ behavior: Behavior = .healthy, waiting: AsyncStream<Void>.Continuation? = nil, release: AsyncStream<Void>? = nil) {
        self.behavior = behavior; self.waiting = waiting; self.release = release
    }
    func callsCount() -> Int { calls.count }
    func unexpectedCount() -> Int { unexpected }
    func observed() -> [DraftLineageSessionTransport.Scope] { calls }
    func exchange(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        if request.url?.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return try response(["authenticated":signedIn,"authMode":"local","authConfigured":true])
        }
        guard let scope = try? DraftLineageSessionTransport.inspect(request,origin:origin) else {
            unexpected += 1; throw PREPasswordSession.Failure.denied
        }
        calls.append(scope)
        waiting?.yield()
        if let release { for await _ in release { break } }
        switch behavior {
        case .status(let status): return .init(status:status,body:Data("synthetic untrusted response text".utf8))
        case .oversize: return .init(status:200,body:Data(repeating:32,count:8193))
        case .lost: throw URLError(.networkConnectionLost)
        default: break
        }
        var row: [String:Any]
        switch scope {
        case .classification(let askedOwner,let target,let askedRevision):
            row = ["version":1,"action":"draft-lineage","ownerUserId":askedOwner,"target":target.fields,"revision":askedRevision,"kind":"forward"]
            if case .unknown = behavior { row["kind"] = "unknown" }
        case .recovery(let pin):
            row = ["version":1,"action":"draft-lineage-create","outcome":"committed","ownerUserId":owner,"id":draftID,
                   "operationId":pin.operation,"requestSha256":pin.hash,"kind":"replyAll","draftAvailability":"active"]
            if case .inactive = behavior { row["draftAvailability"] = "not-active" }
        }
        if case .foreign = behavior { row["ownerUserId"] = "foreign-owner" }
        return try response(row)
    }
}
private func signed(_ recorder: LineageRecorder) async throws -> PREPasswordSession {
    let session = try PREPasswordSession(origin:origin.url) { try await recorder.exchange($0) }
    try await session.signIn(username:"fixture",password:"synthetic-only")
    return session
}

@Test func draftLineageSessionExactRequestAndBoundedResponse() throws {
    let gen = UUID(), selection = draft()
    let q = try DraftLineageQuery(origin:origin,owner:owner,generation:gen,selection:selection)
    let recovery = try DraftCreationRecoveryQuery(origin:origin,owner:owner,generation:gen,proof:proof)
    let post = try q.request(), get = try recovery.request()
    #expect(try DraftLineageSessionTransport.inspect(post,origin:origin) == .classification(owner:owner,target:selection.target,revision:revision))
    #expect(try DraftLineageSessionTransport.inspect(get,origin:origin) == .recovery(proof))
    #expect(!DraftLineageSessionTransport.handlesPath(RealSendWire.path))
    #expect(throws:(any Error).self) { try RealSendTransport.inspect(post,origin:origin) }
    #expect(throws:(any Error).self) { try RealSendTransport.inspect(get,origin:origin) }
    let postEdits: [(inout URLRequest)->Void] = [
        { $0.setValue("evil",forHTTPHeaderField:"Idempotency-Key") }, { $0.setValue("gzip",forHTTPHeaderField:"Content-Encoding") },
        { $0.setValue("secrets",forHTTPHeaderField:"Authorization") }, { $0.setValue("cookie",forHTTPHeaderField:"Cookie") },
        { $0.setValue("wrong",forHTTPHeaderField:"Origin") }, { $0.setValue("text/plain",forHTTPHeaderField:"Content-Type") },
        { $0.setValue(nil,forHTTPHeaderField:"Cache-Control") }, { $0.httpMethod = "GET" }, { $0.httpBody = nil },
        { $0.httpBody = Data(repeating:32,count:8193) }, { $0.httpBody = Data([0xef,0xbb,0xbf])+($0.httpBody ?? Data()) },
        { $0.url = URL(string:"https://lineage-session.invalid:9443/api/workspace/composition/v2/draft-lineage?x=1")! },
        { $0.url = URL(string:"https://lineage-session.invalid:9443/api/workspace/composition/v2/%64raft-lineage")! },
        { $0.url = URL(string:"https://other.invalid/api/workspace/composition/v2/draft-lineage")! },
        { $0.setValue(proof.hash,forHTTPHeaderField:"X-Composition-Request-SHA256") }, { $0.cachePolicy = .returnCacheDataElseLoad }]
    for edit in postEdits {
        var request = post; edit(&request)
        #expect(throws:(any Error).self) { try DraftLineageSessionTransport.inspect(request,origin:origin) }
    }
    var raw = try strictWireObject(#require(post.httpBody),limit:8192)
    raw["kind"] = "manual"
    var invalid = post; invalid.httpBody = try bytes(raw)
    #expect(throws:(any Error).self) { try DraftLineageSessionTransport.inspect(invalid,origin:origin) }
    let duplicate = String(decoding:try #require(post.httpBody),as:UTF8.self).replacingOccurrences(of:#""ownerUserId":"synthetic-owner""#,with:#""ownerUserId":"other","ownerUserId":"synthetic-owner""#)
    invalid.httpBody = Data(duplicate.utf8)
    #expect(throws:(any Error).self) { try DraftLineageSessionTransport.inspect(invalid,origin:origin) }
    let getEdits: [(inout URLRequest)->Void] = [
        { $0.httpBody = Data([1]) }, { $0.httpMethod = "POST" }, { $0.setValue("create",forHTTPHeaderField:"Idempotency-Key") },
        { $0.setValue(nil,forHTTPHeaderField:"X-Composition-Operation-Id") }, { $0.setValue("wrong",forHTTPHeaderField:"X-Composition-Request-SHA256") },
        { $0.setValue("9999999999.12345678-1234-4abc-8def-123456789abc",forHTTPHeaderField:"X-Composition-Operation-Id") },
        { $0.setValue(origin.url.absoluteString,forHTTPHeaderField:"Origin") },
        { $0.url = URL(string:"https://lineage-session.invalid:9443/api/workspace/composition/v2/create/operation?draft=abc")! },
        { $0.url = URL(string:"https://lineage-session.invalid:9443/api/workspace/composition/v1/create")! }]
    for edit in getEdits {
        var request = get; edit(&request)
        #expect(throws:(any Error).self) { try DraftLineageSessionTransport.inspect(request,origin:origin) }
    }
    let url = try #require(post.url)
    let headers = ["Content-Type":"application/json","Cache-Control":"private, no-store","Content-Length":"8192"]
    let good = try #require(HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:headers))
    try RealSendTransport.validateSuccess(good,request:post,limit:DraftLineageSessionTransport.limit)
    for changed in [headers.merging(["Cache-Control":"public, no-store"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Cache-Control":"private"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Content-Length":"8193"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Content-Type":"text/html"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Content-Range":"bytes 0-1/2"],uniquingKeysWith:{_,b in b})] {
        let bad = try #require(HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:changed))
        #expect(throws:(any Error).self) { try RealSendTransport.validateSuccess(bad,request:post,limit:DraftLineageSessionTransport.limit) }
    }
    let redirect = try #require(HTTPURLResponse(url:url,statusCode:302,httpVersion:"HTTP/1.1",headerFields:headers))
    #expect(throws:(any Error).self) { try RealSendTransport.validateSuccess(redirect,request:post,limit:DraftLineageSessionTransport.limit) }
}

@Test func draftLineageSessionExplicitCurrentReadAndDurableRecovery() async throws {
    let recorder = LineageRecorder(), session = try await signed(recorder)
    let epoch = try await session.realSendSessionEpoch(), selection = draft()
    let query = try DraftLineageQuery(origin:origin,owner:owner,generation:epoch,selection:selection)
    let result = try await session.readDraftLineage(query,currentSelection:selection,owner:owner)
    #expect(result.kind == .forward && result.allowsRealReview(origin:origin,owner:owner,generation:epoch,selection:selection))
    #expect(!result.allowsRealReview(origin:origin,owner:owner,generation:epoch,selection:draft(revision:proof.hash)))
    let recovery = try DraftCreationRecoveryQuery(origin:origin,owner:owner,generation:epoch,proof:proof)
    #expect(!proof.current)
    let recovered = try await session.readDraftCreationRecovery(recovery,currentProof:proof,owner:owner)
    #expect(recovered.kind == .replyAll && recovered.activeDraftID(origin:origin,owner:owner,generation:epoch,proof:proof) == draftID)
    #expect(await recorder.observed() == [.classification(owner:owner,target:selection.target,revision:revision),.recovery(proof)])
    try await session.signOut()
    let fresh = try await signed(recorder), freshEpoch = try await fresh.realSendSessionEpoch()
    await #expect(throws:(any Error).self) { try await fresh.readDraftLineage(query,currentSelection:selection,owner:owner) }
    await #expect(throws:(any Error).self) { try await fresh.readDraftCreationRecovery(recovery,currentProof:proof,owner:owner) }
    let freshQuery = try DraftCreationRecoveryQuery(origin:origin,owner:owner,generation:freshEpoch,proof:proof)
    let again = try await fresh.readDraftCreationRecovery(freshQuery,currentProof:proof,owner:owner)
    #expect(again.id == draftID)
    #expect(await recorder.callsCount() == 3)
    #expect(await recorder.unexpectedCount() == 0)
}

@Test func draftLineageSessionRejectsWrongContextBeforeAnyExchange() async throws {
    let recorder = LineageRecorder(), session = try await signed(recorder), epoch = try await session.realSendSessionEpoch()
    let selection = draft(), otherOrigin = try SelfHostedOrigin("https://different.invalid")
    let query = try DraftLineageQuery(origin:origin,owner:owner,generation:epoch,selection:selection)
    let wrongOrigin = try DraftLineageQuery(origin:otherOrigin,owner:owner,generation:epoch,selection:selection)
    let wrongEpoch = try DraftLineageQuery(origin:origin,owner:owner,generation:UUID(),selection:selection)
    await #expect(throws:(any Error).self) { try await session.readDraftLineage(wrongOrigin,currentSelection:selection,owner:owner) }
    await #expect(throws:(any Error).self) { try await session.readDraftLineage(wrongEpoch,currentSelection:selection,owner:owner) }
    await #expect(throws:(any Error).self) { try await session.readDraftLineage(query,currentSelection:selection,owner:"other-owner") }
    await #expect(throws:(any Error).self) { try await session.readDraftLineage(query,currentSelection:draft(revision:proof.hash),owner:owner) }
    let recovery = try DraftCreationRecoveryQuery(origin:origin,owner:owner,generation:epoch,proof:proof)
    await #expect(throws:(any Error).self) { try await session.readDraftCreationRecovery(recovery,currentProof:.init(operation:proof.operation,hash:revision),owner:owner) }
    await #expect(throws:(any Error).self) { try await session.readDraftCreationRecovery(recovery,currentProof:proof,owner:"other-owner") }
    let foreignRecovery = try DraftCreationRecoveryQuery(origin:otherOrigin,owner:owner,generation:epoch,proof:proof)
    await #expect(throws:(any Error).self) { try await session.readDraftCreationRecovery(foreignRecovery,currentProof:proof,owner:owner) }
    #expect(await recorder.callsCount() == 0)
    #expect(await recorder.unexpectedCount() == 0)
}

@Test func draftLineageSessionErrorsNeverFallbackOrRetry() async throws {
    for behavior in [LineageRecorder.Behavior.status(400),.status(404),.status(409),.status(503),.oversize,.lost,.foreign] {
        let recorder = LineageRecorder(behavior), session = try await signed(recorder), epoch = try await session.realSendSessionEpoch()
        let query = try DraftLineageQuery(origin:origin,owner:owner,generation:epoch,selection:draft())
        let recovery = try DraftCreationRecoveryQuery(origin:origin,owner:owner,generation:epoch,proof:proof)
        await #expect(throws:(any Error).self) { try await session.readDraftLineage(query,currentSelection:draft(),owner:owner) }
        await #expect(throws:(any Error).self) { try await session.readDraftCreationRecovery(recovery,currentProof:proof,owner:owner) }
        #expect(await recorder.callsCount() == 2)
        #expect(await recorder.unexpectedCount() == 0)
    }
    let unknown = LineageRecorder(.unknown), session = try await signed(unknown), epoch = try await session.realSendSessionEpoch()
    let query = try DraftLineageQuery(origin:origin,owner:owner,generation:epoch,selection:draft())
    let evidence = try await session.readDraftLineage(query,currentSelection:draft(),owner:owner)
    #expect(evidence.kind == .unknown && !evidence.allowsRealReview(origin:origin,owner:owner,generation:epoch,selection:draft()))
    let inactive = LineageRecorder(.inactive), second = try await signed(inactive), fresh = try await second.realSendSessionEpoch()
    let recovery = try DraftCreationRecoveryQuery(origin:origin,owner:owner,generation:fresh,proof:proof)
    let result = try await second.readDraftCreationRecovery(recovery,currentProof:proof,owner:owner)
    #expect(result.availability == .notActive && result.activeDraftID(origin:origin,owner:owner,generation:fresh,proof:proof) == nil)
    #expect(await unknown.callsCount() == 1)
    #expect(await inactive.callsCount() == 1)
}

@Test func draftLineageSessionCancelled401StillRetiresCurrentAuth() async throws {
    for recovery in [false,true] {
        let (waiting,started) = AsyncStream<Void>.makeStream(), (release,gate) = AsyncStream<Void>.makeStream()
        let recorder = LineageRecorder(.status(401),waiting:started,release:release)
        let session = try await signed(recorder), epoch = try await session.realSendSessionEpoch()
        let q = try DraftLineageQuery(origin:origin,owner:owner,generation:epoch,selection:draft())
        let p = try DraftCreationRecoveryQuery(origin:origin,owner:owner,generation:epoch,proof:proof)
        let task = Task {
            if recovery { _ = try await session.readDraftCreationRecovery(p,currentProof:proof,owner:owner) }
            else { _ = try await session.readDraftLineage(q,currentSelection:draft(),owner:owner) }
        }
        for await _ in waiting { break }
        task.cancel()
        gate.yield(); gate.finish(); started.finish()
        await #expect(throws:(any Error).self) { try await task.value }
        #expect(await !session.authenticated)
        await #expect(throws:(any Error).self) { try await session.realSendSessionEpoch() }
        #expect(await recorder.callsCount() == 1)
        #expect(await recorder.unexpectedCount() == 0)
    }
}

@Test func draftLineageSessionStaleResponseCannotSurviveSignOut() async throws {
    let (waiting,started) = AsyncStream<Void>.makeStream(), (release,gate) = AsyncStream<Void>.makeStream()
    let recorder = LineageRecorder(waiting:started,release:release)
    let session = try await signed(recorder), epoch = try await session.realSendSessionEpoch()
    let query = try DraftLineageQuery(origin:origin,owner:owner,generation:epoch,selection:draft())
    let task = Task { try await session.readDraftLineage(query,currentSelection:draft(),owner:owner) }
    for await _ in waiting { break }
    try await session.signOut()
    gate.yield(); gate.finish(); started.finish()
    await #expect(throws:(any Error).self) { try await task.value }
    #expect(await recorder.callsCount() == 1)
        #expect(await recorder.unexpectedCount() == 0)
}
#endif
