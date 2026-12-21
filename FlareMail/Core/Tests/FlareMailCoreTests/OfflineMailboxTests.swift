import Foundation
import Testing
import FlareMailCore

@Test @MainActor func demoSwitchesBetweenDistinctFoldersIncludingSent() async {
    let mailbox = OfflineMailbox()
    await mailbox.load(.inbox)
    guard case .messages(let inbox) = mailbox.state else { Issue.record("Inbox is expected"); return }
    await mailbox.load(.archive)
    guard case .messages(let archive) = mailbox.state else { Issue.record("Archive is expected"); return }
    #expect(Set(inbox.map(\.id)).isDisjoint(with: Set(archive.map(\.id))))
    await mailbox.load(.sent)
    guard case .messages(let sent) = mailbox.state else { Issue.record("Sent is expected"); return }
    let prior = Set((inbox + archive).map(\.id))
    #expect(prior.isDisjoint(with: Set(sent.map(\.id))))
    #expect(sent.first?.senderAddress == "reader@demo.example")
    #expect(sent.first?.recipientAddress == "desk@juniper.example")
    #expect(sent.first?.body.contains("Sunday") == true)
}

@Test @MainActor func searchMatchesPlainTextTermsInTheSelectedFolder() async {
    let mailbox = OfflineMailbox()
    // Sender name, sender address, subject, and a preview term across whitespace.
    let query = "  MAYA  copperleaf.example\tNOTES\nseed trays  "
    await mailbox.load(.inbox, query: query)
    guard case .messages(let inbox) = mailbox.state else { Issue.record("Search should match Inbox"); return }
    #expect(inbox.map(\.id) == ["garden-notes"])

    await mailbox.load(.archive, query: query)
    guard case .empty = mailbox.state else { Issue.record("Inbox matches should stay in Inbox"); return }
    await mailbox.load(.archive, query: "northbank brushes")
    guard case .messages(let archive) = mailbox.state else { Issue.record("Search should match Archive"); return }
    #expect(archive.map(\.id) == ["studio-hours"])

    await mailbox.load(.sent, query: "northbank brushes")
    guard case .empty = mailbox.state else { Issue.record("Sent should have no matches"); return }
}

@Test @MainActor func searchOmitsRecipientsAndTextBeyondTheDisplayedSnippet() async {
    let message = Message(
        id: "sample", senderName: "示例发件人", senderAddress: "sender@demo.example",
        recipientAddress: "reader@demo.example", subject: "Sample subject",
        body: "简体中文 " + String(repeating: "filler ", count: 30) + "body-only", receivedAt: Date()
    )
    let mailbox = OfflineMailbox { _ in [message] }
    await mailbox.load(.inbox, query: "示例 中文")
    guard case .messages(let results) = mailbox.state else { Issue.record("Unicode search should match"); return }
    #expect(results.map(\.id) == [message.id])

    for query in ["中文 absent", "reader@demo.example", "body-only", "from:sender"] {
        await mailbox.load(.inbox, query: query)
        guard case .empty = mailbox.state else { Issue.record("Unexpected match for \(query)"); return }
    }
}

@Test @MainActor func clearingSearchRestoresNewestFirstFolderContents() async {
    let mailbox = OfflineMailbox()
    await mailbox.load(.inbox, query: "example")
    guard case .messages(let matches) = mailbox.state else { Issue.record("Expected matching messages"); return }
    #expect(matches.map(\.id) == ["garden-notes", "library-hold"])
    await mailbox.load(.inbox, query: "missing")
    guard case .empty = mailbox.state else { Issue.record("Expected no matches"); return }

    for query in ["", " \t\n "] {
        await mailbox.load(.inbox, query: query)
        guard case .messages(let restored) = mailbox.state else { Issue.record("Expected unfiltered messages"); return }
        #expect(restored.map(\.id) == matches.map(\.id))
    }
}

