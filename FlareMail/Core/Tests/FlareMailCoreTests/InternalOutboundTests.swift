#if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && DEBUG
import Foundation
import Testing
@testable import FlareMailCore

private actor OutboundFixture {
    var authenticated = false
    var posts = 0
    var enabled = true
    let accepted: Bool
    init(accepted: Bool = false) { self.accepted = accepted }
    func disableSender() { enabled = false }
    func exchange(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        let path = try #require(request.url?.path)
        let method = request.httpMethod
        if path == "/api/workspace/session" {
            if method == "POST" { authenticated = true }
            if method == "DELETE" { authenticated = false }
            return .init(status: 200, body: Data("""
                {"ok":true,"data":{"authenticated":\(authenticated),"authMode":"local","authConfigured":true}}
                """.utf8))
        }
        #expect(authenticated)
        if path == "/api/workspace/mail-identities", method == "GET" {
            return .init(status: 200, body: Data("""
                {"ok":true,"data":{"domains":[{"id":"domain","domain_name":"example.invalid","enabled":1,"resend_status":"verified","resend_sending_status":"enabled"}],
                  "addresses":[{"id":"sender-one","email":"sender@example.invalid","send_enabled":\(enabled ? 1 : 0),"lifecycle_status":"active","domain_id":"domain","local_part":"sender","signature":""}]}}
                """.utf8))
        }
        if path == "/api/send", method == "POST" {
            posts += 1
            #expect(request.value(forHTTPHeaderField: "Origin") == "https://outbound.synthetic.example")
            #expect(!(request.value(forHTTPHeaderField: "Idempotency-Key") ?? "").isEmpty)
            let bytes = try #require(request.httpBody)
            let request = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            #expect(request["to"] as? String == "recipient@example.invalid")
            #expect(request["subject"] as? String == "Frozen subject")
            #expect(request["body"] as? String == "Frozen body")
            #expect(request["bcc"] == nil && request["cc"] == nil && request["attachments"] == nil)
            if accepted {
                return .init(status: 200, body: Data(#"{"ok":true,"success":true,"id":"fixture-receipt","messageId":"fixture-message","data":{"message":{"id":"fixture-message","senderAddressId":"sender-one","fromEmail":"sender@example.invalid","toEmail":"recipient@example.invalid","subject":"Frozen subject","body":"Frozen body"}}}"#.utf8))
            }
            return .init(status: 502, body: Data())
        }
        return .init(status: 404, body: Data())
    }
}

@Test func uncertainInternalSendCannotBeRepeatedOrRekeyed() async throws {
    let fixture = OutboundFixture()
    let origin = try SelfHostedOrigin("https://outbound.synthetic.example")
    let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let ledger = InternalOutboundLedger(directory: temporary)
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.exchange($0) }
    await session.useOutboundLedgerForTests(ledger)
    try await session.signIn(username: "fixture", password: "synthetic")
    let senders = try await session.internalSenders()
    let sender = try #require(senders.first)
    let review = try await session.prepareInternalSend(sender: sender, to: "recipient@example.invalid",
        subject: " Frozen subject ", body: " Frozen body ", reply: nil)
    #expect(await fixture.posts == 0)
    #expect(await session.confirmInternalSend(review) == .uncertain)
    #expect(await session.confirmInternalSend(review) == .rejected)
    await #expect(throws: PREPasswordSession.Failure.unsupported) {
        try await session.prepareInternalSend(sender: sender, to: "recipient@example.invalid",
            subject: "Frozen subject", body: "Frozen body", reply: nil)
    }
    try await session.signOut()
    #expect(await session.confirmInternalSend(review) == .retired)
    #expect(await fixture.posts == 1)
    #expect(try ledger.isPending(origin: origin.url))
    let replacement = try PREPasswordSession(origin: origin.url) { try await fixture.exchange($0) }
    await replacement.useOutboundLedgerForTests(InternalOutboundLedger(directory: temporary))
    try await replacement.signIn(username: "fixture", password: "synthetic")
    await #expect(throws: InternalOutboundReviewFailure.pendingReconciliation) {
        try await replacement.prepareInternalSend(sender: sender, to: "recipient@example.invalid",
            subject: "Frozen subject", body: "Frozen body", reply: nil)
    }
    #expect(await fixture.posts == 1)
    #expect(try !ledger.isPending(origin: SelfHostedOrigin("https://different.synthetic.example").url))
}

