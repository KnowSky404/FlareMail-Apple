#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor InboundLabelServer {
    private let mode: String
    private var active = false
    private var linked = false
    private let trip = ["id": "label-1", "name": "Travel"]
    private let old = ["id": "label-2", "name": "Family"]
    private(set) var writes: [String] = []
    private(set) var catalogs = 0
    private(set) var lastQuery = ""
    private var hold: CheckedContinuation<Void, Never>?
    var waiting: Bool { hold != nil }
    func resume() { hold?.resume(); hold = nil }
    init(_ mode: String) { self.mode = mode }

    func send(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "labels.synthetic.example")
        func ok(_ data: [String: Any]) throws -> PREPasswordSession.Reply {
            .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": data]))
        }
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { active = true }
            if request.httpMethod == "DELETE" { active = false }
            return try ok(["authenticated": active, "authMode": "local", "authConfigured": true])
        }
        guard active else { return .init(status: 401, body: Data()) }
        if url.path == "/api/workspace/mailbox/metrics" {
            let result = BundledReadDemo.navigationMetrics(inbox: 7, unread: 3)
            return .init(status: result.status, body: result.data)
        }
        if url.path == "/api/workspace/mailbox" {
            lastQuery = url.query ?? ""
            let archive = lastQuery.hasPrefix("folder=archive")
            let id = mode == "unsafe" ? "email:../1" : "email:arch"
            var row: [String: Any] = [
                "id": id, "source": "inbound", "folder": "inbox",
                "fromName": "A", "fromEmail": "a@example.test", "toEmail": "b@example.test",
                "subject": "Travel", "preview": "Notice", "sentAt": "2026-10-05T01:01:01Z",
                "read": false, "starred": false, "userLabels": linked && mode != "stale" ? [old, trip] : [old]
            ]
            if archive { row["archivedAt"] = "2026-10-10T01:01:01Z" }
            if mode == "missing" { row.removeValue(forKey: "userLabels") }
            if mode == "duplicate" { row["userLabels"] = [old, old] }
            if mode == "foreign" { row["source"] = "workspace" }
            if mode == "moved" && linked { row["archivedAt"] = "2026-10-11T01:01:01Z" }
            let rows = mode == "gone" && linked ? [] : [row]
            return try ok(["page": ["folder": archive ? "archive" : "inbox", "messages": rows, "hasMore": false]])
        }
        if url.path == "/api/workspace/labels" {
            #expect(request.httpMethod == "GET" && url.query == nil)
            catalogs += 1
            if mode == "unsafeLabel" { return try ok(["labels": [old, ["id": "..", "name": "Travel"]]]) }
            if mode == "renamed" { return try ok(["labels": [trip, ["id": "label-2", "name": "Other"]]]) }
            if mode == "collision" { return try ok(["labels": [old, ["id": "label-1", "name": "Family"]]]) }
            return try ok(["labels": [trip, old]])
        }
        try #require(url.path == "/api/workspace/labels/label-1/messages" && url.query == nil)
        #expect(request.value(forHTTPHeaderField: "Origin") == "https://labels.synthetic.example")
        let data = try #require(request.httpBody)
        let target = try JSONDecoder().decode([String: String].self, from: data)
        #expect(target == ["kind": "inbound", "id": "arch"])
        #expect(request.httpMethod == (linked ? "DELETE" : "PUT"))
        writes.append(request.httpMethod!)
        if mode == "late" || mode == "expired" { await withCheckedContinuation { hold = $0 } }
        if mode == "expired" { return .init(status: 401, body: Data()) }
        if mode == "timeout" { throw URLError(.timedOut) }
        linked.toggle()
        if mode == "wrong" { return try ok(["labels": [old]]) }
        if mode == "lost" { return try ok(["labels": [trip]]) }
        if mode == "extra" { return try ok(["labels": [old, trip, trip]]) }
        return try ok(["labels": linked ? [trip, old] : [old]])
    }
}

@MainActor private func labelFixture(_ mode: String) async throws -> (SelfHostedInbox, InboundLabelServer) {
    let server = InboundLabelServer(mode)
    let origin = try SelfHostedOrigin("https://labels.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await server.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic")
    return (model, server)
}

