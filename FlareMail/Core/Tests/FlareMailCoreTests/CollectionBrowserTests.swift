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
        case "/api/workspace/mailbox?folder=inbox" where mode.hasPrefix("link"):
            let original = try BundledReadDemo.response(for: url, paginated: true)
            var json = try #require(JSONSerialization.jsonObject(with: original.data) as? [String: Any])
            var data = try #require(json["data"] as? [String: Any])
            var page = try #require(data["page"] as? [String: Any])
            var rows = try #require(page["messages"] as? [[String: Any]])
            let tag = ["id": "label-1", "name": "Travel"]
            rows[0]["userLabels"] = [
                tag, ["id": mode == "linkDuplicate" ? "label-1" : "other",
                      "name": mode == "linkUnsafe" ? "Bad\u{202E}" : "Reading"]
            ]
            page["messages"] = rows
            data["page"] = page
            json["data"] = data
            return .init(status: 200, body: try JSONSerialization.data(withJSONObject: json))
        case "/api/workspace/labels" where mode.hasPrefix("link"):
            paths.append(route)
            if mode == "linkLate" { await withCheckedContinuation { release = $0 } }
            if mode == "linkExpired" { return .init(status: 401, body: Data()) }
            let current = mode == "linkRename" ? label.replacingOccurrences(of: "Travel", with: "Other")
                : mode == "linkReplace" ? label.replacingOccurrences(of: "label-1", with: "label-2") : label
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"labels":[\(current),{"id":"other","name":"Reading"}]}}
            """.utf8))
        case "/api/workspace/labels":
            payload = mode == "badCatalog" ? "{\"labels\":[\(label),\(label)]}" : "{\"labels\":[\(label)]}"
        case "/api/workspace/mailbox?folder=label&limit=20&label=label-1&q=A%2BB%20%26%20%E6%97%85%E8%A1%8C&filter=unread",
             "/api/workspace/mailbox?folder=label&limit=20&label=label-1&q=A%2BB%20%26%20%E6%97%85%E8%A1%8C&filter=unread&cursor=part_2",
             "/api/workspace/mailbox?folder=label&limit=20&label=label-1&filter=starred",
             "/api/workspace/mailbox?folder=starred&limit=20&q=Train&filter=unread":
            paths.append(route)
            if mode == "lateSearch" { await withCheckedContinuation { release = $0 } }
            if mode == "serverFailure" { return .init(status: 500, body: Data()) }
            let byLabel = route.contains("label=label-1")
            let onlyStars = route.contains("filter=starred")
            let next = route.hasSuffix("part_2")
            let more = byLabel && !next && !onlyStars
            let query = mode == "broad" || (next && mode == "pageDrift") || onlyStars ? "" : byLabel ? "A+B & 旅行" : "Train"
            let filter = mode == "filterDrift" ? "all" : onlyStars ? "starred" : "unread"
            let selected = byLabel ? #""label-1""# : "null"
            let flags = mode == "missingRead" ? "" : "\"read\":\(mode == "readRow"),"
            payload = """
            {"page":{"folder":"\(byLabel ? "label" : "starred")","limit":20,"filter":"\(filter)","query":"\(query)",
             "identityFilter":null,"labelId":\(selected),"deliveryStatus":null,"messages":[{
             "id":"email:\(next ? 2 : 1)","source":"inbound","folder":"inbox","subject":"Train",
             "messageId":"<train@example.invalid>","sentAt":"2026-03-02T00:00:00.000Z",
             "envelopeRecipient":"team@example.invalid","recipientAddressId":"address-1",
             \(flags)"starred":\(mode != "notStarred"),"userLabels":[\(mode == "otherLabel" ? "" : label)]}],
             "hasMore":\(more),"nextCursor":\(more ? #""part_2""# : "null")}}
            """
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

@Test @MainActor func messageLabelsRequireAcceptedCurrentInboundAndExplicitSelection() async throws {
    let (model, fixture) = try await collections("link")
    let reader = try #require(model.reader)
    let row = try #require(reader.page?.messages.first)
    #expect(row.messageLabels.map(\.name) == ["Travel", "Reading"])
    #expect(model.messageLabelLink("label-1", rowID: row.id, pageToken: reader.fixtureTriagePageToken) == nil)
    await reader.open(row: 0)
    let token = reader.fixtureTriagePageToken
    #expect(model.messageLabelLink("Travel", rowID: row.id, pageToken: token) == nil)
    #expect(model.messageLabelLink("label-1", rowID: "email:other", pageToken: token) == nil)
    let link = try #require(model.messageLabelLink("label-1", rowID: row.id, pageToken: token))
    #expect(await fixture.paths.isEmpty)
    let body = reader.body
    await model.browseMessageLabel(link)
    #expect(model.collection.selected?.id == "label-1")
    #expect(model.collection.rows.map(\.subject) == ["Taxi"])
    #expect(!model.mailboxEditsEnabled && !model.canCreateLabel)
    #expect(await fixture.paths == ["/api/workspace/labels", "/api/workspace/mailbox?folder=label&limit=20&label=label-1"])
    model.clearCollection()
    #expect(reader.body == body && reader.fixtureTriagePageToken == token)
    await reader.open(row: 0)
    await model.browseMessageLabel(link)
    #expect(await fixture.paths.count == 2)
    #expect(model.collection.rows.isEmpty)
}

@Test @MainActor func messageLabelsRejectMalformedMembershipAndChangedCatalog() async throws {
    for mode in ["linkDuplicate", "linkUnsafe", "linkRename", "linkReplace", "linkExpired"] {
        let (model, fixture) = try await collections(mode)
        let reader = try #require(model.reader)
        let row = try #require(reader.page?.messages.first)
        await reader.open(row: 0)
        let link = model.messageLabelLink("label-1", rowID: row.id, pageToken: reader.fixtureTriagePageToken)
        if mode == "linkDuplicate" || mode == "linkUnsafe" {
            #expect(row.messageLabels.isEmpty && link == nil)
            #expect(await fixture.paths.isEmpty)
        } else {
            await model.browseMessageLabel(try #require(link))
            #expect(await fixture.paths == ["/api/workspace/labels"])
            #expect(model.collection.rows.isEmpty && model.collection.selected == nil)
            #expect(mode == "linkExpired" ? model.reader == nil : model.collection.failed)
        }
    }
}

@Test @MainActor func messageLabelsInvalidateDelayedCatalogWhenLeavingReader() async throws {
    let (model, fixture) = try await collections("linkLate")
    let reader = try #require(model.reader)
    await reader.open(row: 0)
    let row = try #require(reader.page?.messages.first)
    let link = try #require(model.messageLabelLink("label-1", rowID: row.id, pageToken: reader.fixtureTriagePageToken))
    let task = Task { await model.browseMessageLabel(link) }
    for _ in 0..<1000 {
        if await fixture.waiting { break }
        await Task.yield()
    }
    try #require(await fixture.waiting)
    await reader.open(row: 0)
    await fixture.resume()
    await task.value
    #expect(await fixture.paths == ["/api/workspace/labels"])
    #expect(model.collection.selected == nil && model.collection.rows.isEmpty && !model.collection.loading)
}

@Test @MainActor func messageLabelsPreserveCreationEligibilityAfterSearchWithoutReusingReview() async throws {
    let (model, fixture) = try await collections()
    model.setMailboxEditsEnabled(true)
    await model.browseCollection(.labels)
    let review = try #require(model.reviewNewLabel("Reading"))
    await model.chooseLabel("label-1")
    await model.searchCollection("A+B & 旅行", filter: .unread, in: model.collection)
    #expect(!model.collection.failed && !model.canCreateLabel)
    model.backToLabels()
    #expect(model.canCreateLabel)
    await model.createLabel(review)
    #expect(await fixture.paths.count == 3)
    #expect(model.reviewNewLabel("Reading") != nil)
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

@Test @MainActor func collectionSearchBindsEveryPageAndResetsOnlyItsScope() async throws {
    let (model, fixture) = try await collections()
    let reader = try #require(model.reader)
    let original = reader.latestMailboxLoadID
    await model.browseCollection(.labels)
    let catalog = model.collection
    await model.searchCollection("Train", filter: .unread, in: catalog)
    #expect(await fixture.paths == ["/api/workspace/labels"])
    await model.chooseLabel("label-1")
    let start = model.collection
    await model.searchCollection(String(repeating: "🙏", count: 101), filter: .unread, in: start)
    #expect(await fixture.paths.count == 2)
    await model.searchCollection(" A+B & 旅行 ", filter: .unread, in: start)
    #expect(model.collection.query == "A+B & 旅行" && model.collection.filter == .unread)
    #expect(model.collection.hasMore && model.collection.rows.count == 1)
    await model.searchCollection("", filter: .all, in: start)
    #expect(await fixture.paths.count == 3)
    let first = try #require(model.collection.rows.first)
    await model.openCollectionText(first)
    #expect(model.collection.reading?.text == "<b>Train ticket</b>")
    await model.searchCollection("", filter: .all, in: model.collection)
    model.closeCollectionText()
    await model.moreInCollection()
    #expect(model.collection.rows.count == 2 && !model.collection.hasMore)
    let path = "/api/workspace/mailbox?folder=label&limit=20&label=label-1&q=A%2BB%20%26%20%E6%97%85%E8%A1%8C&filter=unread"
    #expect(await fixture.paths.last == path + "&cursor=part_2")
    await model.refreshCollection()
    #expect(await fixture.paths.last == path)
    #expect(model.collection.rows.count == 1 && model.collection.hasMore)
    await model.searchCollection("", filter: .starred, in: model.collection)
    #expect(!model.collection.failed && !model.collection.hasMore && model.collection.rows.count == 1)
    await model.searchCollection("", filter: .all, in: model.collection)
    #expect(model.collection.rows.first?.subject == "Taxi")
    await model.searchCollection("", filter: .starred, in: model.collection)
    model.backToLabels()
    #expect(model.collection.query.isEmpty && model.collection.filter == .all && model.collection.selected == nil)
    await model.browseCollection(.starred)
    await model.searchCollection("Train", filter: .unread, in: model.collection)
    #expect(model.collection.rows.count == 1 && !model.collection.hasMore)
    let count = await fixture.paths.count
    await model.searchCollection("", filter: .starred, in: model.collection)
    #expect(await fixture.paths.count == count)
    model.clearCollection()
    #expect(reader.latestMailboxLoadID == original && model.activeSearch.isEmpty && !model.mailboxEditsEnabled)
}

@Test @MainActor func collectionSearchRejectsWideningAndNeverReplays() async throws {
    for mode in ["broad", "filterDrift", "missingRead", "readRow", "otherLabel", "notStarred", "serverFailure", "pageDrift"] {
        let (model, fixture) = try await collections(mode)
        await model.browseCollection(.labels)
        await model.chooseLabel("label-1")
        let stars = mode == "notStarred"
        await model.searchCollection(stars ? "" : "A+B & 旅行", filter: stars ? .starred : .unread, in: model.collection)
        if mode == "pageDrift" { await model.moreInCollection() }
        #expect(model.collection.failed)
        #expect(model.collection.rows.count == (mode == "pageDrift" ? 1 : 0))
        #expect(await fixture.paths.count == (mode == "pageDrift" ? 4 : 3))
        #expect(model.collection.selected?.id == "label-1")
    }
}

@Test @MainActor func collectionSearchDropsLateLabelResponseAfterBack() async throws {
    let (model, fixture) = try await collections("lateSearch")
    await model.browseCollection(.labels)
    await model.chooseLabel("label-1")
    let page = model.collection
    let task = Task { await model.searchCollection("A+B & 旅行", filter: .unread, in: page) }
    for _ in 0..<1000 {
        if await fixture.waiting { break }
        await Task.yield()
    }
    try #require(await fixture.waiting)
    model.backToLabels()
    await fixture.resume()
    await task.value
    #expect(model.collection.selected == nil && model.collection.rows.isEmpty && !model.collection.failed)
    #expect(model.collection.query.isEmpty && model.collection.filter == .all)
}
#endif
