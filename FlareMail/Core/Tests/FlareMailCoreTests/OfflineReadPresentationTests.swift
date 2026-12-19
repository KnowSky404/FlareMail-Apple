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
    static func detail(_ text: String) -> ReadOnlyClient.Response {
        response(#"{"ok":true,"data":{"detail":{"body":"\#(text)","envelopeRecipient":"me@example.test"}}}"#)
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
            return expired ? PresentationFixture.expired : PresentationFixture.detail("First text")
        case "/api/workspace/messages/email:second/detail":
            return PresentationFixture.detail("Second text")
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
    release.continuation.finish()
    await first.value
    if expired {
        guard case .signedOut = model.state else { Issue.record("Expected sign-out"); return }
        #expect(model.page == nil)
        #expect(model.selection == nil)
        #expect(model.body == nil)
        await model.load(.inbox)
        #expect(model.page == nil)
    } else {
        #expect(model.selection == 1)
        #expect(model.body == "Second text")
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
}
