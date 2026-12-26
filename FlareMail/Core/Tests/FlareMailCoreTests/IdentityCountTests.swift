#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor IdentityCountFixture {
    private let mode: String
    private var signedIn = false
    private(set) var requests: [String] = []
    private var release: CheckedContinuation<Void, Never>?
    var waiting: Bool { release != nil }
    func resume() { release?.resume(); release = nil }
    init(_ mode: String) { self.mode = mode }

    func send(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "identity.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil)
        let route = url.path + (url.query.map { "?" + $0 } ?? "")
        let payload: String
        switch route {
        case "/api/workspace/labels" where mode.hasPrefix("findExact"):
            let calls = requests.filter { $0 == route }.count
            if mode == "findExactExpired" && calls == 1 { return .init(status: 401, body: Data()) }
            if mode == "findExactLate" && calls == 1 { await withCheckedContinuation { release = $0 } }
            let name = mode == "findExactRename" && calls == 2 ? "Changed" : "Work"
            let tag = mode == "findExactInvalidID" ? "tag:1" : "tag-1"
            payload = #"{"labels":[{"id":"\#(tag)","name":"\#(name)"}]}"#
        case "/api/workspace/mailbox/metrics":
            let metrics = BundledReadDemo.navigationMetrics(inbox: 12, unread: 8)
            return .init(status: metrics.status, body: metrics.data)
        case "/api/workspace/mail-identities" where mode.hasPrefix("find"):
            let calls = requests.filter { $0 == route }.count
            if mode == "findLate" && calls == 1 { await withCheckedContinuation { release = $0 } }
            if mode == "find401" && calls == 1 { return .init(status: 401, body: Data()) }
            let user = mode == "findOwner" && calls > 0 ? "foreign" : "owner"
            let name = mode == "findAddress" && calls > 1 ? "other" : "team"
            payload = """
            {"domains":[{"id":"same","owner_user_id":"\(user)","domain_name":"example.invalid"}],
            "addresses":[{"id":"same","owner_user_id":"\(user)","domain_id":"same","email":"\(name)@example.invalid"}]}
            """
        case "/api/workspace/mail-identities":
            let domain = #"{"id":"same","domain_name":"example.invalid"}"#
            let address = #"{"id":"same","domain_id":"same","email":"team@example.invalid","send_enabled":0,"signature":"private"}"#
            let sibling = #"{"id":"other","domain_id":"same","email":"second@example.invalid"}"#
            let extra = mode.hasPrefix("other") ? "," + sibling : ""
            payload = """
            {"domains":[\(domain)\(mode == "duplicate" ? "," + domain : "")],
             "addresses":[\(address)\(extra)],"providerConfiguration":{"hidden":true}}
            """.replacingOccurrences(of: "team@example.invalid", with: mode == "foreign" ? "team@other.invalid" : "team@example.invalid")
               .replacingOccurrences(of: "same", with: mode == "unsafe" ? "bad&filter" : "same")
        case "/api/workspace/mailbox/metrics?identity=domain:same",
             "/api/workspace/mailbox/metrics?identity=address:same":
            let domain = route.contains("domain:")
            if mode == "late" && domain { await withCheckedContinuation { release = $0 } }
            if mode == "expired" { return .init(status: 401, body: Data()) }
            if mode == "deleted" || (mode == "refresh" && requests.count > 1) {
                return .init(status: 404, body: Data())
            }
            let kind = domain && mode != "kind" ? "domain" : "address"
            let scope = """
            {"kind":"\(kind)","id":"\(mode == "id" ? "different" : "same")"}
            """
            payload = """
            {"metricsScope":{"identityFilter":\(mode == "null" ? "null" : scope)},
             "metrics":{"inboxCount":5,"unreadCount":\(mode == "impossible" ? 6 : domain ? 3 : 0),
             "archiveCount":1,"sentCount":2,"draftsCount":0,"starredCount":2,
             "trashCount":\(mode == "overflow" ? 9007199254740992 : 4)}}
            """
        case "/api/workspace/messages/email:1/detail":
            if mode == "lateDetail" { await withCheckedContinuation { release = $0 } }
            if mode == "expiredDetail" { return .init(status: 401, body: Data()) }
            payload = """
            {"detail":{"date":"2026-01-03T00:00:00.000Z","messageId":"<msg@example.invalid>",
             "envelopeRecipient":"team@example.invalid","recipientAddressId":"\(mode == "otherRecipient" ? "other" : "same")",
             "body":"<b>Inbound</b>","html":"hidden"}}
            """
        case "/api/workspace/drafts/shared?active=1":
            payload = """
            {"message":{"id":"shared","source":"workspace","folder":"drafts","deliveryStatus":"draft",
             "sentAt":"2026-01-03T00:00:00.000Z","subject":"Scoped drafts","body":"Draft text","bcc":"hidden",
             "senderAddressId":\(mode == "missingSender" ? "null" : mode == "otherSender" ? #""other""# : #""same""#)}}
            """
        case let path where path.hasPrefix("/api/workspace/mailbox?") && path.contains("identity="):
            let address = path.contains("identity=address:same")
            let kind = address ? "address" : "domain"
            let next = path.hasSuffix("&cursor=next_2")
            let folder = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "folder" })?.value)
            let unread = path.contains("&filter=unread")
            let category = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "category" })?.value ?? "all"
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "q" })?.value
            if let query {
                #expect(query == #"subject:"A+B & 旅行" label:"Work""#)
                #expect(path.contains("A%2BB%20%26%20%E6%97%85%E8%A1%8C"))
            }
            let expected = "/api/workspace/mailbox?folder=\(folder)&identity=\(kind):same&limit=20"
                + (unread ? "&filter=unread" : "") + (category == "all" ? "" : "&category=\(category)")
                + (query == nil ? "" : "&q=subject:%22A%2BB%20%26%20%E6%97%85%E8%A1%8C%22%20label:%22Work%22")
                + (next ? "&cursor=next_2" : "")
            if folder == "label" {
                let subset = unread ? "unread" : path.contains("filter=starred") ? "starred" : "all"
                let suffix = "&label=tag-1" + (subset == "all" ? "" : "&filter=" + subset)
                #expect(route == expected.replacingOccurrences(of: "&limit=20" + (unread ? "&filter=unread" : ""),
                                                                with: "&limit=20" + suffix))
                var item: [String: Any] = [
                    "id":next ? "second" : "first", "folder":"inbox", "ownerUserId":"owner",
                    "entityKind":"message", "source":"workspace", "toEmail":"team@example.invalid",
                    "recipientAddressId":"same", "body":"", "read":false, "starred":subset == "starred",
                    "subject":"Scoped", "sentAt":"2026-01-03T00:00:00Z",
                    "userLabels":[["id":"tag-1","name":"Work"]]
                ]
                if mode == "findExactWrongName" { item["userLabels"] = [["id":"tag-1","name":"Other"]] }
                if mode == "findExactWrongID" { item["userLabels"] = [["id":"tag-2","name":"Work"]] }
                if mode == "findExactNoStar" { item["starred"] = false }
                if mode == "findExactRead" { item["read"] = true }
                var page: [String: Any] = [
                    "folder":folder, "section":folder, "category":"all", "filter":subset, "query":query ?? "",
                    "limit":20, "hasMore":!next, "identityFilter":["kind":kind,"id":"same"], "deliveryStatus":NSNull(),
                    "messages":[item], "labelId":"tag-1", "nextCursor":NSNull()
                ]
                if !next { page["nextCursor"] = "next_2" }
                if mode == "findExactScope" { page["labelId"] = "tag-2" }
                if mode == "findExactMissing" { page["labelId"] = nil }
                requests.append(route)
                return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok":true, "data":["page":page]]))
            }
            #expect(route == expected)
            if mode == "expiredPage" { return .init(status: 401, body: Data()) }
            if mode == "latePage" && next { await withCheckedContinuation { release = $0 } }
            if folder == "starred" {
                #expect(mode.hasPrefix("find"))
                if mode == "findStarLate" { await withCheckedContinuation { release = $0 } }
                if mode == "findStarExpired" && next { return .init(status: 401, body: Data()) }
                let more = mode != "find" && !next
                let row: [String: Any] = [
                    "id": next ? "b" : "a", "source":"workspace", "folder":"sent", "deliveryStatus":"delivered",
                    "ownerUserId":"owner", "entityKind":"message", "senderAddressId":"same", "fromEmail":"team@example.invalid",
                    "body":"", "read":true, "starred":true, "sentAt":"2026-01-03T00:00:00Z",
                    "subject":"Found", "userLabels":[["id":"label-1","name":"Work"]]
                ]
                var page: [String: Any] = [
                    "folder":folder, "section":folder, "category":"all", "filter":"all", "query":query ?? "",
                    "limit":20, "hasMore":more, "identityFilter":["kind":kind,"id":"same"], "deliveryStatus":NSNull(),
                    "messages":[row], "labelId":NSNull(), "nextCursor":NSNull()
                ]
                if more { page["nextCursor"] = "next_2" }
                requests.append(route)
                return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": page]]))
            }
            let received = folder == "archive" || folder == "inbox"
            let more = folder == "inbox" && (!next || mode == "cycle")
            let source = received && !next ? "inbound" : "workspace"
            let key = !received ? "shared" : mode == "duplicatePage" || !next ? "email:1" : "workspace-2"
            let linked = ["unlinked", "foreignPage"].contains(mode) ? "other" : "same"
            if let query {
                let entity = source == "inbound" ? "inbound" : folder == "drafts" ? "draft" : "message"
                let owner = mode == "findForeign" ? "foreign" : "owner"
                let name = mode == "findRename" && next ? "Changed" : "Work"
                let item: [String: Any] = [
                    "ownerUserId": owner, "entityKind": mode == "findKind" ? "other" : entity,
                    "id": key, "source": source, "folder": received ? "inbox" : folder,
                    "body": mode == "findBody" ? "hidden" : "", "read": false,
                    "sentAt": "2026-01-03T00:00:00Z", "subject": "Found", "inboxCategory": category,
                    "messageId": "<msg@example.invalid>", "envelopeRecipient": "team@example.invalid",
                    "userLabels": [["id": "label-1", "name": name]],
                    received ? "recipientAddressId" : "senderAddressId": mode == "findMissing" ? "unknown" : "same"
                ]
                var row = item
                if folder == "archive" { row["archivedAt"] = "2026-01-04T00:00:00Z" }
                if folder == "drafts" { row["deliveryStatus"] = "draft" }
                if mode == "findUntyped" { row["entityKind"] = nil }
                if mode == "findDuplicate" { row["userLabels"] = [["id":"a","name":"Work"],["id":"b","name":"work"]] }
                var page: [String: Any] = [
                    "folder": folder, "section": mode == "findSection" ? "label" : folder,
                    "category": category, "filter": unread ? "unread" : "all",
                    "query": mode == "findQuery" ? "" : query, "limit": 20, "hasMore": more,
                    "identityFilter": ["kind":kind, "id":"same"], "deliveryStatus": NSNull(),
                    "messages": [row], "labelId": NSNull(), "nextCursor": NSNull()
                ]
                if more { page["nextCursor"] = "next_2" }
                if mode == "findLabel" { page["labelId"] = "other" }
                if mode == "findLatePage" { await withCheckedContinuation { release = $0 } }
                requests.append(route)
                return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": page]]))
            }
            let row = """
            {"source":"\(mode == "duplicatePage" ? "inbound" : source)","id":"\(key)",
             "folder":"\(received ? "inbox" : folder)","subject":"Scoped \(folder)","body":"private",
             "messageId":"\(mode == "noProof" ? "" : "<msg@example.invalid>")","envelopeRecipient":"team@example.invalid",
             "inboxCategory":"\(mode == "wrongRow" ? "updates" : category)",
             "read":\(mode == "readMismatch"),"sentAt":"2026-01-03T00:00:00.000Z",
             "archivedAt":\(folder == "archive" && mode != "notArchived" ? #""2026-01-04T00:00:00.000Z""# : "null"),
             "recipientAddressId":"\(received ? linked : "same")","senderAddressId":"\(received ? "same" : linked)",
             "deliveryStatus":\(folder == "drafts" ? #""draft""# : "null")}
            """
            payload = """
            {"page":{"folder":"\(folder)","query":"","category":"\(mode == "wrongPage" ? "all" : category)","filter":"\(unread ? "unread" : "all")",
             "identityFilter":{"kind":"\(mode == "echo" ? "wrong" : kind)","id":"same"},
             "deliveryStatus":null,"limit":20,"messages":[\(row)],"hasMore":\(more),
             "nextCursor":\(more ? #""next_2""# : "null")}}
            """
        default:
            let response = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: response.status, body: response.data)
        }
        requests.append(route)
        return .init(status: 200, body: Data("{\"ok\":true,\"data\":\(payload)}".utf8))
    }
}

