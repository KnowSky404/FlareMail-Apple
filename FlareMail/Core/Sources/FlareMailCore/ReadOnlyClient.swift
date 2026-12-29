import Foundation

/// No live executor or credential storage is provided. A future integration must
/// use an approved native flow, bind authorization to this origin and reject redirects.
public actor ReadOnlyClient {
    public enum Failure: Error, Equatable {
        case authorizationRequired, authorizationDenied, unsupported, retryableFailure
        case invalidOrigin, invalidMessageID, notFound, unexpectedStatus(Int), invalidResponse
        case attentionUnavailable
        case cancelled, transportFailure
    }

    public enum Capability: Hashable, Sendable {
        case mailbox, inboundDetail, sentBody
    }

    /// Synthetic native authorization outcome. No Web session or credential is decoded here.
    public enum Session: Sendable {
        case unsupported, signedOut, denied
        case authorized(origin: URL, ownerID: String, capabilities: Set<Capability>, expiresAt: Date)
    }

    public enum Mailbox: String, Decodable, Sendable {
        case inbox, sent, archive
    }

    /// A single value binds pagination, reader routes and action reviews to both criteria.
    public struct MailboxFilter: Hashable, Sendable {
        private enum Option: String, Sendable {
            case all, unread, starred, attention
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            case queued, submitting, submitted, sent, delivered, delayed, bounced, failed, complained, suppressed
            #endif
        }

        private let option: Option
        private init(_ option: Option) { self.option = option }
        public init?(rawValue: String) {
            guard let option = Option(rawValue: rawValue) else { return nil }
            self.init(option)
        }

        /// The wire option only. Category is a separate query parameter.
        public var rawValue: String { option.rawValue }
        public var subset: Self { Self(option) }

        public static let all = Self(.all)
        public static let unread = Self(.unread)
        public static let starred = Self(.starred)
        public static let attention = Self(.attention)

        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        public static let queued = Self(.queued)
        public static let submitting = Self(.submitting)
        public static let submitted = Self(.submitted)
        public static let sent = Self(.sent)
        public static let delivered = Self(.delivered)
        public static let delayed = Self(.delayed)
        public static let bounced = Self(.bounced)
        public static let failed = Self(.failed)
        public static let complained = Self(.complained)
        public static let suppressed = Self(.suppressed)

        public private(set) var category: IdentityMail.Category = .all
        public func withCategory(_ category: IdentityMail.Category) -> Self {
            var copy = self
            copy.category = category
            return copy
        }

        var sentStatus: SentMetadata.Status? { SentMetadata.Status(rawValue: rawValue) }
        var requiresEcho: Bool { category != .all || sentStatus != nil }
        #endif

        func isSupported(in folder: Mailbox) -> Bool {
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            if category != .all && folder != .inbox { return false }
            if sentStatus != nil { return folder == .sent }
            #endif
            return switch (folder, option) {
            case (.sent, .all), (.sent, .attention), (.inbox, .all), (.inbox, .starred),
                 (.inbox, .unread), (.archive, .all), (.archive, .starred), (.archive, .unread): true
            default: false
            }
        }
    }

    public struct Summary: Decodable, Sendable {
        public enum Source: String, Decodable, Sendable { case inbound, workspace }
        public let source: Source
        public let folder: Mailbox
        public let id, fromName, fromEmail, toEmail, subject, preview, sentAt: String
        public fileprivate(set) var read: Bool
        public let starred: Bool?
        let archivedAt: String?
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        let userLabels: [MailCollection.Label]?
        let senderAddressId: String?
        // Bound locally after checking the entire filtered page. Never decoded from a row.
        fileprivate(set) var filteredStatus: SentMetadata.Status?
        fileprivate var inboxCategory: IdentityMail.Category?
        fileprivate(set) var conversation: ConversationHint?
        fileprivate(set) var sentDetailTarget: SentDetailTarget?
        fileprivate(set) var searchedHeaders: SentMetadata?
        fileprivate(set) var isSentSearchResult = false
        fileprivate(set) var inboxSearchScope: ActiveSearchScope?
        fileprivate(set) var inboundFileScope: InboundFileScope?
        fileprivate var reading: ReadingScope?

        func allowsFormatting(_ detail: InboundDetail) -> Bool {
            guard let reading, exportProjection, detail.exportProjection, detail.hasHTML,
                  !requiresSearchProof, reading.entityKind == "inbound", source == .inbound, folder == .inbox,
                  pageFolder == .inbox ? archivedAt == nil : pageFolder == .archive && archivedAt.flatMap(MailSummaryTimestamp.parse) != nil,
                  id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
                  reading.deletedAt == nil, reading.quarantinedAt == nil,
                  let headers = detail.readingHeaders, MailSummaryTimestamp.parse(sentAt) != nil,
                  headers.date.utf8.elementsEqual(sentAt.utf8),
                  headers.messageId.map({ Array($0.utf8) }) == reading.messageId.map({ Array($0.utf8) }),
                  let address = reading.recipientAddressId,
                  address.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil,
                  detail.recipientAddressId?.utf8.elementsEqual(address.utf8) == true,
                  let recipient = reading.envelopeRecipient,
                  InboundRecipientMetadata.reviewedAddress(recipient) == recipient,
                  recipient.utf8.elementsEqual(toEmail.utf8),
                  recipient.utf8.elementsEqual(detail.envelopeRecipient.utf8) else { return false }
            return true
        }

        // Fresh, strict mailbox + matching accepted detail. Plain legacy
        // reading stays available even if this additional proof is absent.
        func replyEvidence(_ detail: InboundDetail) -> Composition.ReaderEvidence? {
            guard strictReplyProjection, detail.strictReplyProjection, let reading,
                  !requiresSearchProof, pageFolder == .inbox, source == .inbound, folder == .inbox,
                  archivedAt == nil, reading.entityKind == "inbound", reading.deletedAt == nil,
                  reading.quarantinedAt == nil, id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
                  let headers = detail.readingHeaders, MailSummaryTimestamp.parse(sentAt) != nil,
                  headers.date.utf8.elementsEqual(sentAt.utf8),
                  headers.messageId.map({ Array($0.utf8) }) == reading.messageId.map({ Array($0.utf8) }),
                  let address = reading.recipientAddressId, ExportSource.token(address),
                  detail.recipientAddressId?.utf8.elementsEqual(address.utf8) == true,
                  let recipient = reading.envelopeRecipient,
                  InboundRecipientMetadata.reviewedAddress(recipient) == recipient,
                  recipient.utf8.elementsEqual(toEmail.utf8), recipient.utf8.elementsEqual(detail.envelopeRecipient.utf8)
            else { return nil }
            return .init(owner:reading.ownerUserId,id:id,address:address,recipient:recipient,subject:subject,date:sentAt,messageID:reading.messageId)
        }

        var inlineSource: InlineSource? {
            guard let reading, let address = reading.recipientAddressId,
                  let recipient = reading.envelopeRecipient, let pageFolder,
                  pageFolder == .inbox || pageFolder == .archive else { return nil }
            return InlineSource(owner: reading.ownerUserId, id: id, folder: pageFolder.rawValue,
                                address: address, recipient: recipient, sentAt: sentAt, archivedAt: archivedAt)
        }

        fileprivate(set) var exportProjection = false
        fileprivate(set) var strictReplyProjection = false
        fileprivate var requiresSearchProof = false

        public var canShowSentMetadata: Bool {
            pageFolder == .sent && SentMetadata.eligible(self) &&
                (!isSentSearchResult || searchedHeaders != nil)
        }

        /// Summary metadata only. Navigation must separately verify the current reader and catalog.
        public var messageLabels: [MailCollection.Label] {
            guard clientID != nil, let pageFolder, let userLabels, MailCollection.Label.validSet(userLabels),
                  userLabels.allSatisfy({ MailCollection.Label.proposedName($0.name)?.utf8.elementsEqual($0.name.utf8) == true })
            else { return [] }
            switch (source, folder, pageFolder) {
            case (.inbound, .inbox, .inbox), (.inbound, .inbox, .archive):
                guard id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
                      pageFolder == .inbox ? archivedAt == nil : archivedAt.flatMap(MailSummaryTimestamp.parse) != nil
                else { return [] }
            case (.workspace, .sent, .sent):
                guard archivedAt == nil, !id.hasPrefix("email:"),
                      id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil else { return [] }
            default: return []
            }
            return userLabels
        }

        var editableLabels: [MailCollection.Label]? {
            guard source == .inbound, folder == .inbox,
                  id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
                  (pageFolder == .inbox && archivedAt == nil) || (pageFolder == .archive && canEditArchiveFlags),
                  let userLabels, MailCollection.Label.validSet(userLabels) else { return nil }
            return userLabels
        }
        #endif

        // A row can only be opened by the client that returned it.
        fileprivate var clientID: UUID?
        #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
        fileprivate var pageFolder: Mailbox?
        #endif
        private enum CodingKeys: CodingKey {
            case source, folder, id, fromName, fromEmail, toEmail, subject, preview, sentAt, read, starred, archivedAt
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            case userLabels, senderAddressId
            #endif
        }

        #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
        public var canEditArchiveFlags: Bool {
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            guard pageFolder == .archive, source == .inbound, folder == .inbox, starred != nil,
                  id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
                  let archivedAt, MailSummaryTimestamp.parse(archivedAt) != nil else { return false }
            return true
            #else
            return false
            #endif
        }

        func archiveFlagTarget(_ action: TriageAction) -> (read: Bool, starred: Bool)? {
            guard canEditArchiveFlags, let starred else { return nil }
            switch action {
            case .read where !read, .unread where read: return (!read, starred)
            case .star where !starred, .unstar where starred: return (read, !starred)
            default: return nil
            }
        }
        #endif
    }

    public struct Page: Decodable, Sendable {
        public let folder: Mailbox
        public fileprivate(set) var messages: [Summary]
        public let nextCursor: String?
        public let hasMore: Bool

        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        fileprivate(set) var typedSent: TypedSentPage?
        fileprivate var inboxProjection: InboxSearchPage?
        fileprivate var readingFilter: String?
        fileprivate var readingCategory: String?

        func acceptsContinuation(_ next: Self) -> Bool {
            guard folder == .sent else { return true }
            guard let typedSent else { return next.typedSent == nil }
            guard let incoming = next.typedSent, incoming.owner == nil || incoming.owner == typedSent.owner
            else { return false }
            return Set(messages.map(\.id)).isDisjoint(with: next.messages.map(\.id))
        }

        mutating func applyConfirmedRead(_ id: String) {
            guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
            messages[index].read = true
        }
        #endif

        func appending(_ next: Self) -> Self {
            var seen = Set(messages.map(\.id))
            let fresh = next.messages.filter { seen.insert($0.id).inserted }
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            return Self(folder: folder, messages: messages + fresh,
                        nextCursor: next.nextCursor, hasMore: next.hasMore, typedSent: typedSent)
            #else
            return Self(folder: folder, messages: messages + fresh,
                        nextCursor: next.nextCursor, hasMore: next.hasMore)
            #endif
        }
    }



    public struct InboundAttachment: Sendable, Equatable, Decodable {
        public let filename: String
        public let byteCount: Int64

        public let mediaType: String?
        public let inline: Bool?
        private enum CodingKeys: String, CodingKey { case filename, size, contentType, inline }

        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let rawName = try fields.decode(String.self, forKey: .filename)
            let size = try fields.decode(Int64.self, forKey: .size)
            let name = String(String.UnicodeScalarView(rawName.unicodeScalars.prefix(160).map { scalar in
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator: return "\u{FFFD}"
                default: return scalar
                }
            })).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, size >= 0 else { throw Failure.invalidResponse }
            filename = name
            byteCount = size
            if let type = try? fields.decode(String.self, forKey: .contentType),
               type.utf8.count <= 127,
               type.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9.+_-]{0,62}\/[A-Za-z0-9][A-Za-z0-9.+_-]{0,62}/#) != nil {
                mediaType = type.lowercased()
            } else { mediaType = nil }
            inline = try? fields.decode(Bool.self, forKey: .inline)
        }
    }

    public struct InboundDetail: Decodable, Sendable {
        public let body, envelopeRecipient: String
        public let recipientAddressId: String?
        public let attachments: [InboundAttachment]
        public let hasOmittedAttachments: Bool
        public let recipientMetadata: InboundRecipientMetadata
        public let technicalDetails: InboundTechnicalDetails?

        private enum CodingKeys: String, CodingKey { case body, envelopeRecipient, recipientAddressId, attachments, hasHtml }
        let hasHTML: Bool
        #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
        fileprivate struct ReadingHeaders: Decodable {
            let date: String
            let messageId: String?
        }
        fileprivate let readingHeaders: ReadingHeaders?
        let fileSet: InboundFileScope.Detail?
        let exportProjection: Bool
        fileprivate let strictReplyProjection: Bool
        #endif

        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
            exportProjection = decoder.userInfo[exportEvidenceKey] as? Bool == true
            strictReplyProjection = decoder.userInfo[strictReplyEvidenceKey] as? Bool == true
            readingHeaders = try? ReadingHeaders(from: decoder)
            #endif
            body = try fields.decode(String.self, forKey: .body)
            envelopeRecipient = try fields.decode(String.self, forKey: .envelopeRecipient)
            recipientAddressId = try fields.decodeIfPresent(String.self, forKey: .recipientAddressId)
            hasHTML = (try? fields.decode(Bool.self, forKey: .hasHtml)) == true
            recipientMetadata = InboundRecipientMetadata.decode(from: decoder)
            technicalDetails = InboundTechnicalDetails.decode(from: decoder)
            var results: [InboundAttachment] = []
            var omitted = false
            if var items = try? fields.nestedUnkeyedContainer(forKey: .attachments) {
                for _ in 0..<32 where !items.isAtEnd {
                    let item = try items.superDecoder()
                    if let metadata = try? InboundAttachment(from: item) { results.append(metadata) }
                    else { omitted = true }
                }
                omitted = omitted || !items.isAtEnd
            } else if fields.contains(.attachments) {
                omitted = true
            }
            attachments = results
            hasOmittedAttachments = omitted
            #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
            fileSet = omitted || results.isEmpty ? nil : try? InboundFileScope.Detail(from: decoder)
            #endif
        }
    }

    public struct SentBody: Decodable, Sendable {
        public let body: String
    }

    public struct Response: Sendable {
        public let status: Int
        public let data: Data
        public init(status: Int, data: Data) {
            self.status = status
            self.data = data
        }
    }

    /// An integration boundary, not an authentication implementation. Return only
    /// responses for the original URL, without following authentication redirects.
    public typealias AuthorizedGET = @Sendable (URL) async throws -> Response
    private let clientID = UUID()
    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    // Never infer HTML eligibility from an untyped row or a displayed To header.
    fileprivate struct ReadingScope: Decodable, Sendable {
        let ownerUserId, entityKind, body: String
        let recipientAddressId, envelopeRecipient, deletedAt, quarantinedAt, messageId, inboxCategory, deliveryStatus: String?
    }

    private var readingOwner: String?
    private var typedOwner: String?
    private var receivedTypedSent = false
    #endif
    private let origin: URLComponents
    private let ownerID: String
    private var session: Session
    private let get: AuthorizedGET
    private let sentGet: AuthorizedGET?
    private let now: @Sendable () -> Date

    public init(
        origin: URL, ownerID: String, session: Session, authorizedGET: @escaping AuthorizedGET
    ) throws(Failure) {
        try self.init(origin: origin, ownerID: ownerID, session: session,
                      now: { Date() }, authorizedGET: authorizedGET)
    }

    init(
        origin: URL, ownerID: String, session: Session,
        now: @escaping @Sendable () -> Date, authorizedGET: @escaping AuthorizedGET,
        authorizedSentGET: AuthorizedGET? = nil
    ) throws(Failure) {
        guard let parsed = URLComponents(url: origin, resolvingAgainstBaseURL: false),
              parsed.scheme?.lowercased() == "https", let host = parsed.host, !host.isEmpty,
              parsed.user == nil, parsed.password == nil, parsed.query == nil, parsed.fragment == nil,
              parsed.percentEncodedPath.isEmpty || parsed.percentEncodedPath == "/" else {
            throw Failure.invalidOrigin
        }
        self.origin = parsed
        self.ownerID = ownerID
        self.session = session
        self.get = authorizedGET
        self.sentGet = authorizedSentGET
        self.now = now
    }

    /// A new authorization requires a new client, even for the same Owner.
    public func invalidate() {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        typedOwner = nil
        readingOwner = nil
        receivedTypedSent = false
        #endif
        session = .signedOut
    }

    private func require(_ capability: Capability) throws(Failure) {
        guard !Task.isCancelled else { throw .cancelled }
        switch session {
        case .signedOut: throw Failure.authorizationRequired
        case .denied: throw Failure.authorizationDenied
        case .unsupported: throw Failure.unsupported
        case let .authorized(instance, owner, capabilities, expiresAt):
            guard instance == origin.url, owner == ownerID,
                  !owner.allSatisfy(\.isWhitespace) else { throw Failure.authorizationDenied }
            guard expiresAt > now() else { throw Failure.authorizationRequired }
            guard capabilities.contains(capability) else { throw Failure.unsupported }
        }
    }

    /// Continue with a cursor from the same folder and query.
    public func mailbox(
        _ folder: Mailbox, cursor: String? = nil, query: String? = nil,
        filter: MailboxFilter = .all
    ) async throws(Failure) -> Page {
        guard filter.isSupported(in: folder) else { throw Failure.unsupported }
        var request = origin
        request.path = "/api/workspace/mailbox"
        var items = [URLQueryItem(name: "folder", value: folder.rawValue)]
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        let parameter = filter.sentStatus == nil ? "filter" : "status"
        if filter.requiresEcho, let cursor, !Self.validScopedCursor(cursor) { throw Failure.invalidResponse }
        #else
        let parameter = "filter"
        #endif
        if filter.subset != .all { items.append(URLQueryItem(name: parameter, value: filter.rawValue)) }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        if filter.category != .all {
            items.append(URLQueryItem(name: "category", value: filter.category.rawValue))
        }
        #endif
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let query = query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        request.queryItems = items
        // Preserve literal plus signs when the server decodes the query.
        request.percentEncodedQuery = request.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var page: Page
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        if filter.requiresEcho {
            let payload: ScopedMailboxPayload = try await load(request, requiring: .mailbox)
            let expected = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard payload.status == filter.sentStatus, payload.category == filter.category.rawValue,
                  payload.filter == (filter.sentStatus == nil ? filter.rawValue : "all"),
                  payload.query.utf8.elementsEqual(expected.utf8)
            else { throw Failure.invalidResponse }
            page = payload.page
        } else {
            page = try await regularPage(request, filter: filter)
        }
        #else
        page = try await regularPage(request, filter: filter)
        #endif
        let rowFolder: Mailbox = folder == .archive ? .inbox : folder
        guard page.folder == folder,
              Set(page.messages.map(\.id)).count == page.messages.count,
              page.messages.allSatisfy({ $0.folder == rowFolder &&
                  (folder != .sent || $0.source == .workspace) }) else {
            throw Failure.invalidResponse
        }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        if folder == .inbox, let projection = page.inboxProjection,
           projection.query.utf8.elementsEqual((query ?? "").utf8),
           projection.filter == filter.rawValue, projection.category == filter.category.rawValue,
           let owner = projection.owner {
            guard typedOwner == nil || typedOwner == owner else { throw Failure.invalidResponse }
            typedOwner = owner
            for index in page.messages.indices {
                let row = page.messages[index]
                if projection.query.isEmpty {
                    page.messages[index].inboundFileScope = InboundFileScope(projection, row: row, index: index)
                } else {
                    page.messages[index].inboxSearchScope = ActiveSearchScope(inbox: projection, row: row, index: index)
                }
            }
        }
        page.inboxProjection = nil
        if let proof = page.typedSent {
            let expected = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard proof.matches(query: expected, filter: filter),
                  typedOwner == nil || proof.owner == nil || typedOwner == proof.owner
            else { throw Failure.invalidResponse }
            receivedTypedSent = true
            if let owner = proof.owner { typedOwner = owner }
        } else if folder == .sent && receivedTypedSent {
            throw Failure.invalidResponse
        }
        if query?.isEmpty != false, page.readingFilter == filter.rawValue,
           page.readingCategory == filter.category.rawValue,
           let owner = page.messages.first?.reading?.ownerUserId,
           (typedOwner == nil || typedOwner == owner), (readingOwner == nil || readingOwner == owner) {
            readingOwner = owner
        } else {
            for index in page.messages.indices { page.messages[index].reading = nil }
        }
        #endif
        for index in page.messages.indices {
            page.messages[index].clientID = clientID
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            if let hint = page.messages[index].conversation,
               query?.isEmpty == false || hint.filter != filter.rawValue || hint.category != filter.category.rawValue {
                page.messages[index].conversation = nil
            }
            page.messages[index].isSentSearchResult = folder == .sent && query?.isEmpty == false
            page.messages[index].requiresSearchProof = triageSession != nil && folder == .inbox &&
                query?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            if let proof = page.typedSent, let owner = proof.owner, proof.query.isEmpty,
               SentMetadata.eligible(page.messages[index]) {
                page.messages[index].sentDetailTarget = SentDetailTarget(owner: owner, id: page.messages[index].id)
            }
            page.messages[index].filteredStatus = filter.sentStatus
            page.messages[index].inboxCategory = filter.category == .all ? nil : filter.category
            #endif
            #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
            page.messages[index].pageFolder = folder
            #endif
        }
        return page
    }

    #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
    enum TriageFailure: Error, Equatable {
        case unsupported, denied, rejected, unconfirmed
    }

    public enum TriageAction: String, Sendable { case read, unread, star, unstar, archive, unarchive }

    struct TriageSelection: Sendable {
        let id: String
        let folder: Mailbox
        let read: Bool
        let starred: Bool?
        let archivedAt: String?
        let archiveFlagTarget: (read: Bool, starred: Bool)?
        let category: String?
        fileprivate init(row: Summary, folder: Mailbox, action: TriageAction) {
            id = row.id
            self.folder = folder
            read = row.read
            starred = row.starred
            archivedAt = row.archivedAt
            archiveFlagTarget = row.archiveFlagTarget(action)
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            category = row.inboxCategory?.rawValue
            #else
            category = nil
            #endif
        }
    }

    private var triageSession: PREPasswordSession?

    #if FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
    static func connectedTriageFixture(origin: URL, session: PREPasswordSession) async throws -> ReadOnlyClient {
        let owner = "synthetic-loopback-owner"
        let client = try ReadOnlyClient(origin: origin, ownerID: owner,
            session: .authorized(origin: origin, ownerID: owner, capabilities: [.mailbox, .inboundDetail],
                                 expiresAt: .distantFuture),
            authorizedGET: { try await session.authorizedRead($0) })
        await client.bindTriageSession(session)
        return client
    }

    #endif

    func bindTriageSession(_ session: PREPasswordSession) { triageSession = session }

    func setReadExplicitly(_ read: Bool, for row: Summary) async throws {
        try await triageExplicitly(read ? .read : .unread, for: row)
    }

    func triageExplicitly(_ action: TriageAction, for row: Summary) async throws {
        try require(.mailbox)
        #if !FLAREMAIL_INTERNAL_FEATURE || !FLAREMAIL_SELF_HOSTED
        guard origin.host == "127.0.0.1", origin.port != nil else { throw TriageFailure.unsupported }
        #endif
        let expectedFolder: Mailbox = action == .unarchive || row.archiveFlagTarget(action) != nil ? .archive : .inbox
        guard row.clientID == clientID, row.pageFolder == expectedFolder,
              row.source == .inbound, row.folder == .inbox,
              action != .unarchive || row.starred != nil,
              row.id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
              let expectedOrigin = origin.url, let session = triageSession else { throw TriageFailure.unsupported }
        try await session.performSelectedTriage(
            action, selection: .init(row: row, folder: expectedFolder, action: action),
            expectedOrigin: expectedOrigin
        )
        try require(.mailbox)
    }
    #endif

    #if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    struct OutboundReplySelection: Sendable {
        let origin: URL
        let id: String
        let from: String
        let subject: String
        fileprivate init(origin: URL, id: String, from: String, subject: String) {
            self.origin = origin
            self.id = id
            self.from = from
            self.subject = subject
        }

        static func initForRevalidation(origin: URL, id: String, from: String, subject: String) -> Self {
            .init(origin: origin, id: id, from: from, subject: subject)
        }
    }

    func replyPlan(_ row: Summary) async throws -> InternalOutboundReply {
        try require(.inboundDetail)
        guard !row.requiresSearchProof, row.clientID == clientID, row.pageFolder == .inbox, row.source == .inbound, row.folder == .inbox,
              row.id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
              let origin = origin.url, let session = triageSession else { throw Failure.unsupported }
        let reply = try await session.ownedReplyPlan(selection: .init(origin: origin, id: row.id, from: row.fromEmail, subject: row.subject))
        try require(.inboundDetail)
        return reply
    }
    #endif

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    func formattedInbound(_ row: Summary) async throws -> AttributedString {
        try require(.inboundDetail)
        guard !row.requiresSearchProof, row.clientID == clientID, row.source == .inbound, row.folder == .inbox,
              row.pageFolder == .inbox || row.pageFolder == .archive, let session = triageSession,
              let owner = row.reading?.ownerUserId, owner == readingOwner, typedOwner == nil || typedOwner == owner
        else { throw Failure.authorizationDenied }
        let text = try await session.safeInboundText(id: row.id)
        try require(.inboundDetail)
        guard session === triageSession, owner == readingOwner, typedOwner == nil || typedOwner == owner
        else { throw Failure.authorizationDenied }
        return text
    }
    #endif

    public func inboundDetail(for message: Summary) async throws(Failure) -> InboundDetail {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        guard !message.requiresSearchProof else { throw Failure.unsupported }
        #endif
        guard message.source == .inbound, message.folder == .inbox else { throw Failure.unsupported }
        let request = try messageRequest(message)
        let payload: DetailPayload = try await load(request, requiring: .inboundDetail)
        return payload.detail
    }

    public func sentBody(for message: Summary) async throws(Failure) -> SentBody {
        guard message.source == .workspace, message.folder == .sent else { throw Failure.unsupported }
        let request = try messageRequest(message)
        return try await load(request, requiring: .sentBody)
    }

    private func messageRequest(_ message: Summary) throws(Failure) -> URLComponents {
        guard message.clientID == clientID else { throw Failure.authorizationDenied }
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        let prefix = message.source == .inbound ? "email:" : ""
        let key = message.id.dropFirst(prefix.count)
        guard message.id.hasPrefix(prefix), !key.isEmpty, key.utf8.count <= 128,
              key.unicodeScalars.allSatisfy(safe.contains),
              let id = message.id.addingPercentEncoding(withAllowedCharacters: safe) else {
            throw Failure.invalidMessageID
        }
        let endpoint = message.source == .inbound ? "detail" : "body"
        var request = origin
        request.percentEncodedPath = "/api/workspace/messages/\(id)/\(endpoint)"
        return request
    }

    private struct Envelope<T: Decodable>: Decodable {
        let ok: Bool
        let data: T?
    }

    private func regularPage(_ request: URLComponents, filter: MailboxFilter) async throws(Failure) -> Page {
        let payload: MailboxPayload = try await load(request, requiring: .mailbox,
                                                    reportsUnsupportedAttention: filter == .attention)
        return payload.page
    }

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    static func validScopedCursor(_ cursor: String) -> Bool {
        cursor.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil
    }

    private struct ScopedMailboxPayload: Decodable {
        private enum Root: CodingKey { case page }
        private enum Keys: CodingKey {
            case deliveryStatus, query, filter, category, identityFilter, labelId, limit, nextCursor, messages
        }
        private struct SentRow: Decodable {
            let deliveryStatus: SentMetadata.Status
            let body: String
        }
        private struct InboxRow: Decodable {
            let inboxCategory, body: String
            let deliveryStatus: String?
        }
        let page: Page
        let status: SentMetadata.Status?
        let query, category, filter: String

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: Root.self)
            let values = try root.nestedContainer(keyedBy: Keys.self, forKey: .page)
            page = try root.decode(Page.self, forKey: .page)
            status = try values.decodeIfPresent(SentMetadata.Status.self, forKey: .deliveryStatus)
            category = try values.decode(String.self, forKey: .category)
            filter = try values.decode(String.self, forKey: .filter)
            query = try values.decode(String.self, forKey: .query)
            guard try values.decodeNil(forKey: .identityFilter),
                  try values.decodeIfPresent(String.self, forKey: .labelId) == nil,
                  values.contains(.deliveryStatus),
                  try values.decode(Int.self, forKey: .limit) == 40,
                  page.messages.count <= 40, values.contains(.nextCursor),
                  page.hasMore == (page.nextCursor != nil), !page.hasMore || !page.messages.isEmpty,
                  page.nextCursor.map(ReadOnlyClient.validScopedCursor) ?? true
            else { throw Failure.invalidResponse }
            if let status {
                let rows = try values.decode([SentRow].self, forKey: .messages)
                guard rows.allSatisfy({ $0.deliveryStatus == status && $0.body.isEmpty })
                else { throw Failure.invalidResponse }
            } else {
                // The merged mailbox page clears both source bodies before returning rows.
                let rows = try values.decode([InboxRow].self, forKey: .messages)
                guard rows.allSatisfy({ $0.inboxCategory == category && $0.deliveryStatus == nil && $0.body.isEmpty }),
                      page.messages.allSatisfy({ (filter != "starred" || $0.starred == true) &&
                                                  (filter != "unread" || !$0.read) })
                else { throw Failure.invalidResponse }
            }
        }
    }
    #endif

    private struct MailboxPayload: Decodable { let page: Page }
    private struct DetailPayload: Decodable { let detail: InboundDetail }

    private struct ErrorEnvelope: Decodable {
        struct Payload: Decodable { let code: String }
        let ok: Bool
        let error: Payload
    }

    private func load<T: Decodable>(
        _ request: URLComponents, requiring capability: Capability, reportsUnsupportedAttention: Bool = false
    ) async throws(Failure) -> T {
        try require(capability)
        guard let url = request.url else { throw Failure.invalidOrigin }
        let response: Response
        do {
            let fetch = capability == .sentBody ? (sentGet ?? get) : get
            response = try await fetch(url)
        } catch {
            try require(capability)
            if let failure = error as? Failure { throw failure }
            if error is CancellationError { throw .cancelled }
            switch (error as? URLError)?.code {
            case .cancelled: throw .cancelled
            case .timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost:
                throw .retryableFailure
            default: throw .transportFailure
            }
        }
        try require(capability)
        switch response.status {
        case 200: break
        case 401:
            invalidate()
            throw Failure.authorizationRequired
        case 400 where reportsUnsupportedAttention:
            if response.data.count <= 16_384,
               let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: response.data),
               !envelope.ok, envelope.error.code == "INVALID_FILTER" {
                throw Failure.attentionUnavailable
            }
            throw Failure.unexpectedStatus(400)
        case 403: throw Failure.authorizationDenied
        case 404: throw Failure.notFound
        case 408, 429, 500, 502, 503, 504: throw Failure.retryableFailure
        default: throw Failure.unexpectedStatus(response.status)
        }
        let decoder = JSONDecoder()
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        // Ambiguous input cannot enable formatting or file export. Plain reading is unchanged.
        decoder.userInfo[exportEvidenceKey] = (try? checkedWireObject(response.data,limit:2*1024*1024)) != nil
        // Strict verification is private and must never change legacy reads.
        if capability == .mailbox || capability == .inboundDetail {
            decoder.userInfo[strictReplyEvidenceKey] = (try? strictWireObject(response.data,limit:2*1024*1024)) != nil
        }
        #endif
        guard let envelope = try? decoder.decode(Envelope<T>.self, from: response.data),
              envelope.ok, let result = envelope.data else { throw Failure.invalidResponse }
        return result
    }
}

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
private let exportEvidenceKey = CodingUserInfoKey(rawValue:"FlareMail.exportEvidence")!
private let strictReplyEvidenceKey = CodingUserInfoKey(rawValue:"FlareMail.strictReplyEvidence")!

