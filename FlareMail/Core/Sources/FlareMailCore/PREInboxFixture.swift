import Foundation
import Observation

/// Executes the PRE sign-in and inbox UI against an in-memory server.
/// No URLSession or real credential is accepted or persisted by the fixture.
@MainActor @Observable
public final class PREInboxFixture {
    public enum Status: Equatable { case signedOut, connecting, inbox, denied, failed }

    public private(set) var status: Status = .signedOut
    public private(set) var reader: OfflineReadPresentation?
    private var session: PREPasswordSession?
    private var generation = UUID()

    public init() {}

    public func login(username: String, password: String) async {
        guard status != .connecting, status != .inbox else { return }
        status = .connecting
        let current = UUID()
        generation = current
        let service = FixtureService()
        let origin = URL(string: "https://read-demo.example")!
        do {
            let auth = try PREPasswordSession(origin: origin) { try await service.exchange($0) }
            session = auth
            try await auth.signIn(username: username, password: password)
            let owner = "internal-test-fixture"
            let core = try ReadOnlyClient(
                origin: origin, ownerID: owner,
                session: .authorized(origin: origin, ownerID: owner,
                                     capabilities: [.mailbox, .inboundDetail], expiresAt: .distantFuture)
            ) { try await service.get($0) }
            let candidate = OfflineReadPresentation(client: core)
            await candidate.load(.inbox)
            guard current == generation else {
                await candidate.signOut()
                return
            }
            guard case .ready = candidate.state else {
                await candidate.signOut()
                try? await auth.signOut()
                guard current == generation else { return }
                session = nil
                status = .failed
                return
            }
            reader = candidate
            status = .inbox
        } catch {
            guard current == generation else { return }
            reader = nil
            session = nil
            status = (error as? PREPasswordSession.Failure) == .denied ? .denied : .failed
        }
    }

    public func logout() async {
        generation = UUID()
        let retiringReader = reader
        let retiringSession = session
        reader = nil
        session = nil
        status = .signedOut
        await retiringReader?.signOut()
        try? await retiringSession?.signOut()
    }
}