@MainActor private func countSession(_ mode: String = "") async throws -> (SelfHostedInbox, IdentityCountFixture) {
    let origin = try SelfHostedOrigin("https://identity.synthetic.example")
    let service = IdentityCountFixture(mode)
    let session = try PREPasswordSession(origin: origin.url) { try await service.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready && model.inboxUnreadCount == 8)
    return (model, service)
}

@Test @MainActor func scopedCountsKeepOwnerBadgeAndTypedIdentity() async throws {
    let (model, service) = try await countSession()
    #expect(await service.requests.isEmpty)
    await model.showCountIdentities()
    #expect(await service.requests == ["/api/workspace/mail-identities"])
    let domain = try #require(model.identityCounts.options.first)
    let address = try #require(model.identityCounts.options.last)
    #expect(domain.id != address.id)
    await model.showCounts(for: domain)
    #expect(model.identityCounts.totals?.unreadCount == 3)
    model.backToCountIdentities()
    #expect(model.identityCounts.totals == nil)
    await model.showCounts(for: address)
    #expect(model.identityCounts.totals?.unreadCount == 0)
    #expect(model.inboxUnreadCount == 8 && !model.mailboxEditsEnabled)
    #expect(await service.requests.count == 3)
    model.clearIdentityCounts()
    await model.showCounts(for: domain)
    #expect(await service.requests.count == 3)
    #expect(model.identityCounts.options.isEmpty && model.identityCounts.totals == nil)
}

