#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor CollectionFixture {
    private var signedIn = false
    private(set) var paths: [String] = []
    private let mode: String
    init(_ mode: String) { self.mode = mode }
    private var release: CheckedContinuation<Void, Never>?
    var waiting: Bool { release != nil }
    func resume() { release?.resume(); release = nil }

    func send(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "collections.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil)
        let label = #"{"id":"label-1","name":"Travel"}"#
        let route = url.path + (url.query.map { "?" + $0 } ?? "")
        let payload: String
        switch route {
        case "/api/workspace/messages/email:1/detail":
            #expect(url.absoluteString == "https://collections.synthetic.example/api/workspace/messages/email%3A1/detail")
            paths.append(route)
            if mode == "lateDetail" { await withCheckedContinuation { release = $0 } }
            if mode == "expiredDetail" { return .init(status: 401, body: Data()) }
            payload = """
            {"detail":{"body":"<b>Train ticket</b>","messageId":"<train@example.invalid>",
             "date":"2026-03-02T00:00:00.000Z","envelopeRecipient":"team@example.invalid",
             "recipientAddressId":"address-1","html":"ignored","bcc":"hidden"}}
            """.replacingOccurrences(of: mode == "wrongID" ? "<train" : mode == "wrongDate" ? "2026-03-02" :
                mode == "wrongEnvelope" ? "team@" : mode == "wrongAddress" ? "address-1" : "absent",
                with: "mismatch")
        case "/api/workspace/drafts/shared?active=1":
            paths.append(route)
            payload = """
            {"message":{"id":"shared","source":"workspace","folder":"drafts","deliveryStatus":"draft",
             "subject":"Hotel","sentAt":"2026-02-28T00:00:00.000Z","body":"<i>Room</i>","bcc":"hidden"}}
            """.replacingOccurrences(of: "Hotel", with: mode == "changedDraft" ? "Changed" : "Hotel")
        case "/api/workspace/labels":
            payload = mode == "badCatalog" ? "{\"labels\":[\(label),\(label)]}" : "{\"labels\":[\(label)]}"
        case "/api/workspace/mailbox?folder=starred&limit=20",
             "/api/workspace/mailbox?folder=starred&limit=20&cursor=part_2",
             "/api/workspace/mailbox?folder=label&limit=20&label=label-1",
             "/api/workspace/mailbox?folder=label&limit=20&label=label-1&cursor=part_2":
            paths.append(route)
            if mode == "expired" { return .init(status: 401, body: Data()) }
            if mode == "late" || (mode == "lateLabel" && route.contains("folder=label")) { await withCheckedContinuation { release = $0 } }
            let byLabel = route.contains("label=label-1")
            let next = route.hasSuffix("part_2")
            let more = (!byLabel || mode == "labelPages") && (!next || mode == "cycle") && mode != "empty"
            let scope = byLabel ? "label" : "starred"
            let selected = byLabel ? #""label-1""# : "null"
            let inbound = #"{"source":"inbound","id":"email:1","messageId":"<train@example.invalid>","envelopeRecipient":"team@example.invalid","recipientAddressId":"address-1","folder":"inbox","archivedAt":"2026-03-03T00:00:00.000Z","starred":true,"subject":"Train","sentAt":"2026-03-02T00:00:00.000Z","body":"hidden"}"#
            let sent = #"{"source":"workspace","id":"shared","folder":"sent","archivedAt":null,"starred":true,"subject":"Boat","sentAt":"2026-03-01T00:00:00.000Z"}"#
            let draft = #"{"source":"workspace","id":"shared","folder":"drafts","deliveryStatus":"draft","starred":true,"subject":"Hotel","sentAt":"2026-02-28T00:00:00.000Z"}"#
            var rows = next && mode != "duplicate" ? draft : inbound + "," + sent
            if byLabel {
                rows = """
                {"source":"inbound","id":"email:2","folder":"inbox","archivedAt":null,"subject":"Taxi",
                "sentAt":"2026-02-27T00:00:00.000Z","starred":false,"userLabels":[\(mode == "wrongLabel" ? "" : label)]}
                """
            }
            if byLabel && next { rows = rows.replacingOccurrences(of: "email:2", with: "email:3") }
            if mode == "unstarred" { rows = rows.replacingOccurrences(of: "true", with: "false") }
            if mode == "empty" { rows = "" }
            if mode == "wrongSource" { rows = rows.replacingOccurrences(of: "workspace", with: "inbound") }
            payload = """
            {"page":{"folder":"\(scope)","limit":20,"filter":"all","query":"","identityFilter":\(mode == "scope" ? #""unknown""# : "null"),
            "labelId":\(mode == "wrongEcho" ? "null" : selected),"deliveryStatus":null,"messages":[\(rows)],
            "hasMore":\(more),"nextCursor":\(more ? #""part_2""# : "null")}}
            """
        default:
            let response = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: response.status, body: response.data)
        }
        if url.path == "/api/workspace/labels" { paths.append(route) }
        return .init(status: 200, body: Data("{\"ok\":true,\"data\":\(payload)}".utf8))
    }
}

