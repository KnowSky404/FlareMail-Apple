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
        case "/api/workspace/mailbox?folder=drafts&limit=20&q=subject:%22A%2BB%20%26%20%E6%97%85%E8%A1%8C%22&filter=starred",
             "/api/workspace/mailbox?folder=drafts&limit=20&q=subject:%22A%2BB%20%26%20%E6%97%85%E8%A1%8C%22&filter=starred&cursor=abc_-",
             "/api/workspace/mailbox?folder=drafts&limit=20&filter=starred":
            if mode == "lateSearch" || mode == "late401" {
                await withCheckedContinuation { release = $0 }
            }
            if mode == "rejectedSearch" || mode == "late401" {
                requests.append(route)
                return .init(status: mode == "late401" ? 401 : 500, body: Data())
            }
            let next = route.hasSuffix("abc_-")
            let marked = String(row.dropLast()) + #","starred":true}"#
            let item = next ? marked.replacingOccurrences(of: "draft-a", with: "draft-b") : marked
            let query = route.contains("&q=") ? #"subject:\"A+B & 旅行\""# : ""
            data = """
            {"page":{"folder":"drafts","limit":20,"query":"\(query)","filter":"starred","category":"all",
            "identityFilter":null,"deliveryStatus":null,"messages":[\(item)],"hasMore":\(!next),
            "nextCursor":\(next ? "null" : #""abc_-""#)}}
            """
            if mode == "changedQuery" { data = data.replacingOccurrences(of: "A+B", with: "A B") }
            if mode == "widerFilter" { data = data.replacingOccurrences(of: #""filter":"starred""#, with: #""filter":"all""#) }
            if mode == "wrongStar" { data = data.replacingOccurrences(of: #""starred":true"#, with: #""starred":false"#) }
            if mode == "label" { data = data.replacingOccurrences(of: #""identityFilter":null"#, with: #""identityFilter":null,"labelId":"wrong""#) }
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
            if mode == "search" { data = data.replacingOccurrences(of: #""body":"#, with: #""starred":true,"body":"#) }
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
private func draftCriteria() -> MailboxSearchForm {
    var criteria = MailboxSearchForm()
    criteria.subject = " A+B & 旅行 "
    return criteria
}

@Test @MainActor func draftSearchRetainsScopeThroughPagingReadingAndRefresh() async throws {
    let (model, server) = try await draftBrowser("search")
    await model.searchServerDrafts(draftCriteria(), starredOnly: true)
    #expect(model.draftSearch.query == #"subject:"A+B & 旅行""#)
    #expect(model.draftSearch.starredOnly && model.hasMoreDrafts)
    await model.loadServerDrafts(more: true)
    #expect(model.serverDrafts.map(\.id) == ["draft-a", "draft-b"])
    await model.openServerDraft(id: "draft-a")
    #expect(model.serverDraftText == "<b>literal</b>")
    model.closeServerDraft()
    #expect(model.serverDrafts.count == 2 && !model.hasMoreDrafts)
    await model.loadServerDrafts()
    #expect(model.hasMoreDrafts && model.serverDrafts.count == 1)
    await model.searchServerDrafts(MailboxSearchForm(), starredOnly: true)
    #expect(model.draftSearch.starredOnly && model.draftSearch.query.isEmpty)
    await model.resetServerDraftSearch()
    #expect(!model.draftSearch.applied && !model.serverDraftFailure)
    let requests = await server.requests
    #expect(requests.count == 6)
    #expect(requests.first == requests.dropFirst(3).first)
    #expect(requests.last == "/api/workspace/mailbox?folder=drafts&limit=20")
    #expect(model.folder == .inbox && !model.mailboxEditsEnabled && model.activeSearch.isEmpty)
}

@Test @MainActor func draftSearchRejectsUnprovenScopesAndInvalidInput() async throws {
    for mode in ["changedQuery", "widerFilter", "wrongStar", "label", "rejectedSearch", "missingDetailStar"] {
        let (model, server) = try await draftBrowser(mode)
        await model.searchServerDrafts(draftCriteria(), starredOnly: true)
        if mode == "missingDetailStar" { await model.openServerDraft(id: "draft-a") }
        else { #expect(model.serverDrafts.isEmpty) }
        #expect(model.serverDraftFailure && model.draftSearch.applied && model.serverDraftText == nil)
        #expect(await server.requests.count == (mode == "missingDetailStar" ? 2 : 1))
    }
    let (model, server) = try await draftBrowser("")
    var criteria = MailboxSearchForm()
    criteria.subject = #"Library" is:trash"#
    #expect(ActiveDraft.Search(criteria, starredOnly: false)?.query == #"subject:"Library\" is:trash""#)
    criteria.subject = String(repeating: "旅", count: 200)
    await model.searchServerDrafts(criteria, starredOnly: true)
    #expect(await server.requests.isEmpty)
}

@Test @MainActor func draftSearchDropsLateResponsesButRetiresExpiredSession() async throws {
    for mode in ["lateSearch", "late401"] {
        let (model, server) = try await draftBrowser(mode)
        let read = Task { await model.searchServerDrafts(draftCriteria(), starredOnly: true) }
        for _ in 0..<2000 {
            if await server.pending { break }
            await Task.yield()
        }
        try #require(await server.pending)
        model.clearServerDrafts()
        if mode == "late401" { read.cancel() }
        await server.resumeDetail()
        await read.value
        #expect(!model.draftSearch.applied && !model.serverDraftLoading && model.serverDrafts.isEmpty)
        #expect((model.reader == nil) == (mode == "late401"))
    }
}
#endif
