#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor DraftServer {
    private var signedIn = false
    var requests: [String] = []
    let mode: String
    init(_ mode: String) { self.mode = mode }

    private var release: CheckedContinuation<Void, Never>?
    func resumeDetail() { release?.resume(); release = nil }
    var pending: Bool { release != nil }

    func serve(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "draft.synthetic.example")
        let method = request.httpMethod ?? "GET"
        if url.path == "/api/workspace/session" {
            if method == "POST" { signedIn = true }
            if method == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(method == "GET" && request.httpBody == nil)
        let route = url.path + "?" + (url.query ?? "")
        let row = #"{"id":"draft-a","source":"workspace","folder":"drafts","deliveryStatus":"draft","sentAt":"2026-01-01T00:00:00.000Z","subject":"Alpha","bcc":"hidden@example.invalid"}"#
        var data: String
        switch route {
        case "/api/workspace/mailbox?folder=drafts&limit=20", "/api/workspace/mailbox?folder=drafts&limit=20&cursor=abc_-":
            let next = route.hasSuffix("abc_-")
            let item = next && mode != "duplicate" ? row.replacingOccurrences(of: "draft-a", with: "draft-b") : row
            let more = mode != "empty" && (!next || mode == "cycle")
            data = """
            {"page":{"folder":"drafts","limit":20,"query":"","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"messages":[\(mode == "empty" ? "" : item)],"hasMore":\(more),"nextCursor":\(more ? #""abc_-""# : "null")}}
            """
            if mode == "scoped" { data = data.replacingOccurrences(of: #""identityFilter":null"#, with: #""identityFilter":{}"#) }
            if mode == "wrong" { data = data.replacingOccurrences(of: "drafts", with: "sent") }
            if mode == "unsafe" { data = data.replacingOccurrences(of: "draft-a", with: "../other") }
        case "/api/workspace/drafts/draft-a?active=1":
            if mode == "delayed" { await withCheckedContinuation { release = $0 } }
            if mode == "expired" || mode == "deleted" {
                requests.append(route)
                return .init(status: mode == "expired" ? 401 : 404, body: Data())
            }
            let detail = row.dropLast() + #","body":"<b>literal</b>"}"#
            data = """
            {"message":\(detail),"html":"never","attachments":[{"downloadUrl":"https://blocked.invalid"}],"bodyRevision":"opaque","attachmentRevision":2}
            """
            if mode == "mismatch" { data = data.replacingOccurrences(of: "draft-a", with: "draft-b") }
            if mode == "oversized" { data = data.replacingOccurrences(of: "literal", with: String(repeating: "a", count: 262145)) }
            if mode == "changed" { data = data.replacingOccurrences(of: "2026", with: "2025") }
        default:
            let response = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: response.status, body: response.data)
        }
        requests.append(route)
        return .init(status: 200, body: Data("{\"ok\":true,\"data\":\(data)}".utf8))
    }
}

@Test @MainActor func activeDraftBrowserIsExplicitAndScoped() async throws {
    let (model, server) = try await draftBrowser("")
    #expect(await server.requests.isEmpty)
    await model.openServerDraft(id: "draft-a")
    #expect(await server.requests.isEmpty)
    await model.loadServerDrafts()
    #expect(model.serverDrafts.map(\.id) == ["draft-a"])
    await model.loadServerDrafts(more: true)
    #expect(model.serverDrafts.map(\.id) == ["draft-a", "draft-b"])
    #expect(!model.hasMoreDrafts)
    await model.openServerDraft(id: "draft-a")
    #expect(model.serverDraftText == "<b>literal</b>")
    #expect(!model.mailboxEditsEnabled)
    model.clearServerDrafts()
    #expect(model.serverDraftText == nil && model.serverDrafts.isEmpty)
    #expect(await server.requests.count == 3)
}

@MainActor private func draftBrowser(_ mode: String) async throws -> (SelfHostedInbox, DraftServer) {
    let server = DraftServer(mode)
    let origin = try SelfHostedOrigin("https://draft.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await server.serve($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready)
    return (model, server)
}

@Test @MainActor func activeDraftReaderRejectsUnprovenContent() async throws {
    for mode in ["empty", "wrong", "unsafe", "scoped", "duplicate", "cycle", "mismatch", "changed", "oversized", "deleted", "expired"] {
        let (model, _) = try await draftBrowser(mode)
        await model.loadServerDrafts()
        if mode == "duplicate" || mode == "cycle" { await model.loadServerDrafts(more: true) }
        else { await model.openServerDraft(id: "draft-a") }
        #expect(model.serverDraftText == nil)
        if mode == "expired" { #expect(model.reader == nil && model.serverDrafts.isEmpty) }
        else { #expect(model.serverDraftFailure == (mode != "empty")) }
    }
}

@Test @MainActor func activeDraftDismissalRejectsLateDetail() async throws {
    let (model, server) = try await draftBrowser("delayed")
    await model.loadServerDrafts()
    let read = Task { await model.openServerDraft(id: "draft-a") }
    for _ in 0..<1000 {
        if await server.pending { break }
        await Task.yield()
    }
    try #require(await server.pending)
    model.clearServerDrafts()
    await server.resumeDetail()
    await read.value
    #expect(model.serverDraftText == nil && model.serverDrafts.isEmpty)
    #expect(model.selectedServerDraft == nil && !model.serverDraftLoading)
}
#endif