extension ReadOnlyClient.Page {
    private mutating func bindReadingScope(_ decoder: Decoder) throws {
        enum Key: CodingKey {
            case section, query, filter, category, identityFilter, labelId, deliveryStatus, limit, nextCursor, messages
        }
        let fields = try decoder.container(keyedBy: Key.self)
        guard (1...40).contains(messages.count), try fields.decode(String.self, forKey: .section) == folder.rawValue,
              try fields.decode(String.self, forKey: .query).isEmpty,
              try fields.decodeNil(forKey: .identityFilter), try fields.decodeNil(forKey: .labelId),
              try fields.decodeNil(forKey: .deliveryStatus), try fields.decode(Int.self, forKey: .limit) == 40,
              fields.contains(.nextCursor), hasMore == (nextCursor != nil) else { return }
        let filter = try fields.decode(String.self, forKey: .filter)
        let category = try fields.decode(String.self, forKey: .category)
        let rows = try fields.decode([ReadOnlyClient.ReadingScope].self, forKey: .messages)
        guard let owner = rows.first?.ownerUserId, owner.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil,
              rows.count == messages.count else { return }
        for (source, row) in zip(rows, messages) {
            guard source.ownerUserId.utf8.elementsEqual(owner.utf8), source.body.isEmpty, source.deliveryStatus == nil,
                  source.entityKind == (row.source == .inbound ? "inbound" : "message"),
                  source.deletedAt == nil, source.quarantinedAt == nil,
                  filter != "starred" || row.starred == true, filter != "unread" || !row.read,
                  category == "all" || source.inboxCategory == category else { return }
        }
        readingFilter = filter
        readingCategory = category
        for i in messages.indices { messages[i].reading = rows[i] }
    }

