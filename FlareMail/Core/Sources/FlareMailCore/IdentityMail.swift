#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Read-only projection, separate from the actionable Owner-wide reader.
public struct IdentityMail: Sendable {
    public enum Category: String, CaseIterable, Sendable {
        case all, primary, transactions, security, updates, subscriptions, promotions
    }

    public enum Scope: String, CaseIterable, Sendable {
        case inbox, unread, archive, sent, drafts
        var folder: String { self == .unread ? "inbox" : rawValue }
        var filter: String { self == .unread ? "unread" : "all" }
    }

    public struct Row: Sendable, Identifiable {
        public let id, subject: String
        public let date: Date
        public let read: Bool
        let token = UUID()
        let target: MailCollection.Target?
        public var canReadText: Bool { target != nil }
    }

    public struct Reading: Sendable {
        public let row: Row
        public internal(set) var text: String?
        public internal(set) var failed = false
        let stamp = UUID()
    }

    public internal(set) var reading: Reading?

    public let scope: Scope
    public let category: Category
    public private(set) var rows: [Row] = []
    public internal(set) var loading = false
    public internal(set) var failed = false
    public var hasMore: Bool { cursor != nil }
    let stamp = UUID()
    private(set) var cursor: String?
    private var cursors: Set<String> = []

    init(scope: Scope, category: Category) {
        self.scope = scope
        self.category = category
    }

    private struct Envelope: Decodable {
        struct Payload: Decodable { let page: Page }
        let ok: Bool
        let data: Payload
    }

    private struct Page: Decodable {
        struct Filter: Decodable { let kind: IdentityCounts.Kind; let id: String }
        let folder, filter, category, query: String
        let identityFilter: Filter
        let messages: [Message]
        let limit: Int
        let hasMore: Bool
        let nextCursor: String?
        let deliveryStatus: Null
        struct Null: Decodable {
            init(from decoder: Decoder) throws {
                guard try decoder.singleValueContainer().decodeNil() else { throw PREPasswordSession.Failure.invalidResponse }
            }
        }
    }

    private struct Message: Decodable {
        let inboxCategory, messageId, envelopeRecipient: String?
        let source, folder, subject, id, sentAt: String
        let recipientAddressId, senderAddressId, archivedAt, deliveryStatus, deletedAt, quarantinedAt: String?
        let read: Bool

        func project(_ scope: Scope, addresses: Set<String>) throws -> Row {
            let invalid = PREPasswordSession.Failure.invalidResponse
            guard id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil,
                  subject.utf8.count <= 4096, let date = MailSummaryTimestamp.parse(sentAt),
                  deletedAt == nil, quarantinedAt == nil else { throw invalid }
            let target: MailCollection.Target?
            switch scope {
            case .inbox, .archive, .unread:
                guard folder == "inbox", let recipientAddressId, recipientAddressId.utf8.allSatisfy({ $0 < 128 }),
                      addresses.contains(recipientAddressId),
                      source == "workspace" || (source == "inbound" && id.hasPrefix("email:") && id.count > 6),
                      scope != .unread || !read else { throw invalid }
                if scope == .archive {
                    guard let archivedAt, MailSummaryTimestamp.parse(archivedAt) != nil else { throw invalid }
                } else if archivedAt != nil { throw invalid }
                target = .inboundSnapshot(id: id, folder: folder, source: source, sentAt: sentAt, messageId: messageId,
                                          envelopeRecipient: envelopeRecipient, recipientAddressId: recipientAddressId)
            case .sent, .drafts:
                guard folder == scope.folder, source == "workspace", archivedAt == nil,
                      let senderAddressId, senderAddressId.utf8.allSatisfy({ $0 < 128 }),
                      addresses.contains(senderAddressId),
                      (deliveryStatus == "draft") == (scope == .drafts) else { throw invalid }
                if scope == .drafts, let draft = ActiveDraft.collectionSnapshot(
                    id: id, subject: subject, sentAt: sentAt, folder: folder, source: source, deliveryStatus: deliveryStatus
                ) {
                    target = .draft(draft, senderID: senderAddressId)
                } else { target = nil }
            }
            return .init(id: source + ":" + id, subject: subject, date: date, read: read, target: target)
        }
    }

    mutating func receive(_ data: Data, option: IdentityCounts.Option, addresses: Set<String>) throws {
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        let page = envelope.data.page
        guard envelope.ok, page.identityFilter.kind == option.kind, page.identityFilter.id == option.key,
              page.folder == scope.folder, page.filter == scope.filter, page.category == category.rawValue, page.query.isEmpty,
              category == .all || page.messages.allSatisfy({ $0.inboxCategory == category.rawValue }),
              page.limit == 20, page.messages.count <= 20, page.hasMore == (page.nextCursor != nil),
              !page.hasMore || !page.messages.isEmpty,
              page.nextCursor.map({ !cursors.contains($0) && $0.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil }) ?? true
        else { throw PREPasswordSession.Failure.invalidResponse }
        let combined = rows + (try page.messages.map { try $0.project(scope, addresses: addresses) })
        guard Set(combined.map(\.id)).count == combined.count else { throw PREPasswordSession.Failure.invalidResponse }
        rows = combined
        cursor = page.nextCursor
        if let cursor { cursors.insert(cursor) }
    }
}
#endif
