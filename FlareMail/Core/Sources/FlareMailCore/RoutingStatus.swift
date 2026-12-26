#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Saved settings only. Neither these switches nor a provider observation is a sending grant.
public struct RoutingStatus: Sendable {
    public enum DomainFilter: Sendable { case all, enabled, disabled }
    public enum AddressFilter: Sendable { case current, all, active, disabled, deleted }
    public enum Flag: Int, Decodable, Sendable { case off = 0, on = 1 }
    public enum Policy: String, Decodable, Sendable { case collect, reject }
    public enum Target: String, Decodable, Sendable {
        case unknown, worker = "this_worker", external, drop, none
    }
    public enum Verification: String, Decodable, Sendable { case unknown, pending, verified, failed }
    public enum Sending: String, Decodable, Sendable { case unknown, enabled, disabled }
    public enum Lifecycle: String, Decodable, Sendable { case active, disabled, deleted }
    public enum Route: String, Decodable, Sendable {
        case pending, provisioning, active, deleting, imported, unknown, error, deleted
    }

    public struct Domain: Identifiable, Decodable, Sendable {
        public let id, name: String
        public let enabled: Flag
        public let policy: Policy
        public let target: Target
        public let verification: Verification
        public let sending: Sending

        private enum CodingKeys: String, CodingKey {
            case id, enabled, name = "domain_name"
            case policy = "unknown_recipient_policy", target = "catch_all_target"
            case verification = "resend_status", sending = "resend_sending_status"
        }
    }

    public struct Address: Identifiable, Decodable, Sendable {
        public let id, email: String
        public let receive, send: Flag
        public let lifecycle: Lifecycle
        public let route: Route

        private enum CodingKeys: String, CodingKey {
            case id, email, receive = "receive_enabled", send = "send_enabled"
            case lifecycle = "lifecycle_status", route = "routing_state"
        }
    }

    private struct Payload: Decodable, Sendable {
        let domains: [Domain]
        let addresses: [Address]
    }
    private struct Envelope: Decodable { let data: Payload }
    private let saved: Payload
    public let receivedAt: Date

    static func parse(_ data: Data) throws -> Self {
        // Check ok, typed IDs, unique names and domain/address membership before projecting statuses.
        _ = try IdentityCounts.catalog(data)
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        return Self(saved: envelope.data, receivedAt: Date())
    }

    public func domains(matching query: String, state: DomainFilter) -> [Domain] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return saved.domains.filter { domain in
            (state == .all || (domain.enabled == .on) == (state == .enabled)) &&
                (term.isEmpty || domain.name.lowercased().contains(term))
        }
    }

    public func addresses(matching query: String, state: AddressFilter) -> [Address] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return saved.addresses.filter { address in
            guard term.isEmpty || address.email.lowercased().contains(term) else { return false }
            switch state {
            case .current: return address.lifecycle != .deleted
            case .all: return true
            case .active: return address.lifecycle == .active
            case .disabled: return address.lifecycle == .disabled
            case .deleted: return address.lifecycle == .deleted
            }
        }
    }
}
#endif