    public init(from decoder: Decoder) throws {
        struct Fields: Decodable {
            let folder: ReadOnlyClient.Mailbox
            let messages: [ReadOnlyClient.Summary]
            let nextCursor: String?
            let hasMore: Bool
        }
        let fields = try Fields(from: decoder)
        self.init(folder: fields.folder, messages: fields.messages, nextCursor: fields.nextCursor, hasMore: fields.hasMore)
        if decoder.userInfo[exportEvidenceKey] as? Bool == true {
            for i in messages.indices { messages[i].exportProjection = true }
        }
        if decoder.userInfo[strictReplyEvidenceKey] as? Bool == true {
            for i in messages.indices { messages[i].strictReplyProjection = true }
        }
        if folder == .sent {
            typedSent = try TypedSentPage(decoder: decoder, page: self)
            if let proof = typedSent, proof.supportsSearchDetails, let owner = proof.owner {
                enum Key: CodingKey { case messages }
                var rows = try decoder.container(keyedBy: Key.self).nestedUnkeyedContainer(forKey: .messages)
                for index in messages.indices {
                    let header = try? SentMetadata(search: rows.superDecoder(), row: messages[index], owner: owner)
                    messages[index].searchedHeaders = header
                    messages[index].sentDetailTarget = header?.detailTarget
                }
            }
            return
        }
        if folder == .inbox { inboxProjection = try? InboxSearchPage(decoder: decoder, page: self) }
        // Require the whole unsearched mailbox echo for formatted reading,
        // without changing the plain reader when an older server omits it.
        try? bindReadingScope(decoder)
        // Legacy or malformed optional threading fields must never block the flat reader.
        guard messages.count <= 40, let hints = try? ConversationPage(from: decoder),
              hints.messages.count == messages.count else { return }
        for index in messages.indices {
            messages[index].conversation = ConversationHint(hints, index: index, row: messages[index], folder: folder)
        }
    }
}
#endif