private actor RetryFixture {
    var attempts = 0
    enum FixtureError: Error { case unavailable }
    func load(_ folder: DemoFolder) throws -> [Message] {
        attempts += 1
        if attempts == 1 { throw FixtureError.unavailable }
        return DemoFolder.sampleMessages(in: folder)
    }
}

@Test @MainActor func failureCanBeRetried() async {
    let fixture = RetryFixture()
    let mailbox = OfflineMailbox { try await fixture.load($0) }
    await mailbox.load(.inbox, query: "juniper")
    guard case .failed = mailbox.state else { Issue.record("Failure is expected"); return }
    await mailbox.load(.inbox, query: "juniper")
    guard case .messages(let results) = mailbox.state else { Issue.record("Retry should recover"); return }
    #expect(mailbox.query == "juniper")
    #expect(results.map(\.id) == ["library-hold"])
}

private actor SlowFixture {
    private var inbox: CheckedContinuation<[Message], Never>?
    private var waiter: CheckedContinuation<Void, Never>?
    private var delayedInbox = false
    func load(_ folder: DemoFolder) async -> [Message] {
        guard folder == .inbox, !delayedInbox else { return DemoFolder.sampleMessages(in: folder) }
        delayedInbox = true
        return await withCheckedContinuation { continuation in
            inbox = continuation
            waiter?.resume()
            waiter = nil
        }
    }
    func waitForInbox() async {
        if inbox != nil { return }
        await withCheckedContinuation { waiter = $0 }
    }
    func releaseInbox() {
        inbox?.resume(returning: DemoFolder.sampleMessages(in: .inbox))
        inbox = nil
    }
}

@Test @MainActor func lateResponseCannotReplaceNewerSearchInTheSameFolder() async {
    let fixture = SlowFixture()
    let mailbox = OfflineMailbox { await fixture.load($0) }
    let earlier = Task { await mailbox.load(.inbox, query: "garden") }
    await fixture.waitForInbox()
    await mailbox.load(.inbox, query: "library")
    await fixture.releaseInbox()
    await earlier.value

    #expect(mailbox.query == "library")
    guard case .messages(let results) = mailbox.state else { Issue.record("Expected newer results"); return }
    #expect(results.map(\.id) == ["library-hold"])
}

@Test @MainActor func lateResponseCannotReplaceTheSelectedFolder() async {
    let fixture = SlowFixture()
    let mailbox = OfflineMailbox { await fixture.load($0) }
    let earlier = Task { await mailbox.load(.inbox) }
    await fixture.waitForInbox()
    guard case .loading = mailbox.state else {
        await fixture.releaseInbox()
        Issue.record("Loading state is expected")
        return
    }
    await mailbox.load(.sent)
    await fixture.releaseInbox()
    await earlier.value
    guard case .messages(let sent) = mailbox.state else { Issue.record("Expected Sent"); return }
    #expect(sent.map(\.id) == ["sent-library-thanks"])
    #expect(mailbox.folder == .sent)
}


@Test @MainActor func sentSearchMatchesRecipientAndDoesNotMatchTheLocalSender() async {
    let mailbox = OfflineMailbox()
    await mailbox.load(.sent, query: "juniper book")
    guard case .messages(let sent) = mailbox.state else { Issue.record("Expected recipient match"); return }
    #expect(sent.map(\.id) == ["sent-library-thanks"])
    await mailbox.load(.sent, query: "reader@demo.example")
    guard case .empty = mailbox.state else { Issue.record("Local sender must not be a Sent counterpart"); return }
}

@Test @MainActor func offlineSearchToleratesAccentsAndFullWidthLatinTextOnlyWithinScope() async {
    let accented = Message(
        id: "accented", senderName: "Renée", senderAddress: "renee@demo.example",
        recipientAddress: "reader@demo.example", subject: "Café ABC",
        body: "A synthetic sample.", receivedAt: Date(timeIntervalSince1970: 0)
    )
    let mailbox = OfflineMailbox { folder in folder == .archive ? [accented] : [] }
    await mailbox.load(.archive, query: "RENEE cafe ＡＢＣ")
    guard case .messages(let results) = mailbox.state else { Issue.record("Expected tolerant match"); return }
    #expect(results.map(\.id) == ["accented"])
    await mailbox.load(.inbox, query: "RENEE cafe ＡＢＣ")
    guard case .empty = mailbox.state else { Issue.record("Search must remain folder-scoped"); return }
}

