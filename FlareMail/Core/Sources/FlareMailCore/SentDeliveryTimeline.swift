#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation

/// Only the typed route's reported facts. No provider text, tracking URLs or raw payloads.
public struct SentDeliveryTimeline: Sendable {
    public enum Kind: String, Decodable, Sendable {
        case submission
        case sent = "email.sent"
        case delivered = "email.delivered"
        case delayed = "email.delivery_delayed"
        case bounced = "email.bounced"
        case failed = "email.failed"
        case complained = "email.complained"
        case suppressed = "email.suppressed"
        case opened = "email.opened"
        case clicked = "email.clicked"
    }

    public struct Event: Sendable {
        public let kind: Kind
        public let date: Date?
    }
    public let events: [Event]

    private enum ResultKind: String, Decodable {
        case accepted, queued
        case temporary = "temporary_failure"
        case permanent = "permanent_failure"
        case rateLimited = "rate_limited"
    }

    private struct Payload: Decodable {
        struct Detail: Decodable {
            struct Entry: Decodable {
                let type: Kind
                let createdAt: String
            }
            let ownerUserId, messageId, entityKind, folder: String
            let status: SentMetadata.Status?
            let resultKind: ResultKind?
            let lastEvent: Kind?
            let lastEventAt: String?
            let events: [Entry]
        }
        let detail: Detail
    }
    private struct Envelope: Decodable {
        let ok: Bool
        let data: Payload
    }

    private static func date(_ value: String) throws -> Date {
        guard value.utf8.count == 24,
              value.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z/#) != nil,
              let date = MailSummaryTimestamp.parse(value) else { throw PREPasswordSession.Failure.invalidResponse }
        return date
    }

    init(_ data: Data, target: SentDetailTarget, status: SentMetadata.Status?) throws {
        // Reject legacy and mixed projections, including free-form provider fields.
        guard data.count <= 64 * 1024,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(root.keys).isSubset(of: ["ok", "data", "requestId"]),
              let payload = root["data"] as? [String: Any], payload.count == 1,
              let detail = payload["detail"] as? [String: Any],
              Set(detail.keys) == ["messageId", "ownerUserId", "entityKind", "folder", "status",
                                   "resultKind", "lastEvent", "lastEventAt", "events"],
              let rows = detail["events"] as? [[String: Any]], rows.count <= 100,
              rows.allSatisfy({ Set($0.keys) == ["type", "createdAt"] })
        else { throw PREPasswordSession.Failure.invalidResponse }
        let result = try JSONDecoder().decode(Envelope.self, from: data)
        let value = result.data.detail
        guard result.ok, value.folder == "sent", value.entityKind == "message",
              value.messageId.utf8.elementsEqual(target.id.utf8),
              value.ownerUserId.utf8.elementsEqual(target.owner.utf8),
              value.status == status, value.events.count == rows.count
        else { throw PREPasswordSession.Failure.invalidResponse }
        if let last = value.lastEventAt { _ = try Self.date(last) }
        let ordered = try value.events.map { ($0.type, try Self.date($0.createdAt)) }.sorted { $0.1 > $1.1 }
        // A receipt-only response can synthesize one event with the server's current time.
        events = ordered.map { Event(kind: $0.0, date: ordered.count == 1 ? nil : $0.1) }
    }
}
#endif
