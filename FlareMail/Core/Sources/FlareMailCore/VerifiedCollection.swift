#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

private let invalid = PREPasswordSession.Failure.invalidResponse

/// A verified list is a separate read-only observation. Neither legacy
/// mailbox rows nor search proofs can manufacture a selection here.
public struct VerifiedCollection: Sendable {
    public enum Source: Sendable, Equatable {
        case archive, starred, label(MailCollection.Label)
        var key: String {
            switch self {
            case .archive: "archive"
            case .starred: "starred"
            case .label: "label"
            }
        }
        var label: MailCollection.Label? {
            if case .label(let label) = self { return label }
            return nil
        }
    }

    public struct Item: Identifiable, Sendable {
        public let id = UUID()
        let wire: Summary
        let proof: String
        let deadline: ContinuousClock.Instant
        public var subject: String { wire.subject }
        public var address: String { wire.addressEmail }
        public var folder: String { wire.folder }
        public var archived: Bool { wire.archivedAt != nil }
        public var unread: Bool { !wire.read && wire.folder == "inbox" }
        public var starred: Bool { wire.starred }
        public var date: Date? { MailSummaryTimestamp.parse(wire.sentAt) }
    }

    public struct Address: Decodable, Sendable {
        public let name, email: String
        var valid: Bool {
            name.unicodeScalars.count <= 200 && safeHeader(name) &&
            email.utf8.allSatisfy { $0 < 128 } && email.contains("@") &&
            InboundRecipientMetadata.reviewedAddress(email) == email
        }
    }

    public struct Detail: Decodable, Sendable {
        public let from: Address
        public let to, cc, replyTo: [Address]
        public let body: String
        let bodyState: String
    }

    struct Summary: Decodable, Sendable, Equatable {
        let ownerUserId, entityKind, id, folder, addressId, domainId, addressEmail, status: String
        let archivedAt, labelName, deliveryStatus: String?
        let subject, sentAt, revision: String
        let read, starred: Bool
        let expiresAt: Int
        var key: String { entityKind + ":" + id }

        func validate(_ source: Source, directory: Directory, identity: IdentityCounts.Option?, now: Int) throws {
            guard status == "active", ownerUserId == directory.owner, directory.matches(self),
                  identity == nil || identity?.id == "domain:" + domainId || identity?.id == "address:" + addressId,
                  id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil,
                  revision.wholeMatch(of: #/[A-Za-z0-9_-]{43}/#) != nil,
                  expiresAt > now, expiresAt <= now + 300,
                  subject.utf8.count <= 4096, safeHeader(subject), utc(sentAt),
                  archivedAt.map(utc) ?? true,
                  source != .archive || archivedAt != nil, source != .starred || starred,
                  labelName.map({ Data($0.utf8) }) == source.label.map({ Data($0.name.utf8) })
            else { throw invalid }
            let prefixed = id.lowercased().hasPrefix("email:")
            switch (entityKind, folder) {
            case ("inbound", "inbox"):
                guard id.hasPrefix("email:"), id.count > 6, !id.dropFirst(6).lowercased().hasPrefix("email:"),
                      deliveryStatus == nil else { throw invalid }
            case ("message", "inbox"):
                guard !prefixed, deliveryStatus == nil else { throw invalid }
            case ("message", "sent"):
                guard !prefixed, deliveryStatus.map({
                    ["queued", "submitting", "submitted", "sent", "delivered", "delayed", "bounced",
                     "failed", "complained", "suppressed"].contains($0)
                }) ?? true else { throw invalid }
            case ("draft", "drafts"):
                guard !prefixed, archivedAt == nil, read, deliveryStatus == "draft" else { throw invalid }
            default: throw invalid
            }
        }
    }

    struct Directory: Sendable {
        let owner: String
        let options: [IdentityCounts.Option]
        private let receive, send: Set<String>

