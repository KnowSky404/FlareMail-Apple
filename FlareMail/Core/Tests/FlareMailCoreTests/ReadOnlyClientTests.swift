import Foundation
import Testing
@testable import FlareMailCore

private let origin = URL(string: "https://mail.demo.example")!
private let owner = "owner-1"
private typealias Failure = ReadOnlyClient.Failure

private func authorized(
    instance: URL = origin, ownerID: String = owner,
    capabilities: Set<ReadOnlyClient.Capability> = [.mailbox, .inboundDetail, .sentBody],
    expiresAt: Date = .distantFuture
) -> ReadOnlyClient.Session {
    .authorized(origin: instance, ownerID: ownerID, capabilities: capabilities, expiresAt: expiresAt)
}

private func client(
    _ session: ReadOnlyClient.Session = authorized(), get: @escaping ReadOnlyClient.AuthorizedGET
) throws -> ReadOnlyClient {
    try ReadOnlyClient(origin: origin, ownerID: owner, session: session, authorizedGET: get)
}

private func response(_ json: String) -> ReadOnlyClient.Response {
    .init(status: 200, data: Data(json.utf8))
}

private func page(_ folder: ReadOnlyClient.Mailbox, id: String, source: String) -> ReadOnlyClient.Response {
    let rowFolder = folder == .archive ? "inbox" : folder.rawValue
    return response("""
        {"ok":true,"requestId":"synthetic","data":{"page":{"folder":"\(folder.rawValue)","messages":[
          {"id":"\(id)","folder":"\(rowFolder)","source":"\(source)","fromName":"Synthetic",
           "fromEmail":"sender@demo.example","toEmail":"reader@demo.example","subject":"Test",
           "preview":"Test","sentAt":"2025-01-02T03:04:05.000Z","read":false}
        ],"nextCursor":"next","hasMore":true}}}
        """)
}

private let detail = response("""
    {"ok":true,"data":{"detail":{"body":"Inbound","messageId":"<header@demo.example>",
      "envelopeRecipient":"alias@demo.example","recipientAddressId":"address-1",
      "toAddresses":[{"email":"other@demo.example"}],"hasHtml":true,
      "attachments":[{"downloadUrl":"https://ignored.example"}]}}}
    """)
private let body = response(#"{"ok":true,"data":{"body":"<p>literal</p>","html":"ignored","attachments":[]}}"#)

@Test func fixtureMailboxPreservesOpaqueCursorAndReadsOnlyWorkspaceSentBody() async throws {
    let api = try client { url in
        if url.path == "/api/workspace/mailbox" {
            #expect(url.absoluteString == "https://mail.demo.example/api/workspace/mailbox?folder=sent&cursor=a%2Bb/c%3D")
            return page(.sent, id: "m-1", source: "workspace")
        }
        #expect(url.absoluteString == "https://mail.demo.example/api/workspace/messages/m-1/body")
        return body
    }
    let result = try await api.mailbox(.sent, cursor: "a+b/c=")
    let sent = try #require(result.messages.first)
    #expect(sent.id == "m-1")
    #expect(result.nextCursor == "next")
    #expect(result.hasMore)
    #expect(try await api.sentBody(for: sent).body == "<p>literal</p>")
    await #expect(throws: Failure.unsupported) { try await api.inboundDetail(for: sent) }
}

@Test func fixtureArchivePreservesScopeAndReadsOwnedInboundDetail() async throws {
    let api = try client { url in
        if url.path == "/api/workspace/mailbox" {
            #expect(url.absoluteString == "https://mail.demo.example/api/workspace/mailbox?folder=archive&cursor=a%2Bb/c%3D&q=C%2B%2B%20%E9%82%AE%E4%BB%B6%26%23")
            return page(.archive, id: "email:m-1", source: "inbound")
        }
        #expect(url.absoluteString == "https://mail.demo.example/api/workspace/messages/email%3Am-1/detail")
        return detail
    }
    let result = try await api.mailbox(.archive, cursor: "a+b/c=", query: " \tC++ 邮件&#\n")
    let inbound = try #require(result.messages.first)
    let value = try await api.inboundDetail(for: inbound)
    #expect(value.body == "Inbound")
    #expect(value.envelopeRecipient == "alias@demo.example")
    #expect(value.recipientAddressId == "address-1")
    await #expect(throws: Failure.unsupported) { try await api.sentBody(for: inbound) }
}

@Test func fixtureMailboxOmitsBlankQueryAndDoesNotGuessWorkspaceInboxRoute() async throws {
    let api = try client { url in
        #expect(url.absoluteString == "https://mail.demo.example/api/workspace/mailbox?folder=inbox")
        return page(.inbox, id: "m-2", source: "workspace")
    }
    let result = try await api.mailbox(.inbox, query: " \n\t ")
    let row = try #require(result.messages.first)
    await #expect(throws: Failure.unsupported) { try await api.inboundDetail(for: row) }
    await #expect(throws: Failure.unsupported) { try await api.sentBody(for: row) }
}

@Test func rejectsSwappedEnvelopesAndMismatchedPages() async throws {
    let api = try client { url in
        switch url.path {
        case "/api/workspace/mailbox":
            return url.query == "folder=sent" ? page(.sent, id: "s", source: "workspace")
                : page(.inbox, id: "email:i", source: "inbound")
        case "/api/workspace/messages/email:i/detail": return body
        default: return detail
        }
    }
    let inbox = try await api.mailbox(.inbox)
    let sent = try await api.mailbox(.sent)
    await #expect(throws: Failure.invalidResponse) { try await api.inboundDetail(for: inbox.messages[0]) }
    await #expect(throws: Failure.invalidResponse) { try await api.sentBody(for: sent.messages[0]) }
    await #expect(throws: Failure.invalidResponse) { try await api.mailbox(.archive) }
}

@Test func refusesUnsafeOriginsAndMessagePathSegments() async throws {
    for input in ["http://demo.example", "https://u:p@demo.example", "https://demo.example/path", "https://demo.example?x=y"] {
        #expect(throws: Failure.invalidOrigin) {
            try ReadOnlyClient(origin: URL(string: input)!, ownerID: owner, session: .signedOut) { _ in body }
        }
    }
    for id in ["../m", "m%2Fm", "", "..", "a?b", "email:m", String(repeating: "a", count: 129)] {
        let api = try client { url in
            #expect(url.path == "/api/workspace/mailbox")
            return url.query == "folder=sent" ? page(.sent, id: id, source: "workspace")
                : page(.inbox, id: "email:" + id, source: "inbound")
        }
        let sent = try await api.mailbox(.sent)
        let inbox = try await api.mailbox(.inbox)
        await #expect(throws: Failure.invalidMessageID) { try await api.sentBody(for: sent.messages[0]) }
        await #expect(throws: Failure.invalidMessageID) { try await api.inboundDetail(for: inbox.messages[0]) }
    }
}

