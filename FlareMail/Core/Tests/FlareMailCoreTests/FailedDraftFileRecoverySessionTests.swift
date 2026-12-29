#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && !FLAREMAIL_DRAFT_SIMULATION
import Foundation
import Testing
@testable import FlareMailCore

// Injected synthetic exchange only. No actual file bytes, storage keys,
// physical object cleanup, provider, URLSession or live endpoint.
private typealias Recovery = FailedDraftFileRecovery
private let origin = try! SelfHostedOrigin("https://failed-recovery-session.invalid:9443")
private let owner = "synthetic-owner"
private let previous = "2026-12-28T23:59:59.000Z"
private let oldRevision = "fr1."+String(repeating:"a",count:64)
private let newRevision = "fr1."+String(repeating:"b",count:64)
private let bodyID = "body-revision-1"
private let row = UUID(), page = UUID(), controller = UUID(), grant = UUID()

private func bytes(_ object: [String:Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject:object,options:[.withoutEscapingSlashes,.sortedKeys])
}
private func envelope(_ object: [String:Any],status: Int = 200) throws -> PREPasswordSession.Reply {
    .init(status:status,body:try bytes(["ok":true,"requestId":"fixture","data":object]))
}
private func current(origin: SelfHostedOrigin = origin, owner: String = owner, schema: Int = 56, generation: UUID = controller,
                     grant: UUID = grant, row: UUID = row, page: UUID = page) throws -> Recovery.Scope {
    let dir = try bytes(["ok":true,"requestId":"fixture","data":["domains":[["id":"domain","domain_name":"example.test","owner_user_id":owner,"enabled":1]],
        "addresses":[["id":"address","email":"owner@example.test","domain_id":"domain","owner_user_id":owner,
                      "receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":NSNull()]]]])
    let source = Composition.Source(target:.init(entityKind:"draft",id:"draft:current",folder:"drafts",addressId:"address",domainId:"domain"),
        owner:owner,option:.init(kind:.address,name:"owner@example.test",key:"address",owner:owner,domainID:"domain"),
        subject:"Synthetic only",date:previous,archive:nil,messageID:nil,token:row,page:page)
    return try .init(origin:origin,schemaVersion:schema,generation:generation,grant:grant,source:source,directoryBytes:dir)
}
private func nowText() -> String {
    let f = ISO8601DateFormatter(); f.formatOptions.insert(.withFractionalSeconds); return f.string(from:Date())
}
private func metadata(_ scope: Recovery.Scope, completedAt: String? = nil, schema: Int? = nil) -> [String:Any] {
    ["version":1,"ownerUserId":scope.owner,"target":scope.target.fields,"schemaVersion":schema ?? scope.schemaVersion,
     "revision":completedAt == nil ? oldRevision : newRevision,"updatedAt":completedAt ?? previous,
     "bodyRevision":bodyID,"attachmentRevision":completedAt == nil ? 3 : 4,"readyCount":1,
     "failed":completedAt == nil ? [["id":"failed-1","filename":"fixture.txt","contentType":"text/plain","size":18]] : [],
     "status":completedAt == nil ? "failed" : "clear"]
}
private func receipt(_ proof: Recovery.Proof,updated: String) -> [String:Any] {
    ["operation":["version":1,"outcome":"committed","ownerUserId":proof.owner,"entityKind":"draft","folder":"drafts","id":proof.draftID,
        "operationId":proof.operation,"requestSha256":proof.hash,"action":"remove","attachmentId":proof.attachmentID,"updatedAt":updated,
        "bodyRevision":proof.bodyRevision,"attachmentRevision":proof.counter+1,"expiresAt":Int(proof.operation.prefix(10))!+86400]]
}
private actor RecoveryRecorder {
    enum Behavior: Sendable { case healthy, lost, status(Int), oversized, foreign, wrongSchema }
    private let scope: Recovery.Scope
    private let behavior: Behavior
    private var signedIn = false
    private var proof: Recovery.Proof?
    private var updatedAt: String?
    private var counts = [0,0,0]
    private var unexpected = 0
    private let waiting: AsyncStream<Void>.Continuation?
    private let release: AsyncStream<Void>?
    init(scope: Recovery.Scope, behavior: Behavior = .healthy, waiting: AsyncStream<Void>.Continuation? = nil, release: AsyncStream<Void>? = nil) {
        self.scope = scope; self.behavior = behavior; self.waiting = waiting; self.release = release
    }
    func configure(_ proof: Recovery.Proof) { self.proof = proof }
    func tally() -> [Int] { counts + [unexpected] }
    func exchange(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        if request.url?.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return try envelope(["authenticated":signedIn,"authMode":"local","authConfigured":true])
        }
        guard let pin = try? Recovery.Transport.inspect(request,origin:scope.origin) else {
            unexpected += 1; throw PREPasswordSession.Failure.denied
        }
        switch pin.kind {
        case .selection:
            counts[0] += 1
            guard pin.matches(scope) else { throw PREPasswordSession.Failure.denied }
            if case .wrongSchema = behavior { return try envelope(metadata(scope,schema:55)) }
            return try envelope(metadata(scope,completedAt:updatedAt))
        case .abandon:
            counts[1] += 1
            guard let proof, pin.matches(scope,proof:proof), updatedAt == nil else { throw PREPasswordSession.Failure.denied }
            waiting?.yield()
            if let release { for await _ in release { break } }
            if case .status(let status) = behavior { return .init(status:status,body:Data("untrusted synthetic error".utf8)) }
            let stamp = nowText(); updatedAt = stamp
            if case .lost = behavior { throw URLError(.networkConnectionLost) }
            if case .oversized = behavior { return .init(status:200,body:Data(repeating:32,count:16*1024+1)) }
            if case .foreign = behavior {
                var data = receipt(proof,updated:stamp), op = data["operation"] as! [String:Any]
                op["ownerUserId"] = "foreign-owner"; data["operation"] = op
                return try envelope(data)
            }
            return try envelope(receipt(proof,updated:stamp))
        case .receipt:
            counts[2] += 1
            guard let proof, pin.matches(scope,proof:proof), let updatedAt else { return .init(status:404,body:Data()) }
            return try envelope(receipt(proof,updated:updatedAt))
        }
    }
}
private func signed(_ recorder: RecoveryRecorder, origin: SelfHostedOrigin = origin) async throws -> PREPasswordSession {
    let session = try PREPasswordSession(origin:origin.url) { try await recorder.exchange($0) }
    try await session.signIn(username:"fixture",password:"synthetic-only")
    return session
}
@MainActor private func prepare(_ session: PREPasswordSession, scope: Recovery.Scope, epoch: UUID,
                               store: Recovery.Store, recorder: RecoveryRecorder, reserve: Bool = true) async throws -> Recovery.Confirmation {
    let first = try await session.readFailedDraftFileSelection(.init(scope:scope),current:scope,sessionEpoch:epoch,isCurrent:{true})
    try #require(first.status == .failed && first.failed.count == 1)
    let review = try first.review(attachmentID:"failed-1",current:scope)
    let fresh = try await session.readFailedDraftFileSelection(.init(scope:scope),current:scope,sessionEpoch:epoch,isCurrent:{true})
    let command = try review.confirm(current:scope,fresh:fresh) { if reserve { try store.reserve($0) } }
    await recorder.configure(command.receipt.proof)
    return command
}

