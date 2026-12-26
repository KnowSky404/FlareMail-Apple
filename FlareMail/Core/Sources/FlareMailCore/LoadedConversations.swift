#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Display hints from the mailbox summary only. Never a trust or action boundary.
struct ConversationPage: Decodable {
    private enum Keys: CodingKey {
        case query, identityFilter, deliveryStatus, labelId, limit, filter, category, messages
    }

    struct Headers: Decodable {
        let messageId, references, inReplyTo, threadKey: String?
        let recipientAddressId, envelopeRecipient, body, quarantinedAt, deletedAt: String?
    }

    let filter, category: String
    let messages: [Headers]

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        guard try values.decode(String.self, forKey: .query).isEmpty,
              try values.decodeNil(forKey: .identityFilter),
              try values.decodeNil(forKey: .deliveryStatus),
              try values.decodeIfPresent(String.self, forKey: .labelId) == nil,
              try values.decode(Int.self, forKey: .limit) == 40
        else { throw ReadOnlyClient.Failure.invalidResponse }
        filter = try values.decode(String.self, forKey: .filter)
        category = try values.decode(String.self, forKey: .category)
        messages = try values.decode([Headers].self, forKey: .messages)
    }
}

struct ConversationHint: Sendable {
    struct Key: Hashable, Sendable {
        let sender, recipient, addressID, root: String
    }

    let key: Key
    let messageID, filter, category: String

    init?(_ page: ConversationPage, index: Int, row: ReadOnlyClient.Summary, folder: ReadOnlyClient.Mailbox) {
        let headers = page.messages[index]
        guard row.source == .inbound, row.folder == .inbox, folder != .sent,
              row.id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
              folder == .archive ? row.archivedAt.flatMap(MailSummaryTimestamp.parse) != nil : row.archivedAt == nil,
              headers.body == "", headers.quarantinedAt == nil, headers.deletedAt == nil,
              let addressID = headers.recipientAddressId,
              addressID.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil,
              let recipient = headers.envelopeRecipient, recipient == row.toEmail,
              Self.token(recipient), Self.token(row.fromEmail),
              let own = Self.ids(headers.messageId), own.count == 1, let id = own.first,
              let references = Self.ids(headers.references), let parent = Self.ids(headers.inReplyTo),
              parent.count <= 1, references.last == nil || parent.isEmpty || references.last == parent.first,
              !references.contains(id), !parent.contains(id)
        else { return nil }
        let root = references.first ?? parent.first ?? id
        guard headers.threadKey == "rfc:" + root else { return nil }
        key = Key(sender: row.fromEmail, recipient: recipient, addressID: addressID, root: root)
        messageID = id
        filter = page.filter
        category = page.category
    }

    private static func token(_ value: String) -> Bool {
        value.utf8.count <= 254 && value.wholeMatch(of: #/[A-Za-z0-9._+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+/#) != nil
    }

    private static func ids(_ value: String?) -> [String]? {
        guard let value else { return [] }
        guard !value.isEmpty, value.utf8.count <= 2048 else { return nil }
        var result: [String] = []
        for part in value.split(separator: " ") {
            let id = part.first == "<" && part.last == ">" ? String(part.dropFirst().dropLast()) : String(part)
            guard token(id) else { return nil }
            result.append(id.lowercased())
        }
        return result.isEmpty ? nil : result
    }
}

public struct LoadedConversation: Identifiable, Sendable {
    public let id: String
    public let rows: [ReadOnlyClient.Summary]
    public var unread: Int { rows.filter { !$0.read }.count }

    /// Keep first occurrence order, original rows and every unlinked singleton.
    /// An empty result tells the list to use the original flat presentation.
    static func groups(_ rows: [ReadOnlyClient.Summary]) -> [Self] {
        var buckets: [ConversationHint.Key: [ReadOnlyClient.Summary]] = [:]
        for row in rows {
            if let key = row.conversation?.key { buckets[key, default: []].append(row) }
        }
        let linked = buckets.filter { key, members in
            guard members.count > 1 else { return false }
            let ids = Set(members.compactMap { $0.conversation?.messageID })
            return ids.contains(key.root) && ids.count == members.count
        }
        guard !linked.isEmpty else { return [] }
        return rows.compactMap { row in
            guard let key = row.conversation?.key, let members = linked[key] else {
                return Self(id: row.id, rows: [row])
            }
            return members.first?.id == row.id ? Self(id: row.id, rows: members) : nil
        }
    }
}
#endif
