#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation

/// One explicit read bridges a legacy summary and a bounded sequence of active pages.
/// Neither the mailbox cursor nor the transient proof becomes navigation state.
struct ActiveSearchScope: Sendable {
    let nonce = UUID()
    let owner, id, folder, kind, category: String
    let query, filter, subject, sentAt, address: String
    let status, delivery: SentMetadata.Status?
    let read, starred: Bool
    private var identity: IdentityCounts.Option?
    private var allowedAddresses = Set<String>()

    init?(_ page: ReadOnlyClient.Page, target: SentDetailTarget) {
        guard target.isSearch, let typed = page.typedSent, typed.supportsSearchDetails,
              typed.owner == target.owner, !typed.query.contains("\u{fffd}"),
              let row = page.messages.first(where: { $0.sentDetailTarget == target }),
              let address = row.senderAddressId, Self.identifier(address),
              let starred = row.starred, let headers = row.searchedHeaders else { return nil }
        owner = target.owner
        id = target.id
        folder = "sent"
        kind = "message"
        category = "all"
        self.address = address
        self.starred = starred
        read = row.read
        subject = row.subject
        sentAt = row.sentAt
        delivery = headers.status
        query = typed.query
        filter = typed.filter
        status = typed.status
    }

    // Inbox has two separate storage sources. Never strip or synthesize the email: prefix.
    private static func inboxKind(source: String, id: String) -> String? {
        switch source {
        case "inbound" where id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil: return "inbound"
        case "workspace" where id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil: return "message"
        default: return nil
        }
    }

    init?(inbox page: InboxSearchPage, row: ReadOnlyClient.Summary, index: Int) {
        guard row.folder == .inbox, let kind = Self.inboxKind(source: row.source.rawValue, id: row.id),
              let starred = row.starred, page.messages.indices.contains(index),
              page.messages[index].entityKind == kind,
              kind != "message" || (row.senderAddressId == nil && page.messages[index].envelopeRecipient == nil &&
                  !row.toEmail.isEmpty && row.toEmail.utf8.count <= 254),
              let address = page.messages[index].recipientAddressId, Self.identifier(address),
              let owner = page.owner, Self.identifier(owner), row.archivedAt == nil,
              page.category == "all" || page.messages[index].inboxCategory == page.category,
              page.filter != "starred" || starred, page.filter != "unread" || !row.read,
              row.subject.utf8.count <= 4096, MailSummaryTimestamp.parse(row.sentAt) != nil
        else { return nil }
        self.owner = owner
        id = row.id
        folder = "inbox"
        self.kind = kind
        category = page.category
        self.address = address
        self.starred = starred
        read = row.read
        subject = row.subject
        sentAt = row.sentAt
        delivery = nil
        query = page.query
        filter = page.filter
        status = nil
    }

    init?(draft row: ActiveDraft, owner: String?, search: ActiveDraft.Search) {
        guard let marker = row.searchRow, let owner, marker.owner == owner, Self.identifier(owner),
              let sender = marker.sender, Self.identifier(sender), let star = marker.starred,
              !search.starredOnly || star, TypedSentPage.supportsSearch(search.query),
              !search.query.contains("\u{fffd}") else { return nil }
        self.owner = owner
        id = row.id
        folder = "drafts"
        kind = "draft"
        category = "all"
        address = sender
        read = true
        starred = star
        subject = row.subject
        sentAt = row.sentAt
        query = search.query
        filter = search.filter
        status = nil
        delivery = nil
    }

