#if (os(macOS) && SWIFT_PACKAGE) || (DEBUG && targetEnvironment(simulator) && (FLAREMAIL_INTERNAL_FIXTURE || FLAREMAIL_SELF_HOSTED_UI_TEST || FLAREMAIL_INTERNAL_FEATURE_UI_TEST || FLAREMAIL_OUTBOUND_EDITOR_UI_TEST))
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

    private struct DenseFlags {
        var read: Bool
        var starred: Bool
        var archived = false
    }
    private var denseFlags: [Int: DenseFlags] = [:]
    private let denseArchiveTime = "2026-11-01T00:00:00Z"

    private func flags(_ index: Int) -> DenseFlags {
        denseFlags[index] ?? .init(read: index.isMultiple(of: 2), starred: index.isMultiple(of: 7))
    }

    // Exercise the production-profile mailbox hierarchy with synthetic data
    // and only the selected-row, confirmed mutation contract; no real service.
    private func denseMailboxResponse(_ url: URL) throws -> ReadOnlyClient.Response? {
        if url.path == "/api/workspace/mailbox", let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            let items = components.queryItems ?? []
            func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
            guard let folder = value("folder"), ["inbox", "archive"].contains(folder) else { return nil }
            guard value("cursor") == nil, value("status") == nil,
                  let category = IdentityMail.Category(rawValue: value("category") ?? "all"),
                  ["all", "unread", "starred"].contains(value("filter") ?? "all") else {
                return .init(status: 400, data: Data())
            }
            let filter = value("filter") ?? "all"
            let query = value("q") ?? ""
            let rows: [[String: Any]] = (1...40).compactMap { index in
                let number = String(format: "%03d", index)
                let rowCategory: IdentityMail.Category = index.isMultiple(of: 2) ? .updates : .primary
                // Keep the first row unread as in the reported screenshot.
                let flags = flags(index)
                let read = flags.read, starred = flags.starred
                let subject = "Synthetic message \(number)"
                guard flags.archived == (folder == "archive"),
                      (category == .all || category == rowCategory),
                      (filter == "all" || filter == "unread" && !read || filter == "starred" && starred),
                      (query.isEmpty || subject.localizedCaseInsensitiveContains(query)) else { return nil }
                return [
                    "id": "email:dense-mail-\(number)", "folder": "inbox", "source": "inbound",
                    "inboxCategory": rowCategory.rawValue, "fromName": "Synthetic Sender \(number)",
                    "fromEmail": "sender-\(number)@mailbox.example", "toEmail": "reader@demo.example",
                    "subject": subject, "preview": "A synthetic preview for message \(number). No real mail.",
                    "body": "", "sentAt": "2026-01-01T10:00:00Z", "read": read, "starred": starred,
                    "archivedAt": flags.archived ? denseArchiveTime as Any : NSNull()
                ]
            }
            let page: [String: Any] = [
                "folder": folder, "section": folder, "category": category.rawValue, "filter": filter, "query": query,
                "identityFilter": NSNull(), "deliveryStatus": NSNull(), "labelId": NSNull(), "limit": 40,
                "nextCursor": NSNull(), "hasMore": false, "messages": rows
            ]
            return .init(status: 200, data: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": page]]))
        }
        let prefix = "/api/workspace/messages/email:dense-mail-"
        let suffix = "/detail"
        if url.path.hasPrefix(prefix), url.path.hasSuffix(suffix), url.query == nil {
            let number = String(url.path.dropFirst(prefix.count).dropLast(suffix.count))
            guard let index = Int(number), (1...40).contains(index), number == String(format: "%03d", index) else { return nil }
            let detail = ["body": "Synthetic body for message \(number).", "envelopeRecipient": "reader@demo.example"]
            return .init(status: 200, data: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["detail": detail]]))
        }
        return nil
    }

    func denseMailboxMutation(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        let denied = PREPasswordSession.Reply(status: 403, body: Data())
        guard active, request.url?.query == nil, request.value(forHTTPHeaderField: "Origin") == origin.url.absoluteString,
              let bytes = request.httpBody, let payload = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              payload.count == 3, let action = payload["action"] as? String,
              let ids = payload["ids"] as? [String], ids.count == 1, let id = ids.first,
              id.hasPrefix("email:dense-mail-"), let index = Int(id.dropFirst("email:dense-mail-".count)),
              (1...40).contains(index), id == "email:dense-mail-" + String(format: "%03d", index),
              let scope = payload["scope"] as? [String: Any], scope["threadScope"] as? String == "selected",
              scope["identityFilter"] is NSNull,
              let folder = scope["section"] as? String, ["inbox", "archive"].contains(folder)
        else { return denied }
        var value = flags(index)
        guard value.archived == (folder == "archive") else { return denied }
        if let category = scope["category"] as? String {
            let expected = index.isMultiple(of: 2) ? "updates" : "primary"
            guard scope.count == 4, folder == "inbox", category == expected else { return denied }
        } else {
            guard scope.count == 3 else { return denied }
        }
        var movement: [[String: String]] = []
        switch action {
        case "read" where !value.read: value.read = true
        case "unread" where value.read: value.read = false
        case "star" where !value.starred: value.starred = true
        case "unstar" where value.starred: value.starred = false
        case "archive" where !value.archived:
            value.archived = true
            movement = [["id": id, "from": "inbox", "to": "archive"]]
        case "unarchive" where value.archived:
            value.archived = false
            movement = [["id": id, "from": "archive", "to": "inbox"]]
        default: return .init(status: 409, body: Data())
        }
        denseFlags[index] = value
        let summary: [String: Any] = [
            "id": id, "source": "inbound", "folder": "inbox", "read": value.read, "starred": value.starred,
            "archivedAt": value.archived ? denseArchiveTime as Any : NSNull()
        ]
        let result: [String: Any] = ["summaries": [summary], "movement": movement, "scope": scope,
                                     "metricsScope": ["identityFilter": NSNull()]]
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
        if ProcessInfo.processInfo.arguments.contains("--fixture-dense-mailbox"),
           let response = try denseMailboxResponse(url) { return response }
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
    private var pages = 0
    private var details = 0
    private var changes = 0
    public var layoutSummary: String { "\(pages)/\(details)/\(changes)" }
    fileprivate func recordLayout(path: String, method: String?) {
        if method != "GET" { changes += 1 }
        else if path == "/api/workspace/mailbox" { pages += 1 }
        else if path.hasSuffix("/detail") { details += 1 }
    }

    private var attempts: [TimeInterval] = []
    public var summary: String {
        guard let first = attempts.first else { return "0" }
        return "\(attempts.count)|\(first)"
    }
    fileprivate func record() { attempts.append(ProcessInfo.processInfo.systemUptime) }
}