@Test @MainActor func unreadFiltersInboxAndArchiveWithoutHidingSentRows() async {
    let mailbox = OfflineMailbox()
    await mailbox.load(.inbox, query: "example", filter: .unread)
    guard case .messages(let matches) = mailbox.state else { Issue.record("Expected unread messages"); return }
    #expect(matches.map(\.id) == ["garden-notes"])
    await mailbox.load(.inbox, query: "library", filter: .unread)
    guard case .empty = mailbox.state else { Issue.record("Search must combine with the filter"); return }
    await mailbox.load(.inbox, query: "library", filter: .all)
    guard case .messages(let read) = mailbox.state else { Issue.record("Clearing filter must retain search"); return }
    #expect(read.map(\.id) == ["library-hold"])
    await mailbox.load(.archive, filter: .unread)
    guard case .empty = mailbox.state else { Issue.record("Read archive rows must stay hidden"); return }
    await mailbox.load(.sent, filter: .unread)
    guard case .messages(let sent) = mailbox.state else { Issue.record("Sent must not use unread filtering"); return }
    #expect(sent.map(\.id) == ["sent-library-thanks"])
    #expect(mailbox.filter == .all)
}

@Test @MainActor func lateUnfilteredResultCannotOverwriteAnUnreadRequest() async {
    let fixture = SlowFixture()
    let mailbox = OfflineMailbox { await fixture.load($0) }
    let original = Task { await mailbox.load(.inbox) }
    await fixture.waitForInbox()
    await mailbox.load(.inbox, filter: .unread)
    await fixture.releaseInbox()
    await original.value
    #expect(mailbox.filter == .unread)
    guard case .messages(let results) = mailbox.state else { Issue.record("Expected newest filter"); return }
    #expect(results.map(\.id) == ["garden-notes"])
}

@Test @MainActor func openingAnUnreadFixturePreservesReaderSnapshotAndOnlyChangesThisSession() async {
    let mailbox = OfflineMailbox()
    await mailbox.load(.inbox, filter: .unread)
    let opened = mailbox.open(id: "garden-notes", in: .inbox)
    #expect(opened?.isRead == true)
    #expect(opened?.body.contains("greenhouse") == true)
    guard case .empty = mailbox.state else { Issue.record("Opened row must leave Unread"); return }

    await mailbox.load(.inbox, query: "garden")
    guard case .messages(let visible) = mailbox.state else { Issue.record("Expected read row"); return }
    #expect(visible.first?.id == opened?.id)
    #expect(visible.first?.isRead == true)

    let fresh = OfflineMailbox()
    await fresh.load(.inbox, filter: .unread)
    guard case .messages(let freshUnread) = fresh.state else { Issue.record("Expected untouched fixtures"); return }
    #expect(freshUnread.map(\.id) == ["garden-notes"])
    #expect(freshUnread.first?.isRead == false)
}

@Test @MainActor func staleSelectionCannotMarkEquivalentIDInAnotherFolder() async {
    let fixture = Message(
        id: "reused", senderName: "Sample", senderAddress: "sender@demo.example",
        recipientAddress: "reader@demo.example", subject: "Fixture", body: "Synthetic text",
        receivedAt: Date(timeIntervalSince1970: 0), isRead: false
    )
    let mailbox = OfflineMailbox { _ in [fixture] }
    await mailbox.load(.inbox, filter: .unread)
    await mailbox.load(.archive, filter: .unread)
    #expect(mailbox.open(id: "reused", in: .inbox) == nil)
    #expect(mailbox.open(id: "reused", in: .archive)?.isRead == true)
    await mailbox.load(.inbox, filter: .unread)
    guard case .messages(let inbox) = mailbox.state else { Issue.record("Expected untouched Inbox"); return }
    #expect(inbox.first?.isRead == false)
}

