#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// A read snapshot, never a draft editor receipt. No recipient, HTML or file
/// fields are retained. Only the active endpoint can supply the selected text.
public struct ActiveDraft: Identifiable, Sendable, Equatable, Decodable {
    public let id, subject, sentAt: String
    private let folder, source, deliveryStatus: String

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

    private struct Envelope<T: Decodable>: Decodable { let ok: Bool; let data: T }
    private struct ListData: Decodable {
        let page: Page
        enum Keys: CodingKey { case page }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            let scope = try fields.nestedContainer(keyedBy: Page.Scope.self, forKey: .page)
            guard try scope.decodeNil(forKey: .identityFilter), try scope.decodeNil(forKey: .deliveryStatus),
                  scope.contains(.nextCursor) else { throw PREPasswordSession.Failure.invalidResponse }
            page = try fields.decode(Page.self, forKey: .page)
        }
    }
    struct Page: Decodable {
        let folder, query, filter, category: String
        let limit: Int
        let messages: [ActiveDraft]
        let nextCursor: String?
        let hasMore: Bool
        enum Scope: CodingKey { case identityFilter, deliveryStatus, nextCursor }
    }

    static func page(_ data: Data) throws -> Page {
        let result = try JSONDecoder().decode(Envelope<ListData>.self, from: data)
        let page = result.data.page
        guard result.ok, page.folder == "drafts", page.query.isEmpty, page.filter == "all",
              page.category == "all", page.limit == 20, page.messages.count <= page.limit,
              page.messages.allSatisfy(\.valid), page.hasMore == (page.nextCursor != nil),
              !page.hasMore || !page.messages.isEmpty,
              page.nextCursor.map({ $0.wholeMatch(of: #/[a-zA-Z0-9_-]{1,2048}/#) != nil }) ?? true
        else { throw PREPasswordSession.Failure.invalidResponse }
        return page
    }

    private struct Detail: Decodable {
        let message: ActiveDraft
        let text: String
        let senderID: String?
        enum Keys: CodingKey { case message, body, senderAddressId }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            message = try fields.decode(ActiveDraft.self, forKey: .message)
            let detail = try fields.nestedContainer(keyedBy: Keys.self, forKey: .message)
            text = try detail.decode(String.self, forKey: .body)
            senderID = try detail.decodeIfPresent(String.self, forKey: .senderAddressId)
        }
    }

    func text(_ data: Data, expectedSenderID: String? = nil) throws -> String {
        let result = try JSONDecoder().decode(Envelope<Detail>.self, from: data)
        guard result.ok, valid, result.data.message == self, result.data.text.utf8.count <= 256 * 1024
        else { throw PREPasswordSession.Failure.invalidResponse }
        if let expectedSenderID {
            guard let actual = result.data.senderID, actual.utf8.elementsEqual(expectedSenderID.utf8)
            else { throw PREPasswordSession.Failure.invalidResponse }
        }
        return result.data.text
    }
}
#endif