// Synthetic schema 50 list, body, metadata and binary vectors from Web #80.
// The display-only Sent header is constructed from that same synthetic row.
private enum ExportFixture {
    static func reply(_ request: URLRequest) -> PREPasswordSession.Reply {
        let denied = PREPasswordSession.Reply(status:404,body:Data())
        guard let url = request.url, request.httpMethod == "GET", request.httpBody == nil else { return denied }
        let pin = request.value(forHTTPHeaderField:"X-Attachment-Revision")
        let digest = request.value(forHTTPHeaderField:"X-Attachment-SHA256")
        func ok(_ json: String) -> PREPasswordSession.Reply { .init(status:200,body:Data(json.utf8)) }
        switch url.path(percentEncoded:true) + (url.query.map { "?" + $0 } ?? "") {
        case "/api/workspace/mailbox?folder=inbox":
            return ok(#"{"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","messages":[{"id":"email:mail-1","folder":"inbox","source":"inbound","inboxCategory":"primary","inboxCategoryOverride":null,"fromName":"sender","fromEmail":"sender@example.test","toName":"owner","toEmail":"owner@example.test","envelopeRecipient":"owner@example.test","recipientAddressId":"addr","subject":"Field notes","preview":"原始邮件已写入 R2，后续可以补充正文解析与预览。","body":"","sentAt":"2026-08-20T00:00:00Z","labels":["Inbound","Cloudflare"],"hasAttachments":true,"read":false,"starred":false,"messageId":"<notes@example.test>","inReplyTo":null,"references":null,"archivedAt":null,"searchHitFields":[],"entityKind":"inbound","ownerUserId":"owner","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":40,"query":"","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,"metrics":{"inboxCount":1,"sentCount":1,"archiveCount":0,"draftsCount":0,"trashCount":0,"unreadCount":1,"starredCount":0,"queuedCount":0,"delayedCount":0,"failedCount":0,"bouncedCount":0,"complainedCount":0,"staleDeliveryCount":0}}},"requestId":"ae1deb85-0c28-464a-892d-bd65d75b376f"}"#)
        case "/api/workspace/mailbox?folder=sent":
            return ok(#"{"ok":true,"data":{"page":{"folder":"sent","section":"sent","messages":[{"id":"mail-1","folder":"sent","source":"workspace","fromName":"Owner","fromEmail":"owner@example.test","senderAddressId":"addr","recipientAddressId":null,"replyToAddresses":[],"toName":"Other","toEmail":"recipient@example.test","subject":"Sent notes","preview":"","body":"","sentAt":"2026-08-20T00:00:01Z","labels":[],"hasAttachments":true,"read":false,"starred":false,"deliveryStatus":null,"deliveryAttempts":0,"deliveryError":"","deliveredAt":null,"deliveryProvider":null,"deliveryProviderMessageId":null,"deliveryResultKind":null,"deliveryRemoteStatus":null,"deliveryResponsePreview":"","deliveryLastEvent":null,"deliveryLastEventAt":null,"deliveryIdempotencyKey":null,"deliveryAttemptStartedAt":null,"messageId":null,"inReplyTo":null,"references":null,"threadKey":null,"archivedAt":null,"searchHitFields":[],"cc":"","bcc":"","toAddresses":[{"name":"","email":"recipient@example.test"}],"ccAddresses":[],"bccAddresses":[],"entityKind":"message","ownerUserId":"owner","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":40,"query":"","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,"metrics":{"inboxCount":1,"sentCount":1,"archiveCount":0,"draftsCount":0,"trashCount":0,"unreadCount":1,"starredCount":0,"queuedCount":0,"delayedCount":0,"failedCount":0,"bouncedCount":0,"complainedCount":0,"staleDeliveryCount":0}}},"requestId":"c4208fa1-9fca-4d57-8d71-c925da39f4a8"}"#)
        case "/api/workspace/messages/email%3Amail-1/detail":
            return ok(#"{"ok":true,"data":{"detail":{"body":"Sample body","rawSize":0,"hasHtml":false,"envelopeRecipient":"owner@example.test","recipientAddressId":"addr","toAddresses":[{"name":"","email":"owner@example.test"}],"ccAddresses":[],"replyTo":[],"date":"2026-08-20T00:00:00Z","messageId":"<notes@example.test>","inReplyTo":null,"references":null,"returnPath":null,"deliveredTo":null,"headers":[],"unsubscribe":null,"authenticationResults":[],"attachments":[{"id":"attachment-1","filename":"合成.png","contentType":"image/png","size":68,"inline":false,"contentId":null,"downloadUrl":"/api/workspace/messages/email%3Amail-1/attachments/attachment-1"}]}},"requestId":"7b4f13a5-a0cc-4182-aa5b-7f0a85b43fb9"}"#)
        case "/api/workspace/messages/mail-1/body?entityKind=message&folder=sent":
            return ok(#"{"ok":true,"data":{"id":"mail-1","entityKind":"message","folder":"sent","ownerUserId":"owner","body":"Sent body","bodyState":"text","attachments":[{"id":"0255a46a-8461-4219-ae17-44ac28e2c0ee","filename":"Proof (1).pdf","contentType":"application/pdf","size":19,"inline":false,"contentId":null,"disposition":"attachment","state":"ready","sha256":"7467b310bdf30a3fda53e2090f9db5aa7ba500200599088d8ed09d49460e71ef","downloadUrl":"/api/workspace/messages/mail-1/attachments/0255a46a-8461-4219-ae17-44ac28e2c0ee"}]},"requestId":"08775bbc-1555-4384-9464-f9c3de1a162f"}"#)
        case "/api/workspace/messages/mail-1":
            return ok(#"{"ok":true,"data":{"message":{"id":"mail-1","folder":"sent","source":"workspace","fromName":"Owner","fromEmail":"owner@example.test","senderAddressId":"addr","recipientAddressId":null,"replyToAddresses":[],"toName":"Other","toEmail":"recipient@example.test","subject":"Sent notes","preview":"","body":"","sentAt":"2026-08-20T00:00:01Z","labels":[],"hasAttachments":true,"read":false,"starred":false,"deliveryStatus":null,"deliveryAttempts":0,"deliveryError":"","deliveredAt":null,"deliveryProvider":null,"deliveryProviderMessageId":null,"deliveryResultKind":null,"deliveryRemoteStatus":null,"deliveryResponsePreview":"","deliveryLastEvent":null,"deliveryLastEventAt":null,"deliveryIdempotencyKey":null,"deliveryAttemptStartedAt":null,"messageId":null,"inReplyTo":null,"references":null,"threadKey":null,"archivedAt":null,"searchHitFields":[],"cc":"","bcc":"","toAddresses":[{"name":"","email":"recipient@example.test"}],"ccAddresses":[],"bccAddresses":[],"entityKind":"message","ownerUserId":"owner","userLabels":[]}}}"#)
        case "/api/workspace/mail-identities":
            return ok(#"{"ok":true,"data":{"addresses":[{"id":"addr","owner_user_id":"owner","domain_id":"domain","email":"owner@example.test","receive_enabled":1,"send_enabled":1,"routing_state":"active","lifecycle_status":"active","deleted_at":null}],"domains":[{"id":"domain","owner_user_id":"owner","domain_name":"example.test","enabled":1}]},"requestId":"1dfe581c-d26b-42c5-aa02-09160d783e82"}"#)
        case "/api/workspace/messages/email%3Amail-1/attachments/attachment-1/export/v4?entityKind=inbound&folder=inbox&ownerUserId=owner&addressId=addr&domainId=domain&mode=metadata":
            guard pin == nil, digest == nil else { return denied }
            return ok(#"{"ok":true,"data":{"version":4,"ownerUserId":"owner","entityKind":"inbound","folder":"inbox","id":"email:mail-1","addressId":"addr","domainId":"domain","status":"active","addressEmail":"owner@example.test","sentAt":"2026-08-20T00:00:00Z","scopeRevision":"7a31b4702dc7a99dd96c058e6de674afa8826ac28587754851f94f403ec4ce89","attachmentId":"attachment-1","filename":"合成.png","contentType":"image/png","size":68,"sha256":"431ced6916a2a21a156e38701afe55bbd7f88969fbbfc56d7fe099d47f265460","inline":false,"contentId":null,"disposition":"attachment","state":"ready","exportRevision":"v4.b70b27de2ca69cfd45887d5a615ecb254a999161ae8892c49f684e7f4af82242"},"requestId":"469a40bf-214a-4a71-9650-dcadac12dbf1"}"#)
        case "/api/workspace/messages/email%3Amail-1/attachments/attachment-1/export/v4?entityKind=inbound&folder=inbox&ownerUserId=owner&addressId=addr&domainId=domain&mode=download":
            guard pin == "v4.b70b27de2ca69cfd45887d5a615ecb254a999161ae8892c49f684e7f4af82242",
                  digest == "431ced6916a2a21a156e38701afe55bbd7f88969fbbfc56d7fe099d47f265460",
                  var data = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=") else { return denied }
            if ProcessInfo.processInfo.arguments.contains("--fixture-file-tamper") { data[0] ^= 1 }
            return .init(status:200,body:data,fileHeaders:[
                "content-type":"application/octet-stream",
                "content-length":"68",
                "content-digest":"sha-256=:QxztaRaiohoVbjhwGv5Vu9f4iWn7v8Vtf+CZ1H8mVGA=:",
                "x-attachment-revision":"v4.b70b27de2ca69cfd45887d5a615ecb254a999161ae8892c49f684e7f4af82242",
                "cache-control":"private, no-store",
                "content-security-policy":"default-src 'none'; sandbox",
                "x-content-type-options":"nosniff",
                "referrer-policy":"no-referrer",
                "content-disposition":"attachment; filename=\"__.png\"; filename*=UTF-8''%E5%90%88%E6%88%90.png"])
        case "/api/workspace/messages/mail-1/attachments/0255a46a-8461-4219-ae17-44ac28e2c0ee/export/v4?entityKind=message&folder=sent&ownerUserId=owner&addressId=addr&domainId=domain&mode=metadata":
            guard pin == nil, digest == nil else { return denied }
            return ok(#"{"ok":true,"data":{"version":4,"ownerUserId":"owner","entityKind":"message","folder":"sent","id":"mail-1","addressId":"addr","domainId":"domain","status":"active","addressEmail":"owner@example.test","sentAt":"2026-08-20T00:00:01Z","scopeRevision":"be6ae2a06183b39432e6c9bef45b59c21af15d9d1a2d9c15499df5f27e33e269","attachmentId":"0255a46a-8461-4219-ae17-44ac28e2c0ee","filename":"Proof (1).pdf","contentType":"application/pdf","size":19,"sha256":"7467b310bdf30a3fda53e2090f9db5aa7ba500200599088d8ed09d49460e71ef","inline":false,"contentId":null,"disposition":"attachment","state":"ready","exportRevision":"v4.2e962c10fe4a66b766c43d4c3ea4a97a9eae2e60a8fd61d829543d63177bfbff"},"requestId":"48514847-321d-49ec-b082-ec96ce6067f7"}"#)
        case "/api/workspace/messages/mail-1/attachments/0255a46a-8461-4219-ae17-44ac28e2c0ee/export/v4?entityKind=message&folder=sent&ownerUserId=owner&addressId=addr&domainId=domain&mode=download":
            guard pin == "v4.2e962c10fe4a66b766c43d4c3ea4a97a9eae2e60a8fd61d829543d63177bfbff",
                  digest == "7467b310bdf30a3fda53e2090f9db5aa7ba500200599088d8ed09d49460e71ef",
                  var data = Data(base64Encoded:"JVBERi0xLjQKJf+hCiUlRU9GCg==") else { return denied }
            if ProcessInfo.processInfo.arguments.contains("--fixture-file-tamper") { data[0] ^= 1 }
            return .init(status:200,body:data,fileHeaders:[
                "content-type":"application/octet-stream",
                "content-length":"19",
                "content-digest":"sha-256=:dGezEL3zCj/aU+IJD521qnulACAFmQiNjtCdSUYOce8=:",
                "x-attachment-revision":"v4.2e962c10fe4a66b766c43d4c3ea4a97a9eae2e60a8fd61d829543d63177bfbff",
                "cache-control":"private, no-store",
                "content-security-policy":"default-src 'none'; sandbox",
                "x-content-type-options":"nosniff",
                "referrer-policy":"no-referrer",
                "content-disposition":"attachment; filename=\"Proof (1).pdf\"; filename*=UTF-8''Proof%20(1).pdf"])
        default: return denied
        }
    }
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
    // Frozen Web #71 synthetic responses, valid only in the disposable fixture session
    // at its original clock. Forty newer active rows arrive after the summary loads.
    nonisolated private static func pagedInboxProof(_ request: URLRequest, url: URL) throws -> PREPasswordSession.Reply {
        let query = "folder=inbox&query=alert&filter=all"
        let search = "/api/workspace/mailbox/search"
        let header = request.value(forHTTPHeaderField: "X-Search-Proof")
        let cursor = "eyJ2ZXJzaW9uIjozLCJmb2xkZXIiOiJpbmJveCIsInNlY3Rpb24iOiJpbmJveCIsInF1ZXJ5IjoiYWxlcnQiLCJmaWx0ZXIiOiJhbGwiLCJjYXRlZ29yeSI6ImFsbCIsImlkZW50aXR5RmlsdGVyIjpudWxsLCJkZWxpdmVyeVN0YXR1cyI6bnVsbCwibGFiZWxJZCI6bnVsbCwidGltZXN0YW1wIjoiMjAyNi0wOC0xNFQxMzowMDowMC4wMDBaIiwiaWQiOiJlbWFpbDpyZWNlbnQtMDAxIiwiZW50aXR5S2luZCI6ImluYm91bmQiLCJtYWMiOiJsa0hYak85M0docEdMLVZuQlNUY1E0SFNOS3EtQTVvWHJQWDBHT20tTkFBIn0"
        if url.path == search, header == nil {
            if url.query == query + "&limit=40&cursor=" + cursor {
                return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"version":1,"folder":"inbox","query":"alert","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"limit":40,"messages":[{"id":"email:incoming-1","entityKind":"inbound","folder":"inbox","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Inbound alert","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":false,"deliveryStatus":null,"revision":"hEH3cc9q1ApxgTi1XFOHhPToVe7PdMxaZFC1jXlsm20","expiresAt":1700000300,"proof":"sp1.1700000300.hEH3cc9q1ApxgTi1XFOHhPToVe7PdMxaZFC1jXlsm20.mTvoofdvjKq-OOQ7rTEHuXPFmMUU7rLPBpQ_1ADR0XM"}],"nextCursor":null,"hasMore":false}}}"#.utf8))
            }
            guard url.query == query + "&limit=40" else { return .init(status: 400, body: Data()) }
            let proofs = [
                "sp1.1700000300.X-AEbuTp0nhYFSnzurVZvl-uXwl77bqGrLGOHXxxG4k.YRJZLjghcWMfs1844F5dENUAPCmqkPxM1E1YMofqkxo",
                "sp1.1700000300.z7911v70nhg_nknGp_64XQVKbI4jxk2u18jFNd2fscc.z_pclkolM2enM1Vw6oRWVEeitmaVNO01TXcPXqtjqh4",
                "sp1.1700000300.j_VIiGLIAdqyo3dm0ht1lxzi7nzWBhBqvX6R24hOFxA.c6hDsYsdSLdVJgr6WQdMACqlNownOh9Jck4XS9C6q1I",
                "sp1.1700000300.fU_6UHvdVNpPGYARn-7WqFbj5BiMURQpUvl6bXc0p6g.IgboFTPjA-AVpZiAfIrN1zCykbLSvJ5ZwL2lDSr2I_w",
                "sp1.1700000300.-pE4XcKmWHJ0h2eFdwNoo5OYIdfcGlOAAeiolXPlGwI.IDzNsmLbRYzTx3EDkHxEone1akYM4HzaGgrItsKPYw4",
                "sp1.1700000300.ympsmPWKBlwG4vkywcs80w0KIOQXoDTwF6lyXJdW7RY.ARyHy22tnX0YjidwcfN0euq89uWAjp8_IeMNJGtT73s",
                "sp1.1700000300.FZlFGuqhZlrw3EJPMwFf5620OAgsCh9hfCvjrm8ZkIY._ni0oBIOwPI6mAMngzxs_k0dPLq3BxeR1Mc8UZdc590",
                "sp1.1700000300.ybKN2Hy_yOIjE4qVxGDLjLbqpzvzTnhtSnEDw5-y5Rw.6FjPEGe9YOm0KyZ6zu8pzti24uw2jco98xsc_DBkPJo",
                "sp1.1700000300.ACIc7b2FEbrEw8fF-FB5wYq3RJpDNp_0Cpr6VP2q10Q.bU2w9WeB_DzgbkvoaO1PVPTrSSFSschg-BosDkUBJwI",
                "sp1.1700000300.B1Fa_4TAzfOx5LBFw9UGhxEJ_Fik6w7XHIIAJb4YRBA.9EX2CiG9WKR0dfTmBZeY_4iMMjXzrOnB60rYbl4DnQw",
                "sp1.1700000300.DroSdGBuHrpmvK2feb09G916whkxivvOuNUiBion5K4.gr-SfBhsOka4sZUxpp6QeSFK6yK78wKr-kqtfUj4_3A",
                "sp1.1700000300.7ATWnsmVuyPgqhd42hekLQwJj2XT1ietzeLHAe5plHM.TzHUsEM-E_4tC8wXaOYY6Nxqhq-QM-bu5edkdpBt1_k",
                "sp1.1700000300.U0ynrhDk2TGm_8TX13PPCRHX2d8P4-j--2eDkwOs7WA.dFV_zfPQxoRt-4xQepSH-btwjOeXF3DWbd0Rkfdk7fk",
                "sp1.1700000300.ORM-TEaXFR43BB9L72xqKEbLivAFC7VZ9GS-AeHD70k.bbmRKbq0Z-ckm7x8w_l3FU10NdZWT7CL0thPzKKTmJ0",
                "sp1.1700000300.Cwe5UWdTj-oxPsCuxFbXY04ffoFOJQc3wWLRuZ140os.Va1tGCI64qMzCvXDFPfpEuYK_dSO8DneLpmGrT3OLrM",
                "sp1.1700000300.HweCV2PCMrgx0ZrRzmDpyp8269XS7FdyPRKGnXUOVlY.b29xYBuvZMz4MdEhhRMg-JGzoSN7BompHYhFWJSmOik",
                "sp1.1700000300.DFWOP53Ge7ZXIcM9Gl_uCjrFu_jsSm1AMkuSXR6z8vU.ioTA3ikau7WpPZ_OD51RL0bCP2cKOc3Mexzbw2k7s8A",
                "sp1.1700000300.4cNryxu-VM_8_aaHonRH98PbqlX5DoJqqNXlKF63BiA.fYQwaWO8DlnCK2BjSLRjOnQVfIdQRhFA3qkDxCL54nA",
                "sp1.1700000300.8XXprz5_bHhpqjKdQThEddcY23ZJWtyokxYvjtantFQ.RGOTxdEPETvgstyY4qoWtTG-Kn24DSdaWabv559GTfo",
                "sp1.1700000300.2OlyGY51jlB8M71ZnBxftAFwEi0YZZfi69Y2uiIDcuI.nwprFUoXEE9QwSAzwWit_5ddsTHCOt0LP5unD0mTFTU",
                "sp1.1700000300.SwB4ecDotGLo1HzBnGv7U7QNY_2l_tkCod17NDbwQSA.DVF8LhTfzs9cQkbyPTu0FSjBVjAaTzPooSshMyEtzfw",
                "sp1.1700000300.2Z6pGglrK_BdOuIcdh5VYGbEBJkihwc4dHcoANCExyc.ql6oa7_BbrB7siuNoPROKkG_E4A4ia-QAlJoUZR1DDQ",
                "sp1.1700000300.pHIdOe8vBZN9WWnIkKC_Kd-bhSPiZMxLw4zZh5m1gBY.wJdVBmD0PUV5wtjZTVrelbGoREH2c-ZV51Uc2Tpwvuo",
                "sp1.1700000300.LNdUAnTTUC_oTH5tozFQO-S7UsQSY00hgvHz90MjmOo.Yq3Ym_jz2uU8QYCUTRxsD1GtgAz_zs4DUFylNAXbxzw",
                "sp1.1700000300.hqb13c3vby5XLdfrG8NpuMrfY1mM5SWi8DAN0CL8ezQ.1czGiyVYhTCVoVEA6d5GubdLaB8reunYsuy5E0m0y4g",
                "sp1.1700000300.FW9jkR-ff7W5bcp5Qi31OoLMF_vdYDv1dR9oHDGZeak.Lwg7BMEeUGDi3Iz_Voj-KwoXMc9yQC8mRLexMHJY4CM",
                "sp1.1700000300.T_Etmt_NrxlStGbTpOHnMuv0pObKr07Qwdjf2vw1NzA.rHE0ZYYyYOqRPdoZYPilB4LkXQ8s6VEobSvVO6Aw5MQ",
                "sp1.1700000300.wrTZhym1BUSvFFKqptyMD9Un6Yv4_raYZamW6KX4zJs.kUT5jhHBjeTlhuHj3UkgQej9Rp6PC3uhk0Wk-eKQ5-U",
                "sp1.1700000300.b_aKiz7rf55cvl_Eeuc4Yf9GZilkG_zv8Hcmok6CoyU.V7JvSw22XPa5BynW7DHcxJMXay2wwtdEb8nz5oq9yXw",
                "sp1.1700000300.6-MsKuD9yf_sKN4qbDN7j9MsbiPsqk01NOAMEJrcykA.TVxJPXTn2Dnwx2vqKDZfo-gQnfPNdhpXtAkAXsjd27g",
                "sp1.1700000300.a_wfKQgwxCvr_DaetWiAd4xwO7jpftFxP-dtl_p-Gic.7VV4xPrAW2iQECabshLpawBIbJKIQVJjz6-rXuzbgmE",
                "sp1.1700000300.7jLMD-XCCRHoCiQT6oqWAFtbRpJAtuFuCn8BFrAKr_0.rouxKGnrCGJ73llW3FtgLMiQp-J2L2C8jR3JrWvfNPM",
                "sp1.1700000300.Bj-xtHT9-0oVCAvcmrmTUNQw8zszMIXTwmG2_hPw8dA.wPqvVArWgfARvqcRwEq_rOYMj9nxxZBkVVP1DFIxwvs",
                "sp1.1700000300.IxnaD5EZIhSOHa3KDKnXaPpev48rXLXnmQKUjG9TVZU.MDXVtKARRpaGkz7ODlGgG5AYmVk0kuu3qeMquGTk8FQ",
                "sp1.1700000300.W8auNHIEyv53e2FGlXC8QZ8IIIige8EJTed0XT98k2Y.jK1lvWV6nDauSZf-XZrgAuTJ1LcmSaRh9Aqy3ICUo4s",
                "sp1.1700000300.4CEvgyAd3GpWsyWBcmx6W_sHp9xmrFuXHlbjjjPRGxk.NQpmJli9pTxyGgzelgmlGc5rCHidVFaZLM-gKum7a6o",
                "sp1.1700000300.1Opj0ZqHUiRk0EBEae1gRjPKT0sCj-yL-6ikUH7Pqpo.xALb686PN05naY4b-J5M6FyShENmmBb2xC_qFm6bZJQ",
                "sp1.1700000300.4B1q6Roi7dgjRwZtlDdso3YH4kW_nmXmScgTRH7jNGk.rEDYYVkJVOM4iPhWWDKRgyji69U2MMxe4Q-lBWrOzSI",
                "sp1.1700000300.3F8sCXdzsjp2N8OMfBMBlqL7rk_wn61E16WWH4B2Qk0.lI1Ka3wSkgbh2xCw6Q7eTxQGVUvcWinvf9Tk96SonME",
                "sp1.1700000300.ceVZh9YYziDGhhbBKT5MmKvYsUSgAFJyFKIVGaJKNyY.FejcCqp_TSa3lRW9Vf0eyXiy9ZzIVxmu6u0WZiPmcG4"
            ]
            let rows: [[String: Any]] = proofs.enumerated().map { index, proof in
                ["id": String(format: "email:recent-%03d", 40 - index), "entityKind": "inbound",
                 "folder": "inbox", "ownerUserId": "user-1", "domainId": "zone", "addressId": "addr",
                 "status": "active", "subject": "Inbound alert", "sentAt": "2026-08-14T13:00:00.000Z",
                 "read": false, "starred": false, "deliveryStatus": NSNull(), "expiresAt": 1_700_000_300,
                 "revision": String(proof.split(separator: ".")[2]), "proof": proof]
            }
            let page: [String: Any] = [
                "version": 1, "folder": "inbox", "query": "alert", "filter": "all", "category": "all",
                "identityFilter": NSNull(), "deliveryStatus": NSNull(), "limit": 40, "messages": rows,
                "hasMore": true, "nextCursor": cursor
            ]
            return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok":true,"data":["page":page]]))
        }
        guard url.path == search + "/body",
              url.query == query + "&id=email:incoming-1&entityKind=inbound&domainId=zone&addressId=addr",
              header == "sp1.1700000300.hEH3cc9q1ApxgTi1XFOHhPToVe7PdMxaZFC1jXlsm20.mTvoofdvjKq-OOQ7rTEHuXPFmMUU7rLPBpQ_1ADR0XM" else { return .init(status: 409, body: Data()) }
        return .init(status: 200, body: Data(#"{"ok":true,"data":{"version":1,"id":"email:incoming-1","entityKind":"inbound","domainId":"zone","addressId":"addr","folder":"inbox","ownerUserId":"user-1","status":"active","revision":"hEH3cc9q1ApxgTi1XFOHhPToVe7PdMxaZFC1jXlsm20","expiresAt":1700000300,"body":"incoming body","bodyState":"text"}}"#.utf8))
    }

    // Frozen cross-folder summaries from Web 758d8f8 with the fixture catalog ID and name.
    nonisolated private static func identityLabelFixture(_ url: URL) -> PREPasswordSession.Reply? {
        let base = "folder=label&identity=domain:zone&limit=20&label=label-1"
        let filter: String
        let query: String
        let indices: [Int]
        switch url.query {
        case base:
            filter = "all"
            query = ""
            indices = [0, 1, 2, 3, 4]
        case base + "&q=subject:%22alert%22":
            filter = "all"
            query = #"subject:\"alert\""#
            indices = [0, 3]
        case base + "&filter=unread":
            filter = "unread"
            query = ""
            indices = [0, 1]
        case base + "&filter=starred":
            filter = "starred"
            query = ""
            indices = [1, 3]
        case base + "&filter=starred&q=subject:%22alert%22":
            filter = "starred"
            query = #"subject:\"alert\""#
            indices = [3]
        default: return nil
        }
        let rows = [
            #"{"id":"email:incoming-1","folder":"inbox","source":"inbound","fromEmail":"carol@example.test","toEmail":"ada@example.test","envelopeRecipient":"ada@example.test","recipientAddressId":"addr","subject":"Inbound alert","body":"","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":false,"archivedAt":null,"entityKind":"inbound","ownerUserId":"user-1","userLabels":[{"id":"label-1","name":"Travel"}]}"#,
            #"{"id":"inbox-z","folder":"inbox","source":"workspace","fromEmail":"zed@example.test","senderAddressId":null,"recipientAddressId":"addr","toEmail":"ada@example.test","subject":"Alpha incident","body":"","sentAt":"2026-08-13T12:00:00.000Z","read":false,"starred":true,"deliveryStatus":null,"archivedAt":null,"entityKind":"message","ownerUserId":"user-1","userLabels":[{"id":"label-1","name":"Travel"}]}"#,
            #"{"id":"inbox-a","folder":"inbox","source":"workspace","fromEmail":"amy@example.test","senderAddressId":null,"recipientAddressId":"addr","toEmail":"ada@example.test","subject":"Routine report","body":"","sentAt":"2026-08-13T11:00:00.000Z","read":true,"starred":false,"deliveryStatus":null,"archivedAt":"2026-08-15T00:00:00.000Z","entityKind":"message","ownerUserId":"user-1","userLabels":[{"id":"label-1","name":"Travel"}]}"#,
            #"{"id":"draft-1","folder":"drafts","source":"workspace","fromEmail":"ada@example.test","senderAddressId":"addr","toEmail":"d@example.test","subject":"Draft alert","body":"","sentAt":"2026-08-13T10:00:00.000Z","read":true,"starred":true,"deliveryStatus":"draft","entityKind":"draft","ownerUserId":"user-1","userLabels":[{"id":"label-1","name":"Travel"}]}"#,
            #"{"id":"sent-1","folder":"sent","source":"workspace","fromEmail":"ada@example.test","senderAddressId":"addr","recipientAddressId":null,"toEmail":"bob@example.test","subject":"Delivery report","body":"","sentAt":"2026-08-13T09:00:00.000Z","read":true,"starred":false,"deliveryStatus":"delivered","archivedAt":null,"entityKind":"message","ownerUserId":"user-1","userLabels":[{"id":"label-1","name":"Travel"}]}"#
        ]
        return .init(status: 200, body: Data("""
        {"ok":true,"data":{"page":{"folder":"label","section":"label","labelId":"label-1",
        "filter":"\(filter)","category":"all","deliveryStatus":null,"identityFilter":{"kind":"domain","id":"zone"},
        "limit":20,"hasMore":false,"nextCursor":null,"query":"\(query)",
        "messages":[\(indices.map { rows[$0] }.joined(separator: ","))]}}}
        """.utf8))
    }

    public static func expiredDraftUIFixture(origin: SelfHostedOrigin) throws -> SelfHostedInbox {
        let organize = OrganizationFixture()
        let inlineReading = InlineReadingFixture()
        let composition = CompositionFixture()
        let restore = RestoreUIFixture()
        let versions = DraftVersionFixture()
        let issue = IssueUIFixture()
        guard origin.url.absoluteString == "https://draft-expiry.synthetic.example"
        else { throw SelfHostedOrigin.Failure.invalidServiceURL }
        let fixture = FixtureService(origin: origin, paginated: true)
        let session = try PREPasswordSession(origin: origin.url, searchNow: { 1_700_000_000 }) { request in
            guard let url = request.url, origin.contains(url) else { return .init(status: 403, body: Data()) }
            if url.path == "/api/workspace/session" { return try await fixture.exchange(request) }
            if ProcessInfo.processInfo.arguments.contains("--fixture-inline-reading"),
               let reply = inlineReading.response(request, tamper: ProcessInfo.processInfo.arguments.contains("--fixture-file-tamper")) {
                return reply
            }
            if ProcessInfo.processInfo.arguments.contains("--fixture-binary-export") {
                return ExportFixture.reply(request)
            }
            if ProcessInfo.processInfo.arguments.contains("--fixture-composition"),
               let reply = await composition.respond(request) { return reply }
            if ProcessInfo.processInfo.arguments.contains("--fixture-organization"),
               let reply = await organize.respond(request) { return reply }
            if ProcessInfo.processInfo.arguments.contains("--fixture-verified-collection"),
               let reply = CollectionUIFixture.reply(request) { return reply }
            if ProcessInfo.processInfo.arguments.contains("--fixture-trash-restore"),
               let reply = await restore.handle(request) { return reply }
            if ProcessInfo.processInfo.arguments.contains("--fixture-layout-audit") {
                await FixtureReadAudit.shared.recordLayout(path: url.path, method: request.httpMethod)
            }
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
                    let base = "/api/workspace/messages/email:mail-1"
                    if url.path == base + "/detail", url.query == "attachmentScope=inbox-v3",
                       ProcessInfo.processInfo.arguments.contains("--fixture-file-unavailable") {
                        return .init(status: 503, body: Data())
                    }
                    if url.path == "/api/workspace/mailbox", url.query == "folder=inbox" {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","messages":[{"id":"email:mail-1","folder":"inbox",
                        "source":"inbound","inboxCategory":"primary","inboxCategoryOverride":null,"fromName":"sender",
                        "fromEmail":"sender@example.test","toName":"owner","toEmail":"owner@example.test","envelopeRecipient":"owner@example.test",
                        "recipientAddressId":"addr","subject":"Field notes","preview":"原始邮件已写入 R2，后续可以补充正文解析与预览。","body":"",
                        "sentAt":"2026-08-20T00:00:00Z","labels":["Inbound","Cloudflare"],"hasAttachments":true,"read":false,"starred":false,
                        "messageId":"<notes@example.test>","inReplyTo":null,"references":null,"archivedAt":null,"searchHitFields":[],
                        "entityKind":"inbound","ownerUserId":"owner","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":40,"query":"",
                        "filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,"metrics":{"inboxCount":1,
                        "sentCount":0,"archiveCount":0,"draftsCount":0,"trashCount":0,"unreadCount":1,"starredCount":0,"queuedCount":0,
                        "delayedCount":0,"failedCount":0,"bouncedCount":0,"complainedCount":0,"staleDeliveryCount":0}}}}
                        """.utf8))
                    }
                    if url.path == base + "/detail", url.query == nil {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"detail":{"body":"Sample body","rawSize":0,"hasHtml":false,"envelopeRecipient":"owner@example.test",
                        "recipientAddressId":"addr","toAddresses":[{"name":"","email":"owner@example.test"}],"ccAddresses":[],"replyTo":[],
                        "date":"2026-08-20T00:00:00Z","messageId":"<notes@example.test>","inReplyTo":null,"references":null,"returnPath":null,
                        "deliveredTo":null,"headers":[],"unsubscribe":null,"authenticationResults":[],"attachments":[{"id":"attachment-1",
                        "filename":"中文.txt","contentType":"text/plain","size":21,"inline":false,"contentId":null,
                        "downloadUrl":"/api/workspace/messages/email%3Amail-1/attachments/attachment-1"}]}}}
                        """.utf8))
                    }
                    if url.path == "/api/workspace/mail-identities", url.query == nil {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"domains":[{"id":"domain","owner_user_id":"owner","domain_name":"example.test","enabled":1}],
                        "addresses":[{"id":"addr","owner_user_id":"owner","domain_id":"domain","email":"owner@example.test","receive_enabled":1,
                        "routing_state":"active","lifecycle_status":"active","deleted_at":null}]}}
                        """.utf8))
                    }
                    if url.path == base + "/detail", url.query == "attachmentScope=inbox-v3" {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"detail":{"inboxScope":{"version":3,"ownerUserId":"owner","id":"email:mail-1","entityKind":"inbound",
                        "folder":"inbox","status":"active","recipientAddressId":"addr","domainId":"domain","envelopeRecipient":"owner@example.test",
                        "sentAt":"2026-08-20T00:00:00Z","messageRevision":"c6a04c2dc5d92b876d4e0554e23a3a46fde937d1d4ff02a66cd5721ab2dbe4bb"},
                        "body":"Sample body","rawSize":0,"hasHtml":false,"envelopeRecipient":"owner@example.test","recipientAddressId":"addr",
                        "toAddresses":[{"name":"","email":"owner@example.test"}],"ccAddresses":[],"replyTo":[],"date":"2026-08-20T00:00:00Z",
                        "messageId":"<notes@example.test>","inReplyTo":null,"references":null,"returnPath":null,"deliveredTo":null,"headers":[],
                        "unsubscribe":null,"authenticationResults":[],"attachments":[{"id":"attachment-1",
                        "inboxRevision":"i3.b4b2c1686694a14e631c4f6d2f35cf5995af22e191e48c32c868070c06278909","filename":"中文.txt",
                        "contentType":"text/plain","size":21,"inline":false,"contentId":null,
                        "downloadUrl":"/api/workspace/messages/email%3Amail-1/attachments/attachment-1"}]}}}
                        """.utf8))
                    }
                    guard url.path == base + "/attachments/attachment-1/export/v3",
                          request.value(forHTTPHeaderField: "X-Inbox-Revision") == "i3.b4b2c1686694a14e631c4f6d2f35cf5995af22e191e48c32c868070c06278909"
                    else { return .init(status: 404, body: Data()) }
                    if url.query == "entityKind=inbound&folder=inbox&mode=metadata" {
                        return .init(status: 200, body: Data("""
                        {"ok":true,"data":{"version":3,"inboxScope":{"version":3,"ownerUserId":"owner","id":"email:mail-1","entityKind":"inbound",
                        "folder":"inbox","status":"active","recipientAddressId":"addr","domainId":"domain","envelopeRecipient":"owner@example.test",
                        "sentAt":"2026-08-20T00:00:00Z","messageRevision":"c6a04c2dc5d92b876d4e0554e23a3a46fde937d1d4ff02a66cd5721ab2dbe4bb"},
                        "inboxRevision":"i3.b4b2c1686694a14e631c4f6d2f35cf5995af22e191e48c32c868070c06278909","ownerUserId":"owner",
                        "id":"email:mail-1","entityKind":"inbound","folder":"inbox","attachmentId":"attachment-1","filename":"中文.txt",
                        "contentType":"text/plain","size":21,"inline":false,"contentId":null,"disposition":"attachment","state":"ready",
                        "sha256":"fab9d3216a99294ef82ae2521e85f4422a11d145f280b7d2d4ecc62d02240d51",
                        "exportRevision":"v3.64185f0d2d9dae32e0fc4190ef24790c61a300b6853e4def06c2c18d3f1efd27"}}
                        """.utf8))
                    }
                    guard url.query == "entityKind=inbound&folder=inbox&mode=download",
                          request.value(forHTTPHeaderField: "X-Attachment-Revision") == "v3.64185f0d2d9dae32e0fc4190ef24790c61a300b6853e4def06c2c18d3f1efd27",
                          request.value(forHTTPHeaderField: "X-Attachment-SHA256") == "fab9d3216a99294ef82ae2521e85f4422a11d145f280b7d2d4ecc62d02240d51"
                    else { return .init(status: 409, body: Data()) }
                    let tamper = ProcessInfo.processInfo.arguments.contains("--fixture-file-tamper")
                    return .init(status: 200, body: Data((tamper ? "合成 <b>text</b>✗" : "合成 <b>text</b>✓").utf8), fileHeaders: [
                        "content-digest": "sha-256=:+rnTIWqZKU74KuJSHoX0QioR0UXygLfS1OzGLQIkDVE=:",
                        "content-disposition": "attachment; filename=\"__.txt\"; filename*=UTF-8''%E4%B8%AD%E6%96%87.txt",
                        "content-length": "21",
                        "content-security-policy": "default-src 'none'; sandbox",
                        "content-type": "application/octet-stream",
                        "x-attachment-revision": "v3.64185f0d2d9dae32e0fc4190ef24790c61a300b6853e4def06c2c18d3f1efd27",
                        "x-inbox-revision": "i3.b4b2c1686694a14e631c4f6d2f35cf5995af22e191e48c32c868070c06278909"
                    ])
                }
                if ProcessInfo.processInfo.arguments.contains("--fixture-identity-proof") {
                    let mailbox = "/api/workspace/mailbox"
                    if url.path == mailbox, let page = identityLabelFixture(url) { return page }
                    if url.path == "/api/workspace/mail-identities", url.query == nil {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"domains":[{"id":"zone","domain_name":"example.test","owner_user_id":"user-1","enabled":1}],"addresses":[{"id":"addr","domain_id":"zone","email":"ada@example.test","owner_user_id":"user-1","lifecycle_status":"active","deleted_at":null}]}}"#.utf8))
                    }
                    if url.path == mailbox + "/metrics", url.query == "identity=domain:zone" {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"metricsScope":{"identityFilter":{"kind":"domain","id":"zone"}},"metrics":{"inboxCount":2,"unreadCount":2,"sentCount":1,"draftsCount":1,"archiveCount":1,"starredCount":5,"trashCount":0}}}"#.utf8))
                    }
                    if url.path == mailbox, url.query == "folder=starred&identity=domain:zone&limit=20" {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"folder":"starred","section":"starred","messages":[{"id":"email:incoming-1","folder":"inbox","source":"inbound","fromEmail":"carol@example.test","toEmail":"ada@example.test","envelopeRecipient":"ada@example.test","recipientAddressId":"addr","subject":"Inbound alert","body":"","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":true,"archivedAt":null,"entityKind":"inbound","ownerUserId":"user-1","userLabels":[]},{"id":"inbox-z","folder":"inbox","source":"workspace","fromEmail":"zed@example.test","senderAddressId":null,"recipientAddressId":"addr","toEmail":"ada@example.test","subject":"Alpha incident","body":"","sentAt":"2026-08-13T12:00:00.000Z","read":false,"starred":true,"deliveryStatus":null,"archivedAt":null,"entityKind":"message","ownerUserId":"user-1","userLabels":[]},{"id":"inbox-a","folder":"inbox","source":"workspace","fromEmail":"amy@example.test","senderAddressId":null,"recipientAddressId":"addr","toEmail":"ada@example.test","subject":"Routine report","body":"","sentAt":"2026-08-13T11:00:00.000Z","read":true,"starred":true,"deliveryStatus":null,"archivedAt":"2026-08-15T00:00:00.000Z","entityKind":"message","ownerUserId":"user-1","userLabels":[]},{"id":"draft-1","folder":"drafts","source":"workspace","fromEmail":"ada@example.test","senderAddressId":"addr","toEmail":"d@example.test","subject":"Draft alert","body":"","sentAt":"2026-08-13T10:00:00.000Z","read":true,"starred":true,"deliveryStatus":"draft","entityKind":"draft","ownerUserId":"user-1","userLabels":[]},{"id":"sent-1","folder":"sent","source":"workspace","fromEmail":"ada@example.test","senderAddressId":"addr","recipientAddressId":null,"toEmail":"bob@example.test","subject":"Delivery report","body":"","sentAt":"2026-08-13T09:00:00.000Z","read":true,"starred":true,"deliveryStatus":"delivered","archivedAt":null,"entityKind":"message","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"","filter":"all","category":"all","identityFilter":{"kind":"domain","id":"zone"},"deliveryStatus":null,"labelId":null}}}"#.utf8))
                    }
                    if url.path == mailbox, url.query == "folder=starred&identity=domain:zone&limit=20&q=subject:%22alert%22" {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"folder":"starred","section":"starred","messages":[{"id":"email:incoming-1","folder":"inbox","source":"inbound","fromEmail":"carol@example.test","toEmail":"ada@example.test","envelopeRecipient":"ada@example.test","recipientAddressId":"addr","subject":"Inbound alert","body":"","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":true,"archivedAt":null,"entityKind":"inbound","ownerUserId":"user-1","userLabels":[]},{"id":"draft-1","folder":"drafts","source":"workspace","fromEmail":"ada@example.test","senderAddressId":"addr","toEmail":"d@example.test","subject":"Draft alert","body":"","sentAt":"2026-08-13T10:00:00.000Z","read":true,"starred":true,"deliveryStatus":"draft","entityKind":"draft","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"subject:\"alert\"","filter":"all","category":"all","identityFilter":{"kind":"domain","id":"zone"},"deliveryStatus":null,"labelId":null}}}"#.utf8))
                    }
                    if url.path == mailbox, url.query == "folder=inbox&identity=domain:zone&limit=20" {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","messages":[],"hasMore":false,"nextCursor":null,"limit":20,"query":"","filter":"all","category":"all","identityFilter":{"kind":"domain","id":"zone"},"deliveryStatus":null,"labelId":null,"searchTotal":0,"searchHitFields":[]}}}"#.utf8))
                    }
                    if url.path == mailbox, url.query == "folder=inbox&identity=domain:zone&limit=20&q=subject:%22alert%22" {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","messages":[{"id":"email:incoming-1","folder":"inbox","source":"inbound","inboxCategory":"primary","fromEmail":"carol@example.test","toEmail":"ada@example.test","envelopeRecipient":"ada@example.test","recipientAddressId":"addr","subject":"Inbound alert","body":"","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":false,"entityKind":"inbound","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"subject:\"alert\"","filter":"all","category":"all","identityFilter":{"kind":"domain","id":"zone"},"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["subject"]}}}"#.utf8))
                    }
                    let scope = "folder=inbox&query=subject:%22alert%22&filter=all&identity=domain:zone"
                    if url.path == mailbox + "/search", url.query == scope + "&limit=40",
                       request.value(forHTTPHeaderField: "X-Search-Proof") == nil {
                        if ProcessInfo.processInfo.arguments.contains("--fixture-search-unavailable") {
                            return .init(status: 503, body: Data())
                        }
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"version":1,"folder":"inbox","query":"subject:\"alert\"","filter":"all","category":"all","identityFilter":{"kind":"domain","id":"zone"},"deliveryStatus":null,"limit":40,"messages":[{"id":"email:incoming-1","entityKind":"inbound","folder":"inbox","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Inbound alert","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":false,"deliveryStatus":null,"revision":"rBR9HQUKHvo96ZV5ZGvH_3E51UN89yTWidUB-SprMRU","expiresAt":1700000300,"proof":"sp1.1700000300.rBR9HQUKHvo96ZV5ZGvH_3E51UN89yTWidUB-SprMRU.CSBgalJNyY1w6jZVXcX2I6anCFQyROaWayBEJYCBoM0"}],"nextCursor":null,"hasMore":false}}}"#.utf8))
                    }
                    if url.path == mailbox + "/search/body",
                       url.query == scope + "&id=email:incoming-1&entityKind=inbound&domainId=zone&addressId=addr",
                       request.value(forHTTPHeaderField: "X-Search-Proof") == "sp1.1700000300.rBR9HQUKHvo96ZV5ZGvH_3E51UN89yTWidUB-SprMRU.CSBgalJNyY1w6jZVXcX2I6anCFQyROaWayBEJYCBoM0" {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"version":1,"id":"email:incoming-1","entityKind":"inbound","domainId":"zone","addressId":"addr","folder":"inbox","ownerUserId":"user-1","status":"active","revision":"rBR9HQUKHvo96ZV5ZGvH_3E51UN89yTWidUB-SprMRU","expiresAt":1700000300,"body":"incoming body","bodyState":"text"}}"#.utf8))
                    }
                }
                // Synthetic Web #71 Inbox responses at their original fixture clock.
                if ProcessInfo.processInfo.arguments.contains("--fixture-inbound-search") {
                    if ProcessInfo.processInfo.arguments.contains("--fixture-search-page-two"),
                       url.path.hasPrefix("/api/workspace/mailbox/search") {
                        return try pagedInboxProof(request, url: url)
                    }
                    if url.path == "/api/workspace/mailbox", url.query == "folder=inbox&q=Alpha" {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","messages":[{"id":"inbox-z","folder":"inbox","source":"workspace","inboxCategory":"primary","fromName":"Zed","fromEmail":"zed@example.test","senderAddressId":null,"recipientAddressId":"addr","toEmail":"ada@example.test","subject":"Alpha incident","preview":"preview z","body":"","sentAt":"2026-08-13T12:00:00.000Z","read":false,"starred":true,"deliveryStatus":null,"entityKind":"message","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":40,"query":"Alpha","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["all"]}}}"#.utf8))
                    }
                    if url.path == "/api/workspace/mailbox/search", url.query == "folder=inbox&query=Alpha&filter=all&limit=40",
                       request.value(forHTTPHeaderField: "X-Search-Proof") == nil {
                        if ProcessInfo.processInfo.arguments.contains("--fixture-search-unavailable") {
                            return .init(status: 503, body: Data())
                        }
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"version":1,"folder":"inbox","query":"Alpha","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"limit":40,"messages":[{"id":"inbox-z","entityKind":"message","folder":"inbox","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Alpha incident","sentAt":"2026-08-13T12:00:00.000Z","read":false,"starred":true,"deliveryStatus":null,"revision":"t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU","expiresAt":1700000300,"proof":"sp1.1700000300.t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU.QoDrxGz7OUggYZgPUxBXJeHSag4v2a15zZiTyzThLTw"}],"nextCursor":null,"hasMore":false}}}"#.utf8))
                    }
                    if url.path == "/api/workspace/mail-identities", url.query == nil,
                       request.value(forHTTPHeaderField: "X-Search-Proof") == nil {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"domains":[{"id":"zone","domain_name":"example.test","owner_user_id":"user-1","enabled":1}],"addresses":[{"id":"addr","domain_id":"zone","email":"ada@example.test","owner_user_id":"user-1","lifecycle_status":"active","deleted_at":null}]}}"#.utf8))
                    }
                    if url.path == "/api/workspace/mailbox/search/body",
                       url.query == "folder=inbox&query=Alpha&filter=all&id=inbox-z&entityKind=message&domainId=zone&addressId=addr",
                       request.value(forHTTPHeaderField: "X-Search-Proof") == "sp1.1700000300.t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU.QoDrxGz7OUggYZgPUxBXJeHSag4v2a15zZiTyzThLTw" {
                        return .init(status: 200, body: Data(#"{"ok":true,"data":{"version":1,"id":"inbox-z","entityKind":"message","domainId":"zone","addressId":"addr","folder":"inbox","ownerUserId":"user-1","status":"active","revision":"t_Eu0oT2YRdg1ISb1NWXvOCDkgOl_4nYlm3dYTZVQqU","expiresAt":1700000300,"body":"body z","bodyState":"text"}}"#.utf8))
                    }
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
                    if ProcessInfo.processInfo.arguments.contains("--fixture-structured-reading") {
                        return .init(status: 200, body: Data("""
                        <!doctype html>
                        <html lang="zh-CN">
                        <head><style>body {background:url(https://blocked.invalid/pixel)}</style></head>
                        <body><div class="fm-email-content"><fm-email-html><fm-email-body>\
                        <h2>Weekly plan</h2><ol><li>Draft<ul><li>Notes</li></ul></li><li>Review</li></ol>\
                        <blockquote><p><a href="https://blocked.invalid/">Check</a></p></blockquote><pre><code>let x = 1</code></pre>\
                        <table><tbody><tr><th>Day</th><th>Task</th></tr><tr><td>Mon</td><td>Read</td></tr></tbody></table>\
                        <img src="/api/example?cid_signature=private" alt="Agenda"><img src="https://blocked.invalid/pixel" alt="https://blocked.invalid">\
                        </fm-email-body></fm-email-html></div></body>
                        </html>
                        """.utf8), htmlUTF8: true)
                    }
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
                // Synthetic Web #71 draft proof at its original fixture clock. No generic detail route for draft-1.
                if url.path == "/api/workspace/mailbox",
                   url.query == "folder=drafts&limit=20&q=subject:%22Library%22&filter=starred" {
                    return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"folder":"drafts","section":"drafts","messages":[{"id":"draft-1","folder":"drafts","source":"workspace","fromName":"Ada","fromEmail":"ada@example.test","senderAddressId":"addr","replyToAddresses":[],"toName":"d","toEmail":"d@example.test","cc":"","bcc":"blind@example.invalid","toAddresses":[{"name":"","email":"d@example.test"}],"ccAddresses":[],"bccAddresses":[{"name":"","email":"blind@example.invalid"}],"subject":"Library request","preview":"继续补充内容…","body":"","html":"","sentAt":"2026-08-13T10:00:00.000Z","labels":["Draft"],"read":true,"starred":true,"deliveryStatus":"draft","hasAttachments":false,"searchSnippet":"Library request","searchHitFields":["subject"],"entityKind":"draft","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"subject:\"Library\"","filter":"starred","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["subject"]}}}"#.utf8))
                }
                if url.path == "/api/workspace/mailbox/search",
                   url.query == "folder=drafts&query=subject:%22Library%22&filter=starred&limit=40",
                   request.value(forHTTPHeaderField: "X-Search-Proof") == nil {
                    if ProcessInfo.processInfo.arguments.contains("--fixture-search-unavailable") {
                        return .init(status: 503, body: Data())
                    }
                    return .init(status: 200, body: Data(#"{"ok":true,"data":{"page":{"version":1,"folder":"drafts","query":"subject:\"Library\"","filter":"starred","category":"all","identityFilter":null,"deliveryStatus":null,"limit":40,"messages":[{"id":"draft-1","entityKind":"draft","folder":"drafts","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Library request","sentAt":"2026-08-13T10:00:00.000Z","read":true,"starred":true,"deliveryStatus":"draft","revision":"FuWqlKGoQ7wwMLCCwyBKVOg8A7uXAZ_G3PG36KdhZ9o","expiresAt":1700000300,"proof":"sp1.1700000300.FuWqlKGoQ7wwMLCCwyBKVOg8A7uXAZ_G3PG36KdhZ9o.OfKgTxggPde_dmB9sQADF3Iwq-NbpWRavAIls4AuGXg"}],"nextCursor":null,"hasMore":false}}}"#.utf8))
                }
                if url.path == "/api/workspace/mailbox/search/body",
                   url.query == "folder=drafts&query=subject:%22Library%22&filter=starred&id=draft-1&entityKind=draft&domainId=zone&addressId=addr",
                   request.value(forHTTPHeaderField: "X-Search-Proof") == "sp1.1700000300.FuWqlKGoQ7wwMLCCwyBKVOg8A7uXAZ_G3PG36KdhZ9o.OfKgTxggPde_dmB9sQADF3Iwq-NbpWRavAIls4AuGXg" {
                    return .init(status: 200, body: Data(#"{"ok":true,"data":{"version":1,"id":"draft-1","entityKind":"draft","domainId":"zone","addressId":"addr","folder":"drafts","ownerUserId":"user-1","status":"active","revision":"FuWqlKGoQ7wwMLCCwyBKVOg8A7uXAZ_G3PG36KdhZ9o","expiresAt":1700000300,"body":"<b>Reserve the book</b>","bodyState":"text"}}"#.utf8))
                }
                if url.path == "/api/workspace/mailbox", url.query == "folder=drafts&limit=20" {
                    return .init(status: 200, body: Data("""
                    {"ok":true,"data":{"page":{"folder":"drafts","query":"","filter":"all","category":"all",
                    "identityFilter":null,"deliveryStatus":null,"limit":20,"section":"drafts","labelId":null,
                    "messages":[\(draft.dropLast()),"entityKind":"draft","ownerUserId":"user-1","body":""}],"hasMore":false,"nextCursor":null}}}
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
                if ProcessInfo.processInfo.arguments.contains("--fixture-dense-mailbox") {
                    return try await fixture.denseMailboxMutation(request)
                }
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
        let inbox = SelfHostedInbox(origin: origin, session: session)
        inbox.restoreRoot = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let arguments = ProcessInfo.processInfo.arguments
        // Each synthetic adopted-file run owns an isolated ledger. A failed
        // run may intentionally retain an unknown operation; a later fixture
        // must never impersonate that prior synthetic draft.
        if arguments.contains("--fixture-unified-compose") && arguments.contains("--fixture-adopted-draft-files") {
            inbox.compositionRoot = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        }
        if arguments.contains("--fixture-composition"),arguments.contains("--fixture-failed-recovery") {
            inbox.compositionRoot = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        }
        if let flag = arguments.firstIndex(of:"--fixture-create-401"), arguments.indices.contains(flag+1),
           let run = UUID(uuidString:arguments[flag+1]) {
            inbox.compositionRoot = FileManager.default.temporaryDirectory.appending(path:run.uuidString)
        }
        #if FLAREMAIL_REAL_V2
        if let flag = arguments.firstIndex(of:"--fixture-real-send-v2"), arguments.indices.contains(flag+1),
           let run = UUID(uuidString:arguments[flag+1]) {
            inbox.compositionRoot = FileManager.default.temporaryDirectory.appending(path:run.uuidString)
        }
        #endif
        return inbox
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && DEBUG
import CryptoKit

#if targetEnvironment(simulator)
extension SelfHostedInbox {
    public func stageSyntheticAttachment(window: UUID) {
        let adopted = ProcessInfo.processInfo.arguments.contains("--fixture-adopted-draft-files")
        guard adopted || ProcessInfo.processInfo.arguments.contains("--fixture-draft-files"),
              origin.url.absoluteString == "https://draft-expiry.synthetic.example" else { return }
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
            defer { try? FileManager.default.removeItem(at:root) }
            let name = adopted ? "picked.txt" : "sample.bin"
            let url = root.appending(path:name)
            let bytes = adopted ? Data("Synthetic selected text.".utf8) : Data([0,255,1,0,17])
            try bytes.write(to:url,options:.withoutOverwriting)
            let data = try DraftFileImport.snapshot(url)
            prepareFileReview(.add(name,adopted ? "text/plain" : "application/octet-stream",data),window:window)
        } catch { return }
    }
}
#endif

private actor CompositionFixture {
    private let fileID = "fd912079-fa8c-4877-ba65-342ad97a7c28"
    private var fileReceipt: (op:String,hash:String,data:Data)?
    private var fileTime = "2026-08-19T00:00:00Z"
    private var fileCounter = ProcessInfo.processInfo.arguments.contains("--fixture-draft-files-preview") ? 2 : 0
    private var fileName: String?
    private var fileRevision: String { String(repeating:String(fileCounter),count:64) }
    private struct FixtureDraftFile {
        let id, name, mime: String
        let bytes: Data
        var pin: [String:Any] {
            ["id":id,"filename":name,"size":bytes.count,"contentType":mime,"sha256":CreateProof.sum(bytes)]
        }
    }
    private var previewFixture: Bool { ProcessInfo.processInfo.arguments.contains("--fixture-draft-files-preview") }
    private var exportFiles: [FixtureDraftFile] {
        if previewFixture {
            let png = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAAGUlEQVR4nGNwaDjwnxLMMGrAqAGjBgwXAwAJj38fXDYR2wAAAABJRU5ErkJggg==")!
            return [.init(id:"fd912079-fa8c-4877-ba65-342ad97a7c29",name:"sample.txt",mime:"text/plain",bytes:Data("Synthetic verified text.".utf8)),
                    .init(id:"fd912079-fa8c-4877-ba65-342ad97a7c30",name:"sample.png",mime:"image/png",bytes:png)]
        }
        guard let fileName else { return [] }
        return [.init(id:fileID,name:fileName,mime:"application/octet-stream",bytes:Data([0,255,1,0,17]))]
    }
    private var filePins: [[String:Any]] { exportFiles.map(\.pin) }

    private func files(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        let invalid = PREPasswordSession.Reply(status:409,body:Data())
        guard !previewFixture else { return invalid }
        if request.httpMethod == "GET", let r = fileReceipt,
           request.url?.query == "entityKind=draft&folder=drafts&id=draft-1",
           request.value(forHTTPHeaderField:"X-Composition-Operation-Id") == r.op,
           request.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == r.hash {
            return .init(status:200,body:r.data)
        }
        guard request.httpMethod == "POST", request.url?.query == nil,
              request.value(forHTTPHeaderField:"Content-Type") == "application/octet-stream",
              let frame = request.httpBody, frame.count >= 4 else { return invalid }
        let n = frame.prefix(4).reduce(0) { $0*256+Int($1) }
        guard n <= 16384, frame.count >= n+4 else { return invalid }
        let fields = try checkedWireObject(frame.subdata(in:4..<(4+n)))
        let tail = frame.dropFirst(4+n)
        guard let op = fields["operationId"] as? String, let issued = Int(op.prefix(10)),
              fields["expectedUpdatedAt"] as? String == fileTime, fields["revision"] as? String == fileRevision,
              fields["attachmentRevision"] as? Int == fileCounter, fields["attachments"] as? NSArray == filePins as NSArray,
              let change = fields["change"] as? [String:Any], let action = change["action"] as? String else { return invalid }
        switch (fileCounter,action) {
        case (0,"add") where tail.elementsEqual([0,255,1,0,17]) && change["filename"] as? String == "sample.bin":
            fileName = "sample.bin"
        case (1,"rename") where tail.isEmpty && change["attachmentId"] as? String == fileID && change["filename"] as? String == "revised.bin":
            fileName = "revised.bin"
        case (2,"remove") where tail.isEmpty && change["attachmentId"] as? String == fileID:
            fileName = nil
        default: return invalid
        }
        fileCounter += 1
        let format = ISO8601DateFormatter()
        format.formatOptions.insert(.withFractionalSeconds)
        fileTime = format.string(from:Date())
        let sum = CreateProof.sum(frame)
        let receipt: [String:Any] = ["version":1,"action":action,"ownerUserId":"owner","folder":"drafts",
            "id":"draft-1","entityKind":"draft","outcome":"committed","operationId":op,"requestSha256":sum,
            "updatedAt":fileTime,"attachmentId":fileID,"attachmentRevision":fileCounter,
            "bodyRevision":NSNull(),"expiresAt":issued+86400]
        let data = try JSONSerialization.data(withJSONObject:["ok":true,"requestId":"ui","data":["operation":receipt]])
        fileReceipt = (op,sum,data)
        return fileCounter == 1 ? .init(status:503,body:Data()) : .init(status:200,body:data)
    }

    private var adoptedFilesFixture: Bool { ProcessInfo.processInfo.arguments.contains("--fixture-adopted-draft-files") }
    private var adoptedFileName: String?
    private var adoptedFileReceipt: (operation:String,hash:String,bytes:Data)?
    private let adoptedFileBytes = Data("Synthetic selected text.".utf8)
    private var adoptedFilePins: [[String:Any]] {
        adoptedFileName.map { [FixtureDraftFile(id:fileID,name:$0,mime:"text/plain",bytes:adoptedFileBytes).pin] } ?? []
    }

    private func adoptedFileResponse(_ request: URLRequest) -> PREPasswordSession.Reply? {
        guard adoptedFilesFixture, ProcessInfo.processInfo.arguments.contains("--fixture-unified-compose"),
              let url = request.url else { return nil }
        let path = "/api/workspace/composition/v1"
        guard [path+"/attachments",path+"/attachments/export"].contains(url.path) else { return nil }
        let invalid = PREPasswordSession.Reply(status:409,body:Data())
        let draftID = "c9f134cd-1329-4166-8819-1ca5a0b90560"
        if url.path == path+"/attachments",request.httpMethod == "GET" {
            guard url.query == "entityKind=draft&folder=drafts&id="+draftID,
                  request.httpBody == nil,let receipt = adoptedFileReceipt,
                  request.value(forHTTPHeaderField:"X-Composition-Operation-Id") == receipt.operation,
                  request.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == receipt.hash
            else { return invalid }
            return .init(status:200,body:receipt.bytes)
        }
        guard request.httpMethod == "POST",url.query == nil,let body = request.httpBody,
              let receipt = unifiedReceipt,let root = try? strictWireObject(receipt),
              let operation = (root["data"] as? [String:Any])?["operation"] as? [String:Any],
              let counter = operation["attachmentRevision"] as? Int else { return invalid }
        func matches(_ fields: [String:Any]) -> Bool {
            fields["ownerUserId"] as? String == "owner" &&
            fields["target"] as? [String:String] == ["entityKind":"draft","id":draftID,"folder":"drafts","addressId":"addr","domainId":"domain"] &&
            fields["revision"] as? String == unifiedRevision && fields["expectedUpdatedAt"] as? String == operation["updatedAt"] as? String &&
            fields["bodyRevision"] as? NSObject == operation["bodyRevision"] as? NSObject &&
            fields["attachmentRevision"] as? Int == counter && fields["attachments"] as? NSArray == adoptedFilePins as NSArray
        }
        let common: Set<String> = ["ownerUserId","target","revision","expectedUpdatedAt","bodyRevision","attachmentRevision","attachments"]
        if url.path == path+"/attachments/export" {
            guard request.value(forHTTPHeaderField:"Content-Type") == "application/json",
                  request.value(forHTTPHeaderField:"Range") == nil,
                  let fields = try? strictWireObject(body),Set(fields.keys) == common.union(["attachmentId"]),matches(fields),
                  fields["attachmentId"] as? String == fileID,let name = adoptedFileName,
                  let disposition = DraftFileExport.disposition(name) else { return invalid }
            return .init(status:200,body:adoptedFileBytes,fileHeaders:[
                "content-type":"application/octet-stream","content-length":String(adoptedFileBytes.count),"content-disposition":disposition,
                "content-digest":"sha-256=:\(Data(SHA256.hash(data:adoptedFileBytes)).base64EncodedString()):",
                "x-attachment-id":fileID,"x-attachment-revision":"d1."+unifiedRevision,
                "cache-control":"private, no-store","x-content-type-options":"nosniff",
                "content-security-policy":"default-src 'none'; sandbox","referrer-policy":"no-referrer"])
        }
        guard request.value(forHTTPHeaderField:"Content-Type") == "application/octet-stream",body.count >= 4 else { return invalid }
        let n = body.prefix(4).reduce(0) { $0*256+Int($1) }
        guard n > 0,n <= 16384,body.count >= n+4,
              let fields = try? strictWireObject(body.subdata(in:4..<(4+n))),
              Set(fields.keys) == common.union(["operationId","change"]),matches(fields),
              let op = fields["operationId"] as? String,let issued = Int(op.prefix(10)),
              let change = fields["change"] as? [String:Any],let action = change["action"] as? String,
              let prior = (operation["updatedAt"] as? String).flatMap(MailSummaryTimestamp.parse)
        else { return invalid }
        let payload = body.dropFirst(4+n), next: String?
        switch (counter,action) {
        case (0,"add") where adoptedFileName == nil && payload.elementsEqual(adoptedFileBytes) &&
             Set(change.keys) == ["action","filename","contentType","size","sha256"] &&
             change["filename"] as? String == "picked.txt" && change["contentType"] as? String == "text/plain" &&
             change["size"] as? Int == adoptedFileBytes.count && change["sha256"] as? String == CreateProof.sum(adoptedFileBytes):
            next = "picked.txt"
        case (1,"rename") where adoptedFileName == "picked.txt" && payload.isEmpty &&
             Set(change.keys) == ["action","attachmentId","filename"] && change["attachmentId"] as? String == fileID &&
             change["filename"] as? String == "renamed.txt":
            next = "renamed.txt"
        case (2,"remove") where adoptedFileName == "renamed.txt" && payload.isEmpty &&
             Set(change.keys) == ["action","attachmentId"] && change["attachmentId"] as? String == fileID:
            next = nil
        default: return invalid
        }
        let format = ISO8601DateFormatter();format.formatOptions.insert(.withFractionalSeconds)
        let hash = CreateProof.sum(body)
        let response: [String:Any] = ["ok":true,"requestId":"ui","data":["operation":[
            "version":1,"action":action,"outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts",
            "id":draftID,"operationId":op,"requestSha256":hash,"updatedAt":format.string(from:max(Date(),prior.addingTimeInterval(1))),
            "bodyRevision":operation["bodyRevision"] ?? NSNull(),"attachmentRevision":counter+1,
            "attachmentId":fileID,"expiresAt":issued+86400]]]
        guard let bytes = try? JSONSerialization.data(withJSONObject:response) else { return invalid }
        adoptedFileName = next
        adoptedFileReceipt = (op,hash,bytes)
        unifiedRevision = hash;unifiedReceipt = bytes
        return counter == 0 ? .init(status:503,body:Data()) : .init(status:200,body:bytes)
    }

    private var creationReceipts: [String:(hash:String,json:String,kind:DraftLineageKind?)] = [:]
    private var unifiedInitial: Data?
    private var unifiedReceipt: Data?
    private var unifiedRevision = "5c2744c84f93931242ce3aef413955f48c202c1d525a649c4168daafb89d7141"
    #if FLAREMAIL_REAL_V2
    private var realExpectedConfirmation: Data?
    private var realSendReceipt: (proof:RealSendProof,bytes:Data)?
    private var unifiedKind: DraftLineageKind?
    private var durableCreationFixture: Bool {
        ["--fixture-durable-create-active","--fixture-durable-create-inactive","--fixture-durable-create-unavailable",
         "--fixture-durable-create-prior"].contains(where: { ProcessInfo.processInfo.arguments.contains($0) })
    }
    private var durableSenderReads = 0
    // Faithful synthetic competing-window reservation: while A is
    // rechecking its sender before any create POST, B has already committed
    // an entirely separate exact request and owns this isolated ledger.
    private func seedPriorCreation() async -> Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("--fixture-durable-create-prior"), creationReceipts.isEmpty,
              let flag = arguments.firstIndex(of:"--fixture-real-send-v2"), arguments.indices.contains(flag+1),
              let run = UUID(uuidString:arguments[flag+1]),
              let origin = try? SelfHostedOrigin("https://draft-expiry.synthetic.example") else { return false }
        let issued = Int(Date().timeIntervalSince1970), operation = String(issued)+"."+UUID().uuidString.lowercased()
        let root = FileManager.default.temporaryDirectory.appending(path:run.uuidString)
        let fields: [String:Any] = ["ownerUserId":"owner","operationId":operation,
            "from":["addressId":"addr","domainId":"domain","name":"Owner","email":"owner@example.test","revision":String(repeating:"a",count:64)],
            "subject":"Separate previous draft","body":"Separate previous message",
            "to":[["name":"","email":"previous@example.test"]],"cc":[] as [[String:String]],"bcc":[] as [[String:String]]]
        guard let bytes = try? JSONSerialization.data(withJSONObject:fields,options:[.sortedKeys,.withoutEscapingSlashes])
        else { return false }
        let proof = CreateProof(operation:operation,hash:CreateProof.sum(bytes))
        let format = ISO8601DateFormatter();format.formatOptions.insert(.withFractionalSeconds)
        let json: [String:Any] = ["ok":true,"requestId":"ui","data":["operation":["version":1,"action":"create",
            "outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts",
            "id":"c9f134cd-1329-4166-8819-1ca5a0b90560","operationId":proof.operation,"requestSha256":proof.hash,
            "updatedAt":format.string(from:Date()),"bodyRevision":NSNull(),"attachmentRevision":0,"expiresAt":issued+86400]]]
        guard let receipt = try? JSONSerialization.data(withJSONObject:json),
              let text = String(data:receipt,encoding:.utf8) else { return false }
        do {
            try await MainActor.run {
                let ledger = try OperationLedger<CreateProof>(origin:origin.url,owner:"owner",root:root)
                guard try ledger.load() == nil else { throw PREPasswordSession.Failure.denied }
                try ledger.reserve(proof)
            }
        } catch { return false }
        creationReceipts[operation] = (proof.hash,text,.manual)
        unifiedInitial = bytes; unifiedReceipt = receipt; unifiedKind = .manual
        return true
    }

    private func realDurableCreationResponse(_ request: URLRequest) -> PREPasswordSession.Reply {
        let invalid = PREPasswordSession.Reply(status:404,body:Data())
        guard ProcessInfo.processInfo.arguments.contains("--fixture-real-send-v2"), durableCreationFixture,
              !ProcessInfo.processInfo.arguments.contains("--fixture-durable-create-unavailable"),
              let origin = try? SelfHostedOrigin("https://draft-expiry.synthetic.example"),
              let route = try? DraftLineageSessionTransport.inspect(request,origin:origin),
              case .recovery(let proof) = route,
              let record = creationReceipts[proof.operation], record.hash == proof.hash,
              let kind = record.kind, kind != .unknown,
              let raw = try? strictWireObject(Data(record.json.utf8)),
              let operation = (raw["data"] as? [String:Any])?["operation"] as? [String:Any],
              operation["ownerUserId"] as? String == "owner",
              operation["operationId"] as? String == proof.operation,
              operation["requestSha256"] as? String == proof.hash,
              let id = operation["id"] as? String else { return invalid }
        let availability = ProcessInfo.processInfo.arguments.contains("--fixture-durable-create-inactive") ? "not-active" : "active"
        return realFixtureJSON(["ok":true,"requestId":"ui","data":["version":1,"action":"draft-lineage-create",
            "outcome":"committed","ownerUserId":"owner","id":id,"operationId":proof.operation,
            "requestSha256":proof.hash,"kind":kind.rawValue,"draftAvailability":availability]])
    }
    private var unifiedFilePins: [[String:Any]] {
        forwardCopyFixture ? forwardCopied : adoptedFilesFixture ? adoptedFilePins : []
    }

    private func realFixtureJSON(_ value: [String:Any]) -> PREPasswordSession.Reply {
        guard let bytes = try? JSONSerialization.data(withJSONObject:value) else { return .init(status:409,body:Data()) }
        return .init(status:200,body:bytes)
    }

    private func realLineageResponse(_ request: URLRequest) -> PREPasswordSession.Reply {
        let invalid = PREPasswordSession.Reply(status:409,body:Data())
        guard ProcessInfo.processInfo.arguments.contains("--fixture-real-send-v2"),
              let origin = try? SelfHostedOrigin("https://draft-expiry.synthetic.example"),
              let route = try? DraftLineageSessionTransport.inspect(request,origin:origin),
              case .classification(let owner,let target,let revision) = route,
              let receipt = unifiedReceipt, let root = try? strictWireObject(receipt),
              let operation = (root["data"] as? [String:Any])?["operation"] as? [String:Any],
              let id = operation["id"] as? String, owner == "owner",
              target.fields == ["entityKind":"draft","id":id,"folder":"drafts","addressId":"addr","domainId":"domain"],
              revision == unifiedRevision, let kind = unifiedKind else { return invalid }
        let classified = ProcessInfo.processInfo.arguments.contains("--fixture-real-send-lineage-unknown") ? DraftLineageKind.unknown : kind
        return realFixtureJSON(["ok":true,"requestId":"ui","data":["version":1,"action":"draft-lineage",
            "ownerUserId":owner,"target":target.fields,"revision":revision,"kind":classified.rawValue]])
    }

    // Current list projection of an actual synthetic committed draft. This
    // supplies the same exact current coordinates after closing the composer.
    private func realReopenedDraftList() -> PREPasswordSession.Reply? {
        guard ProcessInfo.processInfo.arguments.contains("--fixture-real-send-v2"),
              !ProcessInfo.processInfo.arguments.contains("--fixture-durable-create-inactive"),
              let receipt = unifiedReceipt, let raw = try? strictWireObject(receipt),
              let operation = (raw["data"] as? [String:Any])?["operation"] as? [String:Any],
              let initial = unifiedInitial, let draft = try? strictWireObject(initial),
              let id = operation["id"] as? String, let date = operation["updatedAt"] as? String,
              let title = draft["subject"] as? String,
              var root = try? strictWireObject(Data(draftsDC.utf8)), var data = root["data"] as? [String:Any],
              var page = data["page"] as? [String:Any], var row = (page["messages"] as? [[String:Any]])?.first
        else { return nil }
        row["id"] = id; row["subject"] = title; row["sentAt"] = date
        page["messages"] = [row]; data["page"] = page; root["data"] = data
        return realFixtureJSON(root)
    }

    // Synthetic-only in-process response fixture. No provider, network or
    // credentials. The final review hashes actual frozen fixture roles/text.
    private func realSendResponse(_ request: URLRequest) -> PREPasswordSession.Reply {
        let invalid = PREPasswordSession.Reply(status:409,body:Data())
        guard ProcessInfo.processInfo.arguments.contains("--fixture-real-send-v2"),
              let origin = try? SelfHostedOrigin("https://draft-expiry.synthetic.example"),
              let route = try? RealSendTransport.inspect(request,origin:origin) else { return .init(status:404,body:Data()) }
        func encoded(_ value: [String:Any]) -> PREPasswordSession.Reply {
            guard let bytes = try? JSONSerialization.data(withJSONObject:["ok":true,"requestId":"ui","data":value]) else { return invalid }
            return .init(status:200,body:bytes)
        }
        switch route.kind {
        case .capability:
            if ProcessInfo.processInfo.arguments.contains("--fixture-real-send-unavailable") { return .init(status:503,body:Data()) }
            return encoded(["version":2,"action":"real-send","simulation":false,"available":true])
        case .preflight:
            guard let bytes = request.httpBody, let input = try? strictWireObject(bytes),
                  let original = unifiedInitial, let draft = try? strictWireObject(original),
                  let saved = unifiedReceipt, let entry = try? strictWireObject(saved),
                  let committed = (entry["data"] as? [String:Any])?["operation"] as? [String:Any],
                  let id = committed["id"] as? String, let op = route.operation,
                  route.draftID == id, route.owner == "owner", input["revision"] as? String == unifiedRevision,
                  input["expectedUpdatedAt"] as? String == committed["updatedAt"] as? String,
                  input["bodyRevision"] as? NSObject == committed["bodyRevision"] as? NSObject,
                  input["attachmentRevision"] as? Int == committed["attachmentRevision"] as? Int,
                  input["attachmentIds"] as? [String] == unifiedFilePins.compactMap({ $0["id"] as? String }),
                  let kind = unifiedKind, kind.allowsRealReview,
                  let rawSubject = draft["subject"] as? String, let rawBody = draft["body"] as? String,
                  let to = draft["to"] as? [[String:String]], let cc = draft["cc"] as? [[String:String]], !to.isEmpty,
                  input["to"] as? [[String:String]] == to, input["cc"] as? [[String:String]] == cc,
                  realSendReceipt == nil else { return invalid }
            // Source drafts have no Bcc field; the selection exposes false.
            let bcc = draft["bcc"] as? [[String:String]] ?? []
            guard input["bcc"] as? [[String:String]] == bcc else { return invalid }
            let subject = rawSubject.trimmingCharacters(in:.whitespacesAndNewlines), body = rawBody.trimmingCharacters(in:.whitespacesAndNewlines)
            let parent = draft["inReplyTo"] as? String, references = draft["references"] as? String
            let identity = String(repeating:"b",count:64), payload = String(repeating:"c",count:64), objects = String(repeating:"d",count:64)
            let text = body + "\n\nSynthetic signature", message = "<\(op)@example.test>"
            func role(_ values: [[String:String]]) -> [String?] { [String(values.count)] + values.flatMap{ [$0["name"],$0["email"]] } }
            var frames: [String?] = ["flaremail-confirmed-real-v2","owner",op,"draft",id,"drafts","addr","domain",unifiedRevision,identity,"Owner","owner@example.test"]
            for people in [to,cc,bcc,[]] { frames += role(people) }
            frames += [subject,text,message,parent,references,String(unifiedFilePins.count)]
            for pin in unifiedFilePins {
                guard let id = pin["id"] as? String, let name = pin["filename"] as? String,
                      let mime = pin["contentType"] as? String, let size = pin["size"] as? Int,
                      let sha = pin["sha256"] as? String else { return invalid }
                frames += [id,name,mime,String(size),sha]
            }
            frames += [payload,objects]
            var framed = Data()
            for value in frames {
                if let value { framed.append(Data("\(value.utf8.count):".utf8));framed.append(Data(value.utf8)) }
                else { framed.append(Data("-:".utf8)) }
            }
            let digest = SHA256.hash(data:framed).map { String(format:"%02x",$0) }.joined()
            var confirm = Data(bytes.dropLast());confirm.append(Data(",\"confirm\":true,\"previewSha256\":\"\(digest)\"}".utf8));realExpectedConfirmation = confirm
            return encoded(["preview":["version":2,"simulation":false,"ownerUserId":"owner","entityKind":"draft","id":id,"folder":"drafts","addressId":"addr","domainId":"domain","revision":unifiedRevision,"identityRevision":identity,"operationId":op,"from":["name":"Owner","email":"owner@example.test"],"to":to,"cc":cc,"bccCount":bcc.count,"replyTo":[],"subject":subject,"text":text,"messageId":message,"inReplyTo":parent as Any? ?? NSNull(),"references":references as Any? ?? NSNull(),"attachments":unifiedFilePins,"payloadSha256":payload,"objectPinsSha256":objects,"previewSha256":digest]])
        case .confirmation:
            guard realSendReceipt == nil, request.httpBody == realExpectedConfirmation,
                  let op = route.operation, let id = route.draftID, let hash = route.requestSHA, let preview = route.previewSHA else { return invalid }
            realExpectedConfirmation = nil
            let proof = RealSendProof(scope:RealSendWire.scope(origin,"owner"),operation:op,hash:hash,draftID:id,previewHash:preview,owner:"owner",addressID:"addr",domainID:"domain")
            guard proof.valid, route.matches(proof,origin:origin,owner:"owner") else { return invalid }
            let time = "2026-12-29T00:00:00.000Z"
            let response = encoded(["operation":["version":2,"action":"real-send","simulation":false,"ownerUserId":"owner","entityKind":"draft","folder":"drafts","id":id,"operationId":op,"requestSha256":hash,"previewSha256":preview,"outcome":"accepted","reservedAt":time,"claimedAt":time,"draftConsumed":true,"handoffObserved":true,"observedAt":time,"messageId":id,"reason":NSNull(),"remoteStatus":202,"providerMessageId":"12345678-1234-4abc-8def-123456789abc","retryAllowed":false]])
            guard response.status == 200 else { return invalid }
            realSendReceipt = (proof,response.body)
            return ProcessInfo.processInfo.arguments.contains("--fixture-real-send-unknown") ? .init(status:503,body:Data()) : response
        case .lookup:
            guard let receipt = realSendReceipt, route.matches(receipt.proof,origin:origin,owner:"owner") else { return .init(status:404,body:Data()) }
            return .init(status:200,body:receipt.bytes)
        }
    }
    #endif


    private var forwardCopyFixture: Bool { ProcessInfo.processInfo.arguments.contains("--fixture-forward-copy") }
    private var forwardCopied = [[String:Any]]()
    private var forwardReceipt: (op:String,hash:String,data:Data)?
    private var forwardReads = 0, forwardPins = 0
    private let forwardTarget = ["entityKind":"inbound","id":"email:mail-1","folder":"inbox","addressId":"addr","domainId":"domain"]
    private let forwardSourceRevision = "3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6"
    private let forwardPin: [String:Any] = ["id":"original-image","filename":"diagram.png","contentType":"image/png",
        "size":128,"sha256":String(repeating:"b",count:64)]
    private var forwardCopyRevision: String { "fc1."+String(repeating:"c",count:64) }

    private func forwardResponse(_ request: URLRequest) -> PREPasswordSession.Reply? {
        guard forwardCopyFixture, ProcessInfo.processInfo.arguments.contains("--fixture-unified-compose"),
              let url = request.url else { return nil }
        let path = "/api/workspace/composition/v1"
        let invalid = PREPasswordSession.Reply(status:400,body:Data())
        func wire(_ value: [String:Any]) -> PREPasswordSession.Reply {
            guard let bytes = try? JSONSerialization.data(withJSONObject:value) else { return invalid }
            return .init(status:200,body:bytes)
        }
        if url.path == "/api/workspace/messages/email:mail-1/detail" {
            guard request.httpMethod == "GET", url.query == "attachmentScope=inbox-v3", request.httpBody == nil,
                  unifiedReceipt != nil else { return invalid }
            forwardReads += 1
            let scope: [String:Any] = ["version":3,"ownerUserId":"owner","id":"email:mail-1","entityKind":"inbound",
                "folder":"inbox","status":"active","recipientAddressId":"addr","domainId":"domain",
                "envelopeRecipient":"owner@example.test","sentAt":"2026-08-20T00:00:00Z","messageRevision":String(repeating:"a",count:64)]
            var file = forwardPin;file.removeValue(forKey:"sha256")
            file["inline"] = false;file["contentId"] = NSNull();file["inboxRevision"] = NSNull()
            file["downloadUrl"] = "/api/workspace/messages/email%3Amail-1/attachments/original-image"
            return wire(["ok":true,"requestId":"ui","data":["detail":[
                "inboxScope":scope,"date":"2026-08-20T00:00:00Z","messageId":"<notes@example.test>",
                "envelopeRecipient":"owner@example.test","recipientAddressId":"addr","attachments":[file]
            ]]])
        }
        if url.path == path + "/attachments/copy/selection" {
            guard request.httpMethod == "POST", url.query == nil, forwardReads >= 2,
                  let bytes = request.httpBody, let data = try? strictWireObject(bytes),
                  Set(data.keys) == ["ownerUserId","target","revision","attachmentId"],
                  data["ownerUserId"] as? String == "owner", data["target"] as? [String:String] == forwardTarget,
                  data["revision"] as? String == forwardSourceRevision, data["attachmentId"] as? String == "original-image"
            else { return invalid }
            forwardPins += 1
            return wire(["ok":true,"requestId":"ui","data":["version":1,"ownerUserId":"owner",
                "target":forwardTarget,"revision":forwardSourceRevision,"attachment":forwardPin,"copyRevision":forwardCopyRevision]])
        }
        if url.path == path + "/attachments/copy" {
            guard request.httpMethod == "POST", url.query == nil, forwardReads >= 3, forwardPins >= 2,
                  forwardReceipt == nil, forwardCopied.isEmpty,
                  let bytes = request.httpBody, let data = try? strictWireObject(bytes),
                  Set(data.keys) == ["ownerUserId","target","revision","expectedUpdatedAt","bodyRevision","attachmentRevision",
                                    "attachments","source","operationId","confirm"],
                  data["ownerUserId"] as? String == "owner", data["confirm"] as? Bool == true,
                  data["target"] as? [String:String] == ["entityKind":"draft","id":"c9f134cd-1329-4166-8819-1ca5a0b90560",
                                                         "folder":"drafts","addressId":"addr","domainId":"domain"],
                  data["revision"] as? String == unifiedRevision, data["attachmentRevision"] as? Int == 0,
                  (data["attachments"] as? [Any])?.isEmpty == true,
                  let source = data["source"] as? [String:Any], Set(source.keys) == ["target","revision","attachment","copyRevision"],
                  source["target"] as? [String:String] == forwardTarget, source["revision"] as? String == forwardSourceRevision,
                  source["attachment"] as? NSDictionary == forwardPin as NSDictionary,
                  source["copyRevision"] as? String == forwardCopyRevision,
                  let previous = unifiedReceipt, let root = try? strictWireObject(previous),
                  let operation = (root["data"] as? [String:Any])?["operation"] as? [String:Any],
                  data["expectedUpdatedAt"] as? String == operation["updatedAt"] as? String,
                  data["bodyRevision"] as? NSObject == operation["bodyRevision"] as? NSObject,
                  let date = (operation["updatedAt"] as? String).flatMap(MailSummaryTimestamp.parse),
                  let op = data["operationId"] as? String, let issued = Int(op.prefix(10))
            else { return invalid }
            let format = ISO8601DateFormatter();format.formatOptions.insert(.withFractionalSeconds)
            let hash = CreateProof.sum(bytes), id = "d9f134cd-1329-4166-8819-1ca5a0b90560"
            let response = wire(["ok":true,"requestId":"ui","data":["operation":[
                "version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts",
                "id":"c9f134cd-1329-4166-8819-1ca5a0b90560","operationId":op,"requestSha256":hash,
                "updatedAt":format.string(from:date.addingTimeInterval(1)),"bodyRevision":operation["bodyRevision"] ?? NSNull(),
                "attachmentRevision":1,"expiresAt":issued+86400,"action":"add","attachmentId":id
            ]]])
            guard response.status == 200 else { return invalid }
            var copied = forwardPin;copied["id"] = id;forwardCopied = [copied]
            forwardReceipt = (op,hash,response.body);unifiedReceipt = response.body;unifiedRevision = hash
            // Simulate a lost response after commit, never a second write.
            return .init(status:503,body:Data())
        }
        if url.path == path + "/attachments",request.httpMethod == "GET" {
            guard url.query == "entityKind=draft&folder=drafts&id=c9f134cd-1329-4166-8819-1ca5a0b90560",
                  let receipt = forwardReceipt,request.httpBody == nil,
                  request.value(forHTTPHeaderField:"X-Composition-Operation-Id") == receipt.op,
                  request.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == receipt.hash
            else { return invalid }
            return .init(status:200,body:receipt.data)
        }
        return nil
    }

    private let newSenders = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","senders":[{"addressId":"addr","domainId":"domain","name":"Owner","email":"owner@example.test","revision":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]},"requestId":"fixture"}"#
    private let inboxDC = #"{"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","messages":[{"id":"email:mail-1","folder":"inbox","source":"inbound","inboxCategory":"primary","fromEmail":"sender@example.test","toEmail":"owner@example.test","envelopeRecipient":"owner@example.test","recipientAddressId":"addr","subject":"Field notes","body":"","sentAt":"2026-08-20T00:00:00Z","read":false,"starred":false,"messageId":"<notes@example.test>","archivedAt":null,"entityKind":"inbound","ownerUserId":"owner","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"","filter":"all","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"labelId":null}},"requestId":"3c33b560-7763-4e99-b422-b28a355546dd"}"#
    private let draftsDC = #"{"ok":true,"data":{"page":{"folder":"drafts","section":"drafts","messages":[{"id":"draft-1","folder":"drafts","source":"workspace","fromEmail":"owner@example.test","senderAddressId":"addr","toEmail":"reader@example.test","subject":"Draft","body":"","sentAt":"2026-08-19T00:00:00Z","read":true,"starred":false,"entityKind":"draft","deliveryStatus":"draft","ownerUserId":"owner","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"","filter":"all","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"labelId":null}},"requestId":"c4d5a345-e7d4-4ec5-a634-31b76f74616a"}"#
    private let draftSelectionDC = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"draft","id":"draft-1","folder":"drafts","addressId":"addr","domainId":"domain"},"revision":"5c2744c84f93931242ce3aef413955f48c202c1d525a649c4168daafb89d7141","subject":"Draft","archivedAt":null,"from":{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true},"options":[{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true}],"to":[{"name":"Reader","email":"reader@example.test"}],"cc":[],"replyTo":[],"hasBcc":true,"body":"Sample","updatedAt":"2026-08-19T00:00:00Z","bodyRevision":null,"attachmentRevision":0,"attachments":[]},"requestId":"ce1844d9-4621-4ff2-8009-edc360ab5f66"}"#
    private let inboxSelectionDC = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"inbound","id":"email:mail-1","folder":"inbox","addressId":"addr","domainId":"domain"},"revision":"3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6","subject":"Field notes","archivedAt":null,"from":{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true},"attachments":[]},"requestId":"8886dd62-d6a7-47ec-a632-acc612d38bfd"}"#
    private let inboxreplyAllDC = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"inbound","id":"email:mail-1","folder":"inbox","addressId":"addr","domainId":"domain"},"revision":"3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6","mode":"replyAll","includeText":false,"localOnly":true,"draft":{"from":{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true},"to":[{"name":"","email":"sender@example.test"}],"cc":[{"name":"Copy","email":"copy@example.test"}],"subject":"Re: Field notes","body":"","inReplyTo":"<notes@example.test>","references":"<notes@example.test>","attachments":[]}},"requestId":"bf596bfd-b38e-4204-ab5c-120de97fd261"}"#
    private let inboxSingleAvailabilityDC = #"{"ok":true,"requestId":"fixture","data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"inbound","id":"email:mail-1","folder":"inbox","addressId":"addr","domainId":"domain"},"revision":"3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6","mode":"reply","available":true}}"#
    private let inboxforwardDC = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"inbound","id":"email:mail-1","folder":"inbox","addressId":"addr","domainId":"domain"},"revision":"3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6","mode":"forward","includeText":true,"localOnly":true,"draft":{"from":{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true},"to":[],"cc":[],"subject":"Fwd: Field notes","body":"\n\n---------- Forwarded message ----------\nSample body","inReplyTo":null,"references":null,"attachments":[]}},"requestId":"ce18fe83-a65f-407c-be75-02149de7d1fe"}"#
    private let dcDirectory = #"{"ok":true,"data":{"domains":[{"id":"domain","domain_name":"example.test","owner_user_id":"owner","enabled":1}],"addresses":[{"id":"addr","email":"owner@example.test","domain_id":"domain","owner_user_id":"owner","receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":null}]}}"#
    private let dcMetrics = #"{"ok":true,"data":{"metricsScope":{"identityFilter":{"kind":"address","id":"addr"}},"metrics":{"inboxCount":1,"unreadCount":1,"draftsCount":1,"archiveCount":0,"sentCount":1,"starredCount":0,"trashCount":0}}}"#


    // Isolated synthetic-only failed row. No object, provider or live URL.
    private var failedFixtureDate = "2026-08-19T00:00:00Z"
    private var failedFixtureReceipt: (op:String,hash:String,reply:PREPasswordSession.Reply)?
    private var failedFixtureReads = 0
    private func failedFixture(_ request: URLRequest) -> PREPasswordSession.Reply? {
        guard ProcessInfo.processInfo.arguments.contains("--fixture-failed-recovery"),
              let url = request.url else { return nil }
        let method = request.httpMethod, origin = try! SelfHostedOrigin("https://draft-expiry.synthetic.example")
        let invalid = PREPasswordSession.Reply(status:400,body:Data())
        let target = Organization.Target(entityKind:"draft",id:"draft-1",folder:"drafts",addressId:"addr",domainId:"domain")
        let summary: [String:Any] = ["id":"failed-fixture","filename":"failed-example.txt","contentType":"text/plain","size":21]
        let pending = failedFixtureReceipt == nil, counter = pending ? 3 : 4
        let revision = "fr1."+String(repeating:pending ? "a" : "b",count:64)
        func wire(_ data: [String:Any]) -> PREPasswordSession.Reply {
            guard let body = try? JSONSerialization.data(withJSONObject:["ok":true,"requestId":"fixture","data":data],
                                                             options:[.sortedKeys,.withoutEscapingSlashes]) else { return invalid }
            return .init(status:200,body:body)
        }
        if url.path == FailedDraftFileRecovery.ModeProbe.path {
            guard (try? FailedDraftFileRecovery.ModeProbe.inspect(request,origin:origin)) != nil else { return invalid }
            return wire(["version":1,"ownerUserId":"owner","schemaVersion":56,"mode":"real-v2"])
        }
        if url.path == "/api/workspace/mailbox",method == "GET",url.query?.contains("identity=address") == true,
           url.query?.contains("folder=drafts") == true {
            return .init(status:200,body:Data(draftsDC.replacingOccurrences(of:"2026-08-19T00:00:00Z",with:failedFixtureDate).utf8))
        }
        if url.path == "/api/workspace/composition/v1/selection" {
            guard method == "POST",let bytes = request.httpBody,let fields = try? strictWireObject(bytes),
                  Set(fields.keys) == ["ownerUserId","target"],fields["ownerUserId"] as? String == "owner",
                  fields["target"] as? [String:String] == target.fields else { return invalid }
            if pending {
                return .init(status:409,body:Data(#"{"ok":false,"requestId":"fixture","error":{"code":"COMPOSITION_CONFLICT","message":"邮件、身份、附件或草稿版本不可用，请重新核对。"}}"#.utf8))
            }
            guard let root = try? checkedWireObject(Data(draftSelectionDC.utf8)),var data = root["data"] as? [String:Any] else { return invalid }
            data["updatedAt"] = failedFixtureDate;data["attachmentRevision"] = counter
            return wire(data)
        }
        if url.path == "/api/workspace/drafts/draft-1",url.query == "active=1",method == "GET" {
            let m: [String:Any] = ["id":"draft-1","folder":"drafts","source":"workspace","senderAddressId":"addr",
                "entityKind":"draft","ownerUserId":"owner","fromEmail":"owner@example.test","fromName":"Owner",
                "subject":"Draft","sentAt":failedFixtureDate,"deliveryStatus":"draft","body":"Sample","html":"",
                "toName":"Reader","toEmail":"reader@example.test","toAddresses":[["name":"Reader","email":"reader@example.test"]],
                "ccAddresses":[],"bccAddresses":[["name":"Blind","email":"blind@example.test"]],"replyToAddresses":[],
                "read":true,"starred":false,"labels":["Draft"],"preview":"Sample","hasAttachments":pending]
            let file = summary.merging(["state":"failed","sha256":NSNull(),"inline":false,"contentId":NSNull(),"disposition":"attachment"]){_,b in b}
            return wire(["message":m,"html":"","bodyRevision":NSNull(),"attachmentRevision":counter,"attachments":pending ? [file] : [],
                "receipt":["version":1,"ownerUserId":"owner","entityKind":"draft","folder":"drafts","id":"draft-1",
                           "status":"active","updatedAt":failedFixtureDate,"bodyRevision":NSNull(),"attachmentRevision":counter]])
        }
        guard FailedDraftFileRecovery.Transport.handles(request) else { return nil }
        guard let pin = try? FailedDraftFileRecovery.Transport.inspect(request,origin:origin) else { return invalid }
        switch pin.kind {
        case .selection:
            guard pin.owner == "owner",pin.target == target else { return invalid }
            failedFixtureReads += 1
            return wire(["version":1,"ownerUserId":"owner","target":target.fields,"schemaVersion":56,"revision":revision,
                         "updatedAt":failedFixtureDate,"bodyRevision":NSNull(),"attachmentRevision":counter,
                         "readyCount":0,"failed":pending ? [summary] : [],"status":pending ? "failed" : "clear"])
        case .abandon:
            guard pending,failedFixtureReads >= 2,pin.owner == "owner",pin.target == target,pin.schemaVersion == 56,
                  pin.revision == revision,pin.updatedAt == failedFixtureDate,pin.attachmentRevision == 3,
                  pin.attachmentID == "failed-fixture",pin.bodyRevision == nil,let op = pin.operation,let hash = pin.hash,
                  let issued = Int(op.prefix(10)) else { return invalid }
            let f = ISO8601DateFormatter();f.formatOptions.insert(.withFractionalSeconds)
            failedFixtureDate = f.string(from:Date())
            let receipt = wire(["operation":["version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"draft",
                "folder":"drafts","id":"draft-1","action":"remove","attachmentId":"failed-fixture","operationId":op,
                "requestSha256":hash,"updatedAt":failedFixtureDate,"bodyRevision":NSNull(),"attachmentRevision":4,"expiresAt":issued+86400]])
            failedFixtureReceipt = (op,hash,receipt)
            return .init(status:503,body:Data())
        case .receipt:
            guard let seen = failedFixtureReceipt,pin.operation == seen.op,pin.hash == seen.hash,pin.draftID == "draft-1"
            else { return invalid }
            return seen.reply
        }
    }

    func respond(_ request: URLRequest) async -> PREPasswordSession.Reply? {
        guard let url = request.url else { return nil }
        if let recovery = failedFixture(request) { return recovery }
        #if FLAREMAIL_REAL_V2
        if url.path.hasPrefix(RealSendWire.path) { return realSendResponse(request) }
        if url.path == "/api/workspace/composition/v2/draft-lineage" { return realLineageResponse(request) }
        if url.path == "/api/workspace/composition/v2/create/operation" { return realDurableCreationResponse(request) }
        #endif
        func ok(_ value: String) -> PREPasswordSession.Reply { .init(status:200,body:Data(value.utf8)) }
        #if FLAREMAIL_REAL_V2
        let unthreaded = ProcessInfo.processInfo.arguments.contains("--fixture-real-send-v2") &&
            ProcessInfo.processInfo.arguments.contains("--fixture-real-send-unthreaded-reply")
        #else
        let unthreaded = false
        #endif
        let currentInbox = unthreaded ? inboxDC.replacingOccurrences(of:#""messageId":"<notes@example.test>""#,with:#""messageId":null"#) : inboxDC
        if url.path == "/api/workspace/mail-identities" { return ok(dcDirectory) }
        if let reply = forwardResponse(request) { return reply }
        if let reply = adoptedFileResponse(request) { return reply }
        if ProcessInfo.processInfo.arguments.contains("--fixture-reader-reply") {
            if url.path == "/api/workspace/mailbox", url.query?.contains("identity=address") != true,
               url.query?.contains("folder=inbox") == true {
                return ok(currentInbox.replacingOccurrences(of:#""limit":20"#,with:#""limit":40"#)
                    .replacingOccurrences(of:#""identityFilter":{"kind":"address","id":"addr"}"#,with:#""identityFilter":null"#)
                    .replacingOccurrences(of:#""fromEmail":"sender@example.test""#,with:#""fromName":"Sender","fromEmail":"sender@example.test","preview":"Sample body""#)
                    .replacingOccurrences(of:#""read":false"#,with:#""read":true"#))
            }
            if url.path == "/api/workspace/messages/email:mail-1/detail" {
                let detail = #"{"ok":true,"requestId":"fixture","data":{"detail":{"body":"Sample body","date":"2026-08-20T00:00:00Z","messageId":"<notes@example.test>","envelopeRecipient":"owner@example.test","recipientAddressId":"addr","attachments":[]}}}"#
                return ok(unthreaded ? detail.replacingOccurrences(of:#""messageId":"<notes@example.test>""#,with:#""messageId":null"#) : detail)
            }
        }
        if url.query?.contains("identity=address") == true {
            if url.path == "/api/workspace/mailbox/metrics" { return ok(dcMetrics) }
            if url.path == "/api/workspace/mailbox" {
                #if FLAREMAIL_REAL_V2
                if url.query?.contains("folder=drafts") == true, let reopened = realReopenedDraftList() { return reopened }
                #endif
                let drafts = draftsDC.replacingOccurrences(of:"2026-08-19T00:00:00Z",with:fileTime)
                return ok(url.query?.contains("folder=drafts") == true ? drafts : currentInbox)
            }
        }
        let path = "/api/workspace/composition/v1"
        guard url.path.hasPrefix(path) else { return nil }
        let invalid = PREPasswordSession.Reply(status:400,body:Data())
        let singleReplySupported = ProcessInfo.processInfo.arguments.contains("--fixture-single-reply")
        let unified = ProcessInfo.processInfo.arguments.contains("--fixture-unified-compose")
        func rememberPreview(_ payload: String) -> PREPasswordSession.Reply {
            if unified, let root = try? checkedWireObject(Data(payload.utf8)),
               let draft = (root["data"] as? [String:Any])?["draft"] as? [String:Any] {
                unifiedInitial = try? JSONSerialization.data(withJSONObject:draft)
            }
            return ok(payload)
        }

        let historical = ProcessInfo.processInfo.arguments.contains("--fixture-historical-reply")
        let hProof = String(repeating:"ab",count:32)
        if url.path == path + "/reply/availability" || url.path == path + "/reply/historical/availability" {
            guard singleReplySupported else { return .init(status:404,body:Data()) }
            guard request.httpMethod == "POST", url.query == nil,
                  request.value(forHTTPHeaderField:"X-Composition-Operation-Id") == nil,
                  request.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == nil,
                  let bytes = request.httpBody, bytes.count <= 8192,
                  let input = try? checkedWireObject(bytes),
                  Set(input.keys) == ["ownerUserId","target","revision"],
                  input["ownerUserId"] as? String == "owner",
                  input["revision"] as? String == "3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6",
                  input["target"] as? [String:String] == ["entityKind":"inbound","id":"email:mail-1","folder":"inbox","addressId":"addr","domainId":"domain"]
            else { return invalid }
            if historical && url.path.hasSuffix("/reply/availability") {
                return .init(status:409,body:Data(#"{"ok":false,"requestId":"fixture","error":{"code":"COMPOSITION_CONFLICT","message":"Unavailable"}}"#.utf8))
            }
            if url.path.hasSuffix("/historical/availability") {
                guard historical else { return invalid }
                return ok(inboxSingleAvailabilityDC.replacingOccurrences(of:#""available":true"#,with:#""verificationRequired":true"#))
            }
            return ok(inboxSingleAvailabilityDC)
        }
        if ProcessInfo.processInfo.arguments.contains("--fixture-draft-files") {
            if url.path == path + "/attachments/export" {
                guard request.httpMethod == "POST", url.query == nil,
                      request.value(forHTTPHeaderField:"Content-Type") == "application/json",
                      request.value(forHTTPHeaderField:"Range") == nil,
                      let bytes = request.httpBody, let fields = try? strictWireObject(bytes),
                      Set(fields.keys) == ["ownerUserId","target","revision","expectedUpdatedAt","bodyRevision","attachmentRevision","attachments","attachmentId"],
                      fields["ownerUserId"] as? String == "owner",
                      fields["target"] as? [String:String] == ["entityKind":"draft","id":"draft-1","folder":"drafts","addressId":"addr","domainId":"domain"],
                      fields["revision"] as? String == fileRevision, fields["expectedUpdatedAt"] as? String == fileTime,
                      fields["bodyRevision"] is NSNull, fields["attachmentRevision"] as? Int == fileCounter,
                      fields["attachments"] as? NSArray == filePins as NSArray,
                      let id = fields["attachmentId"] as? String,
                      let file = exportFiles.first(where:{ $0.id == id }),
                      let disposition = DraftFileExport.disposition(file.name) else { return invalid }
                var returned = file.bytes
                if ProcessInfo.processInfo.arguments.contains("--fixture-draft-export-corrupt"), !returned.isEmpty {
                    returned[0] ^= 1
                }
                return .init(status:200,body:returned,fileHeaders:[
                    "content-type":"application/octet-stream","content-length":String(file.bytes.count),"content-disposition":disposition,
                    "content-digest":"sha-256=:\(Data(SHA256.hash(data:file.bytes)).base64EncodedString()):",
                    "x-attachment-id":file.id,"x-attachment-revision":"d1."+fileRevision,
                    "cache-control":"private, no-store","x-content-type-options":"nosniff",
                    "content-security-policy":"default-src 'none'; sandbox","referrer-policy":"no-referrer"])
            }
            if url.path == path + "/attachments" { return (try? files(request)) ?? invalid }
            if url.path == path + "/selection",
               let map = try? checkedWireObject(Data(draftSelectionDC.utf8)),
               var draft = map["data"] as? [String:Any] {
                draft["updatedAt"] = fileTime
                draft["attachmentRevision"] = fileCounter
                draft["attachments"] = filePins
                draft["revision"] = fileRevision
                let response: [String:Any] = ["ok":true,"requestId":"ui","data":draft]
                guard let data = try? JSONSerialization.data(withJSONObject:response) else { return invalid }
                return .init(status:200,body:data)
            }
        }
        if url.path == path + "/create/senders", request.httpMethod == "GET" {
            #if FLAREMAIL_REAL_V2
            if ProcessInfo.processInfo.arguments.contains("--fixture-durable-create-prior") {
                durableSenderReads += 1
                if durableSenderReads == 2, !(await seedPriorCreation()) { return .init(status:409,body:Data()) }
            }
            #endif
            return ok(newSenders)
        }
        let source = url.path == path + "/create/from-source"
        if source || url.path == path + "/create" {
            if !source, request.httpMethod == "GET",
               let key = request.value(forHTTPHeaderField:"X-Composition-Operation-Id"),
               let receipt = creationReceipts[key],
               request.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == receipt.hash {
                #if FLAREMAIL_REAL_V2
                // A separate explicit V1 check can fail; the durable check
                // is never an implicit client fallback from this route.
                if durableCreationFixture { return .init(status:404,body:Data()) }
                #endif
                return ok(receipt.json)
            }
            #if FLAREMAIL_REAL_V2
            // The competing-window fixture must not accept A's create.
            if ProcessInfo.processInfo.arguments.contains("--fixture-durable-create-prior") { return invalid }
            #endif
            guard request.httpMethod == "POST",
                  let bytes = request.httpBody, let input = try? checkedWireObject(bytes),
                  let operation = input["operationId"] as? String, creationReceipts[operation] == nil,
                  let issued = Int(operation.prefix(10))
            else { return invalid }
            if source {
                let isHistorical = input["historicalProof"] != nil
                let allowed: Set<String> = ["ownerUserId","operationId","target","revision","mode","includeText","candidateDigest","attachments"]
                guard Set(input.keys) == (isHistorical ? allowed.union(["historicalProof"]) : allowed),
                      !isHistorical || (historical && input["historicalProof"] as? String == hProof),
                      input["ownerUserId"] as? String == "owner", let mode = input["mode"] as? String,
                      (["replyAll","forward"].contains(mode) || (singleReplySupported && mode == "reply")),
                      let include = input["includeText"] as? Bool, mode == "reply" || include == (mode == "forward"),
                      (input["target"] as? [String:String])?["id"] == "email:mail-1",
                      (input["attachments"] as? [String])?.isEmpty == true else { return invalid }
                if mode == "reply" {
                    // Independent UTF-8 frame digest for this fixture's reply
                    // target, including the exact selected quote choice.
                    let digest = isHistorical && unthreaded ? (include ? "5e0868a71a77a418fb84da1820d24cf035c40e5f1c1fcb1d5604c7b9b56aa1a0" : "dc6c0ef7ba731998e6e967d217ca1ac458cd06e03033e3e064fc9f9421a765cd") :
                        isHistorical ? (include ? "444aac007afc3fc7fcbcd1a231fd059dcf36d6efb005465bccfaa2d91ce0043b" : "0b4be25608959d99d63e4c31a831b38b47e82c54dbe16423beb3b642ec449d8b") :
                        (include ? "53d3c4aba77849416901661b722630bab642611875a6de715a7a1716fcc8c3db" : "01ea853dc47174171affaa511959fb2b40497f6bbd2a9364509a81ed3fff1a0f")
                    guard input["candidateDigest"] as? String == digest
                    else { return invalid }
                }
            } else {
                guard (input["from"] as? [String:String])?["addressId"] == "addr",
                      (input["subject"] as? String)?.contains("probe") == true else { return invalid }
            }
            let hash = CreateProof.sum(bytes)
            let format = ISO8601DateFormatter()
            format.formatOptions.insert(.withFractionalSeconds)
            let json = #"{"ok":true,"requestId":"ui","data":{"operation":{"version":1,"action":"create","outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts","id":"c9f134cd-1329-4166-8819-1ca5a0b90560","operationId":"\#(operation)","requestSha256":"\#(hash)","updatedAt":"\#(format.string(from:Date()))","bodyRevision":null,"attachmentRevision":0,"expiresAt":\#(issued+86400)}}}"#
            if ProcessInfo.processInfo.arguments.contains("--fixture-create-401") {
                guard input["body"] as? String == "Retained text",
                      (input["bcc"] as? [[String:String]])?.first?["email"] == "hidden@example.test"
                else { return invalid }
                return .init(status:401,body:Data())
            }
            let kind: DraftLineageKind? = source ? (input["mode"] as? String).flatMap(DraftLineageKind.init(rawValue:)) : .manual
            creationReceipts[operation] = (hash,json,kind)
            if unified {
                if !source { unifiedInitial = bytes }
                guard unifiedReceipt == nil, unifiedInitial != nil else { return invalid }
                unifiedReceipt = Data(json.utf8)
                #if FLAREMAIL_REAL_V2
                unifiedKind = kind
                // Lose only the response after the exact typed create was
                // committed in this in-process synthetic fixture.
                if durableCreationFixture { return .init(status:503,body:Data()) }
                #endif
                return ok(json)
            }
            if source, ["forward","reply"].contains(input["mode"] as? String ?? "") { return ok(json) }
            return .init(status:503,body:Data())
        }
        guard let data = request.httpBody, let body = try? checkedWireObject(data),
              let target = body["target"] as? [String:String] else { return invalid }
        if unified, target["id"] == "c9f134cd-1329-4166-8819-1ca5a0b90560",
           let receipt = unifiedReceipt, let initial = unifiedInitial,
           let created = try? checkedWireObject(receipt), let values = try? checkedWireObject(initial),
           let operation = (created["data"] as? [String:Any])?["operation"] as? [String:Any],
           body["ownerUserId"] as? String == "owner",
           target == ["entityKind":"draft","id":"c9f134cd-1329-4166-8819-1ca5a0b90560","folder":"drafts","addressId":"addr","domainId":"domain"] {
            if url.path == path + "/selection", var root = try? checkedWireObject(Data(draftSelectionDC.utf8)),
               var draft = root["data"] as? [String:Any] {
                draft["target"] = target
                draft["revision"] = unifiedRevision
                draft["updatedAt"] = operation["updatedAt"]
                draft["bodyRevision"] = operation["bodyRevision"]
                for key in ["subject","body","to","cc"] { draft[key] = values[key] }
                draft["hasBcc"] = !(values["bcc"] as? [Any] ?? []).isEmpty
                if forwardCopyFixture {
                    draft["attachmentRevision"] = forwardCopied.count
                    draft["attachments"] = forwardCopied
                } else if adoptedFilesFixture {
                    draft["attachmentRevision"] = operation["attachmentRevision"]
                    draft["attachments"] = adoptedFilePins
                }
                root["data"] = draft
                guard let bytes = try? JSONSerialization.data(withJSONObject:root) else { return invalid }
                return .init(status:200,body:bytes)
            }
            let sameFileCounter = body["attachmentRevision"] as? Int == operation["attachmentRevision"] as? Int
            let sameFileIDs = body["attachmentIds"] as? [String] == (adoptedFileName == nil ? [] : [fileID])
            if url.path == path, request.httpMethod == "PATCH", let patch = body["patch"] as? [String:Any],
               (patch["subject"] as? String)?.contains("plus") == true, patch["bcc"] == nil,
               body["expectedUpdatedAt"] as? String == operation["updatedAt"] as? String,
               body["revision"] as? String == unifiedRevision,
               (!adoptedFilesFixture || (sameFileCounter && sameFileIDs)),
               let prior = (operation["updatedAt"] as? String).flatMap(MailSummaryTimestamp.parse),
               let id = body["operationId"] as? String, let issued = Int(id.prefix(10)) {
                let format = ISO8601DateFormatter(); format.formatOptions.insert(.withFractionalSeconds)
                let nextTime = prior.addingTimeInterval(1)
                let date = format.string(from:adoptedFilesFixture ? max(Date(),nextTime) : nextTime)
                let bodyRevision: Any = patch["body"] != nil ? "ui-body-" + id : operation["bodyRevision"] ?? NSNull()
                let response: [String:Any] = ["ok":true,"requestId":"ui","data":["operation":[
                    "version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts",
                    "id":target["id"]!,"operationId":id,"requestSha256":CreateProof.sum(data),"updatedAt":date,
                    "bodyRevision":bodyRevision,"attachmentRevision":operation["attachmentRevision"] ?? 0,"expiresAt":issued+86400]]]
                var updated = values
                for key in ["subject","body","to","cc","bcc"] where patch[key] != nil { updated[key] = patch[key] }
                guard let bytes = try? JSONSerialization.data(withJSONObject:response),
                      let updatedFields = try? JSONSerialization.data(withJSONObject:updated) else { return invalid }
                unifiedRevision = CreateProof.sum(data)
                unifiedInitial = updatedFields
                unifiedReceipt = bytes
                return .init(status:200,body:bytes)
            }
            return invalid
        }
        if url.path == path + "/selection" { return ok(target["id"] == "draft-1" ? draftSelectionDC : inboxSelectionDC) }
        if (url.path == path + "/preview" || url.path == path + "/reply/historical/preview"), request.httpMethod == "POST",
           let include = body["includeText"] as? Bool, let mode = body["mode"] as? String {
            if mode == "replyAll" && !include { return rememberPreview(inboxreplyAllDC) }
            if singleReplySupported && mode == "reply" {
                var wire = inboxreplyAllDC
                    .replacingOccurrences(of:#""mode":"replyAll""#,with:#""mode":"reply""#)
                    .replacingOccurrences(of:"sender@example.test",with:"answer@example.test")
                    .replacingOccurrences(of:#""cc":[{"name":"Copy","email":"copy@example.test"}]"#,with:#""cc":[]"#)
                if include {
                    wire = wire.replacingOccurrences(of:#""includeText":false"#,with:#""includeText":true"#)
                        .replacingOccurrences(of:#""body":"""#,with:#""body":"\n\n> Sample body""#)
                }
                if url.path.hasSuffix("/historical/preview") {
                    guard historical else { return invalid }
                    wire = wire.replacingOccurrences(of:#""localOnly":true"#,with:"\"localOnly\":true,\"historicalProof\":\"\(hProof)\"")
                    if unthreaded { wire = wire.replacingOccurrences(of:#""inReplyTo":"<notes@example.test>","references":"<notes@example.test>""#,with:#""inReplyTo":null,"references":null"#) }
                }
                return rememberPreview(wire)
            }
            if mode == "forward" && include { return rememberPreview(inboxforwardDC) }
            return invalid
        }
        guard request.httpMethod == "PATCH", target["id"] == "draft-1",
              let patch = body["patch"] as? [String:String], patch.count == 1,
              patch["subject"]?.contains("plus") == true, let op = body["operationId"] as? String,
              let issued = Int(op.prefix(10)) else { return invalid }
        let hash = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        return ok(#"{"ok":true,"requestId":"ui","data":{"operation":{"version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts","operationId":"\#(op)","requestSha256":"\#(hash)","id":"draft-1","updatedAt":"2026-12-26T15:53:03.142Z","bodyRevision":null,"attachmentRevision":0,"expiresAt":\#(issued+86400)}}}"#)
    }
}

private actor OrganizationFixture {
    private var label: String? = "Travel"
    private var starred = false
    private var overrides = [String:String]()
    private var trashed = Set<String>()
    private var generation = 0
    private var receipts = [String:(digest: String, data: Data)]()

    private func effective(_ id: String) -> String { overrides[id] ?? "updates" }
    private func manual(_ id: String) -> Any { overrides[id].map { $0 as Any } ?? NSNull() }
    private func sha(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format:"%02x",$0) }.joined()
    }

    func respond(_ request: URLRequest) -> PREPasswordSession.Reply? {
        guard let url = request.url else { return nil }
        let path = "/api/workspace/organization/v1"
        let invalid = PREPasswordSession.Reply(status: 400, body: Data())
        func reply(_ data: [String:Any]) -> PREPasswordSession.Reply {
            .init(status: 200, body: (try? JSONSerialization.data(withJSONObject:
                ["ok":true, "requestId":"fixture", "data":data])) ?? Data())
        }
        if url.path == "/api/workspace/mail-identities" {
            return reply(["domains":[["id":"domain","owner_user_id":"owner","domain_name":"example.test","enabled":1]],
                "addresses":[["id":"addr","owner_user_id":"owner","domain_id":"domain","email":"owner@example.test",
                    "receive_enabled":1,"send_enabled":1,"routing_state":"active","lifecycle_status":"active","deleted_at":NSNull()]]])
        }
        let targets = ["email:one","email:two"].map { ["id":$0,"entityKind":"inbound","folder":"inbox",
                                                        "addressId":"addr","domainId":"domain"] }
        let revision = String(repeating:"a", count:64)
        let labels = label.map { [["id":"travel","name":$0,"nameKey":$0.lowercased(),"revision":revision]] } ?? []
        if url.path == "/api/workspace/mailbox", url.query?.contains("identity=address") == true {
            let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            func field(_ key: String) -> String? { query.first { $0.name == key }?.value }
            guard request.httpMethod == "GET", field("identity") == "address:addr",
                  field("limit") == "20", let section = field("folder"),
                  ["inbox","starred"].contains(section) else { return invalid }
            let category = field("category") ?? "all"
            let messages: [[String:Any]] = targets.compactMap { target in
                guard let id = target["id"], !trashed.contains(id), section == "inbox" || starred,
                      category == "all" || category == effective(id) else { return nil }
                return ["ownerUserId":"owner","id":id,"entityKind":"inbound","source":"inbound","folder":"inbox",
                    "subject":"Ticket " + id,"recipientAddressId":"addr","toEmail":"owner@example.test",
                    "fromEmail":"guest@example.test","envelopeRecipient":"owner@example.test","sentAt":"2026-08-01T12:00:00Z",
                    "read":false,"starred":starred,"userLabels":[],"archivedAt":NSNull(),
                    "inboxCategory":effective(id),"inboxCategoryOverride":manual(id)]
            }
            return reply(["page":["messages":messages,"identityFilter":["kind":"address","id":"addr"],"section":section,
                 "folder":section,"category":category,"query":"","filter":"all","limit":20,"nextCursor":NSNull(),
                 "labelId":NSNull(),"deliveryStatus":NSNull(),"hasMore":false]])
        }
        guard url.path == path || url.path == path + "/selection" else { return nil }
        guard url.query == nil else { return invalid }
        let operation = request.value(forHTTPHeaderField:"X-Organization-Operation-Id")
        let digestHeader = request.value(forHTTPHeaderField:"X-Organization-Request-SHA256")
        if request.httpMethod == "GET", url.path == path {
            if operation != nil || digestHeader != nil {
                guard let operation, let saved = receipts[operation], digestHeader == saved.digest
                else { return .init(status:404,body:Data()) }
                return .init(status:200,body:saved.data)
            }
            return reply(["version":1,"ownerUserId":"owner","labels":labels,"items":[]])
        }
        guard request.httpMethod == "POST", operation == nil, digestHeader == nil,
              let body = request.httpBody, let row = try? checkedWireObject(body,limit:32*1024),
              let chosen = row["targets"] as? [[String:String]], row["ownerUserId"] as? String == "owner"
        else { return invalid }
        // Schema 52 binds each preview to the requested change, current state and section.
        if let action = row["action"] as? String, ["trash","setCategory"].contains(action) {
            let preview = url.path != path
            let keys: Set<String> = ["ownerUserId","targets","action","category","scope"]
            let category = row["category"] as? String
            guard Set(row.keys) == (preview ? keys : keys.union(["operationId"])),
                  let scope = row["scope"] as? [String:Any], Set(scope.keys) == ["section","category","labelId"],
                  let section = scope["section"] as? String, scope["labelId"] is NSNull,
                  let filter = scope["category"] as? String,
                  section == "inbox" || (section == "starred" && starred && filter == "all" && action == "trash"),
                  row["category"] is NSNull || (action == "setCategory" && category != "all" &&
                    IdentityMail.Category(rawValue:category ?? "") != nil),
                  (1...targets.count).contains(chosen.count) else { return invalid }
            let digest = sha(body)
            let op = row["operationId"] as? String
            if let op, let saved = receipts[op] {
                return saved.digest == digest ? .init(status:200,body:saved.data) : invalid
            }
            var ids = Set<String>()
            var items = [[String:Any]]()
            for target in chosen {
                guard let id = target["id"], ids.insert(id).inserted, !trashed.contains(id),
                      filter == "all" || filter == effective(id),
                      action == "trash" || category != overrides[id],
                      var expected = targets.first(where:{ $0["id"] == id }) else { return invalid }
                expected["addressEmail"] = "owner@example.test"
                let evidence = [id,action,category ?? "-",section,filter,String(generation),effective(id),
                                overrides[id] ?? "-",String(starred),label ?? "-"].joined(separator:"|")
                let pin = sha(Data(evidence.utf8))
                if !preview { expected["revision"] = pin }
                guard expected == target else { return invalid }
                var item: [String:Any] = target
                item["subject"] = "Ticket " + id
                item["read"] = false
                item["starred"] = starred
                item["archivedAt"] = NSNull()
                item["labelIds"] = [String]()
                item["inboxCategory"] = effective(id)
                item["inboxCategoryOverride"] = manual(id)
                item["revision"] = pin
                items.append(item)
            }
            if preview {
                return reply(["version":1,"ownerUserId":"owner","action":action,"scope":scope,
                              "category":row["category"] ?? NSNull(),"items":items,"labels":labels])
            }
            guard let op, let issued = Int(op.prefix(10)),
                  op.wholeMatch(of:#/[0-9]{10}\.[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}/#) != nil
            else { return invalid }
            let result = reply(["operation":["version":1,"ownerUserId":"owner","outcome":"committed","operationId":op,
                "action":action,"requestSha256":digest,"affected":ids.count,
                "committedAt":ISO8601DateFormatter().string(from:Date()),"expiresAt":issued+86400]])
            for id in ids {
                if action == "trash" { trashed.insert(id) }
                else { overrides[id] = category }
            }
            generation += 1
            receipts[op] = (digest,result.body)
            return result
        }
        if url.path == path + "/selection" {
            guard chosen == targets else { return invalid }
            let items: [[String:Any]] = chosen.map { target in
                var value: [String:Any] = target
                value["addressEmail"] = "owner@example.test"
                value["subject"] = "Ticket " + target["id"]!
                value["starred"] = starred
                value["read"] = false
                value["archivedAt"] = NSNull()
                value["labelIds"] = [String]()
                value["revision"] = revision
                return value
            }
            return reply(["version":1,"ownerUserId":"owner","labels":labels,"items":items])
        }
        guard let op = row["operationId"] as? String, let action = row["action"] as? String else { return invalid }
        switch action {
        case "star":
            guard !starred, chosen == targets.map({ $0.merging(["revision":revision]) { _, v in v } }) else { return invalid }
            starred = true
        case "renameLabel", "deleteLabel":
            guard chosen.isEmpty, row["labelId"] as? String == "travel", row["labelRevision"] as? String == revision
            else { return invalid }
            label = row["name"] as? String
        default: return invalid
        }
        let keys = chosen.map { item in ["entityKind","id","folder","addressId","domainId","revision"].compactMap { item[$0] } }
        let fields: [Any] = ["organization-v1",op,"owner",action,row["labelId"]!,row["labelRevision"]!,row["name"]!,keys]
        guard let bytes = try? JSONSerialization.data(withJSONObject: fields, options: .withoutEscapingSlashes),
              let issued = Int(op.prefix(10)) else { return invalid }
        let digest = SHA256.hash(data: bytes).map { String(format:"%02x",$0) }.joined()
        return reply(["operation":["version":1,"ownerUserId":"owner","outcome":"committed","operationId":op,
            "action":action,"requestSha256":digest,"affected":max(1,chosen.count),
            "committedAt":ISO8601DateFormatter().string(from: Date()),"expiresAt":issued+86400]])
    }
}


private enum CollectionUIFixture {
    static func reply(_ request: URLRequest) -> PREPasswordSession.Reply? {
        guard let url = request.url else { return nil }
        let path = "/api/workspace/collections/v1"
        guard url.path == "/api/workspace/mail-identities" || url.path.hasPrefix(path) else { return nil }
        let rejected = PREPasswordSession.Reply(status: 400, body: Data())
        guard request.httpMethod == "GET", let query = url.query ?? (url.path == "/api/workspace/mail-identities" ? "" : nil)
        else { return rejected }
        if url.path == "/api/workspace/mail-identities" {
            return .init(status: 200, body: Data(#"{"ok":true,"data":{"domains":[{"id":"domain","domain_name":"example.test","owner_user_id":"owner","enabled":1}],"addresses":[{"id":"addr","email":"owner@example.test","domain_id":"domain","owner_user_id":"owner","receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":null}]}}"#.utf8))
        }
        let source: String
        if query.hasPrefix("collection=archive&") { source = "archive" }
        else if query.hasPrefix("collection=starred&") { source = "starred" }
        else if query.hasPrefix("collection=label&label=label-1&") { source = "label" }
        else { return rejected }
        let labeled = source == "label"
        let incoming = source == "starred"
        let scope = "collection=" + source + (labeled ? "&label=label-1" : "")
        let id = incoming ? "email:mail-1" : "sent.1"
        let kind = incoming ? "inbound" : "message"
        let folder = incoming ? "inbox" : "sent"
        let revision = String(repeating: String(source.prefix(1)), count: 43)
        let until = Int(Date().timeIntervalSince1970) + 200
        let common: [String: Any] = ["version": 1, "collection": source, "identityFilter": NSNull(),
                                      "labelId": labeled ? "label-1" as Any : NSNull()]
        var item: [String: Any] = [
            "id": id, "entityKind": kind, "folder": folder, "ownerUserId": "owner", "addressId": "addr",
            "domainId": "domain", "addressEmail": "owner@example.test", "status": "active",
            "archivedAt": "2026-08-20T10:20:30.456Z", "labelName": labeled ? "Travel" as Any : NSNull(),
            "subject": incoming ? "Field notes" : "Sent tickets", "sentAt": "2026-08-19T00:00:00Z",
            "read": false, "starred": true, "deliveryStatus": NSNull(), "revision": revision
        ]
        let result: [String: Any]
        let header = request.value(forHTTPHeaderField: "X-Collection-Proof")
        if url.path == path, query == scope + "&limit=20", header == nil {
            item["expiresAt"] = until
            item["proof"] = "cp1.\(until).\(revision)." + String(repeating: "x", count: 43)
            var page = common
            page["messages"] = [item]
            page["limit"] = 20
            page["nextCursor"] = NSNull()
            page["hasMore"] = false
            result = ["page": page]
        } else {
            let target = incoming ? "email%3Amail-1" : id
            guard url.path == path + "/detail",
                  query == scope + "&entityKind=\(kind)&id=\(target)&folder=\(folder)&addressId=addr&domainId=domain",
                  let header, let end = Int(header.split(separator: ".").dropFirst().first ?? ""),
                  header == "cp1.\(end).\(revision)." + String(repeating: "x", count: 43) else { return rejected }
            item["expiresAt"] = end
            item["from"] = ["name": "Sender", "email": incoming ? "sender@example.test" : "owner@example.test"]
            item["to"] = incoming ? [] : [["name": "Reader", "email": "reader@example.test"]]
            item["cc"] = [["name": "Travel", "email": "copy@example.test"]]
            item["replyTo"] = [["name": "Team", "email": "team@example.test"]]
            item["bodyState"] = "text"
            item["body"] = "Full \(source) <b>ticket</b>"
            result = common.merging(item) { first, _ in first }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["ok": true, "data": result, "requestId": "fixture"])
        else { return rejected }
        return .init(status: 200, body: data)
    }
}

private actor RestoreUIFixture {
    private var receipt: Data?

    func handle(_ request: URLRequest) -> PREPasswordSession.Reply? {
        guard let url = request.url else { return nil }
        func reply(_ data: String) -> PREPasswordSession.Reply {
            .init(status: 200, body: Data(#"{"ok":true,"data":\#(data)}"#.utf8))
        }
        if url.path == "/api/workspace/mail-identities" && request.httpMethod == "GET" {
            return reply(#"{"domains":[{"id":"domain","owner_user_id":"owner","domain_name":"example.test"}],"addresses":[{"id":"addr","owner_user_id":"owner","domain_id":"domain","email":"owner@example.test"}]}"#)
        }
        guard url.path == "/api/workspace/trash/restore/v1" else { return nil }
        let invalid = PREPasswordSession.Reply(status: 400, body: Data())
        let row = #"{"id":"email:mail-1","entityKind":"inbound","ownerUserId":"owner","addressId":"addr","domainId":"domain","email":"owner@example.test","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","deletedAt":"2026-08-21T00:00:00Z","subject":"Field notes","revision":"cc420e235dd30f69b4aefed8ef85308ad862f5a471cad45b7ce886d8f929acfa","originalFolder":"archive"}"#
        if url.query == "limit=20", request.httpMethod == "GET" {
            return reply(#"{"version":1,"items":[\#(receipt == nil ? row : "")],"nextCursor":null}"#)
        }
        guard url.query == "folder=trash&entityKind=inbound&id=email%3Amail-1",
              let parsed = try? JSONDecoder().decode(TrashRestoreItem.self, from: Data(row.utf8)) else { return invalid }
        if request.httpMethod == "GET" {
            if request.value(forHTTPHeaderField: "X-Trash-Revision") == parsed.revision, receipt == nil {
                return reply(#"{"version":1,"item":\#(row)}"#)
            }
            guard let receipt, let op = request.value(forHTTPHeaderField: "X-Trash-Operation-Id"),
                  let proof = try? RestoreProof(parsed, operation: op),
                  request.value(forHTTPHeaderField: "X-Trash-Request-SHA256") == proof.digest else { return invalid }
            return .init(status: 200, body: receipt)
        }
        guard request.httpMethod == "POST", receipt == nil,
              let input = try? JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data()),
              let op = input["operationId"], input["revision"] == parsed.revision, input["ownerUserId"] == "owner",
              let proof = try? RestoreProof(parsed, operation: op) else { return invalid }
        let now = ISO8601DateFormatter().string(from: Date())
        let result = reply(#"{"operation":{"version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"inbound","id":"email:mail-1","operationId":"\#(op)","requestSha256":"\#(proof.digest)","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","restoredAt":"\#(now)","expiresAt":\#(proof.expires)}}"#)
        receipt = result.body
        return .init(status: 503, body: Data())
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
#endif
