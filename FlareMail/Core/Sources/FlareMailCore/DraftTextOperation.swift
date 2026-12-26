#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import CryptoKit
import Foundation

public enum DraftTextStatus: Sendable, Equatable {
    case idle, pending, unknown, expired, conflict, committed
}

/// An immutable review of one opening. Not an authorization or a whole draft.
public struct DraftTextReview: Sendable, Identifiable {
    public let id = UUID()
    public let originalSubject: String
    let opening: UUID
    let version: DraftVersion
    private let subject, body, revision: String
    private let changedBody: Bool

    init(source: LocalDraftStage, preview: LocalDraftStage.Preview, data: Data) throws {
        struct Snapshot: Decodable {
            struct Content: Decodable {
                let subject, body, editRevision: String
                let receipt: DraftVersion
            }
            let ok: Bool
            let data: Content
        }
        let result = try JSONDecoder().decode(Snapshot.self, from: data)
        let current = result.data
        guard result.ok, !source.isDirty, preview.openingID == source.id,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], root["error"] == nil,
              let fields = root["data"] as? [String: Any], Set(fields.keys) == ["subject", "body", "receipt", "editRevision"],
              let receipt = fields["receipt"] as? [String: Any],
              Set(receipt.keys) == ["version", "ownerUserId", "entityKind", "folder", "id", "status",
                                    "updatedAt", "bodyRevision", "attachmentRevision"],
              current.receipt == source.version,
              current.subject.utf8.elementsEqual(source.subject.utf8),
              current.body.utf8.elementsEqual(source.body.utf8),
              current.editRevision.wholeMatch(of: #/[0-9a-f]{64}/#) != nil
        else { throw PREPasswordSession.Failure.invalidResponse }
        opening = source.id
        version = source.version
        originalSubject = current.subject
        revision = current.editRevision
        subject = preview.subject
        body = preview.body
        changedBody = !body.utf8.elementsEqual(current.body.utf8)
        // This first client supports inline changes and subject-only pointer preservation.
        if changedBody {
            let canonical = try JSONSerialization.data(withJSONObject: [
                "version": 1, "textBody": body, "htmlBody": ""
            ], options: [.withoutEscapingSlashes])
            guard canonical.count <= 256 * 1024 else { throw PREPasswordSession.Failure.unsupported }
        }
    }

    func freeze() throws -> (Data, DraftTextProof) {
        let issued = Int(Date().timeIntervalSince1970)
        guard (1_000_000_000...9_999_999_999).contains(issued) else { throw PREPasswordSession.Failure.unsupported }
        let operation = "\(issued)." + UUID().uuidString.lowercased()
        let fields: [String: Any] = [
            "operationId": operation, "ownerUserId": version.ownerUserId, "expectedUpdatedAt": version.updatedAt,
            "bodyRevision": version.bodyRevision as Any? ?? NSNull(), "attachmentRevision": version.attachmentRevision,
            "editRevision": revision, "subject": subject, "body": body
        ]
        let bytes = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return (bytes, DraftTextProof(operation: operation, digest: digest, expires: issued + 86400,
                                     version: version, changedBody: changedBody))
    }
}

/// Session-only reconciliation. Retain neither the submitted bytes nor any header or recipient values.
struct DraftTextProof: Sendable {
    let operation, digest: String
    let expires: Int
    let version: DraftVersion
    let changedBody: Bool

    var expired: Bool { Int(Date().timeIntervalSince1970) >= expires }

    func result(_ reply: PREPasswordSession.Reply, lookup: Bool) -> DraftTextStatus {
        struct Failure: Decodable {
            struct Reason: Decodable { let code: String }
            let ok: Bool
            let error: Reason
        }
        struct Success: Decodable {
            struct Payload: Decodable {
                struct Receipt: Decodable {
                    let version, expiresAt, attachmentRevision: Int
                    let outcome, operationId, ownerUserId, entityKind, folder, id, updatedAt: String
                }
                let operation: Receipt
            }
            let ok: Bool
            let data: Payload
        }
        if expired || (lookup && reply.status == 410) { return .expired }
        guard reply.body.count <= 16 * 1024 else { return .unknown }
        if !lookup, reply.status == 409, let error = try? JSONDecoder().decode(Failure.self, from: reply.body),
           !error.ok, ["DRAFT_TEXT_CONFLICT", "DRAFT_TEXT_UNCHANGED"].contains(error.error.code) {
            return .conflict
        }
        guard reply.status == 200,
              let success = try? JSONDecoder().decode(Success.self, from: reply.body), success.ok,
              let root = try? JSONSerialization.jsonObject(with: reply.body) as? [String: Any],
              root["error"] == nil, let data = root["data"] as? [String: Any], data.count == 1,
              let values = data["operation"] as? [String: Any], let pointer = values["bodyRevision"],
              Set(values.keys) == ["version", "outcome", "operationId", "ownerUserId", "entityKind", "folder",
                                   "id", "updatedAt", "bodyRevision", "attachmentRevision", "expiresAt"]
        else { return .unknown }
        let r = success.data.operation
        guard r.version == 1, r.operationId == operation, r.outcome == "committed",
              r.ownerUserId == version.ownerUserId, r.id == version.id, r.entityKind == "draft", r.folder == "drafts",
              r.expiresAt == expires, r.attachmentRevision == version.attachmentRevision,
              r.updatedAt.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z/#) != nil,
              MailSummaryTimestamp.parse(r.updatedAt) != nil,
              r.updatedAt > version.updatedAt else { return .unknown }
        if !changedBody, let previous = version.bodyRevision {
            guard pointer as? String == previous else { return .unknown }
        } else if !(pointer is NSNull) { return .unknown }
        return .committed
    }
}
#endif
