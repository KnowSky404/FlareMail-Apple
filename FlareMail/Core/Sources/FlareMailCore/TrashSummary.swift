#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// A non-actionable Owner trash projection. Retain no body, addresses or URLs.
public struct TrashSummary: Identifiable, Sendable, Decodable {
    public enum Folder: String, Sendable, Decodable, CaseIterable { case inbox, archive, sent, drafts }
    public enum Kind: String, Sendable, Decodable { case workspace, draft, inbound }

    /// Filters only in-memory metadata. No query, URL or action token.
    public struct Filter: Sendable, Equatable {
        public enum Flag: Sendable { case all, unread, starred }
        public var subject = ""
        public var folder: Folder?
        public var flag: Flag = .all

        public init() {}
        private var term: String { subject.trimmingCharacters(in: .whitespacesAndNewlines) }
        public var active: Bool { !term.isEmpty || folder != nil || flag != .all }

        public func results(in rows: [TrashSummary]) -> [TrashSummary] {
            let needle = term
            return rows.filter { row in
                guard folder == nil || row.originalFolder == folder,
                      flag != .starred || row.starred == true,
                      flag != .unread || row.read == false else { return false }
                return needle.isEmpty || row.subject.range(of: needle,
                    options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
            }
        }
    }

    private struct Item: Decodable {
        let id, source, subject: String
        let folder: Folder
        let archivedAt, sentAt, quarantinedAt, deletedAt: String?
        let read, starred: Bool?
    }
    private enum Keys: CodingKey { case id, kind, deletedAt, originalFolder, message }

    public let id: String
    public let observation = UUID()
    public let kind: Kind
    public let messageTime, archiveTime: Date?
    public let read, starred: Bool?
    public let originalFolder: Folder
    public let subject: String
    public let deletedAt: Date

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        let key = try fields.decode(String.self, forKey: .id)
        kind = try fields.decode(Kind.self, forKey: .kind)
        let rawDate = try fields.decode(String.self, forKey: .deletedAt)
        let message = try fields.decode(Item.self, forKey: .message)
        originalFolder = try fields.decode(Folder.self, forKey: .originalFolder)
        messageTime = message.sentAt.flatMap(MailSummaryTimestamp.parse)
        archiveTime = message.archivedAt.flatMap(MailSummaryTimestamp.parse)
        read = kind == .draft ? nil : message.read
        starred = message.starred
        guard let deletion = MailSummaryTimestamp.parse(rawDate),
              message.quarantinedAt == nil, message.deletedAt == nil || message.deletedAt == rawDate,
              message.sentAt == nil || messageTime != nil,
              key.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil, key == message.id,
              message.subject.utf8.count <= 4096 else { throw PREPasswordSession.Failure.invalidResponse }
        switch (kind, message.source, message.folder) {
        case (.inbound, "inbound", .inbox):
            guard key.hasPrefix("email:"), key.count > 6 else { throw PREPasswordSession.Failure.invalidResponse }
        case (.workspace, "workspace", .inbox), (.workspace, "workspace", .sent),
             (.draft, "workspace", .drafts):
            break
        default:
            throw PREPasswordSession.Failure.invalidResponse
        }
        if message.archivedAt != nil {
            guard message.folder == .inbox, originalFolder == .archive, archiveTime != nil
            else { throw PREPasswordSession.Failure.invalidResponse }
        } else if message.folder != originalFolder {
            throw PREPasswordSession.Failure.invalidResponse
        }
        id = kind.rawValue + ":" + key
        subject = message.subject
        deletedAt = deletion
    }

    struct Page: Decodable, Sendable {
        let items: [TrashSummary]
        let nextCursor: String?
        private enum Keys: CodingKey { case items, nextCursor, hasMore }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            items = try fields.decode([TrashSummary].self, forKey: .items)
            nextCursor = try fields.decode(String?.self, forKey: .nextCursor)
            let more = try fields.decode(Bool.self, forKey: .hasMore)
            guard items.count <= 20, more == (nextCursor != nil), !more || !items.isEmpty,
                  nextCursor.map({ $0.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil }) ?? true
            else { throw PREPasswordSession.Failure.invalidResponse }
        }
    }
}
#endif