@Test func sessionAndCapabilitiesGuardEveryReadBeforeDispatch() async throws {
    let cases: [(ReadOnlyClient.Session, Failure)] = [
        (.signedOut, .authorizationRequired), (.denied, .authorizationDenied), (.unsupported, .unsupported),
        (authorized(expiresAt: .distantPast), .authorizationRequired),
        (authorized(ownerID: "other"), .authorizationDenied),
        (authorized(instance: URL(string: "https://other.demo.example")!), .authorizationDenied),
        (authorized(capabilities: [.sentBody]), .unsupported)
    ]
    for (session, failure) in cases {
        let api = try client(session) { _ in
            Issue.record("Blocked session must not dispatch")
            return body
        }
        await #expect(throws: failure) { try await api.mailbox(.inbox) }
    }

    let api = try client(authorized(capabilities: [.mailbox])) { url in
        #expect(url.path == "/api/workspace/mailbox")
        return url.query == "folder=sent" ? page(.sent, id: "s", source: "workspace")
            : page(.inbox, id: "email:i", source: "inbound")
    }
    let sent = try await api.mailbox(.sent)
    let inbox = try await api.mailbox(.inbox)
    await #expect(throws: Failure.unsupported) { try await api.sentBody(for: sent.messages[0]) }
    await #expect(throws: Failure.unsupported) { try await api.inboundDetail(for: inbox.messages[0]) }
    await api.invalidate()
    await #expect(throws: Failure.authorizationRequired) { try await api.sentBody(for: sent.messages[0]) }
    let replacement = try client { _ in
        Issue.record("A new session cannot reuse old rows")
        return detail
    }
    await #expect(throws: Failure.authorizationDenied) { try await replacement.inboundDetail(for: inbox.messages[0]) }
}

@Test func distinguishesAuthorizationRetryAndInvalidResponses() async throws {
    let cases: [(Int, Failure)] = [
        (401, .authorizationRequired), (403, .authorizationDenied), (404, .notFound),
        (429, .retryableFailure), (503, .retryableFailure), (409, .unexpectedStatus(409)),
        (302, .unexpectedStatus(302)), (200, .invalidResponse)
    ]
    for (status, failure) in cases {
        let api = try client { _ in .init(status: status, data: Data("<html>".utf8)) }
        await #expect(throws: failure) { try await api.mailbox(.inbox) }
    }
    let offline = try client { _ in throw URLError(.notConnectedToInternet) }
    await #expect(throws: Failure.retryableFailure) { try await offline.mailbox(.inbox) }
    let cancelled = try client { _ in throw CancellationError() }
    await #expect(throws: Failure.cancelled) { try await cancelled.mailbox(.inbox) }
    let untrusted = try client { _ in throw URLError(.serverCertificateUntrusted) }
    await #expect(throws: Failure.transportFailure) { try await untrusted.mailbox(.inbox) }
}