@Test @MainActor func delayedReloadRetainsTheReadProjection() async {
    let fixture = SlowFixture()
    let mailbox = OfflineMailbox { await fixture.load($0) }
    let earlier = Task { await mailbox.load(.inbox, filter: .unread) }
    await fixture.waitForInbox()
    await mailbox.load(.inbox, filter: .unread)
    #expect(mailbox.open(id: "garden-notes", in: .inbox)?.isRead == true)
    await fixture.releaseInbox()
    await earlier.value
    guard case .empty = mailbox.state else { Issue.record("Old unread result must not restore its row"); return }
    await mailbox.load(.inbox, filter: .unread)
    guard case .empty = mailbox.state else { Issue.record("Later reload must project current read status"); return }
}

@Test @MainActor func sampleIdentityUsesInboundRecipientAndOutboundSender() async {
    let mailbox = OfflineMailbox()
    await mailbox.load(.archive, identity: .domain("STUDIO.EXAMPLE"))
    guard case .messages(let archive) = mailbox.state else { Issue.record("Expected managed recipient domain"); return }
    #expect(archive.map(\.id) == ["studio-hours"])
    await mailbox.load(.archive, identity: .address("hello@northbank.example"))
    guard case .empty = mailbox.state else { Issue.record("Contact is not an inbound identity"); return }

    await mailbox.load(.sent, identity: .address("reader@demo.example"))
    guard case .messages(let sent) = mailbox.state else { Issue.record("Expected managed sender"); return }
    #expect(sent.map(\.id) == ["sent-library-thanks"])
    await mailbox.load(.sent, identity: .domain("juniper.example"))
    guard case .empty = mailbox.state else { Issue.record("Contact is not an outbound identity"); return }

    await mailbox.load(.inbox, query: "garden", filter: .unread, identity: .domain("demo.example"))
    guard case .messages(let scoped) = mailbox.state else { Issue.record("Expected intersected scope"); return }
    #expect(scoped.map(\.id) == ["garden-notes"])
    await mailbox.load(.inbox, query: "garden", filter: .unread, identity: .domain("example"))
    guard case .empty = mailbox.state else { Issue.record("Only exact managed domain matches"); return }
}

@Test @MainActor func aLateIdentityRequestCannotRevealRowsFromTheOldScope() async {
    let fixture = SlowFixture()
    let mailbox = OfflineMailbox { await fixture.load($0) }
    let earlier = Task { await mailbox.load(.inbox, identity: .domain("demo.example")) }
    await fixture.waitForInbox()
    await mailbox.load(.inbox, identity: .domain("studio.example"))
    await fixture.releaseInbox()
    await earlier.value
    #expect(mailbox.identity == .domain("studio.example"))
    guard case .empty = mailbox.state else { Issue.record("Expected no rows in the current identity"); return }
}

@Test @MainActor func staleIdentitySelectionDoesNotOpenOrMarkAStillVisibleMessage() async {
    let mailbox = OfflineMailbox()
    await mailbox.load(.inbox, filter: .unread)
    await mailbox.load(.inbox, filter: .unread, identity: .domain("demo.example"))
    #expect(mailbox.open(id: "garden-notes", in: .inbox, identity: .all) == nil)
    guard case .messages(let unread) = mailbox.state else { Issue.record("Old selection must not mark read"); return }
    #expect(unread.first?.isRead == false)
    #expect(mailbox.open(id: "garden-notes", in: .inbox, identity: .domain("demo.example"))?.isRead == true)
}

