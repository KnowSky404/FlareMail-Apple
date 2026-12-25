#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor ActionServer {
    var writes = 0
    var queries: [String] = []
    private var loggedIn = false
    private var acknowledged = false
    private var version = 4
    private let mode: String
    private var resume: CheckedContinuation<Void, Never>?
    var held: Bool { resume != nil }
    func unblock() { resume?.resume(); resume = nil }
    init(_ mode: String) { self.mode = mode }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "actions.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { loggedIn = true }
            if request.httpMethod == "DELETE" { loggedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(loggedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        guard url.path == "/api/workspace/attention" else {
            #expect(request.httpMethod == "GET")
            let response = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: response.status, body: response.data)
        }
        let summary = """
        {"pendingCount":\(acknowledged ? 0 : 1),"snapshot":{"version":\(acknowledged ? 0 : version),"asOf":"2026-05-03T00:00:00.000Z"}}
        """
        if request.httpMethod == "GET" {
            queries.append(url.query ?? "")
            let state = acknowledged ? "acknowledged" : "open"
            let kind = mode == "swapped" && writes > 0 ? "another" : "sent-1"
            let row = """
            {"id":21,"version":\(version),"messageId":"\(kind)","state":"\(state)","kind":"failed",
             "subject":"Order","sender":"orders@example.invalid","occurredAt":"2026-05-01T00:00:00.000Z",
             "closedAt":null,"acknowledgedAt":"2026-05-02T00:00:00.000Z"}
            """
            let show = url.query?.contains("view=history") == acknowledged && !(mode == "absent" && writes > 0)
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"notices":[\(show ? row : "")],"summary":\(summary),"nextCursor":null}}
            """.utf8))
        }
        #expect(url.query == nil && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Origin") == "https://actions.synthetic.example")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let expected: NSDictionary = ["action": acknowledged ? "reopen" : "acknowledge",
                                      "incident": ["id": 21, "version": version]]
        let body = try #require(request.httpBody)
        let parsed = try JSONSerialization.jsonObject(with: body) as? NSDictionary
        #expect(parsed == expected)
        writes += 1
        if ["held", "expired", "late"].contains(mode) { await withCheckedContinuation { resume = $0 } }
        if mode == "expired" { return .init(status: 401, body: Data()) }
        if mode == "conflict" { return .init(status: 409, body: Data()) }
        if mode == "missing" { return .init(status: 404, body: Data()) }
        if mode == "timeout" { throw URLError(.timedOut) }
        if mode == "invalid" { return .init(status: 200, body: Data("{}".utf8)) }
        if mode == "many" { return .init(status: 200, body: Data("""
        {"ok":true,"data":{"changed":2,"summary":\(summary)}}
        """.utf8)) }
        if acknowledged && !["old", "staleReceipt"].contains(mode) { version += 1 }
        acknowledged.toggle()
        let changed = mode == "duplicate" ? 0 : 1
        return .init(status: 200, body: Data("""
        {"ok":true,"data":{"changed":\(changed),"summary":{"pendingCount":\(acknowledged ? 0 : 1),
        "snapshot":{"version":\(acknowledged ? 0 : (mode == "old" ? 5 : version)),"asOf":"2026-05-03T00:00:00.000Z"}}}}
        """.utf8))
    }
}

@MainActor private func editableIssues(_ mode: String = "") async throws -> (SelfHostedInbox, ActionServer) {
    let server = ActionServer(mode)
    let origin = try SelfHostedOrigin("https://actions.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await server.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready)
    await model.loadNotices(kind: .failed)
    #expect(model.reviewIssue(id: 21) == nil)
    model.setMailboxEditsEnabled(true)
    return (model, server)
}

@Test @MainActor func issueChangesRequireCurrentPermissionAndPage() async throws {
    let (model, server) = try await editableIssues()
    #expect(model.reviewIssue(id: 20) == nil)
    let review = try #require(model.reviewIssue(id: 21))
    model.setMailboxEditsEnabled(false)
    model.setMailboxEditsEnabled(true)
    await model.confirmIssue(review)
    let old = try #require(model.reviewIssue(id: 21))
    await model.refreshNotices()
    await model.confirmIssue(old)
    #expect(await server.writes == 0)
    let current = try #require(model.reviewIssue(id: 21))
    await model.confirmIssue(current)
    #expect(model.notices.result == .acknowledged)
    await model.confirmIssue(current)
    let reopen = try #require(model.reviewIssue(id: 21))
    await model.confirmIssue(reopen)
    #expect(model.notices.result == .reopened)
    #expect(await server.writes == 2)
    let requests = await server.queries
    #expect(requests == ["view=pending&limit=20&kind=failed", "view=pending&limit=20&kind=failed",
                         "view=history&limit=20&kind=failed", "view=pending&limit=20&kind=failed"])
}

@Test @MainActor func issueChangesVerifyReceiptAndDestination() async throws {
    for mode in ["timeout", "invalid", "many", "conflict", "missing", "swapped", "absent", "old", "staleReceipt", "duplicate"] {
        let (model, server) = try await editableIssues(mode)
        let review = try #require(model.reviewIssue(id: 21))
        await model.confirmIssue(review)
        switch mode {
        case "conflict", "missing": #expect(model.notices.result == .changed)
        case "swapped", "absent": #expect(model.notices.result == .unverified)
        case "old", "staleReceipt", "duplicate":
            #expect(model.notices.result == .acknowledged)
            let reopen = try #require(model.reviewIssue(id: 21))
            await model.confirmIssue(reopen)
            #expect(model.notices.result == (mode == "old" ? .unverified : .uncertain))
            #expect(await server.queries.count == (mode == "old" ? 3 : 2))
            #expect(await server.writes == 2)
            continue
        default: #expect(model.notices.result == .uncertain)
        }
        #expect(model.reviewIssue(id: 21) == nil)
        await model.confirmIssue(review)
        await model.loadNotices(kind: .failed)
        #expect(model.reviewIssue(id: 21) == nil)
        if let row = model.notices.rows.first { #expect(model.isIssueBlocked(row)) }
        #expect(await server.writes == 1)
    }
}

@Test @MainActor func issueChangesSerializeRetireAndDropLateResponses() async throws {
    for mode in ["held", "expired", "late"] {
        let (model, server) = try await editableIssues(mode)
        let review = try #require(model.reviewIssue(id: 21))
        let first = Task { await model.confirmIssue(review) }
        for _ in 0..<5000 {
            if await server.held { break }
            await Task.yield()
        }
        try #require(await server.held)
        await model.confirmIssue(review)
        await model.refreshNotices()
        #expect(await server.writes == 1)
        #expect(await server.queries.count == 1)
        if mode != "held" { model.clearNotices(); first.cancel() }
        await server.unblock()
        await first.value
        if mode == "held" { #expect(model.notices.result == .acknowledged) }
        else { #expect(model.notices.rows.isEmpty) }
        #expect((model.reader == nil) == (mode == "expired"))
    }
}
#endif
