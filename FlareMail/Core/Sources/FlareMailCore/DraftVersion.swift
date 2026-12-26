#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// An observed, active v1 receipt. It grants no authority to edit or send.
struct DraftVersion: Equatable, Sendable, Decodable {
    let ownerUserId, id, updatedAt: String
    let bodyRevision: String?
    let attachmentRevision: Int

    private enum Key: CodingKey {
        case receipt, version, entityKind, folder, status, id, ownerUserId, message
        case updatedAt, bodyRevision, attachmentRevision
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        ownerUserId = try fields.decode(String.self, forKey: .ownerUserId)
        id = try fields.decode(String.self, forKey: .id)
        updatedAt = try fields.decode(String.self, forKey: .updatedAt)
        // Explicit null means inline. Missing is never equivalent.
        bodyRevision = try fields.decode(String?.self, forKey: .bodyRevision)
        attachmentRevision = try fields.decode(Int.self, forKey: .attachmentRevision)
        guard try fields.decode(Int.self, forKey: .version) == 1,
              try fields.decode(String.self, forKey: .entityKind) == "draft",
              try fields.decode(String.self, forKey: .folder) == "drafts",
              try fields.decode(String.self, forKey: .status) == "active",
              updatedAt.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z/#) != nil,
              MailSummaryTimestamp.parse(updatedAt) != nil,
              bodyRevision.map({ $0.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil }) ?? true,
              (0...9_007_199_254_740_991).contains(attachmentRevision)
        else { throw PREPasswordSession.Failure.invalidResponse }
    }

    struct Observation: Decodable {
        let version: DraftVersion?

        init(from decoder: Decoder) throws {
            let data = try decoder.container(keyedBy: Key.self)
            guard data.contains(.receipt) else { version = nil; return }
            let receipt = try data.decode(DraftVersion.self, forKey: .receipt)
            guard try data.decode(String?.self, forKey: .bodyRevision) == receipt.bodyRevision,
                  try data.decode(Int.self, forKey: .attachmentRevision) == receipt.attachmentRevision
            else { throw PREPasswordSession.Failure.invalidResponse }
            let message = try data.nestedContainer(keyedBy: Key.self, forKey: .message)
            for (key, expected) in [(Key.ownerUserId, receipt.ownerUserId), (.entityKind, "draft"), (.status, "active")]
            where message.contains(key) {
                guard try message.decode(String.self, forKey: key) == expected
                else { throw PREPasswordSession.Failure.invalidResponse }
            }
            version = receipt
        }
    }
}
#endif
