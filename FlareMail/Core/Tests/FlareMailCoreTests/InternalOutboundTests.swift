#if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

#if DEBUG
private actor OutboundFixture {
    var authenticated = false
    var posts = 0
    var enabled = true
    let accepted: Bool
    let mode: String
    init(accepted: Bool = false, mode: String = "single") {
        self.accepted = accepted
        self.mode = mode
    }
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
        if method == "GET", ["/api/workspace/mailbox", "/api/workspace/mailbox/metrics"].contains(path) {
            let result = try BundledReadDemo.response(for: request.url!, paginated: false)
            return .init(status: result.status, body: result.data)
        }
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
            let key = try #require(request.value(forHTTPHeaderField: "Idempotency-Key"))
            #expect(UUID(uuidString: key) != nil)
            let bytes = try #require(request.httpBody)
            let payload = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: String])
            let multi = mode != "single" && mode != "hidden"
            let to = multi ? ["recipient@example.invalid", "other+tag@example.invalid"] : ["recipient@example.invalid"]
            let cc = multi ? ["observer@example.invalid", "team@example.invalid"] : []
            let bcc = multi ? ["private@example.invalid"] : []
            var expected = ["senderAddressId": "sender-one", "subject": "Frozen subject", "body": "Frozen body",
                            "to": to.joined(separator: ", ")]
            if multi { expected["cc"] = cc.joined(separator: ", "); expected["bcc"] = bcc.joined(separator: ", ") }
            #expect(payload == expected)
            if accepted {
                func addresses(_ list: [String]) -> [[String: String]] { list.map { ["name": "", "email": $0] } }
                var message: [String: Any] = [
                    "id": "fixture-message", "folder": "sent", "source": "workspace",
                    "senderAddressId": "sender-one", "fromEmail": "sender@example.invalid", "toEmail": to[0],
                    "subject": "Frozen subject", "body": "Frozen body",
                    "toAddresses": addresses(to), "ccAddresses": addresses(cc), "bccAddresses": addresses(bcc),
                    "cc": cc.joined(separator: ", "), "bcc": bcc.joined(separator: ", "),
                    "deliveryResultKind": "accepted", "deliveryProviderMessageId": "fixture-receipt",
                    "deliveryIdempotencyKey": "flaremail:send:owner:" + key
                ]
                switch mode {
                case "missing": message.removeValue(forKey: "bccAddresses")
                case "hidden": message["bccAddresses"] = addresses(["unexpected@example.invalid"])
                case "extra": message["ccAddresses"] = addresses(cc + bcc)
                case "moved": message["ccAddresses"] = addresses(bcc); message["bccAddresses"] = addresses(cc)
                case "partial": message["toAddresses"] = addresses([to[0]])
                case "reordered": message["ccAddresses"] = addresses(Array(cc.reversed()))
                case "text": message["bcc"] = "public@example.invalid"
                case "key": message["deliveryIdempotencyKey"] = "flaremail:send:owner:another"
                case "provider": message["deliveryProviderMessageId"] = "different"
                case "result": message["deliveryResultKind"] = "unknown"
                case "owner": message["source"] = "inbound"
                case "sender": message["senderAddressId"] = "other"
                default: break
                }
                let data = try JSONSerialization.data(withJSONObject: [
                    "ok": true, "success": true, "id": "fixture-receipt",
                    "messageId": "fixture-message", "data": ["message": message]
                ])
                return .init(status: 200, body: data)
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

@Test func fullRecipientsFreezeAndVerifyEveryGroupBeforeClearingLedger() async throws {
    for mode in ["multi", "hidden", "missing", "extra", "moved", "partial", "reordered", "text",
                 "key", "provider", "result", "owner", "sender"] {
        let fixture = OutboundFixture(accepted: true, mode: mode)
        let origin = try SelfHostedOrigin("https://outbound.synthetic.example")
        let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let ledger = InternalOutboundLedger(directory: temporary)
        let session = try PREPasswordSession(origin: origin.url) { try await fixture.exchange($0) }
        await session.useOutboundLedgerForTests(ledger)
        try await session.signIn(username: "fixture", password: "synthetic")
        let choices = try await session.internalSenders()
        let sender = try #require(choices.first)
        let abandoned = try await session.prepareInternalSend(sender: sender, to: "before@example.invalid",
            subject: "Frozen subject", body: "Frozen body", reply: nil)
        await session.abandonInternalSend(abandoned)
        let single = mode == "hidden"
        let review = try await session.prepareInternalSend(sender: sender,
            to: single ? "recipient@example.invalid" : "Recipient@example.invalid; Other+tag@example.invalid",
            cc: single ? "" : "observer@example.invalid,team@example.invalid",
            bcc: single ? "" : "Private@example.invalid",
            subject: "Frozen subject", body: "Frozen body", reply: nil)
        #expect(review.bcc == (single ? "" : "private@example.invalid"))
        #expect(await session.confirmInternalSend(abandoned) == .rejected)
        #expect(await fixture.posts == 0)
        #expect(await session.confirmInternalSend(review) == (mode == "multi" ? .accepted : .uncertain))
        #expect(try ledger.isPending(origin: origin.url) == (mode != "multi"))
        #expect(await session.confirmInternalSend(review) == .rejected)
        #expect(await fixture.posts == 1)
    }
}

@Test @MainActor func recipientReviewCannotSurviveEditPermissionCycle() async throws {
    let fixture = OutboundFixture()
    let origin = try SelfHostedOrigin("https://outbound.synthetic.example")
    let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.exchange($0) }
    await session.useOutboundLedgerForTests(InternalOutboundLedger(directory: temporary))
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic")
    model.setMailboxEditsEnabled(true)
    let sender = try #require(try await model.senderChoices().first)
    let plan = try await model.prepareOutboundReview(sender: sender, to: "recipient@example.invalid",
        bcc: "private@example.invalid", subject: "Before", body: "Test", reply: nil)
    model.setMailboxEditsEnabled(false)
    model.setMailboxEditsEnabled(true)
    #expect(await model.submitOutboundReview(plan) == .rejected)
    #expect(await fixture.posts == 0)
}

