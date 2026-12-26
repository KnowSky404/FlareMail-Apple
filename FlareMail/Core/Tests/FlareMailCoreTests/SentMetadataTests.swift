#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation
import CryptoKit
import Testing
@testable import FlareMailCore

private actor SentHeaderFixture {
    var signedIn = false
    var paths: [String] = []
    let mode: String
    init(_ mode: String) { self.mode = mode }
    // Opaque, expired signatures issued and consumed by the pinned Web test database.
    // No signing material, cookie, real message, service or application clock override.
    private func activeSearch(_ request: URLRequest, _ url: URL) async throws -> PREPasswordSession.Reply {
        let body = url.path == "/api/workspace/mailbox/search/body"
        let params = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let query = try #require(params.first(where: { $0.name == "query" })?.value)
        let status = params.first(where: { $0.name == "status" })?.value
        let signature: String
        let paging = mode == "typed-paging"
        let pageCursor = "eyJ2ZXJzaW9uIjozLCJmb2xkZXIiOiJzZW50Iiwic2VjdGlvbiI6InNlbnQiLCJxdWVyeSI6IuaXheihjCvwn5qGZcyBIiwiZmlsdGVyIjoiYWxsIiwiY2F0ZWdvcnkiOiJhbGwiLCJpZGVudGl0eUZpbHRlciI6bnVsbCwiZGVsaXZlcnlTdGF0dXMiOm51bGwsImxhYmVsSWQiOm51bGwsInRpbWVzdGFtcCI6IjIwMjYtMDItMDFUMTA6MDA6MDBaIiwiaWQiOiJoaXQtMDEiLCJlbnRpdHlLaW5kIjoibWVzc2FnZSIsIm1hYyI6InA0Um1LVjJFWnJFd1JiOWx4TVFXZ0lzNXJSSGx6cEVFbTBleFh5OUJ1RHMifQ"
        let continuing = paging && !body && paths.count > 1
        switch (query, status) {
        case ("旅行+🚆e\u{301}", nil) where paging:
            signature = "sp1.1700000300.LNYrqRszTaHilLJHPmcYDDHuo2yl6LUgVbQfxG8BaAE.ZxfzuREIeLahgAd9hSoMxQiniIjRcnzQNWwt8Hvtfa8"
        case ("books", nil): signature = "sp1.1700000300.fXBWrTedO-WC2jE01aJWD5JJVakQsgsWJ0fHYc83Rgw.Zcm1uinrs9ETNgmIT1FbZeX0_FEI7r0jJZxcWASI3gk"
        case ("旅行+🚆é", nil): signature = "sp1.1700000300.XvZOjbIWZB248WF6xUQEY1vm30RZEtEEqT9lWzzpkPw.h1Fmo3-9FIImKBsThnnkvMFlmjAC7v46srDZy1yy_lk"
        case ("subject:\"book\" to:\"desk\" has:attachment", nil): signature = "sp1.1700000300.Mzd6a9k0yW2xQs0_BgGw-dd17lsQnArATcQf-lKsD7U.3vBwgf_jjnkJCPu99AVagMkd9CXDP9ILldehZa6b7hs"
        case ("books", "submitted"): signature = "sp1.1700000300.qh9NEl0JebEPchI_OntUsX2_vBlwe2tMECvrR1BfgXE.tq1HH_3su9eUPyzfLfPAG3r4qiJmDZoKJ6VeTsaKoiE"
        default: Issue.record("Unexpected active search criteria"); return .init(status: 400, body: Data())
        }
        if query.contains("+") { #expect(url.absoluteString.contains("%2B")) }
        let pin = request.value(forHTTPHeaderField: "X-Search-Proof")
        #expect(pin == (body ? signature : nil))
        #expect(!url.absoluteString.contains("sp1."))
        let criteria = ["folder","query","filter"] + (status == nil ? [] : ["status"])
        let pagingFields = continuing ? ["limit","cursor"] : ["limit"]
        #expect(params.map(\.name) == criteria + (body ? ["id","entityKind","domainId","addressId"] : pagingFields))
        if continuing { #expect(params.last?.value == pageCursor) }
        #expect(params.first?.value == "sent" && params[2].value == "all")
        if body { #expect(params.suffix(4).compactMap(\.value) == ["demo-sent","message","zone","addr"]) }
        else { #expect(params.first(where: { $0.name == "limit" })?.value == "40") }
        var item: [String: Any] = [
            "ownerUserId":"owner-1", "id":"demo-sent", "entityKind":"message", "folder":"sent",
            "addressId":"addr", "domainId":"zone", "status":"active",
            "revision":String(signature.split(separator: ".")[2]), "expiresAt":1_700_000_300
        ]
        if body {
            item["version"] = 1
            item["body"] = "<b>原文</b>\n+"
            item["bodyState"] = "text"
            switch mode {
            case "typed-owner": item["ownerUserId"] = "other"
            case "typed-id": item["id"] = "other"
            case "typed-draft": item["entityKind"] = "draft"
            case "typed-folder": item["folder"] = "inbox"
            case "typed-deleted": item["deletedAt"] = "now"
            case "typed-old": item["version"] = nil
            case "typed-domain": item["domainId"] = "other"
            case "typed-address": item["addressId"] = "other"
            case "typed-revision": item["revision"] = "changed"
            case "typed-expiry": item["expiresAt"] = 1_700_000_301
            case "typed-state": item["bodyState"] = "empty"
            case "typed-409": return .init(status: 409, body: Data())
            case "typed-late", "typed-401":
                await withCheckedContinuation { release = $0 }
                if mode == "typed-401" { return .init(status: 401, body: Data()) }
            default: break
            }
        } else {
            if mode == "typed-503" { return .init(status: 503, body: Data()) }
            if mode == "typed-waitPage" || mode == "typed-changePage" { await withCheckedContinuation { release = $0 } }
            item["proof"] = signature
            item["subject"] = "Thanks for holding the book"
            item["sentAt"] = "2026-01-01T10:00:00Z"
            item["read"] = true
            item["starred"] = false
            item["deliveryStatus"] = "submitted"
            var page: [String: Any] = ["version":1,"folder":"sent","filter":"all","category":"all","query":query,
                "identityFilter":NSNull(),"deliveryStatus":status as Any? ?? NSNull(),"limit":40,
                "nextCursor":NSNull(),"hasMore":false]
            switch mode {
            case "typed-pageOwner": item["ownerUserId"] = "foreign"
            case "typed-pageSender": item["addressId"] = "different"
            case "typed-pageProof": item["proof"] = String(signature.dropLast())
            case "typed-pageTime": item["expiresAt"] = 1_700_000_000
            case "typed-pageQuery": page["query"] = "other"
            case "typed-pageCursor": page["nextCursor"] = "legacy"
            case "typed-pageScope": page["identityFilter"] = ["kind":"domain","id":"zone"]
            case "typed-pageStatus": page["deliveryStatus"] = "queued"
            case "typed-pageState": item["status"] = "deleted"
            case "typed-pageRevision": item["revision"] = String(repeating:"a", count:43)
            default: break
            }
            page["messages"] = mode == "typed-duplicate" ? [item,item] : [item]
            if paging && !continuing {
                // Only the original selected proof can be submitted. These unselected
                // rows exercise the scoped Unicode continuation and byte ordering.
                page["messages"] = (1...40).reversed().map { n -> [String: Any] in
                    var earlier = item
                    earlier["id"] = String(format: "hit-%02d", n)
                    earlier["sentAt"] = "2026-02-01T10:00:00Z"
                    earlier["deliveryStatus"] = NSNull()
                    earlier["proof"] = String(signature.dropLast(2)) + String(format: "%02d", n)
                    return earlier
                }
                page["hasMore"] = true
                page["nextCursor"] = pageCursor
            }
            item = ["page":page]
        }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok":true,"data":item]))
    }

    private var release: CheckedContinuation<Void, Never>?
    var waiting: Bool { release != nil }
    func resume() { release?.resume(); release = nil }

    func exchange(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "headers.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil && signedIn)
        if url.path == "/api/workspace/mailbox/metrics" { return .init(status: 404, body: Data()) }
        if url.path == "/api/workspace/mailbox" {
            if mode.hasPrefix("typed"), let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
               items.first?.value == "sent", let query = items.first(where: { $0.name == "q" })?.value {
                let status = items.first(where: { $0.name == "status" })?.value
                let echo = mode == "typed-badQuery" ? query.precomposedStringWithCanonicalMapping : query
                return .init(status: 200, body: try typedPage(query: echo, fault: String(mode.dropFirst(6)),
                                                              searchStatus: status))
            }
            let response = try BundledReadDemo.response(for: url, paginated: true)
            if mode.hasPrefix("typed"), url.query == "folder=sent&status=submitted" {
                return .init(status: 200, body: try typedPage())
            }
            return .init(status: response.status, body: response.data)
        }
        paths.append(url.absoluteString)
        if url.path.hasPrefix("/api/workspace/mailbox/search") { return try await activeSearch(request, url) }
        if url.path.hasSuffix("/export") {
            #expect(url.path == "/api/workspace/messages/demo-sent/attachments/file-1/export")
            #expect(request.value(forHTTPHeaderField: "Range") == nil)
            let revision = "v2." + String(repeating: "a", count: 64)
            if url.query == "entityKind=message&folder=sent&mode=metadata" {
                #expect(request.value(forHTTPHeaderField: "X-Attachment-Revision") == nil)
                #expect(request.value(forHTTPHeaderField: "X-Attachment-SHA256") == nil)
                if mode == "typed-export-old" { return .init(status: 404, body: Data()) }
                if mode == "typed-export-slow" { await withCheckedContinuation { release = $0 } }
                return .init(status: 200, body: try exportMetadata())
            }
            #expect(url.query == "entityKind=message&folder=sent&mode=download")
            #expect(request.value(forHTTPHeaderField: "X-Attachment-Revision") == revision)
            #expect(request.value(forHTTPHeaderField: "X-Attachment-SHA256") == abcHash)
            #expect(request.value(forHTTPHeaderField: "Accept-Encoding") == "identity")
            if mode == "typed-export-late" || mode == "typed-export-401" {
                await withCheckedContinuation { release = $0 }
                if mode == "typed-export-401" { return .init(status: 401, body: Data()) }
            }
            if mode == "typed-export-conflict" { return .init(status: 409, body: Data()) }
            return .init(status: 200, body: Data("abc".utf8), fileHeaders: exportHeaders)
        }
        if url.path.hasSuffix("/delivery") {
            #expect(url.absoluteString == "https://headers.synthetic.example/api/workspace/messages/demo-sent/delivery?entityKind=message&folder=sent")
            if mode == "typed-late" || mode == "typed-401" { await withCheckedContinuation { release = $0 } }
            if let code = Int(mode.dropFirst(6)) { return .init(status: code, body: Data()) }
            return .init(status: 200, body: try timelineFixture(mode))
        }
        if url.path.hasSuffix("/body") {
            #expect(url.absoluteString == "https://headers.synthetic.example/api/workspace/messages/demo-sent/body?entityKind=message&folder=sent")
            if mode == "typed-late" || mode == "typed-401" { await withCheckedContinuation { release = $0 } }
            if let code = Int(mode.dropFirst(6)) { return .init(status: code, body: Data()) }
            var data: [String: Any] = ["id": "demo-sent", "entityKind": "message", "folder": "sent",
                "ownerUserId": "owner-1", "bodyState": "text", "body": "<b>原文</b>\n+",
                "attachments": [["downloadUrl": "https://blocked.invalid/never"]]]
            switch mode {
            case "typed-files": data["attachments"] = [sentFile()]
            case let mode where mode.hasPrefix("typed-export"):
                data["attachments"] = [sentFile().merging(["contentId": NSNull()]) { _, new in new }]
            case "typed-empty": data["bodyState"] = "empty"; data["body"] = ""
            case "typed-draft": data["entityKind"] = "draft"
            case "typed-folder": data["folder"] = "inbox"
            case "typed-deleted": data["deletedAt"] = "2026-10-01T00:00:00Z"
            case "typed-owner": data["ownerUserId"] = "owner-2"
            case "typed-id": data["id"] = "other"
            case "typed-state": data["bodyState"] = "empty"
            case "typed-missing": data["bodyState"] = nil
            case "typed-old": data = ["body": "unsafe fallback"]
            case "typed-large": data["body"] = String(repeating: "一", count: 100_000)
            default: break
            }
            return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": data]))
        }
        #expect(url.absoluteString == "https://headers.synthetic.example/api/workspace/messages/demo-sent")
        if mode == "late" || mode == "expired" { await withCheckedContinuation { release = $0 } }
        if mode == "expired" { return .init(status: 401, body: Data()) }
        var data: [String: Any] = [
            "id": "demo-sent", "source": "workspace", "folder": "sent", "body": "",
            "subject": "Thanks for holding the book", "sentAt": "2026-01-01T10:00:00Z",
            "fromEmail": "reader@demo.example", "toEmail": "desk@juniper.example",
            "toAddresses": [["email": "desk@juniper.example"], ["email": "second@example.invalid"]],
            "ccAddresses": [["email": "copy@example.invalid"]],
            "bccAddresses": [["email": "private@example.invalid"]],
            "deliveryStatus": "submitted", "deliveryAttempts": 1, "deliveryError": "not for display",
            "deliveryIdempotencyKey": "not for display", "deliveryResponsePreview": "not for display"
        ]
        switch mode {
        case "changedStatus": data["deliveryStatus"] = "delivered"
        case "wrongID": data["id"] = "other"
        case "wrongSender": data["senderAddressId"] = "new"
        case "wrongFrom": data["fromEmail"] = "other@example.invalid"
        case "wrongFirst": data["toEmail"] = "other@example.invalid"
        case "wrongDate": data["sentAt"] = "2026-01-02T10:00:00Z"
        case "wrongSubject": data["subject"] = "Different subject"
        case "draft": data["folder"] = "drafts"
        case "inbound": data["source"] = "inbound"
        case "body": data["body"] = "unexpected text"
        case "missing": data.removeValue(forKey: "bccAddresses")
        case "duplicate": data["bccAddresses"] = [["email": "Desk@juniper.example"]]
        case "unsafe": data["ccAddresses"] = [["email": "hidden\n@example.invalid"]]
        case "many": data["ccAddresses"] = (1...51).map { ["email": "addr\($0)@example.invalid"] }
        case "unknown": data["deliveryStatus"] = "unknown provider text"
        case "oversized": data["deliveryError"] = String(repeating: "X", count: 300_000)
        default: break
        }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["message": data]]))
    }
}

@MainActor private func sentHeaderSession(_ fixture: SentHeaderFixture) async throws -> SelfHostedInbox {
    let origin = try SelfHostedOrigin("https://headers.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url, searchNow: { 1_700_000_000 }) { try await fixture.exchange($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    return model
}

@Test @MainActor func sentHeadersRequireCurrentPageAndNeverOpenBody() async throws {
    let fixture = SentHeaderFixture("ok")
    let model = try await sentHeaderSession(fixture)
    let reader = try #require(model.reader)
    let previous = reader.fixtureTriagePageToken
    #expect(await model.sentHeaders(rowID: "demo-sent", pageToken: previous) == nil)
    await model.show(.sent)
    let token = reader.fixtureTriagePageToken
    #expect(await model.sentHeaders(rowID: "demo-sent", pageToken: previous) == nil)
    #expect(await model.sentHeaders(rowID: "not-on-page", pageToken: token) == nil)
    #expect(await fixture.paths.isEmpty)
    let value = await model.sentHeaders(rowID: "demo-sent", pageToken: token)
    #expect(value?.to == ["desk@juniper.example", "second@example.invalid"])
    #expect(value?.cc == ["copy@example.invalid"] && value?.bcc == ["private@example.invalid"])
    #expect(value?.status == .submitted && value?.attempts == 1)
    #expect(!model.canOpenCurrentFolder && reader.body == nil && reader.selection == nil)
    #expect(!model.mailboxEditsEnabled && reader.fixtureTriagePageToken == token)
    #expect(await fixture.paths.count == 1)
}

@Test @MainActor func sentStatusDetailMustStillMatchSelection() async throws {
    let fixture = SentHeaderFixture("changedStatus")
    let model = try await sentHeaderSession(fixture)
    await model.show(.sent)
    await model.changeFilter(.submitted, in: .sent)
    let reader = try #require(model.reader)
    #expect(reader.page?.messages.first?.filteredStatus == .submitted)
    #expect(await model.sentHeaders(rowID: "demo-sent", pageToken: reader.fixtureTriagePageToken) == nil)
    #expect(await fixture.paths.count == 1)
}

@Test @MainActor func sentHeadersRejectUnboundOrMalformedDetail() async throws {
    for mode in ["wrongID", "wrongSender", "wrongFrom", "wrongFirst", "wrongDate", "wrongSubject", "draft", "inbound",
                 "body", "missing", "duplicate", "unsafe", "many", "unknown", "oversized"] {
        let fixture = SentHeaderFixture(mode)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        let reader = try #require(model.reader)
        let value = await model.sentHeaders(rowID: "demo-sent", pageToken: reader.fixtureTriagePageToken)
        #expect(value == nil)
        #expect(await fixture.paths.count == 1)
    }
}

@Test @MainActor func sentHeadersDropLateResponsesAndRetireCancelledUnauthorized() async throws {
    for mode in ["late", "expired"] {
        let fixture = SentHeaderFixture(mode)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let request = Task { await model.sentHeaders(rowID: "demo-sent", pageToken: token) }
        for _ in 0..<2000 {
            if await fixture.waiting { break }
            await Task.yield()
        }
        try #require(await fixture.waiting)
        await model.changeFilter(.attention, in: .sent)
        if mode == "expired" { request.cancel() }
        await fixture.resume()
        #expect(await request.value == nil)
        #expect((model.reader == nil) == (mode == "expired"))
        #expect(await fixture.paths.count == 1)
    }
}

private func typedPage(query: String = "", owner: String = "owner-1", id: String = "demo-sent",
                       cursor: String? = nil, fault: String = "", searchStatus: String? = "submitted") throws -> Data {
    var message: [String: Any] = [
        "id": id, "source": "workspace", "folder": "sent", "body": "", "preview": "Not the body",
        "subject": "Thanks for holding the book", "sentAt": "2026-01-01T10:00:00Z", "read": true,
        "fromName": "Demo", "fromEmail": "reader@demo.example", "toEmail": "desk@juniper.example",
        "deliveryStatus": "submitted", "entityKind": "message", "ownerUserId": owner
    ]
    if !query.isEmpty && fault != "incomplete" {
        message["toAddresses"] = [["email": "desk@juniper.example"]]
        message["ccAddresses"] = [["email": "cc@example.invalid"]]
        message["bccAddresses"] = [["email": "blind@example.invalid"]]
        message["deliveryAttempts"] = 1
        message["archivedAt"] = NSNull()
        message["senderAddressId"] = fault == "noSender" ? NSNull() as Any : "addr"
        message["starred"] = false
        message["deliveryError"] = "private"
        message["searchSnippet"] = "private"
    }
    switch fault {
    case "noBcc": message["bccAddresses"] = nil
    case "unsafe": message["ccAddresses"] = [["email": "bad\n@example.invalid"]]
    case "wrongTo": message["toAddresses"] = [["email": "other@example.invalid"]]
    case "noArchive": message["archivedAt"] = nil
    case "rowDeleted": message["deletedAt"] = "2026-04-01T00:00:00Z"
    case "kind": message["entityKind"] = "draft"
    case "no-kind": message["entityKind"] = nil
    case "no-owner": message["ownerUserId"] = nil
    case "body": message["body"] = "unexpected"
    case "legacy": message["entityKind"] = nil; message["ownerUserId"] = nil
    default: break
    }
    var page: [String: Any] = [
        "messages": [message], "folder": "sent", "section": "sent", "filter": "all", "category": "all",
        "identityFilter": NSNull(), "labelId": NSNull(), "query": query, "deliveryStatus": searchStatus as Any? ?? NSNull(),
        "limit": 40, "nextCursor": cursor as Any? ?? NSNull(), "hasMore": cursor != nil
    ]
    if fault == "legacy" || fault == "no-section" { page["section"] = nil }
    if fault == "section" { page["section"] = "archive" }
    if fault == "label" { page["labelId"] = "foreign" }
    if fault == "mixed" {
        var other = message
        other["ownerUserId"] = "foreign"
        other["id"] = "second"
        page["messages"] = [message, other]
    }
    return try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": page]])
}

@Test @MainActor func typedSentTextRequiresReviewedRowAndNeverFallsBack() async throws {
    for mode in ["ok", "typed-ok", "typed-deleted", "typed-empty", "typed-draft", "typed-owner", "typed-id", "typed-state",
                 "typed-folder", "typed-old", "typed-large", "typed-missing", "typed-400", "typed-404", "typed-409", "typed-503"] {
        let fixture = SentHeaderFixture(mode)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.changeFilter(.submitted, in: .sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
        #expect(details.canReadPlainText == (mode != "ok"))
        #expect(await fixture.paths.count == 1)
        #expect(await model.sentPlainText(details, pageToken: UUID()) == nil)
        let text = await model.sentPlainText(details, pageToken: token)
        #expect(text == (mode == "typed-ok" ? "<b>原文</b>\n+" : mode == "typed-empty" ? "" : nil))
        #expect(await fixture.paths.count == (mode == "ok" ? 1 : 2))
        await model.changeFilter(.all, in: .sent)
        let current = try #require(model.reader?.fixtureTriagePageToken)
        #expect(await model.sentPlainText(details, pageToken: current) == nil)
        #expect(await fixture.paths.count == (mode == "ok" ? 1 : 2))
    }
}

@Test @MainActor func typedSentTextRejectsLateAndRetiresExpiredSession() async throws {
    for mode in ["typed-late", "typed-401"] {
        let fixture = SentHeaderFixture(mode)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.changeFilter(.submitted, in: .sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
        let task = Task { await model.sentPlainText(details, pageToken: token) }
        for _ in 0..<2000 {
            if await fixture.waiting { break }
            await Task.yield()
        }
        try #require(await fixture.waiting)
        await model.show(.inbox)
        if mode == "typed-401" { task.cancel() }
        await fixture.resume()
        #expect(await task.value == nil)
        #expect((model.reader == nil) == (mode == "typed-401"))
    }
}

@Test @MainActor func typedSentPagesRequireExactScopeAcrossUnicodeContinuation() async throws {
    let origin = URL(string: "https://typed.invalid")!
    let query = "旅行+🚆e\u{301}"
    for fault in ["", "kind", "no-kind", "no-owner", "mixed", "body", "no-section", "section", "label",
                  "owner", "query", "legacy", "repeated"] {
        let client = try ReadOnlyClient(origin: origin, ownerID: "session",
            session: .authorized(origin: origin, ownerID: "session", capabilities: [.mailbox], expiresAt: .distantFuture)
        ) { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let next = items.first { $0.name == "cursor" }?.value
            #expect(next == nil || next == "opaque_3-A")
            #expect(url.absoluteString.contains("%2B"))
            return .init(status: 200, data: try typedPage(
                query: next != nil && fault == "query" ? query.precomposedStringWithCanonicalMapping : query,
                owner: next != nil && fault == "owner" ? "other" : "owner-1",
                id: next == nil || fault == "repeated" ? "demo-sent" : "second",
                cursor: next == nil ? "opaque_3-A" : nil, fault: next == nil ? "" : fault))
        }
        let reader = OfflineReadPresentation(client: client)
        await reader.load(.sent, query: query, filter: .submitted)
        #expect(reader.page?.messages.count == 1 && reader.canLoadMore)
        #expect(reader.page?.messages.first?.sentDetailTarget?.isSearch == true)
        await reader.loadMore()
        #expect(reader.page?.messages.count == (fault.isEmpty ? 2 : 1))
        if fault.isEmpty {
            let rows = try #require(reader.page?.messages)
            #expect(rows.allSatisfy { $0.canShowSentMetadata && $0.sentDetailTarget?.isSearch == true })
            #expect(rows[0].sentDetailTarget?.nonce != rows[1].sentDetailTarget?.nonce)
        }
        if !fault.isEmpty {
            guard case .failed(.invalidResponse) = reader.state else { Issue.record("Accepted \(fault)"); continue }
        }
    }
}

private func timelineFixture(_ mode: String) throws -> Data {
    let time = "2026-04-02T01:02:03.000Z"
    let event = ["type": "submission", "createdAt": time]
    var fields: [String: Any] = [
        "messageId": "demo-sent", "ownerUserId": "owner-1", "folder": "sent", "entityKind": "message",
        "status": "submitted", "resultKind": "accepted", "lastEvent": "submission", "lastEventAt": time,
        "events": [event, ["type": "email.sent", "createdAt": "2026-04-03T00:00:00.001Z"]]
    ]
    switch mode {
    case "typed-empty":
        fields["events"] = [[String: String]]()
        for key in ["lastEvent", "lastEventAt", "resultKind"] { fields[key] = NSNull() }
    case "typed-single": fields["events"] = [event]
    case "typed-limit": fields["events"] = Array(repeating: event, count: 100)
    case "typed-overflow": fields["events"] = Array(repeating: event, count: 101)
    case "typed-large": fields["status"] = String(repeating: "X", count: 65536)
    case "typed-provider": fields["provider"] = "private"
    case "typed-diagnostic": fields["events"] = [["type": "submission", "createdAt": time, "summary": "private"]]
    case "typed-event": fields["events"] = [["type": "other", "createdAt": time]]
    case "typed-time": fields["events"] = [["type": "submission", "createdAt": "2026-02-29T00:00:00.000Z"]]
    case "typed-offset": fields["events"] = [["type": "submission", "createdAt": "2026-04-02T01:02:03.000+00:00"]]
    case "typed-owner": fields["ownerUserId"] = "owner-2"
    case "typed-legacy": fields["ownerUserId"] = nil
    case "typed-id": fields["messageId"] = "another"
    case "typed-folder": fields["folder"] = "inbox"
    case "typed-kind": fields["entityKind"] = "draft"
    case "typed-status": fields["status"] = "delivered"
    case "typed-invalid": fields["status"] = "unknown"
    case "typed-result": fields["resultKind"] = "other"
    case "typed-last": fields["lastEvent"] = "private"
    case "typed-clock": fields["lastEventAt"] = "now"
    case "typed-missing": fields["lastEventAt"] = nil
    default: break
    }
    return try JSONSerialization.data(withJSONObject: ["ok": true, "requestId": "test", "data": ["detail": fields]])
}

@Test @MainActor func sentTimelineRequiresExactReviewedRowAndExplicitRequest() async throws {
    for mode in ["ok", "typed-ok", "typed-empty", "typed-limit", "typed-single"] {
        let fixture = SentHeaderFixture(mode)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.changeFilter(.submitted, in: .sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
        #expect(details.canReadTimeline == (mode != "ok"))
        #expect(await model.sentTimeline(details, pageToken: UUID()) == nil)
        #expect(await fixture.paths.count == 1)
        let result = await model.sentTimeline(details, pageToken: token)
        if mode == "ok" {
            #expect(result == nil)
            #expect(await fixture.paths.count == 1)
            continue
        }
        let entries = try #require(result?.events)
        switch mode {
        case "typed-empty": #expect(entries.isEmpty)
        case "typed-limit": #expect(entries.count == 100)
        case "typed-single": #expect(entries.count == 1 && entries.first?.date == nil)
        default:
            #expect(entries.map(\.kind) == [.sent, .submission])
            #expect(entries.first?.date == MailSummaryTimestamp.parse("2026-04-03T00:00:00.001Z"))
        }
        await model.changeFilter(.all, in: .sent)
        await model.changeFilter(.submitted, in: .sent)
        let fresh = try #require(model.reader?.fixtureTriagePageToken)
        #expect(await model.sentTimeline(details, pageToken: fresh) == nil)
        #expect(await fixture.paths.count == 2)
    }
}

@Test @MainActor func sentTimelineRejectsMalformedOrOutOfScopeEvidenceWithoutFallback() async throws {
    for fault in ["overflow", "large", "provider", "diagnostic", "event", "time", "offset", "owner",
                  "legacy", "id", "folder", "kind", "status", "invalid", "result", "last", "clock",
                  "missing", "400", "404", "503"] {
        let fixture = SentHeaderFixture("typed-" + fault)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.changeFilter(.submitted, in: .sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
        #expect(await model.sentTimeline(details, pageToken: token) == nil, "Accepted \(fault)")
        #expect(await fixture.paths.count == 2)
    }
}

@Test @MainActor func sentTimelineDropsLateResultsAndRetiresCancelledUnauthorized() async throws {
    for mode in ["typed-late", "typed-401"] {
        let fixture = SentHeaderFixture(mode)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.changeFilter(.submitted, in: .sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
        let task = Task { await model.sentTimeline(details, pageToken: token) }
        for _ in 0..<2000 {
            if await fixture.waiting { break }
            await Task.yield()
        }
        try #require(await fixture.waiting)
        await model.show(.inbox)
        if mode == "typed-401" { task.cancel() }
        await fixture.resume()
        #expect(await task.value == nil)
        #expect((model.reader == nil) == (mode == "typed-401"))
        #expect(await fixture.paths.count == 2)
    }
}

@Test @MainActor func searchedSentPagesWithLiteralPlusAndDecomposedUnicode() async throws {
    let fixture = SentHeaderFixture("typed-paging")
    let model = try await sentHeaderSession(fixture)
    await model.show(.sent)
    await model.search("旅行+🚆e\u{301}", in: .sent)
    let token = try #require(model.reader?.fixtureTriagePageToken)
    let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
    #expect(await fixture.paths.isEmpty)
    let content = try #require(await model.sentContent(details, pageToken: token))
    #expect(content.text == "<b>原文</b>\n+" && content.attachments == nil)
    #expect(await fixture.paths.count == 3)
}

@Test @MainActor func searchedSentHeadersAreLocalAndRequireAnExplicitTypedRead() async throws {
    for query in ["旅行+🚆e\u{301}", #"subject:"book" to:"desk" has:attachment"#] {
        let fixture = SentHeaderFixture("typed-files")
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.search(query, in: .sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
        #expect(details.to == ["desk@juniper.example"] && details.cc == ["cc@example.invalid"])
        #expect(details.bcc == ["blind@example.invalid"] && details.status == .submitted)
        #expect(details.canReadPlainText && !details.canReadTimeline)
        #expect(await model.sentTimeline(details, pageToken: token) == nil)
        #expect(await fixture.paths.isEmpty)
        let content = try #require(await model.sentContent(details, pageToken: token))
        #expect(content.text == "<b>原文</b>\n+" && content.attachments == nil)
        #expect(await fixture.paths.count == 2)
        await model.changeFilter(.submitted, in: .sent)
        let changed = try #require(model.reader?.fixtureTriagePageToken)
        #expect(await model.sentContent(details, pageToken: changed) == nil)
        #expect(await model.sentHeaders(rowID: "demo-sent", pageToken: token) == nil)
        #expect(await fixture.paths.count == 2)
    }
}

@Test @MainActor func searchedSentNeverUsesBareIDsOrAmbiguousRows() async throws {
    for (fault, query) in ["incomplete", "noBcc", "unsafe", "wrongTo", "noArchive", "legacy", "rowDeleted",
                           "no-kind", "mixed", "badQuery"].map({ ($0, "旅行e\u{301}") }) +
        ["is:trash", "IS:trash", #"i"s":trash"#, #"i\s:trash"#, #"is\:trash"#, #"subject:"x" is:trash"#,
         "is:archived", "is:\u{301}trash"].map({ ("ok", $0) }) {
        let fixture = SentHeaderFixture("typed-" + fault)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.search(query, in: .sent)
        let reader = try #require(model.reader)
        #expect(reader.page?.messages.first?.canShowSentMetadata != true)
        #expect(await model.sentHeaders(rowID: "demo-sent", pageToken: reader.fixtureTriagePageToken) == nil)
        #expect(await fixture.paths.isEmpty)
    }
}

@Test @MainActor func searchedSentChecksResponseIdentityRefreshAndExpiry() async throws {
    for fault in ["owner", "id", "draft", "folder", "deleted", "old", "late", "401", "domain", "address", "revision", "expiry", "409", "state"] {
        let fixture = SentHeaderFixture("typed-" + fault)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.search("books", in: .sent)
        let reader = try #require(model.reader)
        let token = reader.fixtureTriagePageToken
        let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
        let task = Task { await model.sentPlainText(details, pageToken: token) }
        if fault == "late" || fault == "401" {
            for _ in 0..<2000 {
                if await fixture.waiting { break }
                await Task.yield()
            }
            try #require(await fixture.waiting)
            await model.search(fault == "late" ? "books" : "other", in: .sent)
            #expect(reader.fixtureTriagePageToken != token)
            if fault == "401" { task.cancel() }
            await fixture.resume()
        }
        #expect(await task.value == nil)
        #expect((model.reader == nil) == (fault == "401"))
        #expect(await fixture.paths.count == 2)
    }
}

@Test @MainActor func activeSentProofIsSessionBoundAndExpiresWithinFiveMinutes() async throws {
    let fixture = SentHeaderFixture("typed-files")
    let origin = try SelfHostedOrigin("https://headers.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url, searchNow: { 1_700_000_000 }) { try await fixture.exchange($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.show(.sent)
    await model.changeFilter(.submitted, in: .sent)
    await model.search("books", in: .sent)
    let page = try #require(model.reader?.page)
    let target = try #require(page.messages.first?.sentDetailTarget)
    let scope = try #require(ActiveSearchScope(page, target: target))
    let selection = try await session.selectActiveSearch(scope) { true }
    #expect(selection.valid(at: 1_700_000_299))
    #expect(!selection.valid(at: 1_700_000_300))
    #expect(!selection.valid(at: 1_699_999_999))
    let separate = SentHeaderFixture("typed-files")
    let other = try PREPasswordSession(origin: origin.url, searchNow: { 1_700_000_000 }) { try await separate.exchange($0) }
    try await other.signIn(username: "fixture", password: "synthetic-only")
    let foreign = try? await other.readActiveSearch(selection)
    #expect(foreign == nil)
    #expect(await separate.paths.isEmpty)
    let fallback = try? await session.typedSentContent(target)
    #expect(fallback == nil)
    #expect(await fixture.paths.count == 1)
    let text = try await session.readActiveSearch(selection)
    #expect(text == "<b>原文</b>\n+")
    #expect(await fixture.paths.count == 2)
}

@Test @MainActor func activeSentSelectionStopsBeforeAnyUnboundBody() async throws {
    for fault in ["503","pageOwner","pageSender","pageProof","pageTime","pageQuery","pageCursor","pageScope",
                  "pageStatus","pageState","pageRevision","duplicate","noSender","waitPage","changePage"] {
        let fixture = SentHeaderFixture("typed-" + fault)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.search("books", in: .sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let detail = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
        let task = Task { await model.sentPlainText(detail, pageToken: token) }
        if fault == "waitPage" || fault == "changePage" {
            for _ in 0..<2000 {
                if await fixture.waiting { break }
                await Task.yield()
            }
            try #require(await fixture.waiting)
            if fault == "changePage" { await model.changeFilter(.submitted, in: .sent) }
            else { task.cancel() }
            await fixture.resume()
        }
        #expect(await task.value == nil)
        #expect(await model.sentPlainText(detail, pageToken: token) == nil)
        #expect(await fixture.paths.count == (fault == "noSender" ? 0 : 1))
        #expect(model.reader != nil && detail.to == ["desk@juniper.example"])
    }
}

private let abcHash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

private func sentFile(_ id: String = "file-1", size: Int = 3) -> [String: Any] {
    ["id": id, "filename": "旅行.txt", "size": size, "contentType": "text/plain", "state": "ready",
     "inline": false, "disposition": "attachment", "sha256": abcHash,
     "downloadUrl": "https://blocked.invalid/never", "contentId": "untrusted"]
}

private func sentProjection(_ files: [[String: Any]]) throws -> SentMessageContent {
    let target = SentDetailTarget(owner: "owner-1", id: "demo-sent")
    let payload: [String: Any] = [
        "ownerUserId": "owner-1", "id": "demo-sent", "folder": "sent", "entityKind": "message",
        "body": "Independent body", "bodyState": "text", "attachments": files
    ]
    return try target.verify(JSONSerialization.data(withJSONObject: ["ok": true, "data": payload]))
}

@Test @MainActor func sentFilesUseOnlyTheCurrentExplicitBodyRequest() async throws {
    let fixture = SentHeaderFixture("typed-files")
    let model = try await sentHeaderSession(fixture)
    await model.show(.sent)
    await model.changeFilter(.submitted, in: .sent)
    let token = try #require(model.reader?.fixtureTriagePageToken)
    let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
    #expect(await fixture.paths.count == 1)
    let content = try #require(await model.sentContent(details, pageToken: token))
    let item = try #require(content.attachments?.first)
    #expect(content.text == "<b>原文</b>\n+")
    #expect(item.filename == "旅行.txt" && item.mediaType == "text/plain" && item.byteCount == 3)
    #expect(item.sha256 == abcHash && !item.inline)
    #expect(!String(reflecting: item).contains("blocked.invalid"))
    await model.show(.inbox)
    #expect(await model.sentContent(details, pageToken: token) == nil)
    #expect(await fixture.paths.count == 2)
}

@Test func sentFilesRejectAmbiguityWithoutLosingPlainText() throws {
    let bad: [(String, Any)] = [
        ("filename", "../bad"), ("filename", "x\\y"), ("filename", "a\u{202e}txt"), ("filename", " "),
        ("filename", String(repeating: "文", count: 86)), ("filename", "x\nname"),
        ("id", "a/b"), ("id", ".."), ("contentType", "text/plain; charset=utf-8"),
        ("state", "uploading"), ("disposition", "inline"), ("inline", true), ("size", -1),
        ("size", 8388609), ("size", 1.5), ("sha256", NSNull()), ("sha256", abcHash.uppercased()),
        ("sha256", String(abcHash.dropLast())), ("ownerUserId", "other"), ("relationType", "draft")
    ]
    for (key, value) in bad {
        var row = sentFile("other")
        row[key] = value
        let content = try sentProjection([sentFile(), row])
        #expect(content.text == "Independent body" && content.attachments == nil, "Accepted \(key)")
    }
    #expect(try sentProjection([]).attachments?.isEmpty == true)
    #expect(try sentProjection([sentFile(), sentFile()]).attachments == nil)
    let files = (0..<10).map { sentFile("f\($0)") }
    #expect(try sentProjection(files).attachments?.count == 10)
    #expect(try sentProjection(files + [sentFile()]).attachments == nil)
    #expect(try sentProjection([sentFile("a", size: 8388608), sentFile("b", size: 4194304)]).attachments?.count == 2)
    #expect(try sentProjection([sentFile("a", size: 8388608), sentFile("b", size: 4194305)]).attachments == nil)
}

private let exportHeaders = [
    "content-type": "application/octet-stream", "content-length": "3",
    "x-attachment-revision": "v2." + String(repeating: "a", count: 64),
    "content-digest": "sha-256=:ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=:",
    "content-disposition": "attachment; filename=\"__.txt\"; filename*=UTF-8''%E6%97%85%E8%A1%8C.txt"
]

private func exportMetadata(_ change: [String: Any] = [:]) throws -> Data {
    let fields: [String: Any] = [
        "version": 2, "id": "demo-sent", "ownerUserId": "owner-1", "entityKind": "message", "folder": "sent",
        "attachmentId": "file-1", "filename": "旅行.txt", "contentType": "text/plain", "size": 3,
        "state": "ready", "inline": false, "contentId": NSNull(), "disposition": "attachment",
        "sha256": abcHash, "exportRevision": "v2." + String(repeating: "a", count: 64)
    ]
    return try JSONSerialization.data(withJSONObject: ["ok": true, "data": fields.merging(change) { _, new in new }])
}

@Test func pinnedSentTextBoundsStreamsBeforeDecoding() async throws {
    func stream(_ size: Int) -> AsyncStream<UInt8> {
        AsyncStream { sink in
            for _ in 0..<size { sink.yield(65) }
            sink.finish()
        }
    }
    let sample = try await SentFileSelection.boundedBytes(stream(3), exactLength: 3)
    #expect(sample == Data("AAA".utf8))
    for (count, length) in [(3, 2 as Int?), (2, 3), (1, 262145), (16385, nil)] {
        await #expect(throws: (any Error).self) {
            try await SentFileSelection.boundedBytes(stream(count), exactLength: length)
        }
    }
    for bad in [Data([255, 254, 253]), Data([97, 0, 98]), Data("\u{202e}".utf8)] {
        let digest = Data(SHA256.hash(data: bad))
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        var item = sentFile()
        item["contentId"] = NSNull()
        item["sha256"] = hash
        let file = try #require(try sentProjection([item]).attachments?.first)
        let pin = try SentFileSelection(SentDetailTarget(owner: "owner-1", id: "demo-sent"), file,
                                        metadata: exportMetadata(["sha256": hash]))
        var headers = exportHeaders
        headers["content-digest"] = "sha-256=:\(digest.base64EncodedString()):"
        #expect(pin.verifiedText(bad, headers: headers) == nil)
    }
}

@Test func pinnedSentTextRejectsDriftBeforeAndAfterDownload() throws {
    let target = SentDetailTarget(owner: "owner-1", id: "demo-sent")
    var item = sentFile()
    item["contentId"] = NSNull()
    let file = try #require(try sentProjection([item]).attachments?.first)
    #expect(file.supportsTextDownload)
    for (name, bad) in [
        ("version", 1 as Any), ("ownerUserId","other"), ("entityKind","draft"), ("id","other"), ("folder","inbox"),
        ("attachmentId","file-2"), ("filename","other.txt"), ("contentType","text/html"), ("size",4),
        ("state","deleted"), ("inline",true), ("contentId","cid"), ("disposition","inline"),
        ("sha256",String(repeating:"d",count:64)), ("exportRevision","v1." + String(repeating:"a",count:64)),
        ("deletedAt","now"), ("downloadUrl","https://blocked.invalid")
    ] {
        #expect(throws: (any Error).self) { try SentFileSelection(target, file, metadata: exportMetadata([name:bad])) }
    }
    for (name, bad) in [("contentId", "cid" as Any), ("size",262145), ("contentType","text/html"),
                        ("filename","test.html"), ("filename","bad?.txt"), ("filename","a／b.txt")] {
        let other = try sentProjection([item.merging([name:bad]) { _, new in new }])
        #expect(other.attachments?.first?.supportsTextDownload != true)
    }
    let selection = try SentFileSelection(target, file, metadata: exportMetadata())
    let bytes = Data("abc".utf8)
    #expect(selection.verifiedText(bytes, headers: exportHeaders) == "abc")
    for (name, value) in [
        ("content-type","text/html"), ("content-length","03"), ("content-length","262145"),
        ("content-disposition","inline"), ("content-disposition","attachment; filename=\"other.txt\""),
        ("x-attachment-revision","v2." + String(repeating:"b",count:64)), ("content-digest","sha-256=:bad:"),
        ("content-encoding","gzip"), ("content-range","bytes 0-2/10")
    ] {
        var headers = exportHeaders
        headers[name] = value
        #expect(selection.verifiedText(bytes, headers: headers) == nil)
    }
    for bad in ["ab","abcd","abd"] {
        #expect(selection.verifiedText(Data(bad.utf8), headers: exportHeaders) == nil)
    }
}

@Test @MainActor func pinnedSentTextRejectsRebindingAnOldBodyToTheSameRowOnANewPage() async throws {
    let fixture = SentHeaderFixture("typed-export")
    let model = try await sentHeaderSession(fixture)
    await model.show(.sent)
    await model.changeFilter(.submitted, in: .sent)
    let token = try #require(model.reader?.fixtureTriagePageToken)
    let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
    let content = try #require(await model.sentContent(details, pageToken: token))
    let pin = try #require(await model.prepareSentDownload(details, pageToken: token, content: content, index: 0))
    await model.changeFilter(.all, in: .sent)
    await model.changeFilter(.submitted, in: .sent)
    let fresh = try #require(model.reader?.fixtureTriagePageToken)
    #expect(token != fresh)
    let current = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: fresh))
    let count = await fixture.paths.count
    #expect(await model.readSentDownload(pin, details: current, pageToken: fresh) == nil)
    #expect(await model.prepareSentDownload(current, pageToken: fresh, content: content, index: 0) == nil)
    #expect(await fixture.paths.count == count)
}

@Test @MainActor func pinnedSentTextRequiresFreshExplicitSelectionAndNeverDowngrades() async throws {
    for suffix in ["", "-old", "-conflict", "-slow", "-late", "-401"] {
        let fixture = SentHeaderFixture("typed-export" + suffix)
        let model = try await sentHeaderSession(fixture)
        await model.show(.sent)
        await model.changeFilter(.submitted, in: .sent)
        let token = try #require(model.reader?.fixtureTriagePageToken)
        let details = try #require(await model.sentHeaders(rowID: "demo-sent", pageToken: token))
        let content = try #require(await model.sentContent(details, pageToken: token))
        #expect(await fixture.paths.count == 2)
        let checking = Task { await model.prepareSentDownload(details, pageToken: token, content: content, index: 0) }
        if suffix == "-slow" {
            for _ in 0..<1000 {
                if await fixture.waiting { break }
                await Task.yield()
            }
            try #require(await fixture.waiting)
            model.discardSentDownload()
            await fixture.resume()
        }
        let checked = await checking.value
        #expect(await fixture.paths.count == 3)
        if suffix == "-old" || suffix == "-slow" {
            #expect(checked == nil)
            continue
        }
        let pin = try #require(checked)
        if suffix.isEmpty {
            model.discardSentDownload()
            #expect(await model.readSentDownload(pin, details: details, pageToken: token) == nil)
            #expect(await fixture.paths.count == 3)
        }
        let current = try #require(await model.prepareSentDownload(details, pageToken: token, content: content, index: 0))
        let transfer = Task { await model.readSentDownload(current, details: details, pageToken: token) }
        if suffix == "-late" || suffix == "-401" {
            for _ in 0..<1000 {
                if await fixture.waiting { break }
                await Task.yield()
            }
            try #require(await fixture.waiting)
            if suffix == "-late" { await model.show(.inbox) } else { transfer.cancel() }
            await fixture.resume()
        }
        #expect(await transfer.value == (suffix.isEmpty ? "abc" : nil))
        #expect(await model.readSentDownload(current, details: details, pageToken: token) == nil)
        #expect(await fixture.paths.count == 5)
        #expect((model.reader == nil) == (suffix == "-401"))
    }
}

@Test func sentFilesIntegrityCheckRequiresExactBytesAndDigest() throws {
    let file = try #require(try sentProjection([sentFile()]).attachments?.first)
    let digest = "sha-256=:ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=:"
    let bytes = Data("abc".utf8)
    func matches(_ body: Data, mime: String = "application/octet-stream", length: String = "3",
                 header: String = digest) -> Bool {
        file.matchesContent(body, mediaType: mime, length: length, digest: header)
    }
    #expect(matches(bytes))
    #expect(!matches(Data("abd".utf8)))
    #expect(!matches(Data("ab".utf8)))
    #expect(!matches(bytes, mime: "text/html"))
    #expect(!matches(bytes, length: "03"))
    #expect(!matches(bytes, header: ""))
    #expect(!matches(bytes, header: digest + ", " + digest))
    var other = sentFile()
    other["sha256"] = String(repeating: "0", count: 64)
    let stale = try #require(try sentProjection([other]).attachments?.first)
    #expect(!stale.matchesContent(bytes, mediaType: "application/octet-stream", length: "3", digest: digest))
}
#endif
