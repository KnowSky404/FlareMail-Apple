#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// A non-actionable Owner trash projection. Retain no body, addresses or URLs.
public struct TrashSummary: Identifiable, Sendable, Decodable {
    public enum Folder: String, Sendable, Decodable { case inbox, archive, sent, drafts }
    private enum Kind: String, Decodable { case workspace, draft, inbound }
    private struct Item: Decodable {
        let id, source, subject: String
        let folder: Folder
        let archivedAt: String?
    }
    private enum Keys: CodingKey { case id, kind, deletedAt, originalFolder, message }

    public let id: String
    public let originalFolder: Folder
    public let subject: String
    public let deletedAt: Date

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        let key = try fields.decode(String.self, forKey: .id)
        let kind = try fields.decode(Kind.self, forKey: .kind)
        let rawDate = try fields.decode(String.self, forKey: .deletedAt)
        let message = try fields.decode(Item.self, forKey: .message)
        originalFolder = try fields.decode(Folder.self, forKey: .originalFolder)
        guard let deletion = MailSummaryTimestamp.parse(rawDate),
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
        if let archived = message.archivedAt {
            guard message.folder == .inbox, originalFolder == .archive, MailSummaryTimestamp.parse(archived) != nil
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
