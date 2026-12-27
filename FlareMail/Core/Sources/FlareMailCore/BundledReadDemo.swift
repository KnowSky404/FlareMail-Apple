#if !FLAREMAIL_SELF_HOSTED || (os(macOS) && SWIFT_PACKAGE) || (DEBUG && targetEnvironment(simulator) && (FLAREMAIL_INTERNAL_FEATURE_UI_TEST || FLAREMAIL_OUTBOUND_EDITOR_UI_TEST))
import Foundation

extension OfflineReadPresentation {
    /// A new synthetic session, wholly isolated from account state and networking.
    public static func bundledDemo() throws -> OfflineReadPresentation {
        let origin = URL(string: "https://read-demo.example")!
        let owner = "bundled-fixture"
        let client = try ReadOnlyClient(
            origin: origin,
            ownerID: owner,
            session: .authorized(origin: origin, ownerID: owner,
                                 capabilities: [.mailbox, .inboundDetail, .sentBody],
                                 expiresAt: .distantFuture),
            authorizedGET: { try BundledReadDemo.response(for: $0) }
        )
        return OfflineReadPresentation(client: client)
    }
}

enum BundledReadDemo {
    private struct Row: Encodable {
        let id, source, folder, fromName, fromEmail, toEmail, subject: String
        var preview = ""
        var sentAt = "2026-01-01T10:00:00Z"
        var read = true
        var starred = false
        var needsAttention = false
        var ownerUserId: String?
        var entityKind: String?
        var recipientAddressId: String?
        var envelopeRecipient: String?
        var messageId: String?
        var body: String?
    }

    private struct Page: Encodable {
        let folder: String
        let messages: [Row]
        let nextCursor: String?
        var hasMore: Bool { nextCursor != nil }

