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

private enum BundledReadDemo {
    private struct Row: Encodable {
        let id, source, folder, fromName, fromEmail, toEmail, subject: String
        let preview = ""
        let sentAt = "2026-01-01T10:00:00Z"
        let read = true
    }

    private struct Page: Encodable {
        let folder: String
        let messages: [Row]
        let nextCursor: String? = nil
        let hasMore = false
    }

    private struct Envelope<Payload: Encodable>: Encodable {
        let ok = true
        let data: Payload
    }

    private static let recipient = "reader@demo.example"
    private static let inbound = Row(
        id: "email:demo-inbound", source: "inbound", folder: "inbox",
        fromName: "Juniper Library", fromEmail: "desk@juniper.example",
        toEmail: recipient, subject: "Your library hold is ready"
    )
    private static let sent = Row(
        id: "demo-sent", source: "workspace", folder: "sent",
        fromName: "Demo Reader", fromEmail: recipient,
        toEmail: "desk@juniper.example", subject: "Thanks for holding the book"
    )

    static func response(for url: URL) throws -> ReadOnlyClient.Response {
        switch url.path {
        case "/api/workspace/mailbox":
            let folder = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "folder" })?.value
            switch folder {
            case "inbox": return try page("inbox", rows: [inbound])
            case "sent": return try page("sent", rows: [sent])
            case "archive": return try page("archive", rows: [])
            default: return .init(status: 400, data: Data())
            }
        case "/api/workspace/messages/email:demo-inbound/detail":
            return try encode(["detail": [
                "body": "The book is at the front desk through Sunday.",
                "envelopeRecipient": recipient
            ]])
        case "/api/workspace/messages/demo-sent/body":
            return try encode(["body": "Thanks. I’ll stop by before Sunday."])
        default:
            return .init(status: 404, data: Data())
        }
    }

    private static func page(_ folder: String, rows: [Row]) throws -> ReadOnlyClient.Response {
        try encode(["page": Page(folder: folder, messages: rows)])
    }

    private static func encode<Payload: Encodable>(_ payload: Payload) throws -> ReadOnlyClient.Response {
        try .init(status: 200, data: JSONEncoder().encode(Envelope(data: payload)))
    }
}
