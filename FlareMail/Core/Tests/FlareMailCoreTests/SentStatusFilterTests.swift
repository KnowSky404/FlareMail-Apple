#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor StatusServer {
    private var signedIn = false
    private let mode: String
    var requests: [String] = []
    init(_ mode: String = "") { self.mode = mode }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "status.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil)
        let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let status = params.first(where: { $0.name == "status" })?.value else {
            #expect(url.path == "/api/workspace/mailbox" || url.path == "/api/workspace/mailbox/metrics")
            let value = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: value.status, body: value.data)
        }
        #expect(url.path == "/api/workspace/mailbox")
        requests.append(url.query ?? "")
        if mode == "unsupported" || mode == "expired" {
            return .init(status: mode == "expired" ? 401 : 400, body: Data())
        }
        let query = params.first(where: { $0.name == "q" })?.value ?? ""
        let more = !params.contains { $0.name == "cursor" }
        let row: [String: Any] = [
            "id": more ? "first" : "second", "folder": "sent", "source": "workspace",
            "fromName": "A", "fromEmail": "a@example.invalid", "toEmail": "b@example.invalid",
            "subject": "Test", "preview": "", "read": true, "sentAt": "2026-05-01T12:00:00Z",
            "deliveryStatus": mode == "row" ? "queued" : status, "body": mode == "body" ? "private" : ""
        ]
        var page: [String: Any] = [
            "folder": "sent", "category": "all", "identityFilter": NSNull(), "query": query, "filter": "all",
            "deliveryStatus": status, "messages": [row], "limit": 40, "hasMore": more,
            "nextCursor": more ? "next_2" as Any : NSNull() as Any
        ]
        switch mode {
        case "legacy": page.removeValue(forKey: "deliveryStatus")
        case "status": page["deliveryStatus"] = "delayed"
        case "query": page["query"] = "unexpected"
        case "filter": page["filter"] = "attention"
        case "folder": page["folder"] = "inbox"
        case "category": page["category"] = "updates"
        case "scope": page["identityFilter"] = ["kind": "address", "id": "other"]
        case "cursor": page["nextCursor"] = "cursor&q=other"
        case "repeat": page["nextCursor"] = "next_2"; page["hasMore"] = true
        case "empty": page["messages"] = [] as [String]
        default: break
        }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": page]]))
    }
}

@MainActor private func statusInbox(_ mode: String = "") async throws -> (SelfHostedInbox, StatusServer, PREPasswordSession) {
    let server = StatusServer(mode)
    let origin = try SelfHostedOrigin("https://status.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await server.reply($0) }
    let inbox = SelfHostedInbox(origin: origin, session: session)
    await inbox.signIn(username: "fixture", password: "synthetic-only")
    try #require(inbox.status == .ready)
    return (inbox, server, session)
}

@Test @MainActor func sentStatusFiltersKeepQueryCursorAndFolder() async throws {
    let (model, server, _) = try await statusInbox()
    let reader = try #require(model.reader)
    await model.changeFilter(.delivered, in: .inbox)
    #expect(model.filter == .all)
    await model.show(.sent)
    await model.search("a+b", in: .sent)
    await model.changeFilter(.delivered, in: .sent)
    #expect(reader.page?.messages.first?.filteredStatus == .delivered)
    await model.loadMore(in: .sent, expectedSearch: "a+b", cursor: "next_2", expectedFilter: .failed)
    #expect(await server.requests.count == 1)
    await model.loadMore(in: .sent, expectedSearch: "a+b", cursor: "next_2", expectedFilter: .delivered)
    #expect(reader.page?.messages.map(\.id) == ["first", "second"])
    #expect(reader.canLoadMore == false)
    await model.changeFilter(.submitted, in: .sent)
    #expect(reader.page?.messages.map(\.id) == ["first"])
    #expect(reader.page?.messages.first?.filteredStatus == .submitted)
    await model.show(.archive)
    #expect(model.filter == .all && model.activeSearch == "a+b")
    let calls = await server.requests
    #expect(calls == ["folder=sent&status=delivered&q=a%2Bb", "folder=sent&status=delivered&cursor=next_2&q=a%2Bb",
                      "folder=sent&status=submitted&q=a%2Bb"])
}

@Test @MainActor func sentStatusFiltersDenyScopeDriftAndFallback() async throws {
    for mode in ["status", "row", "body", "legacy", "query", "filter", "folder", "category", "scope",
                 "cursor", "empty", "unsupported", "expired"] {
        let (model, server, _) = try await statusInbox(mode)
        await model.show(.sent)
        await model.changeFilter(.delivered, in: .sent)
        #expect(model.reader?.page == nil)
        #expect((model.reader == nil) == (mode == "expired"))
        #expect(await server.requests.count == 1)
    }
    let (model, _, _) = try await statusInbox("repeat")
    await model.show(.sent)
    await model.changeFilter(.failed, in: .sent)
    await model.loadMore(in: .sent, expectedSearch: "", cursor: "next_2", expectedFilter: .failed)
    #expect(model.reader?.canLoadMore == false)
}

@Test @MainActor func sentStatusFiltersKeepTransportNarrow() async throws {
    let (model, server, session) = try await statusInbox()
    for query in ["folder=inbox&status=sent", "folder=archive&status=queued", "folder=sent&filter=queued",
                  "folder=sent&status=draft", "folder=sent&status=unknown", "folder=sent&status=delivered&status=failed",
                  "folder=sent&filter=attention&status=failed", "folder=sent&status=failed&cursor=a%26b"] {
        let url = try #require(URL(string: "https://status.synthetic.example/api/workspace/mailbox?" + query))
        await #expect(throws: ReadOnlyClient.Failure.authorizationDenied) { try await session.authorizedRead(url) }
    }
    #expect(await server.requests.isEmpty)
    await model.show(.sent)
    for status in SentMetadata.Status.allCases {
        let selection = try #require(ReadOnlyClient.MailboxFilter(rawValue: status.rawValue))
        await model.changeFilter(selection, in: .sent)
        #expect(model.reader?.page?.messages.first?.filteredStatus == status)
    }
    #expect(await server.requests.count == 10)
}
#endif