@Test func recipientListsRejectReplyExpansionAndDuplicateVisibility() async throws {
    let fixture = OutboundFixture()
    let origin = try SelfHostedOrigin("https://outbound.synthetic.example")
    let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.exchange($0) }
    await session.useOutboundLedgerForTests(InternalOutboundLedger(directory: temporary))
    try await session.signIn(username: "fixture", password: "synthetic")
    let choices = try await session.internalSenders()
    let sender = try #require(choices.first)
    let target = "recipient@example.invalid"
    let reply = InternalOutboundReply(recipient: target, subject: "Reply", senderID: sender.id,
        messageID: "<thread@example.invalid>", references: "<thread@example.invalid>",
        sourceID: "email:test", fromFallback: target)
    for (to, cc, bcc, isReply) in [(target, "someone@example.invalid", "", true),
        (target, "", "copy@example.invalid", true), (target + ",other@example.invalid", "", "", true),
        (target, target.uppercased(), "", false), (target, "", target, false), ("", target, "", false)] {
        await #expect(throws: PREPasswordSession.Failure.unsupported) {
            try await session.prepareInternalSend(sender: sender, to: to, cc: cc, bcc: bcc,
                subject: "Reply", body: "Testing", reply: isReply ? reply : nil)
        }
    }
    #expect(await fixture.posts == 0)
}
#endif

@Test func recipientListBoundariesAndInvalidTokens() {
    let fifty = (1...50).map { "p\($0)@example.invalid" }.joined(separator: ",")
    #expect(InternalRecipients(to: fifty, cc: "", bcc: "")?.to.count == 50)
    #expect(InternalRecipients(to: fifty, cc: "", bcc: "one@example.invalid") == nil)
    let address = "one@example.invalid"
    for bad in ["", " ", address + ",", "," + address, "Name <" + address + ">", address + "\r\nBcc: z@q.test",
                address + ",," + address, address + "\u{200B}", address + String(repeating: " ", count: 4096)] {
        #expect(InternalRecipients(to: bad, cc: "", bcc: "") == nil)
    }
    #expect(InternalRecipients(to: address, cc: "p@b.test", bcc: "P@B.TEST") == nil)
}
#endif
