#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

// Frozen synthetic #71 exchange. No signing secret or actual session.
private actor WorkspaceInboxFixture {
    let fault: String
    init(_ fault: String) { self.fault = fault }
    private var signedIn = false
    private(set) var requests: [String] = []
    private var gate: CheckedContinuation<Void, Never>?
    var waiting: Bool { gate != nil }
    func release() { gate?.resume(); gate = nil }

    func exchange(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "search.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil && signedIn)
        if url.path == "/api/workspace/mailbox/metrics" { return .init(status: 404, body: Data()) }
        let proof = request.value(forHTTPHeaderField: "X-Search-Proof")
        let mailbox = "/api/workspace/mailbox"
        let unread = fault == "unread"
        let query = unread ? "folder=inbox&filter=unread&q=Alpha" : "folder=inbox&q=Alpha"
        if url.path == mailbox && url.query != query {
            let result = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: result.status, body: result.data)
        }
        typealias JSON = [String: Any]
        func object(_ json: String) throws -> JSON {
            let value = try JSONSerialization.jsonObject(with: Data(json.utf8))
            return try #require(value as? JSON)
        }
        let vector = try object(unread
            ? #"{"legacy":{"folder":"inbox","section":"inbox","messages":[{"id":"inbox-z","folder":"inbox","source":"workspace","inboxCategory":"primary","fromName":"Zed","fromEmail":"zed@example.test","senderAddressId":null,"recipientAddressId":"addr","toEmail":"ada@example.test","subject":"Alpha incident","preview":"preview z","body":"","sentAt":"2026-08-13T12:00:00.000Z","read":false,"starred":true,"deliveryStatus":null,"entityKind":"message","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":40,"query":"Alpha","filter":"unread","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["all"]},"page":{"version":1,"folder":"inbox","query":"Alpha","filter":"unread","category":"all","identityFilter":null,"deliveryStatus":null,"limit":40,"messages":[{"id":"inbox-z","entityKind":"message","folder":"inbox","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Alpha incident","sentAt":"2026-08-13T12:00:00.000Z","read":false,"starred":true,"deliveryStatus":null,"revision":"t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU","expiresAt":1700000300,"proof":"sp1.1700000300.t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU.YhaKW7InZ854xWBzzZ3l_5rWJMa3AEOj8B5qILhCSaU"}],"nextCursor":null,"hasMore":false},"text":{"version":1,"id":"inbox-z","entityKind":"message","domainId":"zone","addressId":"addr","folder":"inbox","ownerUserId":"user-1","status":"active","revision":"t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU","expiresAt":1700000300,"body":"body z","bodyState":"text"}}"#
            : #"{"legacy":{"folder":"inbox","section":"inbox","messages":[{"id":"inbox-z","folder":"inbox","source":"workspace","inboxCategory":"primary","fromName":"Zed","fromEmail":"zed@example.test","senderAddressId":null,"recipientAddressId":"addr","toEmail":"ada@example.test","subject":"Alpha incident","preview":"preview z","body":"","sentAt":"2026-08-13T12:00:00.000Z","read":false,"starred":true,"deliveryStatus":null,"entityKind":"message","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":40,"query":"Alpha","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["all"]},"page":{"version":1,"folder":"inbox","query":"Alpha","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"limit":40,"messages":[{"id":"inbox-z","entityKind":"message","folder":"inbox","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Alpha incident","sentAt":"2026-08-13T12:00:00.000Z","read":false,"starred":true,"deliveryStatus":null,"revision":"t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU","expiresAt":1700000300,"proof":"sp1.1700000300.t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU.QoDrxGz7OUggYZgPUxBXJeHSag4v2a15zZiTyzThLTw"}],"nextCursor":null,"hasMore":false},"text":{"version":1,"id":"inbox-z","entityKind":"message","domainId":"zone","addressId":"addr","folder":"inbox","ownerUserId":"user-1","status":"active","revision":"t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU","expiresAt":1700000300,"body":"body z","bodyState":"text"}}"#)
        let scope = "folder=inbox&query=Alpha&filter=" + (unread ? "unread" : "all")
        if url.path != mailbox { requests.append(url.path) }
        if url.path != mailbox + "/search/body" { #expect(proof == nil) }
        var data: JSON
        switch url.path {
        case mailbox, mailbox + "/search":
            let summary = url.path == mailbox
            if !summary {
                #expect(url.query == scope + "&limit=40")
                if fault == "unsupported" { return .init(status: 503, body: Data()) }
            }
            var page = try #require(vector[summary ? "legacy" : "page"] as? JSON)
            var row = try #require((page["messages"] as? [JSON])?.first)
            if summary {
                switch fault {
                case "alias": row["id"] = "email:inbox-z"
                case "source": row["entityKind"] = "inbound"
                case "sender": row["senderAddressId"] = "unexpected"
                case "recipient": row["recipientAddressId"] = NSNull()
                case "changedTo": row["toEmail"] = "other@example.test"
                case "archived": row["archivedAt"] = "2026-08-13T14:00:00.000Z"
                default: break
                }
            } else {
                switch fault {
                case "wrongKind": row["entityKind"] = "inbound"
                case "owner": row["ownerUserId"] = "other"
                case "address": row["addressId"] = "other"
                case "stale": row["status"] = "archived"
                case "wrongFolder": row["folder"] = "sent"
                case "domain": row["domainId"] = "different"
                default: break
                }
            }
            page["messages"] = [row]
            data = ["page":page]
        case "/api/workspace/mail-identities":
            #expect(url.query == nil)
            if ["late","cancel","expiry"].contains(fault) {
                await withCheckedContinuation { gate = $0 }
                if fault == "expiry" { return .init(status: 401, body: Data()) }
            }
            var directory = #"{"domains":[{"id":"zone","domain_name":"example.test","owner_user_id":"user-1","enabled":1}],"addresses":[{"id":"addr","domain_id":"zone","email":"ada@example.test","owner_user_id":"user-1","lifecycle_status":"active","deleted_at":null}]}"#
            if fault == "differentOwner" { directory = directory.replacingOccurrences(of: "user-1", with: "user-2") }
            if fault == "deleted" { directory = directory.replacingOccurrences(of: "addr\"", with: "new\"") }
            data = try object(directory)
        case mailbox + "/search/body":
            #expect(url.query == scope + "&id=inbox-z&entityKind=message&domainId=zone&addressId=addr")
            #expect(proof == (unread ? "sp1.1700000300.t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU.YhaKW7InZ854xWBzzZ3l_5rWJMa3AEOj8B5qILhCSaU" : "sp1.1700000300.t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU.QoDrxGz7OUggYZgPUxBXJeHSag4v2a15zZiTyzThLTw"))
            if fault == "409" { return .init(status: 409, body: Data()) }
            data = try #require(vector["text"] as? JSON)
            if fault == "bodyKind" { data["entityKind"] = "inbound" }
            if fault == "bodyAddress" { data["addressId"] = "other" }
            if fault == "bodyOwner" { data["ownerUserId"] = "another" }
            if fault == "revision" { data["revision"] = String(repeating: "A", count: 43) }
        default: Issue.record("Unexpected route"); throw PREPasswordSession.Failure.denied
        }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok":true,"data":data]))
    }
}

@MainActor private func workspaceInbox(_ service: WorkspaceInboxFixture) async throws -> SelfHostedInbox {
    let origin = try SelfHostedOrigin("https://search.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url, searchNow: { 1_700_000_000 }) { try await service.exchange($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    model.setMailboxEditsEnabled(true)
    if service.fault == "unread" { await model.changeFilter(.unread, in: .inbox) }
    await model.search("Alpha", in: .inbox)
    return model
}

@Test @MainActor func workspaceInboxReadsOnlyVerifiedMessageAndPreservesUnread() async throws {
    for mode in ["all","unread"] {
        let service = WorkspaceInboxFixture(mode)
        let model = try await workspaceInbox(service)
        let reader = try #require(model.reader)
        let row = try #require(reader.page?.messages.first)
        let token = reader.fixtureTriagePageToken
        #expect(!model.canOpenCurrentFolder && model.canVerifyInboundSearch(row, pageToken: token))
        #expect(await service.requests.isEmpty)
        #expect(await model.inboundSearchText(row, pageToken: token) == "body z")
        #expect(reader.page?.messages.first?.read == false && reader.selection == nil)
        await model.search("Alpha", in: .inbox)
        #expect(await model.inboundSearchText(row, pageToken: token) == nil)
        #expect(await service.requests == ["/api/workspace/mailbox/search","/api/workspace/mail-identities",
                                           "/api/workspace/mailbox/search/body"])
    }
}

