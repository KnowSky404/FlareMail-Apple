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
            payload = """
            {"domains":[\(domain)\(mode == "duplicate" ? "," + domain : "")],
             "addresses":[\(address)],"providerConfiguration":{"hidden":true}}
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
#endif
