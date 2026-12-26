#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private func auditData(_ mode: String = "", older: Bool = false) throws -> Data {
    func id(_ i: Int) -> String { "00000000-0000-4000-8000-" + String(format: "%012d", i) }
    let hidden = "private-synthetic"
    let first = 1_800_000_000
    var items: [[String: Any]] = (older ? [1] : Array((2...21).reversed())).map { i in
        ["time": first, "id": id(i), "outcome": i == 1 ? "denied" : "ok",
         "client": hidden, "tool": hidden, "durationMs": 100, "subject": hidden]
    }
    var next: Any = older ? NSNull() : ["time": first, "id": id(2)]
    var grants: [[String: Any]] = [
        ["id": id(41), "status": "active", "scopes": ["mail.metadata.read"], "name": hidden, "clientId": hidden],
        ["id": id(42), "status": "revoked", "scopes": ["mail.read"], "name": hidden]
    ]
    var status = "enabled"
    switch mode {
    case "wrongCursor": next = ["time": first, "id": id(5)]
    case "short": items.removeFirst()
    case "repeat": items[0]["id"] = id(2)
    case "reversed": items.swapAt(1, 2)
    case "time": items[0]["time"] = -1
    case "rawID": items[0]["id"] = hidden
    case "unknown": items[0]["outcome"] = hidden
    case "duplicate": grants[0]["id"] = id(42)
    case "scope": grants[0]["scopes"] = ["mail.read"]
    case "tooMany": grants = Array(repeating: grants[0], count: 101)
    case "unavailable", "incomplete", "disabled":
        status = mode
        grants = []
        items = []
        next = NSNull()
    default: break
    }
    var activity: [String: Any] = ["items": items, "next": next]
    if mode == "missingNext" { activity["next"] = nil }
    let data: [String: Any] = [
        "status": status, "enabled": status == "enabled" && mode != "inconsistent",
        "scopes": ["mail.metadata.read"], "clients": grants, "activeCount": mode == "count" ? 0 : min(grants.count, 1),
        "activity": activity, "endpoint": hidden, "token": hidden, "quarantined": hidden, "deleted": hidden
    ]
    return try JSONSerialization.data(withJSONObject: ["ok": true, "data": data])
}

@Test func mcpAuditProjectsOnlyBoundedAggregatesAndChecksCursor() throws {
    let page = try MCPAudit.parse(auditData(), after: nil)
    let stats = try #require(page.summary)
    #expect(stats.scopes == [.metadata])
    #expect(stats.active == 1 && stats.revoked == 1 && stats.expired == 0 && stats.pending == 0)
    #expect(stats.count(.ok) == 20 && stats.count(.denied) == 0)
    #expect(!String(reflecting: page).contains("private-synthetic"))
    #expect(!String(reflecting: stats).contains("00000000-"))
    let cursor = try #require(page.next)
    let last = try MCPAudit.parse(auditData(older: true), after: cursor)
    #expect(last.summary?.count(.denied) == 1 && !last.hasMore)
    #expect(throws: (any Error).self) { try MCPAudit.parse(auditData(), after: cursor) }
    #expect(throws: (any Error).self) { try MCPAudit.parse(auditData("repeat", older: true), after: cursor) }
    for mode in ["unavailable", "incomplete"] {
        let value = try MCPAudit.parse(auditData(mode), after: nil)
        #expect(value.summary == nil && value.status.rawValue == mode && !value.hasMore)
    }
    let disabled = try MCPAudit.parse(auditData("disabled"), after: nil)
    #expect(disabled.status == .disabled && disabled.summary?.active == 0)
}

@Test func mcpAuditRejectsContradictoryOrUntrustedResults() throws {
    for mode in ["count", "wrongCursor", "short", "repeat", "reversed", "time", "rawID",
                 "unknown", "duplicate", "scope", "tooMany", "missingNext", "inconsistent"] {
        #expect(throws: (any Error).self) { try MCPAudit.parse(auditData(mode), after: nil) }
    }
}

private actor AuditService {
    let mode: String
    private var active = false
    private var gate: CheckedContinuation<Void, Never>?
    var waiting: Bool { gate != nil }
    func resume() { gate?.resume(); gate = nil }
    private(set) var requests: [String] = []
    init(_ mode: String) { self.mode = mode }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "audit.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { active = true }
            if request.httpMethod == "DELETE" { active = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(active),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(active && request.httpMethod == "GET" && request.httpBody == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        if url.path == "/api/workspace/integrations/mcp" {
            requests.append(url.query ?? "")
            if mode == "late" || mode == "expired" {
                await withCheckedContinuation { gate = $0 }
                if mode == "expired" { return .init(status: 401, body: Data()) }
            }
            if requests.count == 2 && mode == "forbidden" { return .init(status: 403, body: Data()) }
            if requests.count == 2 && mode == "oversized" {
                return .init(status: 200, body: Data(repeating: 1, count: 524_289))
            }
            return .init(status: 200, body: try auditData(older: url.query != nil))
        }
        if url.path == "/api/workspace/mailbox/metrics" {
            let metrics = BundledReadDemo.navigationMetrics(inbox: 12, unread: 8)
            return .init(status: metrics.status, body: metrics.data)
        }
        let response = try BundledReadDemo.response(for: url, paginated: true)
        return .init(status: response.status, body: response.data)
    }
}

@MainActor private func auditSession(_ mode: String) async throws -> (SelfHostedInbox, AuditService) {
    let origin = try SelfHostedOrigin("https://audit.synthetic.example")
    let service = AuditService(mode)
    let session = try PREPasswordSession(origin: origin.url) { try await service.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready && model.inboxUnreadCount == 8)
    return (model, service)
}

@Test @MainActor func mcpAuditIsExplicitAndClearsAfterAccessLoss() async throws {
    for mode in ["normal", "forbidden", "oversized"] {
        let (model, service) = try await auditSession(mode)
        await model.loadMCPAudit(older: true)
        #expect(await service.requests.isEmpty)
        await model.loadMCPAudit()
        #expect(model.mcpAudit?.hasMore == true)
        await model.loadMCPAudit(older: true)
        #expect(await service.requests == ["", "time=1800000000&id=00000000-0000-4000-8000-000000000002"])
        #expect(model.mcpDenied == (mode == "forbidden"))
        if mode == "normal" {
            #expect(model.mcpAudit?.summary?.count(.denied) == 1)
            await model.loadMCPAudit(older: true)
            #expect(await service.requests.count == 2)
        } else {
            #expect(model.mcpAudit == nil)
        }
        #expect(model.inboxUnreadCount == 8 && !model.mailboxEditsEnabled)
        await model.signOut()
        #expect(model.mcpAudit == nil && !model.mcpDenied)
    }
}

@Test @MainActor func mcpAuditIgnoresDelayedSuccessAndRetiresEvenCancelledUnauthorized() async throws {
    for mode in ["late", "expired"] {
        let (model, service) = try await auditSession(mode)
        let request = Task { await model.loadMCPAudit() }
        for _ in 0..<1000 {
            if await service.waiting { break }
            await Task.yield()
        }
        try #require(await service.waiting)
        await model.loadMCPAudit()
        #expect(await service.requests.count == 1)
        model.clearMCPAudit()
        request.cancel()
        await service.resume()
        await request.value
        #expect(model.mcpAudit == nil && !model.mcpLoading)
        #expect((model.reader == nil) == (mode == "expired"))
    }
}
#endif
