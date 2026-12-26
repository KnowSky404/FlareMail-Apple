#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation
import Testing
@testable import FlareMailCore

private actor SentHeaderFixture {
    var signedIn = false
    var paths: [String] = []
    let mode: String
    init(_ mode: String) { self.mode = mode }
    private var release: CheckedContinuation<Void, Never>?
    var waiting: Bool { release != nil }
    func resume() { release?.resume(); release = nil }

    func exchange(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "headers.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil && signedIn)
        if url.path == "/api/workspace/mailbox/metrics" { return .init(status: 404, body: Data()) }
        if url.path == "/api/workspace/mailbox" {
            let response = try BundledReadDemo.response(for: url, paginated: true)
            if mode.hasPrefix("typed"), url.query == "folder=sent&status=submitted" {
                return .init(status: 200, body: try typedPage())
            }
            return .init(status: response.status, body: response.data)
        }
        paths.append(url.absoluteString)
        if url.path.hasSuffix("/body") {
            #expect(url.absoluteString == "https://headers.synthetic.example/api/workspace/messages/demo-sent/body?entityKind=message&folder=sent")
            if mode == "typed-late" || mode == "typed-401" { await withCheckedContinuation { release = $0 } }
            if let code = Int(mode.dropFirst(6)) { return .init(status: code, body: Data()) }
            var data: [String: Any] = ["id": "demo-sent", "entityKind": "message", "folder": "sent",
                "ownerUserId": "owner-1", "bodyState": "text", "body": "<b>原文</b>\n+",
                "attachments": [["downloadUrl": "https://blocked.invalid/never"]]]
            switch mode {
            case "typed-empty": data["bodyState"] = "empty"; data["body"] = ""
            case "typed-draft": data["entityKind"] = "draft"
            case "typed-folder": data["folder"] = "inbox"
            case "typed-deleted": data["deletedAt"] = "2026-10-01T00:00:00Z"
            case "typed-owner": data["ownerUserId"] = "owner-2"
            case "typed-id": data["id"] = "other"
            case "typed-state": data["bodyState"] = "empty"
            case "typed-missing": data["bodyState"] = nil
            case "typed-old": data = ["body": "unsafe fallback"]
            case "typed-large": data["body"] = String(repeating: "一", count: 100_000)
            default: break
            }
            return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": data]))
        }
        #expect(url.absoluteString == "https://headers.synthetic.example/api/workspace/messages/demo-sent")
        if mode == "late" || mode == "expired" { await withCheckedContinuation { release = $0 } }
        if mode == "expired" { return .init(status: 401, body: Data()) }
        var data: [String: Any] = [
            "id": "demo-sent", "source": "workspace", "folder": "sent", "body": "",
            "subject": "Thanks for holding the book", "sentAt": "2026-01-01T10:00:00Z",
            "fromEmail": "reader@demo.example", "toEmail": "desk@juniper.example",
            "toAddresses": [["email": "desk@juniper.example"], ["email": "second@example.invalid"]],
            "ccAddresses": [["email": "copy@example.invalid"]],
            "bccAddresses": [["email": "private@example.invalid"]],
            "deliveryStatus": "submitted", "deliveryAttempts": 1, "deliveryError": "not for display",
            "deliveryIdempotencyKey": "not for display", "deliveryResponsePreview": "not for display"
        ]
        switch mode {
        case "changedStatus": data["deliveryStatus"] = "delivered"
        case "wrongID": data["id"] = "other"
        case "wrongSender": data["senderAddressId"] = "new"
        case "wrongFrom": data["fromEmail"] = "other@example.invalid"
        case "wrongFirst": data["toEmail"] = "other@example.invalid"
        case "wrongDate": data["sentAt"] = "2026-01-02T10:00:00Z"
        case "wrongSubject": data["subject"] = "Different subject"
        case "draft": data["folder"] = "drafts"
        case "inbound": data["source"] = "inbound"
        case "body": data["body"] = "unexpected text"
        case "missing": data.removeValue(forKey: "bccAddresses")
        case "duplicate": data["bccAddresses"] = [["email": "Desk@juniper.example"]]
        case "unsafe": data["ccAddresses"] = [["email": "hidden\n@example.invalid"]]
        case "many": data["ccAddresses"] = (1...51).map { ["email": "addr\($0)@example.invalid"] }
        case "unknown": data["deliveryStatus"] = "unknown provider text"
        case "oversized": data["deliveryError"] = String(repeating: "X", count: 300_000)
        default: break
        }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["message": data]]))
    }
}

