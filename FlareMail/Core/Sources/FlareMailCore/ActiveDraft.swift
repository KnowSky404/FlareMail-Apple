#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// The list retains no recipient, HTML or file fields. Only the ordinary
/// unsearched detail path can supply optional recipient information.
public struct ActiveDraft: Identifiable, Sendable, Equatable, Decodable {
    public let id, subject, sentAt: String
    private let folder, source, deliveryStatus: String
    private enum CodingKeys: CodingKey { case id, subject, sentAt, folder, source, deliveryStatus }

    // Assigned locally to each search result, including legacy summaries.
    struct SearchRow: Sendable, Equatable {
        let nonce = UUID()
        let owner, sender: String?
        let starred: Bool?
    }
    private(set) var searchRow: SearchRow?

    static func collectionSnapshot(id: String, subject: String, sentAt: String,
                                   folder: String, source: String, deliveryStatus: String?) -> Self? {
        let snapshot = Self(id: id, subject: subject, sentAt: sentAt, folder: folder,
                            source: source, deliveryStatus: deliveryStatus ?? "")
        return snapshot.valid ? snapshot : nil
    }

    private var valid: Bool {
        folder == "drafts" && source == "workspace" && deliveryStatus == "draft"
            && id.wholeMatch(of: #/[a-zA-Z0-9_-]{1,128}/#) != nil
            && MailSummaryTimestamp.parse(sentAt) != nil && subject.utf8.count <= 4096
    }

    /// Only typed fields can reach the draft query. Raw operators can change
    /// the Web repository's deletion predicate.
    public struct Search: Sendable {
        public let criteria: MailboxSearchForm
        public let query: String
        public let starredOnly: Bool
        public var applied: Bool { starredOnly || !query.isEmpty }
        var filter: String { starredOnly ? "starred" : "all" }

        init() {
            criteria = MailboxSearchForm()
            query = ""
            starredOnly = false
        }

        public init?(_ criteria: MailboxSearchForm, starredOnly: Bool) {
            if criteria.isEmpty {
                guard starredOnly else { return nil }
                query = ""
            } else {
                guard let reviewed = criteria.query else { return nil }
                query = reviewed
            }
            self.criteria = criteria
            self.starredOnly = starredOnly
        }
    }

    private struct Envelope<T: Decodable>: Decodable { let ok: Bool; let data: T }
    private struct ListData: Decodable {
        let page: Page
        let owner: String?
        enum Keys: CodingKey { case page }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            let scope = try fields.nestedContainer(keyedBy: Page.Scope.self, forKey: .page)
            guard try scope.decodeNil(forKey: .identityFilter), try scope.decodeNil(forKey: .deliveryStatus),
                  try scope.decodeIfPresent(String.self, forKey: .labelId) == nil,
                  scope.contains(.nextCursor) else { throw PREPasswordSession.Failure.invalidResponse }
            var page = try fields.decode(Page.self, forKey: .page)
            let typed = scope.contains(.section)
            if typed {
                guard try scope.decode(String.self, forKey: .section) == "drafts",
                      try scope.decodeNil(forKey: .labelId) else { throw PREPasswordSession.Failure.invalidResponse }
            }
            var observed: String?
            var rows = try scope.nestedUnkeyedContainer(forKey: .messages)
            while !rows.isAtEnd {
                let index = rows.currentIndex
                let item = try rows.nestedContainer(keyedBy: Page.Scope.self)
                if page.filter == "starred" {
                    guard try item.decode(Bool.self, forKey: .starred) else { throw PREPasswordSession.Failure.invalidResponse }
                }
                guard try item.decodeIfPresent(String.self, forKey: .deletedAt) == nil,
                      try item.decodeIfPresent(String.self, forKey: .archivedAt) == nil,
                      try item.decodeIfPresent(String.self, forKey: .quarantinedAt) == nil
                else { throw PREPasswordSession.Failure.invalidResponse }
                if typed {
                    let id = try item.decode(String.self, forKey: .ownerUserId)
                    guard id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil, observed == nil || observed == id,
                          try item.decode(String.self, forKey: .entityKind) == "draft",
                          try item.decode(String.self, forKey: .body).isEmpty
                    else { throw PREPasswordSession.Failure.invalidResponse }
                    observed = id
                } else if item.contains(.ownerUserId) || item.contains(.entityKind) {
                    throw PREPasswordSession.Failure.invalidResponse
                }
                if !page.query.isEmpty {
                    let sender = try? item.decode(String.self, forKey: .senderAddressId)
                    let read = try? item.decode(Bool.self, forKey: .read)
                    let star = try? item.decode(Bool.self, forKey: .starred)
                    page.messages[index].searchRow = SearchRow(owner: observed, sender: read == true ? sender : nil,
                                                                starred: star)
                }
            }
            self.page = page
            owner = observed
        }
    }
    struct Page: Decodable {
        let folder, query, filter, category: String
        let limit: Int
        var messages: [ActiveDraft]
        let nextCursor: String?
        let hasMore: Bool
        enum Scope: CodingKey {
            case identityFilter, deliveryStatus, nextCursor, labelId, messages, starred, section, senderAddressId, read
            case ownerUserId, entityKind, body, deletedAt, archivedAt, quarantinedAt
        }
    }