private actor FixtureService {
    private var active = false
    private let origin: SelfHostedOrigin
    private let paginated: Bool
    #if FLAREMAIL_SELF_HOSTED_UI_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
    private var delayedReaderVisits = 0
    #endif
    #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && DEBUG
    private var statisticsReads = 0
    private var directoryReads = 0

    private var aiReads = 0

    func overview(_ url: URL) -> PREPasswordSession.Reply {
        guard active else { return .init(status: 401, body: Data()) }
        guard url.query == nil else { return .init(status: 400, body: Data()) }
        aiReads += 1
        let first = """
        {"ok":true,"data":{"settings":{"enabled":true,"automaticClassification":true,
        "summaryLanguage":"auto","backgroundLanguage":"en"},"source":"workspace","strategy":"round-robin",
        "defaultProviderId":"legacy","revision":"Hidden synthetic content","providers":[
        {"id":"legacy","enabled":true,"hasApiKey":true,"maxInputChars":512,"name":"Hidden synthetic content"},
        {"id":"00000000-0000-4000-8000-000000000002","enabled":true,"hasApiKey":true,
        "maxInputChars":800,"model":"Hidden synthetic content","baseUrl":"Hidden synthetic content"}]}}
        """
        let refreshed = """
        {"ok":true,"data":{"settings":{"enabled":false,"automaticClassification":false,
        "summaryLanguage":"auto","backgroundLanguage":"zh-CN"},"source":"server","strategy":"default-only",
        "defaultProviderId":null,"providers":[]}}
        """
        return .init(status: 200, body: Data((aiReads == 1 ? first : refreshed).utf8))
    }

    func auditPage(_ url: URL) throws -> PREPasswordSession.Reply {
        guard active else { return .init(status: 401, body: Data()) }
        func id(_ index: Int) -> String {
            "00000000-0000-4000-8000-" + String(format: "%012d", index)
        }
        let older = url.query != nil
        guard !older || url.query == "time=1780000000&id=\(id(2))" else {
            return .init(status: 400, body: Data())
        }
        let hidden = "Hidden synthetic content"
        let items: [[String: Any]] = (older ? [1] : Array((2...21).reversed())).map { index in
            ["id": id(index), "time": 1780000000, "outcome": older ? "denied" : "ok",
             "tool": hidden, "client": hidden, "durationMs": 222, "subject": hidden]
        }
        let cursor: Any = older ? NSNull() : ["time": 1780000000, "id": id(2)]
        let data: [String: Any] = [
            "status": "enabled", "enabled": true, "endpoint": hidden,
            "scopes": ["mail.metadata.read"], "activeCount": 1,
            "clients": [["id": id(42), "name": hidden, "clientId": hidden, "status": "active",
                         "scopes": ["mail.metadata.read"]]],
            "activity": ["items": items, "next": cursor]
        ]
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": data]))
    }

    func savedDirectory() -> PREPasswordSession.Reply {
        guard active else { return .init(status: 401, body: Data()) }
        directoryReads += 1
        return .init(status: 200, body: Data("""
        {"ok":true,"data":{"domains":[{"id":"same","owner_user_id":"fixture","domain_name":"books.invalid","enabled":1,
        "unknown_recipient_policy":"collect","catch_all_target":"external","resend_status":"verified",
        "resend_sending_status":"\(directoryReads == 1 ? "disabled" : "enabled")","worker_name":"Hidden synthetic content"}],
        "addresses":[{"id":"same","domain_id":"same","owner_user_id":"fixture","email":"desk@books.invalid",
        "receive_enabled":1,"send_enabled":0,"lifecycle_status":"active","routing_state":"imported",
        "updated_at":"2026-02-01T10:00:00.000Z","deleted_at":null,"is_default_sender":0,
        "display_name":"Library team","signature":"<b>Library hours</b>","operation_token":"Hidden synthetic content"},
        {"is_default_sender":0,"updated_at":"2026-02-02T10:00:00.000Z","deleted_at":"2026-02-02T10:00:00.000Z",
        "display_name":"Former team","signature":"Hidden synthetic content","id":"former","domain_id":"same","owner_user_id":"fixture","email":"old@books.invalid",
        "receive_enabled":0,"send_enabled":0,"lifecycle_status":"deleted","routing_state":"deleted"}]}}
        """.utf8))
    }

    private var catalog = [["id": "label-1", "name": "Travel"]]

    private var showMessageLabels: Bool {
        ProcessInfo.processInfo.arguments.contains("--fixture-message-labels")
    }

    private var sampleLabels: [[String: String]] {
        [["id": "label-2", "name": "Reading"], ["id": "label-1", "name": "Travel"]]
    }

    func labelCatalog(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        guard active else { return .init(status: 401, body: Data()) }
        if request.httpMethod == "GET" {
            let body = try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["labels": showMessageLabels ? sampleLabels : catalog]])
            return .init(status: 200, body: body)
        }
        guard request.httpMethod == "POST", catalog.count == 1,
              request.value(forHTTPHeaderField: "Origin") == origin.url.absoluteString,
              let data = request.httpBody,
              try JSONDecoder().decode([String: String].self, from: data) == ["name": "Project Notes"]
        else { return .init(status: 403, body: Data()) }
        let label = ["id": "0dc3dd4e-42e0-4dce-89ad-58a0c371739f", "name": "Project Notes"]
        catalog.insert(label, at: 0)
        let body = try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["label": label]])
        return .init(status: 201, body: body)
    }

    private var archiveLabels: [[String: String]] = []

    func editArchiveLabel(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        guard active, request.url?.query == nil, request.value(forHTTPHeaderField: "Origin") == origin.url.absoluteString,
              let data = request.httpBody,
              try JSONDecoder().decode([String: String].self, from: data) == ["kind": "inbound", "id": "demo-archive"],
              request.httpMethod == (archiveLabels.isEmpty ? "PUT" : "DELETE")
        else { return .init(status: 403, body: Data()) }
        archiveLabels = archiveLabels.isEmpty ? [["id": "label-1", "name": "Travel"]] : []
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: [
            "ok": true, "data": ["labels": archiveLabels]
        ]))
    }

    private var archiveRead = false
    private var archiveStar = false
    private var archiveRow: [String: Any] {
        ["id": "email:demo-archive", "source": "inbound", "folder": "inbox", "read": archiveRead,
         "userLabels": archiveLabels, "starred": archiveStar, "archivedAt": "2026-10-10T00:00:00Z", "sentAt": "2026-10-01T00:00:00Z",
         "subject": "Archived test message", "preview": "This test message is archived.",
         "fromName": "Archive Test Sender", "fromEmail": "archive@demo.example", "toEmail": "reader@demo.example"]
    }

    func updateArchive(_ request: URLRequest) throws -> PREPasswordSession.Reply? {
        guard let bytes = request.httpBody, let body = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              body["ids"] as? [String] == ["email:demo-archive"] else { return nil }
        guard active, request.url?.query == nil, request.value(forHTTPHeaderField: "Origin") == origin.url.absoluteString,
              body.count == 3, let scope = body["scope"] as? [String: Any], scope.count == 3,
              scope["section"] as? String == "archive", scope["threadScope"] as? String == "selected",
              scope["identityFilter"] is NSNull else { return .init(status: 403, body: Data()) }
        switch body["action"] as? String {
        case "read" where !archiveRead, "unread" where archiveRead: archiveRead.toggle()
        case "star" where !archiveStar, "unstar" where archiveStar: archiveStar.toggle()
        default: return .init(status: 409, body: Data())
        }
        let result: [String: Any] = ["scope": scope, "metricsScope": ["identityFilter": NSNull()],
                                     "summaries": [archiveRow], "movement": []]
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["result": result]]))
    }

    private var secondRead = false
    func setSecondRead(_ read: Bool) { secondRead = read }
    #endif

    init(origin: SelfHostedOrigin = try! SelfHostedOrigin("https://read-demo.example"), paginated: Bool = false) {
        self.origin = origin
        self.paginated = paginated
    }

    func exchange(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        guard let url = request.url, acceptsOrigin(url), url.path == "/api/workspace/session"
        else { return .init(status: 404, body: Data()) }
        switch request.httpMethod {
        case "GET": break
        case "POST":
            guard let data = request.httpBody,
                  let login = try? JSONDecoder().decode(Login.self, from: data),
                  login.username == "fixture", login.password == "synthetic-only", !login.remember
            else { return .init(status: 401, body: Data()) }
            active = true
        case "DELETE":
            #if FLAREMAIL_SELF_HOSTED_UI_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
            // Hold the local UI in retirement long enough to verify that a
            // remounted sign-out button cannot submit another logout.
            if origin.url.host == "logout-delay.synthetic.example" {
                try await Task.sleep(for: .seconds(4))
                active = false
                return .init(status: 502, body: Data())
            }
            #endif
            active = false
        default: return .init(status: 405, body: Data())
        }
        let payload = Data("""
            {"ok":true,"data":{"authenticated":\(active),"authMode":"local","authConfigured":true}}
            """.utf8)
        return .init(status: 200, body: payload)
    }

    func get(_ url: URL) async throws -> ReadOnlyClient.Response {
        guard active, acceptsOrigin(url) else { return .init(status: 401, data: Data()) }
        #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && DEBUG
        if url.path == "/api/workspace/mailbox/metrics", url.query == nil {
            statisticsReads += 1
            return .init(status: 200, data: Data("""
            {"ok":true,"data":{"metrics":{"inboxCount":2,"unreadCount":\(secondRead ? 0 : 1),"draftsCount":0,
            "sentCount":20,"queuedCount":5,"staleDeliveryCount":2,"delayedCount":3,"failedCount":\(statisticsReads == 1 ? 4 : 2),
            "bouncedCount":1,"complainedCount":0},"metricsScope":{"identityFilter":null}}}
            """.utf8))
        }
        if url.path == "/api/workspace/mailbox", url.query == "folder=inbox&category=subscriptions" {
            func row(_ id: String, _ subject: String, day: Int, root: String) -> [String: Any] {
                var message: [String: Any] = [
                    "id": "email:\(id)", "folder": "inbox", "source": "inbound", "inboxCategory": "subscriptions",
                    "fromName": "Desk", "fromEmail": "desk@demo.example", "toEmail": "reader@demo.example",
                    "recipientAddressId": "desk", "envelopeRecipient": "reader@demo.example",
                    "messageId": "<\(id)@demo.example>", "threadKey": "rfc:\(root)@demo.example",
                    "subject": subject, "preview": "", "body": "", "sentAt": "2026-04-0\(day)T09:30:00Z",
                    "read": id != "reminder", "starred": false, "archivedAt": NSNull()
                ]
                if id != root { message["references"] = "<\(root)@demo.example>" }
                return message
            }
            let page: [String: Any] = [
                "folder": "inbox", "category": "subscriptions", "filter": "all", "query": "",
                "identityFilter": NSNull(), "deliveryStatus": NSNull(), "limit": 40,
                "nextCursor": NSNull(), "hasMore": false, "messages": [
                    row("reminder", "Pickup reminder", day: 3, root: "reservation"),
                    row("notice", "Separate notice", day: 2, root: "notice"),
                    row("reservation", "Library reservation", day: 1, root: "reservation")
                ]
            ]
            return .init(status: 200, data: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": page]]))
        }
        if url.path == "/api/workspace/messages/email:reservation/detail", url.query == nil {
            return .init(status: 200, data: Data("""
            {"ok":true,"data":{"detail":{"body":"Reservation confirmed.","envelopeRecipient":"reader@demo.example"}}}
            """.utf8))
        }
        if showMessageLabels, url.path == "/api/workspace/mailbox", url.query == "folder=inbox" {
            let original = try BundledReadDemo.response(for: url, paginated: true)
            guard var json = try JSONSerialization.jsonObject(with: original.data) as? [String: Any],
                  var data = json["data"] as? [String: Any], var page = data["page"] as? [String: Any],
                  var rows = page["messages"] as? [[String: Any]], rows.count == 1
            else { throw ReadOnlyClient.Failure.invalidResponse }
            rows[0]["userLabels"] = sampleLabels
            page["messages"] = rows
            data["page"] = page
            json["data"] = data
            return .init(status: 200, data: try JSONSerialization.data(withJSONObject: json))
        }
        if url.path == "/api/workspace/mailbox", url.query == "folder=archive" {
            let page: [String: Any] = ["folder": "archive", "messages": [archiveRow], "hasMore": false]
            return .init(status: 200, data: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": page]]))
        }
        #endif
        #if FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
        if origin.url.host == "127.0.0.1", url.path == "/api/workspace/mailbox/metrics" {
            return BundledReadDemo.navigationMetrics(inbox: archived ? 0 : 1, unread: archived || targetRead ? 0 : 1)
        }
        if origin.url.host == "127.0.0.1", url.path == "/api/workspace/mailbox" {
            return try BundledReadDemo.triagePage(url, read: targetRead, starred: starred, archived: archived)
        }
        #endif
        #if FLAREMAIL_SELF_HOSTED_UI_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
        if origin.url.host == "read-expiry-delay.synthetic.example",
           url.path == "/api/workspace/messages/email:demo-inbound/detail" {
            // Give XCUI time to move to Settings while a synthetic read
            // is in flight, then retire the mock session with a 401.
            try await Task.sleep(for: .seconds(8))
            active = false
            return .init(status: 401, data: Data())
        }
        if origin.url.host == "large-list.synthetic.example" {
            if url.path == "/api/workspace/messages/email:large-list-020/detail" {
                delayedReaderVisits += 1
                let visit = delayedReaderVisits
                // Leave enough time for real XCUI navigation and AX polling
                // to observe the loading phase, even on a busy simulator.
                try await Task.sleep(for: .seconds(6))
                return try BundledReadDemo.largeListResponse(for: url, delayedReaderVisit: visit)
            }
            return try BundledReadDemo.largeListResponse(for: url)
        }
        #endif
        return try BundledReadDemo.response(for: url, paginated: paginated)
    }

    #if FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
    private var targetRead = true
    private var starred = true
    private var archived = false

    func mutate(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        guard active, let url = request.url, acceptsOrigin(url),
              request.httpMethod == "POST", url.path == "/api/workspace/mailbox/mutate",
              request.value(forHTTPHeaderField: "Origin") == origin.url.absoluteString,
              let body = request.httpBody,
              let payload = try JSONSerialization.jsonObject(with: body) as? [String: Any],
              payload["ids"] as? [String] == ["email:demo-inbound"],
              let scope = payload["scope"] as? [String: Any],
              scope["threadScope"] as? String == "selected",
              scope["identityFilter"] is NSNull,
              let command = payload["action"] as? String,
              scope["section"] as? String == (command == "unarchive" ? "archive" : "inbox"),
              archived == (command == "unarchive") else { return .init(status: 404, body: Data()) }
        switch command {
        case "read": targetRead = true
        case "unread": targetRead = false
        case "star": starred = true
        case "unstar": starred = false
        case "archive": archived = true
        case "unarchive": archived = false
        default: return .init(status: 400, body: Data())
        }
        let movement: [[String: String]] = command == "archive" ? [["id": "email:demo-inbound", "from": "inbox", "to": "archive"]]
            : command == "unarchive" ? [["id": "email:demo-inbound", "from": "archive", "to": "inbox"]] : []
        let item: [String: Any] = ["id": "email:demo-inbound", "folder": "inbox", "source": "inbound",
            "read": targetRead, "starred": starred, "archivedAt": archived ? "2026-12-22T00:00:00Z" as Any : NSNull()]
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: [
            "ok": true, "data": ["result": ["summaries": [item], "movement": movement]]
        ]))
    }
    #endif

    private func acceptsOrigin(_ url: URL) -> Bool {
        origin.contains(url)
    }

    private struct Login: Decodable {
        let username: String
        let password: String
        let remember: Bool
    }
}


