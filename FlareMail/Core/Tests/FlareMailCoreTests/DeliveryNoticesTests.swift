#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor NoticeServer {
    var requests: [String] = []
    private var authenticated = false
    let mode: String
    init(_ mode: String) { self.mode = mode }
    private var resume: CheckedContinuation<Void, Never>?
    var held: Bool { resume != nil }
    func unblock() { resume?.resume(); resume = nil }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "notices.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { authenticated = true }
            if request.httpMethod == "DELETE" { authenticated = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(authenticated),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil)
        guard url.path == "/api/workspace/attention" else {
            #expect(url.path == "/api/workspace/mailbox" || url.path == "/api/workspace/mailbox/metrics")
            let response = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: response.status, body: response.data)
        }
        let query = url.query ?? ""
        requests.append(query)
        if mode == "late" || mode == "expired" { await withCheckedContinuation { resume = $0 } }
        if mode == "expired" || mode == "unsupported" {
            return .init(status: mode == "expired" ? 401 : 400, body: Data())
        }
        let first = query == "view=pending&limit=20"
        let history = query.hasPrefix("view=history")
        let typed = query.contains("kind=bounced")
        let when = "2026-05-01T12:00:00.000Z"
        let state = history ? "acknowledged" : "open"
        let kind = typed ? "bounced" : "failed"
        var item: [String: Any] = [
            "id": first ? 21 : 20, "version": 7, "messageId": "same", "kind": kind, "state": state,
            "occurredAt": when, "acknowledgedAt": when, "closedAt": NSNull(),
            "sender": "desk@example.invalid", "subject": "<b>Receipt</b>",
            "payloadPreview": "never display", "bcc": "hidden@example.invalid"
        ]
        var count = 23
        var cursor: Any = first || mode == "cycle" ? "page_2-" : NSNull() as Any
        switch mode {
        case "wrongState": item["state"] = "open"
        case "wrongKind": item["kind"] = "delayed"
        case "unknownKind": item["kind"] = "invalid"
        case "badDate": item["occurredAt"] = "unknown"
        case "closed": item["closedAt"] = when
        case "badSender": item["sender"] = "a\n@example.invalid"
        case "duplicate": item["id"] = 21
        case "badCount": count = -1
        case "badVersion": item["version"] = 0
        case "badCursor": cursor = "x&view=pending"
        case "oversize": item["subject"] = String(repeating: "a", count: 241)
        case "invalidID": item["id"] = 0
        case "noAck": item["acknowledgedAt"] = NSNull()
        case "superseded": item["state"] = "superseded"; item["closedAt"] = when
        default: break
        }
        let summary: [String: Any] = ["pendingCount": count, "snapshot": ["asOf": when, "version": 42] as [String: Any]]
        var data: [String: Any] = ["summary": summary, "notices": [item], "nextCursor": cursor]
        if mode == "missing" { data.removeValue(forKey: "nextCursor") }
        if mode == "empty" { data["notices"] = [] as [String] }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": data]))
    }
}

@MainActor private func noticeBrowser(_ mode: String = "") async throws -> (SelfHostedInbox, NoticeServer) {
    let server = NoticeServer(mode)
    let origin = try SelfHostedOrigin("https://notices.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await server.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready)
    return (model, server)
}

@Test @MainActor func deliveryNoticesAreExplicitScopedAndReadOnly() async throws {
    let (model, server) = try await noticeBrowser()
    let reader = try #require(model.reader)
    let stamp = reader.fixtureTriagePageToken
    #expect(await server.requests.isEmpty)
    await model.loadNotices()
    #expect(model.notices.rows.first?.subject == "<b>Receipt</b>")
    #expect(model.notices.pendingCount == 23 && model.notices.hasMore)
    await model.moreNotices()
    #expect(model.notices.rows.map(\.id) == [21, 20])
    #expect(!model.notices.hasMore)
    await model.loadNotices(view: .history, kind: .bounced)
    #expect(model.notices.rows.map(\.state) == [.acknowledged])
    #expect(model.notices.pendingCount == 23)
    await model.refreshNotices()
    let calls = await server.requests
    #expect(calls == ["view=pending&limit=20", "view=pending&limit=20&cursor=page_2-",
                      "view=history&limit=20&kind=bounced", "view=history&limit=20&kind=bounced"])
    #expect(model.folder == .inbox && !model.mailboxEditsEnabled && stamp == reader.fixtureTriagePageToken)
    model.clearNotices()
    #expect(model.notices.rows.isEmpty && model.notices.pendingCount == nil)
}

@Test @MainActor func deliveryNoticesFailClosedWithoutBroaderRetry() async throws {
    for mode in ["unsupported", "wrongState", "wrongKind", "unknownKind", "badDate", "badSender", "noAck",
                 "closed", "badCount", "badVersion", "badCursor", "missing", "oversize", "invalidID"] {
        let (model, server) = try await noticeBrowser(mode)
        await model.loadNotices(view: .history, kind: .bounced)
        #expect(model.notices.failed && model.notices.rows.isEmpty && model.notices.pendingCount == nil)
        #expect(await server.requests == ["view=history&limit=20&kind=bounced"])
    }
    let (history, _) = try await noticeBrowser("superseded")
    await history.loadNotices(view: .history)
    #expect(history.notices.rows.first?.state == .superseded)
    let (empty, _) = try await noticeBrowser("empty")
    await empty.loadNotices(view: .pending, kind: .bounced)
    #expect(!empty.notices.failed && empty.notices.rows.isEmpty && empty.notices.pendingCount == 23)
}

@Test @MainActor func deliveryNoticesRejectPagingCyclesAndRepeatedIncidents() async throws {
    for mode in ["cycle", "duplicate"] {
        let (model, _) = try await noticeBrowser(mode)
        await model.loadNotices()
        await model.moreNotices()
        #expect(model.notices.failed && model.notices.rows.map(\.id) == [21])
    }
}

@Test @MainActor func deliveryNoticesDismissalAndExpiredSession() async throws {
    for mode in ["late", "expired"] {
        let (model, server) = try await noticeBrowser(mode)
        let read = Task { await model.loadNotices() }
        for _ in 0..<2000 {
            if await server.held { break }
            await Task.yield()
        }
        try #require(await server.held)
        model.clearNotices()
        if mode == "expired" { read.cancel() }
        await server.unblock()
        await read.value
        #expect(model.notices.rows.isEmpty && !model.notices.loading && model.notices.pendingCount == nil)
        #expect((model.reader == nil) == (mode == "expired"))
    }
}
#endif