@Test @MainActor func allFolderSearchShowsOwnOriginAndRestoresSelectedFolderWhenCleared() async {
    let mailbox = OfflineMailbox()
    await mailbox.load(.sent, query: "example", searchScope: .allFolders)
    guard case .searchHits(let hits) = mailbox.state else { Issue.record("Expected cross-folder matches"); return }
    #expect(Set(hits.map(\.folder)) == Set(DemoFolder.allCases))
    #expect(hits.first?.folder == .sent)
    #expect(hits.first?.message.id == "sent-library-thanks")
    #expect(mailbox.open(id: "garden-notes", in: .archive, searchScope: .allFolders) == nil)

    await mailbox.load(.sent, query: "  \n", searchScope: .allFolders)
    #expect(mailbox.searchScope == .currentFolder)
    guard case .messages(let sent) = mailbox.state else { Issue.record("Expected selected Sent"); return }
    #expect(sent.map(\.id) == ["sent-library-thanks"])
}

@Test @MainActor func globalUnreadSearchRetainsFolderIdentityWhenMessageIDsMatch() async {
    let mailbox = OfflineMailbox { folder in
        [Message(id: "shared", senderName: "Synthetic",
                 senderAddress: "sender@demo.example", recipientAddress: "reader@demo.example",
                 subject: "Sample \(folder)", body: "Test mailbox.", receivedAt: Date(timeIntervalSince1970: 0),
                 isRead: false)]
    }
    await mailbox.load(.sent, query: "sample", filter: .unread,
                       identity: .domain("demo.example"), searchScope: .allFolders)
    guard case .searchHits(let hits) = mailbox.state else { Issue.record("Expected unread results"); return }
    #expect(hits.map(\.folder) == [.inbox, .archive])
    #expect(hits[0].id != hits[1].id)
    #expect(mailbox.open(id: "shared", in: .inbox, identity: .domain("demo.example")) == nil)
    #expect(mailbox.open(id: "shared", in: .inbox, identity: .domain("demo.example"),
                         searchScope: .allFolders)?.isRead == true)
    guard case .searchHits(let updated) = mailbox.state else { Issue.record("Expected archive row"); return }
    #expect(updated.map(\.folder) == [.archive])
    #expect(updated.first?.message.isRead == false)
}

@Test @MainActor func supersededAllFolderSearchDoesNotReplaceNarrowedResults() async {
    let fixture = SlowFixture()
    let mailbox = OfflineMailbox { await fixture.load($0) }
    let older = Task { await mailbox.load(.sent, query: "example", searchScope: .allFolders) }
    await fixture.waitForInbox()
    await mailbox.load(.sent, query: "juniper", searchScope: .currentFolder)
    await fixture.releaseInbox()
    await older.value

    #expect(mailbox.searchScope == .currentFolder)
    guard case .messages(let hit) = mailbox.state else { Issue.record("Expected narrow results"); return }
    #expect(hit.map(\.id) == ["sent-library-thanks"])
}

@Test @MainActor func demoStarsOnlyVisibleSampleRowsAndRetainsTheMarkForThisSession() async throws {
    let mailbox = OfflineMailbox()
    await mailbox.load(.inbox)
    guard case .messages(let rows) = mailbox.state else {
        Issue.record("Expected a sample inbox")
        return
    }
    let row = try #require(rows.first)
    #expect(!mailbox.setStarred(true, id: row.id, in: .sent))
    #expect(mailbox.setStarred(true, id: row.id, in: .inbox))
    #expect(mailbox.isStarred(id: row.id, in: .inbox))
    #expect(!mailbox.isStarred(id: row.id, in: .sent))
    await mailbox.load(.archive)
    #expect(!mailbox.setStarred(false, id: row.id, in: .inbox))
    await mailbox.load(.archive, query: row.subject, searchScope: .allFolders)
    #expect(mailbox.isStarred(id: row.id, in: .inbox))
    #expect(mailbox.setStarred(false, id: row.id, in: .inbox))
    #expect(!mailbox.isStarred(id: row.id, in: .inbox))
    #expect(!OfflineMailbox().isStarred(id: row.id, in: .inbox))
}
