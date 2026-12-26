#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Owner workspace metadata only. The UI receives counts and dates, never per-call details.
public struct MCPAudit: Sendable {
    public enum Status: String, Decodable, Sendable { case enabled, disabled, unavailable, incomplete }
    public enum Scope: String, Decodable, Sendable {
        case mail = "mail.read", metadata = "mail.metadata.read", attachments = "mail.attachments.metadata.read"
    }
    public enum Outcome: String, Decodable, Sendable {
        case ok, denied, invalid = "invalid_input", missing = "not_found", limited, unavailable
    }
    public struct Summary: Sendable {
        public let scopes: [Scope]
        public let active, pending, expired, revoked: Int
        public let newestDay, oldestDay: Date?
        fileprivate let totals: [Outcome: Int]
        public func count(_ outcome: Outcome) -> Int { totals[outcome, default: 0] }
    }

    public let status: Status
    public let summary: Summary?
    public var hasMore: Bool { next != nil }
    let next: Cursor?

    struct Cursor: Decodable, Sendable, Equatable {
        let time: Int
        let id: String

        fileprivate func precedes(_ newer: Cursor) -> Bool {
            time < newer.time || (time == newer.time && id < newer.id)
        }
    }

    private struct Grant: Decodable {
        enum State: String, Decodable { case active, pending, expired, revoked }
        let id: String
        let status: State
        let scopes: [Scope]
    }

    private struct Event: Decodable {
        let outcome: Outcome
        let position: Cursor

        init(from decoder: Decoder) throws {
            enum Field: CodingKey { case outcome }
            position = try Cursor(from: decoder)
            outcome = try decoder.container(keyedBy: Field.self).decode(Outcome.self, forKey: .outcome)
        }

        var day: Date {
            Calendar.current.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(position.time)))
        }
    }

    private struct Activity: Decodable {
        let items: [Event]
        let next: Cursor?

        init(from decoder: Decoder) throws {
            enum Field: CodingKey { case items, next }
            let data = try decoder.container(keyedBy: Field.self)
            items = try data.decode([Event].self, forKey: .items)
            next = try data.decode(Cursor?.self, forKey: .next)
        }
    }

    private struct Response: Decodable {
        struct Payload: Decodable {
            let status: Status
            let enabled: Bool
            let scopes: [Scope]
            let clients: [Grant]
            let activeCount: Int
            let activity: Activity
        }
        let ok: Bool
        let data: Payload
    }

    static func parse(_ bytes: Data, after cursor: Cursor?) throws -> Self {
        let response = try JSONDecoder().decode(Response.self, from: bytes)
        let data = response.data
        let invalid = PREPasswordSession.Failure.invalidResponse
        guard response.ok else { throw invalid }
        // Missing tables can produce a synthetic empty list with default scopes.
        if data.status == .incomplete || data.status == .unavailable {
            return Self(status: data.status, summary: nil, next: nil)
        }
        let allowed = Set(data.scopes)
        let grants = data.clients
        let items = data.activity.items
        let next = data.activity.next
        func canonical(_ id: String) -> Bool {
            UUID(uuidString: id)?.uuidString.lowercased() == id
        }
        guard data.enabled == (data.status == .enabled), allowed.count == data.scopes.count,
              grants.count <= 100, Set(grants.map(\.id)).count == grants.count,
              grants.allSatisfy({ grant in
                  let scopes = Set(grant.scopes)
                  guard canonical(grant.id), scopes.count == grant.scopes.count else { return false }
                  if grant.status == .active || grant.status == .pending {
                      return data.enabled && !scopes.isEmpty && scopes.isSubset(of: allowed)
                  }
                  return true
              }),
              data.activeCount == grants.filter({ $0.status == .active }).count,
              items.count <= 20, Set(items.map(\.position.id)).count == items.count,
              next == nil || (items.count == 20 && next == items.last?.position)
        else { throw invalid }

        var prior = cursor
        var totals: [Outcome: Int] = [:]
        for item in items {
            let value = item.position
            guard (1...253_402_300_799).contains(value.time), canonical(value.id),
                  value.id != cursor?.id, prior.map(value.precedes) ?? true else { throw invalid }
            prior = value
            totals[item.outcome, default: 0] += 1
        }
        let summary = Summary(scopes: data.scopes, active: data.activeCount,
                              pending: grants.filter { $0.status == .pending }.count,
                              expired: grants.filter { $0.status == .expired }.count,
                              revoked: grants.filter { $0.status == .revoked }.count,
                              newestDay: items.first?.day, oldestDay: items.last?.day, totals: totals)
        return Self(status: data.status, summary: summary, next: next)
    }
}
#endif
