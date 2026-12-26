#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// A read-only snapshot. A collection row is not a mailbox action capability.
public struct MailCollection: Sendable {
    public enum Section: String, Identifiable, Sendable {
        case starred, labels
        public var id: String { rawValue }
    }

    public struct Label: Decodable, Identifiable, Sendable, Equatable {
        public let id, name: String
        var valid: Bool {
            id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil
                && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && name.unicodeScalars.count <= 48 && name.utf8.count <= 96
                && !name.unicodeScalars.contains { [.control, .format].contains($0.properties.generalCategory) }
        }
    }

    public struct Row: Identifiable, Sendable {
        public enum Folder: String, Sendable { case inbox, archive, sent, drafts }
        public let id, subject: String
        public let folder: Folder
        public let date: Date
        let token = UUID()
        let target: Target?
        public var canReadText: Bool { target != nil }
    }

    public struct Reading: Sendable {
        public let row: Row
        public internal(set) var text: String?
        public internal(set) var failed = false
        let stamp = UUID()
    }

    public internal(set) var reading: Reading?

    enum Target: Sendable {
        case draft(ActiveDraft, senderID: String?)
        case inbound(id: String, sentAt: String, messageID: String, recipient: String, addressID: String?)

        static func inboundSnapshot(id: String, folder: String, source: String, sentAt: String, messageId: String?,
                                    envelopeRecipient: String?, recipientAddressId: String?) -> Self? {
            guard source == "inbound", folder == "inbox",
                  id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
                  let messageId, let envelopeRecipient,
                  [messageId, envelopeRecipient].allSatisfy({
                      !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.utf8.count <= 1024 &&
                      !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
                  }),
                  recipientAddressId.map({ $0.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil }) ?? true
            else { return nil }
            return .inbound(id: id, sentAt: sentAt, messageID: messageId,
                            recipient: envelopeRecipient, addressID: recipientAddressId)
        }
    }

    private struct InboundPayload: Decodable {
        struct Detail: Decodable {
            let date, messageId, envelopeRecipient, body: String
            let recipientAddressId: String?
        }
        let detail: Detail
    }

    static func verifiedInboundText(_ data: Data, target: Target) throws -> String {
        let result = try JSONDecoder().decode(Envelope<InboundPayload>.self, from: data)
        let detail = result.data.detail
        guard case let .inbound(_, sentAt, messageID, recipient, addressID) = target, result.ok,
              detail.date == sentAt, detail.messageId.utf8.elementsEqual(messageID.utf8),
              detail.envelopeRecipient.utf8.elementsEqual(recipient.utf8),
              detail.recipientAddressId?.utf8.allSatisfy({ $0 < 128 }) ?? true,
              detail.recipientAddressId == addressID, detail.body.utf8.count <= 256 * 1024
        else { throw PREPasswordSession.Failure.invalidResponse }
        return detail.body
    }

    public enum Filter: String, Sendable, Decodable { case all, unread, starred }
    public internal(set) var query = ""
    public internal(set) var filter: Filter = .all
    public internal(set) var labels: [Label] = []
    public internal(set) var selected: Label?
    public internal(set) var rows: [Row] = []
    public internal(set) var loading = false
    public internal(set) var failed = false
    public var hasMore: Bool { cursor != nil }
    var section: Section?
    var cursor: String?
    var cursors: Set<String> = []
    var stamp = UUID()
    var catalogReceived = false

    private struct Envelope<T: Decodable>: Decodable { let ok: Bool; let data: T }
    private struct Catalog: Decodable { let labels: [Label] }
    private struct Payload: Decodable { let page: Page }
    private struct Message: Decodable {
        let id, subject, source, folder, sentAt: String
        let starred: Bool
        let read: Bool?
        let archivedAt, deliveryStatus: String?
        let messageId, envelopeRecipient, recipientAddressId: String?

        private var target: Target? {
            if let draft = ActiveDraft.collectionSnapshot(id: id, subject: subject, sentAt: sentAt,
                                                          folder: folder, source: source, deliveryStatus: deliveryStatus) {
                return .draft(draft, senderID: nil)
            }
            return Target.inboundSnapshot(id: id, folder: folder, source: source, sentAt: sentAt, messageId: messageId,
                                          envelopeRecipient: envelopeRecipient, recipientAddressId: recipientAddressId)
        }
        let userLabels: [Label]?

