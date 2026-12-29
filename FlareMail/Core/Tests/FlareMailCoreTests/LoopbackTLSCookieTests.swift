#if FLAREMAIL_LOOPBACK_TLS_TEST && DEBUG
import Foundation
import Security
import Testing
@testable import FlareMailCore

@Test(.timeLimit(.minutes(1))) @MainActor
func loopbackTLSVerifiesFreshCookieJarsSessionReadbackAndRevocation() async throws {
    let originString = try #require(ProcessInfo.processInfo.environment["FLAREMAIL_LOOPBACK_TEST_ORIGIN"])
    let certificatePath = try #require(ProcessInfo.processInfo.environment["FLAREMAIL_LOOPBACK_TEST_CERT"])
    let origin = try SelfHostedOrigin(originString)
    let bytes = try Data(contentsOf: URL(fileURLWithPath: certificatePath))
    let certificate = try #require(SecCertificateCreateWithData(nil, bytes as CFData))

    func session() throws -> PREPasswordSession {
        try PREPasswordSession.loopbackFixture(origin: origin.url, delegate: TestAnchoredLoopback(certificate))
    }

    let first = try session()
    let firstInbox = SelfHostedInbox(origin: origin, session: first)
    await firstInbox.signIn(username: "fixture", password: "synthetic-only")
    #expect(firstInbox.status == .ready && firstInbox.inboxUnreadCount == 0)
    let firstReader = try #require(firstInbox.reader)
    #expect(firstReader.page?.messages.first?.id == "email:loopback")
    await firstInbox.open(messageID: "email:loopback", in: .inbox)
    #expect(firstReader.body == "Synthetic TLS body")
    #expect(firstReader.envelopeRecipient == "fixture@example.test")

    // A second connection to the exact same origin must not inherit the
    // first jar; signIn probes a fresh unauthenticated session first.
    let second = try session()
    let secondInbox = SelfHostedInbox(origin: origin, session: second)
    await secondInbox.signIn(username: "fixture", password: "synthetic-only")
    #expect(secondInbox.status == .ready && secondInbox.inboxUnreadCount == 0)
    await firstInbox.signOut()
    #expect(firstInbox.reader == nil && firstInbox.inboxUnreadCount == nil)
    #expect(firstReader.body == nil)
    #expect(firstInbox.status == .disconnected)
    await secondInbox.open(messageID: "email:loopback", in: .inbox)
    #expect(secondInbox.reader?.body == "Synthetic TLS body")
    await secondInbox.signOut()

    let rejected = try session()
    await #expect(throws: PREPasswordSession.Failure.invalidResponse) {
        try await rejected.signIn(username: "redirect-fixture", password: "synthetic-only")
    }
    _ = try? await rejected.signOut()
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["FLAREMAIL_REAL_LOOPBACK_ORIGIN"] != nil),
      .timeLimit(.minutes(1))) @MainActor
