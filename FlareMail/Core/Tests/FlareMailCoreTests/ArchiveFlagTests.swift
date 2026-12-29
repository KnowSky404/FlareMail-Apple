#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor ArchiveFlagServer {
    private let stamp = "2026-10-10T10:10:10.000Z"
    private let mode: String
    private var active = false
    private var read = false
    private var starred = false
    private(set) var actions: [String] = []
    private(set) var pages: [String] = []
    private var hold: CheckedContinuation<Void, Never>?
    var waiting: Bool { hold != nil }
    func resume() { hold?.resume(); hold = nil }
    init(_ mode: String) { self.mode = mode }

    func send(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "archive.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { active = true }
            if request.httpMethod == "DELETE" { active = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(active),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        guard active else { return .init(status: 401, body: Data()) }
        if url.path == "/api/workspace/mailbox/metrics" {
            let result = BundledReadDemo.navigationMetrics(inbox: 7, unread: 3)
            return .init(status: result.status, body: result.data)
        }
        if url.path == "/api/workspace/mailbox" {
            let archive = url.query?.hasPrefix("folder=archive") == true
            let folder = archive ? "archive" : "inbox"
            if archive { pages.append(url.query!) }
            var row: [String: Any] = [
                "id": "email:arch", "source": "inbound", "folder": "inbox",
                "fromName": "A", "fromEmail": "a@example.test", "toEmail": "b@example.test",
                "subject": "Travel", "preview": "Notice", "sentAt": "2026-10-05T01:01:01.000Z",
                "read": read, "starred": starred, "archivedAt": stamp
            ]
            if mode == "invalid" { row["archivedAt"] = "not-a-date" }
            if mode == "missing" { row.removeValue(forKey: "archivedAt") }
            if mode == "foreign" { row["source"] = "workspace" }
            if mode == "stale" { row["starred"] = false }
            let removed = mode == "gone" && !actions.isEmpty
            let rows = archive && !removed ? [row] : []
            return .init(status: 200, body: try JSONSerialization.data(withJSONObject: [
                "ok": true, "data": ["page": ["folder": folder, "messages": rows, "nextCursor": NSNull(), "hasMore": false]]
            ]))
        }
        try #require(url.path == "/api/workspace/mailbox/mutate" && url.query == nil)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Origin") == "https://archive.synthetic.example")
        let body = try #require(request.httpBody)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let scope = try #require(payload["scope"] as? [String: Any])
        let action = try #require(payload["action"] as? String)
        #expect(Set(payload.keys) == ["action", "ids", "scope"])
        #expect(payload["ids"] as? [String] == ["email:arch"])
        #expect(Set(scope.keys) == ["section", "threadScope", "identityFilter"])
        #expect(scope["threadScope"] as? String == "selected" && scope["section"] as? String == "archive")
        #expect(scope["identityFilter"] is NSNull)
        actions.append(action)
        if mode == "late" || mode == "expired" { await withCheckedContinuation { hold = $0 } }
        if mode == "expired" { return .init(status: 401, body: Data()) }
        if mode == "timeout" { throw URLError(.timedOut) }
        switch action {
        case "star", "unstar": starred = action == "star"
        case "read", "unread": read = action == "read"
        default: Issue.record("Unexpected archive operation")
        }
        var summary: [String: Any] = ["id": "email:arch", "source": "inbound", "folder": "inbox",
                                     "read": read, "starred": starred, "archivedAt": stamp]
        if mode == "sibling" { summary["read"] = !read }
        if mode == "target" { summary["starred"] = !starred }
        if mode == "moved" { summary["archivedAt"] = NSNull() }
        if mode == "rearchived" { summary["archivedAt"] = "2026-10-11T00:00:00Z" }
        if mode == "id" { summary["id"] = "email:another" }
        var result: [String: Any] = ["scope": scope, "summaries": [summary], "movement": [],
                                     "metricsScope": ["identityFilter": NSNull()]]
        if mode == "section" { result["scope"] = ["section": "inbox", "threadScope": "selected", "identityFilter": NSNull()] }
        if mode == "absent" { result.removeValue(forKey: "scope") }
        if mode == "metrics" { result["metricsScope"] = ["identityFilter": ["kind": "domain", "id": "other"]] }
        if mode == "movement" { result["movement"] = [["id": "email:arch", "from": "archive", "to": "inbox"]] }
        if mode == "extra" { result["summaries"] = [summary, summary] }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["result": result]]))
    }
}

