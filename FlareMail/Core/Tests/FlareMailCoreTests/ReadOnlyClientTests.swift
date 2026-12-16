import Foundation
import Testing
import FlareMailCore

private let origin = URL(string: "https://mail.demo.example")!

@Test func fixtureMailboxPreservesOpaqueCursorAndDecodesSummary() async throws {
    let api = try ReadOnlyClient(origin: origin) { url in
        #expect(url.absoluteString == "https://mail.demo.example/api/workspace/mailbox?folder=sent&cursor=a%2Bb/c%3D")
        return .init(status: 200, data: Data("""
            {"ok":true,"requestId":"synthetic","data":{"page":{"messages":[{"id":"m-1","fromName":"Synthetic","fromEmail":"sender@demo.example","toEmail":"reader@demo.example","subject":"Test","preview":"Test","sentAt":"2025-01-02T03:04:05.000Z","read":false}],"nextCursor":"next","hasMore":true}}}
            """.utf8))
    }
    let page = try await api.mailbox(.sent, cursor: "a+b/c=")
    #expect(page.messages.first?.id == "m-1")
    #expect(page.nextCursor == "next")
    #expect(page.hasMore)
}

@Test func fixtureArchiveRequestPreservesScopeCursorAndEncodedQuery() async throws {
    let api = try ReadOnlyClient(origin: origin) { url in
        #expect(url.absoluteString == "https://mail.demo.example/api/workspace/mailbox?folder=archive&cursor=a%2Bb/c%3D&q=C%2B%2B%20%E9%82%AE%E4%BB%B6%26%23")
        return .init(status: 200, data: Data(#"{"ok":true,"data":{"page":{"messages":[],"nextCursor":null,"hasMore":false}}}"#.utf8))
    }
    let page = try await api.mailbox(.archive, cursor: "a+b/c=", query: " \tC++ 邮件&#\n")
    #expect(page.messages.isEmpty)
}

@Test func fixtureMailboxOmitsBlankQuery() async throws {
    let api = try ReadOnlyClient(origin: origin) { url in
        #expect(url.absoluteString == "https://mail.demo.example/api/workspace/mailbox?folder=inbox")
        return .init(status: 200, data: Data(#"{"ok":true,"data":{"page":{"messages":[],"nextCursor":null,"hasMore":false}}}"#.utf8))
    }
    _ = try await api.mailbox(.inbox, query: " \n\t ")
}

@Test func fixtureBodyUsesPlainTextEndpointAndIgnoresAttachmentURL() async throws {
    let api = try ReadOnlyClient(origin: origin) { url in
        #expect(url.path == "/api/workspace/messages/m-1/body")
        return .init(status: 200, data: Data(#"{"ok":true,"data":{"body":"<p>literal</p>","html":"ignored","attachments":[{"downloadUrl":"https://ignored.example"}]}}"#.utf8))
    }
    #expect(try await api.body(messageID: "m-1") == "<p>literal</p>")
}

@Test func refusesUnsafeOriginsAndMessagePathSegments() async throws {
    for input in ["http://demo.example", "https://u:p@demo.example", "https://demo.example/path", "https://demo.example?x=y"] {
        #expect(throws: ReadOnlyClient.Failure.invalidOrigin) {
            try ReadOnlyClient(origin: URL(string: input)!) { _ in throw ReadOnlyClient.Failure.invalidResponse }
        }
    }
    let api = try ReadOnlyClient(origin: origin) { _ in
        Issue.record("Invalid ID must not dispatch")
        return .init(status: 200, data: Data())
    }
    for id in ["../m", "m%2Fm", "", "..", "a?b"] {
        await #expect(throws: ReadOnlyClient.Failure.invalidMessageID) { try await api.body(messageID: id) }
    }
}

@Test func rejectsAuthDenialsRedirectsAndNonJSON() async throws {
    let cases: [(Int, ReadOnlyClient.Failure)] = [
        (401, .authorizationRequired), (403, .authorizationRequired),
        (404, .notFound), (302, .unexpectedStatus(302)), (200, .invalidResponse)
    ]
    for (status, failure) in cases {
        let api = try ReadOnlyClient(origin: origin) { _ in .init(status: status, data: Data("<html>".utf8)) }
        await #expect(throws: failure) { try await api.mailbox(.inbox) }
    }
}
