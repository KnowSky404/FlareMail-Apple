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
            return .init(status: response.status, body: response.data)
        }
        paths.append(url.absoluteString)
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
#endif