@MainActor private func collections(_ mode: String = "") async throws -> (SelfHostedInbox, CollectionFixture) {
    let origin = try SelfHostedOrigin("https://collections.synthetic.example")
    let fixture = CollectionFixture(mode)
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready)
    return (model, fixture)
}

@Test @MainActor func explicitCollectionsPreserveSourceAndScope() async throws {
    let (model, fixture) = try await collections()
    await model.chooseLabel("label-1")
    #expect(await fixture.paths.isEmpty)
    await model.browseCollection(.starred)
    await model.moreInCollection()
    #expect(model.collection.rows.map(\.folder) == [.archive, .sent, .drafts])
    await model.browseCollection(.labels)
    #expect(model.collection.rows.isEmpty && model.collection.labels.map(\.name) == ["Travel"])
    await model.chooseLabel("other")
    #expect(await fixture.paths.count == 3)
    await model.chooseLabel("label-1")
    #expect(model.collection.rows.map(\.subject) == ["Taxi"])
    model.backToLabels()
    #expect(model.collection.rows.isEmpty && model.collection.labels.count == 1)
    #expect(await fixture.paths.count == 4)
    #expect(model.folder == .inbox && !model.mailboxEditsEnabled)
    await model.signOut()
    #expect(model.collection.labels.isEmpty)
}

