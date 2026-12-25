#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor CategoryServer {
    private let mode: String
    private var signedIn = false
    private(set) var requests: [String] = []
    private(set) var reads = 0
    init(_ mode: String) { self.mode = mode }

    func reply(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "categories.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        if url.path == "/api/workspace/mailbox/mutate" {
            reads += 1
            #expect(request.httpMethod == "POST" && request.value(forHTTPHeaderField: "Origin") == "https://categories.synthetic.example")
            let bytes = try #require(request.httpBody)
            let payload = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            #expect(payload.count == 3 && payload["action"] as? String == "read")
            #expect(payload["ids"] as? [String] == ["email:demo-inbound-second"])
            var scope = try #require(payload["scope"] as? [String: Any])
            #expect(scope.count == 4 && scope["identityFilter"] is NSNull)
            #expect(scope["section"] as? String == "inbox" && scope["threadScope"] as? String == "selected")
            #expect(scope["category"] as? String == "updates")
            if mode == "staleReceipt" { scope["category"] = "primary" }
            let result: [String: Any] = [
                "summaries": [["id": "email:demo-inbound-second", "source": "inbound", "folder": "inbox",
                               "read": true, "starred": true, "archivedAt": NSNull()]],
                "scope": scope, "movement": [], "metricsScope": ["identityFilter": NSNull()]
            ]
            return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["result": result]]))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil)
        let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { params.first { $0.name == name }?.value }
        guard let category = value("category") else {
            let response = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: response.status, body: response.data)
        }
        #expect(url.path == "/api/workspace/mailbox")
        requests.append(url.query ?? "")
        if mode == "expired" || mode == "unsupported" {
            return .init(status: mode == "expired" ? 401 : 400, body: Data())
        }
        let first = value("cursor") == nil
        let row: [String: Any] = [
            "folder": "inbox", "source": first ? "inbound" : "workspace",
            "id": first ? "email:demo-inbound-second" : "workspace-row",
            "subject": "Second test message", "fromName": "Second Test Sender",
            "fromEmail": "sender@demo.example", "toEmail": "reader@demo.example",
            "preview": "", "sentAt": "2026-01-01T10:00:00Z", "body": mode == "body" ? "unexpected" : "",
            "read": mode == "read", "starred": mode != "unstarred",
            "inboxCategory": mode == "row" ? "promotions" : category
        ]
        var page: [String: Any] = [
            "folder": "inbox", "filter": value("filter") ?? "all", "query": value("q") ?? "",
            "category": category, "deliveryStatus": NSNull(), "identityFilter": NSNull(),
            "messages": [row], "limit": 40, "hasMore": first,
            "nextCursor": first ? "cat_2" as Any : NSNull() as Any
        ]
        switch mode {
        case "legacy": page.removeValue(forKey: "category")
        case "category": page["category"] = "primary"
        case "status": page["deliveryStatus"] = "failed"
        case "filter": page["filter"] = "starred"
        case "query": page["query"] = "other"
        case "identity": page["identityFilter"] = ["kind": "domain", "id": "other"]
        case "cursor": page["nextCursor"] = "a&category=other"
        default: break
        }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": page]]))
    }
}

@MainActor private func categorySession(_ mode: String = "") async throws -> (SelfHostedInbox, CategoryServer, PREPasswordSession) {
    let origin = try SelfHostedOrigin("https://categories.synthetic.example")
    let server = CategoryServer(mode)
    let session = try PREPasswordSession(origin: origin.url) { try await server.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready)
    return (model, server, session)
}

@Test @MainActor func inboxCategoryKeepsSearchSubsetAndCursorBound() async throws {
    let (model, server, _) = try await categorySession()
    let reader = try #require(model.reader)
    let unread = ReadOnlyClient.MailboxFilter.unread.withCategory(.updates)
    await model.changeFilter(unread, in: .inbox)
    await model.search("a+b", in: .inbox)
    await model.loadMore(in: .inbox, expectedSearch: "a+b", cursor: "cat_2", expectedFilter: unread.withCategory(.security))
    #expect(reader.page?.messages.count == 1)
    await model.loadMore(in: .inbox, expectedSearch: "a+b", cursor: "cat_2", expectedFilter: unread)
    #expect(reader.page?.messages.map(\.id) == ["email:demo-inbound-second", "workspace-row"])
    #expect(!reader.canLoadMore)
    await model.changeFilter(.starred.withCategory(.primary), in: .inbox)
    #expect(reader.page?.messages.count == 1)
    await model.show(.archive)
    #expect(model.filter == .starred && model.activeSearch == "a+b")
    #expect(await server.requests == ["folder=inbox&filter=unread&category=updates",
        "folder=inbox&filter=unread&category=updates&q=a%2Bb",
        "folder=inbox&filter=unread&category=updates&cursor=cat_2&q=a%2Bb",
        "folder=inbox&filter=starred&category=primary&q=a%2Bb"])
}

