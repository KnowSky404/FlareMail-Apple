#if FLAREMAIL_REAL_V2
import Foundation
import Testing
@testable import FlareMailCore

// All requests are captured by an injected, synthetic actor. No URLSession,
// external server, provider credential, or real mail is used.
private let testOrigin = try! SelfHostedOrigin("https://real-transport.invalid:9443")
private let testOwner = "synthetic-owner"
private let testOperation = "real-v1.12345678-1234-4abc-8def-123456789abc"
private let testBlind = [Composition.Person(email:"blind@example.test")]
private let testTo = [Composition.Person(name:"Reader",email:"reader@example.test")]
private let testRevision = String(repeating:"a",count:64)
private let testIdentity = String(repeating:"b",count:64)
private let testPayload = String(repeating:"c",count:64)
private let testObjects = String(repeating:"d",count:64)

private func testDraft(subject: String = "Synthetic review") -> Composition.Selection {
    let sender = Composition.Identity(addressId:"address",domainId:"domain",name:"Owner",email:"owner@example.test",canSend:true,canReceive:true)
    return .init(version:1,target:.init(entityKind:"draft",id:"draft:1",folder:"drafts",addressId:"address",domainId:"domain"),
                 ownerUserId:testOwner,revision:testRevision,archivedAt:nil,updatedAt:"2026-12-29T00:00:00.000Z",bodyRevision:nil,
                 attachmentRevision:0,subject:subject,body:"Plain synthetic content.",options:[sender],from:sender,to:testTo,cc:[],replyTo:[],
                 hasBcc:true,attachments:[])
}