#if FLAREMAIL_SELF_HOSTED_UI_TEST
extension SelfHostedInbox {
    public static func fixture(origin: SelfHostedOrigin) throws -> SelfHostedInbox {
        var allowed = ["first.synthetic.example", "second.synthetic.example"]
        #if DEBUG && !FLAREMAIL_SELF_HOSTED
        allowed.append(contentsOf: ["logout-delay.synthetic.example", "large-list.synthetic.example",
                                    "read-expiry-delay.synthetic.example"])
        #endif
        #if FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
        if origin.url.port != nil { allowed.append("127.0.0.1") }
        #endif
        guard let host = origin.url.host, allowed.contains(host) else {
            throw SelfHostedOrigin.Failure.invalidServiceURL
        }
        let service = FixtureService(origin: origin, paginated: true)
        let session = try PREPasswordSession(origin: origin.url) { request in
            if request.url?.path == "/api/workspace/session" { return try await service.exchange(request) }
            #if FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
            if origin.url.host == "127.0.0.1", request.url?.path == "/api/workspace/mailbox/mutate" {
                return try await service.mutate(request)
            }
            #endif
            guard request.httpMethod == "GET", let url = request.url else {
                return .init(status: 405, body: Data())
            }
            let response = try await service.get(url)
            return .init(status: response.status, body: response.data)
        }
        return SelfHostedInbox(origin: origin, session: session, allowsSentText: true)
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && DEBUG
// One synthetic app launch per test. Count even rejected mutation attempts.
@MainActor @Observable public final class FixtureReadAudit {
    public static let shared = FixtureReadAudit()
    private var attempts: [TimeInterval] = []
    public var summary: String {
        guard let first = attempts.first else { return "0" }
        return "\(attempts.count)|\(first)"
    }
    fileprivate func record() { attempts.append(ProcessInfo.processInfo.systemUptime) }
}

private actor IssueUIFixture {
    var version = 5
    var acknowledged = false

    func change(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        let expected: NSDictionary = ["action": acknowledged ? "reopen" : "acknowledge",
                                      "incident": ["id": 21, "version": version]]
        guard request.httpMethod == "POST", request.url?.query == nil,
              request.value(forHTTPHeaderField: "Origin") == "https://draft-expiry.synthetic.example",
              request.value(forHTTPHeaderField: "Content-Type") == "application/json",
              let bytes = request.httpBody,
              try JSONSerialization.jsonObject(with: bytes) as? NSDictionary == expected
        else { return .init(status: 409, body: Data()) }
        if acknowledged { version = 10 }
        acknowledged.toggle()
        return .init(status: 200, body: Data("""
        {"ok":true,"data":{"changed":1,"summary":{"pendingCount":\(acknowledged ? 1 : 2),
        "snapshot":{"version":\(acknowledged ? 9 : 10),"asOf":"2026-01-04T00:00:00.000Z"}}}}
        """.utf8))
    }
}

private actor DraftVersionFixture {
    private var opened = false
    private var operation: String?

    // Simulate a lost response. Only a subsequent GET may acknowledge this operation.
    func text(_ request: URLRequest) -> PREPasswordSession.Reply {
        guard request.url?.query == "entityKind=draft&folder=drafts" else { return .init(status: 400, body: Data()) }
        if request.httpMethod == "PATCH" {
            guard operation == nil, let body = request.httpBody,
                  let fields = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                  fields.count == 8, let id = fields["operationId"] as? String,
                  fields["ownerUserId"] as? String == "fixture",
                  fields["body"] as? String == "Opened draft text",
                  (fields["subject"] as? String)?.contains("revised") == true
            else { return .init(status: 409, body: Data()) }
            operation = id
            return .init(status: 503, body: Data())
        }
        guard request.httpMethod == "GET" else { return .init(status: 405, body: Data()) }
        if let id = request.value(forHTTPHeaderField: "X-Draft-Operation-Id") {
            guard id == operation, let time = Int(id.prefix(10)),
                  request.value(forHTTPHeaderField: "X-Draft-Request-SHA256")?.count == 64
            else { return .init(status: 404, body: Data()) }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"operation":{"version":1,"operationId":"\(id)","outcome":"committed",
            "entityKind":"draft","folder":"drafts","id":"draft-sample","ownerUserId":"fixture",
            "updatedAt":"2026-01-01T00:01:00.000Z","bodyRevision":null,"attachmentRevision":0,"expiresAt":\(time+86400)}}}
            """.utf8))
        }
        return .init(status: 200, body: Data("""
        {"ok":true,"data":{"subject":"Library request","body":"Opened draft text","editRevision":"\(String(repeating: "c", count: 64))",
        "receipt":{"version":1,"entityKind":"draft","ownerUserId":"fixture","folder":"drafts","id":"draft-sample",
        "updatedAt":"2026-01-01T00:00:00.000Z","status":"active","bodyRevision":null,"attachmentRevision":0}}}
        """.utf8))
    }

    func response(_ url: URL) -> PREPasswordSession.Reply? {
        if url.path == "/api/workspace/mailbox", url.query == "folder=drafts&limit=20" {
            opened = false
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"page":{"folder":"drafts","section":"drafts","query":"","filter":"all","category":"all",
            "identityFilter":null,"deliveryStatus":null,"labelId":null,"limit":20,"nextCursor":null,"hasMore":false,
            "messages":[{"folder":"drafts","entityKind":"draft","ownerUserId":"fixture","id":"draft-sample",
            "source":"workspace","subject":"Library request","body":"","deliveryStatus":"draft","sentAt":"2026-01-01T00:00:00.000Z"}]}}}
            """.utf8))
        }
        guard url.path == "/api/workspace/drafts/draft-sample", url.query == "active=1" else { return nil }
        let stamp = opened ? "2026-01-01T00:01:00.000Z" : "2026-01-01T00:00:00.000Z"
        let subject = opened ? "New request" : "Library request"
        let text = opened ? "New draft text" : "Opened draft text"
        opened = true
        return .init(status: 200, body: Data("""
        {"ok":true,"data":{"message":{"folder":"drafts","id":"draft-sample","source":"workspace","subject":"\(subject)",
        "deliveryStatus":"draft","sentAt":"\(stamp)","body":"\(text)","toEmail":"","cc":"","bcc":"blind@example.invalid",
        "fromName":"Library","fromEmail":"library@example.invalid","senderAddressId":"sender-a",
        "hasAttachments":false,"html":"","starred":true,"replyToAddresses":[],"inReplyTo":"<prev@example.invalid>",
        "toAddresses":[],"ccAddresses":[],"bccAddresses":[{"name":"","email":"blind@example.invalid"}]},
        "receipt":{"version":1,"entityKind":"draft","ownerUserId":"fixture","folder":"drafts","id":"draft-sample",
        "updatedAt":"\(stamp)","status":"active","bodyRevision":null,"attachmentRevision":0},
        "bodyRevision":null,"attachmentRevision":0,"html":"","attachments":[]}}
        """.utf8))
    }
}