@MainActor private func archivedFixture(_ mode: String) async throws -> (SelfHostedInbox, ArchiveFlagServer, OfflineReadPresentation) {
    let server = ArchiveFlagServer(mode)
    let origin = try SelfHostedOrigin("https://archive.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await server.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic")
    await model.show(.archive)
    return (model, server, try #require(model.reader))
}

@Test @MainActor func swipeArchiveActionsUseExistingFlagAndRefreshConstraints() async throws {
    let (model, server, reader) = try await archivedFixture("ok")
    func choose(_ choice: MailSwipeAction, token: UUID? = nil) -> ReadOnlyClient.TriageAction? {
        model.mailboxSwipeTriage(choice, rowID: "email:arch", query: "", filter: .all,
                                pageToken: token ?? reader.fixtureTriagePageToken,
                                consentToken: model.mailboxSwipeConsentToken)
    }
    #expect(choose(.restoreInbox) == nil)
    model.setMailboxEditsEnabled(true)
    #expect(choose(.restoreInbox) == .unarchive)
    #expect(choose(.markRead) == .read)
    #expect(choose(.markUnread) == nil)
    #expect(choose(.star) == .star)
    #expect(choose(.unstar) == nil)
    #expect(choose(.archive) == nil)
    #expect(choose(.replyAll) == nil)
    #expect(choose(.forward) == nil)
    let previous = reader.fixtureTriagePageToken
    await model.changeArchiveFlag(.read, rowID: "email:arch", query: "", filter: .all, pageToken: previous)
    #expect(choose(.markRead) == nil)
    #expect(choose(.markUnread) == .unread)
    #expect(choose(.restoreInbox, token: previous) == nil)
    #expect(await server.actions == ["read"])
}

@Test @MainActor func archiveFlagsUseCurrentSelectionAndAuthoritativeReload() async throws {
    let (model, server, reader) = try await archivedFixture("ok")
    let first = reader.fixtureTriagePageToken
    await model.changeArchiveFlag(.star, rowID: "email:arch", query: "", filter: .all, pageToken: first)
    model.setMailboxEditsEnabled(true)
    await model.search("Travel", in: .archive)
    await model.changeArchiveFlag(.star, rowID: "email:arch", query: "Travel", filter: .all, pageToken: first)
    for action in [ReadOnlyClient.TriageAction.archive, .unarchive, .unstar, .unread] {
        await model.changeArchiveFlag(action, rowID: "email:arch", query: "Travel", filter: .all, pageToken: reader.fixtureTriagePageToken)
    }
    #expect(await server.actions.isEmpty)
    for action in [ReadOnlyClient.TriageAction.star, .read, .unstar, .unread] {
        let current = reader.fixtureTriagePageToken
        await model.changeArchiveFlag(action, rowID: "email:arch", query: "Travel", filter: .all, pageToken: current)
        #expect(model.fixtureTriageStatus == .confirmed && model.inboxUnreadCount == 3)
        #expect(reader.fixtureTriagePageToken != current)
        #expect(await server.pages.last == "folder=archive&q=Travel")
    }
    #expect(await server.actions == ["star", "read", "unstar", "unread"])
    #expect(model.folder == .archive && model.activeSearch == "Travel")
}

@Test @MainActor func archiveFlagsFailClosedAndBlockReplay() async throws {
    for mode in ["invalid", "missing", "foreign", "timeout", "sibling", "target", "moved", "rearchived",
                 "id", "section", "absent", "metrics", "movement", "extra", "stale", "gone"] {
        let (model, server, reader) = try await archivedFixture(mode)
        model.setMailboxEditsEnabled(true)
        await model.changeArchiveFlag(.star, rowID: "email:arch", query: "", filter: .all, pageToken: reader.fixtureTriagePageToken)
        if ["invalid", "missing", "foreign"].contains(mode) {
            #expect(await server.actions.isEmpty)
            continue
        }
        #expect(model.fixtureTriageStatus == .unconfirmed)
        #expect(model.archiveRestoreNeedsRefresh(rowID: "email:arch"))
        let token = reader.fixtureTriagePageToken
        await model.changeArchiveFlag(.star, rowID: "email:arch", query: "", filter: .all, pageToken: token)
        await model.restoreArchivedMessage(rowID: "email:arch", query: "", filter: .all, pageToken: token)
        #expect(await server.actions == ["star"])
        await model.refreshAfterUnconfirmedRestore(rowID: "email:arch", query: "", filter: .all, pageToken: token)
        #expect(!model.archiveRestoreNeedsRefresh(rowID: "email:arch"))
        #expect(await server.actions == ["star"])
    }
}

@Test @MainActor func archiveFlagsIgnoreSupersededRepliesAndRetireOn401() async throws {
    for mode in ["late", "expired"] {
        let (model, server, reader) = try await archivedFixture(mode)
        model.setMailboxEditsEnabled(true)
        let token = reader.fixtureTriagePageToken
        let task = Task { await model.changeArchiveFlag(.star, rowID: "email:arch", query: "", filter: .all, pageToken: token) }
        for _ in 0..<1000 {
            if await server.waiting { break }
            await Task.yield()
        }
        try #require(await server.waiting)
        await model.changeArchiveFlag(.read, rowID: "email:arch", query: "", filter: .all, pageToken: token)
        await model.show(.inbox)
        if mode == "expired" { task.cancel() }
        await server.resume()
        await task.value
        #expect(await server.actions == ["star"])
        if mode == "expired" { #expect(model.reader == nil && model.inboxUnreadCount == nil) }
        else { #expect(model.folder == .inbox && model.fixtureTriageStatus == .idle) }
    }
}
#endif