@Test @MainActor func workspaceInboxRejectsUnsupportedScopeWithoutFallback() async throws {
    let summaries = ["alias","source","sender","recipient","archived"]
    let first = ["unsupported","wrongKind","owner","address","stale","wrongFolder"]
    let directory = ["changedTo","differentOwner","deleted","domain"]
    let body = ["409","bodyKind","bodyAddress","bodyOwner","revision"]
    for fault in summaries + first + directory + body {
        let service = WorkspaceInboxFixture(fault)
        let model = try await workspaceInbox(service)
        let reader = try #require(model.reader)
        let row = try #require(reader.page?.messages.first)
        let token = reader.fixtureTriagePageToken
        #expect(await model.inboundSearchText(row, pageToken: token) == nil)
        #expect(!model.canVerifyInboundSearch(row, pageToken: token))
        #expect(await model.inboundSearchText(row, pageToken: token) == nil)
        let expected = summaries.contains(fault) ? 0 : first.contains(fault) ? 1 : directory.contains(fault) ? 2 : 3
        #expect(await service.requests.count == expected, "\(fault)")
    }
}

@Test @MainActor func workspaceInboxDropsDelayedDirectoryAndHonorsExpiredSession() async throws {
    for fault in ["late","cancel","expiry"] {
        let service = WorkspaceInboxFixture(fault)
        let model = try await workspaceInbox(service)
        let reader = try #require(model.reader)
        let row = try #require(reader.page?.messages.first)
        let token = reader.fixtureTriagePageToken
        let read = Task { await model.inboundSearchText(row, pageToken: token) }
        for _ in 0..<4000 {
            if await service.waiting { break }
            await Task.yield()
        }
        try #require(await service.waiting)
        if fault == "cancel" { read.cancel() } else { await model.search("", in: .inbox) }
        await service.release()
        #expect(await read.value == nil)
        #expect((model.status == .ready) == (fault != "expiry"))
        #expect(await service.requests.count == 2)
    }
}
#endif