func actualWorkerLoopbackValidatesReadOnlyNativeLifecycle() async throws {
    let environment = ProcessInfo.processInfo.environment
    let originString = try #require(environment["FLAREMAIL_REAL_LOOPBACK_ORIGIN"])
    let certificatePath = try #require(environment["FLAREMAIL_REAL_LOOPBACK_CERT"])
    let origin = try SelfHostedOrigin(originString)
    try #require(origin.url.host == "127.0.0.1")
    let certificateBytes = try Data(contentsOf: URL(fileURLWithPath: certificatePath))
    let certificate = try #require(SecCertificateCreateWithData(nil, certificateBytes as CFData))
    let audit = LoopbackRequestAudit()
    let session = try PREPasswordSession.loopbackFixture(origin: origin.url,
        delegate: TestAnchoredLoopback(certificate, host: "127.0.0.1", audit: audit))
    let inbox = SelfHostedInbox(origin: origin, session: session)
    // These values belong only to the checkout's local public E2E fixture.
    await inbox.signIn(username: "flower", password: "FlareMail-E2E-password-2026!")
    #expect(inbox.status == .ready)
    let reader = try #require(inbox.reader)
    let ownerUnread = try #require(inbox.inboxUnreadCount)
    #expect(ownerUnread > 0)
    let subjectQuery = try #require(MailboxFieldSearch.subject.reviewedQuery("HTML Safety"))
    await inbox.search(subjectQuery, in: .inbox)
    #expect(inbox.inboxUnreadCount == ownerUnread)
    let messageID = "email:e2e-html-inbox-message"
    let row = try #require(reader.page?.messages.first(where: { $0.id == messageID }))
    #expect(!row.read)
    await inbox.open(messageID: messageID, in: .inbox)
    #expect(reader.body == "Safe HTML fixture text fallback.")
    #expect(reader.envelopeRecipient == "e2e-admin@flaremail.test")
    #expect(reader.recipientMetadata.to?.map(\.email) == ["e2e-admin@flaremail.test", "observer@flaremail.test"])
    #expect(reader.recipientMetadata.cc?.map(\.email) == ["team@flaremail.test"])
    #expect(!reader.recipientMetadata.hasOmitted)
    #expect(reader.attachments.map(\.filename) == ["logo.png"])
    #expect(reader.attachments.first?.byteCount == 68)
    await inbox.search("", in: .inbox)
    let fromQuery = try #require(MailboxFieldSearch.from.reviewedQuery("html-sender@flaremail.test"))
    await inbox.search(fromQuery, in: .inbox)
    #expect(reader.page?.messages.first(where: { $0.id == messageID })?.read == false)
    await inbox.signOut()
    #expect(inbox.status == .disconnected)
    #expect(inbox.reader == nil && inbox.inboxUnreadCount == nil && reader.page == nil && reader.body == nil && reader.attachments.isEmpty && reader.recipientMetadata == .unavailable)
    let sessionRoute = "/api/workspace/session"
    let inboxRoute = "GET /api/workspace/mailbox"
    let metricsRoute = "GET /api/workspace/mailbox/metrics"
    let expectedRequests = ["GET " + sessionRoute, "POST " + sessionRoute, "GET " + sessionRoute,
        inboxRoute, metricsRoute, inboxRoute, metricsRoute, "GET /api/workspace/messages/email:e2e-html-inbox-message/detail",
        inboxRoute, metricsRoute, inboxRoute, metricsRoute, "DELETE " + sessionRoute]
    // The URLSession delegate is delivered separately from the async response.
    for _ in 0..<20 where audit.snapshot().count < expectedRequests.count {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(audit.snapshot() == expectedRequests)
}

#if FLAREMAIL_LOOPBACK_DRAFT_TEST && !FLAREMAIL_SELF_HOSTED
@Test(.enabled(if: ProcessInfo.processInfo.environment["FLAREMAIL_DRAFT_WORKER_ORIGIN"] != nil),
      .timeLimit(.minutes(1)))
func actualWorkerDraftConflictRetainsNewerOwnedText() async throws {
    let environment = ProcessInfo.processInfo.environment
    let origin = try SelfHostedOrigin(try #require(environment["FLAREMAIL_DRAFT_WORKER_ORIGIN"]))
    try #require(origin.url.host == "127.0.0.1")
    let certificatePath = try #require(environment["FLAREMAIL_DRAFT_WORKER_CERT"])
    let data = try Data(contentsOf: URL(fileURLWithPath: certificatePath))
    let certificate = try #require(SecCertificateCreateWithData(nil, data as CFData))
    let audit = LoopbackRequestAudit()
    let first = try PREPasswordSession.loopbackFixture(origin: origin.url,
        delegate: TestAnchoredLoopback(certificate, host: "127.0.0.1", audit: audit))
    let second = try PREPasswordSession.loopbackFixture(origin: origin.url,
        delegate: TestAnchoredLoopback(certificate, host: "127.0.0.1", audit: audit))
    try await first.signIn(username: "flower", password: "FlareMail-E2E-password-2026!")
    try await second.signIn(username: "flower", password: "FlareMail-E2E-password-2026!")
    let original = try await first.saveDraftExplicitly(subject: "Synthetic native contract", body: "version one")
    let owned = try await second.readOwnedInlineDraft(original.id, beginEditing: true)
    #expect(owned.sentAt == original.sentAt && owned.body == "version one")
    let next = try await second.saveDraftExplicitly(subject: "Synthetic native contract", body: "version two")
    #expect(next.id == original.id && next.sentAt > original.sentAt)
    await #expect(throws: PREPasswordSession.DraftSaveFailure.conflict) {
        try await first.saveDraftExplicitly(subject: "Synthetic native contract", body: "stale version")
    }
    await #expect(throws: PREPasswordSession.DraftSaveFailure.indeterminate) {
        try await first.saveDraftExplicitly(subject: "Synthetic native contract", body: "cannot retry")
    }
    let readback = try await first.readOwnedInlineDraft(original.id)
    #expect(readback.sentAt == next.sentAt && readback.body == "version two")
    try await first.signOut()
    try await second.signOut()
    let expected = ["GET /api/workspace/session", "POST /api/workspace/session", "GET /api/workspace/session",
                    "GET /api/workspace/session", "POST /api/workspace/session", "GET /api/workspace/session",
                    "POST /api/workspace/drafts", "GET /api/workspace/drafts/" + original.id,
                    "POST /api/workspace/drafts", "POST /api/workspace/drafts",
                    "GET /api/workspace/drafts/" + original.id,
                    "DELETE /api/workspace/session", "DELETE /api/workspace/session"]
    for _ in 0..<20 where audit.snapshot().count < expected.count {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(audit.snapshot() == expected)
}
#endif

#if FLAREMAIL_LOOPBACK_TRIAGE_TEST && !FLAREMAIL_SELF_HOSTED
@Test(.enabled(if: ProcessInfo.processInfo.environment["FLAREMAIL_TRIAGE_WORKER_ORIGIN"] != nil),
      .timeLimit(.minutes(1)))
func actualWorkerExplicitReadAndUnreadUseOwnedInboxRows() async throws {
    let environment = ProcessInfo.processInfo.environment
    let originText = try #require(environment["FLAREMAIL_TRIAGE_WORKER_ORIGIN"])
    let configured = try SelfHostedOrigin(originText)
    let origin = configured.url
    try #require(origin.host == "127.0.0.1")
    let certPath = try #require(environment["FLAREMAIL_TRIAGE_WORKER_CERT"])
    let bytes = try Data(contentsOf: URL(fileURLWithPath: certPath))
    let cert = try #require(SecCertificateCreateWithData(nil, bytes as CFData))
    let audit = LoopbackRequestAudit()
    let session = try PREPasswordSession.loopbackFixture(origin: origin,
        delegate: TestAnchoredLoopback(cert, host: "127.0.0.1", audit: audit))
    try await session.signIn(username: "flower", password: "FlareMail-E2E-password-2026!")
    let client = try await ReadOnlyClient.connectedTriageFixture(origin: origin, session: session)
    let secondClient = try await ReadOnlyClient.connectedTriageFixture(origin: origin, session: session)
    let subject = "E2E HTML Safety"
    let target = "email:e2e-html-inbox-message"
    let firstPage = try await client.mailbox(.inbox, query: subject)
    let row = try #require(firstPage.messages.first { $0.id == target })
    #expect(!row.read)
    await #expect(throws: ReadOnlyClient.TriageFailure.unsupported) {
        try await secondClient.setReadExplicitly(true, for: row)
    }
    try await client.setReadExplicitly(true, for: row)
    let secondPage = try await client.mailbox(.inbox, query: subject)
    let readRow = try #require(secondPage.messages.first { $0.id == target })
    #expect(readRow.read)
    try await client.setReadExplicitly(false, for: readRow)
    let finalPage = try await client.mailbox(.inbox, query: subject)
    #expect(finalPage.messages.first { $0.id == target }?.read == false)
    try await session.signOut()
    await #expect(throws: ReadOnlyClient.TriageFailure.denied) {
        try await client.setReadExplicitly(true, for: row)
    }
    let expected = ["GET /api/workspace/session", "POST /api/workspace/session", "GET /api/workspace/session",
                    "GET /api/workspace/mailbox", "POST /api/workspace/mailbox/mutate",
                    "GET /api/workspace/mailbox", "POST /api/workspace/mailbox/mutate",
                    "GET /api/workspace/mailbox", "DELETE /api/workspace/session"]
    for _ in 0..<20 where audit.snapshot().count < expected.count {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(audit.snapshot() == expected)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["FLAREMAIL_STAR_WORKER_ORIGIN"] != nil),
      .timeLimit(.minutes(1)))
