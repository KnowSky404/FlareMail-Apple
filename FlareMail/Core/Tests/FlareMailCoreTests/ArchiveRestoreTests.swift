#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor RestoreExchange {
    let origin: SelfHostedOrigin
    var active = false
    var archived = true
    private(set) var posts = 0
    var mode = "success"
    init(_ origin: SelfHostedOrigin) { self.origin = origin }
    func setMode(_ mode: String) { self.mode = mode }
    func send(_ request: URLRequest) throws -> PREPasswordSession.Reply {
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
            let reply = BundledReadDemo.navigationMetrics(inbox: archived ? 0 : 1, unread: archived ? 0 : 1)
            return .init(status: reply.status, body: reply.data)
        }
        if url.path == "/api/workspace/mailbox" {
            let section = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "folder" }?.value ?? ""
            let target: [String: Any] = ["id":"email:restore-target", "source":"inbound", "folder":"inbox",
                "fromName":"Fixture", "fromEmail":"from@example.test", "toEmail":"to@example.test",
                "subject":"Restore test", "preview":"Synthetic", "sentAt":"2026-12-24T00:00:00Z", "read":false, "starred":true]
            let other: [String: Any] = ["id":"email:other-archive", "source":"inbound", "folder":"inbox",
                "fromName":"Other", "fromEmail":"from@example.test", "toEmail":"to@example.test",
                "subject":"Other archive", "preview":"Synthetic", "sentAt":"2026-12-24T00:00:00Z", "read":true, "starred":false]
            let rows = section == "archive" ? (archived ? [target, other] : [other]) : section == "inbox" && !archived ? [target] : []
            return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok":true,"data":["page":[
                "folder":section,"messages":rows,"nextCursor":NSNull(),"hasMore":false]]]))
        }
        if url.path == "/api/workspace/mailbox/mutate" {
            posts += 1
            #expect(request.httpMethod == "POST" && request.value(forHTTPHeaderField: "Origin") == origin.url.absoluteString)
            let body = try #require(request.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect(Set(fields.keys) == ["action", "ids", "scope"])
            #expect(fields["action"] as? String == "unarchive" && fields["ids"] as? [String] == ["email:restore-target"])
            let scope = try #require(fields["scope"] as? [String: Any])
            #expect(scope["section"] as? String == "archive" && scope["threadScope"] as? String == "selected" && scope["identityFilter"] is NSNull)
            #expect(Set(scope.keys) == ["section", "threadScope", "identityFilter"])
            guard archived else { return .init(status: 404, body: Data()) }
            if mode == "timeout" { return .init(status: 502, body: Data()) }
            var row: [String: Any] = ["id":"email:restore-target", "source":"inbound", "folder":"inbox",
                                     "read":false, "starred":true, "archivedAt":NSNull()]
            var movement = [["id":"email:restore-target", "from":"archive", "to":"inbox"]]
            if mode == "missing-null" { row.removeValue(forKey: "archivedAt") }
            if mode == "unchanged-archive" { row["archivedAt"] = "2026-12-24T00:00:00Z" }
            if mode == "wrong-read" { row["read"] = true }
            if mode == "wrong-star" { row["starred"] = false }
            if mode == "wrong-id" { row["id"] = "email:other-archive" }
            if mode == "wrong-movement" { movement[0]["to"] = "sent" }
            if mode == "extra-movement" { movement.append(["id":"email:other-archive", "from":"archive", "to":"inbox"]) }
            if mode == "success" { archived = false }
            return .init(status: 200, body: try JSONSerialization.data(withJSONObject: [
                "ok":true,"data":["result":["summaries":[row],"movement":movement]]]))
        }
        return .init(status: 404, body: Data())
    }
}

@Test @MainActor func restoreOnlyExplicitArchiveRowAndPreserveOtherMailAndFlags() async throws {
    let origin = try SelfHostedOrigin("https://restore.synthetic.example")
    let exchange = RestoreExchange(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await exchange.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username:"fixture",password:"synthetic")
    await model.show(.archive)
    let reader = try #require(model.reader)
    let token = reader.fixtureTriagePageToken
    #expect(!model.showsArchiveRestore)
    await model.restoreArchivedMessage(rowID:"email:restore-target",query:"",filter:.all,pageToken:token)
    model.setMailboxEditsEnabled(true)
    #expect(model.showsArchiveRestore && !model.showsFixtureTriage)
    await model.restoreArchivedMessage(rowID:"email:restore-target",query:"stale",filter:.all,pageToken:token)
    await model.restoreArchivedMessage(rowID:"email:restore-target",query:"",filter:.all,pageToken:UUID())
    await model.triageFixture(.star,rowID:"email:restore-target",query:"",filter:.all,pageToken:token)
    await model.markVisibleInboundRead(rowID:"email:restore-target",query:"",filter:.all,pageToken:token)
    #expect(await exchange.posts == 0)
    await model.restoreArchivedMessage(rowID:"email:restore-target",query:"",filter:.all,pageToken:token)
    #expect(await exchange.posts == 1)
    #expect(model.fixtureTriageStatus == .confirmed && model.inboxUnreadCount == 1)
    #expect(reader.page?.messages.map(\.id) == ["email:other-archive"])
    await model.show(.inbox)
    let restored = try #require(reader.page?.messages.first)
    #expect(restored.id == "email:restore-target" && !restored.read && restored.starred == true)
    await model.restoreArchivedMessage(rowID:restored.id,query:"",filter:.all,pageToken:reader.fixtureTriagePageToken)
    #expect(await exchange.posts == 1)
    await model.signOut()
    #expect(!model.showsArchiveRestore && model.inboxUnreadCount == nil)
}

@Test(arguments: ["timeout", "missing-null", "unchanged-archive", "wrong-read", "wrong-star", "wrong-id", "wrong-movement", "extra-movement"])
@MainActor func ambiguousArchiveReceiptDoesNotMoveOrAllowRetryUntilNewRead(mode: String) async throws {
    let origin = try SelfHostedOrigin("https://restore-receipt.synthetic.example")
    let exchange = RestoreExchange(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await exchange.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username:"fixture",password:"synthetic")
    model.setMailboxEditsEnabled(true)
    await model.show(.archive)
    let reader = try #require(model.reader)
    let token = reader.fixtureTriagePageToken
    await exchange.setMode(mode)
    await model.restoreArchivedMessage(rowID:"email:restore-target",query:"",filter:.all,pageToken:token)
    #expect(model.fixtureTriageStatus == .unconfirmed && model.inboxUnreadCount == nil)
    #expect(reader.page?.messages.map(\.id) == ["email:restore-target", "email:other-archive"])
    #expect(model.archiveRestoreNeedsRefresh(rowID:"email:restore-target"))
    await model.restoreArchivedMessage(rowID:"email:restore-target",query:"",filter:.all,pageToken:token)
    #expect(await exchange.posts == 1)
    await model.refreshAfterUnconfirmedRestore(rowID:"email:restore-target",query:"",filter:.all,pageToken:UUID())
    #expect(model.archiveRestoreNeedsRefresh(rowID:"email:restore-target"))
    await model.refreshAfterUnconfirmedRestore(rowID:"email:restore-target",query:"",filter:.all,pageToken:token)
    #expect(!model.archiveRestoreNeedsRefresh(rowID:"email:restore-target"))
    #expect(await exchange.posts == 1)
}
#endif
