import Foundation
import Testing
@testable import FlareMailCore

private actor MetricsService {
    let origin: SelfHostedOrigin
    private var active = false
    private var pause = false
    private var held: CheckedContinuation<PREPasswordSession.Reply, Never>?
    private var response: PREPasswordSession.Reply
    private(set) var calls = 0

    init(_ origin: SelfHostedOrigin, count: Int = 9) {
        self.origin = origin
        let reply = BundledReadDemo.navigationMetrics(inbox: 12, unread: count)
        response = .init(status: reply.status, body: reply.data)
    }
    func setResponse(_ status: Int, body: Data = Data()) { response = .init(status: status, body: body) }
    func setCount(_ count: Int) {
        let reply = BundledReadDemo.navigationMetrics(inbox: 12, unread: count)
        response = .init(status: reply.status, body: reply.data)
    }
    func holdNext() { pause = true }
    func isHeld() -> Bool { held != nil }
    func release(count: Int) {
        let reply = BundledReadDemo.navigationMetrics(inbox: 12, unread: count)
        release(.init(status: reply.status, body: reply.data))
    }
    func release(_ response: PREPasswordSession.Reply) {
        held?.resume(returning: response)
        held = nil
    }
    func send(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(origin.contains(url))
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { active = true }
            if request.httpMethod == "DELETE" { active = false }
            return .init(status: 200, body: Data("""
                {"ok":true,"data":{"authenticated":\(active),"authMode":"local","authConfigured":true}}
                """.utf8))
        }
        guard active else { return .init(status: 401, body: Data()) }
        if url.path == "/api/workspace/mailbox/metrics" {
            #expect(request.httpMethod == "GET" && request.httpBody == nil)
            #expect(url.absoluteString == origin.url.absoluteString + "/api/workspace/mailbox/metrics")
            calls += 1
            if pause {
                pause = false
                // Deliberately disregard cancellation until explicitly released,
                // simulating a late transport response from the same origin.
                return await withCheckedContinuation { held = $0 }
            }
            return response
        }
        let result = try BundledReadDemo.response(for: url, paginated: true)
        return .init(status: result.status, body: result.data)
    }
}

@Test @MainActor func ownerMetricsRemainIndependentFromSearchAndRowsAndDisappearOnFailure() async throws {
    let origin = try SelfHostedOrigin("https://counts.synthetic.example")
    let service = MetricsService(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await service.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await #expect(throws: ReadOnlyClient.Failure.authorizationRequired) { try await session.ownerWideNavigationMetrics() }
    #expect(await service.calls == 0)
    await model.signIn(username: "fixture", password: "synthetic")
    #expect(model.inboxUnreadCount == 9 && model.reader?.page?.messages.count == 1)
    #expect(await service.calls == 1)
    await model.show(.inbox) // same-folder drawer choice never fetches
    #expect(await service.calls == 1)
    await model.search("library", in: .inbox)
    #expect(model.inboxUnreadCount == 9 && model.reader?.page?.messages.count == 1)
    #expect(await service.calls == 2)
    await service.setCount(0)
    await model.changeFilter(.starred, in: .inbox)
    #expect(model.inboxUnreadCount == 0)
    for (status, body) in [(404, Data()), (405, Data()), (403, Data()), (502, Data()), (200, Data("malformed".utf8)),
                           (200, Data(#"{"ok":true,"data":{"metrics":{"inboxCount":8,"unreadCount":7,"draftsCount":0},"metricsScope":{"identityFilter":{"kind":"address","id":"synthetic"}}}}"#.utf8))] {
        await service.setResponse(status, body: body)
        await model.search("library", in: .inbox)
        #expect(model.status == .ready && model.reader?.page != nil && model.inboxUnreadCount == nil)
    }
    await service.setResponse(401)
    await model.search("library", in: .inbox)
    #expect(model.reader == nil && model.status == .disconnected && model.inboxUnreadCount == nil)
    #expect(await !session.authenticated)
}

private func waitForHeld(_ service: MetricsService) async -> Bool {
    for _ in 0..<200 {
        if await service.isHeld() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return false
}

@Test @MainActor func newerOwnerMetricsWinOverDelayedResponseAndLogoutCannotResurrectCount() async throws {
    let origin = try SelfHostedOrigin("https://counts-race.synthetic.example")
    let service = MetricsService(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await service.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic")
    await service.holdNext()
    let older = Task { await model.show(.archive) }
    let didHold = await waitForHeld(service)
    #expect(didHold)
    guard didHold else { older.cancel(); return }
    #expect(model.inboxUnreadCount == nil)
    await service.setCount(4)
    await model.show(.inbox)
    #expect(model.inboxUnreadCount == 4)
    await service.release(count: 11)
    await older.value
    #expect(model.inboxUnreadCount == 4)
    await service.holdNext()
    let loggingOut = Task { await model.show(.archive) }
    let heldAgain = await waitForHeld(service)
    #expect(heldAgain)
    guard heldAgain else { loggingOut.cancel(); return }
    await model.signOut()
    await service.release(count: 10)
    await loggingOut.value
    #expect(model.inboxUnreadCount == nil && model.reader == nil && model.status == .disconnected)
}

@Test @MainActor func delayed401FromSameActiveSessionRetiresEvenAfterANewerCount() async throws {
    let origin = try SelfHostedOrigin("https://counts-expiry.synthetic.example")
    let service = MetricsService(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await service.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic")
    await service.holdNext()
    let older = Task { await model.show(.archive) }
    let didHold = await waitForHeld(service)
    #expect(didHold)
    guard didHold else { older.cancel(); return }
    await service.setCount(2)
    await model.show(.inbox)
    #expect(model.inboxUnreadCount == 2)
    await service.release(.init(status: 401, body: Data()))
    await older.value
    #expect(model.status == .disconnected && model.reader == nil && model.inboxUnreadCount == nil)
    #expect(await !session.authenticated)
}
