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
        case "/api/workspace/mailbox/metrics":
            let metrics = BundledReadDemo.navigationMetrics(inbox: 12, unread: 8)
            return .init(status: metrics.status, body: metrics.data)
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
            let expected = "/api/workspace/mailbox?folder=\(folder)&identity=\(kind):same&limit=20"
                + (unread ? "&filter=unread" : "") + (category == "all" ? "" : "&category=\(category)")
                + (next ? "&cursor=next_2" : "")
            #expect(route == expected)
            if mode == "expiredPage" { return .init(status: 401, body: Data()) }
            if mode == "latePage" && next { await withCheckedContinuation { release = $0 } }
            let received = folder == "archive" || folder == "inbox"
            let more = folder == "inbox" && (!next || mode == "cycle")
            let source = received && !next ? "inbound" : "workspace"
            let key = !received ? "shared" : mode == "duplicatePage" || !next ? "email:1" : "workspace-2"
            let linked = ["unlinked", "foreignPage"].contains(mode) ? "other" : "same"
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
        for scope in IdentityMail.Scope.allCases {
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
#endif