@Test @MainActor func inboxCategoryRejectsScopeDriftWithoutFallback() async throws {
    for mode in ["read", "unstarred", "body", "row", "legacy", "category", "status", "filter", "query", "identity",
                 "cursor", "unsupported", "expired"] {
        let (model, server, _) = try await categorySession(mode)
        let criterion: ReadOnlyClient.MailboxFilter = mode == "unstarred" ? .starred : .unread
        await model.changeFilter(criterion.withCategory(.updates), in: .inbox)
        #expect(model.reader?.page == nil)
        #expect((model.reader == nil) == (mode == "expired"))
        #expect(await server.requests.count == 1)
    }
}

@Test @MainActor func inboxCategoryLimitsTransportAndRejectsStaleReader() async throws {
    let (model, server, session) = try await categorySession()
    for q in ["folder=archive&category=updates", "folder=sent&category=updates", "folder=inbox&category=unknown",
              "folder=inbox&category=primary&category=updates", "folder=inbox&category=updates&status=failed",
              "folder=inbox&category=updates&filter=attention", "folder=inbox&category=updates&cursor=x%26y"] {
        let url = try #require(URL(string: "https://categories.synthetic.example/api/workspace/mailbox?" + q))
        await #expect(throws: ReadOnlyClient.Failure.authorizationDenied) { try await session.authorizedRead(url) }
    }
    let reader = try #require(model.reader)
    for category in IdentityMail.Category.allCases where category != .all {
        await model.changeFilter(.all.withCategory(category), in: .inbox)
        #expect(reader.page?.messages.count == 1)
    }
    #expect(await server.requests.count == 6)
    model.setMailboxEditsEnabled(true)
    model.setAutomaticReadEnabled(true)
    let id = "email:demo-inbound-second"
    let old = model.filter
    await model.open(messageID: id, in: .inbox)
    let token = reader.fixtureTriagePageToken
    try #require(reader.body != nil)
    await model.changeFilter(.all.withCategory(.primary), in: .inbox)
    await model.markVisibleInboundRead(rowID: id, query: "", filter: old, pageToken: token)
    #expect(reader.body == nil && reader.selection == nil)
    #expect(await server.reads == 0)
    await model.open(messageID: id, in: .inbox, expectedSearch: "", expectedFilter: old)
    #expect(reader.body == nil)
    await model.changeFilter(.all, in: .inbox)
    #expect(reader.page?.messages.first?.id == "email:demo-inbound")
}

@Test @MainActor func inboxCategoryBindsSelectedReadAndChecksReceipt() async throws {
    for mode in ["matching", "staleReceipt"] {
        let (model, server, _) = try await categorySession(mode)
        let reader = try #require(model.reader)
        let scope = ReadOnlyClient.MailboxFilter.unread.withCategory(.updates)
        await model.changeFilter(scope, in: .inbox)
        let id = "email:demo-inbound-second"
        model.setMailboxEditsEnabled(true)
        model.setAutomaticReadEnabled(true)
        await model.open(messageID: id, in: .inbox)
        let token = reader.fixtureTriagePageToken
        try #require(reader.body != nil)
        await model.markVisibleInboundRead(rowID: id, query: "", filter: scope.withCategory(.primary), pageToken: token)
        #expect(await server.reads == 0)
        await model.markVisibleInboundRead(rowID: id, query: "", filter: scope, pageToken: token)
        #expect(await server.reads == 1)
        #expect(reader.page?.messages.first?.read == (mode == "matching"))
        #expect(model.hasUnconfirmedAutomaticRead(rowID: id) == (mode == "staleReceipt"))
        #expect(reader.body != nil)
    }
}
#endif
