#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private func overviewData(_ mode: String = "") throws -> Data {
    let hidden = "private-synthetic"
    let id = "00000000-0000-4000-8000-000000000001"
    func item(_ uid: String, _ limit: Int, _ enabled: Bool) -> [String: Any] {
        ["id": uid, "enabled": enabled, "hasApiKey": enabled, "maxInputChars": limit,
         "baseUrl": hidden, "model": hidden, "name": hidden, "apiKey": hidden]
    }
    var rows = [item(id, 512, true), item("legacy", 800, true), item("server", 4096, false)]
    var selected: Any = id
    var source = "workspace"
    var strategy = "round-robin"
    switch mode {
    case "default": strategy = "default-only"
    case "noProvider", "off":
        source = "server"
        strategy = "default-only"
        selected = NSNull()
        rows = mode == "off" ? [] : [item("server", 16000, false)]
    case "many": rows = (1...11).map { item(String(format: "00000000-0000-4000-8000-%012d", $0), 256, true) }
    case "badID": rows[1]["id"] = hidden
    case "duplicate": rows[1] = rows[0]
    case "limit": rows[0]["maxInputChars"] = 32001
    case "low": rows[2]["maxInputChars"] = 255
    case "key": rows[0]["hasApiKey"] = false
    case "dangling": selected = "00000000-0000-4000-8000-000000000002"
    case "disabled": selected = "server"
    case "empty": selected = NSNull()
    case "wrongSource": source = "server"
    case "unknown": strategy = hidden
    default: break
    }
    var payload: [String: Any] = ["settings": ["enabled": mode != "off", "automaticClassification": source == "workspace",
                                             "summaryLanguage": hidden, "backgroundLanguage": "en"] as [String: Any],
        "source": source, "providers": rows, "defaultProviderId": selected, "strategy": strategy,
        "revision": hidden, "token": hidden, "quarantined": hidden, "deleted": hidden]
    if mode == "missing" { payload["defaultProviderId"] = nil }
    return try JSONSerialization.data(withJSONObject: ["ok": mode != "error", "data": payload])
}

@Test func aiOverviewProjectsOnlySavedSwitchesAndRoutingLimits() throws {
    let summary = try AIOverview.parse(overviewData())
    #expect(summary.source == .workspace && summary.enabled && summary.classification)
    #expect(summary.providerCount == 3 && summary.enabledCount == 2)
    #expect(summary.strategy == .roundRobin && summary.largestInput == 800)
    #expect(!String(reflecting: summary).contains("private-synthetic"))
    #expect(!String(reflecting: summary).contains("00000000-"))
    #expect(try AIOverview.parse(overviewData("default")).largestInput == 512)
    let empty = try AIOverview.parse(overviewData("noProvider"))
    #expect(empty.source == .server && empty.enabled && empty.enabledCount == 0 && empty.largestInput == nil)
    let off = try AIOverview.parse(overviewData("off"))
    #expect(!off.enabled && off.providerCount == 0 && off.largestInput == nil)
}

@Test func aiOverviewRejectsInconsistentProviderSettings() throws {
    for mode in ["many", "badID", "duplicate", "limit", "low", "key", "dangling", "disabled",
                 "empty", "wrongSource", "unknown", "missing", "error"] {
        #expect(throws: (any Error).self) { try AIOverview.parse(overviewData(mode)) }
    }
}

private actor OverviewService {
    let mode: String
    private var active = false
    private var gate: CheckedContinuation<Void, Never>?
    var waiting: Bool { gate != nil }
    func resume() { gate?.resume(); gate = nil }
    private(set) var requests: [String] = []
    init(_ mode: String) { self.mode = mode }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "overview.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { active = true }
            if request.httpMethod == "DELETE" { active = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(active),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(active && request.httpMethod == "GET" && request.httpBody == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        if url.path == "/api/workspace/ai/settings/providers" {
            requests.append(url.query ?? "")
            if mode == "late" || mode == "expired" {
                await withCheckedContinuation { gate = $0 }
                if mode == "expired" { return .init(status: 401, body: Data()) }
            }
            if requests.count == 2 && mode == "forbidden" { return .init(status: 403, body: Data()) }
            if requests.count == 2 && mode == "oversized" {
                return .init(status: 200, body: Data(repeating: 1, count: 131_073))
            }
            return .init(status: 200, body: try overviewData())
        }
        if url.path == "/api/workspace/mailbox/metrics" {
            let metrics = BundledReadDemo.navigationMetrics(inbox: 12, unread: 8)
            return .init(status: metrics.status, body: metrics.data)
        }
        let response = try BundledReadDemo.response(for: url, paginated: true)
        return .init(status: response.status, body: response.data)
    }
}

@MainActor private func overviewSession(_ mode: String) async throws -> (SelfHostedInbox, OverviewService) {
    let origin = try SelfHostedOrigin("https://overview.synthetic.example")
    let service = OverviewService(mode)
    let session = try PREPasswordSession(origin: origin.url) { try await service.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready && model.inboxUnreadCount == 8)
    return (model, service)
}

@Test @MainActor func aiOverviewIsExplicitAndClearsOnRefreshOrDenial() async throws {
    for mode in ["normal", "forbidden", "oversized"] {
        let (model, service) = try await overviewSession(mode)
        #expect(await service.requests.isEmpty)
        await model.loadAIOverview()
        #expect(model.aiOverview?.largestInput == 800)
        await model.loadAIOverview()
        #expect(await service.requests == ["", ""])
        #expect(model.aiDenied == (mode == "forbidden"))
        #expect((model.aiOverview != nil) == (mode == "normal"))
        #expect(model.inboxUnreadCount == 8 && !model.mailboxEditsEnabled)
        await model.signOut()
        #expect(model.aiOverview == nil && !model.aiDenied)
    }
}

@Test @MainActor func aiOverviewIgnoresDelayedSuccessAndRetiresEvenCancelledUnauthorized() async throws {
    for mode in ["late", "expired"] {
        let (model, service) = try await overviewSession(mode)
        let request = Task { await model.loadAIOverview() }
        for _ in 0..<1000 {
            if await service.waiting { break }
            await Task.yield()
        }
        try #require(await service.waiting)
        await model.loadAIOverview()
        #expect(await service.requests.count == 1)
        model.clearAIOverview()
        request.cancel()
        await service.resume()
        await request.value
        #expect(model.aiOverview == nil && !model.aiLoading)
        #expect((model.reader == nil) == (mode == "expired"))
    }
}
#endif