private func json(_ object: [String:Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys,.withoutEscapingSlashes])
}
private func envelope(_ object: [String:Any]) throws -> PREPasswordSession.Reply {
    .init(status:200,body:try json(["ok":true,"requestId":"fixture","data":object]))
}
private func capabilityResponse() throws -> PREPasswordSession.Reply {
    try envelope(["version":2,"action":"real-send","simulation":false,"available":true])
}
private func previewResponse(operation: String) throws -> PREPasswordSession.Reply {
    let message = "<\(operation)@example.test>"
    let frames: [String?] = ["flaremail-confirmed-real-v2",testOwner,operation,"draft","draft:1","drafts","address","domain",testRevision,testIdentity,
        "Owner","owner@example.test","1","Reader","reader@example.test","0","1","","blind@example.test","0",
        "Synthetic review","Plain synthetic content.",message,nil,nil,"0",testPayload,testObjects]
    let row: [String:Any] = ["version":2,"simulation":false,"entityKind":"draft","folder":"drafts","ownerUserId":testOwner,
        "operationId":operation,"id":"draft:1","addressId":"address","domainId":"domain","revision":testRevision,"identityRevision":testIdentity,
        "from":["name":"Owner","email":"owner@example.test"],"to":[["name":"Reader","email":"reader@example.test"]],"cc":[],"replyTo":[],
        "bccCount":1,"subject":"Synthetic review","text":"Plain synthetic content.","messageId":message,"inReplyTo":NSNull(),"references":NSNull(),
        "attachments":[],"payloadSha256":testPayload,"objectPinsSha256":testObjects,"previewSha256":RealSendWire.shaFrames(frames)]
    return try envelope(["preview":row])
}
private actor RealV2Recorder {
    enum Behavior: Sendable { case accept, loseResponse, unauthorized, oversized }
    private var signedIn = false
    private var behavior: Behavior
    private var proof: RealSendProof?
    private var counts = [0,0,0,0]
    private var unavailable = false
    private let waiting: AsyncStream<Void>.Continuation?
    private let release: AsyncStream<Void>?

    init(_ behavior: Behavior = .accept, waiting: AsyncStream<Void>.Continuation? = nil, release: AsyncStream<Void>? = nil) {
        self.behavior = behavior; self.waiting = waiting; self.release = release
    }
    func setUnavailable() { unavailable = true }
    func tally() -> [Int] { counts }
    func exchange(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        if request.url?.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return try envelope(["authenticated":signedIn,"authMode":"local","authConfigured":true])
        }
        let scope = try RealSendTransport.inspect(request,origin:testOrigin)
        switch scope.kind {
        case .capability:
            counts[0] += 1
            return unavailable ? .init(status:503,body:Data()) : try capabilityResponse()
        case .preflight:
            counts[1] += 1
            return try previewResponse(operation:#require(scope.operation))
        case .confirmation:
            counts[2] += 1
            let expected = RealSendProof(scope:RealSendWire.scope(testOrigin,testOwner),operation:try #require(scope.operation),
                hash:try #require(scope.requestSHA),draftID:try #require(scope.draftID),previewHash:try #require(scope.previewSHA),
                owner:testOwner,addressID:"address",domainID:"domain")
            #expect(scope.matches(expected,origin:testOrigin,owner:testOwner))
            let foreign = RealSendProof(scope:expected.scope,operation:expected.operation,hash:expected.hash,draftID:expected.draftID,previewHash:expected.previewHash,owner:expected.owner,addressID:"other-address",domainID:expected.domainID)
            #expect(!scope.matches(foreign,origin:testOrigin,owner:testOwner))
            proof = expected
            waiting?.yield()
            if let release { for await _ in release { break } }
            switch behavior {
            case .loseResponse: throw URLError(.networkConnectionLost)
            case .unauthorized: return .init(status:401,body:Data())
            case .oversized: return .init(status:200,body:Data(repeating:32,count:16*1024+1))
            case .accept: return try response(expected,unknown:false)
            }
        case .lookup:
            counts[3] += 1
            guard let proof else { return .init(status:404,body:Data()) }
            #expect(scope.matches(proof,origin:testOrigin,owner:testOwner))
            return try response(proof,unknown:behavior != .accept)
        }
    }
    private func response(_ p: RealSendProof, unknown: Bool) throws -> PREPasswordSession.Reply {
        let stamp = "2026-12-29T00:00:00.001Z"
        let row: [String:Any] = ["version":2,"action":"real-send","simulation":false,"entityKind":"draft","folder":"drafts","ownerUserId":p.owner,
            "id":p.draftID,"operationId":p.operation,"requestSha256":p.hash,"previewSha256":p.previewHash,"outcome":unknown ? "unknown" : "accepted",
            "reservedAt":stamp,"claimedAt":stamp,"draftConsumed":true,"messageId":p.draftID,"handoffObserved":true,
            "observedAt":unknown ? NSNull() : "2026-12-29T00:00:00.003Z" as Any,"reason":NSNull(),
            "remoteStatus":unknown ? NSNull() : 202 as Any,"providerMessageId":unknown ? NSNull() : "12345678-1234-4123-8abc-123456789abc" as Any,"retryAllowed":false]
        return try envelope(["operation":row])
    }
}
private func signedSession(_ recorder: RealV2Recorder) async throws -> PREPasswordSession {
    let session = try PREPasswordSession(origin:testOrigin.url) { try await recorder.exchange($0) }
    try await session.signIn(username:"fixture",password:"synthetic-only")
    return session
}

@MainActor private func reviewed(_ session: PREPasswordSession, store: RealSendStore) async throws -> (UUID,RealSendReview) {
    let epoch = try await session.realSendSessionEpoch()
    let probe = try RealSendCapability.Probe(origin:testOrigin,owner:testOwner,generation:epoch)
    let cap = try await session.realSendCapability(probe,owner:testOwner)
    let command = try store.prepare(selection:testDraft(),generation:epoch,capability:cap,bcc:testBlind,operation:testOperation)
    return (epoch,try await session.realSendPreflight(command,owner:testOwner))
}