func actualWorkerExplicitStarUnstarArchiveUseOwnedInboxRows() async throws {
    let environment = ProcessInfo.processInfo.environment
    let origin = try SelfHostedOrigin(try #require(environment["FLAREMAIL_STAR_WORKER_ORIGIN"])).url
    try #require(origin.host == "127.0.0.1")
    let certificatePath = try #require(environment["FLAREMAIL_STAR_WORKER_CERT"])
    let bytes = try Data(contentsOf: URL(fileURLWithPath: certificatePath))
    let cert = try #require(SecCertificateCreateWithData(nil, bytes as CFData))
    let audit = LoopbackRequestAudit()
    let session = try PREPasswordSession.loopbackFixture(
        origin: origin, delegate: TestAnchoredLoopback(cert, host: "127.0.0.1", audit: audit))
    try await session.signIn(username: "flower", password: "FlareMail-E2E-password-2026!")
    let client = try await ReadOnlyClient.connectedTriageFixture(origin: origin, session: session)
    let otherClient = try await ReadOnlyClient.connectedTriageFixture(origin: origin, session: session)
    let subject = "E2E HTML Safety"
    let target = "email:e2e-html-inbox-message"
    let first = try await client.mailbox(.inbox, query: subject)
    let row = try #require(first.messages.first { $0.id == target && !$0.read })
    await #expect(throws: ReadOnlyClient.TriageFailure.unsupported) {
        try await otherClient.triageExplicitly(.archive, for: row)
    }
    try await client.triageExplicitly(.star, for: row)
    let starred = try await client.mailbox(.inbox, query: subject, filter: .starred)
    let starredRow = try #require(starred.messages.first { $0.id == target && !$0.read })
    try await client.triageExplicitly(.unstar, for: starredRow)
    let unstarred = try await client.mailbox(.inbox, query: subject, filter: .starred)
    #expect(unstarred.messages.isEmpty)
    let inbox = try await client.mailbox(.inbox, query: subject)
    try await client.triageExplicitly(.archive, for: try #require(inbox.messages.first { $0.id == target }))
    let after = try await client.mailbox(.inbox)
    #expect(after.messages.allSatisfy { $0.id != target })
    let archive = try await client.mailbox(.archive, query: subject)
    let archivedRow = try #require(archive.messages.first { $0.id == target && !$0.read })
    await #expect(throws: ReadOnlyClient.TriageFailure.unsupported) {
        try await client.triageExplicitly(.star, for: archivedRow)
    }
    await #expect(throws: ReadOnlyClient.TriageFailure.rejected) {
        try await client.triageExplicitly(.star, for: row)
    }
    await #expect(throws: ReadOnlyClient.TriageFailure.unsupported) {
        try await otherClient.triageExplicitly(.unarchive, for: archivedRow)
    }
    await #expect(throws: ReadOnlyClient.TriageFailure.unsupported) {
        try await client.triageExplicitly(.unarchive, for: row)
    }
    let otherTarget = "email:e2e-deep-inbound-message"
    let otherInbox = try await client.mailbox(.inbox, query: "subject:Deep")
    let other = try #require(otherInbox.messages.first { $0.id == otherTarget })
    try await client.triageExplicitly(.archive, for: other)
    let beforeRestore = try await client.mailbox(.archive)
    let beforeOther = try #require(beforeRestore.messages.first { $0.id == otherTarget })
    try await client.triageExplicitly(.unarchive, for: archivedRow)
    let afterRestore = try await client.mailbox(.archive)
    let afterOther = try #require(afterRestore.messages.first { $0.id == otherTarget })
    #expect(afterRestore.messages.map(\.id) == beforeRestore.messages.filter { $0.id != target }.map(\.id))
    #expect(afterOther.read == beforeOther.read && afterOther.starred == beforeOther.starred)
    let restored = try await client.mailbox(.inbox, query: subject)
    let restoredRow = try #require(restored.messages.first { $0.id == target })
    #expect(restoredRow.read == archivedRow.read && restoredRow.starred == archivedRow.starred)
    await #expect(throws: ReadOnlyClient.TriageFailure.rejected) {
        try await client.triageExplicitly(.unarchive, for: archivedRow)
    }
    try await session.signOut()
    await #expect(throws: ReadOnlyClient.TriageFailure.denied) {
        try await client.triageExplicitly(.star, for: row)
    }
    let post = "POST /api/workspace/mailbox/mutate", get = "GET /api/workspace/mailbox"
    let expected = ["GET /api/workspace/session", "POST /api/workspace/session", "GET /api/workspace/session",
                    get, post, get, post, get, get, post, get, get, post,
                    get, post, get, post, get, get, post, "DELETE /api/workspace/session"]
    for _ in 0..<20 where audit.snapshot().count < expected.count {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(audit.snapshot() == expected)
}
#endif

