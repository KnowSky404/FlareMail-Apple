#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Read-only projection, separate from the actionable Owner-wide reader.
public struct IdentityMail: Sendable {
    public enum Category: String, CaseIterable, Sendable {
        case all, primary, transactions, security, updates, subscriptions, promotions
    }

    public enum Scope: String, CaseIterable, Sendable {
        case inbox, unread, archive, sent, drafts, starred, label
        var isCollection: Bool { self == .starred || self == .label }
        var folder: String { self == .unread ? "inbox" : rawValue }
        var filter: String { self == .unread ? "unread" : "all" }
    }

    public struct Row: Sendable, Identifiable {
        public let id, subject: String
        public let date: Date
        public let labels: [MailCollection.Label]
        public let read: Bool
        public let origin: MailCollection.Row.Folder?
        let token = UUID()
        let pageStamp: UUID
        let target: MailCollection.Target?
        let proofScope: ActiveSearchScope?
        var compositionSource: Composition.Source?
        public var canCompose: Bool { compositionSource != nil }
        public var isDraft: Bool { compositionSource?.target.folder == "drafts" }
        public var canReadText: Bool { target != nil }
    }

    public struct Reading: Sendable {
        public let row: Row
        public internal(set) var text: String?
        public internal(set) var failed = false
        let stamp = UUID()
    }

    public internal(set) var reading: Reading?
    var attempted = Set<UUID>()

    public func canVerify(_ row: Row) -> Bool {
        criteria != nil && !loading && !failed && reading == nil && row.proofScope != nil &&
            !attempted.contains(row.token) && row.pageStamp == stamp
    }