@Test func realSendTransportExactRoutesAndResponseBoundaries() throws {
    let gen = UUID(), probe = try RealSendCapability.Probe(origin:testOrigin,owner:testOwner,generation:gen)
    let cap = try probe.checked(capabilityResponse(),currentGeneration:gen)
    let command = try RealSendCommand(selection:testDraft(),origin:testOrigin,generation:gen,capability:cap,bcc:testBlind,operation:testOperation)
    let get = try probe.request(), post = try command.request()
    #expect(try RealSendTransport.inspect(get,origin:testOrigin).kind == .capability)
    #expect(try RealSendTransport.inspect(post,origin:testOrigin).kind == .preflight)
    let review = try command.review(previewResponse(operation:testOperation).body)
    let lookup = try review.proof.lookupRequest(origin:testOrigin)
    #expect(try RealSendTransport.inspect(lookup,origin:testOrigin).matches(review.proof,origin:testOrigin,owner:testOwner))
    #expect(lookup.url?.query?.contains("id=draft:1") == true || lookup.url?.query?.contains("id=draft%3A1") == true)
    let badEdits: [(inout URLRequest)->Void] = [
        { $0.setValue("evil",forHTTPHeaderField:"Idempotency-Key") },
        { $0.setValue("https://other.invalid",forHTTPHeaderField:"Origin") },
        { $0.setValue("gzip",forHTTPHeaderField:"Content-Encoding") },
        { $0.setValue("secret",forHTTPHeaderField:"Cookie") },
        { $0.setValue("fake",forHTTPHeaderField:"Authorization") },
        { $0.url = URL(string:"https://real-transport.invalid:9443/api/workspace/composition/v2/send/preflight?x=1")! },
        { $0.url = URL(string:"https://real-transport.invalid:9443/api/workspace/composition/v2/send/%70reflight")! },
        { $0.url = URL(string:"https://other.invalid/api/workspace/composition/v2/send/preflight")! },
        { $0.httpMethod = "PUT" }, { $0.httpBody = Data([1]) },
        { $0.httpBody = Data(repeating:32,count:32_769) }, { $0.cachePolicy = .returnCacheDataElseLoad },
        { $0.setValue(nil,forHTTPHeaderField:"Cache-Control") },
        { $0.setValue(String(repeating:"a",count:64),forHTTPHeaderField:"X-Composition-Request-SHA256") }]
    for edit in badEdits {
        var invalid = post; edit(&invalid)
        #expect(throws:(any Error).self) { try RealSendTransport.inspect(invalid,origin:testOrigin) }
    }
    var duplicate = lookup
    duplicate.url = testOrigin.url.appending(path:RealSendWire.path).appending(queryItems:[.init(name:"entityKind",value:"draft"),.init(name:"folder",value:"drafts"),.init(name:"id",value:"draft:1"),.init(name:"id",value:"other")])
    #expect(throws:(any Error).self) { try RealSendTransport.inspect(duplicate,origin:testOrigin) }
    var mismatched = lookup; mismatched.setValue(String(repeating:"f",count:64),forHTTPHeaderField:"X-Composition-Request-SHA256")
    #expect(try !RealSendTransport.inspect(mismatched,origin:testOrigin).matches(review.proof,origin:testOrigin,owner:testOwner))
    let url = try #require(post.url)
    func response(_ status: Int = 200, _ headers: [String:String]) throws -> HTTPURLResponse {
        try #require(HTTPURLResponse(url:url,statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers))
    }
    let headers = ["Content-Type":"application/json","Cache-Control":"private, no-store","Content-Length":"4096"]
    try RealSendTransport.validateSuccess(response(200,headers),request:post,kind:.preflight)
    for changed in [headers.merging(["Cache-Control":"public, no-store"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Cache-Control":"private"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Content-Type":"text/html"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Content-Length":"3145729"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Content-Range":"bytes 0-1/2"],uniquingKeysWith:{_,b in b})] {
        #expect(throws:(any Error).self) { try RealSendTransport.validateSuccess(response(200,changed),request:post,kind:.preflight) }
    }
    #expect(throws:(any Error).self) { try RealSendTransport.validateSuccess(response(302,headers),request:post,kind:.preflight) }
}

