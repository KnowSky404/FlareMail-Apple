#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation

/// Optional evidence from the original mailbox. It confers no permission to read a body.
struct InboxSearchPage: Sendable {
    struct Row: Decodable, Sendable {
        let ownerUserId, entityKind, body: String
        let hasAttachments: Bool?
        let envelopeRecipient: String?
        let recipientAddressId, inboxCategory, deletedAt, quarantinedAt, deliveryStatus: String?
    }
    let query, filter, category: String
    let messages: [Row]
    var owner: String? { messages.first?.ownerUserId }

    private enum Key: CodingKey {
        case section, query, filter, category, identityFilter, deliveryStatus, labelId, limit, messages, nextCursor
    }

    init?(decoder: Decoder, page: ReadOnlyClient.Page) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        query = try fields.decode(String.self, forKey: .query)
        guard page.folder == .inbox, query.isEmpty || TypedSentPage.supportsSearch(query),
              !query.contains("\u{fffd}"), try fields.decode(String.self, forKey: .section) == "inbox",
              try fields.decodeNil(forKey: .identityFilter), try fields.decodeNil(forKey: .deliveryStatus),
              try fields.decodeNil(forKey: .labelId), try fields.decode(Int.self, forKey: .limit) == 40,
              (1...40).contains(page.messages.count), fields.contains(.nextCursor),
              page.hasMore == (page.nextCursor != nil), page.nextCursor.map(ReadOnlyClient.validScopedCursor) ?? true
        else { return nil }
        filter = try fields.decode(String.self, forKey: .filter)
        category = try fields.decode(String.self, forKey: .category)
        messages = try fields.decode([Row].self, forKey: .messages)
        guard let first = messages.first, messages.count == page.messages.count,
              first.ownerUserId.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil else { return nil }
        for (hit, summary) in zip(messages, page.messages) {
            guard hit.ownerUserId == first.ownerUserId, hit.body.isEmpty,
                  hit.entityKind == (summary.source == .inbound ? "inbound" : "message"),
                  hit.deletedAt == nil, hit.quarantinedAt == nil, summary.archivedAt == nil,
                  hit.deliveryStatus == nil else { return nil }
        }
    }
}
#endif
