#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor TrashServer {
    var requests: [String] = []
    private var authenticated = false
    let mode: String
    init(_ mode: String) { self.mode = mode }
    private var resume: CheckedContinuation<Void, Never>?
    var held: Bool { resume != nil }
    func unblock() { resume?.resume(); resume = nil }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "trash.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { authenticated = true }
            if request.httpMethod == "DELETE" { authenticated = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(authenticated),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil)
        guard url.path == "/api/workspace/trash" else {
            let response = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: response.status, body: response.data)
        }
        let query = url.query ?? ""
        requests.append(query)
        if mode == "401" { return .init(status: 401, body: Data()) }
        if mode == "late" { await withCheckedContinuation { resume = $0 } }
        let first = query == "limit=20"
        let more = (first && mode != "empty") || mode == "cycle"
        let inbound = #"{"id":"email:1","kind":"inbound","deletedAt":"2026-01-03T10:00:00.000Z","originalFolder":"archive","message":{"id":"email:1","source":"inbound","folder":"inbox","subject":"Return","archivedAt":"2026-01-02T10:00:00.000Z","body":"hidden"}}"#
        let sent = #"{"id":"shared","kind":"workspace","deletedAt":"2026-01-02T10:00:00.000Z","originalFolder":"sent","message":{"id":"shared","source":"workspace","folder":"sent","subject":"Parcel"}}"#
        let draft = #"{"id":"shared","kind":"draft","deletedAt":"2026-01-01T10:00:00.000Z","originalFolder":"drafts","message":{"id":"shared","source":"workspace","folder":"drafts","subject":"Proposal","bcc":"private"}}"#
        var rows = first ? inbound + "," + sent : draft
        switch mode {
        case "metadata", "badStamp", "badFlag", "deletion", "quarantine", "late401":
            if mode == "late401" && !first {
                await withCheckedContinuation { resume = $0 }
                return .init(status: 401, body: Data())
            }
            rows = rows.replacingOccurrences(of: #""subject":"Return""#,
                with: #""subject":"Réturn 旅行 +","sentAt":"2026-01-01T10:00:00Z","read":false,"starred":true"#)
                .replacingOccurrences(of: #""subject":"Parcel""#, with: #""subject":"Parcel","read":true,"starred":false"#)
                .replacingOccurrences(of: #""subject":"Proposal""#, with: #""subject":"Proposal","read":true,"starred":true"#)
            if mode == "badStamp" { rows = rows.replacingOccurrences(of: "2026-01-01T10:00:00Z", with: "bad") }
            if mode == "badFlag" { rows = rows.replacingOccurrences(of: #""read":false"#, with: #""read":1"#) }
            if mode == "deletion" { rows = rows.replacingOccurrences(of: #""read":false"#, with: #""deletedAt":"other""#) }
            if mode == "quarantine" { rows = rows.replacingOccurrences(of: #""read":false"#, with: #""quarantinedAt":"present""#) }
        case "empty": rows = ""
        case "duplicate": if !first { rows = sent }
        case "wrong": rows = rows.replacingOccurrences(of: "archive\"", with: "sent\"")
        case "id": rows = rows.replacingOccurrences(of: #""id":"shared","source""#, with: #""id":"other","source""#)
        case "date": rows = rows.replacingOccurrences(of: "2026-", with: "bad-")
        default: break
        }
        return .init(status: 200, body: Data("""
        {"ok":true,"data":{"items":[\(rows)],"nextCursor":\(more ? #""page_2-""# : "null"),"hasMore":\(more)}}
        """.utf8))
    }
}

@MainActor private func trashModel(_ mode: String) async throws -> (SelfHostedInbox, TrashServer) {
    let fixture = TrashServer(mode)
    let origin = try SelfHostedOrigin("https://trash.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready)
    return (model, fixture)
}

@Test @MainActor func trashFiltersAndMetadataStayOnLoadedRows() async throws {
    let (model, server) = try await trashModel("metadata")
    await model.loadTrash()
    let first = try #require(model.trashRows.first)
    #expect(first.kind == .inbound && first.read == false && first.starred == true)
    #expect(first.messageTime == MailSummaryTimestamp.parse("2026-01-01T10:00:00Z"))
    #expect(first.archiveTime == MailSummaryTimestamp.parse("2026-01-02T10:00:00.000Z"))
    var filter = TrashSummary.Filter()
    filter.subject = " return 旅行 + "
    filter.folder = .archive
    filter.flag = .unread
    #expect(filter.results(in: model.trashRows).map(\.id) == [first.id])
    filter.folder = .sent
    #expect(filter.results(in: model.trashRows).isEmpty)
    filter.folder = nil
    for term in ["hidden", "is:trash", ".*", "email:1"] {
        filter.subject = term
        #expect(filter.results(in: model.trashRows).isEmpty)
    }
    filter.subject = ""
    filter.flag = .starred
    filter.folder = .drafts
    #expect(filter.results(in: model.trashRows).isEmpty && model.hasMoreTrash)
    #expect(await server.requests == ["limit=20"])
    await model.loadTrash(more: true)
    let draft = try #require(filter.results(in: model.trashRows).first)
    #expect(draft.id == "draft:shared" && draft.kind == .draft && draft.read == nil)
    filter.folder = nil
    #expect(filter.results(in: model.trashRows).map(\.id) == ["inbound:email:1", "draft:shared"])
    filter.flag = .all
    #expect(!filter.active && filter.results(in: model.trashRows).count == 3)
    #expect(await server.requests == ["limit=20", "limit=20&cursor=page_2-"])
    await model.loadTrash()
    #expect(model.trashRows.first?.observation != first.observation)
    #expect(model.trashRows.first?.id == first.id && model.folder == .inbox)
}

@Test @MainActor func trashMissingFlagsNeverImplyUnreadOrStarred() async throws {
    let (model, _) = try await trashModel("")
    await model.loadTrash()
    var filter = TrashSummary.Filter()
    #expect(model.trashRows.count == 2)
    for flag in [TrashSummary.Filter.Flag.unread, .starred] {
        filter.flag = flag
        #expect(filter.results(in: model.trashRows).isEmpty)
    }
    for mode in ["badStamp", "badFlag", "deletion", "quarantine"] {
        let (invalid, _) = try await trashModel(mode)
        await invalid.loadTrash()
        #expect(invalid.trashRows.isEmpty && invalid.trashFailure)
    }
}

@Test @MainActor func trashCancelledContinuationStillRetiresOnExpiry() async throws {
    let (model, server) = try await trashModel("late401")
    await model.loadTrash()
    let task = Task { await model.loadTrash(more: true) }
    for _ in 0..<10000 {
        if await server.held { break }
        await Task.yield()
    }
    try #require(await server.held)
    model.clearTrash()
    task.cancel()
    await server.unblock()
    await task.value
    #expect(model.reader == nil && model.trashRows.isEmpty && !model.hasMoreTrash)
}

@Test @MainActor func trashReadsOnlyExplicitOwnerPages() async throws {
    let (model, server) = try await trashModel("")
    #expect(await server.requests.isEmpty)
    await model.loadTrash()
    #expect(model.trashRows.map(\.originalFolder) == [.archive, .sent])
    await model.loadTrash(more: true)
    #expect(model.trashRows.map(\.subject) == ["Return", "Parcel", "Proposal"])
    #expect(Set(model.trashRows.map(\.id)).count == 3)
    await model.loadTrash(more: true)
    #expect(await server.requests == ["limit=20", "limit=20&cursor=page_2-"])
    #expect(!model.mailboxEditsEnabled && model.folder == .inbox)
    await model.loadTrash()
    #expect(model.trashRows.count == 2)
    await model.signOut()
    #expect(model.trashRows.isEmpty && !model.hasMoreTrash)
}

@Test @MainActor func trashRejectsMismatchedRowsAndCursors() async throws {
    for mode in ["empty", "duplicate", "cycle", "wrong", "id", "date", "401"] {
        let (model, _) = try await trashModel(mode)
        await model.loadTrash()
        if mode == "duplicate" || mode == "cycle" {
            await model.loadTrash(more: true)
            #expect(model.trashRows.count == 2)
        } else { #expect(model.trashRows.isEmpty) }
        if mode == "401" { #expect(model.reader == nil) }
        else { #expect(model.trashFailure == (mode != "empty")) }
    }
}

@Test @MainActor func trashDismissalDropsLatePage() async throws {
    let (model, server) = try await trashModel("late")
    let task = Task { await model.loadTrash() }
    for _ in 0..<1000 {
        if await server.held { break }
        await Task.yield()
    }
    try #require(await server.held)
    model.clearTrash()
    await server.unblock()
    await task.value
    #expect(model.trashRows.isEmpty && !model.trashLoading && !model.hasMoreTrash)
}
#endif