@MainActor private func sentHeaderSession(_ fixture: SentHeaderFixture) async throws -> SelfHostedInbox {
    let origin = try SelfHostedOrigin("https://headers.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.exchange($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    return model
}

@Test @MainActor func sentHeadersRequireCurrentPageAndNeverOpenBody() async throws {
    let fixture = SentHeaderFixture("ok")
    let model = try await sentHeaderSession(fixture)
    let reader = try #require(model.reader)
    let previous = reader.fixtureTriagePageToken
    #expect(await model.sentHeaders(rowID: "demo-sent", pageToken: previous) == nil)
    await model.show(.sent)
    let token = reader.fixtureTriagePageToken
    #expect(await model.sentHeaders(rowID: "demo-sent", pageToken: previous) == nil)
    #expect(await model.sentHeaders(rowID: "not-on-page", pageToken: token) == nil)
    #expect(await fixture.paths.isEmpty)
    let value = await model.sentHeaders(rowID: "demo-sent", pageToken: token)
    #expect(value?.to == ["desk@juniper.example", "second@example.invalid"])
    #expect(value?.cc == ["copy@example.invalid"] && value?.bcc == ["private@example.invalid"])
    #expect(value?.status == .submitted && value?.attempts == 1)
    #expect(!model.canOpenCurrentFolder && reader.body == nil && reader.selection == nil)
    #expect(!model.mailboxEditsEnabled && reader.fixtureTriagePageToken == token)
    #expect(await fixture.paths.count == 1)
}

@Test @MainActor func sentStatusDetailMustStillMatchSelection() async throws {
    let fixture = SentHeaderFixture("changedStatus")
    let model = try await sentHeaderSession(fixture)
    await model.show(.sent)
    await model.changeFilter(.submitted, in: .sent)
    let reader = try #require(model.reader)
    #expect(reader.page?.messages.first?.filteredStatus == .submitted)
    #expect(await model.sentHeaders(rowID: "demo-sent", pageToken: reader.fixtureTriagePageToken) == nil)
    #expect(await fixture.paths.count == 1)
}

@Test @MainActor func sentHeadersRejectUnboundOrMalformedDetail() async throws {
    for mode in ["wrongID", "wrongSender", "wrongFrom", "wrongFirst", "wrongDate", "wrongSubject", "draft", "inbound",
                 "body", "missing", "duplicate", "unsafe", "many", "unknown", "oversized"] {
        let fixture = SentHeaderFixture(mode)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        let reader = try #require(model.reader)
        let value = await model.sentHeaders(rowID: "demo-sent", pageToken: reader.fixtureTriagePageToken)
        #expect(value == nil)
        #expect(await fixture.paths.count == 1)
    }
}

@Test @MainActor func sentHeadersDropLateResponsesAndRetireCancelledUnauthorized() async throws {
    for mode in ["late", "expired"] {
        let fixture = SentHeaderFixture(mode)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let request = Task { await model.sentHeaders(rowID: "demo-sent", pageToken: token) }
        for _ in 0..<2000 {
            if await fixture.waiting { break }
            await Task.yield()
        }
        try #require(await fixture.waiting)
        await model.changeFilter(.attention, in: .sent)
        if mode == "expired" { request.cancel() }
        await fixture.resume()
        #expect(await request.value == nil)
        #expect((model.reader == nil) == (mode == "expired"))
        #expect(await fixture.paths.count == 1)
    }
}

private func typedPage(query: String = "", owner: String = "owner-1", id: String = "demo-sent",
                       cursor: String? = nil, fault: String = "") throws -> Data {
    var message: [String: Any] = [
        "id": id, "source": "workspace", "folder": "sent", "body": "", "preview": "Not the body",
        "subject": "Thanks for holding the book", "sentAt": "2026-01-01T10:00:00Z", "read": true,
        "fromName": "Demo", "fromEmail": "reader@demo.example", "toEmail": "desk@juniper.example",
        "deliveryStatus": "submitted", "entityKind": "message", "ownerUserId": owner
    ]
    switch fault {
    case "kind": message["entityKind"] = "draft"
    case "no-kind": message["entityKind"] = nil
    case "no-owner": message["ownerUserId"] = nil
    case "body": message["body"] = "unexpected"
    case "legacy": message["entityKind"] = nil; message["ownerUserId"] = nil
    default: break
    }
    var page: [String: Any] = [
        "messages": [message], "folder": "sent", "section": "sent", "filter": "all", "category": "all",
        "identityFilter": NSNull(), "labelId": NSNull(), "query": query, "deliveryStatus": "submitted",
        "limit": 40, "nextCursor": cursor as Any? ?? NSNull(), "hasMore": cursor != nil
    ]
    if fault == "legacy" || fault == "no-section" { page["section"] = nil }
    if fault == "section" { page["section"] = "archive" }
    if fault == "label" { page["labelId"] = "foreign" }
    if fault == "mixed" {
        var other = message
        other["ownerUserId"] = "foreign"
        other["id"] = "second"
        page["messages"] = [message, other]
    }
    return try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": page]])
}

@Test @MainActor func typedSentTextRequiresReviewedRowAndNeverFallsBack() async throws {
    for mode in ["ok", "typed-ok", "typed-deleted", "typed-empty", "typed-draft", "typed-owner", "typed-id", "typed-state",
                 "typed-folder", "typed-old", "typed-large", "typed-missing", "typed-400", "typed-404", "typed-409", "typed-503"] {
        let fixture = SentHeaderFixture(mode)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.changeFilter(.submitted, in: .sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
        #expect(details.canReadPlainText == (mode != "ok"))
        #expect(await fixture.paths.count == 1)
        #expect(await model.sentPlainText(details, pageToken: UUID()) == nil)
        let text = await model.sentPlainText(details, pageToken: token)
        #expect(text == (mode == "typed-ok" ? "<b>原文</b>\n+" : mode == "typed-empty" ? "" : nil))
        #expect(await fixture.paths.count == (mode == "ok" ? 1 : 2))
        await model.changeFilter(.all, in: .sent)
        let current = try #require(model.reader?.fixtureTriagePageToken)
        #expect(await model.sentPlainText(details, pageToken: current) == nil)
        #expect(await fixture.paths.count == (mode == "ok" ? 1 : 2))
    }
}

@Test @MainActor func typedSentTextRejectsLateAndRetiresExpiredSession() async throws {
    for mode in ["typed-late", "typed-401"] {
        let fixture = SentHeaderFixture(mode)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.changeFilter(.submitted, in: .sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
        let task = Task { await model.sentPlainText(details, pageToken: token) }
        for _ in 0..<2000 {
            if await fixture.waiting { break }
            await Task.yield()
        }
        try #require(await fixture.waiting)
        await model.show(.inbox)
        if mode == "typed-401" { task.cancel() }
        await fixture.resume()
        #expect(await task.value == nil)
        #expect((model.reader == nil) == (mode == "typed-401"))
    }
}

@Test @MainActor func typedSentPagesRequireExactScopeAcrossUnicodeContinuation() async throws {
    let origin = URL(string: "https://typed.invalid")!
    let query = "旅行+🚆e\u{301}"
    for fault in ["", "kind", "no-kind", "no-owner", "mixed", "body", "no-section", "section", "label",
                  "owner", "query", "legacy", "repeated"] {
        let client = try ReadOnlyClient(origin: origin, ownerID: "session",
            session: .authorized(origin: origin, ownerID: "session", capabilities: [.mailbox], expiresAt: .distantFuture)
        ) { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let next = items.first { $0.name == "cursor" }?.value
            #expect(next == nil || next == "opaque_3-A")
            #expect(url.absoluteString.contains("%2B"))
            return .init(status: 200, data: try typedPage(
                query: next != nil && fault == "query" ? query.precomposedStringWithCanonicalMapping : query,
                owner: next != nil && fault == "owner" ? "other" : "owner-1",
                id: next == nil || fault == "repeated" ? "demo-sent" : "second",
                cursor: next == nil ? "opaque_3-A" : nil, fault: next == nil ? "" : fault))
        }
        let reader = OfflineReadPresentation(client: client)
        await reader.load(.sent, query: query, filter: .submitted)
        #expect(reader.page?.messages.count == 1 && reader.canLoadMore)
        #expect(reader.page?.messages.first?.sentTextTarget == nil)
        await reader.loadMore()
        #expect(reader.page?.messages.count == (fault.isEmpty ? 2 : 1))
        if !fault.isEmpty {
            guard case .failed(.invalidResponse) = reader.state else { Issue.record("Accepted \(fault)"); continue }
        }
    }
}
#endif