extension SelfHostedInbox {
    public static func expiredDraftUIFixture(origin: SelfHostedOrigin) throws -> SelfHostedInbox {
        let versions = DraftVersionFixture()
        let issue = IssueUIFixture()
        guard origin.url.absoluteString == "https://draft-expiry.synthetic.example"
        else { throw SelfHostedOrigin.Failure.invalidServiceURL }
        let fixture = FixtureService(origin: origin, paginated: true)
        let session = try PREPasswordSession(origin: origin.url, searchNow: { 1_700_000_000 }) { request in
            guard let url = request.url, origin.contains(url) else { return .init(status: 403, body: Data()) }
            if url.path == "/api/workspace/session" { return try await fixture.exchange(request) }
            if ProcessInfo.processInfo.arguments.contains("--fixture-versioned-draft"),
               url.path == "/api/workspace/drafts/draft-sample/text" {
                return await versions.text(request)
            }
            if url.path == "/api/workspace/labels", url.query == nil {
                return try await fixture.labelCatalog(request)
            }
            if request.httpMethod == "GET" {
                if url.path == "/api/workspace/mailbox",
                   url.query == "folder=label&limit=20&label=0dc3dd4e-42e0-4dce-89ad-58a0c371739f" {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"page":{"folder":"label","query":"","filter":"all",
                    "labelId":"0dc3dd4e-42e0-4dce-89ad-58a0c371739f","identityFilter":null,"deliveryStatus":null,
                    "limit":20,"messages":[],"hasMore":false,"nextCursor":null}}}
                    """.utf8))
                }
                if ProcessInfo.processInfo.arguments.contains("--fixture-inbound-file") {
                    if url.path == "/api/workspace/mailbox", url.query == "folder=inbox" {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","query":"","filter":"all",
                        "identityFilter":null,"category":"all","deliveryStatus":null,"labelId":null,"limit":40,"nextCursor":null,"hasMore":false,
                        "messages":[{"id":"email:mail-1","entityKind":"inbound","ownerUserId":"owner","source":"inbound","folder":"inbox",
                        "fromName":"Sender","fromEmail":"sender@example.test","toEmail":"owner@example.test","subject":"Field notes",
                        "envelopeRecipient":"owner@example.test","recipientAddressId":"desk","sentAt":"2026-08-20T00:00:00Z",
                        "read":false,"starred":false,"hasAttachments":true,"archivedAt":null,"preview":"Inbox preview","body":""}]}}}
                        """.utf8))
                    }
                    if url.path == "/api/workspace/messages/email:mail-1/detail", url.query == nil {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"detail":{"body":"Field report","envelopeRecipient":"owner@example.test",
                        "date":"2026-08-20T00:00:00Z","recipientAddressId":"desk","attachments":[{"id":"attachment-1","filename":"中文.txt",
                        "inline":false,"contentType":"text/plain","size":11,"contentId":null,
                        "downloadUrl":"/api/workspace/messages/email%3Amail-1/attachments/attachment-1"}]}}}
                        """.utf8))
                    }
                    if url.path == "/api/workspace/messages/email:mail-1/attachments/attachment-1/export" {
                        if url.query == "entityKind=inbound&folder=inbox&mode=metadata" {
                            return .init(status: 200, body: Data("""
                            {"ok":true,"data":{"version":2,"ownerUserId":"owner","id":"email:mail-1","entityKind":"inbound","folder":"inbox",
                            "attachmentId":"attachment-1","filename":"中文.txt","contentType":"text/plain","size":11,"inline":false,"contentId":null,"disposition":"attachment","state":"ready",
                            "sha256":"d67e08ade6e823c063affb00fea95adabffa75cf1a660d8fcea3223d68e8e44d",
                            "exportRevision":"v2.45d9693bf12f2801bc950dcf4996319c51d908abcd0397552913b56bc5c676a3"}}
                            """.utf8))
                        }
                        guard url.query == "entityKind=inbound&folder=inbox&mode=download",
                              request.value(forHTTPHeaderField: "X-Attachment-Revision") == "v2.45d9693bf12f2801bc950dcf4996319c51d908abcd0397552913b56bc5c676a3",
                              request.value(forHTTPHeaderField: "X-Attachment-SHA256") == "d67e08ade6e823c063affb00fea95adabffa75cf1a660d8fcea3223d68e8e44d"
                        else { return .init(status: 409, body: Data()) }
                        let tamper = ProcessInfo.processInfo.arguments.contains("--fixture-file-tamper")
                        return .init(status: 200, body: Data((tamper ? "first bytex" : "first bytes").utf8), fileHeaders: [
                            "content-type": "application/octet-stream",
                            "content-length": "11",
                            "x-attachment-revision": "v2.45d9693bf12f2801bc950dcf4996319c51d908abcd0397552913b56bc5c676a3",
                            "content-disposition": "attachment; filename=\"__.txt\"; filename*=UTF-8''%E4%B8%AD%E6%96%87.txt",
                            "content-digest": "sha-256=:1n4IreboI8Bjr/sA/qla2r/6dc8aZg2PzqMiPWjo5E0=:"
                        ])
                    }
                }
                // Synthetic Web #71 Inbox responses at their original fixture clock.
                if ProcessInfo.processInfo.arguments.contains("--fixture-inbound-search") {
                    if url.path == "/api/workspace/mailbox", url.query == "folder=inbox&q=alert" {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","messages":[{"id":"email:incoming-1","folder":"inbox","source":"inbound","inboxCategory":"primary","inboxCategoryOverride":null,"fromName":"Carol","fromEmail":"carol@example.test","toName":"ada","toEmail":"ada@example.test","envelopeRecipient":"ada@example.test","recipientAddressId":"addr","subject":"Inbound alert","preview":"incoming preview","body":"","sentAt":"2026-08-13T13:00:00.000Z","labels":["Inbound","Cloudflare"],"hasAttachments":false,"read":false,"starred":false,"messageId":null,"inReplyTo":null,"references":null,"threadKey":null,"archivedAt":null,"searchSnippet":"Inbound \ue000alert\ue001","searchHitFields":["all"],"entityKind":"inbound","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":40,"query":"alert","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["all"],"metrics":{"inboxCount":3,"sentCount":1,"archiveCount":0,"draftsCount":1,"trashCount":0,"unreadCount":2,"starredCount":2,"queuedCount":0,"delayedCount":0,"failedCount":0,"bouncedCount":0,"complainedCount":0,"staleDeliveryCount":0}}}}"#.utf8))
                    }
                    if url.path == "/api/workspace/mailbox/search", url.query == "folder=inbox&query=alert&filter=all&limit=40",
                       request.value(forHTTPHeaderField: "X-Search-Proof") == nil {
                        if ProcessInfo.processInfo.arguments.contains("--fixture-search-unavailable") {
                            return .init(status: 503, body: Data())
                        }
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"version":1,"folder":"inbox","query":"alert","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"limit":40,"messages":[{"id":"email:incoming-1","entityKind":"inbound","folder":"inbox","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Inbound alert","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":false,"deliveryStatus":null,"revision":"ILWAUIxAnAhFvcU53vL1DpRkVrLQ9jDucpiXAfEMy1s","expiresAt":1700000300,"proof":"sp1.1700000300.ILWAUIxAnAhFvcU53vL1DpRkVrLQ9jDucpiXAfEMy1s.lU3gDpJdtgpuTOaK5zTSHsizzplO-ysXLK4uJlUHiIU"}],"nextCursor":null,"hasMore":false}}}"#.utf8))
                    }
                    if url.path == "/api/workspace/mailbox/search/body",
                       url.query == "folder=inbox&query=alert&filter=all&id=email:incoming-1&entityKind=inbound&domainId=zone&addressId=addr",
                       request.value(forHTTPHeaderField: "X-Search-Proof") == "sp1.1700000300.ILWAUIxAnAhFvcU53vL1DpRkVrLQ9jDucpiXAfEMy1s.lU3gDpJdtgpuTOaK5zTSHsizzplO-ysXLK4uJlUHiIU" {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"version":1,"id":"email:incoming-1","entityKind":"inbound","domainId":"zone","addressId":"addr","folder":"inbox","ownerUserId":"user-1","status":"active","revision":"ILWAUIxAnAhFvcU53vL1DpRkVrLQ9jDucpiXAfEMy1s","expiresAt":1700000300,"body":"incoming body","bodyState":"text"}}"#.utf8))
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("--fixture-typed-sent") {
                    // Replay an expired, synthetic Web #71 exchange at its original fixture clock.
                    if url.path == "/api/workspace/mailbox/search", url.query == "folder=sent&query=book&filter=all&limit=40",
                       request.value(forHTTPHeaderField: "X-Search-Proof") == nil {
                        if ProcessInfo.processInfo.arguments.contains("--fixture-search-unavailable") {
                            return .init(status: 503, body: Data())
                        }
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"version":1,"folder":"sent","query":"book","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"limit":40,"messages":[{"id":"demo-sent","entityKind":"message","folder":"sent","ownerUserId":"fixture","domainId":"zone","addressId":"addr","status":"active","subject":"Search book result","sentAt":"2026-01-01T10:00:00Z","read":true,"starred":false,"deliveryStatus":"submitted","revision":"cy8oMjgP0YGJbSRQIpyfJlEpppBz3M0mNhXVcW8fVJE","expiresAt":1700000300,"proof":"sp1.1700000300.cy8oMjgP0YGJbSRQIpyfJlEpppBz3M0mNhXVcW8fVJE.I0U7fnZu4VDe67nCIBLYhCuRDjGMN4CJSbkHIvs87GI"}],"nextCursor":null,"hasMore":false}}}"#.utf8))
                    }
                    if url.path == "/api/workspace/mailbox/search/body",
                       url.query == "folder=sent&query=book&filter=all&id=demo-sent&entityKind=message&domainId=zone&addressId=addr",
                       request.value(forHTTPHeaderField: "X-Search-Proof") == "sp1.1700000300.cy8oMjgP0YGJbSRQIpyfJlEpppBz3M0mNhXVcW8fVJE.I0U7fnZu4VDe67nCIBLYhCuRDjGMN4CJSbkHIvs87GI" {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"version":1,"id":"demo-sent","entityKind":"message","domainId":"zone","addressId":"addr","folder":"sent","ownerUserId":"fixture","status":"active","revision":"cy8oMjgP0YGJbSRQIpyfJlEpppBz3M0mNhXVcW8fVJE","expiresAt":1700000300,"body":"Typed <b>literal</b> + 旅行","bodyState":"text"}}"#.utf8))
                    }
                    if url.path == "/api/workspace/mailbox", url.query == "folder=sent&q=book" {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"page":{"folder":"sent","section":"sent","category":"all",
                        "filter":"all","deliveryStatus":null,"identityFilter":null,"labelId":null,
                        "limit":40,"query":"book","nextCursor":null,"hasMore":false,"messages":[
                        {"id":"demo-sent","source":"workspace","folder":"sent","entityKind":"message","ownerUserId":"fixture",
                        "fromName":"Demo","fromEmail":"reader@demo.example","toEmail":"desk@juniper.example",
                        "read":true,"subject":"Search book result","sentAt":"2026-01-01T10:00:00Z",
                        "body":"","preview":"Only the preview","deliveryStatus":"submitted","deliveryAttempts":1,
                        "archivedAt":null,"senderAddressId":"addr","starred":false,"toAddresses":[{"email":"desk@juniper.example"}],
                        "ccAddresses":[],"bccAddresses":[{"email":"blind@example.invalid"}]}]}}}
                        """.utf8))
                    }
                    if url.path == "/api/workspace/mailbox", url.query == "folder=sent&status=submitted" {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"page":{"folder":"sent","section":"sent","category":"all",
                        "filter":"all","deliveryStatus":"submitted","identityFilter":null,"labelId":null,
                        "limit":40,"query":"","nextCursor":null,"hasMore":false,"messages":[
                        {"id":"demo-sent","source":"workspace","folder":"sent","entityKind":"message","ownerUserId":"fixture",
                        "fromName":"Demo","fromEmail":"reader@demo.example","toEmail":"desk@juniper.example",
                        "read":true,"subject":"Thanks for holding the book","sentAt":"2026-01-01T10:00:00Z",
                        "body":"","preview":"Only the preview","deliveryStatus":"submitted"}]}}}
                        """.utf8))
                    }
                    if url.path == "/api/workspace/messages/demo-sent/delivery",
                       url.query == "entityKind=message&folder=sent" {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"detail":{"messageId":"demo-sent","ownerUserId":"fixture",
                        "entityKind":"message","folder":"sent","status":"submitted","resultKind":"accepted",
                        "lastEvent":"submission","lastEventAt":"2026-01-01T10:00:00.000Z","events":[
                        {"type":"email.sent","createdAt":"2026-01-01T10:00:01.000Z"},
                        {"type":"submission","createdAt":"2026-01-01T10:00:00.000Z"}]}}}
                        """.utf8))
                    }
                    if url.path == "/api/workspace/messages/demo-sent/attachments/file-1/export" {
                        let revision = "v2." + String(repeating: "a", count: 64)
                        let hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                        if url.query == "entityKind=message&folder=sent&mode=metadata" {
                            return .init(status: 200, body: Data("""
                            {"ok":true,"data":{"version":2,"entityKind":"message","ownerUserId":"fixture","id":"demo-sent",
                            "folder":"sent","attachmentId":"file-1","contentType":"text/plain","filename":"旅行.txt",
                            "size":3,"inline":false,"contentId":null,"disposition":"attachment","state":"ready",
                            "sha256":"\(hash)","exportRevision":"\(revision)"}}
                            """.utf8))
                        }
                        guard url.query == "entityKind=message&folder=sent&mode=download",
                              request.value(forHTTPHeaderField: "X-Attachment-Revision") == revision,
                              request.value(forHTTPHeaderField: "X-Attachment-SHA256") == hash
                        else { return .init(status: 409, body: Data()) }
                        return .init(status: 200, body: Data("abc".utf8), fileHeaders: [
                            "content-type": "application/octet-stream", "content-length": "3",
                            "content-disposition": "attachment; filename=\"__.txt\"; filename*=UTF-8''%E6%97%85%E8%A1%8C.txt",
                            "content-digest": "sha-256=:ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=:",
                            "x-attachment-revision": revision
                        ])
                    }
                    if url.path == "/api/workspace/messages/demo-sent/body",
                       url.query == "entityKind=message&folder=sent" {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"id":"demo-sent","folder":"sent","ownerUserId":"fixture","entityKind":"message",
                        "body":"Typed <b>literal</b> + 旅行","bodyState":"text","attachments":[
                        {"id":"file-1","filename":"旅行.txt","size":3,"contentType":"text/plain","state":"ready",
                        "inline":false,"contentId":null,"disposition":"attachment","downloadUrl":"https://blocked.invalid/never",
                        "sha256":"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}]}}
                        """.utf8))
                    }
                }
                if url.path == "/api/workspace/messages/demo-sent", url.query == nil {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"message":{"id":"demo-sent","source":"workspace","folder":"sent","body":"",
                    "subject":"Thanks for holding the book","sentAt":"2026-01-01T10:00:00Z",
                    "fromEmail":"reader@demo.example","toEmail":"desk@juniper.example",
                    "toAddresses":[{"email":"desk@juniper.example"},{"email":"second@example.invalid"}],
                    "ccAddresses":[{"email":"copy@example.invalid"}],"bccAddresses":[{"email":"blind@example.invalid"}],
                    "deliveryStatus":"submitted","deliveryAttempts":1,"deliveryError":"Hidden provider text"}}}
                    """.utf8))
                }
                if url.path == "/api/workspace/messages/email:demo-inbound/html", url.query == "mode=safe" {
                    return .init(status: 200, body: Data("""
                    <!doctype html>
                    <html lang="zh-CN">
                    <head><style>body {background:url(https://blocked.invalid/never)}</style></head>
                    <body><div class="fm-email-content"><fm-email-html><fm-email-body><p><b>Pickup</b> &amp; <a href="https://blocked.invalid/link">hours</a><img src="/blocked?cid_signature=hidden"></p></fm-email-body></fm-email-html></div></body>
                    </html>
                    """.utf8), htmlUTF8: true)
                }
                if url.path == "/api/workspace/ai/settings/providers" { return await fixture.overview(url) }
                if url.path == "/api/workspace/integrations/mcp" { return try await fixture.auditPage(url) }
                if url.path == "/api/workspace/mail-identities", url.query == nil {
                    return await fixture.savedDirectory()
                }
                if url.path == "/api/workspace/mailbox", let query = url.query, query.contains("identity=") {
                    if query == "folder=inbox&identity=domain:same&limit=20&category=updates&q=label:%22Travel%22" {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","category":"updates",
                        "query":"label:\\"Travel\\"","filter":"all","limit":20,"labelId":null,
                        "identityFilter":{"kind":"domain","id":"same"},"deliveryStatus":null,
                        "messages":[{"id":"email:5","folder":"inbox","source":"inbound","recipientAddressId":"same",
                        "entityKind":"inbound","ownerUserId":"fixture","inboxCategory":"updates","body":"","read":false,
                        "userLabels":[{"id":"label-1","name":"Travel"}],"messageId":"<gate@museum.invalid>",
                        "envelopeRecipient":"desk@books.invalid","subject":"Gate changed","sentAt":"2026-03-01T00:00:00Z"}],
                        "hasMore":false,"nextCursor":null}}}
                        """.utf8))
                    }
                    if query == "folder=drafts&identity=address:same&limit=20" {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"page":{"folder":"drafts","category":"all","query":"","filter":"all","limit":20,
                        "identityFilter":{"kind":"address","id":"same"},"deliveryStatus":null,
                        "messages":[{"id":"draft-1","folder":"drafts","source":"workspace","senderAddressId":"same",
                        "deliveryStatus":"draft","subject":"Arrival time","read":true,"sentAt":"2026-03-01T00:00:00.000Z"}],
                        "hasMore":false,"nextCursor":null}}}
                        """.utf8))
                    }
                    let sent = query == "folder=sent&identity=address:same&limit=20"
                    let next = query == "folder=inbox&identity=domain:same&limit=20&cursor=second"
                    let first = query == "folder=inbox&identity=domain:same&limit=20"
                    let updates = query == "folder=inbox&identity=domain:same&limit=20&category=updates"
                    guard first || next || sent || updates else { return .init(status: 400, body: Data()) }
                    let folder = sent ? "sent" : "inbox"
                    let subject = updates ? "Schedule change" : sent ? "Sent itinerary" : first ? "Rail tickets" : "Museum hours"
                    let link = sent ? "senderAddressId" : "recipientAddressId"
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"page":{"folder":"\(folder)","category":"\(updates ? "updates" : "all")","query":"","filter":"all","limit":20,
                    "identityFilter":{"kind":"\(sent ? "address" : "domain")","id":"same"},"deliveryStatus":null,
                    "messages":[{"id":"\(next ? "email:2" : sent ? "sent-3" : "email:1")","folder":"\(folder)",
                    "source":"\(sent ? "workspace" : "inbound")","\(link)":"same","read":\(sent),
                    "inboxCategory":"\(updates ? "updates" : "primary")",
                    "messageId":\(first ? #""<tickets@museum.invalid>""# : "null"),"envelopeRecipient":"desk@books.invalid",
                    "subject":"\(subject)","body":"Hidden synthetic content","sentAt":"2026-03-03T00:00:00.000Z"}],
                    "hasMore":\(first),"nextCursor":\(first ? #""second""# : "null")}}}
                    """.utf8))
                }
                if url.path == "/api/workspace/mailbox/metrics", let query = url.query {
                    guard ["identity=domain:same", "identity=address:same"].contains(query)
                    else { return .init(status: 400, body: Data()) }
                    let domain = query == "identity=domain:same"
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"metricsScope":{"identityFilter":{"kind":"\(domain ? "domain" : "address")","id":"same"}},
                    "metrics":{"inboxCount":\(domain ? 16 : 3),"unreadCount":\(domain ? 7 : 0),
                    "draftsCount":2,"archiveCount":4,"sentCount":8,"starredCount":1,"trashCount":5}}}
                    """.utf8))
                }
                if url.path == "/api/workspace/messages/email:1/detail", url.query == nil {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"detail":{"messageId":"<tickets@museum.invalid>",
                    "envelopeRecipient":"desk@books.invalid","recipientAddressId":"same",
                    "date":"2026-03-03T00:00:00.000Z","body":"<b>Admit two</b>","html":"Hidden synthetic content"}}}
                    """.utf8))
                }
                if url.path == "/api/workspace/drafts/draft-1", url.query == "active=1" {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"message":{"id":"draft-1","folder":"drafts","source":"workspace",
                    "deliveryStatus":"draft","sentAt":"2026-03-01T00:00:00.000Z","subject":"Arrival time",
                    "senderAddressId":"same","body":"<i>Arriving at noon</i>","bcc":"Hidden synthetic content"}}}
                    """.utf8))
                }
                if url.path == "/api/workspace/mailbox", url.query == "folder=label&limit=20&label=label-2",
                   ProcessInfo.processInfo.arguments.contains("--fixture-message-labels") {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"page":{"folder":"label","query":"","filter":"all","labelId":"label-2",
                    "identityFilter":null,"deliveryStatus":null,"limit":20,"hasMore":false,"nextCursor":null,
                    "messages":[{"id":"email:demo-inbound","folder":"inbox","source":"inbound","starred":true,
                    "userLabels":[{"id":"label-2","name":"Reading"},{"id":"label-1","name":"Travel"}],
                    "subject":"Your library hold is ready","sentAt":"2026-04-02T09:30:00Z"}]}}}
                    """.utf8))
                }
                let label = #"{"id":"label-1","name":"Travel"}"#
                if url.path == "/api/workspace/mailbox", let query = url.query,
                   ["folder=starred&limit=20", "folder=starred&limit=20&cursor=part_2",
                    "folder=label&limit=20&label=label-1",
                    "folder=label&limit=20&label=label-1&q=Arrival&filter=unread",
                    "folder=starred&limit=20&q=Museum&filter=unread"].contains(query) {
                    let labeled = query.hasPrefix("folder=label")
                    let more = query == "folder=starred&limit=20"
                    let message: String
                    let searched = query.hasSuffix("&filter=unread")
                    if searched && labeled {
                        message = ""
                    } else if labeled {
                        message = """
                        {"id":"draft-1","folder":"drafts","source":"workspace","deliveryStatus":"draft",
                        "starred":false,"userLabels":[\(label)],"subject":"Arrival time","body":"Hidden synthetic content",
                        "sentAt":"2026-03-01T00:00:00.000Z"}
                        """
                    } else if more || searched {
                        message = """
                        {"id":"email:1","folder":"inbox","source":"inbound","starred":true,"read":false,
                        "messageId":"<tickets@museum.invalid>","envelopeRecipient":"desk@books.invalid","recipientAddressId":"same",
                        "subject":"Museum tickets","archivedAt":"2026-03-04T00:00:00.000Z",
                        "body":"Hidden synthetic content","sentAt":"2026-03-03T00:00:00.000Z"}
                        """
                    } else {
                        message = """
                        {"id":"sent-2","folder":"sent","source":"workspace","starred":true,
                        "subject":"Ferry receipt","sentAt":"2026-03-02T00:00:00.000Z"}
                        """
                    }
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"page":{"folder":"\(labeled ? "label" : "starred")",
                    "query":"\(searched ? (labeled ? "Arrival" : "Museum") : "")","filter":"\(searched ? "unread" : "all")",
                    "labelId":\(labeled ? #""label-1""# : "null"),"identityFilter":null,"deliveryStatus":null,
                    "limit":20,"messages":[\(message)],"hasMore":\(more),"nextCursor":\(more ? #""part_2""# : "null")}}}
                    """.utf8))
                }
                if url.path == "/api/workspace/blocked-senders", url.query == nil {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"senders":[{"email":"sample@updates.invalid","createdAt":"2026-01-04T00:00:00.000Z"}]}}
                    """.utf8))
                }
                if url.path == "/api/workspace/quarantine" {
                    let older: Bool
                    switch url.query {
                    case nil, "cursor=back_2&direction=previous": older = false
                    case "cursor=more-1&direction=next": older = true
                    default: return .init(status: 400, body: Data())
                    }
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"items":[{"id":"\(older ? "a" : "z")","sender":"Desk <desk@example.invalid>",
                    "subject":"\(older ? "Older notice" : "Recent notice")","timestamp":"2026-01-01T00:00:00.000Z",
                    "quarantinedAt":"2026-01-03T00:00:00.000Z","body":"Hidden quarantine text"}],
                    "previousCursor":\(older ? #""back_2""# : "null"),"nextCursor":\(older ? "null" : #""more-1""#)}}
                    """.utf8))
                }
                if url.path == "/api/workspace/attention" {
                    let acknowledged = await issue.acknowledged
                    let version = await issue.version
                    let subject: String
                    let state: String
                    let kind: String
                    let next: String
                    switch url.query {
                    case "view=pending&limit=20":
                        (subject, state, kind, next) = acknowledged
                            ? ("Desk delivery", "open", "delayed", "null")
                            : ("Book delivery", "open", "failed", #""page_2""#)
                    case "view=pending&limit=20&cursor=page_2":
                        (subject, state, kind, next) = ("Desk delivery", "open", "delayed", "null")
                    case "view=history&limit=20":
                        (subject, state, kind, next) = acknowledged
                            ? ("Book delivery", "acknowledged", "failed", "null")
                            : ("Earlier delivery", "acknowledged", "delayed", "null")
                    case "view=history&limit=20&kind=bounced":
                        (subject, state, kind, next) = ("Earlier bounce", "acknowledged", "bounced", "null")
                    default: return .init(status: 400, body: Data())
                    }
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"notices":[{"id":\(kind == "failed" ? 21 : 20),"version":\(kind == "failed" ? version : 9),
                    "messageId":"demo-sent","kind":"\(kind)","state":"\(state)","subject":"\(subject)",
                    "sender":"reader@demo.example","occurredAt":"2026-01-02T00:00:00.000Z",
                    "acknowledgedAt":"2026-01-03T00:00:00.000Z","closedAt":null,"payloadPreview":"Hidden provider text"}],
                    "nextCursor":\(next),"summary":{"pendingCount":\(acknowledged ? 1 : 2),"snapshot":{"version":\(max(9, version)),"asOf":"2026-01-04T00:00:00.000Z"}}}}
                    """.utf8))
                }
                if url.path == "/api/workspace/trash", url.query == "limit=20&cursor=deleted_2" {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"items":[{"id":"shared","kind":"draft","originalFolder":"drafts",
                    "deletedAt":"2026-01-01T00:00:00.000Z","message":{"id":"shared","source":"workspace",
                    "folder":"drafts","subject":"Museum proposal","sentAt":"2025-12-30T00:00:00Z",
                    "starred":true,"read":true,"bcc":"private@example.invalid"}}],"hasMore":false,"nextCursor":null}}
                    """.utf8))
                }
                if url.path == "/api/workspace/trash", url.query == "limit=20" {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"items":[{"id":"email:11","kind":"inbound","originalFolder":"archive",
                    "deletedAt":"2026-01-03T00:00:00.000Z","message":{"id":"email:11","source":"inbound",
                    "folder":"inbox","archivedAt":"2026-01-02T00:00:00.000Z","subject":"Library return",
                    "sentAt":"2026-01-01T00:00:00Z","starred":false,"read":false,"body":"Hidden synthetic content"}},
                    {"id":"shared","kind":"workspace","originalFolder":"sent","deletedAt":"2026-01-02T00:00:00.000Z",
                    "message":{"id":"shared","source":"workspace","folder":"sent","subject":"Ticket order",
                    "sentAt":"2025-12-28T00:00:00Z","starred":true,"read":true}}],"hasMore":true,"nextCursor":"deleted_2"}}
                    """.utf8))
                }
                if ProcessInfo.processInfo.arguments.contains("--fixture-versioned-draft"),
                   let response = await versions.response(url) { return response }
                let draft = #"{"id":"draft-sample","source":"workspace","folder":"drafts","deliveryStatus":"draft","sentAt":"2026-01-01T00:00:00.000Z","subject":"Library request"}"#
                if url.path == "/api/workspace/mailbox",
                   url.query == "folder=drafts&limit=20&q=subject:%22Library%22&filter=starred" {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"page":{"folder":"drafts","query":"subject:\\"Library\\"","filter":"starred",
                    "category":"all","identityFilter":null,"deliveryStatus":null,"limit":20,
                    "messages":[\(draft.dropLast()),"starred":true}],"hasMore":false,"nextCursor":null}}}
                    """.utf8))
                }
                if url.path == "/api/workspace/mailbox", url.query == "folder=drafts&limit=20" {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"page":{"folder":"drafts","query":"","filter":"all","category":"all",
                    "identityFilter":null,"deliveryStatus":null,"limit":20,"messages":[\(draft)],"hasMore":false,"nextCursor":null}}}
                    """.utf8))
                }
                if url.path == "/api/workspace/drafts/draft-sample", url.query == "active=1" {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"message":\(draft.dropLast()),"starred":true,"body":"<b>Reserve the book</b>",
                    "toEmail":"desk@example.invalid","toAddresses":[{"name":"Hidden synthetic content","email":"desk@example.invalid"},
                    {"name":"","email":"next@example.invalid"}],"cc":"Team <team@example.invalid>",
                    "ccAddresses":[{"name":"Team","email":"team@example.invalid"}],"bcc":"private-copy@example.invalid",
                    "bccAddresses":[{"name":"","email":"private-copy@example.invalid"}]},
                    "html":"hidden HTML","bodyRevision":null,"attachmentRevision":0,"attachments":[]}}
                    """.utf8))
                }
            }
            if url.path == "/api/workspace/attention" { return try await issue.change(request) }
            if url.path == "/api/workspace/drafts", request.httpMethod == "POST" {
                return .init(status: 401, body: Data())
            }
            if url.path == "/api/workspace/labels/label-1/messages" {
                return try await fixture.editArchiveLabel(request)
            }
            if url.path == "/api/workspace/mailbox/mutate", request.httpMethod == "POST" {
                if let response = try await fixture.updateArchive(request) { return response }
                await FixtureReadAudit.shared.record()
                guard request.value(forHTTPHeaderField: "Origin") == origin.url.absoluteString,
                      let bytes = request.httpBody,
                      let payload = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                      let action = payload["action"] as? String, ["read", "unread"].contains(action),
                      payload["ids"] as? [String] == ["email:demo-inbound-second"],
                      let scope = payload["scope"] as? [String: Any], scope["section"] as? String == "inbox",
                      scope["threadScope"] as? String == "selected", scope["identityFilter"] is NSNull
                else { return .init(status: 403, body: Data()) }
                await fixture.setSecondRead(action == "read")
                let receipt: [String: Any] = ["ok": true, "data": ["result": [
                    "summaries": [["id": "email:demo-inbound-second", "source": "inbound", "folder": "inbox",
                                   "read": action == "read", "starred": false, "archivedAt": NSNull()]],
                    "movement": [], "scope": scope, "metricsScope": ["identityFilter": NSNull()]
                ]]]
                return .init(status: 200, body: try JSONSerialization.data(withJSONObject: receipt))
            }
            guard request.httpMethod == "GET" else { return .init(status: 405, body: Data()) }
            let response = try await fixture.get(url)
            return .init(status: response.status, body: response.data)
        }
        return SelfHostedInbox(origin: origin, session: session)
    }
}
#endif