@Test @MainActor func invalidIdentityCatalogCannotIssueScopedReads() async throws {
    for mode in ["duplicate", "foreign", "unsafe"] {
        let (model, service) = try await countSession(mode)
        await model.showCountIdentities()
        #expect(model.identityCounts.failed && model.identityCounts.options.isEmpty)
        #expect(await service.requests.count == 1)
    }
}

@Test @MainActor func scopedCountFailuresNeverReplaceOwnerBadge() async throws {
    for mode in ["null", "kind", "id", "impossible", "overflow", "deleted", "expired", "refresh"] {
        let (model, _) = try await countSession(mode)
        await model.showCountIdentities()
        let domain = try #require(model.identityCounts.options.first)
        await model.showCounts(for: domain)
        if mode == "refresh" {
            #expect(model.identityCounts.totals != nil)
            await model.showCounts(for: domain)
        }
        #expect(model.identityCounts.totals == nil)
        if mode == "expired" {
            #expect(model.reader == nil && model.identityCounts.options.isEmpty && model.inboxUnreadCount == nil)
        } else { #expect(model.identityCounts.failed && model.inboxUnreadCount == 8) }
    }
}

@Test @MainActor func lateDomainCountCannotReplaceAddressResult() async throws {
    let (model, service) = try await countSession("late")
    await model.showCountIdentities()
    let domain = try #require(model.identityCounts.options.first)
    let address = try #require(model.identityCounts.options.last)
    let task = Task { await model.showCounts(for: domain) }
    for _ in 0..<1000 {
        if await service.waiting { break }
        await Task.yield()
    }
    try #require(await service.waiting)
    model.backToCountIdentities()
    await model.showCounts(for: address)
    await service.resume()
    await task.value
    #expect(model.identityCounts.selected == address && model.identityCounts.totals?.unreadCount == 0)
    await model.signOut()
    #expect(model.identityCounts.options.isEmpty && model.identityCounts.totals == nil)
}
private func fieldsForIdentity() -> MailboxSearchForm {
    var form = MailboxSearchForm()
    form.subject = "A+B & 旅行"
    form.label = "Work"
    return form
}

@Test @MainActor func identitySearchRetainsFolderQueryCategoryPagingAndOwnerBadge() async throws {
    let (model, service) = try await countSession("find")
    await model.showCountIdentities()
    let options = model.identityCounts.options
    #expect(options.count == 2)
    for option in options {
        await model.showCounts(for: option)
        for scope in IdentityMail.Scope.allCases {
            if scope == .label {
                let before = await service.requests
                await model.showIdentityMail(scope)
                #expect(model.identityCounts.mail == nil)
                #expect(await service.requests == before)
                continue
            }
            let category: IdentityMail.Category = scope.folder == "inbox" ? .updates : .all
            await model.showIdentityMail(scope, category: category)
            let page = try #require(model.identityCounts.mail)
            await model.reviseIdentityMail(page, .search(fieldsForIdentity()))
            let first = try #require(model.identityCounts.mail)
            #expect(!first.failed && first.rows.first?.labels.map(\.name) == ["Work"])
            #expect(first.rows.first?.canReadText == false && first.query == fieldsForIdentity().query)
            #expect(first.category == category && first.scope == scope)
            let before = await service.requests
            await model.reviseIdentityMail(page, .clear)
            if let stale = page.rows.first { await model.openIdentityText(stale) }
            #expect(await service.requests == before)
            if scope.folder == "inbox" {
                await model.moreIdentityMail()
                let second = try #require(model.identityCounts.mail)
                #expect(second.rows.count == 2 && !second.hasMore)
                await model.reviseIdentityMail(second, .category(.security))
                #expect(model.identityCounts.mail?.category == .security)
                #expect(await service.requests.last?.contains("cursor=") == false)
            }
            let active = try #require(model.identityCounts.mail)
            await model.reviseIdentityMail(active, .reload)
            let refreshed = try #require(model.identityCounts.mail)
            #expect(refreshed.query == first.query && refreshed.rows.count == 1)
            await model.reviseIdentityMail(refreshed, .clear)
            #expect(model.identityCounts.mail?.query == "" && model.identityCounts.mail?.category == active.category)
            #expect(model.identityCounts.selected == option && model.identityCounts.mail?.scope == scope)
            model.backToCounts()
        }
        model.backToCountIdentities()
    }
    #expect(model.inboxUnreadCount == 8 && model.activeSearch == "" && !model.mailboxEditsEnabled)
}

@Test @MainActor func identitySearchRejectsDowngradeForeignRowsAndStaleDirectories() async throws {
    for mode in ["", "findOwner", "findAddress", "find401", "findForeign", "findKind", "findUntyped",
                 "findBody", "findSection", "findQuery", "findLabel", "findDuplicate", "findMissing", "findRename"] {
        let (model, service) = try await countSession(mode)
        await model.showCountIdentities()
        let option = try #require(model.identityCounts.options.first)
        await model.showCounts(for: option)
        await model.showIdentityMail(.inbox)
        let page = try #require(model.identityCounts.mail)
        let before = await service.requests
        var oversized = MailboxSearchForm()
        oversized.subject = String(repeating: "x", count: 200)
        await model.reviseIdentityMail(page, .search(oversized))
        #expect(await service.requests == before)
        await model.reviseIdentityMail(page, .search(fieldsForIdentity()))
        if mode.isEmpty {
            #expect(await service.requests == before && !option.supportsSearch)
        } else if mode == "find401" {
            #expect(model.identityCounts.mail == nil && model.reader == nil)
        } else {
            if mode == "findAddress" || mode == "findRename" { await model.moreIdentityMail() }
            let rejected = try #require(model.identityCounts.mail)
            #expect(rejected.failed && rejected.rows.isEmpty && !rejected.hasMore && !rejected.query.isEmpty)
            if mode == "findOwner" || mode == "findAddress" {
                #expect(await service.requests.last == "/api/workspace/mail-identities")
            }
        }
    }
}

@Test @MainActor func identitySearchLateDirectoryAndResultsNeverRestoreAnOldSelection() async throws {
    for mode in ["findLate", "findLatePage"] {
        let (model, service) = try await countSession(mode)
        await model.showCountIdentities()
        let option = try #require(model.identityCounts.options.first)
        await model.showCounts(for: option)
        await model.showIdentityMail(.inbox)
        let page = try #require(model.identityCounts.mail)
        let task = Task { await model.reviseIdentityMail(page, .search(fieldsForIdentity())) }
        for _ in 0..<10000 {
            if await service.waiting { break }
            await Task.yield()
        }
        try #require(await service.waiting)
        model.backToCounts()
        await model.showIdentityMail(.sent)
        await service.resume()
        await task.value
        #expect(model.identityCounts.mail?.scope == .sent && model.identityCounts.mail?.query == "")
        if mode == "findLate" { #expect(await service.requests.filter { $0.contains("&q=") }.isEmpty) }
    }
}

@Test @MainActor func identityMailUsesSelectedScopeOnly() async throws {
    let (model, service) = try await countSession()
    await model.showIdentityMail(.inbox)
    #expect(await service.requests.isEmpty)
    await model.showCountIdentities()
    let domain = try #require(model.identityCounts.options.first)
    let address = try #require(model.identityCounts.options.last)
    for option in [domain, address] {
        await model.showCounts(for: option)
        #expect(model.identityCounts.mail == nil)
        for scope in IdentityMail.Scope.allCases {
            if scope == .starred || scope == .label {
                let before = await service.requests
                await model.showIdentityMail(scope)
                #expect(model.identityCounts.mail == nil)
                #expect(await service.requests == before)
                continue
            }
            await model.showIdentityMail(scope)
            #expect(model.identityCounts.mail?.rows.map(\.subject) == ["Scoped " + scope.folder])
            if scope == .inbox {
                await model.moreIdentityMail()
                #expect(model.identityCounts.mail?.rows.count == 2)
                await model.showIdentityMail(.inbox)
                #expect(model.identityCounts.mail?.rows.count == 1)
                #expect(await service.requests.last?.contains("cursor") == false)
            }
            model.backToCounts()
            #expect(model.identityCounts.mail == nil && model.identityCounts.selected == option)
        }
        model.backToCountIdentities()
    }
    #expect(model.inboxUnreadCount == 8 && model.folder == .inbox && !model.mailboxEditsEnabled)
}

@Test @MainActor func invalidIdentityMailNeverWidensScope() async throws {
    for (mode, scope) in [("unlinked", IdentityMail.Scope.inbox), ("foreignPage", .sent),
                          ("echo", .drafts), ("notArchived", .archive), ("readMismatch", .unread),
                          ("cycle", .inbox), ("duplicatePage", .inbox), ("expiredPage", .inbox)] {
        let (model, _) = try await countSession(mode)
        await model.showCountIdentities()
        let option = try #require(mode == "foreignPage" ? model.identityCounts.options.last : model.identityCounts.options.first)
        await model.showCounts(for: option)
        await model.showIdentityMail(scope)
        if mode == "expiredPage" {
            #expect(model.reader == nil && model.identityCounts.mail == nil)
            continue
        }
        let paging = mode == "cycle" || mode == "duplicatePage"
        if paging { await model.moreIdentityMail() }
        #expect(model.identityCounts.mail?.failed == true)
        #expect(model.identityCounts.mail?.rows.count == (paging ? 1 : 0))
        #expect(model.inboxUnreadCount == 8)
    }
}

@Test @MainActor func lateIdentityPageDoesNotCrossSelections() async throws {
    let (model, service) = try await countSession("latePage")
    await model.showCountIdentities()
    let domain = try #require(model.identityCounts.options.first)
    let address = try #require(model.identityCounts.options.last)
    await model.showCounts(for: domain)
    await model.showIdentityMail(.inbox)
    let task = Task { await model.moreIdentityMail() }
    for _ in 0..<1000 {
        if await service.waiting { break }
        await Task.yield()
    }
    try #require(await service.waiting)
    model.backToCountIdentities()
    await model.showCounts(for: address)
    await model.showIdentityMail(.sent)
    await service.resume()
    await task.value
    #expect(model.identityCounts.selected == address)
    #expect(model.identityCounts.mail?.rows.map(\.subject) == ["Scoped sent"])
    model.clearIdentityCounts()
    #expect(model.identityCounts.mail == nil)
}
@Test @MainActor func categoriesPreserveUnreadAndRestartPagination() async throws {
    let (model, service) = try await countSession()
    await model.showCountIdentities()
    let option = try #require(model.identityCounts.options.last)
    await model.showCounts(for: option)
    for category in IdentityMail.Category.allCases {
        await model.showIdentityMail(.unread, category: category)
        #expect(model.identityCounts.mail?.rows.count == 1)
        await model.moreIdentityMail()
        #expect(model.identityCounts.mail?.rows.count == 2)
        let query = category == .all ? "" : "&category=" + category.rawValue
        #expect(await service.requests.last == "/api/workspace/mailbox?folder=inbox&identity=address:same&limit=20&filter=unread" + query + "&cursor=next_2")
    }
    model.backToCounts()
    let count = await service.requests.count
    for scope in [IdentityMail.Scope.archive, .sent, .drafts] {
        await model.showIdentityMail(scope, category: .security)
    }
    #expect(await service.requests.count == count)
    #expect(model.identityCounts.mail == nil && model.inboxUnreadCount == 8)
}

@Test @MainActor func categoryMismatchesRejectEntirePage() async throws {
    for mode in ["wrongRow", "wrongPage"] {
        let (model, _) = try await countSession(mode)
        await model.showCountIdentities()
        let option = try #require(model.identityCounts.options.first)
        await model.showCounts(for: option)
        await model.showIdentityMail(.inbox, category: .primary)
        #expect(model.identityCounts.mail?.failed == true && model.identityCounts.mail?.rows.isEmpty == true)
    }
}

@Test @MainActor func identityTextRequiresCurrentExplicitRowAndPreservesPages() async throws {
    let (model, service) = try await countSession()
    await model.showCountIdentities()
    for option in model.identityCounts.options {
        await model.showCounts(for: option)
        for scope in IdentityMail.Scope.allCases where scope != .starred && scope != .label { // Untyped directory has no collection actions.
            let category: IdentityMail.Category = scope == .unread ? .updates : .all
            await model.showIdentityMail(scope, category: category)
            let row = try #require(model.identityCounts.mail?.rows.first)
            let count = await service.requests.count
            #expect(model.identityCounts.mail?.reading == nil)
            #expect(row.canReadText == (scope != .sent))
            await model.openIdentityText(row)
            if scope == .sent {
                #expect(model.identityCounts.mail?.reading == nil)
                #expect(await service.requests.count == count)
                continue
            }
            #expect(model.identityCounts.mail?.reading?.text == (scope == .drafts ? "Draft text" : "<b>Inbound</b>"))
            await model.moreIdentityMail()
            await model.openIdentityText(row)
            #expect(await service.requests.count == count + 1)
            model.closeIdentityText()
            #expect(model.identityCounts.mail?.reading == nil && model.identityCounts.selected == option)
            #expect(model.identityCounts.mail?.category == category)
            if scope == .unread {
                await model.moreIdentityMail()
                let rows = try #require(model.identityCounts.mail?.rows)
                #expect(rows.count == 2 && rows.last?.canReadText == false)
                await model.openIdentityText(row)
                model.closeIdentityText()
                #expect(model.identityCounts.mail?.rows.count == 2)
            }
            await model.showIdentityMail(scope, category: category)
            let refreshed = await service.requests.count
            await model.openIdentityText(row)
            #expect(await service.requests.count == refreshed)
        }
        model.backToCountIdentities()
    }
    #expect(model.inboxUnreadCount == 8 && !model.mailboxEditsEnabled)
}

@Test @MainActor func identityTextRejectsUnprovenOrChangedAddressAndExpires() async throws {
    for mode in ["otherSender", "missingSender", "otherRecipient", "noProof", "expiredDetail"] {
        let (model, service) = try await countSession(mode)
        await model.showCountIdentities()
        let domain = try #require(model.identityCounts.options.first)
        await model.showCounts(for: domain)
        await model.showIdentityMail(mode.hasSuffix("Sender") ? .drafts : .archive)
        let row = try #require(model.identityCounts.mail?.rows.first)
        let count = await service.requests.count
        await model.openIdentityText(row)
        #expect(model.identityCounts.mail?.reading?.text == nil)
        if mode == "expiredDetail" {
            #expect(model.identityCounts.mail == nil && model.reader == nil && model.inboxUnreadCount == nil)
        } else if mode == "noProof" {
            #expect(!row.canReadText && model.identityCounts.mail?.reading == nil)
            #expect(await service.requests.count == count)
        } else {
            #expect(model.identityCounts.mail?.reading?.failed == true)
            #expect(await service.requests.count == count + 1)
        }
    }
}

@Test @MainActor func identityTextLateResponseCannotReplaceAnotherIdentity() async throws {
    let (model, service) = try await countSession("lateDetail")
    await model.showCountIdentities()
    let domain = try #require(model.identityCounts.options.first)
    let address = try #require(model.identityCounts.options.last)
    await model.showCounts(for: domain)
    await model.showIdentityMail(.inbox)
    let row = try #require(model.identityCounts.mail?.rows.first)
    let task = Task { await model.openIdentityText(row) }
    for _ in 0..<1000 {
        if await service.waiting { break }
        await Task.yield()
    }
    try #require(await service.waiting)
    model.closeIdentityText()
    model.backToCountIdentities()
    await model.showCounts(for: address)
    await model.showIdentityMail(.drafts)
    let draft = try #require(model.identityCounts.mail?.rows.first)
    await model.openIdentityText(draft)
    await service.resume()
    await task.value
    #expect(model.identityCounts.selected == address)
    #expect(model.identityCounts.mail?.reading?.text == "Draft text")
    model.clearIdentityCounts()
    #expect(model.identityCounts.mail == nil)
}

@Test @MainActor func starredIdentityRechecksDirectoryAndDropsFailedPages() async throws {
    for mode in ["findStar", "findStarExpired", "findAddress", "findOwner", "findStarLate"] {
        let (model, service) = try await countSession(mode)
        await model.showCountIdentities()
        let option = try #require(model.identityCounts.options.last)
        await model.showCounts(for: option)
        let fetch = Task { await model.showIdentityMail(.starred) }
        if mode == "findStarLate" {
            for _ in 0..<4000 {
                if await service.waiting { break }
                await Task.yield()
            }
            try #require(await service.waiting)
            model.backToCounts()
            await service.resume()
            await fetch.value
            #expect(model.identityCounts.mail == nil)
            continue
        }
        await fetch.value
        let first = try #require(model.identityCounts.mail)
        if mode == "findOwner" {
            #expect(first.failed && first.rows.isEmpty)
            #expect(await service.requests.last == "/api/workspace/mail-identities")
            continue
        }
        let row = try #require(first.rows.first)
        let requests = await service.requests
        await model.openIdentityText(row)
        await model.verifyIdentityText(row)
        #expect(await service.requests == requests)
        #expect(first.hasMore && !row.canReadText && !first.canVerify(row))
        await model.moreIdentityMail()
        if mode == "findStarExpired" {
            #expect(model.status != .ready && model.identityCounts.mail == nil)
        } else if mode == "findAddress" {
            #expect(model.identityCounts.mail?.failed == true && model.identityCounts.mail?.rows.isEmpty == true)
            #expect(await service.requests.last == "/api/workspace/mail-identities")
        } else {
            let next = try #require(model.identityCounts.mail)
            #expect(next.rows.count == 2 && !next.hasMore && !next.failed)
            #expect(await service.requests.last?.hasSuffix("identity=address:same&limit=20&cursor=next_2") == true)
            #expect(model.inboxUnreadCount == 8 && model.identityCounts.selected == option)
        }
    }
}

@Test func starredIdentityChecksMixedFolderEvidence() throws {
    let directoryData = Data(#"{"ok":true,"data":{"domains":[{"id":"zone","domain_name":"example.test","owner_user_id":"user-1"}],"addresses":[{"id":"addr","domain_id":"zone","email":"ada@example.test","owner_user_id":"user-1"}]}}"#.utf8)
    var directory = IdentityCounts()
    directory.options = try IdentityCounts.catalog(directoryData)
    let domain = try #require(directory.options.first)
    // Relevant fields from Web 758d8f8, synthetic domain:zone Starred page.
    let fixture = Data(#"{"folder":"starred","section":"starred","messages":[{"id":"email:incoming-1","folder":"inbox","source":"inbound","fromEmail":"carol@example.test","toEmail":"ada@example.test","envelopeRecipient":"ada@example.test","recipientAddressId":"addr","subject":"Inbound alert","body":"","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":true,"archivedAt":null,"entityKind":"inbound","ownerUserId":"user-1","userLabels":[]},{"id":"inbox-z","folder":"inbox","source":"workspace","fromEmail":"zed@example.test","senderAddressId":null,"recipientAddressId":"addr","toEmail":"ada@example.test","subject":"Alpha incident","body":"","sentAt":"2026-08-13T12:00:00.000Z","read":false,"starred":true,"deliveryStatus":null,"archivedAt":null,"entityKind":"message","ownerUserId":"user-1","userLabels":[]},{"id":"inbox-a","folder":"inbox","source":"workspace","fromEmail":"amy@example.test","senderAddressId":null,"recipientAddressId":"addr","toEmail":"ada@example.test","subject":"Routine report","body":"","sentAt":"2026-08-13T11:00:00.000Z","read":true,"starred":true,"deliveryStatus":null,"archivedAt":"2026-08-15T00:00:00.000Z","entityKind":"message","ownerUserId":"user-1","userLabels":[]},{"id":"draft-1","folder":"drafts","source":"workspace","fromEmail":"ada@example.test","senderAddressId":"addr","toEmail":"d@example.test","subject":"Draft alert","body":"","sentAt":"2026-08-13T10:00:00.000Z","read":true,"starred":true,"deliveryStatus":"draft","entityKind":"draft","ownerUserId":"user-1","userLabels":[]},{"id":"sent-1","folder":"sent","source":"workspace","fromEmail":"ada@example.test","senderAddressId":"addr","recipientAddressId":null,"toEmail":"bob@example.test","subject":"Delivery report","body":"","sentAt":"2026-08-13T09:00:00.000Z","read":true,"starred":true,"deliveryStatus":"delivered","archivedAt":null,"entityKind":"message","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"","filter":"all","category":"all","identityFilter":{"kind":"domain","id":"zone"},"deliveryStatus":null,"labelId":null}"#.utf8)
    typealias JSON = [String: Any]
    let object = try JSONSerialization.jsonObject(with: fixture)
    let page = try #require(object as? JSON)
    let rows = try #require(page["messages"] as? [JSON])
    func decode(_ data: JSON) throws -> IdentityMail {
        var list = IdentityMail(scope: .starred, category: .all)
        let bytes = try JSONSerialization.data(withJSONObject: ["ok":true,"data":["page":data]])
        try list.receive(bytes, option: domain, directory: directory)
        return list
    }
    let list = try decode(page)
    #expect(list.rows.map(\.origin) == [.inbox, .inbox, .archive, .drafts, .sent])
    #expect(list.rows.allSatisfy { !$0.canReadText && !list.canVerify($0) })
    for (field, value) in [("folder","inbox"), ("section","label"), ("category","primary"), ("labelId","other"),
                           ("query","other"), ("filter","unread"), ("deliveryStatus","sent")] {
        var changed = page
        changed[field] = value
        #expect(throws: PREPasswordSession.Failure.self) { try decode(changed) }
    }
    let faults: [(Int, String, Any)] = [
        (0,"starred",false), (0,"id","alias"), (0,"ownerUserId","other"), (0,"entityKind","message"),
        (0,"envelopeRecipient","other@example.test"), (0,"quarantinedAt","time"), (0,"deletedAt","time"),
        (1,"toEmail","foreign@example.test"), (1,"recipientAddressId","other"), (1,"id","email:alias"),
        (1,"body","private"), (1,"senderAddressId","addr"), (2,"archivedAt","invalid"),
        (3,"deliveryStatus","sent"), (3,"senderAddressId","other"), (3,"entityKind","message"),
        (4,"fromEmail","other@example.test"), (4,"archivedAt","2026-01-01T00:00:00Z"),
        (4,"userLabels",[["id":"l","name":"Work"],["id":"l","name":"More"]])
    ]
    for (index, field, value) in faults {
        var items = rows
        items[index][field] = value
        var changed = page
        changed["messages"] = items
        #expect(throws: PREPasswordSession.Failure.self) { try decode(changed) }
    }
}

@Test @MainActor func identityLabelQueriesStayBoundAcrossNavigationAndSubsets() async throws {
    let (model, service) = try await countSession("findExact")
    await model.showCountIdentities()
    for option in model.identityCounts.options {
        await model.showCounts(for: option)
        await model.showIdentityLabels(in: model.identityCounts)
        let catalog = try #require(model.identityCounts.catalog)
        #expect(await service.requests.last == "/api/workspace/labels")
        let label = try #require(catalog.labels.first)
        let before = await service.requests
        await model.chooseIdentityLabel(.init(id: label.id, name: "Other"), in: catalog)
        #expect(await service.requests == before)
        await model.chooseIdentityLabel(label, in: catalog)
        let initial = try #require(model.identityCounts.mail)
        let row = try #require(initial.rows.first)
        #expect(!row.canReadText && !initial.canVerify(row) && row.origin == .inbox)
        await model.reviseIdentityMail(initial, .subset(.unread))
        let unread = try #require(model.identityCounts.mail)
        await model.reviseIdentityMail(unread, .search(fieldsForIdentity()))
        let searched = try #require(model.identityCounts.mail)
        #expect(searched.subset == .unread && searched.label == label && searched.rows.count == 1)
        await model.reviseIdentityMail(searched, .subset(.starred))
        await model.moreIdentityMail()
        let next = try #require(model.identityCounts.mail)
        #expect(next.rows.count == 2 && next.subset == .starred && next.query == searched.query)
        await model.reviseIdentityMail(next, .clear)
        let cleared = try #require(model.identityCounts.mail)
        #expect(cleared.rows.count == 1 && cleared.subset == .starred && cleared.query.isEmpty && cleared.label == label)
        let count = await service.requests.count
        await model.openIdentityText(row)
        await model.verifyIdentityText(row)
        await model.reviseIdentityMail(initial, .reload)
        #expect(await service.requests.count == count)
        model.backToCounts()
        model.closeIdentityLabels()
        await model.chooseIdentityLabel(label, in: catalog)
        #expect(await service.requests.count == count)
        #expect(model.identityCounts.mail == nil && model.identityCounts.selected == option)
        model.backToCountIdentities()
    }
    #expect(model.inboxUnreadCount == 8 && !model.mailboxEditsEnabled)
}

@Test @MainActor func identityLabelInvalidationDropsOldPages() async throws {
    for mode in ["findExactLate", "findExactExpired", "findExactRename"] {
        let (model, service) = try await countSession(mode)
        await model.showCountIdentities()
        let option = try #require(model.identityCounts.options.first)
        await model.showCounts(for: option)
        await model.showIdentityLabels(in: model.identityCounts)
        let catalog = try #require(model.identityCounts.catalog)
        let label = try #require(catalog.labels.first)
        let choose = Task { await model.chooseIdentityLabel(label, in: catalog) }
        if mode == "findExactLate" {
            for _ in 0..<4000 {
                if await service.waiting { break }
                await Task.yield()
            }
            try #require(await service.waiting)
            model.backToCountIdentities()
            await service.resume()
        }
        await choose.value
        if mode == "findExactRename" {
            #expect(model.identityCounts.mail?.rows.count == 1)
            await model.moreIdentityMail()
            #expect(model.identityCounts.mail?.rows.isEmpty == true && model.identityCounts.mail?.failed == true)
            #expect(await service.requests.last == "/api/workspace/labels")
        } else {
            #expect(model.identityCounts.mail == nil && model.identityCounts.catalog == nil)
            #expect((model.status == .ready) == (mode == "findExactLate"))
            #expect(await service.requests.allSatisfy { !$0.contains("folder=label") })
        }
    }
}

@Test @MainActor func identityLabelRequiresExactCatalogIDNameEchoAndSubset() async throws {
    for mode in ["findExactInvalidID", "findExactWrongName", "findExactWrongID", "findExactScope",
                 "findExactMissing", "findExactRead", "findExactNoStar"] {
        let (model, service) = try await countSession(mode)
        await model.showCountIdentities()
        let option = try #require(model.identityCounts.options.first)
        await model.showCounts(for: option)
        await model.showIdentityLabels(in: model.identityCounts)
        let catalog = try #require(model.identityCounts.catalog)
        if mode == "findExactInvalidID" {
            #expect(catalog.failed && catalog.labels.isEmpty)
            #expect(await service.requests.last == "/api/workspace/labels")
            continue
        }
        let label = try #require(catalog.labels.first)
        await model.chooseIdentityLabel(label, in: catalog)
        if mode == "findExactRead" || mode == "findExactNoStar" {
            let initial = try #require(model.identityCounts.mail)
            #expect(initial.rows.count == 1)
            await model.reviseIdentityMail(initial, .subset(mode == "findExactRead" ? .unread : .starred))
        }
        let failed = try #require(model.identityCounts.mail)
        #expect(failed.failed && failed.rows.isEmpty && !failed.hasMore && failed.label == label)
    }
}
#endif