#if FLAREMAIL_LOOPBACK_DELIVERY_TEST && !FLAREMAIL_SELF_HOSTED
@Test(.enabled(if: ProcessInfo.processInfo.environment["FLAREMAIL_SEND_WORKER_ORIGIN"] != nil),
      .timeLimit(.minutes(1)))
func actualWorkerFakeComposeYieldsOneReceiptForExplicitReplay() async throws {
    let environment = ProcessInfo.processInfo.environment
    let originText = try #require(environment["FLAREMAIL_SEND_WORKER_ORIGIN"])
    let origin = try SelfHostedOrigin(originText).url
    try #require(origin.host == "127.0.0.1")
    let path = try #require(environment["FLAREMAIL_SEND_WORKER_CERT"])
    let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
    let cert = try #require(SecCertificateCreateWithData(nil, bytes as CFData))
    let audit = LoopbackRequestAudit()
    let session = try PREPasswordSession.loopbackFixture(origin: origin,
        delegate: TestAnchoredLoopback(cert, host: "127.0.0.1", audit: audit))
    try await session.signIn(username: "flower", password: "FlareMail-E2E-password-2026!")
    await #expect(throws: PREPasswordSession.FakeDeliveryFailure.invalidSelection) {
        try await session.submitSyntheticComposeExplicitly(replaySameSubmission: true)
    }
    let first = try await session.submitSyntheticComposeExplicitly()
    await #expect(throws: PREPasswordSession.FakeDeliveryFailure.invalidSelection) {
        try await session.submitSyntheticComposeExplicitly()
    }
    let same = try await session.submitSyntheticComposeExplicitly(replaySameSubmission: true)
    #expect(same == first)
    try await session.signOut()
    await #expect(throws: PREPasswordSession.FakeDeliveryFailure.unavailable) {
        try await session.submitSyntheticComposeExplicitly(replaySameSubmission: true)
    }
    let expected = ["GET /api/workspace/session", "POST /api/workspace/session", "GET /api/workspace/session",
        "GET /__native_fake_delivery/test", "POST /api/send",
        "GET /__native_fake_delivery/test", "POST /api/send", "DELETE /api/workspace/session"]
    for _ in 0..<20 where audit.snapshot().count < expected.count {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(audit.snapshot() == expected)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["FLAREMAIL_REPLY_WORKER_ORIGIN"] != nil),
      .timeLimit(.minutes(1)))
