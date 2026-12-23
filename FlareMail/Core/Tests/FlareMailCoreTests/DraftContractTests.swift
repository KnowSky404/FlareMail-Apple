#if FLAREMAIL_LOOPBACK_DRAFT_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor DraftFixture {
    var signedIn = false
    var count = 0
    let origin: URL
    let delay: Bool
    var waiting: CheckedContinuation<Void, Never>?
    init(_ origin: URL, delay: Bool = false) { self.origin = origin; self.delay = delay }
    func release() { waiting?.resume(); waiting = nil }
    func handle(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let path = try #require(request.url?.path)
        let method = request.httpMethod
        if path == "/api/workspace/session" {
            if method == "POST" { signedIn = true }
            if method == "DELETE" { signedIn = false }
            let body = Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8)
            return .init(status: 200, body: body)
        }
        #expect(path == "/api/workspace/drafts" && method == "POST" && signedIn)
        #expect(request.value(forHTTPHeaderField: "Origin") == origin.absoluteString)
        let bytes = try #require(request.httpBody)
        let payload = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        count += 1
        #expect(payload["overwrite"] == nil && payload["senderAddressId"] == nil)
        #expect(payload["attachmentRevision"] as? Int == 0)
        if delay { await withCheckedContinuation { waiting = $0 } }
        if count == 1 {
            #expect(payload["draftId"] == nil && payload["expectedUpdatedAt"] == nil)
            return .init(status: 200, body: Data(#"{"ok":true,"data":{"message":{"id":"draft-local","sentAt":"2026-12-22T00:00:00.001Z"},"bodyRevision":null,"attachments":[],"attachmentRevision":0}}"#.utf8))
        }
        #expect(payload["draftId"] as? String == "draft-local")
        #expect(payload["expectedUpdatedAt"] as? String == "2026-12-22T00:00:00.001Z")
        return .init(status: 409, body: Data(#"{"ok":false,"error":{"code":"DRAFT_CONFLICT"}}"#.utf8))
    }
}

@Test func explicitLoopbackDraftUsesRevisionWithoutOverwriting() async throws {
    let origin = try #require(URL(string: "https://127.0.0.1:42781"))
    let fixture = DraftFixture(origin)
    let session = try PREPasswordSession(origin: origin) { try await fixture.handle($0) }
    try await session.signIn(username: "test", password: "fixture")
    #expect(await fixture.count == 0)
    let draft = try await session.saveDraftExplicitly(subject: "Synthetic", body: "First version")
    #expect(draft.id == "draft-local")
    await #expect(throws: PREPasswordSession.DraftSaveFailure.conflict) {
        try await session.saveDraftExplicitly(subject: "Synthetic", body: "Second version")
    }
    await #expect(throws: PREPasswordSession.DraftSaveFailure.indeterminate) {
        try await session.saveDraftExplicitly(subject: "Synthetic", body: "Do not retry")
    }
    try await session.signOut()
    await #expect(throws: PREPasswordSession.DraftSaveFailure.unauthorized) {
        try await session.saveDraftExplicitly(subject: "Synthetic", body: "Retired")
    }
    #expect(await fixture.count == 2)
    let other = try PREPasswordSession(origin: try #require(URL(string: "https://hosted.invalid"))) { _ in
        Issue.record("A hosted origin must not dispatch")
        throw CancellationError()
    }
    await #expect(throws: PREPasswordSession.DraftSaveFailure.unsupported) {
        try await other.saveDraftExplicitly(subject: "", body: "")
    }
}

@Test(.timeLimit(.minutes(1))) func lateSaveCannotRestoreRetiredSession() async throws {
    let origin = try #require(URL(string: "https://127.0.0.1:42782"))
    let fixture = DraftFixture(origin, delay: true)
    let session = try PREPasswordSession(origin: origin) { try await fixture.handle($0) }
    try await session.signIn(username: "test", password: "fixture")
    let save = Task { try await session.saveDraftExplicitly(subject: "Synthetic", body: "Delayed") }
    while await fixture.waiting == nil { await Task.yield() }
    try await session.signOut()
    await fixture.release()
    await #expect(throws: PREPasswordSession.DraftSaveFailure.retired) { try await save.value }
    #expect(await fixture.count == 1)
}
#endif
