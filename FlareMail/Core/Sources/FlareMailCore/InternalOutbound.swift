#if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

public struct InternalOutboundSender: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let email: String
    let sendEnabled: Int
    let lifecycle: String
    let domainID: String
    let localPart: String
    let signature: String
    enum CodingKeys: String, CodingKey {
        case id, email, signature
        case sendEnabled = "send_enabled", lifecycle = "lifecycle_status", domainID = "domain_id", localPart = "local_part"
    }
}

public struct InternalOutboundReply: Equatable, Sendable {
    public let recipient: String
    public let subject: String
    public let senderID: String
    let messageID: String
    let references: String
    let sourceID: String
    let fromFallback: String
}

public struct InternalOutboundReview: Equatable, Sendable {
    public let origin: URL
    public let from: String
    public let to: String
    public let subject: String
    public let body: String
    let token: UUID
}

public enum InternalOutboundReviewFailure: Error { case pendingReconciliation }

public enum InternalOutboundOutcome: Sendable, Equatable {
    case accepted, acceptedWithCleanupWarning, rejected, uncertain, retired
}

enum InternalOutboundRules {
    static func mailbox(_ value: String) -> String? {
        guard value.utf8.count <= 254, value.utf8.allSatisfy({ $0 < 128 }),
              value == value.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let pieces = value.lowercased().split(separator: "@", omittingEmptySubsequences: false)
        guard pieces.count == 2, let local = pieces.first, let domain = pieces.last,
              (1...64).contains(local.count), !local.hasPrefix("."), !local.hasSuffix("."),
              !local.contains(".."), local.wholeMatch(of: #/[a-z0-9.!#$%&'*+\/=?^_`{|}~-]+/#) != nil
        else { return nil }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, labels.allSatisfy({
            $0.wholeMatch(of: #/[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?/#) != nil
        }) else { return nil }
        return value.lowercased()
    }

    static func subject(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 998,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return trimmed
    }

    static func messageID(_ value: String) -> String? {
        guard value.utf8.count <= 254, value.first == "<", value.last == ">",
              mailbox(String(value.dropFirst().dropLast())) != nil else { return nil }
        return value
    }

    static func replyReferences(raw: String?, previous: String?, current: String) -> String? {
        let tokens = (raw ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count <= 20 else { return nil }
        var unique: [String] = []
        for token in tokens + (previous.map { [$0] } ?? []) + [current] {
            guard let id = messageID(token) else { return nil }
            if !unique.contains(id) { unique.append(id) }
        }
        let result = unique.joined(separator: " ")
        return result.utf8.count <= 2048 ? result : nil
    }
}
#endif
