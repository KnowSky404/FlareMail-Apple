#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation

/// One explicit read bridges a legacy summary and a separate, cursor-free active page.
/// Neither the mailbox cursor nor the transient proof becomes navigation state.
struct ActiveSearchScope: Sendable {
    let nonce = UUID()
    let owner, id, folder, kind, category: String
    let query, filter, subject, sentAt, address: String
    let status, delivery: SentMetadata.Status?
    let read, starred: Bool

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

    init?(inbox page: InboxSearchPage, row: ReadOnlyClient.Summary, index: Int) {
        guard row.source == .inbound, row.folder == .inbox,
              row.id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
              let starred = row.starred, page.messages.indices.contains(index),
              let address = page.messages[index].recipientAddressId, Self.identifier(address),
              let owner = page.owner, Self.identifier(owner), row.archivedAt == nil,
              page.category == "all" || page.messages[index].inboxCategory == page.category,
              page.filter != "starred" || starred, page.filter != "unread" || !row.read,
              row.subject.utf8.count <= 4096, MailSummaryTimestamp.parse(row.sentAt) != nil
        else { return nil }
        self.owner = owner
        id = row.id
        folder = "inbox"
        kind = "inbound"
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

    private static func identifier(_ value: String) -> Bool {
        value.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil
    }

    func url(_ origin: URL, selection: Selection? = nil) throws -> URL {
        guard var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false)
        else { throw PREPasswordSession.Failure.invalidOrigin }
        var fields = [URLQueryItem(name: "folder", value: folder),
                      URLQueryItem(name: "query", value: query), URLQueryItem(name: "filter", value: filter)]
        if category != "all" { fields.append(.init(name: "category", value: category)) }
        if let status { fields.append(.init(name: "status", value: status.rawValue)) }
        parts.path = "/api/workspace/mailbox/search"
        if let selection {
            parts.path += "/body"
            fields += [.init(name: "id", value: id), .init(name: "entityKind", value: kind),
                       .init(name: "domainId", value: selection.domain), .init(name: "addressId", value: address)]
        } else {
            fields.append(.init(name: "limit", value: "40"))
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
        let deliveryStatus: SentMetadata.Status?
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
              input["filter"] as? String == filter, input["identityFilter"] is NSNull,
              let echo = input["query"] as? String, echo.utf8.elementsEqual(query.utf8) else { return false }
        if let status { return input["deliveryStatus"] as? String == status.rawValue }
        return input["deliveryStatus"] is NSNull
    }

    // The server alone authenticates cursor MACs. Check the tail and scope but never forward it.
    private func matchesTail(_ page: Page) -> Bool {
        guard let cursor = page.nextCursor else { return !page.hasMore }
        guard page.hasMore, page.messages.count == page.limit, let last = page.messages.last,
              ReadOnlyClient.validScopedCursor(cursor) else { return false }
        let encoded = cursor.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let bytes = Data(base64Encoded: encoded + String(repeating: "=", count: (4 - encoded.count % 4) % 4)),
              let data = try? JSONSerialization.jsonObject(with: bytes) as? Fields,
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

        func valid(at now: Int) -> Bool {
            expires > now && expires <= now + 300 && ContinuousClock.now < deadline
        }

        func verify(_ bytes: Data, now: Int) throws -> String {
            try scope.verify(bytes, selection: self, now: now)
        }
    }

    func select(_ bytes: Data, session: UUID, now: Int, started: ContinuousClock.Instant) throws -> Selection {
        guard bytes.count <= 512 * 1024 else { throw Self.invalid }
        let data = try payload(bytes)
        guard data.count == 1, let raw = data["page"] as? Fields, matchesScope(raw),
              Set(raw.keys) == ["version","folder","query","category","filter","identityFilter","deliveryStatus",
                                "limit","messages","hasMore","nextCursor"],
              let rows = raw["messages"] as? [Fields], (1...40).contains(rows.count) else { throw Self.invalid }
        let page = try JSONDecoder().decode(Page.self, from: JSONSerialization.data(withJSONObject: raw))
        guard page.version == 1, page.limit == 40, matchesTail(page) else { throw Self.invalid }
        var ids = Set<String>()
        var proofs = Set<String>()
        for (rawRow, row) in zip(rows, page.messages) {
            guard rawRow.count == 15, rawRow["deliveryStatus"] != nil,
                  row.folder == folder, row.status == "active",
                  row.entityKind == "message" || (folder == "inbox" && row.entityKind == "inbound" && row.id.hasPrefix("email:")),
                  folder != "inbox" || row.deliveryStatus == nil,
                  row.ownerUserId == owner, row.id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil,
                  Self.identifier(row.domainId), Self.identifier(row.addressId),
                  ids.insert(row.id).inserted, proofs.insert(row.proof).inserted,
                  row.subject.utf8.count <= 4096, MailSummaryTimestamp.parse(row.sentAt) != nil,
                  status == nil || row.deliveryStatus == status,
                  row.expiresAt == page.messages.first?.expiresAt, row.expiresAt > now, row.expiresAt <= now + 300,
                  row.proof.wholeMatch(of: #/sp1\.[1-9][0-9]{9}\.[A-Za-z0-9_-]{43}\.[A-Za-z0-9_-]{43}/#) != nil,
                  row.revision.wholeMatch(of: #/[A-Za-z0-9_-]{43}/#) != nil,
                  row.proof.hasPrefix("sp1.\(row.expiresAt).\(row.revision).") else { throw Self.invalid }
        }
        guard let row = page.messages.first(where: { $0.id == id }), row.entityKind == kind, row.addressId == address,
              row.sentAt == sentAt, row.subject.utf8.elementsEqual(subject.utf8),
              row.read == read, row.starred == starred, row.deliveryStatus == delivery else { throw Self.invalid }
        return Selection(scope: self, proof: row.proof, session: session, domain: row.domainId, revision: row.revision,
                         expires: row.expiresAt, deadline: started.advanced(by: .seconds(row.expiresAt - now)))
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