        func project(for label: Label?) throws -> Row {
            guard let date = MailSummaryTimestamp.parse(sentAt), subject.utf8.count <= 4096,
                  id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil
            else { throw PREPasswordSession.Failure.invalidResponse }
            if let label {
                guard let userLabels, userLabels.count <= 100,
                      userLabels.filter({ $0.id == label.id }) == [label]
                else { throw PREPasswordSession.Failure.invalidResponse }
            } else if !starred { throw PREPasswordSession.Failure.invalidResponse }

            let origin: Row.Folder
            switch (source, folder) {
            case ("inbound", "inbox"), ("workspace", "inbox"):
                if source == "inbound" && (!id.hasPrefix("email:") || id.count == 6) {
                    throw PREPasswordSession.Failure.invalidResponse
                }
                if let archivedAt {
                    guard MailSummaryTimestamp.parse(archivedAt) != nil else { throw PREPasswordSession.Failure.invalidResponse }
                    origin = .archive
                } else { origin = .inbox }
            case ("workspace", "sent") where archivedAt == nil: origin = .sent
            case ("workspace", "drafts") where archivedAt == nil && deliveryStatus == "draft": origin = .drafts
            default: throw PREPasswordSession.Failure.invalidResponse
            }
            let kind = origin == .drafts ? "draft" : source
            return Row(id: kind + ":" + id, subject: subject, folder: origin, date: date, target: target)
        }
    }

    private struct Page: Decodable {
        let messages: [Message]
        let cursor: String?
        let labelID: String?
        let query: String
        let filter: Filter
        let folder: String
        enum Keys: CodingKey {
            case messages, nextCursor, labelId, folder, query, filter, identityFilter, deliveryStatus, limit, hasMore
        }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            folder = try fields.decode(String.self, forKey: .folder)
            query = try fields.decode(String.self, forKey: .query)
            filter = try fields.decode(Filter.self, forKey: .filter)
            labelID = try fields.decode(String?.self, forKey: .labelId)
            cursor = try fields.decode(String?.self, forKey: .nextCursor)
            messages = try fields.decode([Message].self, forKey: .messages)
            guard try fields.decodeNil(forKey: .identityFilter), try fields.decodeNil(forKey: .deliveryStatus),
                  try fields.decode(Int.self, forKey: .limit) == 20, messages.count <= 20,
                  try fields.decode(Bool.self, forKey: .hasMore) == (cursor != nil),
                  cursor == nil || !messages.isEmpty,
                  cursor.map({ $0.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil }) ?? true
            else { throw PREPasswordSession.Failure.invalidResponse }
        }
    }

    mutating func receive(_ data: Data) throws {
        guard let section else { throw PREPasswordSession.Failure.invalidResponse }
        if section == .labels && selected == nil {
            let result = try JSONDecoder().decode(Envelope<Catalog>.self, from: data)
            let values = result.data.labels
            guard result.ok, values.count <= 100, values.allSatisfy(\.valid),
                  Set(values.map(\.id)).count == values.count else { throw PREPasswordSession.Failure.invalidResponse }
            labels = values
            catalogReceived = true
            return
        }
        let result = try JSONDecoder().decode(Envelope<Payload>.self, from: data)
        let page = result.data.page
        guard result.ok, page.folder == (section == .starred ? "starred" : "label"),
              page.query.utf8.elementsEqual(query.utf8), page.filter == filter,
              page.messages.allSatisfy({ row in
                  switch filter {
                  case .all: true
                  case .starred: row.starred
                  case .unread: row.read == false && row.folder != "drafts"
                  }
              }),
              page.labelID == selected?.id, page.cursor.map({ !cursors.contains($0) }) ?? true
        else { throw PREPasswordSession.Failure.invalidResponse }
        let combined = rows + (try page.messages.map { try $0.project(for: selected) })
        guard Set(combined.map(\.id)).count == combined.count else { throw PREPasswordSession.Failure.invalidResponse }
        rows = combined
        cursor = page.cursor
        if let cursor { cursors.insert(cursor) }
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
extension MailCollection.Label {
    static func proposedName(_ raw: String) -> String? {
        guard raw.utf8.count <= 2048,
              !raw.unicodeScalars.contains(where: {
                  [.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
              }) else { return nil }
        let normalized = raw.precomposedStringWithCanonicalMapping
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
        guard !normalized.isEmpty, normalized.unicodeScalars.count <= 48, normalized.utf8.count <= 96
        else { return nil }
        return normalized
    }

    static func validSet(_ labels: [Self]) -> Bool {
        labels.count <= 100 &&
        labels.allSatisfy { label in
            label.valid && label.id.wholeMatch(of: #/[A-Za-z0-9-]{1,128}/#) != nil &&
            !label.name.unicodeScalars.contains { [.lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) }
        } &&
        Set(labels.map(\.id)).count == labels.count &&
        Set(labels.map { $0.name.lowercased() }).count == labels.count
    }

    static func matches(_ labels: [Self], expected: [Self]) -> Bool {
        validSet(labels) && labels.count == expected.count && labels.allSatisfy(expected.contains)
    }
}
#endif