#if FLAREMAIL_OUTBOUND_EDITOR_UI_TEST && DEBUG && targetEnvironment(simulator) && FLAREMAIL_INTERNAL_OUTBOUND
extension SelfHostedInbox {
    /// No user configuration and no network fallback. Review only.
    public static func editorFixture() async throws -> SelfHostedInbox {
        let origin = try SelfHostedOrigin("https://outbound.synthetic.example")
        let fixture = FixtureService(origin: origin)
        let session = try PREPasswordSession(origin: origin.url) { request in
            guard let url = request.url, origin.contains(url) else { throw CancellationError() }
            if url.path == "/api/workspace/session" { return try await fixture.exchange(request) }
            guard request.httpMethod == "GET" else { throw CancellationError() }
            if url.path == "/api/workspace/mail-identities" {
                return .init(status: 200, body: Data("""
                {"ok":true,"data":{"domains":[{"id":"demo","domain_name":"example.invalid","enabled":1,
                "resend_status":"verified","resend_sending_status":"enabled"}],"addresses":[{"id":"one",
                "email":"sender@example.invalid","local_part":"sender","domain_id":"demo","send_enabled":1,
                "lifecycle_status":"active","signature":""}]}}
                """.utf8))
            }
            let response = try await fixture.get(url)
            return .init(status: response.status, body: response.data)
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        await session.useOutboundLedgerForTests(InternalOutboundLedger(directory: folder))
        let model = SelfHostedInbox(origin: origin, session: session)
        await model.signIn(username: "fixture", password: "synthetic-only")
        model.setMailboxEditsEnabled(true)
        return model
    }
}
#endif