@Test func inboundRequiresSuccessfulDetailWithEnvelopeRecipient() async throws {
    for json in [
        #"{"ok":false,"data":{"detail":{"body":"text","envelopeRecipient":"alias@demo.example"}}}"#,
        #"{"ok":true,"data":{"detail":{"body":"text","deliveredTo":"other@demo.example"}}}"#,
        #"{"ok":true,"data":{"detail":{"html":"ignored","envelopeRecipient":"alias@demo.example"}}}"#
    ] {
        let api = try client { url in
            url.path == "/api/workspace/mailbox" ? page(.inbox, id: "email:i", source: "inbound") : response(json)
        }
        let inbox = try await api.mailbox(.inbox)
        await #expect(throws: Failure.invalidResponse) { try await api.inboundDetail(for: inbox.messages[0]) }
    }
}

@Test func expiredSessionBlocksFurtherRequests() async throws {
    let api = try client { url in
        #expect(url.query == "folder=inbox")
        return .init(status: 401, data: Data())
    }
    await #expect(throws: Failure.authorizationRequired) { try await api.mailbox(.inbox) }
    await #expect(throws: Failure.authorizationRequired) { try await api.mailbox(.sent) }
}

@Test func invalidateDiscardsAnInFlightResponse() async throws {
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let api = try client { _ in
        started.continuation.yield()
        for await _ in release.stream { break }
        return page(.inbox, id: "email:i", source: "inbound")
    }
    let request = Task { try await api.mailbox(.inbox) }
    for await _ in started.stream { break }
    await api.invalidate()
    release.continuation.finish()
    await #expect(throws: Failure.authorizationRequired) { try await request.value }
}

// Every access to the mutable fixture time is guarded by this lock.
private final class FixtureClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: Date

    init(_ time: Date) { self.time = time }
    func read() -> Date { lock.withLock { time } }
    func set(_ time: Date) { lock.withLock { self.time = time } }
}

@Test(arguments: [false, true])
func inFlightTransportCannotOutliveTheSessionExpiry(transportFails: Bool) async throws {
    let start = Date(timeIntervalSince1970: 1_000)
    let deadline = start.addingTimeInterval(1)
    let clock = FixtureClock(start)
    let entered = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let api = try ReadOnlyClient(
        origin: origin, ownerID: owner, session: authorized(expiresAt: deadline),
        now: { clock.read() }
    ) { _ in
        entered.continuation.yield()
        for await _ in release.stream { break }
        if transportFails { throw URLError(.timedOut) }
        return page(.inbox, id: "email:i", source: "inbound")
    }

    let request = Task { try await api.mailbox(.inbox) }
    for await _ in entered.stream { break }
    clock.set(deadline)
    release.continuation.finish()

    // An otherwise valid payload or retryable transport error cannot mask expiry.
    await #expect(throws: Failure.authorizationRequired) { try await request.value }
    await #expect(throws: Failure.authorizationRequired) { try await api.mailbox(.inbox) }
}

@Test func syntheticReadLifecycleRequiresFreshScopedRowsAfterSignOut() async throws {
    let signedOut = try client(.signedOut) { _ in
        Issue.record("Signed-out reads must not reach the fixture")
        return detail
    }
    await #expect(throws: Failure.authorizationRequired) { try await signedOut.mailbox(.inbox) }

    let first = try client { url in
        switch url.path {
        case "/api/workspace/mailbox": return page(.inbox, id: "email:m-1", source: "inbound")
        case "/api/workspace/messages/email:m-1/detail": return detail
        default:
            Issue.record("Unexpected fixture path")
            return .init(status: 404, data: Data())
        }
    }
    let oldRow = try #require(try await first.mailbox(.inbox).messages.first)
    #expect(try await first.inboundDetail(for: oldRow).body == "Inbound")
    await first.invalidate()
    await #expect(throws: Failure.authorizationRequired) { try await first.mailbox(.inbox) }
    await #expect(throws: Failure.authorizationRequired) { try await first.inboundDetail(for: oldRow) }

    // Even the same owner must get a newly scoped row from a new session.
    let second = try client { url in
        switch url.path {
        case "/api/workspace/mailbox": return page(.inbox, id: "email:m-1", source: "inbound")
        case "/api/workspace/messages/email:m-1/detail":
            return response(#"{"ok":true,"data":{"detail":{"body":"Fresh","envelopeRecipient":"alias@demo.example","hasHtml":false}}}"#)
        default:
            Issue.record("Unexpected fixture path")
            return .init(status: 404, data: Data())
        }
    }
    await #expect(throws: Failure.authorizationDenied) { try await second.inboundDetail(for: oldRow) }
    let freshRow = try #require(try await second.mailbox(.inbox).messages.first)
    #expect(try await second.inboundDetail(for: freshRow).body == "Fresh")
}