@Test @MainActor func invalidCollectionPagesFailClosed() async throws {
    for mode in ["scope", "empty", "badCatalog", "unstarred", "wrongSource", "wrongLabel", "wrongEcho", "cycle", "duplicate", "expired"] {
        let (model, _) = try await collections(mode)
        if ["badCatalog", "wrongLabel", "wrongEcho"].contains(mode) {
            await model.browseCollection(.labels)
            await model.chooseLabel("label-1")
        } else { await model.browseCollection(.starred) }
        if ["cycle", "duplicate"].contains(mode) {
            await model.moreInCollection()
            #expect(model.collection.rows.count == 2)
        } else { #expect(model.collection.rows.isEmpty) }
        if mode == "expired" { #expect(model.reader == nil) }
        else { #expect(model.collection.failed == (mode != "empty")) }
    }
}

@Test @MainActor func dismissedCollectionDoesNotAcceptLatePage() async throws {
    let (model, fixture) = try await collections("late")
    let task = Task { await model.browseCollection(.starred) }
    for _ in 0..<1000 {
        if await fixture.waiting { break }
        await Task.yield()
    }
    try #require(await fixture.waiting)
    model.clearCollection()
    await fixture.resume()
    await task.value
    #expect(model.collection.rows.isEmpty && !model.collection.loading && !model.collection.hasMore)
}
@Test @MainActor func labelPagingRefreshAndBackKeepExactScope() async throws {
    let (model, fixture) = try await collections("labelPages")
    await model.browseCollection(.labels)
    await model.chooseLabel("label-1")
    await model.moreInCollection()
    #expect(model.collection.rows.count == 2 && !model.collection.hasMore)
    await model.refreshCollection()
    #expect(model.collection.rows.count == 1 && model.collection.hasMore)
    #expect(model.collection.selected?.id == "label-1")
    #expect(await fixture.paths.last == "/api/workspace/mailbox?folder=label&limit=20&label=label-1")
    model.backToLabels()
    await model.moreInCollection()
    #expect(!model.collection.hasMore && model.collection.selected == nil)
    #expect(await fixture.paths.count == 4)
}

@Test @MainActor func backDiscardsLateLabelResults() async throws {
    let (model, fixture) = try await collections("lateLabel")
    await model.browseCollection(.labels)
    let task = Task { await model.chooseLabel("label-1") }
    for _ in 0..<1000 {
        if await fixture.waiting { break }
        await Task.yield()
    }
    try #require(await fixture.waiting)
    model.backToLabels()
    await fixture.resume()
    await task.value
    #expect(model.collection.selected == nil && model.collection.rows.isEmpty)
    #expect(model.collection.labels.map(\.name) == ["Travel"])
}
@Test @MainActor func collectionReaderBindsSourceAndPreservesList() async throws {
    let (model, fixture) = try await collections()
    await model.browseCollection(.starred)
    let first = try #require(model.collection.rows.first)
    let sent = try #require(model.collection.rows.last)
    #expect(!sent.canReadText && first.canReadText)
    await model.openCollectionText(sent)
    #expect(await fixture.paths.count == 1)
    await model.openCollectionText(first)
    #expect(model.collection.reading?.text == "<b>Train ticket</b>")
    #expect(model.collection.hasMore && model.collection.rows.count == 2)
    model.closeCollectionText()
    await model.moreInCollection()
    let draft = try #require(model.collection.rows.last)
    #expect(draft.canReadText && draft.id != sent.id)
    await model.openCollectionText(draft)
    #expect(model.collection.reading?.text == "<i>Room</i>")
    model.closeCollectionText()
    await model.refreshCollection()
    await model.openCollectionText(first)
    #expect(model.collection.reading == nil)
    #expect(await fixture.paths.count == 5)
    #expect(!model.mailboxEditsEnabled)
}

@Test @MainActor func unverifiedCollectionTextIsNeverDisplayed() async throws {
    for mode in ["wrongID", "wrongDate", "wrongEnvelope", "wrongAddress", "changedDraft", "expiredDetail"] {
        let (model, fixture) = try await collections(mode)
        await model.browseCollection(.starred)
        if mode == "changedDraft" { await model.moreInCollection() }
        let row = try #require(mode == "changedDraft" ? model.collection.rows.last : model.collection.rows.first)
        await model.openCollectionText(row)
        #expect(model.collection.reading?.text == nil)
        if mode == "expiredDetail" {
            #expect(model.reader == nil && model.collection.rows.isEmpty)
        } else {
            #expect(model.collection.reading?.failed == true)
            #expect(await fixture.paths.count == (mode == "changedDraft" ? 3 : 2))
        }
    }
}

@Test @MainActor func lateCollectionReaderDoesNotReviveAfterBack() async throws {
    let (model, fixture) = try await collections("lateDetail")
    await model.browseCollection(.starred)
    let row = try #require(model.collection.rows.first)
    let task = Task { await model.openCollectionText(row) }
    for _ in 0..<1000 {
        if await fixture.waiting { break }
        await Task.yield()
    }
    try #require(await fixture.waiting)
    model.closeCollectionText()
    await model.browseCollection(.labels)
    await fixture.resume()
    await task.value
    #expect(model.collection.reading == nil && model.collection.labels.count == 1)
}
#endif
