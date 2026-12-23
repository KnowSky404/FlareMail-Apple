#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private actor InternalTriageExchange {
    let origin: SelfHostedOrigin
    var active = false
    var actions: [String] = []
    init(_ origin: SelfHostedOrigin) { self.origin = origin }

    func exchange(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(origin.contains(url))
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { active = true }
            if request.httpMethod == "DELETE" { active = false }
            return .init(status: 200, body: Data("""
                {"ok":true,"data":{"authenticated":\(active),"authMode":"local","authConfigured":true}}
                """.utf8))
        }
        if url.path == "/api/workspace/mailbox/mutate" {
            #expect(active && request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Origin") == origin.url.absoluteString)
            let data = try #require(request.httpBody)
            let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let action = try #require(request["action"] as? String)
            #expect(["unread", "unstar", "archive"].contains(action))
            #expect(request["ids"] as? [String] == ["email:demo-inbound"])
            let scope = try #require(request["scope"] as? [String: Any])
            #expect(scope["threadScope"] as? String == "selected")
            #expect(scope["identityFilter"] is NSNull)
            actions.append(action)
            let row: [String: Any] = ["id": "email:demo-inbound", "source": "inbound", "folder": "inbox",
                "read": false, "starred": false, "archivedAt": action == "archive" ? "2026-12-22T00:00:00Z" as Any : NSNull()]
            let movement = action == "archive" ? [["id": "email:demo-inbound", "from": "inbox", "to": "archive"]] : []
            return .init(status: 200, body: try JSONSerialization.data(withJSONObject: [
                "ok": true, "data": ["result": ["summaries": [row], "movement": movement]]
            ]))

        }
        let response = try BundledReadDemo.response(for: url, paginated: true)
        return .init(status: response.status, body: response.data)
    }
}

@Test @MainActor func internalFeatureRequiresSessionOptInAndCurrentOwnedScope() async throws {
    let origin = try SelfHostedOrigin("https://feature.invalid")
    let exchange = InternalTriageExchange(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await exchange.exchange($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic")
    let reader = try #require(model.reader)
    let row = try #require(reader.page?.messages.first)
    let token = reader.fixtureTriagePageToken
    #expect(!model.mailboxEditsEnabled)
    await model.triageFixture(.unread, rowID: row.id, query: "", filter: .all, pageToken: token)
    #expect(await exchange.actions.isEmpty)
    model.setMailboxEditsEnabled(true)
    await model.triageFixture(.unread, rowID: row.id, query: "stale", filter: .all, pageToken: token)
    #expect(await exchange.actions.isEmpty)
    await model.triageFixture(.unread, rowID: row.id, query: "", filter: .all, pageToken: token)
    #expect(await exchange.actions == ["unread"])
    #expect(model.fixtureTriageStatus == .confirmed)
    let freshToken = reader.fixtureTriagePageToken
    await model.triageFixture(.unstar, rowID: row.id, query: "", filter: .all, pageToken: token)
    #expect(await exchange.actions == ["unread"])
    await model.triageFixture(.unstar, rowID: row.id, query: "", filter: .all, pageToken: freshToken)
    await model.triageFixture(.archive, rowID: row.id, query: "", filter: .all, pageToken: reader.fixtureTriagePageToken)
    #expect(await exchange.actions == ["unread", "unstar", "archive"])
    await model.signOut()
    #expect(!model.mailboxEditsEnabled)
    await model.triageFixture(.unread, rowID: row.id, query: "", filter: .all, pageToken: token)
    #expect(await exchange.actions == ["unread", "unstar", "archive"])
}

@Test @MainActor func internalDraftRequiresCurrentEditorAndNeverOverwritesOnConflict() async throws {
    let origin = try SelfHostedOrigin("https://draft-feature.invalid")
    let exchange = InternalDraftExchange(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await exchange.respond($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic")
    await #expect(throws: CancellationError.self) { try await model.beginPlainTextDraft() }
    model.setMailboxEditsEnabled(true)
    let first = try await model.beginPlainTextDraft()
    await model.closePlainTextDraft(editor: first)
    let editor = try await model.beginPlainTextDraft()
    let retired = await model.savePlainTextDraft(editor: first, subject: "Old", body: "Must not send")
    if case .retired = retired {} else { Issue.record("Closed editor was accepted") }
    #expect(await exchange.posts == 0)
    let saved = await model.savePlainTextDraft(editor: editor, subject: "Synthetic", body: "First")
    if case .saved = saved {} else { Issue.record("Explicit draft should save") }
    let conflict = await model.savePlainTextDraft(editor: editor, subject: "Synthetic", body: "Stale")
    if case .conflict = conflict {} else { Issue.record("Expected revision conflict") }
    let blocked = await model.savePlainTextDraft(editor: editor, subject: "Synthetic", body: "Do not retry")
    if case .uncertain = blocked {} else { Issue.record("Conflict did not block retry") }
    #expect(await exchange.posts == 2)
    let fresh = try await model.reloadPlainTextDraft(editor: editor)
    #expect(fresh.0 == "Server subject" && fresh.1 == "Current")
    await model.signOut()
    let after = await model.savePlainTextDraft(editor: editor, subject: "After logout", body: "Blocked")
    if case .retired = after {} else { Issue.record("Retired session was accepted") }
    #expect(await exchange.posts == 2)
}

private actor InternalDraftExchange {
    let origin: SelfHostedOrigin
    var active = false
    var posts = 0
    init(_ origin: SelfHostedOrigin) { self.origin = origin }

    func respond(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(origin.contains(url))
        let method = request.httpMethod ?? ""
        if url.path == "/api/workspace/session" {
            if method == "POST" { active = true }
            if method == "DELETE" { active = false }
            return .init(status: 200, body: Data("""
                 {"ok":true,"data":{"authenticated":\(active),"authConfigured":true,"authMode":"local"}}
                 """.utf8))
        }
        #expect(active)
        if url.path == "/api/workspace/drafts", method == "POST" {
            let bytes = try #require(request.httpBody)
            let body = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            #expect(request.value(forHTTPHeaderField: "Origin") == origin.url.absoluteString)
            #expect(body["overwrite"] == nil && body["to"] == nil && body["html"] == nil)
            posts += 1
            if posts == 1 {
                #expect(body["draftId"] == nil)
                return .init(status: 200, body: Data(#"{"ok":true,"data":{"message":{"id":"draft-own","sentAt":"2026-12-22T01:00:00.002Z"},"attachments":[],"attachmentRevision":0}}"#.utf8))
            }
            #expect(body["draftId"] as? String == "draft-own" && body["expectedUpdatedAt"] as? String == "2026-12-22T01:00:00.002Z")
            return .init(status: 409, body: Data(#"{"ok":false,"error":{"code":"DRAFT_CONFLICT"}}"#.utf8))
        }
        if url.path == "/api/workspace/drafts/draft-own", method == "GET" {
            return .init(status: 200, body: Data(#"{"ok":true,"data":{"message":{"id":"draft-own","sentAt":"2026-12-22T01:00:00.003Z","subject":"Server subject","body":"Current"},"attachments":[],"attachmentRevision":0}}"#.utf8))
        }
        let response = try BundledReadDemo.response(for: url, paginated: true)
        return .init(status: response.status, body: response.data)
    }
}
#endif