@Test @MainActor func realSendTransportSingleExplicitConfirmationAndReadOnlyRecovery() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:dir) }
    let recorder = RealV2Recorder(), session = try await signedSession(recorder)
    let store = try RealSendStore(origin:testOrigin,owner:testOwner,root:dir)
    let (epoch,review) = try await reviewed(session,store:store)
    let handoff = try store.reserve(review,currentSelection:testDraft(),generation:epoch,bcc:testBlind)
    let reply = try await session.realSendConfirm(handoff,currentSelection:testDraft(),generation:epoch,bcc:testBlind,owner:testOwner,isCurrent:{true})
    let outcome = try store.observe(review.proof,reply:reply)
    guard case .receipt(let terminal) = outcome else { Issue.record("Missing exact terminal receipt"); return }
    #expect(terminal.outcome == .accepted && terminal.remoteStatus == 202 && !terminal.retryAllowed)
    await #expect(throws:(any Error).self) { try await session.realSendConfirm(handoff,currentSelection:testDraft(),generation:epoch,bcc:testBlind,owner:testOwner,isCurrent:{true}) }
    #expect(await recorder.tally() == [1,1,1,0])
    // Lookup does not require a live capability: the immutable receipt is
    // still readable with current Owner/session when the provider is disabled.
    await recorder.setUnavailable()
    try await session.signOut()
    let recovered = try await signedSession(recorder), freshEpoch = try await recovered.realSendSessionEpoch()
    #expect(freshEpoch != epoch)
    await #expect(throws:(any Error).self) { try await recovered.realSendLookup(review.proof,owner:testOwner,generation:epoch) }
    let lookup = try await recovered.realSendLookup(review.proof,owner:testOwner,generation:freshEpoch)
    let freshStore = try RealSendStore(origin:testOrigin,owner:testOwner,root:dir)
    #expect(try freshStore.observeCompleted(draftID:review.proof.draftID,reply:lookup) == outcome)
    #expect(await recorder.tally() == [1,1,1,1])
}

@MainActor private final class ContextFence {
    var count = 0
    func firstOnly() -> Bool { count += 1; return count == 1 }
}

@Test @MainActor func realSendTransportBurnsOnForeignScopeOrLateEditorDrift() async throws {
    for mode in 0..<3 {
        let dir = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let recorder = RealV2Recorder(), session = try await signedSession(recorder)
        let store = try RealSendStore(origin:testOrigin,owner:testOwner,root:dir)
        let (epoch,review) = try await reviewed(session,store:store)
        let handoff = try store.reserve(review,currentSelection:testDraft(),generation:epoch,bcc:testBlind)
        let fence = ContextFence()
        await #expect(throws:(any Error).self) {
            try await session.realSendConfirm(handoff,currentSelection:testDraft(),generation:mode == 0 ? UUID() : epoch,bcc:testBlind,
                owner:mode == 1 ? "foreign-owner" : testOwner,isCurrent:{ mode == 2 ? fence.firstOnly() : true })
        }
        await #expect(throws:(any Error).self) { try await session.realSendConfirm(handoff,currentSelection:testDraft(),generation:epoch,bcc:testBlind,owner:testOwner,isCurrent:{true}) }
        #expect(try store.pending() == review.proof)
        #expect(await recorder.tally() == [1,1,0,0])
        let lookup = try await session.realSendLookup(review.proof,owner:testOwner,generation:epoch)
        let observation = try store.observe(review.proof,reply:lookup)
        #expect(lookup.status == 404 && observation == .unconfirmed)
        #expect(try store.pending() == review.proof)
    }
}

@Test @MainActor func realSendTransportNeverRetriesUnknownOrOversizedResponse() async throws {
    for behavior: RealV2Recorder.Behavior in [.loseResponse,.oversized] {
        let dir = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let recorder = RealV2Recorder(behavior), session = try await signedSession(recorder)
        let store = try RealSendStore(origin:testOrigin,owner:testOwner,root:dir)
        let (epoch,review) = try await reviewed(session,store:store)
        let handoff = try store.reserve(review,currentSelection:testDraft(),generation:epoch,bcc:testBlind)
        await #expect(throws:(any Error).self) { try await session.realSendConfirm(handoff,currentSelection:testDraft(),generation:epoch,bcc:testBlind,owner:testOwner,isCurrent:{true}) }
        await #expect(throws:(any Error).self) { try await session.realSendConfirm(handoff,currentSelection:testDraft(),generation:epoch,bcc:testBlind,owner:testOwner,isCurrent:{true}) }
        #expect(await recorder.tally() == [1,1,1,0])
        let reply = try await session.realSendLookup(review.proof,owner:testOwner,generation:epoch)
        guard case .receipt(let unknown) = try store.observe(review.proof,reply:reply) else { Issue.record("Missing unknown receipt"); return }
        #expect(unknown.outcome == .unknown && unknown.handoffObserved && !unknown.retryAllowed)
        #expect(try store.pending() == review.proof)
        #expect(await recorder.tally() == [1,1,1,1])
    }
}