    public enum Action: Sendable {
        case reload, clear, category(Category), search(MailboxSearchForm), subset(MailCollection.Filter)
    }
    public static func canSearch(_ form: MailboxSearchForm) -> Bool {
        guard let query = form.query else { return false }
        return !query.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }
    }

    var requiresTypedPage: Bool { criteria != nil || scope.isCollection }
    public let label: MailCollection.Label?
    public let subset: MailCollection.Filter
    public let criteria: MailboxSearchForm?
    public var query: String { criteria?.query ?? "" }
    public let scope: Scope
    public let category: Category
    public private(set) var rows: [Row] = []
    public internal(set) var loading = false
    public internal(set) var failed = false
    public var hasMore: Bool { cursor != nil }
    let stamp = UUID()
    private(set) var cursor: String?
    private var cursors: Set<String> = []

    init(scope: Scope, category: Category, criteria: MailboxSearchForm? = nil,
         label: MailCollection.Label? = nil, subset: MailCollection.Filter = .all) {
        self.label = label
        self.subset = subset
        self.criteria = criteria
        self.scope = scope
        self.category = category
    }

    private struct Envelope: Decodable {
        struct Payload: Decodable { let page: Page }
        let ok: Bool
        let data: Payload
    }

    private struct Page: Decodable {
        struct Filter: Decodable { let kind: IdentityCounts.Kind; let id: String }
        let folder, filter, category, query: String
        let identityFilter: Filter
        let messages: [Message]
        let limit: Int
        let hasMore: Bool
        let nextCursor: String?
        let deliveryStatus: Null
        struct Null: Decodable {
            init(from decoder: Decoder) throws {
                guard try decoder.singleValueContainer().decodeNil() else { throw PREPasswordSession.Failure.invalidResponse }
            }
        }
    }

    // Decode the additional mandatory scope separately to preserve unsearched legacy pages.
    private struct Typed: Decodable {
        struct Payload: Decodable {
            struct Scope: Decodable {
                let section: String
                struct LabelEcho: Decodable {
                    let id: String?
                    init(from decoder: Decoder) throws {
                        let field = try decoder.singleValueContainer()
                        id = field.decodeNil() ? nil : try field.decode(String.self)
                    }
                }
                let labelId: LabelEcho
            }
            let page: Scope
        }
        let data: Payload
    }

    private struct Message: Decodable {
        let ownerUserId, entityKind, body: String?
        let userLabels: [MailCollection.Label]?
        let inboxCategory, messageId, envelopeRecipient: String?
        let source, folder, subject, id, sentAt: String
        let recipientAddressId, senderAddressId, archivedAt, deliveryStatus, deletedAt, quarantinedAt: String?
        let read: Bool

        // These proof-only fields must not invalidate a legacy summary.
        struct Hint<Value: Decodable>: Decodable {
            let value: Value?
            init(from decoder: Decoder) { value = try? Value(from: decoder) }
        }
        let starred: Hint<Bool>?
        let toEmail, fromEmail: Hint<String>?

        func searchScope(_ page: IdentityMail, option: IdentityCounts.Option,
                         names: [String: String], addresses: Set<String>) -> ActiveSearchScope? {
            let inbox = page.scope.folder == "inbox"
            guard page.criteria != nil, page.scope != .archive, !page.scope.isCollection,
                  let address = inbox ? recipientAddressId : senderAddressId,
                  let saved = names[address],
                  let mailbox = (inbox ? toEmail : fromEmail)?.value,
                  saved.utf8.elementsEqual(mailbox.utf8),
                  source != "inbound" || envelopeRecipient?.utf8.elementsEqual(saved.utf8) == true,
                  !inbox || source != "workspace" || (senderAddressId == nil && envelopeRecipient == nil),
                  let starred = starred?.value
            else { return nil }
            return ActiveSearchScope(identity: option, addresses: addresses, page: page, source: source,
                                     id: id, address: address, subject: subject, sentAt: sentAt,
                                     read: read, starred: starred, deliveryStatus: deliveryStatus)
        }

        // Neither cross-folder section grants a text, proof or action target.
        private func collectionOrigin(_ page: IdentityMail, names: [String: String]) throws -> MailCollection.Row.Folder {
            let invalid = PREPasswordSession.Failure.invalidResponse
            guard let isStarred = starred?.value else { throw invalid }
            if page.scope == .label {
                guard let label = page.label, let userLabels,
                      userLabels.contains(where: { $0.id == label.id && $0.name.utf8.elementsEqual(label.name.utf8) }),
                      page.subset != .unread || (!read && folder != "drafts"),
                      page.subset != .starred || isStarred else { throw invalid }
            } else if !isStarred { throw invalid }
            if source == "inbound" {
                guard id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil else { throw invalid }
            } else {
                guard source == "workspace", id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil,
                      envelopeRecipient == nil else { throw invalid }
            }
            if folder == "inbox" {
                guard senderAddressId == nil, deliveryStatus == nil, let recipientAddressId,
                      let saved = names[recipientAddressId], toEmail?.value?.utf8.elementsEqual(saved.utf8) == true,
                      source != "inbound" || envelopeRecipient?.utf8.elementsEqual(saved.utf8) == true
                else { throw invalid }
                guard let archivedAt else { return .inbox }
                guard MailSummaryTimestamp.parse(archivedAt) != nil else { throw invalid }
                return .archive
            }
            guard source == "workspace", recipientAddressId == nil, archivedAt == nil,
                  let senderAddressId, let saved = names[senderAddressId],
                  fromEmail?.value?.utf8.elementsEqual(saved.utf8) == true else { throw invalid }
            if folder == "drafts", deliveryStatus == "draft", read { return .drafts }
            guard folder == "sent", deliveryStatus != "draft" else { throw invalid }
            return .sent
        }

        func project(_ page: IdentityMail, addresses: Set<String>, names: [String: String], typedOwner: String?,
                     proof: ActiveSearchScope?) throws -> Row {
            let scope = page.scope
            let invalid = PREPasswordSession.Failure.invalidResponse
            guard id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil,
                  subject.utf8.count <= 4096, let date = MailSummaryTimestamp.parse(sentAt),
                  deletedAt == nil, quarantinedAt == nil else { throw invalid }
            let target: MailCollection.Target?
            var origin: MailCollection.Row.Folder?
            switch scope {
            case .starred, .label:
                guard typedOwner != nil, proof == nil else { throw invalid }
                origin = try collectionOrigin(page, names: names)
                target = nil
            case .inbox, .archive, .unread:
                guard folder == "inbox", let recipientAddressId, recipientAddressId.utf8.allSatisfy({ $0 < 128 }),
                      addresses.contains(recipientAddressId),
                      source == "workspace" || (source == "inbound" && id.hasPrefix("email:") && id.count > 6),
                      scope != .unread || !read else { throw invalid }
                if scope == .archive {
                    guard let archivedAt, MailSummaryTimestamp.parse(archivedAt) != nil else { throw invalid }
                } else if archivedAt != nil { throw invalid }
                target = .inboundSnapshot(id: id, folder: folder, source: source, sentAt: sentAt, messageId: messageId,
                                          envelopeRecipient: envelopeRecipient, recipientAddressId: recipientAddressId)
            case .sent, .drafts:
                guard folder == scope.folder, source == "workspace", archivedAt == nil,
                      let senderAddressId, senderAddressId.utf8.allSatisfy({ $0 < 128 }),
                      addresses.contains(senderAddressId),
                      (deliveryStatus == "draft") == (scope == .drafts) else { throw invalid }
                if scope == .drafts, let draft = ActiveDraft.collectionSnapshot(
                    id: id, subject: subject, sentAt: sentAt, folder: folder, source: source, deliveryStatus: deliveryStatus
                ) {
                    target = .draft(draft, senderID: senderAddressId)
                } else { target = nil }
            }
            var labels: [MailCollection.Label] = []
            if let typedOwner {
                let kind = source == "inbound" ? "inbound" : folder == "drafts" ? "draft" : "message"
                guard ownerUserId == typedOwner, entityKind == kind, body == "",
                      let userLabels, MailCollection.Label.validSet(userLabels)
                else { throw invalid }
                labels = userLabels
            }
            // A draft and a workspace message can share the same public ID.
            let namespace = origin == .drafts ? "draft" : source
            return .init(id: namespace + ":" + id, subject: subject, date: date, labels: labels,
                         read: read, origin: origin, pageStamp: page.stamp,
                         target: typedOwner == nil ? target : nil, proofScope: proof)
        }
    }

    // The typed decoder has already validated JSON syntax. Inspect only key
    // tokens, never materializing unrelated legacy values such as blind copies.
    private func uniqueObjectKeys(_ data: Data) -> Bool {
        guard data.count <= 512*1024, !data.contains(0) else { return false }
        var stack = [Set<String>]()
        var start: Int?, last: Range<Int>?, escaped = false
        for i in data.indices {
            let byte = data[i]
            if let begin = start {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { last = begin..<(i+1); start = nil }
            } else if byte == 34 { start = i }
            else if byte == 123 { stack.append([]); if stack.count > 24 { return false } }
            else if byte == 125 { guard stack.popLast() != nil else { return false } }
            else if byte == 58 {
                guard !stack.isEmpty, let last,
                      let key = try? JSONDecoder().decode(String.self,from:data.subdata(in:last)),
                      key.utf8.allSatisfy({ $0 < 128 }), stack[stack.count-1].insert(key).inserted else { return false }
            }
        }
        return stack.isEmpty && start == nil
    }

    mutating func receive(_ data: Data, option: IdentityCounts.Option, directory: IdentityCounts) throws {
        let addresses = directory.addressKeys(for: option)
        let names = Dictionary(uniqueKeysWithValues: directory.options.compactMap { item -> (String, String)? in
            guard item.kind == .address, item.domainID == option.domainID, item.owner == option.owner,
                  addresses.contains(item.key) else { return nil }
            return (item.key, item.name)
        })
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        let page = envelope.data.page
        if requiresTypedPage {
            let typed = try JSONDecoder().decode(Typed.self, from: data)
            guard option.owner != nil, directory.options.contains(option), criteria == nil || !query.isEmpty,
                  typed.data.page.section == scope.folder, typed.data.page.labelId.id == label?.id,
                  scope == .label ? (label?.valid == true && category == .all) : (label == nil && subset == .all)
            else { throw PREPasswordSession.Failure.invalidResponse }
        }
        guard envelope.ok, page.identityFilter.kind == option.kind, page.identityFilter.id == option.key,
              page.folder == scope.folder, page.filter == (scope == .label ? subset.rawValue : scope.filter), page.category == category.rawValue, page.query.utf8.elementsEqual(query.utf8),
              category == .all || page.messages.allSatisfy({ $0.inboxCategory == category.rawValue }),
              page.limit == 20, page.messages.count <= 20, page.hasMore == (page.nextCursor != nil),
              !page.hasMore || !page.messages.isEmpty,
              page.nextCursor.map({ !cursors.contains($0) && $0.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil }) ?? true
        else { throw PREPasswordSession.Failure.invalidResponse }
        // An old mailbox page remains readable, but cannot supply a composition target.
        let scopeEcho = try? JSONDecoder().decode(Typed.self, from:data).data.page
        let eligible = !requiresTypedPage && [.inbox,.archive,.sent,.drafts].contains(scope) &&
            option.kind == .address && directory.options.contains(option) &&
            scopeEcho?.section == scope.folder && scopeEcho?.labelId.id == nil &&
            uniqueObjectKeys(data) &&
            page.identityFilter.id.utf8.elementsEqual(option.key.utf8)
        let combined = rows + (try page.messages.map { message in
            var row = try message.project(self, addresses: addresses, names: names, typedOwner: requiresTypedPage ? option.owner : nil,
                                          proof: message.searchScope(self, option: option, names: names, addresses: addresses))
            if eligible, let owner = option.owner, let echoed = message.ownerUserId, echoed.utf8.elementsEqual(owner.utf8),
               let kind = message.entityKind, message.body == "",
               (message.source == "inbound") == (kind == "inbound"),
               let address = message.folder == "inbox" ? message.recipientAddressId : message.senderAddressId,
               address.utf8.elementsEqual(option.key.utf8),
               let email = (message.folder == "inbox" ? message.toEmail : message.fromEmail)?.value,
               email.utf8.elementsEqual(option.name.utf8),
               kind != "inbound" || message.envelopeRecipient?.utf8.elementsEqual(email.utf8) == true {
                let target = Organization.Target(entityKind: kind,id: message.id,folder: message.folder,
                                                 addressId: address,domainId: option.domainID)
                if target.valid {
                    row.compositionSource = .init(target: target, owner: owner, option: option, subject: message.subject,
                        date: message.sentAt, archive: message.archivedAt, messageID: message.messageId,
                        token: row.token, page: stamp)
                }
            }
            return row
        })
        if requiresTypedPage {
            var labels: [String: MailCollection.Label] = [:]
            for label in combined.flatMap(\.labels) {
                guard labels[label.id]?.name.utf8.elementsEqual(label.name.utf8) ?? true
                else { throw PREPasswordSession.Failure.invalidResponse }
                labels[label.id] = label
            }
            guard MailCollection.Label.validSet(Array(labels.values)) else { throw PREPasswordSession.Failure.invalidResponse }
        }
        guard Set(combined.map(\.id)).count == combined.count else { throw PREPasswordSession.Failure.invalidResponse }
        rows = combined
        cursor = page.nextCursor
        if let cursor { cursors.insert(cursor) }
    }
}
#endif