    /// Only the active search service can corroborate a scoped hit.
    init?(identity option: IdentityCounts.Option, addresses: Set<String>, page: IdentityMail, source: String,
          id: String, address: String, subject: String, sentAt: String,
          read: Bool, starred: Bool, deliveryStatus: String?) {
        guard let owner = option.owner, Self.identifier(owner), addresses.contains(address),
              option.kind == .domain || option.key == address,
              TypedSentPage.supportsSearch(page.query), !page.query.contains("\u{fffd}")
        else { return nil }
        switch page.scope {
        case .archive, .starred, .label: return nil
        case .unread, .inbox:
            guard let kind = Self.inboxKind(source: source, id: id), deliveryStatus == nil else { return nil }
            self.kind = kind
            delivery = nil
        case .drafts:
            guard id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil, read,
                  deliveryStatus == "draft" else { return nil }
            kind = "draft"
            delivery = nil
        case .sent:
            guard id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil, let deliveryStatus,
                  let value = SentMetadata.Status(rawValue: deliveryStatus) else { return nil }
            kind = "message"
            delivery = value
        }
        self.identity = option
        allowedAddresses = addresses
        self.owner = owner
        self.id = id
        self.address = address
        self.read = read
        self.starred = starred
        self.subject = subject
        self.sentAt = sentAt
        folder = page.scope.folder
        category = page.category.rawValue
        filter = page.scope.filter
        query = page.query
        status = nil
    }

    private static func identifier(_ value: String) -> Bool {
        value.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil
    }