    static func page(_ data: Data, search: Search) throws -> (Page, String?) {
        let result = try JSONDecoder().decode(Envelope<ListData>.self, from: data)
        let page = result.data.page
        guard result.ok, page.folder == "drafts", page.query.utf8.elementsEqual(search.query.utf8),
              page.filter == search.filter,
              page.category == "all", page.limit == 20, page.messages.count <= page.limit,
              page.messages.allSatisfy(\.valid), page.hasMore == (page.nextCursor != nil),
              !page.hasMore || !page.messages.isEmpty,
              page.nextCursor.map({ $0.wholeMatch(of: #/[a-zA-Z0-9_-]{1,2048}/#) != nil }) ?? true
        else { throw PREPasswordSession.Failure.invalidResponse }
        return (page, result.data.owner)
    }

    private struct Detail: Decodable {
        let message: ActiveDraft
        let text: String
        let senderID: String?
        let starred: Bool?
        enum Keys: CodingKey { case message, body, senderAddressId, starred, deletedAt, archivedAt, quarantinedAt }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            message = try fields.decode(ActiveDraft.self, forKey: .message)
            let detail = try fields.nestedContainer(keyedBy: Keys.self, forKey: .message)
            guard try detail.decodeIfPresent(String.self, forKey: .deletedAt) == nil,
                  try detail.decodeIfPresent(String.self, forKey: .archivedAt) == nil,
                  try detail.decodeIfPresent(String.self, forKey: .quarantinedAt) == nil
            else { throw PREPasswordSession.Failure.invalidResponse }
            text = try detail.decode(String.self, forKey: .body)
            starred = try detail.decodeIfPresent(Bool.self, forKey: .starred)
            senderID = try detail.decodeIfPresent(String.self, forKey: .senderAddressId)
        }
    }

    struct Snapshot {
        let token = UUID()
        let row: ActiveDraft
        let text: String
        let recipients: DraftRecipients?
        let version: DraftVersion?
        let localStage: LocalDraftStage?
    }

    func snapshot(_ data: Data, owner: String?, requireStar: Bool, comparing: Snapshot? = nil) throws -> Snapshot {
        guard searchRow == nil else { throw PREPasswordSession.Failure.denied }
        struct Fields: Decodable { let message: DraftRecipients }
        let result = try JSONDecoder().decode(Envelope<Detail>.self, from: data)
        let row = result.data.message
        guard result.ok, row.valid, row.id == id, result.data.text.utf8.count <= 256 * 1024,
              !requireStar || result.data.starred == true,
              comparing != nil || (row.sentAt == sentAt && row.subject.utf8.elementsEqual(subject.utf8))
        else { throw PREPasswordSession.Failure.invalidResponse }
        let version = try JSONDecoder().decode(Envelope<DraftVersion.Observation>.self, from: data).data.version
        if let version {
            guard version.ownerUserId == owner, version.id == id, version.updatedAt == row.sentAt
            else { throw PREPasswordSession.Failure.invalidResponse }
        }
        let recipients = try? JSONDecoder().decode(Envelope<Fields>.self, from: data).data.message
        let stage = version.flatMap { receipt in
            recipients.flatMap { LocalDraftStage(data, version: receipt, recipients: $0,
                                                 subject: row.subject, body: result.data.text) }
        }
        if let previous = comparing {
            if version == previous.version {
                guard stage == nil && previous.localStage == nil ||
                      (stage.flatMap { current in previous.localStage.map { current.agrees(with: $0) } } == true)
                else { throw PREPasswordSession.Failure.invalidResponse }
            }
            guard let version, let old = previous.version, old.ownerUserId == owner, old.id == row.id,
                  version.attachmentRevision >= old.attachmentRevision,
                  version.updatedAt > old.updatedAt || (version == old &&
                    row.subject.utf8.elementsEqual(previous.row.subject.utf8) &&
                    result.data.text.utf8.elementsEqual(previous.text.utf8) &&
                    recipients?.to == previous.recipients?.to && recipients?.cc == previous.recipients?.cc &&
                    recipients?.bcc == previous.recipients?.bcc)
            else { throw PREPasswordSession.Failure.invalidResponse }
        }
        return Snapshot(row: row, text: result.data.text, recipients: recipients, version: version, localStage: stage)
    }

    func text(_ data: Data, expectedSenderID: String? = nil, requireStar: Bool = false) throws -> String {
        let result = try JSONDecoder().decode(Envelope<Detail>.self, from: data)
        guard result.ok, valid, result.data.message == self,
              result.data.message.subject.utf8.elementsEqual(subject.utf8),
              !requireStar || result.data.starred == true,
              result.data.text.utf8.count <= 256 * 1024
        else { throw PREPasswordSession.Failure.invalidResponse }
        if let expectedSenderID {
            guard let actual = result.data.senderID, actual.utf8.elementsEqual(expectedSenderID.utf8)
            else { throw PREPasswordSession.Failure.invalidResponse }
        }
        return result.data.text
    }
}
#endif
