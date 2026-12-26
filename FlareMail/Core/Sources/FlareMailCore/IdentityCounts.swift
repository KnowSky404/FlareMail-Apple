#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// A volatile selection for counts only. It grants no mailbox or sender access.
public struct IdentityCounts: Sendable {
    public enum Kind: String, Decodable, Sendable { case domain, address }
    public struct Option: Identifiable, Equatable, Sendable {
        public let kind: Kind
        public let name: String
        let key: String
        let owner: String?
        public var supportsSearch: Bool { owner != nil }
        let domainID: String
        public var id: String { kind.rawValue + ":" + key }
    }

    public struct Totals: Decodable, Sendable {
        public let inboxCount, unreadCount, archiveCount, sentCount, draftsCount, starredCount, trashCount: Int
        fileprivate var valid: Bool {
            unreadCount <= inboxCount && [inboxCount, unreadCount, archiveCount, sentCount,
                draftsCount, starredCount, trashCount].allSatisfy { (0...9_007_199_254_740_991).contains($0) }
        }
    }

    public internal(set) var options: [Option] = []
    public internal(set) var selected: Option?
    public internal(set) var totals: Totals?
    public internal(set) var mail: IdentityMail?

    public struct LabelCatalog: Sendable {
        let stamp = UUID()
        public internal(set) var labels: [MailCollection.Label] = []
        public internal(set) var loading = true
        public internal(set) var failed = false
    }
    public internal(set) var catalog: LabelCatalog?

    func addressKeys(for option: Option) -> Set<String> {
        if option.kind == .address { return [option.key] }
        return Set(options.filter { $0.kind == .address && $0.domainID == option.key }.map(\.key))
    }

    public internal(set) var loading = false
    public internal(set) var failed = false
    var stamp = UUID()

    private struct Envelope<T: Decodable>: Decodable { let ok: Bool; let data: T }
    private struct Catalog: Decodable {
        struct Domain: Decodable {
            let id, domain_name: String
            let owner_user_id: String?
        }
        struct Address: Decodable {
            let id, domain_id, email: String
            let owner_user_id: String?
        }
        let domains: [Domain]
        let addresses: [Address]
    }
    private struct Payload: Decodable {
        struct Filter: Decodable { let kind: Kind; let id: String }
        struct Scope: Decodable { let identityFilter: Filter }
        let metricsScope: Scope
        let metrics: Totals
    }

    static func catalog(_ data: Data) throws -> [Option] {
        let result = try JSONDecoder().decode(Envelope<Catalog>.self, from: data)
        guard result.ok else { throw PREPasswordSession.Failure.invalidResponse }
        // Older untyped directories can still supply counts, never searches.
        let owners = result.data.domains.map(\.owner_user_id) + result.data.addresses.map(\.owner_user_id)
        let owner = result.data.domains.first?.owner_user_id.flatMap { id in
            id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil && owners.allSatisfy { $0 == id } ? id : nil
        }
        var domains: [String: String] = [:]
        var options: [Option] = []
        for domain in result.data.domains {
            let name = domain.domain_name
            let parts = name.split(separator: ".", omittingEmptySubsequences: false)
            guard domain.id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil,
                  domains[domain.id] == nil, name.utf8.count <= 253, parts.count > 1,
                  parts.allSatisfy({ $0.wholeMatch(of: #/[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?/#) != nil })
            else { throw PREPasswordSession.Failure.invalidResponse }
            domains[domain.id] = name
            options.append(.init(kind: .domain, name: name, key: domain.id, owner: owner, domainID: domain.id))
        }
        for address in result.data.addresses {
            let parts = address.email.split(separator: "@", omittingEmptySubsequences: false)
            guard address.id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil,
                  address.email.utf8.count <= 254, address.email.utf8.allSatisfy({ $0 < 128 }),
                  parts.count == 2, let domain = domains[address.domain_id],
                  parts[1].lowercased() == domain.lowercased(),
                  parts[0].wholeMatch(of: #/[a-zA-Z0-9.!#$%&'*+\/=?^_`{|}~-]{1,64}/#) != nil,
                  !parts[0].hasPrefix("."), !parts[0].hasSuffix("."), !parts[0].contains("..")
            else { throw PREPasswordSession.Failure.invalidResponse }
            options.append(.init(kind: .address, name: address.email, key: address.id, owner: owner, domainID: address.domain_id))
        }
        guard Set(options.map(\.id)).count == options.count,
              Set(options.map { $0.name.lowercased() }).count == options.count
        else { throw PREPasswordSession.Failure.invalidResponse }
        return options
    }

    static func parse(_ data: Data, for option: Option) throws -> Totals {
        let result = try JSONDecoder().decode(Envelope<Payload>.self, from: data)
        let scope = result.data.metricsScope.identityFilter
        guard result.ok, scope.kind == option.kind, scope.id == option.key, result.data.metrics.valid
        else { throw PREPasswordSession.Failure.invalidResponse }
        return result.data.metrics
    }
}
#endif