func actualWorkerFakeReplyUsesOwnedEnvelopeAndThread() async throws {
    let environment = ProcessInfo.processInfo.environment
    let originText = try #require(environment["FLAREMAIL_REPLY_WORKER_ORIGIN"])
    let origin = try SelfHostedOrigin(originText).url
    try #require(origin.host == "127.0.0.1")
    let path = try #require(environment["FLAREMAIL_REPLY_WORKER_CERT"])
    let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
    let cert = try #require(SecCertificateCreateWithData(nil, bytes as CFData))
    let audit = LoopbackRequestAudit()
    let session = try PREPasswordSession.loopbackFixture(origin: origin,
        delegate: TestAnchoredLoopback(cert, host: "127.0.0.1", audit: audit))
    try await session.signIn(username: "flower", password: "FlareMail-E2E-password-2026!")
    let reply = try await session.submitSyntheticComposeExplicitly(replyToOwnedFixture: true)
    #expect(reply.data.message.toEmail == "support@flaremail.test")
    #expect(reply.data.message.fromEmail == "e2e-admin@flaremail.test")
    #expect(reply.data.message.inReplyTo == "<e2e-html-inbox-message@flaremail.test>")
    try await session.signOut()
    let expected = ["GET /api/workspace/session", "POST /api/workspace/session", "GET /api/workspace/session",
        "GET /api/workspace/messages/email:e2e-html-inbox-message/detail", "GET /__native_fake_delivery/test",
        "POST /api/send", "DELETE /api/workspace/session"]
    for _ in 0..<20 where audit.snapshot().count < expected.count { try await Task.sleep(for: .milliseconds(10)) }
    #expect(audit.snapshot() == expected)
}
#endif

