#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation

/// Authenticated v3 list projection. Owner is a consistency check across responses,
/// never a request parameter or an alternative to the server's session.
struct TypedSentPage: Sendable {
    let owner: String?
    let query, filter: String
    let status: SentMetadata.Status?

    func matches(query expected: String, filter expectedFilter: ReadOnlyClient.MailboxFilter) -> Bool {
        query.utf8.elementsEqual(expected.utf8) && status == expectedFilter.sentStatus &&
            filter == (expectedFilter.sentStatus == nil ? expectedFilter.rawValue : "all")
    }

    // The server removes quotes and escapes before parsing state operators.
    // Permit only literal, known non-state prefixes. Any other ASCII colon
    // (including one inside an escaped expression) leaves summaries only.
    var supportsSearchDetails: Bool { Self.supportsSearch(query) }

    static func supportsSearch(_ query: String) -> Bool {
        guard !query.isEmpty, query.utf16.count <= 200 else { return false }
        let remainder = query.replacingOccurrences(
            of: #"(?:^| )(?:subject|from|to|cc|label|has|attachment|status|date|after|before):"#,
            with: " ", options: .regularExpression)
        return !remainder.utf8.contains(58)
    }

    private enum Keys: CodingKey {
        case section, category, identityFilter, deliveryStatus, labelId, query, filter, limit, messages, nextCursor
    }
    private struct Marker: Decodable {
        private enum Keys: CodingKey { case ownerUserId, entityKind }
        let present: Bool
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            present = fields.contains(.ownerUserId) || fields.contains(.entityKind)
        }
    }
    private struct Row: Decodable {
        let ownerUserId, entityKind, body: String
        let deliveryStatus, deletedAt, quarantinedAt: String?
    }

    init?(decoder: Decoder, page: ReadOnlyClient.Page) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        if !fields.contains(.section) {
            guard try !fields.decode([Marker].self, forKey: .messages).contains(where: \.present)
            else { throw ReadOnlyClient.Failure.invalidResponse }
            return nil
        }
        guard try fields.decode(String.self, forKey: .section) == "sent",
              try fields.decode(String.self, forKey: .category) == "all",
              try fields.decodeNil(forKey: .identityFilter), try fields.decodeNil(forKey: .labelId),
              try fields.decode(Int.self, forKey: .limit) == 40, page.messages.count <= 40,
              fields.contains(.nextCursor), page.hasMore == (page.nextCursor != nil),
              !page.hasMore || !page.messages.isEmpty,
              page.nextCursor.map(ReadOnlyClient.validScopedCursor) ?? true
        else { throw ReadOnlyClient.Failure.invalidResponse }
        query = try fields.decode(String.self, forKey: .query)
        filter = try fields.decode(String.self, forKey: .filter)
        status = try fields.decode(SentMetadata.Status?.self, forKey: .deliveryStatus)
        let rows = try fields.decode([Row].self, forKey: .messages)
        owner = rows.first?.ownerUserId
        for (item, row) in zip(rows, page.messages) {
            guard item.ownerUserId.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil,
                  item.ownerUserId == owner, item.entityKind == "message", item.body.isEmpty,
                  item.deletedAt == nil, item.quarantinedAt == nil, row.archivedAt == nil,
                  row.source == .workspace, row.folder == .sent,
                  status == nil || item.deliveryStatus == status?.rawValue
            else { throw ReadOnlyClient.Failure.invalidResponse }
        }
    }
}

struct SentDetailTarget: Sendable, Equatable {
    let nonce = UUID()
    let owner, id: String
    var isSearch = false

    private struct Response: Decodable {
        struct Payload: Decodable {
            let id, ownerUserId, entityKind, folder, body, bodyState: String
            let attachments: SentAttachmentSummary.List
            let deletedAt, quarantinedAt: String?
        }
        let ok: Bool
        let data: Payload
    }

    func verify(_ bytes: Data) throws -> SentMessageContent {
        guard bytes.count <= 2 * 1024 * 1024 else { throw PREPasswordSession.Failure.invalidResponse }
        let result = try JSONDecoder().decode(Response.self, from: bytes)
        let value = result.data
        guard result.ok, value.entityKind == "message", value.folder == "sent",
              value.deletedAt == nil, value.quarantinedAt == nil,
              value.ownerUserId.utf8.elementsEqual(owner.utf8), value.id.utf8.elementsEqual(id.utf8),
              value.body.utf8.count <= 256 * 1024, value.bodyState == (value.body.isEmpty ? "empty" : "text")
        else { throw PREPasswordSession.Failure.invalidResponse }
        var content = SentMessageContent(text: value.body, attachments: isSearch ? nil : value.attachments.files)
        content.exportProjection = !isSearch && (try? checkedWireObject(bytes,limit:2*1024*1024)) != nil
        return content
    }
}
#endif