    func url(_ origin: URL, selection: Selection? = nil, cursor: String? = nil) throws -> URL {
        guard selection == nil || cursor == nil else { throw Self.invalid }
        guard var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false)
        else { throw PREPasswordSession.Failure.invalidOrigin }
        var fields = [URLQueryItem(name: "folder", value: folder),
                      URLQueryItem(name: "query", value: query), URLQueryItem(name: "filter", value: filter)]
        if category != "all" { fields.append(.init(name: "category", value: category)) }
        if let status { fields.append(.init(name: "status", value: status.rawValue)) }
        if let identity { fields.append(.init(name: "identity", value: identity.id)) }
        parts.path = "/api/workspace/mailbox/search"
        if let selection {
            parts.path += "/body"
            fields += [.init(name: "id", value: id), .init(name: "entityKind", value: kind),
                       .init(name: "domainId", value: selection.domain), .init(name: "addressId", value: address)]
        } else {
            fields.append(.init(name: "limit", value: "40"))
            if let cursor { fields.append(.init(name: "cursor", value: cursor)) }
        }
        parts.queryItems = fields
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw PREPasswordSession.Failure.invalidOrigin }
        return url
    }

    private struct Page: Decodable {
        let version, limit: Int
        let folder, query, category, filter: String
        let deliveryStatus: SentMetadata.Status?
        let messages: [Hit]
        let hasMore: Bool
        let nextCursor: String?
    }

    private struct Hit: Decodable {
        let id, ownerUserId, folder, entityKind, domainId, addressId, status: String
        let subject, sentAt, revision, proof: String
        let expiresAt: Int
        let read, starred: Bool
        let deliveryStatus: String?
    }

    private func validKindAndStatus(_ hit: Hit) -> Bool {
        switch folder {
        case "inbox":
            return hit.deliveryStatus == nil && (hit.entityKind == "message" ||
                (hit.entityKind == "inbound" && hit.id.hasPrefix("email:")))
        case "sent":
            return hit.entityKind == "message" &&
                (hit.deliveryStatus.map { SentMetadata.Status(rawValue: $0) != nil } ?? true)
        case "drafts":
            return hit.entityKind == "draft" && hit.deliveryStatus == "draft" && hit.read
        default: return false
        }
    }

    private struct TextResult: Decodable {
        let version, expiresAt: Int
        let id, ownerUserId, folder, entityKind, domainId, addressId, status, revision: String
        let body, bodyState: String
    }

    private typealias Fields = [String: Any]
    private static let invalid = PREPasswordSession.Failure.invalidResponse

    private func payload(_ bytes: Data) throws -> Fields {
        struct Envelope: Decodable { let ok: Bool }
        guard try JSONDecoder().decode(Envelope.self, from: bytes).ok,
              let root = try JSONSerialization.jsonObject(with: bytes) as? Fields,
              Set(root.keys).isSubset(of: ["ok","data","requestId"]),
              let data = root["data"] as? Fields else { throw Self.invalid }
        return data
    }

    private func matchesScope(_ input: Fields) -> Bool {
        guard input["folder"] as? String == folder, input["category"] as? String == category,
              input["filter"] as? String == filter,
              let echo = input["query"] as? String, echo.utf8.elementsEqual(query.utf8) else { return false }
        if let identity {
            guard let echo = input["identityFilter"] as? Fields, echo.count == 2,
                  echo["kind"] as? String == identity.kind.rawValue,
                  echo["id"] as? String == identity.key else { return false }
        } else if !(input["identityFilter"] is NSNull) { return false }
        if let status { return input["deliveryStatus"] as? String == status.rawValue }
        return input["deliveryStatus"] is NSNull
    }

    // The server alone authenticates cursor MACs. Check the tail and scope before forwarding.
    private func matchesTail(_ page: Page) -> Bool {
        guard let cursor = page.nextCursor else { return !page.hasMore }
        guard page.hasMore, page.messages.count == page.limit, let last = page.messages.last,
              ReadOnlyClient.validScopedCursor(cursor) else { return false }
        let encoded = cursor.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let bytes = Data(base64Encoded: encoded + String(repeating: "=", count: (4 - encoded.count % 4) % 4)),
              String(bytes.base64EncodedString().prefix(while: { $0 != "=" })) == encoded,
              let data = try? JSONSerialization.jsonObject(with: bytes) as? Fields, data.count == 13,
              matchesScope(data), data["version"] as? Int == 3, data["section"] as? String == folder,
              data["labelId"] is NSNull, data["id"] as? String == last.id, data["entityKind"] as? String == last.entityKind,
              data["timestamp"] as? String == last.sentAt, let mac = data["mac"] as? String,
              mac.wholeMatch(of: #/[A-Za-z0-9_-]{43}/#) != nil else { return false }
        return true
    }

    struct Selection: Sendable {
        let scope: ActiveSearchScope
        let proof: String
        let session: UUID
        fileprivate let domain, revision: String
        fileprivate let expires: Int
        fileprivate let deadline: ContinuousClock.Instant
        fileprivate let validUntil: Int

        func valid(at now: Int) -> Bool {
            validUntil > now && expires <= now + 300 && ContinuousClock.now < deadline
        }

        func matchesWorkspaceRecipient(_ mailbox: String, in directory: [IdentityCounts.Option]) -> Bool {
            guard scope.folder == "inbox", scope.kind == "message" else { return false }
            return directory.contains { option in
                option.kind == .address && option.owner == scope.owner && option.key == scope.address &&
                    option.domainID == domain && option.name.utf8.elementsEqual(mailbox.utf8)
            }
        }

        func verify(_ bytes: Data, now: Int) throws -> String {
            try scope.verify(bytes, selection: self, now: now)
        }
    }

    /// Local to one tap. Keep only the cursor, public IDs and position across pages.
    /// The server sorts stored timestamps and public IDs as text descending.
    struct Walk: Sendable {
        let session: UUID
        fileprivate var seen = Set<String>()
        fileprivate var last: (date: String, id: String)?
        fileprivate var expires: Int?
        fileprivate var deadline: ContinuousClock.Instant?
        fileprivate(set) var cursor: String?

        init(session: UUID) { self.session = session }

        func valid(at now: Int) -> Bool {
            guard let expires, let deadline else { return cursor == nil }
            return expires > now && expires <= now + 300 && ContinuousClock.now < deadline
        }

        fileprivate func precedes(_ date: String, _ id: String) -> Bool {
            guard let last else { return true }
            return last.date == date ? last.id > id : last.date > date
        }
    }

    func select(_ bytes: Data, walk: inout Walk, now: Int, started: ContinuousClock.Instant) throws -> Selection? {
        guard bytes.count <= 512 * 1024 else { throw Self.invalid }
        let data = try payload(bytes)
        guard data.count == 1, let raw = data["page"] as? Fields, matchesScope(raw),
              Set(raw.keys) == ["version","folder","query","category","filter","identityFilter","deliveryStatus",
                                "limit","messages","hasMore","nextCursor"],
              let rows = raw["messages"] as? [Fields], (1...40).contains(rows.count) else { throw Self.invalid }
        let page = try JSONDecoder().decode(Page.self, from: JSONSerialization.data(withJSONObject: raw))
        guard page.version == 1, page.limit == 40, matchesTail(page) else { throw Self.invalid }
        guard walk.valid(at: now), let expiry = page.messages.first?.expiresAt,
              expiry > now, expiry <= now + 300 else { throw Self.invalid }
        walk.expires = min(walk.expires ?? expiry, expiry)
        let deadline = started.advanced(by: .seconds(expiry - now))
        walk.deadline = min(walk.deadline ?? deadline, deadline)
        var proofs = Set<String>()
        for (rawRow, row) in zip(rows, page.messages) {
            guard rawRow.count == 15, rawRow["deliveryStatus"] != nil,
                  row.folder == folder, row.status == "active",
                  validKindAndStatus(row),
                  row.ownerUserId == owner, row.id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil,
                  Self.identifier(row.domainId), Self.identifier(row.addressId),
                  identity == nil || (row.domainId == identity?.domainID && allowedAddresses.contains(row.addressId)),
                  walk.seen.insert(row.id).inserted, proofs.insert(row.proof).inserted,
                  row.sentAt.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{3})?Z/#) != nil,
                  walk.precedes(row.sentAt, row.id),
                  filter != "starred" || row.starred, filter != "unread" || !row.read,
                  row.subject.utf8.count <= 4096, MailSummaryTimestamp.parse(row.sentAt) != nil,
                  status == nil || row.deliveryStatus == status?.rawValue,
                  row.expiresAt == page.messages.first?.expiresAt, row.expiresAt > now, row.expiresAt <= now + 300,
                  row.proof.wholeMatch(of: #/sp1\.[1-9][0-9]{9}\.[A-Za-z0-9_-]{43}\.[A-Za-z0-9_-]{43}/#) != nil,
                  row.revision.wholeMatch(of: #/[A-Za-z0-9_-]{43}/#) != nil,
                  row.proof.hasPrefix("sp1.\(row.expiresAt).\(row.revision).") else { throw Self.invalid }
            walk.last = (row.sentAt, row.id)
        }
        guard walk.valid(at: now) else { throw Self.invalid }
        guard let row = page.messages.first(where: { $0.id == id }) else {
            guard let next = page.nextCursor, walk.precedes(sentAt, id) else { throw Self.invalid }
            walk.cursor = next
            return nil
        }
        guard row.entityKind == kind, row.addressId == address,
              row.sentAt == sentAt, row.subject.utf8.elementsEqual(subject.utf8),
              row.read == read, row.starred == starred,
              row.deliveryStatus == (kind == "draft" ? "draft" : delivery?.rawValue) else { throw Self.invalid }
        return Selection(scope: self, proof: row.proof, session: walk.session, domain: row.domainId, revision: row.revision,
                         expires: row.expiresAt, deadline: walk.deadline ?? deadline, validUntil: walk.expires ?? expiry)
    }

    private func verify(_ bytes: Data, selection: Selection, now: Int) throws -> String {
        guard bytes.count <= 2 * 1024 * 1024, selection.valid(at: now) else { throw Self.invalid }
        let data = try payload(bytes)
        guard data.count == 12 else { throw Self.invalid }
        let item = try JSONDecoder().decode(TextResult.self, from: JSONSerialization.data(withJSONObject: data))
        guard item.version == 1, item.ownerUserId == owner, item.status == "active",
              item.id == id, item.entityKind == kind, item.folder == folder,
              item.domainId == selection.domain, item.addressId == address,
              item.revision == selection.revision, item.expiresAt == selection.expires,
              item.body.utf8.count <= 256 * 1024, item.bodyState == (item.body.isEmpty ? "empty" : "text")
        else { throw Self.invalid }
        return item.body
    }
}
#endif