@Test @MainActor func failedRecoverySessionExactRoutesAndPrivateReplyBoundary() throws {
    let scope = try current(), query = Recovery.SelectionQuery(scope:scope), select = try query.request()
    let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    let store = try Recovery.Store(origin:origin,owner:owner,root:root)
    let first = try query.checked(envelope(metadata(scope)),current:scope), review = try first.review(attachmentID:"failed-1",current:scope)
    let fresh = try Recovery.SelectionQuery(scope:scope).checked(envelope(metadata(scope)),current:scope)
    let handoff = try review.confirm(current:scope,fresh:fresh) { try store.reserve($0) }
    let post = try handoff.take(current:scope,store:store), get = try handoff.receipt.request(), proof = handoff.receipt.proof
    #expect(try Recovery.Transport.inspect(select,origin:origin).matches(scope))
    #expect(try Recovery.Transport.inspect(post,origin:origin).matches(scope,proof:proof))
    #expect(try Recovery.Transport.inspect(get,origin:origin).matches(scope,proof:proof))
    #expect(Recovery.Transport.handles(select) && Recovery.Transport.handles(post) && Recovery.Transport.handles(get))
    var ordinaryReceipt = get; ordinaryReceipt.setValue(nil,forHTTPHeaderField:"Accept")
    #expect(!Recovery.Transport.handles(ordinaryReceipt))
    var ordinaryBinary = post; ordinaryBinary.url = origin.url.appending(path:"/api/workspace/composition/v1/attachments")
    ordinaryBinary.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
    #expect(!Recovery.Transport.handles(ordinaryBinary))
    let postEdits: [(inout URLRequest)->Void] = [
        { $0.setValue("secret",forHTTPHeaderField:"Authorization") }, { $0.setValue("cookie",forHTTPHeaderField:"Cookie") },
        { $0.setValue("old",forHTTPHeaderField:"Idempotency-Key") }, { $0.setValue("gzip",forHTTPHeaderField:"Content-Encoding") },
        { $0.setValue("https://foreign.invalid",forHTTPHeaderField:"Origin") }, { $0.setValue(nil,forHTTPHeaderField:"Cache-Control") },
        { $0.httpMethod = "GET" }, { $0.httpBody = Data(repeating:32,count:8193) },
        { $0.httpBody = Data([0xef,0xbb,0xbf])+($0.httpBody ?? Data()) },
        { $0.url = URL(string:"https://failed-recovery-session.invalid:9443/api/workspace/composition/v1/attachments/recovery/abandon?x=1")! },
        { $0.url = URL(string:"https://failed-recovery-session.invalid:9443/api/workspace/composition/v1/attachments/recovery/%61bandon")! },
        { $0.url = URL(string:"https://foreign.invalid/api/workspace/composition/v1/attachments/recovery/abandon")! },
        { $0.url = URL(string:"https://failed-recovery-session.invalid:9443/api/workspace/composition/v1/attachments/recovery/other")! }]
    for edit in postEdits {
        var bad = post; edit(&bad)
        #expect(throws:(any Error).self) { try Recovery.Transport.inspect(bad,origin:origin) }
    }
    let data = try strictWireObject(#require(post.httpBody),limit:8192)
    for (key,value) in [("schemaVersion",52 as Any),("schemaVersion",true),("revision","unknown"),("attachmentRevision",-1),
                        ("attachmentId","email:other"),("confirm",1),("confirm",false),("operationId","other"),("storageKey","forbidden")] {
        var fields = data; fields[key] = value
        var bad = post; bad.httpBody = try bytes(fields)
        #expect(throws:(any Error).self) { try Recovery.Transport.inspect(bad,origin:origin) }
    }
    var other = data; other["attachmentId"] = "other-valid"
    var different = post; different.httpBody = try bytes(other)
    #expect(try !Recovery.Transport.inspect(different,origin:origin).matches(scope,proof:proof))
    let getEdits: [(inout URLRequest)->Void] = [
        { $0.httpBody = Data([1]) }, { $0.httpMethod = "POST" }, { $0.setValue("old",forHTTPHeaderField:"Idempotency-Key") },
        { $0.setValue(nil,forHTTPHeaderField:"X-Composition-Operation-Id") }, { $0.setValue("bad",forHTTPHeaderField:"X-Composition-Request-SHA256") },
        { $0.url = URL(string:"https://failed-recovery-session.invalid:9443/api/workspace/composition/v1/attachments?entityKind=draft&folder=drafts&id=draft%3Acurrent&id=other")! },
        { $0.url = URL(string:"https://failed-recovery-session.invalid:9443/api/workspace/composition/v1/attachments?folder=drafts&entityKind=draft&id=draft%3Acurrent")! }]
    for edit in getEdits {
        var bad = get; edit(&bad)
        #expect(throws:(any Error).self) { try Recovery.Transport.inspect(bad,origin:origin) }
    }
    let url = try #require(post.url), headers = ["Content-Type":"application/json","Cache-Control":"private, no-store","Content-Length":"16384"]
    let good = try #require(HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:headers))
    try Recovery.Transport.validateSuccess(good,request:post)
    for changed in [headers.merging(["Cache-Control":"public, no-store"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Cache-Control":"private"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Content-Length":"16385"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Content-Type":"text/html"],uniquingKeysWith:{_,b in b}),
                    headers.merging(["Content-Range":"bytes 0-1/2"],uniquingKeysWith:{_,b in b})] {
        let bad = try #require(HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:changed))
        #expect(throws:(any Error).self) { try Recovery.Transport.validateSuccess(bad,request:post) }
    }
    let redirect = try #require(HTTPURLResponse(url:url,statusCode:302,httpVersion:"HTTP/1.1",headerFields:headers))
    #expect(throws:(any Error).self) { try Recovery.Transport.validateSuccess(redirect,request:post) }
}

@Test @MainActor func failedRecoverySessionExactOneAbandonAndMetadataReadback() async throws {
    let scope = try current(), recorder = RecoveryRecorder(scope:scope), session = try await signed(recorder)
    let epoch = try await session.failedFileRecoverySessionEpoch(), root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    let store = try Recovery.Store(origin:origin,owner:owner,root:root)
    let command = try await prepare(session,scope:scope,epoch:epoch,store:store,recorder:recorder)
    let proof = command.receipt.proof
    let receipt = try await session.abandonFailedDraftFile(command,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true})
    #expect(try store.pending() == proof)
    await #expect(throws:(any Error).self) { try await session.abandonFailedDraftFile(command,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true}) }
    let result = try await session.readbackFailedDraftFile(receipt,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true})
    #expect(result.status == .clear && result.readyCount == 1 && result.remaining.isEmpty)
    #expect(await recorder.tally() == [3,1,0,0])
    #expect(try store.pending() == proof) // transport does not release admission
    #expect(throws:(any Error).self) { try store.finish(result,current:current(grant:UUID())) }
    try store.finish(result,current:scope)
    #expect(try store.pending() == nil)
    await #expect(throws:(any Error).self) { try await session.readbackFailedDraftFile(receipt,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true}) }
    #expect(await recorder.tally() == [3,1,0,0])
}

@Test @MainActor func failedRecoverySessionLostAckOnlyExactFreshGet() async throws {
    let scope = try current(), recorder = RecoveryRecorder(scope:scope,behavior:.lost), session = try await signed(recorder)
    let epoch = try await session.failedFileRecoverySessionEpoch(), root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    let store = try Recovery.Store(origin:origin,owner:owner,root:root)
    let command = try await prepare(session,scope:scope,epoch:epoch,store:store,recorder:recorder), proof = command.receipt.proof
    await #expect(throws:(any Error).self) { try await session.abandonFailedDraftFile(command,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true}) }
    #expect(try store.pending() == proof)
    await #expect(throws:(any Error).self) { try await session.abandonFailedDraftFile(command,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true}) }
    try await session.signOut()
    let fresh = try await signed(recorder), freshEpoch = try await fresh.failedFileRecoverySessionEpoch()
    let refreshedScope = try current(generation:UUID(),grant:UUID(),row:UUID(),page:UUID())
    let recoveredStore = try Recovery.Store(origin:origin,owner:owner,root:root)
    let pending = try #require(try recoveredStore.pending())
    #expect(pending == proof && freshEpoch != epoch)
    let lookup = try Recovery.ReceiptQuery(proof:pending,scope:refreshedScope)
    await #expect(throws:(any Error).self) { try await fresh.lookupFailedDraftFileReceipt(lookup,current:refreshedScope,sessionEpoch:epoch,store:recoveredStore,isCurrent:{true}) }
    await #expect(throws:(any Error).self) { try await fresh.lookupFailedDraftFileReceipt(lookup,current:scope,sessionEpoch:freshEpoch,store:recoveredStore,isCurrent:{true}) }
    let recovered = try await fresh.lookupFailedDraftFileReceipt(lookup,current:refreshedScope,sessionEpoch:freshEpoch,store:recoveredStore,isCurrent:{true})
    let result = try await fresh.readbackFailedDraftFile(recovered,current:refreshedScope,sessionEpoch:freshEpoch,store:recoveredStore,isCurrent:{true})
    #expect(result.status == .clear && result.readyCount == 1 && result.remaining.isEmpty)
    #expect(await recorder.tally() == [3,1,1,0])
    try recoveredStore.finish(result,current:refreshedScope)
    #expect(try recoveredStore.pending() == nil)
}

@MainActor private final class Fence {
    var count = 0
    func firstOnly() -> Bool { count += 1; return count == 1 }
    func firstTwo() -> Bool { count += 1; return count <= 2 }
}
@Test @MainActor func failedRecoverySessionStaleGrantEpochOrMissingReservationBurnsHandoff() async throws {
    for mode in 0..<5 {
        let scope = try current(), recorder = RecoveryRecorder(scope:scope), session = try await signed(recorder)
        let epoch = try await session.failedFileRecoverySessionEpoch(), root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = try Recovery.Store(origin:origin,owner:owner,root:root)
        let command = try await prepare(session,scope:scope,epoch:epoch,store:store,recorder:recorder,reserve:mode != 3)
        let fence = Fence()
        let otherStore = try Recovery.Store(origin:origin,owner:"foreign-owner",root:root)
        let chosen = mode == 4 ? otherStore : store
        let wrongScope = mode == 0 ? try current(grant:UUID()) : scope
        let auth = mode == 1 ? UUID() : epoch
        let check: @MainActor @Sendable () -> Bool = { mode == 2 ? fence.firstOnly() : true }
        await #expect(throws:(any Error).self) { try await session.abandonFailedDraftFile(command,current:wrongScope,sessionEpoch:auth,store:chosen,isCurrent:check) }
        if mode != 3 { #expect(try store.pending() == command.receipt.proof) }
        else { #expect(try store.pending() == nil) }
        // Even adding the missing durable reservation cannot revive this live handoff.
        if mode == 3 { try store.reserve(command.receipt.proof) }
        await #expect(throws:(any Error).self) { try await session.abandonFailedDraftFile(command,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true}) }
        #expect(await recorder.tally() == [2,0,0,0])
    }
}

@Test @MainActor func failedRecoverySessionStatusMalformedAndOversizeKeepPendingNoFallback() async throws {
    for behavior in [RecoveryRecorder.Behavior.status(409),.status(503),.oversized,.foreign] {
        let scope = try current(), recorder = RecoveryRecorder(scope:scope,behavior:behavior), session = try await signed(recorder)
        let epoch = try await session.failedFileRecoverySessionEpoch(), root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = try Recovery.Store(origin:origin,owner:owner,root:root)
        let handoff = try await prepare(session,scope:scope,epoch:epoch,store:store,recorder:recorder)
        await #expect(throws:(any Error).self) { try await session.abandonFailedDraftFile(handoff,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true}) }
        #expect(try store.pending() == handoff.receipt.proof)
        await #expect(throws:(any Error).self) { try await session.abandonFailedDraftFile(handoff,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true}) }
        #expect(await recorder.tally() == [2,1,0,0])
    }
    let scope = try current(), recorder = RecoveryRecorder(scope:scope,behavior:.wrongSchema), session = try await signed(recorder), epoch = try await session.failedFileRecoverySessionEpoch()
    await #expect(throws:(any Error).self) { try await session.readFailedDraftFileSelection(.init(scope:scope),current:scope,sessionEpoch:epoch,isCurrent:{true}) }
    #expect(await recorder.tally() == [1,0,0,0])
}

@Test @MainActor func failedRecoverySessionGrantDriftAfterResponsePreservesExactProof() async throws {
    let scope = try current(), recorder = RecoveryRecorder(scope:scope), session = try await signed(recorder), epoch = try await session.failedFileRecoverySessionEpoch()
    let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    let store = try Recovery.Store(origin:origin,owner:owner,root:root)
    let handoff = try await prepare(session,scope:scope,epoch:epoch,store:store,recorder:recorder)
    let fence = Fence()
    // First grant check before take and second before exchange pass. After
    // the actual synthetic response, the former controller grant is gone.
    await #expect(throws:(any Error).self) { try await session.abandonFailedDraftFile(handoff,current:scope,sessionEpoch:epoch,store:store,isCurrent:{fence.firstTwo()}) }
    #expect(await recorder.tally() == [2,1,0,0])
    #expect(try store.pending() == handoff.receipt.proof)
    await #expect(throws:(any Error).self) { try await session.abandonFailedDraftFile(handoff,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true}) }
    let freshScope = try current(grant:UUID(),row:UUID(),page:UUID())
    let lookup = try Recovery.ReceiptQuery(proof:handoff.receipt.proof,scope:freshScope)
    let receipt = try await session.lookupFailedDraftFileReceipt(lookup,current:freshScope,sessionEpoch:epoch,store:store,isCurrent:{true})
    let result = try await session.readbackFailedDraftFile(receipt,current:freshScope,sessionEpoch:epoch,store:store,isCurrent:{true})
    #expect(result.status == .clear && result.readyCount == 1)
    #expect(await recorder.tally() == [3,1,1,0])
    try store.finish(result,current:freshScope)
    #expect(try store.pending() == nil)
}

@Test @MainActor func failedRecoverySessionConcurrentDuplicateAndCancelled401RetiresAuth() async throws {
    let scope = try current(), (waiting,started) = AsyncStream<Void>.makeStream(), (release,gate) = AsyncStream<Void>.makeStream()
    let recorder = RecoveryRecorder(scope:scope,behavior:.status(401),waiting:started,release:release), session = try await signed(recorder)
    let epoch = try await session.failedFileRecoverySessionEpoch(), root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    let store = try Recovery.Store(origin:origin,owner:owner,root:root)
    let handoff = try await prepare(session,scope:scope,epoch:epoch,store:store,recorder:recorder)
    let task = Task { try await session.abandonFailedDraftFile(handoff,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true}) }
    for await _ in waiting { break }
    await #expect(throws:(any Error).self) { try await session.abandonFailedDraftFile(handoff,current:scope,sessionEpoch:epoch,store:store,isCurrent:{true}) }
    await #expect(throws:(any Error).self) { try await session.readFailedDraftFileSelection(.init(scope:scope),current:scope,sessionEpoch:epoch,isCurrent:{true}) }
    task.cancel(); gate.yield(); gate.finish(); started.finish()
    await #expect(throws:(any Error).self) { try await task.value }
    #expect(await !session.authenticated)
    await #expect(throws:(any Error).self) { try await session.failedFileRecoverySessionEpoch() }
    #expect(try store.pending() == handoff.receipt.proof)
    #expect(await recorder.tally() == [2,1,0,0])
}

@Test @MainActor func failedRecoveryActualSelectionConflictRetentionBoundary() throws {
    let scope = try current()
    let transport = Recovery.ConflictTransport.self
    let url = origin.url.appending(path:transport.path)
    var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
    request.httpMethod = "POST"
    request.httpBody = try bytes(["ownerUserId":scope.owner,"target":scope.target.fields])
    request.setValue(origin.url.absoluteString,forHTTPHeaderField:"Origin")
    request.setValue("application/json",forHTTPHeaderField:"Content-Type")
    request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
    let headers = ["Content-Type":"application/json","Cache-Control":"private, no-store","Content-Length":"16384"]
    func response(_ code: Int = 409,_ h: [String:String] = headers,_ u: URL = url) throws -> HTTPURLResponse {
        try #require(HTTPURLResponse(url:u,statusCode:code,httpVersion:"HTTP/1.1",headerFields:h))
    }
    let valid = try response()
    #expect(transport.permits(request,response:valid,origin:origin))
    let exact = Data(#"{"ok":false,"error":{"code":"COMPOSITION_CONFLICT","message":"邮件、身份、附件或草稿版本不可用，请重新核对。"},"requestId":"fixture"}"#.utf8)
    #expect(transport.checkedBody(exact) == exact)
    for data in [Data(),Data(repeating:32,count:16385),Data([0xef,0xbb,0xbf])+exact,
                 Data(String(decoding:exact,as:UTF8.self).replacingOccurrences(of:"COMPOSITION_CONFLICT",with:"PERMISSION_DENIED").utf8),
                 Data(String(decoding:exact,as:UTF8.self).replacingOccurrences(of:#""ok":false"#,with:#""ok":false,"ok":false"#).utf8),
                 Data(String(decoding:exact.dropLast(),as:UTF8.self).appending(",}").utf8)] {
        #expect(transport.checkedBody(data).isEmpty)
    }
    for status in [200,400,401,403,404,503] { #expect(try !transport.permits(request,response:response(status),origin:origin)) }
    for change in [["Content-Length":"16385"],["Content-Type":"text/html"],["Cache-Control":"public, no-store"],
                   ["Cache-Control":"private"],["Content-Range":"bytes 1-2/4"]] {
        #expect(try !transport.permits(request,response:response(409,headers.merging(change){_,b in b}),origin:origin))
    }
    #expect(try !transport.permits(request,response:response(409,headers,origin.url.appending(path:"/other")),origin:origin))
    for bad in ["https://foreign.invalid/api/workspace/composition/v1/selection",
                "https://failed-recovery-session.invalid:9443/api/workspace/composition/v1/selection?extra=1",
                "https://failed-recovery-session.invalid:9443/api/workspace/composition/v1/%73election",
                "https://failed-recovery-session.invalid:9443/api/workspace/composition/v1/preview"] {
        var changed = request;changed.url = URL(string:bad)!
        #expect(try !transport.permits(changed,response:response(409,headers,changed.url!),origin:origin))
    }
    var changed = request;changed.httpMethod = "GET"
    #expect(!transport.permits(changed,response:valid,origin:origin))
    changed = request;changed.setValue("legacy",forHTTPHeaderField:"Idempotency-Key")
    #expect(!transport.permits(changed,response:valid,origin:origin))
    changed = request;changed.setValue("https://other.invalid",forHTTPHeaderField:"Origin")
    #expect(!transport.permits(changed,response:valid,origin:origin))
    changed = request;changed.httpBody = try bytes(["ownerUserId":scope.owner,"target":["entityKind":"message","folder":"sent","id":"draft-1","addressId":"address","domainId":"domain"]])
    #expect(!transport.permits(changed,response:valid,origin:origin))

    let mode = Recovery.ModeProbe.request(origin)
    try Recovery.ModeProbe.inspect(mode,origin:origin)
    #expect(try Recovery.ModeProbe.parse(envelope(["version":1,"ownerUserId":scope.owner,"schemaVersion":56,"mode":"real-v2"]),owner:scope.owner) == 56)
    for invalid in [52 as Any,57,true,"56"] {
        #expect(throws:(any Error).self) {
            try Recovery.ModeProbe.parse(envelope(["version":1,"ownerUserId":scope.owner,"schemaVersion":invalid,"mode":"real-v2"]),owner:scope.owner)
        }
    }
}

@Test func failedRecoveryActiveDetailBoundedRouteAndHeaders() throws {
    let transport = Recovery.ActiveDetailTransport.self
    let url = origin.url.appending(path:"/api/workspace/drafts/draft-1").appending(queryItems:[.init(name:"active",value:"1")])
    let request = URLRequest(url:url)
    #expect(transport.handles(request))
    try transport.inspect(request,origin:origin)
    let headers = ["Content-Type":"application/json","Cache-Control":"private, no-store","Content-Length":"524288"]
    let response = try #require(HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:headers))
    try transport.validateSuccess(response,request:request)
    for fields in [["Content-Length":"524289"],["Content-Type":"text/html"],["Cache-Control":"public, no-store"],["Cache-Control":"private"],
                   ["Content-Range":"bytes 1-2/3"]] {
        let other = try #require(HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:headers.merging(fields){_,b in b}))
        #expect(throws:(any Error).self) { try transport.validateSuccess(other,request:request) }
    }
    let error = try #require(HTTPURLResponse(url:url,statusCode:409,httpVersion:"HTTP/1.1",headerFields:headers))
    #expect(throws:(any Error).self) { try transport.validateSuccess(error,request:request) }
    for bad in ["https://failed-recovery-session.invalid:9443/api/workspace/drafts/draft-1?active=1&active=1",
                "https://failed-recovery-session.invalid:9443/api/workspace/drafts/draft-1?active=2",
                "https://failed-recovery-session.invalid:9443/api/workspace/drafts/%64raft-1?active=1",
                "https://foreign.invalid/api/workspace/drafts/draft-1?active=1"] {
        let candidate = URLRequest(url:URL(string:bad)!)
        #expect(transport.handles(candidate))
        #expect(throws:(any Error).self) { try transport.inspect(candidate,origin:origin) }
    }
    for old in ["/api/workspace/drafts/draft-1","/api/workspace/drafts/draft-1/text","/api/workspace/mailbox"] {
        #expect(!transport.handles(URLRequest(url:origin.url.appending(path:old))))
    }
    var bad = request;bad.httpMethod = "POST"
    #expect(throws:(any Error).self) { try transport.inspect(bad,origin:origin) }
    bad = request;bad.setValue("bytes=0-1",forHTTPHeaderField:"Range")
    #expect(throws:(any Error).self) { try transport.inspect(bad,origin:origin) }
}

#endif
