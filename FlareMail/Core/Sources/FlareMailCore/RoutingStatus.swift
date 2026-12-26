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
        public let observation = UUID()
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
    /// Decode only non-content fields for the list. A legacy directory still
    /// supports routing, but cannot be used to inspect an address profile.
    private struct Stamp: Decodable, Sendable, Equatable {
        let owner_user_id, domain_id, updated_at: String
        let is_default_sender: Flag
        let deleted_at: String?

        private enum Keys: CodingKey { case owner_user_id, domain_id, updated_at, is_default_sender, deleted_at }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            owner_user_id = try fields.decode(String.self, forKey: .owner_user_id)
            domain_id = try fields.decode(String.self, forKey: .domain_id)
            updated_at = try fields.decode(String.self, forKey: .updated_at)
            is_default_sender = try fields.decode(Flag.self, forKey: .is_default_sender)
            deleted_at = try fields.decode(String?.self, forKey: .deleted_at)
        }
    }
    private struct Directory<Row: Decodable>: Decodable {
        struct Page: Decodable { let addresses: [Row] }
        let data: Page
    }

    public struct Sender: Sendable {
        public let displayName, signature: String
        public let updated: Date
        public let isDefault: Bool
    }

    private let stamps: [String: Stamp]
    private let saved: Payload
    public let receivedAt: Date

    static func parse(_ data: Data) throws -> Self {
        // Check ok, typed IDs, unique names and domain/address membership before projecting statuses.
        let catalog = try IdentityCounts.catalog(data)
        let payload = try JSONDecoder().decode(Envelope.self, from: data).data
        var stamps = [String: Stamp]()
        if catalog.first?.owner != nil,
           let entries = try? JSONDecoder().decode(Directory<Stamp>.self, from: data).data.addresses,
           entries.count == payload.addresses.count,
           entries.filter({ $0.is_default_sender == .on }).count <= 1,
           zip(payload.addresses, entries).allSatisfy({ address, stamp in
               stamp.is_default_sender == .off ||
                   (address.lifecycle == .active && address.send == .on && stamp.deleted_at == nil)
           }) {
            for (address, stamp) in zip(payload.addresses, entries)
                where address.lifecycle == .active && address.route != .deleting && address.route != .deleted &&
                      stamp.deleted_at == nil && MailSummaryTimestamp.parse(stamp.updated_at) != nil {
                stamps[address.id] = stamp
            }
        }
        return Self(stamps: stamps, saved: payload, receivedAt: Date())
    }

    public func supportsSender(_ address: Address) -> Bool {
        stamps[address.id] != nil && saved.addresses.contains { $0.observation == address.observation }
    }

    func sender(_ address: Address, from data: Data) throws -> Sender {
        struct Profile: Decodable {
            let id: String
            let display_name, signature: String?
        }
        let current = try Self.parse(data)
        guard supportsSender(address), let stamp = stamps[address.id], current.stamps[address.id] == stamp,
              let updated = MailSummaryTimestamp.parse(stamp.updated_at),
              let row = current.saved.addresses.first(where: { $0.id == address.id }),
              row.email == address.email, row.route == address.route,
              row.send == address.send, row.receive == address.receive,
              let profile = try JSONDecoder().decode(Directory<Profile>.self, from: data)
                  .data.addresses.first(where: { $0.id == address.id }),
              let name = profile.display_name, let signature = profile.signature,
              name.utf16.count <= 128, name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              signature.utf8.count <= 16 * 1024,
              Self.safe(name, multiline: false), Self.safe(signature, multiline: true)
        else { throw PREPasswordSession.Failure.invalidResponse }
        return Sender(displayName: name, signature: signature, updated: updated, isDefault: stamp.is_default_sender == .on)
    }

    private static func safe(_ text: String, multiline: Bool) -> Bool {
        text.unicodeScalars.allSatisfy { scalar in
            if multiline && (scalar == "\n" || scalar == "\t") { return true }
            return !scalar.properties.isBidiControl && !CharacterSet.controlCharacters.contains(scalar)
                && !CharacterSet.newlines.contains(scalar)
        }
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