@MainActor private func review(_ model: SelfHostedInbox) throws -> SelfHostedInbox.LabelReview? {
    let reader = try #require(model.reader)
    let row = try #require(reader.page?.messages.first)
    return model.prepareLabelReview(rowID: row.id, pageToken: reader.fixtureTriagePageToken)
}

@Test @MainActor func inboundLabelsRequireExplicitCurrentSelection() async throws {
    let (model, server) = try await labelFixture("ok")
    #expect(try review(model) == nil)
    model.setMailboxEditsEnabled(true)
    let first = try #require(try review(model))
    #expect(await server.catalogs == 0)
    let choices = try #require(await model.labelChoices(first))
    let trip = try #require(choices.first)
    #expect(trip.adding && !choices[1].adding)
    let second = try #require(try review(model))
    await model.changeLabel(trip, in: second)
    model.setMailboxEditsEnabled(false)
    model.setMailboxEditsEnabled(true)
    await model.changeLabel(trip, in: first)
    #expect(await server.writes.isEmpty)
    for folder in [ReadOnlyClient.Mailbox.inbox, .archive] {
        await model.show(folder)
        await model.search("Travel", in: folder)
        for adding in [true, false] {
            let current = try #require(try review(model))
            let options = try #require(await model.labelChoices(current))
            let option = try #require(options.first)
            #expect(option.adding == adding)
            await model.changeLabel(option, in: current)
            #expect(model.fixtureTriageStatus == .confirmed)
            #expect(model.folder == folder && model.inboxUnreadCount == 3)
            #expect(await server.lastQuery == "folder=\(folder.rawValue)&q=Travel")
            await model.changeLabel(option, in: current)
        }
    }
    #expect(await server.writes == ["PUT", "DELETE", "PUT", "DELETE"])
}

@Test @MainActor func inboundLabelsRejectAmbiguousRowsAndUncertainReceipts() async throws {
    for mode in ["missing", "duplicate", "foreign", "unsafe", "unsafeLabel", "renamed", "collision",
                 "wrong", "lost", "extra", "timeout", "stale", "gone", "moved"] {
        let (model, server) = try await labelFixture(mode)
        model.setMailboxEditsEnabled(true)
        if ["missing", "duplicate", "foreign", "unsafe"].contains(mode) {
            #expect(try review(model) == nil)
            continue
        }
        let current = try #require(try review(model))
        let options = await model.labelChoices(current)
        if ["unsafeLabel", "renamed", "collision"].contains(mode) {
            #expect(options == nil)
            #expect(await server.writes.isEmpty)
            continue
        }
        let choice = try #require(options?.first)
        await model.changeLabel(choice, in: current)
        #expect(model.fixtureTriageStatus == .unconfirmed)
        await model.changeLabel(choice, in: current)
        if mode != "gone" && mode != "moved" { #expect(try review(model) == nil) }
        await model.search("", in: .inbox)
        if mode != "gone" && mode != "moved" { #expect(try review(model) != nil) }
        #expect(await server.writes == ["PUT"])
    }
}

@Test @MainActor func inboundLabelsSuppressLateResultsAndRetireCancelled401() async throws {
    for mode in ["late", "expired"] {
        let (model, server) = try await labelFixture(mode)
        model.setMailboxEditsEnabled(true)
        let current = try #require(try review(model))
        let options = try #require(await model.labelChoices(current))
        let task = Task { await model.changeLabel(options[0], in: current) }
        for _ in 0..<1000 {
            if await server.waiting { break }
            await Task.yield()
        }
        try #require(await server.waiting)
        await model.changeLabel(options[0], in: current)
        await model.show(.archive)
        if mode == "expired" { task.cancel() }
        await server.resume()
        await task.value
        #expect(await server.writes == ["PUT"])
        if mode == "expired" { #expect(model.reader == nil) }
        else { #expect(model.folder == .archive && model.fixtureTriageStatus == .idle) }
    }
}
#endif