        init(_ data: Data) throws {
            let all = try IdentityCounts.catalog(data)
            guard let user = all.first?.owner else { throw invalid }
            owner = user
            struct Envelope: Decodable {
                struct Payload: Decodable {
                    struct Domain: Decodable { let id: String; let enabled: RoutingStatus.Flag }
                    let domains: [Domain]
                    let addresses: [RoutingStatus.Address]
                }
                let data: Payload
            }
            let payload = try JSONDecoder().decode(Envelope.self, from: data).data
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let raw = root["data"] as? [String: Any], let rows = raw["addresses"] as? [[String: Any]],
                  rows.count == payload.addresses.count else { throw invalid }
            let domains = Set(payload.domains.filter { $0.enabled == .on }.map(\.id))
            let active = zip(rows, payload.addresses).compactMap { raw, address in
                address.lifecycle == .active && raw["deleted_at"] is NSNull ? address : nil
            }
            let receiving = Set(active.filter { $0.receive == .on && [.active, .imported].contains($0.route) }.map(\.id))
            let sending = Set(active.filter { $0.send == .on }.map(\.id))
            receive = receiving
            send = sending
            options = all.filter {
                domains.contains($0.domainID) && ($0.kind == .domain || receiving.contains($0.key) || sending.contains($0.key))
            }
        }

        func permits(_ address: IdentityCounts.Option, receiving: Bool) -> Bool {
            options.contains(address) && (receiving ? receive : send).contains(address.key)
        }

        func matches(_ item: Summary) -> Bool {
            (item.folder == "inbox" ? receive : send).contains(item.addressId) &&
                options.contains { $0.kind == .address && $0.key == item.addressId &&
                    $0.domainID == item.domainId && $0.name == item.addressEmail && $0.owner == item.ownerUserId }
        }
    }

    public let source: Source
    public internal(set) var identity: IdentityCounts.Option?
    public internal(set) var options: [IdentityCounts.Option] = []
    public internal(set) var rows: [Item] = []
    public internal(set) var selection: Item?
    public internal(set) var detail: Detail?
    public internal(set) var loading = true
    public internal(set) var failed = false
    public var hasMore: Bool { cursor != nil }
    var owner: String?
    var cursor: String?
    var cursors = Set<String>()
    public internal(set) var stamp = UUID()

    private struct Scope: Decodable {
        struct Filter: Decodable { let kind, id: String }
        let version: Int
        let collection: String
        let labelId: String?
        let identityFilter: Filter?
    }
    private struct Page: Decodable {
        let limit: Int
        let hasMore: Bool
        let nextCursor: String?
    }
    private struct Proof: Decodable { let proof: String }
    private struct Envelope: Decodable { let ok: Bool; let requestId: String }
    private typealias Object = [String: Any]
    private static let scopeKeys: Set<String> = ["version", "collection", "labelId", "identityFilter"]
    private static let fields: Set<String> = ["ownerUserId", "entityKind", "id", "folder", "addressId", "domainId",
        "addressEmail", "status", "archivedAt", "labelName", "subject", "sentAt", "read", "starred", "deliveryStatus",
        "revision", "expiresAt"]

    func check(_ directory: Directory) throws {
        guard owner == nil || owner == directory.owner, identity.map(directory.options.contains) ?? true,
              rows.allSatisfy({ directory.matches($0.wire) }) else { throw invalid }
    }

