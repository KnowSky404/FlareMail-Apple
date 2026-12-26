#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// A disposable change to one verified reading. No session or write transport.
public struct LocalDraftStage: Identifiable, Sendable {
    public let id = UUID()
    public let recipients: DraftRecipients
    private let version: DraftVersion
    private let headers: Headers
    private let originalSubject, originalBody: String
    public var subject, body: String
    public var fromEmail: String { headers.fromEmail }
    public var fromName: String { headers.fromName }
    public var messageID: String? { headers.messageId }
    public var inReplyTo: String? { headers.inReplyTo }
    public var references: String? { headers.references }

    public var isDirty: Bool {
        !subject.utf8.elementsEqual(originalSubject.utf8) || !body.utf8.elementsEqual(originalBody.utf8)
    }

    public var preview: Preview? {
        guard isDirty, Self.representable(subject, body) else { return nil }
        return Preview(frozen: self)
    }

    public enum Check: Equatable, Sendable {
        public enum Field: Equatable, Sendable { case unchanged, serverOnly, sameEdit, diverged }
        case changed(subject: Field, body: Field)
        case match, noSender, senderMismatch, unverified
    }

    public struct Preview: Sendable {
        public let id = UUID()
        var openingID: UUID { frozen.id }
        var hasSender: Bool { frozen.headers.senderAddressId != nil }

        func changes(from current: LocalDraftStage) -> Check {
            func compare(_ initial: String, _ edit: String, _ remote: String) -> Check.Field {
                if remote.utf8.elementsEqual(initial.utf8) { return .unchanged }
                if edit.utf8.elementsEqual(initial.utf8) { return .serverOnly }
                return remote.utf8.elementsEqual(edit.utf8) ? .sameEdit : .diverged
            }
            return .changed(subject: compare(frozen.originalSubject, subject, current.subject),
                            body: compare(frozen.originalBody, body, current.body))
        }

        // Construct a replacement only for an exact fresh observation. No
        // session, request or write capability escapes this in-memory check.
        func checkedReplacement(source: LocalDraftStage, fresh: LocalDraftStage, catalog: Data) throws -> Data? {
            guard source.id == openingID, !source.isDirty, source.agrees(with: fresh),
                  let sender = frozen.headers.senderAddressId else { return nil }
            struct Directory: Decodable {
                struct Domain: Decodable { let id, owner_user_id: String }
                struct Address: Decodable {
                    let id, domain_id, owner_user_id, email, display_name, local_part, lifecycle_status: String
                }
                let domains: [Domain]
                let addresses: [Address]
            }
            struct Envelope: Decodable { let data: Directory }
            _ = try IdentityCounts.catalog(catalog)
            let directory = try JSONDecoder().decode(Envelope.self, from: catalog).data
            let owner = frozen.version.ownerUserId
            guard let address = directory.addresses.first(where: { $0.id == sender }),
                  address.owner_user_id.utf8.elementsEqual(owner.utf8),
                  directory.domains.contains(where: {
                      $0.id == address.domain_id && $0.owner_user_id.utf8.elementsEqual(owner.utf8)
                  }), address.lifecycle_status == "active", address.email == frozen.fromEmail,
                  address.local_part == address.email.split(separator: "@").first.map(String.init),
                  (address.display_name.isEmpty ? address.local_part : address.display_name)
                    .utf8.elementsEqual(frozen.fromName.utf8) else { return nil }
            return try replacementJSON()
        }

        fileprivate let frozen: LocalDraftStage
        public var subject: String { frozen.subject }
        public var body: String { frozen.body }

        /// Pure contract comparison for tests. No caller can submit this preview.
        func replacementJSON() throws -> Data { try frozen.projection() }
    }

    private struct Headers: Decodable, Sendable {
        let fromEmail, fromName: String
        let senderAddressId, messageId, inReplyTo, references: String?
        let toAddresses, ccAddresses, bccAddresses, replyToAddresses: [DraftRecipients.Entry]
        let hasAttachments, starred: Bool
        let html: String
    }

    private static let allowedFields: Set<String> = [
        "id", "folder", "source", "fromName", "fromEmail", "senderAddressId", "replyToAddresses",
        "toName", "toEmail", "cc", "bcc", "toAddresses", "ccAddresses", "bccAddresses",
        "subject", "preview", "body", "html", "sentAt", "labels", "read", "starred", "deliveryStatus",
        "messageId", "inReplyTo", "references", "hasAttachments"
    ]