#if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
@Test(.enabled(if: ProcessInfo.processInfo.environment["FLAREMAIL_INTERNAL_OUTBOUND_ORIGIN"] != nil),
      .timeLimit(.minutes(1))) @MainActor
func actualInternalOutboundUsesExactReviewOnFakeWorker() async throws {
    let environment = ProcessInfo.processInfo.environment
    let originText = try #require(environment["FLAREMAIL_INTERNAL_OUTBOUND_ORIGIN"])
    let origin = try SelfHostedOrigin(originText)
    try #require(origin.url.host == "127.0.0.1")
    let path = try #require(environment["FLAREMAIL_INTERNAL_OUTBOUND_CERT"])
    let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
    let cert = try #require(SecCertificateCreateWithData(nil, bytes as CFData))
    let audit = LoopbackRequestAudit()
    let session = try PREPasswordSession.loopbackFixture(origin: origin.url,
        delegate: TestAnchoredLoopback(cert, host: "127.0.0.1", audit: audit))
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let ledger = InternalOutboundLedger(directory: directory)
    await session.useOutboundLedgerForTests(ledger)
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "flower", password: "FlareMail-E2E-password-2026!")
    try #require(model.reader != nil)
    await #expect(throws: CancellationError.self) { try await model.senderChoices() }
    model.setMailboxEditsEnabled(true)
    let senders = try await model.senderChoices()
    let sender = try #require(senders.first { $0.email == "e2e-admin@flaremail.test" })
    let plan = try await model.prepareOutboundReview(sender: sender, to: "recipient@flaremail.test",
        subject: "Synthetic native fake delivery", body: "Disposable plain-text fake-delivery fixture.", reply: nil)
    #expect(!audit.snapshot().contains("POST /api/send"))
    #expect(plan.origin == origin.url && plan.from == sender.email && plan.to == "recipient@flaremail.test")
    #expect(await model.submitOutboundReview(plan) == .accepted)
    #expect(await model.submitOutboundReview(plan) == .rejected)
    let subject = "E2E HTML Safety"
    await model.search(subject, in: .inbox)
    let reader = try #require(model.reader)
    let row = try #require(reader.page?.messages.first { $0.id == "email:e2e-html-inbox-message" })
    let reply = try await model.replyPlan(rowID: row.id, query: subject, filter: .all,
                                         pageToken: reader.fixtureTriagePageToken)
    #expect(reply.recipient == "support@flaremail.test" && reply.senderID == sender.id)
    let final = try await model.prepareOutboundReview(sender: sender, to: reply.recipient,
        subject: reply.subject, body: "Disposable synthetic reply.", reply: reply)
    #expect(audit.snapshot().filter { $0 == "POST /api/send" }.count == 1)
    #expect(await model.submitOutboundReview(final) == .accepted)
    await model.signOut()
    #expect(await model.submitOutboundReview(final) == .retired)
    let methods = audit.snapshot().filter { !$0.hasPrefix("GET ") }
    #expect(try !ledger.isPending(origin: origin.url))
    #expect(methods == ["POST /api/workspace/session", "POST /api/send", "POST /api/send",
                        "DELETE /api/workspace/session"])
}
#endif


