#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation

/// Session-local evidence from an unsearched Inbox page and its accepted detail.
struct InboundFileScope: Sendable {
    let owner, id, address, recipient, date: String

    init?(_ page: InboxSearchPage, row: ReadOnlyClient.Summary, index: Int) {
        guard page.query.isEmpty, page.messages.indices.contains(index),
              row.source == .inbound, row.folder == .inbox, row.archivedAt == nil,
              row.id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
              MailSummaryTimestamp.parse(row.sentAt) != nil else { return nil }
        let item = page.messages[index]
        guard item.entityKind == "inbound", item.hasAttachments == true,
              page.category == "all" || item.inboxCategory == page.category,
              page.filter != "starred" || row.starred == true, page.filter != "unread" || !row.read,
              let address = item.recipientAddressId, address.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil,
              let recipient = item.envelopeRecipient, recipient.utf8.elementsEqual(row.toEmail.utf8),
              InboundRecipientMetadata.reviewedAddress(recipient) == recipient,
              recipient.wholeMatch(of: #/[^@,;]+@[^@,;]+/#) != nil else { return nil }
        owner = item.ownerUserId
        id = row.id
        self.address = address
        self.recipient = recipient
        date = row.sentAt
    }

    struct Detail: Decodable, Sendable {
        struct File: Decodable, Sendable {
            let id, filename, contentType, downloadUrl: String
            let size: Int
            let inline: Bool
            let contentId: String?

            private enum Field: String, CodingKey {
                case id, filename, contentType, downloadUrl, size, inline, contentId
            }

            init(from decoder: Decoder) throws {
                let keys = try decoder.container(keyedBy: SentAttachmentSummary.Key.self)
                guard keys.allKeys.allSatisfy({ Field(rawValue: $0.stringValue) != nil })
                else { throw PREPasswordSession.Failure.invalidResponse }
                let fields = try decoder.container(keyedBy: Field.self)
                id = try fields.decode(String.self, forKey: .id)
                filename = try fields.decode(String.self, forKey: .filename)
                contentType = try fields.decode(String.self, forKey: .contentType)
                downloadUrl = try fields.decode(String.self, forKey: .downloadUrl)
                size = try fields.decode(Int.self, forKey: .size)
                inline = try fields.decode(Bool.self, forKey: .inline)
                contentId = try fields.decodeIfPresent(String.self, forKey: .contentId)
                guard fields.contains(.contentId), id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil
                else { throw PREPasswordSession.Failure.invalidResponse }
            }
        }
        let date: String
        let attachments: [File]
    }

    func targets(_ detail: ReadOnlyClient.InboundDetail) -> [Int: InboundFileTarget] {
        guard detail.recipientAddressId == address, detail.envelopeRecipient.utf8.elementsEqual(recipient.utf8),
              let set = detail.fileSet, set.date.utf8.elementsEqual(date.utf8),
              set.attachments.count == detail.attachments.count,
              Set(set.attachments.map(\.id)).count == set.attachments.count else { return [:] }
        var result: [Int: InboundFileTarget] = [:]
        for (index, file) in set.attachments.enumerated() {
            // Compare the relative path only. The transport always constructs its own typed export URL.
            guard file.downloadUrl == "/api/workspace/messages/email%3A\(id.dropFirst(6))/attachments/\(file.id)"
            else { return [:] }
            let shown = detail.attachments[index]
            guard !file.inline, file.contentId == nil, file.contentType == "text/plain",
                  (0...SentFileSelection.maximum).contains(file.size), file.size == shown.byteCount,
                  file.filename.utf8.elementsEqual(shown.filename.utf8),
                  SentAttachmentSummary.safeTextName(file.filename) else { continue }
            result[index] = InboundFileTarget(owner: owner, id: id, fileID: file.id,
                                              filename: file.filename, size: file.size)
        }
        return result
    }
}

struct InboundFileTarget: Sendable {
    let observation = UUID()
    let owner, id, fileID, filename: String
    let size: Int
}

public struct InboundFileSelection: Sendable {
    let token = UUID()
    let file: InboundFileTarget
    let pin: TextFilePin
    public var sha256: String { pin.sha256 }
    public var byteCount: Int { pin.size }
}
#endif