    init?(_ data: Data, version: DraftVersion, recipients: DraftRecipients, subject: String, body: String) {
        struct Envelope: Decodable {
            struct Payload: Decodable { let message: Headers }
            let data: Payload
        }
        guard Self.representable(subject, body),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any],
              Set(payload.keys) == ["message", "receipt", "attachments", "html", "attachmentRevision", "bodyRevision"],
              (payload["attachments"] as? [Any])?.isEmpty == true, payload["html"] as? String == "",
              let row = payload["message"] as? [String: Any], Set(row.keys).isSubset(of: Self.allowedFields),
              row["senderAddressId"] != nil,
              let h = try? JSONDecoder().decode(Envelope.self, from: data).data.message,
              h.html.isEmpty, !h.hasAttachments, h.replyToAddresses.isEmpty,
              Self.safeName(h.fromName), Self.thread(h.messageId), Self.thread(h.inReplyTo),
              Self.thread(h.references, many: true) else { return nil }
        if let sender = h.senderAddressId {
            guard sender.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil,
                  DraftRecipients.Entry(name: h.fromName, email: h.fromEmail).valid else { return nil }
        } else if !h.fromName.isEmpty || !h.fromEmail.isEmpty { return nil }

        for (key, group, verified) in [("toAddresses", h.toAddresses, recipients.to),
                                       ("ccAddresses", h.ccAddresses, recipients.cc),
                                       ("bccAddresses", h.bccAddresses, recipients.bcc)] {
            guard let raw = row[key] as? [[String: Any]],
                  raw.allSatisfy({ Set($0.keys) == ["email", "name"] }),
                  group.map(\.email) == verified,
                  group.allSatisfy({ $0.valid && Self.safeName($0.name) }) else { return nil }
        }
        self.recipients = recipients
        self.version = version
        headers = h
        originalSubject = subject
        originalBody = body
        self.subject = subject
        self.body = body
    }

    // Check for server trimming without modifying the user's text.
    private static func untrimmed(_ value: String) -> Bool {
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}"))
        return value.utf8.elementsEqual(value.trimmingCharacters(in: trim).utf8)
    }

    private static func safeName(_ value: String) -> Bool {
        untrimmed(value) && value.utf16.count <= 200 && !value.hasPrefix("\"") &&
            !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }
    }

    private static func representable(_ subject: String, _ body: String) -> Bool {
        !subject.isEmpty && subject != "未命名草稿" && subject.utf8.count <= 998 &&
            body.utf8.count <= 256 * 1024 && untrimmed(subject) && untrimmed(body) &&
            !subject.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) } &&
            !body.utf8.contains(0)
    }

    private static func thread(_ raw: String?, many: Bool = false) -> Bool {
        guard let raw else { return true }
        let parts = raw.components(separatedBy: " ")
        return raw.utf8.count <= 4096 && parts.count <= (many ? 50 : 1) &&
            Set(parts).count == parts.count &&
            parts.allSatisfy { $0.wholeMatch(of: #/<[a-z0-9._+-]+@[a-z0-9.-]+>/#) != nil }
    }

    private func projection() throws -> Data {
        func entries(_ values: [DraftRecipients.Entry]) -> [[String: String]] {
            values.map { ["name": $0.name, "email": $0.email] }
        }
        var input: [String: Any] = [
            "draftId": version.id, "expectedUpdatedAt": version.updatedAt,
            "bodyRevision": version.bodyRevision as Any? ?? NSNull(), "attachmentRevision": version.attachmentRevision,
            "senderAddressId": headers.senderAddressId as Any? ?? NSNull(),
            "to": entries(headers.toAddresses), "cc": entries(headers.ccAddresses), "bcc": entries(headers.bccAddresses),
            "replyTo": [], "subject": subject, "body": body, "html": ""
        ]
        input["messageId"] = headers.messageId
        input["inReplyTo"] = headers.inReplyTo
        input["references"] = headers.references
        return try JSONSerialization.data(withJSONObject: input, options: .sortedKeys)
    }

    func agrees(with other: Self) -> Bool {
        guard version == other.version, headers.starred == other.headers.starred,
              fromEmail == other.fromEmail, fromName.utf8.elementsEqual(other.fromName.utf8),
              let first = try? projection(), let second = try? other.projection() else { return false }
        return first == second
    }
}
#endif