@Test @MainActor func realSendTransportConcurrentDuplicateNeverStartsSecondConfirmation() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:dir) }
    let started = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
    let recorder = RealV2Recorder(.accept,waiting:started.continuation,release:release.stream), session = try await signedSession(recorder)
    let store = try RealSendStore(origin:testOrigin,owner:testOwner,root:dir)
    let (epoch,review) = try await reviewed(session,store:store)
    let handoff = try store.reserve(review,currentSelection:testDraft(),generation:epoch,bcc:testBlind)
    let first = Task { try await session.realSendConfirm(handoff,currentSelection:testDraft(),generation:epoch,bcc:testBlind,owner:testOwner,isCurrent:{true}) }
    for await _ in started.stream { break }
    await #expect(throws:(any Error).self) { try await session.realSendConfirm(handoff,currentSelection:testDraft(),generation:epoch,bcc:testBlind,owner:testOwner,isCurrent:{true}) }
    #expect(await recorder.tally() == [1,1,1,0])
    release.continuation.finish(); started.continuation.finish()
    let reply = try await first.value
    guard case .receipt(let terminal) = try store.observe(review.proof,reply:reply) else { Issue.record("Missing exact terminal receipt"); return }
    #expect(terminal.outcome == .accepted && !terminal.retryAllowed)
    #expect(await recorder.tally() == [1,1,1,0])
}

@Test @MainActor func realSendTransportUnauthorizedEvenWhenCancelledRetiresAuth() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:dir) }
    let started = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
    let recorder = RealV2Recorder(.unauthorized,waiting:started.continuation,release:release.stream), session = try await signedSession(recorder)
    let store = try RealSendStore(origin:testOrigin,owner:testOwner,root:dir)
    let (epoch,review) = try await reviewed(session,store:store)
    let handoff = try store.reserve(review,currentSelection:testDraft(),generation:epoch,bcc:testBlind)
    let task = Task { try await session.realSendConfirm(handoff,currentSelection:testDraft(),generation:epoch,bcc:testBlind,owner:testOwner,isCurrent:{true}) }
    for await _ in started.stream { break }
    task.cancel(); release.continuation.finish(); started.continuation.finish()
    await #expect(throws:(any Error).self) { try await task.value }
    #expect(await !session.authenticated)
    #expect(try store.pending() == review.proof)
    await #expect(throws:(any Error).self) { try await session.realSendLookup(review.proof,owner:testOwner,generation:epoch) }
    #expect(await recorder.tally() == [1,1,1,0])
}

@Test @MainActor func realSendTransportRequiresCurrentSessionGenerationOwnerAndSameOriginBeforeAnyRequest() async throws {
    let recorder = RealV2Recorder(), session = try await signedSession(recorder)
    let epoch = try await session.realSendSessionEpoch()
    let wrong = try RealSendCapability.Probe(origin:SelfHostedOrigin("https://other.invalid"),owner:testOwner,generation:epoch)
    let stale = try RealSendCapability.Probe(origin:testOrigin,owner:testOwner,generation:UUID())
    let correct = try RealSendCapability.Probe(origin:testOrigin,owner:testOwner,generation:epoch)
    await #expect(throws:(any Error).self) { try await session.realSendCapability(wrong,owner:testOwner) }
    await #expect(throws:(any Error).self) { try await session.realSendCapability(stale,owner:testOwner) }
    await #expect(throws:(any Error).self) { try await session.realSendCapability(correct,owner:"another") }
    #expect(await recorder.tally() == [0,0,0,0])
    let cap = try await session.realSendCapability(correct,owner:testOwner)
    let command = try RealSendCommand(selection:testDraft(),origin:testOrigin,generation:epoch,capability:cap,bcc:testBlind,operation:testOperation)
    await #expect(throws:(any Error).self) { try await session.realSendPreflight(command,owner:"another") }
    let review = try await session.realSendPreflight(command,owner:testOwner)
    await #expect(throws:(any Error).self) { try await session.realSendLookup(review.proof,owner:"another",generation:epoch) }
    await #expect(throws:(any Error).self) { try await session.realSendLookup(review.proof,owner:testOwner,generation:UUID()) }
    #expect(await recorder.tally() == [1,1,0,0])
}
#endif
