#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private func statsFixture(_ mode: String = "") throws -> Data {
    var counts: [String: Any] = [
        "inboxCount": 12, "unreadCount": 3, "draftsCount": 4, "sentCount": 20,
        "queuedCount": 5, "staleDeliveryCount": 2, "delayedCount": 3,
        "failedCount": 4, "bouncedCount": 1, "complainedCount": 2
    ]
    switch mode {
    case "missing": counts.removeValue(forKey: "failedCount")
    case "old": counts.removeValue(forKey: "sentCount")
    case "negative": counts["complainedCount"] = -1
    case "huge": counts["sentCount"] = 9_007_199_254_740_992
    case "boolean": counts["bouncedCount"] = true
    case "fraction": counts["delayedCount"] = 0.5
    case "string": counts["queuedCount"] = "5"
    case "overlap": counts["staleDeliveryCount"] = 6
    case "sum": counts["sentCount"] = 14
    case "boundary": counts["sentCount"] = 15
    case "zero": for key in counts.keys { counts[key] = 0 }
    case "new": counts["failedCount"] = 1
    default: break
    }
    var scope: [String: Any] = ["identityFilter": NSNull()]
    if mode == "address" { scope["identityFilter"] = ["kind": "address", "id": "demo"] }
    if mode == "absent" { scope.removeAll() }
    return try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["metrics": counts, "metricsScope": scope]])
}

@Test func deliveryStatisticsRejectPartialAndInconsistentGroupsWithoutLosingBadge() throws {
    for mode in ["missing", "old", "negative", "huge", "boolean", "fraction", "string", "overlap", "sum"] {
        let snapshot = try MailboxNavigationMetrics.parseOwnerWide(status: 200, body: statsFixture(mode))
        #expect(snapshot.delivery == nil && snapshot.unreadCount == 3)
    }
    for mode in ["address", "absent"] {
        #expect(throws: MailboxNavigationMetrics.Failure.self) {
            try MailboxNavigationMetrics.parseOwnerWide(status: 200, body: statsFixture(mode))
        }
    }
    let zero = try MailboxNavigationMetrics.parseOwnerWide(status: 200, body: statsFixture("zero"))
    #expect(zero.delivery?.queuedCount == 0)
    let exact = try MailboxNavigationMetrics.parseOwnerWide(status: 200, body: statsFixture("boundary"))
    let value = try #require(exact.delivery)
    #expect(value.queuedCount == 5 && value.staleDeliveryCount == 2 && value.delayedCount == 3)
    #expect(value.failedCount == 4 && value.bouncedCount == 1 && value.complainedCount == 2)
}

private actor StatisticsServer {
    private var signedIn = false
    private var mode = ""
    private(set) var calls = 0
    private var gate: CheckedContinuation<Void, Never>?
    var waiting: Bool { gate != nil }
    func next(_ mode: String) { self.mode = mode }
    func release() { gate?.resume(); gate = nil }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "statistics.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil)
        if url.path == "/api/workspace/mailbox/metrics" {
            #expect(url.query == nil && signedIn)
            calls += 1
            let selection = mode
            if selection == "late" { await withCheckedContinuation { gate = $0 } }
            if selection == "expired" { return .init(status: 401, body: Data()) }
            return .init(status: 200, body: try statsFixture(selection))
        }
        #expect(url.path == "/api/workspace/mailbox")
        let value = try BundledReadDemo.response(for: url, paginated: true)
        return .init(status: value.status, body: value.data)
    }
}

@MainActor private func statisticsSession() async throws -> (SelfHostedInbox, StatisticsServer) {
    let origin = try SelfHostedOrigin("https://statistics.synthetic.example")
    let server = StatisticsServer()
    let session = try PREPasswordSession(origin: origin.url) { try await server.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready)
    return (model, server)
}

@Test @MainActor func deliveryStatisticsReuseOwnerSnapshotAndRefreshWithoutChangingScope() async throws {
    let (model, server) = try await statisticsSession()
    #expect(model.deliveryStatistics?.failedCount == 4 && model.deliveryReceivedAt != nil)
    #expect(await server.calls == 1)
    await model.show(.sent)
    await model.changeFilter(.submitted, in: .sent)
    await model.search("Thanks", in: .sent)
    let page = try #require(model.reader?.fixtureTriagePageToken)
    let before = await server.calls
    await server.next("new")
    await model.refreshDeliveryStatistics()
    #expect(await server.calls == before + 1)
    #expect(model.deliveryStatistics?.failedCount == 1 && model.inboxUnreadCount == 3)
    #expect(model.folder == .sent && model.activeSearch == "Thanks" && model.filter == .submitted)
    #expect(model.reader?.fixtureTriagePageToken == page && !model.mailboxEditsEnabled)
    await server.next("missing")
    await model.refreshDeliveryStatistics()
    #expect(model.deliveryStatistics == nil && model.deliveryReceivedAt == nil && model.inboxUnreadCount == 3)
    await server.next("expired")
    await model.refreshDeliveryStatistics()
    #expect(model.reader == nil && model.deliveryStatistics == nil && model.inboxUnreadCount == nil)
    #expect(!model.refreshingDeliveryStatistics)
}

@Test @MainActor func deliveryStatisticsDropLateResultsAndDuplicateRefresh() async throws {
    for logout in [false, true] {
        let (model, server) = try await statisticsSession()
        await server.next("late")
        let pending = Task { await model.refreshDeliveryStatistics() }
        for _ in 0..<1000 {
            if await server.waiting { break }
            await Task.yield()
        }
        try #require(await server.waiting)
        #expect(model.refreshingDeliveryStatistics && model.deliveryStatistics == nil)
        await model.refreshDeliveryStatistics()
        #expect(await server.calls == 2)
        if logout {
            await model.signOut()
        } else {
            await server.next("new")
            await model.show(.sent)
        }
        await server.release()
        await pending.value
        #expect(!model.refreshingDeliveryStatistics)
        if logout {
            #expect(model.deliveryStatistics == nil && model.deliveryReceivedAt == nil)
        } else {
            #expect(model.deliveryStatistics?.failedCount == 1 && model.deliveryReceivedAt != nil)
        }
    }
}
#endif
