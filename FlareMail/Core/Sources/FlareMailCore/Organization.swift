#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import CryptoKit
import Foundation

private let invalid = PREPasswordSession.Failure.invalidResponse
private typealias Object = [String: Any]
private func exact(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
private func identifier(_ id: String) -> Bool {
    id.utf8.allSatisfy { $0 < 128 } && id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil
}
private func hashString(_ id: String) -> Bool { id.wholeMatch(of: #/[a-f0-9]{64}/#) != nil }
private func canonicalDate(_ value: String) -> Date? {
    guard value.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{3})?Z/#) != nil,
          let date = MailSummaryTimestamp.parse(value) else { return nil }
    let format = ISO8601DateFormatter()
    if value.count == 24 { format.formatOptions.insert(.withFractionalSeconds) }
    return format.string(from: date) == value ? date : nil
}

// Check even the nested objects in shared mailbox and directory responses.
// Foundation alone silently collapses repeated (including escaped) keys.
func checkedWireObject(_ data: Data, limit: Int = 512 * 1024) throws -> [String: Any] {
    guard data.count <= limit, !data.contains(0), String(data: data, encoding: .utf8) != nil,
          let root = try JSONSerialization.jsonObject(with: data) as? Object else { throw invalid }
    func members(_ value: Any, _ depth: Int) throws -> Int {
        guard depth < 24 else { throw invalid }
        if let map = value as? Object {
            guard map.keys.allSatisfy({ $0.utf8.allSatisfy { $0 < 128 } }) else { throw invalid }
            return try map.values.reduce(map.count) { try $0 + members($1, depth + 1) }
        }
        if let list = value as? [Any] {
            return try list.reduce(0) { try $0 + members($1, depth + 1) }
        }
        return 0
    }
    var balance = try members(root, 0), quoted = false, escaped = false
    for byte in data {
        if escaped { escaped = false }
        else if quoted && byte == 92 { escaped = true }
        else if byte == 34 { quoted.toggle() }
        else if !quoted && byte == 58 { balance -= 1 }
    }
    guard balance == 0 else { throw invalid }
    return root
}

// JSONSerialization may consume a leading U+FEFF inside a string. Use it
// for shape checks only. Subjects may legitimately start with that scalar,
// but a changed key, scope or receipt must not validate as its unprefixed value.
private let rejectLeadingSubjectMarker = CodingUserInfoKey(rawValue:"strict-wire-reject-subject-marker")!

private struct OriginalStrings: Decodable {
    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if let value = try? box.decode(String.self) {
            if value.unicodeScalars.first?.value == 0xfeff,
               decoder.codingPath.last?.stringValue != "subject" || decoder.userInfo[rejectLeadingSubjectMarker] as? Bool == true {
                throw invalid
            }
        } else if box.decodeNil() || (try? box.decode(Bool.self)) != nil || (try? box.decode(Double.self)) != nil {
            return
        } else if var array = try? decoder.unkeyedContainer() {
            while !array.isAtEnd { _ = try array.decode(OriginalStrings.self) }
        } else {
            let fields = try box.decode([String:OriginalStrings].self)
            guard fields.keys.allSatisfy({ $0.utf8.allSatisfy { $0 < 128 } }) else { throw invalid }
        }
    }
}

private struct Envelope<T: Decodable>: Decodable { let data: T }

// Shared strict envelope shape check. Keep the historical Organization
// subject projection exception local; new reply evidence and receipts do
// not permit a leading marker erased by Foundation.
func strictWireObject(_ data: Data, limit: Int = 512 * 1024,
                      allowLeadingSubjectMarker: Bool = false) throws -> [String:Any] {
    guard !data.starts(with: [0xef, 0xbb, 0xbf]) else { throw invalid }
    let raw = try checkedWireObject(data,limit:limit)
    if data.range(of: Data([0xef, 0xbb, 0xbf])) != nil ||
        (data.contains(92) && String(decoding: data, as: UTF8.self).lowercased().contains("\\ufeff")) {
        let decoder = JSONDecoder()
        decoder.userInfo[rejectLeadingSubjectMarker] = !allowLeadingSubjectMarker
        _ = try decoder.decode(OriginalStrings.self, from: data)
    }
    // Reject the trailing comma extension accepted by Foundation.
    var quoted = false, escaped = false, comma = false
    for byte in data {
        if escaped { escaped = false }
        else if quoted && byte == 92 { escaped = true }
        else if byte == 34 { quoted.toggle(); comma = false }
        else if !quoted && byte > 32 {
            if comma && (byte == 93 || byte == 125) { throw invalid }
            comma = byte == 44
        }
    }
    return raw
}

private func organizationObject(_ data: Data) throws -> Object {
    try strictWireObject(data,allowLeadingSubjectMarker:true)
}

private func integer(_ value: Any?) -> Bool {
    guard let n = value as? NSNumber else { return false }
    return CFGetTypeID(n) != CFBooleanGetTypeID() && !["f","d"].contains(String(cString: n.objCType))
}

private func payload(_ data: Data) throws -> Object {
    struct Header: Decodable { let ok: Bool; let requestId: String }
    let root = try organizationObject(data)
    let header = try JSONDecoder().decode(Header.self, from: data)
    guard Set(root.keys) == ["ok", "requestId", "data"], header.ok, identifier(header.requestId),
          let content = root["data"] as? Object else { throw invalid }
    return content
}

public struct Organization: Sendable {
    public enum Action: String, Codable, Sendable, CaseIterable {
        case renameLabel, deleteLabel, addLabel, removeLabel, star, unstar, read, unread, archive, unarchive
        case trash, setCategory
        public var isFiling: Bool { self == .trash || self == .setCategory }
        public var catalogOnly: Bool { self == .renameLabel || self == .deleteLabel }
        public var requiresLabel: Bool { catalogOnly || self == .addLabel || self == .removeLabel }
    }
    public struct Label: Identifiable, Decodable, Sendable, Equatable {
        public let id, name: String
        let nameKey, revision: String
        var valid: Bool {
            identifier(id) && hashString(revision) && validName(name) &&
            exact(nameKey, name.lowercased(with: Locale(identifier: "und")))
        }
    }
    public static func validName(_ text: String) -> Bool {
        (1...48).contains(text.unicodeScalars.count) && text.utf8.count <= 96 &&
        exact(text, text.precomposedStringWithCanonicalMapping) &&
        text.utf8.first != 32 && text.utf8.last != 32 && !zip(text.utf8, text.utf8.dropFirst()).contains(where: { pair in pair.0 == 32 && pair.1 == 32 }) &&
        !text.unicodeScalars.contains { [.control, .format].contains($0.properties.generalCategory) ||
            ($0.properties.isWhitespace && $0.value != 32) }
    }

    struct Target: Codable, Equatable, Sendable {
        let entityKind, id, folder, addressId, domainId: String
        var key: String { entityKind + ":" + id }
        var fields: [String:String] {
            ["entityKind": entityKind, "id": id, "folder": folder, "addressId": addressId, "domainId": domainId]
        }
        var valid: Bool {
            guard identifier(addressId), identifier(domainId), id.utf8.allSatisfy({ $0 < 128 }),
                  id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil else { return false }
            if entityKind == "inbound" {
                return folder == "inbox" && id.hasPrefix("email:") && id.count > 6 &&
                    !id.dropFirst(6).lowercased().hasPrefix("email:")
            }
            return !id.lowercased().hasPrefix("email:") && ((entityKind == "message" && ["inbox","sent"].contains(folder))
                || (entityKind == "draft" && folder == "drafts"))
        }
    }

    public struct Item: Identifiable, Sendable, Equatable {
        let target: Target
        public var id: String { target.key }
        public let subject, addressEmail: String
        public let read, starred: Bool
        let archivedAt: String?
        public var archived: Bool { archivedAt != nil }
        public let labels: [Label]
        fileprivate(set) var revision: String?
        public fileprivate(set) var category: IdentityMail.Category?
        public fileprivate(set) var categoryOverride: IdentityMail.Category?
        fileprivate var filing: Filing?
        fileprivate var rawSubject: String?
        public var reviewSubject: String { rawSubject ?? subject }

        // The mailbox projects titles. Selection returns the stored subject.
        // Only the first filing preview can establish the original UTF-8 bytes.
        fileprivate func matchesFilingSubject(_ raw: String) -> Bool {
            guard raw.utf8.count <= 4096,
                  !raw.unicodeScalars.contains(where: { $0.properties.isBidiControl || $0.properties.generalCategory == .control })
            else { return false }
            if let rawSubject { return exact(rawSubject, raw) }
            if kind == "draft" {
                // ECMAScript trim after the control check above. U+200B is not whitespace.
                let edges = CharacterSet.whitespacesAndNewlines
                    .subtracting(CharacterSet(charactersIn: "\u{200b}"))
                    .union(CharacterSet(charactersIn: "\u{feff}"))
                let title = raw.trimmingCharacters(in: edges)
                return exact(title.isEmpty ? "未命名草稿" : title, subject)
            }
            return exact(kind == "inbound" && raw.isEmpty ? "(no subject)" : raw, subject)
        }
        public var folder: String { target.folder }
        public var kind: String { target.entityKind }
        public var reference: String { target.id }
        func allows(_ action: Action, label: Label?) -> Bool {
            switch action {
            case .star: !starred
            case .unstar: starred
            case .read: folder != "drafts" && !read
            case .unread: folder != "drafts" && read
            case .archive: folder == "inbox" && !archived
            case .unarchive: folder == "inbox" && archived
            case .addLabel: !labels.contains { $0.id == label?.id }
            case .removeLabel: labels.contains { $0.id == label?.id }
            default: false
            }
        }
    }

    public enum State: Sendable { case idle, loading, catalog, list, preview, review, submitting, confirmed, unknown, expired, changed, unavailable }
    public internal(set) var state: State = .idle
    public internal(set) var stamp = UUID()
    var owner: String?
    public var ownerID: String? { owner }
    public internal(set) var options: [IdentityCounts.Option] = []
    public internal(set) var address: IdentityCounts.Option?
    public internal(set) var scope: IdentityMail.Scope = .inbox
    public internal(set) var sourceCategory: IdentityMail.Category = .all
    public internal(set) var sourceLabel: Label?
    private var directory: VerifiedCollection.Directory?
    private var listedSource: Source?
    public internal(set) var labels: [Label] = []
    public internal(set) var rows: [Item] = []
    public internal(set) var selected: [Item] = []
    public internal(set) var review: Review?
    var cursor: String?
    var cursors = Set<String>()
    public var hasMore: Bool { cursor != nil }

    public struct Review: Identifiable, Sendable {
        public let id = UUID()
        public let action: Action
        public let label: Label?
        public let name: String?
        public let items: [Item]
        let owner: String
        public var category: IdentityMail.Category? { items.first?.filing?.category }
        public var sourceScope: IdentityMail.Scope? { items.first?.filing?.source.section }
        public var sourceCategory: IdentityMail.Category { items.first?.filing?.source.category ?? .all }
        public var sourceLabel: Label? { items.first?.filing?.source.label }
    }

    public func allows(_ action: Action, label: Label? = nil, name: String? = nil) -> Bool {
        guard !action.isFiling, selected.allSatisfy({ $0.filing == nil }),
              action.requiresLabel == (label != nil), label.map(labels.contains) ?? true,
              (action == .renameLabel) == (name != nil) else { return false }
        if let name, let label {
            let key = name.lowercased(with: Locale(identifier: "und"))
            return state == .catalog && Self.validName(name) && !exact(name, label.name) &&
                !labels.contains { $0.id != label.id && $0.nameKey == key }
        }
        if action.catalogOnly { return state == .catalog }
        return state == .preview && (1...8).contains(selected.count) &&
            selected.allSatisfy { $0.revision != nil && $0.allows(action, label: label) }
    }

    mutating func checkDirectory(_ data: Data) throws {
        let root = try organizationObject(data)
        guard let fields = root["data"] as? Object, let domains = fields["domains"] as? [Object],
              let addresses = fields["addresses"] as? [Object],
              (domains + addresses).allSatisfy({ identifier($0["id"] as? String ?? "") &&
                  identifier($0["owner_user_id"] as? String ?? "") }),
              addresses.allSatisfy({ identifier($0["domain_id"] as? String ?? "") }) else { throw invalid }
        let directory = try VerifiedCollection.Directory(data)
        guard identifier(directory.owner), owner == nil || owner == directory.owner else { throw invalid }
        let current = directory.options.filter { $0.kind == .address && $0.name.utf8.allSatisfy { $0 < 128 } }
        if let address {
            guard current.contains(address), address.owner == directory.owner,
                  scope.isCollection || directory.permits(address, receiving: scope == .inbox || scope == .archive),
                  selected.allSatisfy({ directory.permits(address, receiving: $0.folder == "inbox") })
            else { throw invalid }
        }
        owner = directory.owner
        options = current
        self.directory = directory
    }

    mutating func receiveList(_ data: Data) throws {
        struct Message: Decodable {
            struct Link: Decodable { let id, name: String }
            let ownerUserId, entityKind, id, folder, source, subject, sentAt: String
            let read, starred: Bool
            let archivedAt, deletedAt, quarantinedAt, senderAddressId, recipientAddressId, envelopeRecipient: String?
            let fromEmail, toEmail: String
            let inboxCategory, inboxCategoryOverride: String?
            let userLabels: [Link]
        }
        struct Page: Decodable {
            struct Filter: Decodable { let kind, id: String }
            let section, folder, filter, category, query: String
            let identityFilter: Filter
            let hasMore: Bool
            let limit: Int
            let nextCursor: String?
            let messages: [Message]
        }
        let content = try payload(data)
        guard let address, let directory, let source = verifiedSource,
              listedSource == nil || listedSource == source,
              let raw = content["page"] as? Object, source.matchesLabel(raw["labelId"]),
              let identity = raw["identityFilter"] as? Object, Set(identity.keys) == ["kind","id"],
              let messages = raw["messages"] as? [Object], integer(raw["limit"]), raw["deliveryStatus"] is NSNull,
              raw.keys.contains("nextCursor") else { throw invalid }
        struct Pages: Decodable { let page: Page }
        let page = try JSONDecoder().decode(Envelope<Pages>.self, from: data).data.page
        guard page.folder == scope.rawValue, page.section == page.folder, page.filter == "all",
              page.query.isEmpty, page.category == sourceCategory.rawValue, page.identityFilter.kind == "address",
              exact(page.identityFilter.id, address.key), page.limit == 20, page.messages.count <= 20,
              page.hasMore == (page.nextCursor != nil),
              page.nextCursor.map({ page.messages.count == 20 && !cursors.contains($0) &&
                  $0.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil }) ?? true else { throw invalid }
        var seen = Set(rows.map(\.id))
        let additions = try zip(page.messages, messages).map { m, fields in
            let inbox = m.folder == "inbox"
            let target = Target(entityKind: m.entityKind, id: m.id, folder: m.folder,
                                addressId: address.key, domainId: address.domainID)
            guard target.valid, seen.insert(target.key).inserted, identifier(m.ownerUserId), m.ownerUserId == owner,
                  directory.permits(address, receiving: inbox),
                  !inbox || m.senderAddressId == nil, inbox || m.recipientAddressId == nil,
                  m.source == (m.entityKind == "inbound" ? "inbound" : "workspace"),
                  exact((inbox ? m.recipientAddressId : m.senderAddressId) ?? "", address.key),
                  exact(inbox ? m.toEmail : m.fromEmail, address.name),
                  m.entityKind == "inbound" ? exact(m.envelopeRecipient ?? "", address.name) : m.envelopeRecipient == nil,
                  m.deletedAt == nil, m.quarantinedAt == nil,
                  m.folder == "drafts" ? m.archivedAt == nil : fields.keys.contains("archivedAt"),
                  m.archivedAt.map({ canonicalDate($0) != nil }) ?? true,
                  m.folder != "drafts" || m.read, canonicalDate(m.sentAt) != nil, m.subject.utf8.count <= 4096,
                  !m.subject.unicodeScalars.contains(where: { $0.properties.isBidiControl || $0.properties.generalCategory == .control }),
                  Set(m.userLabels.map(\.id)).count == m.userLabels.count else { throw invalid }
            let links = try m.userLabels.map { link in
                guard let label = labels.first(where: { exact($0.id, link.id) && exact($0.name, link.name) })
                else { throw invalid }
                return label
            }
            var item = Item(target: target, subject: m.subject, addressEmail: address.name, read: m.read,
                            starred: m.starred, archivedAt: m.archivedAt, labels: links, revision: nil)
            // Mailbox includes categories even on archived Inbox rows. The filing
            // projection exposes them only while the underlying row is in Inbox.
            if inbox, m.inboxCategory != nil || m.inboxCategoryOverride != nil {
                guard let raw = m.inboxCategory, let effective = IdentityMail.Category(rawValue: raw),
                      effective != .all, fields.keys.contains("inboxCategoryOverride"),
                      m.inboxCategoryOverride == nil || m.inboxCategoryOverride == raw else { throw invalid }
                if !item.archived {
                    item.category = effective
                    item.categoryOverride = m.inboxCategoryOverride == nil ? nil : effective
                }
            } else if !inbox, m.inboxCategory != nil || m.inboxCategoryOverride != nil { throw invalid }
            guard source.contains(item) else { throw invalid }
            return item
        }
        listedSource = source
        rows += additions
        cursor = page.nextCursor
        if let cursor { cursors.insert(cursor) }
    }

    func selectionBody() throws -> Data {
        guard let owner, (1...8).contains(selected.count), Set(selected.map(\.id)).count == selected.count,
              selected.allSatisfy({ item in item.filing == nil && rows.contains { $0.target == item.target } }) else { throw invalid }
        return try JSONSerialization.data(withJSONObject: ["ownerUserId":owner, "targets":selected.map(\.target.fields)])
    }

    mutating func receive(_ data: Data, initial: Bool = false) throws {
        try receive(data, initial: initial, filing: nil)
    }

    private mutating func receive(_ data: Data, initial: Bool, filing: Filing?) throws {
        struct Preview: Decodable {
            struct Row: Decodable {
                let entityKind, id, folder, addressId, domainId, addressEmail, subject, revision: String
                let read, starred: Bool
                let archivedAt: String?
                let labelIds: [String]
                let inboxCategory, inboxCategoryOverride: String?
            }
            let version: Int
            let ownerUserId: String
            let labels: [Label]
            let items: [Row]
        }
        let raw = try payload(data)
        var keys: Set<String> = ["version","ownerUserId","labels","items"]
        var fields: Set<String> = ["entityKind","id","folder","addressId","domainId","addressEmail",
                                   "subject","revision","read","starred","archivedAt","labelIds"]
        if let filing {
            keys.formUnion(["action","category","scope"])
            fields.formUnion(["inboxCategory","inboxCategoryOverride"])
            guard filing.matches(raw) else { throw invalid }
        } else if selected.contains(where: { $0.filing != nil }) { throw invalid }
        guard Set(raw.keys) == keys, integer(raw["version"]),
              let entries = raw["labels"] as? [Object], entries.count <= 100,
              entries.allSatisfy({ Set($0.keys) == ["id","name","nameKey","revision"] }),
              let items = raw["items"] as? [Object], items.count == selected.count, items.count <= 8,
              items.allSatisfy({ Set($0.keys) == fields }) else { throw invalid }
        let preview = try JSONDecoder().decode(Envelope<Preview>.self, from: data).data
        guard preview.version == 1, identifier(preview.ownerUserId), owner == preview.ownerUserId, preview.labels.allSatisfy(\.valid),
              Set(preview.labels.map(\.id)).count == entries.count,
              Set(preview.labels.map(\.nameKey)).count == entries.count,
              initial ? selected.isEmpty : labels == preview.labels else { throw invalid }
        let verified = try zip(selected, preview.items).map { item, echo in
            guard exact(echo.id, item.target.id), echo.entityKind == item.target.entityKind, echo.folder == item.folder,
                  exact(echo.addressId, item.target.addressId), exact(echo.domainId, item.target.domainId),
                  exact(echo.addressEmail, item.addressEmail),
                  filing == nil ? exact(echo.subject, item.subject) : item.matchesFilingSubject(echo.subject),
                  echo.read == item.read, echo.starred == item.starred, echo.archivedAt == item.archivedAt,
                  echo.labelIds.allSatisfy(identifier), echo.labelIds.count == item.labels.count, Set(echo.labelIds) == Set(item.labels.map(\.id)),
                  hashString(echo.revision), item.revision == nil || item.revision == echo.revision else { throw invalid }
            if filing != nil {
                guard echo.inboxCategory == item.category?.rawValue,
                      echo.inboxCategoryOverride == item.categoryOverride?.rawValue,
                      echo.labelIds == item.labels.map(\.id).sorted() else { throw invalid }
            }
            var updated = item
            updated.revision = echo.revision
            updated.filing = filing
            updated.rawSubject = filing == nil ? nil : echo.subject
            return updated
        }
        labels = preview.labels
        selected = verified
    }
}

extension Organization {
    // A filing selection is bound to the exact mailbox view, unlike the
    // original organization actions. Keep both revision domains separate.
    fileprivate struct Source: Sendable, Equatable {
        let address: IdentityCounts.Option
        let section: IdentityMail.Scope
        let category: IdentityMail.Category
        let label: Label?

        func matchesLabel(_ value: Any?) -> Bool {
            guard let label else { return value is NSNull }
            return exact(value as? String ?? "", label.id)
        }

        func contains(_ row: Item) -> Bool {
            guard row.target.valid, row.target.addressId == address.key, row.target.domainId == address.domainID,
                  exact(row.addressEmail, address.name) else { return false }
            switch section {
            case .inbox:
                return row.folder == "inbox" && !row.archived && (category == .all || row.category == category)
            case .archive: return row.folder == "inbox" && row.archived
            case .sent, .drafts: return row.folder == section.rawValue
            case .starred: return row.starred
            case .label: return row.labels.contains { $0 == label }
            case .unread: return false
            }
        }
    }

    private var verifiedSource: Source? {
        guard let address, let owner, address.owner == owner, options.contains(address), scope != .unread,
              scope == .inbox || sourceCategory == .all, (scope == .label) == (sourceLabel != nil),
              sourceLabel.map(labels.contains) ?? true else { return nil }
        return Source(address: address, section: scope, category: sourceCategory, label: sourceLabel)
    }

    fileprivate struct Filing: Sendable, Equatable {
        let source: Source
        let action: Action
        let category: IdentityMail.Category?
        let order: [String]

        func matches(_ raw: Object) -> Bool {
            guard raw["action"] as? String == action.rawValue, let scope = raw["scope"] as? Object,
                  Set(scope.keys) == ["section","category","labelId"],
                  scope["section"] as? String == source.section.rawValue,
                  scope["category"] as? String == source.category.rawValue,
                  source.matchesLabel(scope["labelId"]) else { return false }
            if let category { return raw["category"] as? String == category.rawValue }
            return raw["category"] is NSNull
        }

        func permits(_ item: Item) -> Bool {
            guard source.contains(item), item.folder != "inbox" || item.archived || item.category != nil else {
                return false
            }
            switch action {
            case .trash: return category == nil && !item.reference.contains(".")
            case .setCategory:
                return source.section == .inbox && category != .all && item.categoryOverride != category
            default: return false
            }
        }

        func request(_ items: [Item], operation: String?) throws -> Data {
            guard let owner = source.address.owner, identifier(owner), (1...8).contains(items.count),
                  items.map(\.id) == order, Set(order).count == items.count, items.allSatisfy(permits) else { throw invalid }
            // Schema 52 binds the actual request octets, including member order.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            func quote(_ value: String?) throws -> String {
                String(decoding: try encoder.encode(value), as: UTF8.self)
            }
            let targets = try items.map { item in
                let t = item.target
                var target = try "{\"entityKind\":\(quote(t.entityKind)),\"id\":\(quote(t.id)),\"folder\":\(quote(t.folder))," +
                    "\"addressId\":\(quote(t.addressId)),\"domainId\":\(quote(t.domainId)),\"addressEmail\":\(quote(item.addressEmail))"
                if operation != nil {
                    guard item.filing == self, item.rawSubject != nil,
                          let revision = item.revision, hashString(revision) else { throw invalid }
                    target += ",\"revision\":\(try quote(revision))"
                }
                return target + "}"
            }.joined(separator: ",")
            var body = try "{\"ownerUserId\":\(quote(owner)),\"action\":\(quote(action.rawValue)),\"category\":\(quote(category?.rawValue))," +
                "\"scope\":{\"section\":\(quote(source.section.rawValue)),\"category\":\(quote(source.category.rawValue))," +
                "\"labelId\":\(quote(source.label?.id))},\"targets\":[\(targets)]"
            if let operation { body += ",\"operationId\":\(try quote(operation))" }
            body += "}"
            guard body.utf8.count <= 32_768 else { throw invalid }
            return Data(body.utf8)
        }
    }

    private func intent(_ action: Action, _ category: IdentityMail.Category?) -> Filing? {
        guard let source = verifiedSource, source == listedSource, let directory,
              (1...8).contains(selected.count), Set(selected.map(\.id)).count == selected.count else { return nil }
        let intent = Filing(source: source, action: action, category: category, order: selected.map(\.id))
        let repeated = selected[0].revision != nil
        for item in selected {
            guard intent.permits(item), directory.permits(source.address, receiving: item.folder == "inbox"),
                  item.filing == (repeated ? intent : nil), (item.revision != nil) == repeated,
                  (item.rawSubject != nil) == repeated,
                  let original = rows.first(where: { $0.id == item.id }) else { return nil }
            var summary = item
            summary.filing = nil
            summary.rawSubject = nil
            summary.revision = nil
            guard summary == original, exact(summary.subject, original.subject) else { return nil }
        }
        return intent
    }

    public func canFile(_ action: Action, category: IdentityMail.Category?) -> Bool {
        state == .list && intent(action, category) != nil
    }

    func filingSelection(_ action: Action, category: IdentityMail.Category?) throws -> Data {
        guard let filing = intent(action, category) else { throw invalid }
        return try filing.request(selected, operation: nil)
    }

    mutating func receiveFiling(_ data: Data, action: Action, category: IdentityMail.Category?) throws -> Review {
        guard let owner, let filing = intent(action, category) else { throw invalid }
        try receive(data, initial: false, filing: filing)
        return Review(action: action, label: nil, name: nil, items: selected, owner: owner)
    }
}