@Test func disabledManagedSenderDuringReviewNeverDispatches() async throws {
    let fixture = OutboundFixture()
    let origin = try SelfHostedOrigin("https://outbound.synthetic.example")
    let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let ledger = InternalOutboundLedger(directory: temporary)
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.exchange($0) }
    await session.useOutboundLedgerForTests(ledger)
    try await session.signIn(username: "fixture", password: "synthetic")
    let senders = try await session.internalSenders()
    let sender = try #require(senders.first)
    let review = try await session.prepareInternalSend(sender: sender, to: "recipient@example.invalid",
        subject: "Frozen subject", body: "Frozen body", reply: nil)
    await fixture.disableSender()
    #expect(await session.confirmInternalSend(review) == .rejected)
    #expect(await fixture.posts == 0)
}

@Test func storageFailureBetweenReviewAndSubmitPreventsAnyPost() async throws {
    let fixture = OutboundFixture()
    let origin = try SelfHostedOrigin("https://outbound.synthetic.example")
    let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let ledger = InternalOutboundLedger(directory: temporary)
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.exchange($0) }
    await session.useOutboundLedgerForTests(ledger)
    try await session.signIn(username: "fixture", password: "synthetic")
    let senders = try await session.internalSenders()
    let sender = try #require(senders.first)
    let review = try await session.prepareInternalSend(sender: sender, to: "recipient@example.invalid",
        subject: "Frozen subject", body: "Frozen body", reply: nil)
    try FileManager.default.removeItem(at: temporary)
    try Data().write(to: temporary)
    #expect(await session.confirmInternalSend(review) == .uncertain)
    #expect(await fixture.posts == 0)
}

@Test func acceptedMatchingReceiptClearsOnlyItsOwnMarker() async throws {
    let fixture = OutboundFixture(accepted: true)
    let origin = try SelfHostedOrigin("https://outbound.synthetic.example")
    let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let ledger = InternalOutboundLedger(directory: temporary)
    let unrelated = try SelfHostedOrigin("https://separate.synthetic.example").url
    _ = try ledger.reserve(origin: unrelated)
    let competing = InternalOutboundLedger(directory: temporary)
    #expect(throws: InternalOutboundLedger.LedgerError.pending) { try competing.reserve(origin: unrelated) }
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.exchange($0) }
    await session.useOutboundLedgerForTests(ledger)
    try await session.signIn(username: "fixture", password: "synthetic")
    let senders = try await session.internalSenders()
    let sender = try #require(senders.first)
    let review = try await session.prepareInternalSend(sender: sender, to: "recipient@example.invalid",
        subject: "Frozen subject", body: "Frozen body", reply: nil)
    #expect(await session.confirmInternalSend(review) == .accepted)
    #expect(try !ledger.isPending(origin: origin.url))
    #expect(try ledger.isPending(origin: unrelated))
    #expect(await fixture.posts == 1)
}

@Test func matchingAcceptanceSurvivesFailureAfterMarkerUnlink() async throws {
    let fixture = OutboundFixture(accepted: true)
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let origin = try SelfHostedOrigin("https://outbound.synthetic.example")
    let ledger = InternalOutboundLedger(directory: root) {
        throw InternalOutboundLedger.LedgerError.storageUnavailable
    }
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.exchange($0) }
    await session.useOutboundLedgerForTests(ledger)
    try await session.signIn(username: "fixture", password: "synthetic")
    let sender = try #require(try await session.internalSenders().first)
    let review = try await session.prepareInternalSend(sender: sender, to: "recipient@example.invalid",
        subject: "Frozen subject", body: "Frozen body", reply: nil)
    #expect(await session.confirmInternalSend(review) == .acceptedWithCleanupWarning)
    #expect(try !ledger.isPending(origin: origin.url))
    _ = await session.confirmInternalSend(review)
    #expect(await fixture.posts == 1)
}

@Test func independentLedgerInstancesCannotReserveSameCanonicalOriginTwice() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let first = try SelfHostedOrigin("HTTPS://OUTBOUND.synthetic.example:443/").url
    let second = try SelfHostedOrigin("https://outbound.synthetic.example").url
    #expect(first == second)
    let wins = await withTaskGroup(of: Bool.self) { group in
        for origin in [first, second] {
            group.addTask {
                (try? InternalOutboundLedger(directory: root).reserve(origin: origin)) != nil
            }
        }
        var total = 0
        for await won in group where won { total += 1 }
        return total
    }
    #expect(wins == 1)
    #expect(try InternalOutboundLedger(directory: root).isPending(origin: first))
}
#endif
