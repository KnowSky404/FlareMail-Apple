import Foundation
import Testing
@testable import FlareMailCore

private enum PresentationFixture {
    static let page = response("""
        {"ok":true,"data":{"page":{"folder":"inbox","messages":[
          {"id":"email:first","source":"inbound","folder":"inbox","fromName":"Test","fromEmail":"one@example.test","toEmail":"me@example.test","subject":"First","preview":"","sentAt":"2026-01-01","read":true},
          {"id":"email:second","source":"inbound","folder":"inbox","fromName":"Test","fromEmail":"two@example.test","toEmail":"me@example.test","subject":"Second","preview":"","sentAt":"2026-01-01","read":true}
        ],"nextCursor":null,"hasMore":false}}}
        """)
    static let sentPage = response("""
        {"ok":true,"data":{"page":{"folder":"sent","messages":[
          {"id":"sent-1","source":"workspace","folder":"sent","fromName":"Test","fromEmail":"me@example.test","toEmail":"one@example.test","subject":"Sent","preview":"","sentAt":"2026-01-01","read":true}
        ],"nextCursor":null,"hasMore":false}}}
        """)
    static let expired = ReadOnlyClient.Response(status: 401, data: Data())
    static func response(_ payload: String) -> ReadOnlyClient.Response {
        .init(status: 200, data: Data(payload.utf8))
    }
    static func detail(_ text: String, envelope: String = "me@example.test") -> ReadOnlyClient.Response {
        response(#"{"ok":true,"data":{"detail":{"body":"\#(text)","envelopeRecipient":"\#(envelope)","toAddresses":[{"email":"\#(envelope)"}]}}}"#)
    }
    @MainActor static func model(
        beforeApply: (@MainActor () async -> Void)? = nil,
        _ get: @escaping ReadOnlyClient.AuthorizedGET
    ) throws -> OfflineReadPresentation {
        let origin = URL(string: "https://mail.example.test")!
        let client = try ReadOnlyClient(
            origin: origin,
            ownerID: "fixture-owner",
            session: .authorized(
                origin: origin, ownerID: "fixture-owner",
                capabilities: [.mailbox, .inboundDetail, .sentBody], expiresAt: .distantFuture
            ), authorizedGET: get
        )
        return OfflineReadPresentation(client: client, beforeApply: beforeApply)
    }
}

@MainActor @Test(.timeLimit(.minutes(1)), arguments: [false, true])
func delayedSelectionCannotOverwriteNewerBodyAndExpiryClearsPresentation(expired: Bool) async throws {
    let entered = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let model = try PresentationFixture.model { url in
        switch url.path {
        case "/api/workspace/mailbox": return PresentationFixture.page
        case "/api/workspace/messages/email:first/detail":
            entered.continuation.finish()
            for await _ in release.stream {}
            return expired ? PresentationFixture.expired : PresentationFixture.detail("First text", envelope: "first-alias@example.test")
        case "/api/workspace/messages/email:second/detail":
            return PresentationFixture.detail("Second text", envelope: "second-alias@example.test")
        default: throw ReadOnlyClient.Failure.invalidResponse
        }
    }
    await model.load(.inbox)
    let first = Task { await model.open(row: 0) }
    defer {
        first.cancel()
        release.continuation.finish()
    }
    for await _ in entered.stream {}
    await model.open(row: 1)
    #expect(model.selection == 1)
    #expect(model.body == "Second text")
    #expect(model.envelopeRecipient == "second-alias@example.test")
    #expect(model.recipientMetadata.to?.map(\.email) == ["second-alias@example.test"])
    release.continuation.finish()
    await first.value
    if expired {
        guard case .signedOut = model.state else { Issue.record("Expected sign-out"); return }
        #expect(model.page == nil)
        #expect(model.selection == nil)
        #expect(model.body == nil)
        #expect(model.envelopeRecipient == nil)
        #expect(model.recipientMetadata == .unavailable)
        await model.load(.inbox)
        #expect(model.page == nil)
    } else {
        #expect(model.selection == 1)
        #expect(model.body == "Second text")
        #expect(model.envelopeRecipient == "second-alias@example.test")
        #expect(model.recipientMetadata.to?.map(\.email) == ["second-alias@example.test"])
    }
}

@MainActor @Test
func opensSentTextAndClearsItOnExplicitSignOut() async throws {
    let model = try PresentationFixture.model { url in
        switch url.path {
        case "/api/workspace/mailbox": return PresentationFixture.sentPage
        case "/api/workspace/messages/sent-1/body":
            return PresentationFixture.response(#"{"ok":true,"data":{"body":"Sent text"}}"#)
        default: throw ReadOnlyClient.Failure.invalidResponse
        }
    }
    await model.load(.sent)
    await model.open(row: 0)
    #expect(model.body == "Sent text")
    #expect(model.envelopeRecipient == nil && model.recipientMetadata == .unavailable)
    await model.signOut()
    #expect(model.page == nil)
    #expect(model.selection == nil)
    #expect(model.body == nil)
    guard case .signedOut = model.state else { Issue.record("Expected sign-out"); return }
}


@MainActor @Test(.timeLimit(.minutes(1)), arguments: [false, true])
func cancellationAfterClientSuccessOnlySettlesCurrentPresentation(superseded: Bool) async throws {
    let entered = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    var suspendNext = false
    let model = try PresentationFixture.model(beforeApply: {
        guard suspendNext else { return }
        suspendNext = false
        entered.continuation.finish()
        for await _ in release.stream {}
    }) { url in
        switch url.path {
        case "/api/workspace/mailbox": return PresentationFixture.page
        case "/api/workspace/messages/email:first/detail": return PresentationFixture.detail("First text")
        case "/api/workspace/messages/email:second/detail": return PresentationFixture.detail("Second text")
        default: throw ReadOnlyClient.Failure.invalidResponse
        }
    }
    await model.load(.inbox)
    suspendNext = true
    let first = Task { await model.open(row: 0) }
    defer {
        first.cancel()
        release.continuation.finish()
    }
    for await _ in entered.stream {}
    if superseded {
        await model.open(row: 1)
        #expect(model.body == "Second text")
    }
    first.cancel()
    release.continuation.finish()
    await first.value
    #expect(model.page?.messages.count == 2)
    guard case .ready = model.state else { Issue.record("Expected ready"); return }
    #expect(model.selection == (superseded ? 1 : nil))
    #expect(model.body == (superseded ? "Second text" : nil))
    #expect(superseded ? model.recipientMetadata.to?.map(\.email) == ["me@example.test"] : model.recipientMetadata == .unavailable)
}

private func continuationPage(_ ids: [String], next: String?) -> ReadOnlyClient.Response {
    let rows: [[String: Any]] = ids.map { id in
        ["id": "email:" + id, "folder": "inbox", "source": "inbound", "fromName": "Fixture",
         "fromEmail": "from@example.test", "toEmail": "to@example.test", "subject": id,
         "preview": "", "sentAt": "2026-01-01", "read": true]
    }
    let page: [String: Any] = ["folder": "inbox", "messages": rows,
                               "nextCursor": next as Any? ?? NSNull(), "hasMore": next != nil]
    return .init(status: 200, data: try! JSONSerialization.data(withJSONObject:
        ["ok": true, "data": ["page": page]]))
}

@MainActor @Test func continuationPreservesOpaqueCursorQueryAndDeduplicatesRows() async throws {
    let expected = "next+=/ %"
    let model = try PresentationFixture.model { url in
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let params = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(params["q"] == "synthetic+search")
        if let cursor = params["cursor"] {
            #expect(cursor == expected)
            return continuationPage(["a", "b"], next: nil)
        }
        return continuationPage(["a"], next: expected)
    }
    await model.load(.inbox, query: "synthetic+search")
    await model.loadMore()
    #expect(model.page?.messages.map(\.id) == ["email:a", "email:b"])
    #expect(model.page?.hasMore == false)
}

@MainActor @Test(arguments: [false, true])
func continuationFailureNeverPublishesStaleOrLoopingRows(expires: Bool) async throws {
    let model = try PresentationFixture.model { url in
        if url.query?.contains("cursor=") == true {
            return expires ? PresentationFixture.expired : continuationPage(["unexpected"], next: "same")
        }
        return continuationPage(["retained"], next: "same")
    }
    await model.load(.inbox)
    await model.loadMore()
    if expires {
        guard case .signedOut = model.state else { Issue.record("Expected sign out"); return }
        #expect(model.page == nil)
    } else {
        guard case .failed(.invalidResponse) = model.state else {
            Issue.record("Expected invalid repeated cursor")
            return
        }
        #expect(model.page?.messages.map(\.id) == ["email:retained"])
        #expect(!model.canLoadMore)
    }
}

@MainActor @Test(.timeLimit(.minutes(1)))
func continuationAfterLogoutCannotRestoreTheRetiredMailbox() async throws {
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let model = try PresentationFixture.model { url in
        if url.query?.contains("cursor=") == true {
            started.continuation.finish()
            for await _ in release.stream {}
            return continuationPage(["retired"], next: nil)
        }
        return continuationPage(["before"], next: "next")
    }
    await model.load(.inbox)
    let request = Task { await model.loadMore() }
    defer {
        request.cancel()
        release.continuation.finish()
    }
    for await _ in started.stream {}
    await model.signOut()
    release.continuation.finish()
    await request.value
    #expect(model.page == nil)
    guard case .signedOut = model.state else { Issue.record("Expected retired state"); return }
}

@MainActor @Test func transientPageFailureCanRetryTheSameCursor() async throws {
    let dispatches = RetryCounter()
    let model = try PresentationFixture.model { url in
        guard url.query?.contains("cursor=") == true else {
            return continuationPage(["before"], next: "next")
        }
        if await dispatches.first() { return .init(status: 503, data: Data()) }
        return continuationPage(["after"], next: nil)
    }
    await model.load(.inbox)
    await model.loadMore()
    #expect(model.canLoadMore)
    #expect(model.page?.messages.map(\.id) == ["email:before"])
    await model.loadMore()
    #expect(model.page?.messages.map(\.id) == ["email:before", "email:after"])
    #expect(!model.canLoadMore)
}

private actor RetryCounter {
    private var count = 0
    func first() -> Bool { count += 1; return count == 1 }
}
