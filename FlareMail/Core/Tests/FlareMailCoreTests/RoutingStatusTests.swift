#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private let routingJSON = """
{"ok":true,"data":{"domains":[
{"id":"a","domain_name":"books.invalid","enabled":1,"unknown_recipient_policy":"collect",
"catch_all_target":"external","resend_status":"verified","resend_sending_status":"disabled","worker_name":"private"},
{"id":"b","domain_name":"music.invalid","enabled":0,"unknown_recipient_policy":"reject",
"catch_all_target":"none","resend_status":"unknown","resend_sending_status":"unknown"}],
"addresses":[
{"id":"a","domain_id":"a","email":"team@books.invalid","receive_enabled":1,"send_enabled":0,
"lifecycle_status":"active","routing_state":"imported","operation_token":"private","signature":"private"},
{"id":"b","domain_id":"b","email":"desk@music.invalid","receive_enabled":0,"send_enabled":0,
"lifecycle_status":"disabled","routing_state":"error","last_error_code":"private"},
{"id":"c","domain_id":"a","email":"old@books.invalid","receive_enabled":0,"send_enabled":0,
"lifecycle_status":"deleted","routing_state":"deleted"}],"providerConfiguration":{"hidden":"private"}}}
"""

@Test func routingStatusFiltersSavedResourcesWithoutGrantingAuthority() throws {
    let value = try RoutingStatus.parse(Data(routingJSON.utf8))
    let domain = try #require(value.domains(matching: " BOOKS ", state: .enabled).first)
    #expect(domain.policy == .collect && domain.target == .external)
    #expect(domain.verification == .verified && domain.sending == .disabled)
    #expect(value.domains(matching: "", state: .disabled).map(\.name) == ["music.invalid"])
    let current = value.addresses(matching: "", state: .current)
    #expect(current.map(\.email) == ["team@books.invalid", "desk@music.invalid"])
    #expect(current.first?.route == .imported && current.first?.send == .off)
    #expect(value.addresses(matching: "old", state: .current).isEmpty)
    #expect(value.addresses(matching: "BOOKS", state: .all).count == 2)
    #expect(value.addresses(matching: "", state: .disabled).first?.route == .error)
    #expect(value.addresses(matching: "", state: .deleted).map(\.email) == ["old@books.invalid"])
    #expect(value.addresses(matching: "private", state: .all).isEmpty)
    #expect(!String(reflecting: value).contains("private"))
}

@Test func routingStatusRejectsInvalidRecordsWithoutBreakingCounts() throws {
    for (key, replacement) in [
        ("\"ok\":true", "\"ok\":false"), ("\"enabled\":1", "\"enabled\":2"),
        ("\"send_enabled\":0", "\"send_enabled\":true"), ("\"collect\"", "\"forward\""),
        ("\"external\"", "\"other\""), ("\"imported\"", "\"ready\""),
        ("\"verified\"", "\"valid\""), ("\"active\"", "\"unknown\""),
        ("team@books.invalid", "team@music.invalid"), ("\"id\":\"c\"", "\"id\":\"a\"")
    ] {
        let bytes = Data(routingJSON.replacingOccurrences(of: key, with: replacement).utf8)
        #expect(throws: (any Error).self) { try RoutingStatus.parse(bytes) }
    }
    let legacy = Data(routingJSON.replacingOccurrences(of: "\"send_enabled\":0,", with: "").utf8)
    #expect(try IdentityCounts.catalog(legacy).count == 5)
    #expect(throws: (any Error).self) { try RoutingStatus.parse(legacy) }
}

private let senderJSON = #"""
{"ok":true,"data":{"domains":[
{"id":"a","owner_user_id":"owner","domain_name":"books.invalid","enabled":1,"unknown_recipient_policy":"collect",
"catch_all_target":"external","resend_status":"verified","resend_sending_status":"enabled"}],
"addresses":[
{"id":"a","domain_id":"a","owner_user_id":"owner","email":"team@books.invalid","receive_enabled":1,"send_enabled":1,
"lifecycle_status":"active","routing_state":"active","operation_token":"secret","display_name":"Library",
"signature":"Welcome\n<b>books</b>","is_default_sender":1,"deleted_at":null,"updated_at":"2026-02-01T10:00:00.000Z"},
{"id":"b","domain_id":"a","owner_user_id":"owner","email":"desk@books.invalid","receive_enabled":1,"send_enabled":0,
"lifecycle_status":"active","routing_state":"imported","display_name":"","signature":"",
"is_default_sender":0,"deleted_at":null,"updated_at":"2026-02-02T10:00:00.000Z"}]}}
"""#

@Test func savedSenderRequiresExactTypedCurrentAddress() throws {
    let bytes = Data(senderJSON.utf8)
    let saved = try RoutingStatus.parse(bytes)
    let rows = saved.addresses(matching: "", state: .active)
    let first = try #require(rows.first)
    let second = try #require(rows.last)
    #expect(saved.supportsSender(first))
    #expect(!String(reflecting: saved).contains("Library"))
    #expect(!String(reflecting: saved).contains("Welcome"))
    let value = try saved.sender(first, from: bytes)
    #expect(value.displayName == "Library" && value.signature == "Welcome\n<b>books</b>" && value.isDefault)
    #expect(!String(reflecting: value).contains("secret"))
    let empty = try saved.sender(second, from: bytes)
    #expect(empty.signature.isEmpty && empty.displayName.isEmpty && !empty.isDefault)
    #expect(try !RoutingStatus.parse(bytes).supportsSender(first))
    let legacy = try RoutingStatus.parse(Data(routingJSON.utf8))
    #expect(legacy.addresses(matching: "", state: .all).allSatisfy { !legacy.supportsSender($0) })
    for (old, new) in [
        (#""owner""#, #""other""#), (#""email":"team"#, #""email":"help"#),
        (#""domain_id":"a""#, #""domain_id":"x""#), ("2026-02-01", "2026-02-02"),
        (#""deleted_at":null,"#, ""), (#""deleted_at":null"#, #""deleted_at":"gone""#),
        (#""is_default_sender":0"#, #""is_default_sender":1"#), (#""is_default_sender":1"#, #""is_default_sender":0"#),
        (#""lifecycle_status":"active""#, #""lifecycle_status":"disabled""#),
        (#""routing_state":"active""#, #""routing_state":"deleting""#),
        (#""send_enabled":1"#, #""send_enabled":0"#),
        (#""display_name":"Library","#, ""), ("Library", String(repeating: "x", count: 129)),
        ("Welcome", String(repeating: "字", count: 5500)), ("Welcome", #"\u202E"#),
        ("Library", #"X\nY"#), (#""signature":"Welcome\n<b>books</b>","#, "")
    ] {
        let changed = Data(senderJSON.replacingOccurrences(of: old, with: new).utf8)
        #expect(bytes != changed)
        #expect(throws: (any Error).self) { try saved.sender(first, from: changed) }
    }
}

private actor RoutingFixture {
    private var signedIn = false
    private var gate: CheckedContinuation<Void, Never>?
    var waiting: Bool { gate != nil }
    func resume() { gate?.resume(); gate = nil }
    let mode: String
    private(set) var reads = 0
    init(_ mode: String) { self.mode = mode }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "routing.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(signedIn && request.httpMethod == "GET" && request.httpBody == nil)
        if url.path == "/api/workspace/mail-identities" {
            #expect(url.query == nil)
            reads += 1
            if mode.hasPrefix("sender") {
                if reads == 2 && mode != "sender" {
                    await withCheckedContinuation { gate = $0 }
                    if mode == "senderExpired" { return .init(status: 401, body: Data()) }
                }
                return .init(status: 200, body: Data(senderJSON.utf8))
            }
            if mode == "late" || mode == "expired" {
                await withCheckedContinuation { gate = $0 }
                if mode == "expired" { return .init(status: 401, body: Data()) }
            }
            if reads == 2 { return .init(status: 200, body: Data(repeating: 1, count: 524_289)) }
            return .init(status: 200, body: Data(routingJSON.utf8))
        }
        if url.path == "/api/workspace/mailbox/metrics" {
            let metrics = BundledReadDemo.navigationMetrics(inbox: 12, unread: 8)
            return .init(status: metrics.status, body: metrics.data)
        }
        let value = try BundledReadDemo.response(for: url, paginated: true)
        return .init(status: value.status, body: value.data)
    }
}

@MainActor private func routingSession(_ mode: String = "") async throws -> (SelfHostedInbox, RoutingFixture) {
    let origin = try SelfHostedOrigin("https://routing.synthetic.example")
    let service = RoutingFixture(mode)
    let session = try PREPasswordSession(origin: origin.url) { try await service.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready && model.inboxUnreadCount == 8)
    return (model, service)
}

@Test @MainActor func routingStatusRequiresExplicitReadAndClearsOldResults() async throws {
    let (model, service) = try await routingSession()
    #expect(await service.reads == 0)
    await model.loadRoutingStatus()
    let value = try #require(model.routingStatus)
    #expect(value.addresses(matching: "", state: .active).count == 1)
    #expect(await service.reads == 1)
    #expect(model.identityCounts.options.isEmpty && model.inboxUnreadCount == 8 && !model.mailboxEditsEnabled)
    await model.loadRoutingStatus()
    #expect(model.routingStatus == nil && !model.routingLoading)
    await model.loadRoutingStatus()
    #expect(model.routingStatus != nil)
    await model.signOut()
    #expect(model.routingStatus == nil)
}

@Test @MainActor func routingStatusDropsLateSuccessButRetiresLateUnauthorized() async throws {
    for mode in ["late", "expired"] {
        let (model, service) = try await routingSession(mode)
        let request = Task { await model.loadRoutingStatus() }
        for _ in 0..<1000 {
            if await service.waiting { break }
            await Task.yield()
        }
        try #require(await service.waiting)
        await model.loadRoutingStatus()
        #expect(await service.reads == 1)
        model.clearRoutingStatus()
        request.cancel()
        await service.resume()
        await request.value
        #expect(model.routingStatus == nil && !model.routingLoading)
        #expect((model.reader == nil) == (mode == "expired"))
    }
}
@Test @MainActor func savedSenderIsOneExplicitReadBoundToTheCurrentList() async throws {
    let (model, service) = try await routingSession("sender")
    await model.loadRoutingStatus()
    let old = try #require(model.routingStatus?.addresses(matching: "", state: .active).first)
    #expect(model.savedSender == nil && !model.mailboxEditsEnabled)
    await model.loadSavedSender(old)
    #expect(model.savedSender?.displayName == "Library")
    #expect(await service.reads == 2)
    await model.loadRoutingStatus()
    #expect(model.savedSender == nil && model.senderSelection == nil)
    await model.loadSavedSender(old)
    #expect(await service.reads == 3)
    let next = try #require(model.routingStatus?.addresses(matching: "", state: .active).last)
    await model.loadSavedSender(next)
    #expect(model.savedSender?.displayName == "" && model.inboxUnreadCount == 8 && !model.mailboxEditsEnabled)
    await model.signOut()
    #expect(model.savedSender == nil && model.senderSelection == nil && model.routingStatus == nil)
}

@Test @MainActor func savedSenderDoesNotResurrectAfterSwitchOrExpiry() async throws {
    for mode in ["senderDelayed", "senderExpired"] {
        let (model, service) = try await routingSession(mode)
        await model.loadRoutingStatus()
        let rows = try #require(model.routingStatus?.addresses(matching: "", state: .active))
        let first = try #require(rows.first)
        let second = try #require(rows.last)
        let request = Task { await model.loadSavedSender(first) }
        for _ in 0..<1000 {
            if await service.waiting { break }
            await Task.yield()
        }
        try #require(await service.waiting)
        model.clearSavedSender()
        request.cancel()
        await model.loadSavedSender(second)
        #expect(model.savedSender?.displayName == "")
        await service.resume()
        await request.value
        if mode == "senderExpired" {
            #expect(model.routingStatus == nil && model.savedSender == nil && model.reader == nil)
        } else {
            #expect(model.senderSelection == second.observation && model.savedSender?.signature == "")
        }
    }
}
#endif