        private enum CodingKeys: String, CodingKey { case folder, messages, nextCursor, hasMore }
        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(folder, forKey: .folder)
            try values.encode(messages, forKey: .messages)
            try values.encode(nextCursor, forKey: .nextCursor)
            try values.encode(hasMore, forKey: .hasMore)
        }
    }

    private struct Envelope<Payload: Encodable>: Encodable {
        let ok = true
        let data: Payload
    }

    private static let recipient = "reader@demo.example"
    private static let inbound = Row(
        id: "email:demo-inbound", source: "inbound", folder: "inbox",
        fromName: "Juniper Library", fromEmail: "desk@juniper.example",
        toEmail: recipient, subject: "Your library hold is ready",
        preview: "The book is at the front desk through Sunday.", sentAt: "2026-04-02T09:30:00Z", starred: true,
        ownerUserId: "owner", entityKind: "inbound", recipientAddressId: "library-reader",
        envelopeRecipient: recipient, messageId: "<hold.42@demo.example>", body: ""
    )
    private static let secondInbound = Row(
        id: "email:demo-inbound-second", source: "inbound", folder: "inbox",
        fromName: "Second Test Sender", fromEmail: "sender@demo.example",
        toEmail: recipient, subject: "Second test message",
        preview: "Your second test message is ready.", read: false
    )
    private static let archived = Row(
        id: "email:demo-archive", source: "inbound", folder: "inbox",
        fromName: "Archive Test Sender", fromEmail: "archive@demo.example",
        toEmail: recipient, subject: "Archived test message"
    )
    private static let sent = Row(
        id: "demo-sent", source: "workspace", folder: "sent",
        fromName: "Demo Reader", fromEmail: recipient,
        toEmail: "desk@juniper.example", subject: "Thanks for holding the book",
        preview: "Thanks. I’ll stop by before Sunday."
    )

    private static let deliveryIssue = Row(
        id: "demo-delivery-issue", source: "workspace", folder: "sent",
        fromName: "Demo Reader", fromEmail: recipient,
        toEmail: "delivery@demo.example", subject: "Delivery needs attention", needsAttention: true
    )

    static func response(for url: URL, paginated: Bool = false) throws -> ReadOnlyClient.Response {
        switch url.path {
        case "/api/workspace/mailbox/metrics":
            guard url.query == nil else { return .init(status: 400, data: Data()) }
            let count = paginated ? 2 : 1
            let unread = paginated ? 1 : 0
            return navigationMetrics(inbox: count, unread: unread)
        case "/api/workspace/mailbox":
            let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let folder = params.first(where: { $0.name == "folder" })?.value
            let query = params.first(where: { $0.name == "q" })?.value ?? ""
            let filter = params.first(where: { $0.name == "filter" })?.value ?? "all"
            #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
            if let value = params.first(where: { $0.name == "category" })?.value {
                guard folder == "inbox", let category = IdentityMail.Category(rawValue: value), category != .all,
                      !params.contains(where: { $0.name == "cursor" || $0.name == "status" })
                else { return .init(status: 400, data: Data()) }
                let candidates: [Row] = category == .primary ? [inbound] : category == .updates ? [secondInbound] : []
                let rows = candidates.filter { row in
                    fixtureSearchMatches(query, row: row) &&
                        (filter == "all" || (filter == "starred" && row.starred) || (filter == "unread" && !row.read))
                }
                let data = try JSONEncoder().encode(rows)
                guard var messages = try JSONSerialization.jsonObject(with: data) as? [[String: Any]]
                else { throw ReadOnlyClient.Failure.invalidResponse }
                for index in messages.indices {
                    messages[index]["inboxCategory"] = value
                    messages[index]["body"] = ""
                }
                let result: [String: Any] = [
                    "folder": "inbox", "filter": filter, "category": value, "identityFilter": NSNull(),
                    "query": query, "deliveryStatus": NSNull(), "messages": messages,
                    "limit": 40, "nextCursor": NSNull(), "hasMore": false
                ]
                let body = try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": result]])
                return .init(status: 200, data: body)
            }
            if let value = params.first(where: { $0.name == "status" })?.value {
                guard folder == "sent", let status = SentMetadata.Status(rawValue: value),
                      !params.contains(where: { $0.name == "cursor" || $0.name == "filter" })
                else { return .init(status: 400, data: Data()) }
                let candidates: [Row] = status == .submitted ? [sent] : status == .failed ? [deliveryIssue] : []
                let rows = candidates.filter { fixtureSearchMatches(query, row: $0) }
                let data = try JSONEncoder().encode(rows)
                guard var messages = try JSONSerialization.jsonObject(with: data) as? [[String: Any]]
                else { throw ReadOnlyClient.Failure.invalidResponse }
                for index in messages.indices {
                    messages[index]["deliveryStatus"] = value
                    messages[index]["body"] = ""
                }
                let result: [String: Any] = [
                    "folder": "sent", "filter": "all", "category": "all", "identityFilter": NSNull(),
                    "query": query, "deliveryStatus": value, "messages": messages,
                    "limit": 40, "nextCursor": NSNull(), "hasMore": false
                ]
                let body = try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": result]])
                return .init(status: 200, data: body)
            }
            #endif
            if paginated, !query.isEmpty || filter != "all" {
                // This is intentionally a bounded UI fixture, not a replica
                // of the upstream search parser or index.
                let candidates: [Row]
                switch folder {
                case "inbox": candidates = [inbound, secondInbound]
                case "archive": candidates = [archived]
                case "sent": candidates = [sent, deliveryIssue]
                default: return .init(status: 400, data: Data())
                }
                guard let folder else { return .init(status: 400, data: Data()) }
                return try page(folder, rows: candidates.filter { row in
                    fixtureSearchMatches(query, row: row)
                        && (filter == "all" || (filter == "starred" && row.starred) || (filter == "unread" && !row.read) || (filter == "attention" && row.needsAttention))
                })
            }
            switch folder {
            case "inbox" where paginated:
                let cursor = params.first(where: { $0.name == "cursor" })?.value
                if cursor == "synthetic+second" { return try page("inbox", rows: [secondInbound]) }
                if cursor == nil {
                    #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
                    let rows = try JSONSerialization.jsonObject(with: JSONEncoder().encode([inbound]))
                    let scope: [String: Any] = [
                        "folder": "inbox", "section": "inbox", "messages": rows, "limit": 40, "filter": "all",
                        "query": "", "category": "all", "identityFilter": NSNull(), "labelId": NSNull(),
                        "deliveryStatus": NSNull(), "hasMore": true, "nextCursor": "synthetic+second"
                    ]
                    return .init(status: 200, data: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["page": scope]]))
                    #else
                    return try page("inbox", rows: [inbound], next: "synthetic+second")
                    #endif
                }
                return .init(status: 400, data: Data())
            case "inbox": return try page("inbox", rows: [inbound])
            case "sent": return try page("sent", rows: paginated ? [sent, deliveryIssue] : [sent])
            case "archive": return try page("archive", rows: paginated ? [archived] : [])
            default: return .init(status: 400, data: Data())
            }
        case "/api/workspace/messages/email:demo-inbound/detail" where paginated:
            return .init(status: 200, data: Data(#"{"ok":true,"data":{"detail":{"hasHtml":true,"recipientAddressId":"library-reader","date":"2026-04-02T09:30:00Z","rawSize":8321,"messageId":"<hold.42@demo.example>","inReplyTo":"<request@demo.example>","replyTo":[{"email":"desk@demo.example"}],"authenticationResults":[{"method":"spf","result":"pass"},{"method":"dkim","result":"fail"},{"method":"dmarc","result":"none"}],"headers":[{"name":"Bcc","value":"never@hidden.invalid"}],"body":"The book is at the front desk through Sunday.","envelopeRecipient":"reader@demo.example","toAddresses":[{"name":"Primary Reader","email":"primary@demo.example"},{"name":"Observer","email":"observer@demo.example"}],"ccAddresses":[{"name":"Library Team","email":"team@demo.example"}],"attachments":[{"filename":"library-note.txt","size":815,"contentType":"text/plain","inline":true,"downloadUrl":"https://blocked.invalid/never-fetch"}]}}}"#.utf8))
        case "/api/workspace/messages/email:demo-inbound/detail":
            return try encode(["detail": [
                "body": "The book is at the front desk through Sunday.",
                "envelopeRecipient": recipient
            ]])
        case "/api/workspace/messages/email:demo-inbound-second/detail" where paginated:
            return try encode(["detail": [
                "body": "Your second test message is ready.", "envelopeRecipient": recipient
            ]])
        case "/api/workspace/messages/email:demo-archive/detail" where paginated:
            return try encode(["detail": [
                "body": "This test message is archived.", "envelopeRecipient": recipient
            ]])
        case "/api/workspace/messages/demo-sent/body":
            return try encode(["body": "Thanks. I’ll stop by before Sunday."])
        case "/api/workspace/messages/demo-delivery-issue/body" where paginated:
            return try encode(["body": "Synthetic delivery failure example."])
        default:
            return .init(status: 404, data: Data())
        }
    }

    // Exact fixture cases exercise native field-query construction without
    // claiming to implement the real Web parser or search index.
    private static func fixtureSearchMatches(_ query: String, row: Row) -> Bool {
        switch query {
        case #"cc:"team@demo.example" attachment:yes"#, "attachment:yes": return row.id == inbound.id
        case "attachment:no": return row.id != inbound.id
        case #"subject:"Second test""#: return row.subject.localizedCaseInsensitiveContains("Second test")
        case #"from:"Juniper Library""#: return row.fromName == "Juniper Library"
        case #"to:"reader@demo.example""#: return row.toEmail == recipient
        default: return query.isEmpty || row.subject.localizedCaseInsensitiveContains(query)
        }
    }

    static func navigationMetrics(inbox: Int, unread: Int) -> ReadOnlyClient.Response {
        .init(status: 200, data: Data("""
            {"ok":true,"data":{"metrics":{"inboxCount":\(inbox),"unreadCount":\(unread),"draftsCount":0},"metricsScope":{"identityFilter":null}}}
            """.utf8))
    }

    #if FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
    static func triagePage(_ url: URL, read: Bool, starred: Bool, archived: Bool) throws -> ReadOnlyClient.Response {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let folder = items.first { $0.name == "folder" }?.value ?? ""
        let filter = items.first { $0.name == "filter" }?.value ?? "all"
        let query = items.first { $0.name == "q" }?.value ?? ""
        var row = inbound
        row.read = read
        row.starred = starred
        let matchesFolder = archived ? folder == "archive" : folder == "inbox"
        let matchesFilter = filter == "all" || (filter == "starred" && starred) || (filter == "unread" && !read)
        let matchesQuery = query.isEmpty || row.subject.localizedCaseInsensitiveContains(query)
        return try page(folder, rows: matchesFolder && matchesFilter && matchesQuery ? [row] : [])
    }
    #endif

    #if FLAREMAIL_SELF_HOSTED_UI_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
    /// A bounded, deterministic synthetic mailbox for list/layout regression.
    /// It is not an emulation of the upstream search implementation.
    static func largeListResponse(for url: URL, delayedReaderVisit: Int? = nil) throws -> ReadOnlyClient.Response {
        if url.path == "/api/workspace/mailbox" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard let folder = items.first(where: { $0.name == "folder" })?.value,
                  ["inbox", "archive", "sent"].contains(folder),
                  !items.contains(where: { $0.name == "cursor" }) else {
                return .init(status: 400, data: Data())
            }
            guard folder == "inbox" else { return try response(for: url, paginated: true) }
            let query = items.first(where: { $0.name == "q" })?.value ?? ""
            let filter = items.first(where: { $0.name == "filter" })?.value ?? "all"
            let rows: [Row] = (1...500).map { index in
                let number = String(format: "%03d", index)
                return Row(
                    id: "email:large-list-\(number)", source: "inbound", folder: "inbox",
                    fromName: index == 3 ? "Long synthetic sender with several words and a very long name" : "Synthetic Sender \(number)",
                    fromEmail: "sender-\(number)@mailbox.example",
                    toEmail: recipient, subject: "Synthetic message \(number)",
                    preview: index.isMultiple(of: 5) ? "" : "A synthetic preview for message \(number). No real mail.",
                    sentAt: index == 4 ? "2026-02-31T10:00:00Z" :
                        (index == 2 ? "2025-01-01T10:00:00Z" : "2026-01-01T10:00:00Z"),
                    read: index.isMultiple(of: 2), starred: index.isMultiple(of: 7)
                )
            }.filter { row in
                let matchesFilter = filter == "all" || (filter == "unread" && !row.read) || (filter == "starred" && row.starred)
                let matchesQuery = query.isEmpty || row.subject.localizedCaseInsensitiveContains(query)
                return matchesFilter && matchesQuery
            }
            return try page(folder, rows: rows)
        }
        let prefix = "/api/workspace/messages/email:large-list-"
        let suffix = "/detail"
        if url.path.hasPrefix(prefix), url.path.hasSuffix(suffix) {
            let identifier = url.path.dropFirst(prefix.count).dropLast(suffix.count)
            if let index = Int(identifier), (1...500).contains(index),
               identifier == String(format: "%03d", index) {
                let visit = delayedReaderVisit.map { " Request \($0)." } ?? ""
                return try encode(["detail": [
                    "body": "Synthetic body for message \(identifier)."+visit,
                    "envelopeRecipient": recipient
                ]])
            }
        }
        return try response(for: url, paginated: true)
    }
    #endif

    private static func page(_ folder: String, rows: [Row], next: String? = nil) throws -> ReadOnlyClient.Response {
        try encode(["page": Page(folder: folder, messages: rows, nextCursor: next)])
    }

    private static func encode<Payload: Encodable>(_ payload: Payload) throws -> ReadOnlyClient.Response {
        try .init(status: 200, data: JSONEncoder().encode(Envelope(data: payload)))
    }
}
#endif
