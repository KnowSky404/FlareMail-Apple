#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation

/// Display-only contact and delivery metadata. No raw provider, body or reply fields.
public struct SentMetadata: Sendable {
    public enum Status: String, Decodable, Sendable, CaseIterable {
        case queued, submitting, submitted, sent, delivered, delayed, bounced, failed, complained, suppressed
    }
    public let from, sentAt: String
    public let to, cc, bcc: [String]
    public let status: Status?
    public let attempts: Int
    let detailTarget: SentDetailTarget?
    public var canReadPlainText: Bool { detailTarget != nil }
    public var isSearchResult: Bool { detailTarget?.isSearch == true }
    public var canReadTimeline: Bool { detailTarget?.isSearch == false }

    private struct Envelope: Decodable {
        struct Payload: Decodable { let message: Message }
        let ok: Bool
        let data: Payload
    }

    private struct Message: Decodable {
        struct Address: Decodable { let email: String }
        let id, source, folder, subject, sentAt, fromEmail, toEmail, body: String
        let senderAddressId: String?
        let toAddresses, ccAddresses, bccAddresses: [Address]
        let deliveryStatus: Status?
        let deliveryAttempts: Int
    }

    private static func address(_ text: String) -> Bool {
        guard text.utf8.count <= 254, text.utf8.allSatisfy({ (33...126).contains($0) }),
              let separator = text.firstIndex(of: "@"), separator != text.startIndex,
              separator == text.lastIndex(of: "@"), text.index(after: separator) != text.endIndex,
              text[text.index(after: separator)...].contains("."),
              !text.contains(".."), !text.hasSuffix("."), !text.hasPrefix("."),
              !text.contains(".@"), !text.contains("@."),
              !text.contains(where: { ",;\\\"".contains($0) })
        else { return false }
        return InboundRecipientMetadata.reviewedAddress(text) == text
    }

    static func eligible(_ row: ReadOnlyClient.Summary) -> Bool {
        row.source == .workspace && row.folder == .sent &&
            row.id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil &&
            row.subject.utf8.count <= 4096 && MailSummaryTimestamp.parse(row.sentAt) != nil &&
            address(row.fromEmail) && address(row.toEmail)
    }

    init(_ data: Data, row: ReadOnlyClient.Summary) throws {
        guard Self.eligible(row), data.count <= 256 * 1024 else { throw PREPasswordSession.Failure.invalidResponse }
        let result = try JSONDecoder().decode(Envelope.self, from: data)
        guard result.ok else { throw PREPasswordSession.Failure.invalidResponse }
        try self.init(item: result.data.message, row: row, target: row.sentDetailTarget)
    }

    // Search hits already include the complete recipient groups. Never
    // substitute the generic message handler or infer missing recipients.
    init(search decoder: Decoder, row: ReadOnlyClient.Summary, owner: String) throws {
        enum Key: CodingKey { case archivedAt, senderAddressId, deliveryStatus }
        let fields = try decoder.container(keyedBy: Key.self)
        guard Self.eligible(row), try fields.decodeNil(forKey: .archivedAt),
              fields.contains(.senderAddressId), fields.contains(.deliveryStatus)
        else { throw PREPasswordSession.Failure.invalidResponse }
        try self.init(item: Message(from: decoder), row: row,
                      target: SentDetailTarget(owner: owner, id: row.id, isSearch: true))
    }

    private init(item: Message, row: ReadOnlyClient.Summary, target: SentDetailTarget?) throws {
        let primary = item.toAddresses.map(\.email)
        let copies = item.ccAddresses.map(\.email)
        let blind = item.bccAddresses.map(\.email)
        let all = primary + copies + blind
        guard item.source == "workspace", item.folder == "sent", item.body.isEmpty,
              item.id.utf8.elementsEqual(row.id.utf8), item.sentAt == row.sentAt,
              item.subject.utf8.elementsEqual(row.subject.utf8), item.senderAddressId == row.senderAddressId,
              item.fromEmail == row.fromEmail, item.toEmail == row.toEmail, primary.first == row.toEmail,
              Self.address(item.fromEmail), Self.address(item.toEmail), all.count <= 50,
              all.allSatisfy(Self.address), Set(all.map { $0.lowercased() }).count == all.count,
              row.filteredStatus == nil || row.filteredStatus == item.deliveryStatus,
              item.deliveryAttempts >= 0
        else { throw PREPasswordSession.Failure.invalidResponse }
        from = item.fromEmail
        sentAt = item.sentAt
        to = primary
        cc = copies
        bcc = blind
        status = item.deliveryStatus
        attempts = item.deliveryAttempts
        detailTarget = target
    }
}
#endif