extension Organization.Review {
    func command(operation: String) throws -> (Data, OrganizationProof) {
        if action.isFiling {
            guard label == nil, name == nil, let intent = items.first?.filing, intent.action == action,
                  intent.source.address.owner == owner else { throw invalid }
            let body = try intent.request(items, operation: operation)
            let digest = SHA256.hash(data: body).map { String(format:"%02x",$0) }.joined()
            let proof = OrganizationProof(operation: operation, digest: digest, action: action, affected: items.count)
            guard proof.valid else { throw invalid }
            return (body, proof)
        }
        guard items.allSatisfy({ $0.filing == nil }) else { throw invalid }
        let keys: [[String]] = try items.map { item in
            guard let revision = item.revision, hashString(revision) else { throw invalid }
            let t = item.target
            return [t.entityKind,t.id,t.folder,t.addressId,t.domainId,revision]
        }
        let targets = zip(items, keys).map { item, key in item.target.fields.merging(["revision":key[5]]) { _,v in v } }
        let row: Object = ["operationId":operation, "ownerUserId":owner, "action":action.rawValue,
                           "labelId":label?.id as Any, "labelRevision":label?.revision as Any,
                           "name":name as Any, "targets":targets]
        let fields: [Any] = ["organization-v1",operation,owner,action.rawValue,label?.id as Any,
                             label?.revision as Any,name as Any,keys]
        // All free text is NFC and excludes controls and formats. Keep the
        // same array ordering and unescaped slashes as Web JSON.stringify.
        let canonical = try JSONSerialization.data(withJSONObject: fields, options: .withoutEscapingSlashes)
        let digest = SHA256.hash(data: canonical).map { String(format:"%02x",$0) }.joined()
        let proof = OrganizationProof(operation: operation, digest: digest, action: action,
                                      affected: action.catalogOnly ? 1 : items.count)
        let body = try JSONSerialization.data(withJSONObject: row)
        guard proof.valid, body.count <= 32768 else { throw invalid }
        return (body,proof)
    }
}

