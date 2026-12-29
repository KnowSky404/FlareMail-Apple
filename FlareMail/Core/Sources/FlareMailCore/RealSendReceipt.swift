#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Only these opaque scope and receipt pins survive process termination.
/// No authorization, Bcc, body, raw request, provider ID or credential.
struct RealSendProof: LedgerProof {
    static let namespace = "RealSendReceipt-v2"
    static let fixture = "--fixture-real-send-v2"
    let scope, operation, hash, draftID, previewHash, owner, addressID, domainID: String

    var valid: Bool {
        RealSendWire.digest(scope) && RealSendWire.operation(operation) && RealSendWire.digest(hash) &&
        RealSendWire.digest(previewHash) && RealSendWire.identifier(owner) && RealSendWire.draftID(draftID) &&
        Organization.Target(entityKind:"draft",id:draftID,folder:"drafts",addressId:addressID,domainId:domainID).valid
    }
    static func decodeStored(_ bytes: Data) throws -> Self {
        let raw = try strictWireObject(bytes,limit:4096)
        guard Set(raw.keys) == ["scope","operation","hash","draftID","previewHash","owner","addressID","domainID"] else { throw RealSendWire.invalid }
        let record = try JSONDecoder().decode(Self.self,from:bytes)
        guard record.valid else { throw RealSendWire.invalid }
        return record
    }

    func receipt(_ bytes: Data) throws -> RealSendReceipt {
        typealias W = RealSendWire
        let row = try W.payload(bytes,member:"operation",limit:16 * 1024)
        guard valid, Set(row.keys) == ["version","action","simulation","ownerUserId","entityKind","folder","id","messageId",
            "operationId","requestSha256","previewSha256","outcome","reservedAt","claimedAt","draftConsumed","handoffObserved",
            "observedAt","reason","remoteStatus","providerMessageId","retryAllowed"],
              W.equal(row["action"],"real-send"), W.flag(row["retryAllowed"],false),
              W.equal(row["ownerUserId"],owner), W.equal(row["id"],draftID), W.equal(row["operationId"],operation),
              W.equal(row["requestSha256"],hash), W.equal(row["previewSha256"],previewHash),
              let outcomeString = row["outcome"] as? String, let outcome = RealSendReceipt.Outcome(rawValue:outcomeString),
              let reservedAt = row["reservedAt"] as? String, let reservation = Self.timestamp(reservedAt) else { throw W.invalid }
        let claimedAt = try W.optional(row["claimedAt"]), observedAt = try W.optional(row["observedAt"]),
            messageId = try W.optional(row["messageId"]), reason = try W.optional(row["reason"]),
            providerID = try W.optional(row["providerMessageId"])
        let consumed = claimedAt != nil
        guard W.flag(row["draftConsumed"],consumed),
              consumed ? W.same(claimedAt,reservedAt) && W.same(messageId,draftID) : messageId == nil,
              W.flag(row["handoffObserved"],false) || W.flag(row["handoffObserved"],true) else { throw W.invalid }
        let handoff = W.flag(row["handoffObserved"],true)
        guard !handoff || consumed else { throw W.invalid }
        let status: Int?
        if row["remoteStatus"] is NSNull { status = nil }
        else { guard let value = W.integer(row["remoteStatus"]), (100...599).contains(value) else { throw W.invalid }; status = value }
        if let observedAt {
            guard reason.map({ $0.utf8.allSatisfy { $0 < 128 } }) ?? true, handoff, let observed = Self.timestamp(observedAt), observed >= reservation else { throw W.invalid }
            // Exact immutable observation classes in the staged schema 53.
            switch outcome {
            case .accepted:
                guard reason == nil, let status, [200,201,202].contains(status), let providerID, providerID.utf8.allSatisfy({ $0 < 128 }),
                      providerID.wholeMatch(of: #/[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/#) != nil else { throw W.invalid }
            case .rejected:
                guard let reason, ["invalid_attachment","missing_required_field","invalid_parameter","missing_required_parameter"].contains(reason),
                      status == 422, providerID == nil else { throw W.invalid }
            case .stopped:
                guard let reason, ["claim_mismatch","configuration","cancelled","already_used"].contains(reason),
                      status == nil, providerID == nil else { throw W.invalid }
            case .unknown:
                guard let reason, ["already_attempted","timeout","interrupted","transport","provider_response"].contains(reason),
                      providerID == nil else { throw W.invalid }
            }
        } else {
            guard outcome == .unknown, reason == nil, status == nil, providerID == nil else { throw W.invalid }
        }
        return .init(outcome:outcome,reservedAt:reservedAt,claimedAt:claimedAt,draftConsumed:consumed,
                     messageId:messageId,handoffObserved:handoff,observedAt:observedAt,reason:reason,remoteStatus:status,providerMessageId:providerID)
    }

    private static func timestamp(_ raw: String) -> Date? {
        guard raw.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z/#) != nil else { return nil }
        return MailSummaryTimestamp.parse(raw)
    }
}

/// An accepted receipt is provider submission acknowledgement, not delivery.
/// A reserved but unconsumed draft is also frozen; neither state permits retry.
struct RealSendReceipt: Sendable, Equatable {
    enum Outcome: String, Sendable { case unknown, accepted, rejected, stopped }
    let outcome: Outcome
    let reservedAt: String
    let claimedAt: String?
    let draftConsumed: Bool
    let messageId: String?
    let handoffObserved: Bool
    let observedAt, reason: String?
    let remoteStatus: Int?
    let providerMessageId: String?
    var retryAllowed: Bool { false }
}

enum RealSendObservation: Sendable, Equatable {
    case unconfirmed // missing, unauthorized, conflict or unavailable response: preserve pending proof
    case receipt(RealSendReceipt)
}
#endif