#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && !FLAREMAIL_DRAFT_SIMULATION
@Test(.enabled(if: ProcessInfo.processInfo.environment["FLAREMAIL_FAILED_RECOVERY_LOOPBACK"] == "1"),.timeLimit(.minutes(1)))
func loopbackFailedRecoveryActualBoundedTransport() async throws {
    let env = ProcessInfo.processInfo.environment
    let origin = try SelfHostedOrigin(try #require(env["FLAREMAIL_LOOPBACK_TEST_ORIGIN"]))
    try #require(origin.url.host == "localhost" && origin.url.port != nil)
    let certificatePath = try #require(env["FLAREMAIL_LOOPBACK_TEST_CERT"])
    let bytes = try Data(contentsOf:URL(fileURLWithPath:certificatePath))
    let cert = try #require(SecCertificateCreateWithData(nil,bytes as CFData))
    let session = try PREPasswordSession.loopbackFixture(origin:origin.url,delegate:TestAnchoredLoopback(cert))
    try await session.signIn(username:"fixture",password:"synthetic-only")
    let epoch = try await session.failedFileRecoverySessionEpoch()
    #expect(try await session.failedFileRecoverySchema(owner:"fixture",sessionEpoch:epoch) == 56)
    func selection(_ id: String,kind: String = "draft",folder: String = "drafts") async throws -> PREPasswordSession.Reply {
        let data = try JSONSerialization.data(withJSONObject:["ownerUserId":"fixture","target":
            ["entityKind":kind,"folder":folder,"id":id,"addressId":"addr","domainId":"domain"]])
        return try await session.compose(.selection(data))
    }
    let valid = try await selection("conflict")
    #expect(valid.status == 409 && FailedDraftFileRecovery.compositionConflict(valid))
    for id in ["malformed","oversize","wrong-cache"] {
        let reply = try await selection(id)
        #expect(reply.status == 409 && reply.body.isEmpty)
    }
    let otherStatus = try await selection("unavailable")
    #expect(otherStatus.status == 503 && otherStatus.body.isEmpty)
    let redirect = try await selection("redirect")
    #expect(redirect.status == 302 && redirect.body.isEmpty)
    let sent = try await selection("conflict",kind:"message",folder:"sent")
    #expect(sent.status == 409 && sent.body.isEmpty)
    let detail = try await session.readServerDrafts(.active(id:"detail"))
    #expect(try checkedWireObject(detail)["ok"] as? Bool == true)
    for id in ["detail-large","detail-error","detail-cache"] {
        await #expect(throws:(any Error).self) { try await session.readServerDrafts(.active(id:id)) }
    }
    try await session.signOut()
    // The dedicated anchor is for localhost only. Even another local
    // address that reaches the same server is a different TLS host.
    var wrongHost = URLComponents(url:origin.url,resolvingAgainstBaseURL:false)!
    wrongHost.host = "127.0.0.1"
    let rejected = try PREPasswordSession.loopbackFixture(origin:try #require(wrongHost.url),
        delegate:TestAnchoredLoopback(cert))
    await #expect(throws:(any Error).self) { try await rejected.signIn(username:"fixture",password:"synthetic-only") }
}
#endif

private final class LoopbackRequestAudit: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [String] = []

    func append(method: String, path: String) { lock.withLock { requests.append(method + " " + path) } }
    func snapshot() -> [String] { lock.withLock { requests } }
}
/// Used only by the explicit, Debug TLS test. The certificate applies to
/// the URLSession challenge only; no keychain trust setting is altered.
private final class TestAnchoredLoopback: NoRedirects, @unchecked Sendable {
    private let certificate: SecCertificate
    private let host: String
    private let audit: LoopbackRequestAudit?

    init(_ certificate: SecCertificate, host: String = "localhost", audit: LoopbackRequestAudit? = nil) {
        self.certificate = certificate
        self.host = host
        self.audit = audit
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        for transaction in metrics.transactionMetrics {
            if let method = transaction.request.httpMethod, let url = transaction.request.url {
                audit?.append(method: method, path: url.path)
            }
        }
    }

    // AsyncBytes can deliver a task-scoped challenge. Apply the exact
    // existing localhost-only anchored validation; never default-accept
    // a wrong certificate/host or change the user's trust settings.
    func urlSession(
        _ session: URLSession,task: URLSessionTask,didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        urlSession(session,didReceive:challenge,completionHandler:completionHandler)
    }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host == host, let trust = space.serverTrust,
              SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString)) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [certificate] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil)
        else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }


}
#endif