struct OrganizationProof: LedgerProof {
    static let namespace = "OrganizationReceipt-v1"
    static let fixture = "--fixture-organization"
    let operation, digest: String
    let action: Organization.Action
    let affected: Int
    private var issued: Int { Int(operation.prefix(10)) ?? 0 }
    var expires: Int { issued + 86400 }
    var valid: Bool {
        operation.wholeMatch(of: #/[0-9]{10}\.[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}/#) != nil &&
            hashString(digest) && (1...8).contains(affected) && (!action.catalogOnly || affected == 1)
    }

    static func decodeStored(_ data: Data) throws -> Self {
        guard data.count <= 4096 else { throw invalid }
        let fields = try organizationObject(data)
        guard Set(fields.keys) == ["operation","digest","action","affected"], integer(fields["affected"])
        else { throw invalid }
        let proof = try JSONDecoder().decode(Self.self, from: data)
        guard proof.valid else { throw invalid }
        return proof
    }

    static func conflict(_ data: Data) -> Bool {
        guard let root = try? organizationObject(data), Set(root.keys) == ["ok","requestId","error"],
              let id = root["requestId"] as? String, identifier(id),
              let ok = root["ok"] as? NSNumber, CFGetTypeID(ok) == CFBooleanGetTypeID(), !ok.boolValue,
              let error = root["error"] as? [String:String], Set(error.keys) == ["code","message"],
              error["code"] == "ORGANIZATION_CONFLICT",
              error["message"] == "标签、邮件、身份或操作已变更，请重新检查。" else { return false }
        return true
    }

    func confirms(_ data: Data, owner: String, now: Int = Int(Date().timeIntervalSince1970)) -> Bool {
        struct Receipt: Decodable {
            let version, affected, expiresAt: Int
            let ownerUserId, outcome, operationId, action, requestSha256, committedAt: String
        }
        struct Operation: Decodable { let operation: Receipt }
        guard valid, now >= issued - 60, now < expires, let raw = try? payload(data),
              raw.count == 1, let entry = raw["operation"] as? Object,
              Set(entry.keys) == ["version","ownerUserId","outcome","operationId","action","requestSha256",
                                  "committedAt","affected","expiresAt"],
              integer(entry["version"]), integer(entry["affected"]), integer(entry["expiresAt"]),
              let receipt = try? JSONDecoder().decode(Envelope<Operation>.self, from: data).data.operation,
              let time = canonicalDate(receipt.committedAt)?.timeIntervalSince1970,
              time >= Double(issued-60), time <= Double(now+60), time < Double(expires) else { return false }
        return receipt.version == 1 && receipt.outcome == "committed" && receipt.operationId == operation &&
            exact(receipt.ownerUserId, owner) && receipt.requestSha256 == digest && receipt.affected == affected &&
            receipt.action == action.rawValue && receipt.expiresAt == expires
    }
}
#endif
