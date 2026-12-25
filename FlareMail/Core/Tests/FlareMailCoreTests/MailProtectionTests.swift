#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor ProtectionServer {
    private var loggedIn = false
    private var resume: CheckedContinuation<Void, Never>?
    private let mode: String
    var requests: [String] = []
    var paused: Bool { resume != nil }
    init(_ mode: String) { self.mode = mode }
    func release() { resume?.resume(); resume = nil }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "protection.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { loggedIn = true }
            if request.httpMethod == "DELETE" { loggedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(loggedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil)
        guard url.path == "/api/workspace/blocked-senders" || url.path == "/api/workspace/quarantine" else {
            #expect(url.path == "/api/workspace/mailbox" || url.path == "/api/workspace/mailbox/metrics")
            let page = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: page.status, body: page.data)
        }
        requests.append(url.path + (url.query.map { "?" + $0 } ?? ""))
        if mode == "expired" || mode == "late" { await withCheckedContinuation { resume = $0 } }
        if mode == "expired" { return .init(status: 401, body: Data()) }
        if mode == "unsupported" { return .init(status: 404, body: Data()) }
        if mode == "huge" { return .init(status: 200, body: Data(count: 524_289)) }
        let date = "2026-05-10T00:00:00.000Z"
        var data: [String: Any] = [:]
        if url.path.hasSuffix("blocked-senders") {
            let item = ["email": mode == "unsafe" ? "x\n@example.invalid" : "news@example.invalid",
                        "createdAt": mode == "date" ? "broken" : date]
            let count = mode == "empty" ? 0 : (mode == "duplicate" ? 2 : 1)
            data["senders"] = Array(repeating: item, count: count)
        } else {
            let older = url.query?.contains("direction=next") == true
            let row = ["id": older && mode != "repeat" ? "a" : "z",
                       "subject": "News\u{202E}<b>Flash</b>", "sender": "Desk <desk@example.invalid>",
                       "timestamp": "2026-05-01T00:00:00Z", "quarantinedAt": mode == "date" ? "broken" : date,
                       "body": "Do not display"]
            let count = mode == "empty" ? 0 : (mode == "duplicate" ? 2 : (mode == "excess" ? 21 : 1))
            data["items"] = Array(repeating: row, count: count)
            data["previousCursor"] = older ? "back_2" as Any : NSNull() as Any
            data["nextCursor"] = older || count == 0 ? NSNull() as Any : "more-1" as Any
            if mode == "cursor" { data["nextCursor"] = "a&limit=90" }
            if mode == "missing" { data.removeValue(forKey: "previousCursor") }
            if mode == "loop" && older { data["nextCursor"] = "more-1" }
        }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": data]))
    }
}

@MainActor private func protectionFixture(_ mode: String = "") async throws -> (SelfHostedInbox, ProtectionServer) {
    let server = ProtectionServer(mode)
    let origin = try SelfHostedOrigin("https://protection.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await server.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready)
    return (model, server)
}

@Test @MainActor func protectionRequestsOnlyExplicitListsAndBothDirections() async throws {
    let (model, server) = try await protectionFixture()
    let reader = try #require(model.reader)
    let token = reader.fixtureTriagePageToken
    #expect(await server.requests.isEmpty)
    await model.loadProtection(.blocked)
    #expect(model.protection.rules.map(\.email) == ["news@example.invalid"])
    await model.moveProtection(.next)
    model.clearProtection()
    #expect(model.protection.rules.isEmpty)
    model.setMailboxEditsEnabled(true)
    await model.loadProtection(.quarantine)
    #expect(model.protection.messages.first?.subject == "News <b>Flash</b>")
    #expect(model.protection.messages.first?.sender == "Desk <desk@example.invalid>")
    await model.moveProtection(.next)
    #expect(model.protection.messages.map(\.id) == ["a"])
    #expect(model.protection.hasPrevious && !model.protection.hasNext)
    await model.moveProtection(.previous)
    #expect(model.protection.messages.map(\.id) == ["z"])
    await model.loadProtection(.quarantine)
    let calls = await server.requests
    #expect(calls == ["/api/workspace/blocked-senders", "/api/workspace/quarantine",
                      "/api/workspace/quarantine?cursor=more-1&direction=next",
                      "/api/workspace/quarantine?cursor=back_2&direction=previous", "/api/workspace/quarantine"])
    #expect(model.reader === reader && reader.fixtureTriagePageToken == token)
}

@Test @MainActor func protectionRejectsMalformedOrUnavailableLists() async throws {
    for mode in ["empty", "unsafe", "date", "duplicate", "unsupported", "huge", "missing", "cursor", "excess"] {
        let (model, server) = try await protectionFixture(mode)
        if !["missing", "cursor", "excess"].contains(mode) {
            await model.loadProtection(.blocked)
            #expect(model.protection.failed == (mode != "empty"))
            #expect(model.protection.rules.isEmpty)
        }
        if mode != "unsafe" {
            await model.loadProtection(.quarantine)
            #expect(model.protection.failed == (mode != "empty"))
            #expect(model.protection.messages.isEmpty)
        }
        #expect(await server.requests.count <= 2)
    }
}

@Test @MainActor func protectionPreventsRepeatingPagesAndKeepsLastResult() async throws {
    for mode in ["loop", "repeat"] {
        let (model, server) = try await protectionFixture(mode)
        await model.loadProtection(.quarantine)
        await model.moveProtection(.next)
        #expect(model.protection.failed && model.protection.messages.map(\.id) == ["z"])
        #expect(await server.requests.count == 2)
    }
}

@Test @MainActor func protectionDismissalAndUnauthorizedResponse() async throws {
    for mode in ["late", "expired"] {
        let (model, server) = try await protectionFixture(mode)
        let request = Task { await model.loadProtection(.quarantine) }
        for _ in 0..<5000 {
            if await server.paused { break }
            await Task.yield()
        }
        try #require(await server.paused)
        model.clearProtection()
        if mode == "expired" { request.cancel() }
        await server.release()
        await request.value
        #expect(model.protection.messages.isEmpty && !model.protection.loading)
        #expect((model.reader == nil) == (mode == "expired"))
    }
}
#endif