    private func payload(_ data: Data, list: Bool) throws -> Object {
        guard data.count <= (list ? 768 * 1024 : 7 * 1024 * 1024),
              let root = try JSONSerialization.jsonObject(with: data) as? Object,
              Set(root.keys) == ["ok", "requestId", "data"], let content = root["data"] as? Object,
              let object = list ? content["page"] as? Object : content,
              !list || content.count == 1 else { throw invalid }
        let keys: Set<String> = list ? ["messages", "limit", "hasMore", "nextCursor"] :
            Self.fields.union(["from", "to", "cc", "replyTo", "body", "bodyState"])
        guard Set(object.keys) == keys.union(Self.scopeKeys) else { throw invalid }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        let scope = try decode(Scope.self, object)
        guard envelope.ok, !envelope.requestId.isEmpty, scope.version == 1, scope.collection == source.key,
              scope.labelId == source.label?.id, scope.identityFilter?.kind == identity?.kind.rawValue,
              scope.identityFilter?.id == identity?.key else { throw invalid }
        var count = root.count + (list ? 1 : 0) + object.count
        if scope.identityFilter != nil { count += 2 }
        if list {
            guard let entries = object["messages"] as? [Object], entries.count <= 20,
                  entries.allSatisfy({ Set($0.keys) == Self.fields.union(["proof"]) }) else { throw invalid }
            count += entries.count * (Self.fields.count + 1)
        } else {
            guard let from = object["from"] as? Object else { throw invalid }
            var addresses = [from]
            for key in ["to", "cc", "replyTo"] {
                guard let group = object[key] as? [Object], group.count <= 50 else { throw invalid }
                addresses += group
            }
            guard addresses.allSatisfy({ Set($0.keys) == ["name", "email"] }) else { throw invalid }
            count += addresses.count * 2
        }
        // Foundation collapses duplicate keys. Count separators outside
        // strings as well as checking exact object shapes at every level.
        var quoted = false, escaped = false
        for byte in data {
            if escaped { escaped = false }
            else if quoted && byte == 92 { escaped = true }
            else if byte == 34 { quoted.toggle() }
            else if !quoted && byte == 58 { count -= 1 }
        }
        guard count == 0 else { throw invalid }
        return object
    }

    mutating func receive(_ data: Data, directory: Directory, now: Int) throws {
        try check(directory)
        let raw = try payload(data, list: true)
        let page = try decode(Page.self, raw)
        guard let messages = raw["messages"] as? [Object], page.limit == 20,
              page.hasMore == (page.nextCursor != nil),
              page.nextCursor.map({ messages.count == 20 && !cursors.contains($0) &&
                  $0.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil }) ?? true else { throw invalid }
        var seen = Set(rows.map(\.wire.key))
        var proofs = Set(rows.map(\.proof))
        let additions = try messages.map { object in
            let wire = try decode(Summary.self, object)
            try wire.validate(source, directory: directory, identity: identity, now: now)
            let proof = try decode(Proof.self, object).proof
            guard proof.wholeMatch(of: #/cp1\.[1-9][0-9]{9}\.[A-Za-z0-9_-]{43}\.[A-Za-z0-9_-]{43}/#) != nil,
                  proof.hasPrefix("cp1.\(wire.expiresAt).\(wire.revision)."),
                  seen.insert(wire.key).inserted, proofs.insert(proof).inserted else { throw invalid }
            // Round down for the fractional second lost to the Unix clock.
            // Reopening a row never restarts its monotonic lifetime.
            return Item(wire: wire, proof: proof, deadline: .now.advanced(by: .seconds(wire.expiresAt - now - 1)))
        }
        owner = directory.owner
        options = directory.options
        rows += additions
        cursor = page.nextCursor
        if let cursor { cursors.insert(cursor) }
    }

    func read(_ data: Data, item: Item, directory: Directory, now: Int) throws -> Detail {
        try check(directory)
        guard rows.contains(where: { $0.id == item.id }), item.deadline > .now, item.wire.expiresAt > now else { throw invalid }
        let raw = try payload(data, list: false)
        let echo = try decode(Summary.self, raw)
        try echo.validate(source, directory: directory, identity: identity, now: now)
        let detail = try decode(Detail.self, raw)
        guard echo == item.wire, echo.subject.utf8.elementsEqual(item.subject.utf8),
              detail.from.valid, (detail.to + detail.cc + detail.replyTo).allSatisfy(\.valid),
              echo.folder == "inbox" || detail.from.email == echo.addressEmail,
              detail.body.utf8.count <= 1024 * 1024, !detail.body.utf8.contains(0),
              detail.bodyState == (detail.body.isEmpty ? "empty" : "text") else { throw invalid }
        return detail
    }

    private func decode<T: Decodable>(_ type: T.Type, _ raw: Object) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: raw))
    }
}

private func safeHeader(_ text: String) -> Bool {
    !text.unicodeScalars.contains { $0.properties.isBidiControl || $0.properties.generalCategory == .control }
}

private func utc(_ value: String) -> Bool {
    [20, 24].contains(value.utf8.count) && value.hasSuffix("Z") && MailSummaryTimestamp.parse(value) != nil
}
#endif
