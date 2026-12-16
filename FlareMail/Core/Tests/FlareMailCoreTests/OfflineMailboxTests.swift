import Testing
import FlareMailCore

@Test @MainActor func demoSwitchesBetweenDistinctFoldersAndEmptySent() async {
    let mailbox = OfflineMailbox()
    await mailbox.load(.inbox)
    guard case .messages(let inbox) = mailbox.state else { Issue.record("Inbox is expected"); return }
    await mailbox.load(.archive)
    guard case .messages(let archive) = mailbox.state else { Issue.record("Archive is expected"); return }
    #expect(Set(inbox.map(\.id)).isDisjoint(with: Set(archive.map(\.id))))
    await mailbox.load(.sent)
    guard case .empty = mailbox.state else { Issue.record("Sent is empty in this fixture"); return }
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
    await mailbox.load(.inbox)
    guard case .failed = mailbox.state else { Issue.record("Failure is expected"); return }
    await mailbox.load(.inbox)
    guard case .messages(let results) = mailbox.state else { Issue.record("Retry should recover"); return }
    #expect(!results.isEmpty)
}

private actor SlowFixture {
    private var inbox: CheckedContinuation<[Message], Never>?
    private var waiter: CheckedContinuation<Void, Never>?
    func load(_ folder: DemoFolder) async -> [Message] {
        guard folder == .inbox else { return DemoFolder.sampleMessages(in: folder) }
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
    guard case .empty = mailbox.state else { Issue.record("The late inbox must not replace Sent"); return }
}
