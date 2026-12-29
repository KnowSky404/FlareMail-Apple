import Foundation
import Observation

/// In-memory presentation for bundled synthetic read sessions only.
@MainActor @Observable
public final class OfflineReadPresentation {
    public enum State {
        case idle
        case loading
        case ready
        case failed(ReadOnlyClient.Failure)
        case signedOut
    }

    private let client: ReadOnlyClient
    private let beforeApply: (@MainActor () async -> Void)?
    @ObservationIgnored private var request = UUID()
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var query: String?
    @ObservationIgnored private var filter: ReadOnlyClient.MailboxFilter = .all
    @ObservationIgnored private var consumedCursors = Set<String>()
    private var stoppedCursor: String?

    public private(set) var state: State = .idle
    public private(set) var latestMailboxLoadID = UUID()
    public private(set) var page: ReadOnlyClient.Page?
    public private(set) var selection: Int?
    public private(set) var body: String?
    private var hasHTML = false
    public private(set) var envelopeRecipient: String?
    public private(set) var attachments: [ReadOnlyClient.InboundAttachment] = []
    public private(set) var hasOmittedAttachments = false
    public private(set) var technicalDetails: InboundTechnicalDetails?
    public private(set) var recipientMetadata: InboundRecipientMetadata = .unavailable

    public var canLoadMore: Bool {
        guard let page, page.hasMore, let cursor = page.nextCursor, !cursor.isEmpty else { return false }
        return cursor != stoppedCursor
    }

    init(client: ReadOnlyClient, beforeApply: (@MainActor () async -> Void)? = nil) {
        self.client = client
        self.beforeApply = beforeApply
    }

    public func load(
        _ folder: ReadOnlyClient.Mailbox, query: String? = nil,
        filter: ReadOnlyClient.MailboxFilter = .all
    ) async {
        guard !closed, !Task.isCancelled else { return }
        let token = begin()
        self.query = query
        self.filter = filter
        consumedCursors.removeAll()
        stoppedCursor = nil
        page = nil
        selection = nil
        do {
            let result = try await client.mailbox(folder, query: query, filter: filter)
            if let beforeApply { await beforeApply() }
            guard accept(token) else { return }
            page = result
            latestMailboxLoadID = UUID()
            state = .ready
        } catch {
            await finish(error, token: token)
        }
    }

    public func loadMore(
        expectedFolder: ReadOnlyClient.Mailbox? = nil, expectedQuery: String? = nil,
        expectedCursor: String? = nil, expectedFilter: ReadOnlyClient.MailboxFilter? = nil
    ) async {
        guard !closed, !Task.isCancelled, canLoadMore, let page,
              let cursor = page.nextCursor,
              expectedFolder == nil || page.folder == expectedFolder,
              expectedQuery == nil || (query ?? "") == expectedQuery,
              expectedCursor == nil || cursor == expectedCursor,
              expectedFilter == nil || filter == expectedFilter,
              !consumedCursors.contains(cursor) else { return }
        if case .loading = state { return }

        let token = begin()
        selection = nil
        do {
            let next = try await client.mailbox(page.folder, cursor: cursor, query: query, filter: filter)
            if let beforeApply { await beforeApply() }
            guard accept(token) else { return }
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            guard page.acceptsContinuation(next) else {
                stoppedCursor = cursor
                state = .failed(.invalidResponse)
                return
            }
            #endif
            if next.hasMore {
                guard let successor = next.nextCursor, !successor.isEmpty,
                      successor != cursor, !consumedCursors.contains(successor)
                else {
                    stoppedCursor = cursor
                    state = .failed(.invalidResponse)
                    return
                }
            }
            consumedCursors.insert(cursor)
            self.page = page.appending(next)
            state = .ready
        } catch {
            await finish(error, token: token)
        }
    }

    #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
    public var fixtureTriagePageToken: UUID { request }

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    public var loadedConversations: [LoadedConversation] {
        guard !closed, let page, page.folder != .sent, query?.isEmpty != false else { return [] }
        return LoadedConversation.groups(page.messages.filter { filter.subset != .unread || !$0.read })
    }

    private(set) var binaryChoices: [Int:ExportSource] = [:]
    private(set) var inboundFiles: [Int: InboundFileTarget] = [:]
    private(set) var replyEvidence: Composition.ReaderEvidence?

    public var offersFormatting: Bool { hasHTML && !closed && body != nil }

    func formattedText(rowID: String, pageToken: UUID) async throws -> AttributedString? {
        guard offersFormatting, request == pageToken, case .ready = state, let selection,
              let page, page.messages.indices.contains(selection), page.messages[selection].id == rowID
        else { return nil }
        let result = try await client.formattedInbound(page.messages[selection])
        guard offersFormatting, request == pageToken, self.selection == selection,
              self.page?.messages[selection].id == rowID, !Task.isCancelled else { return nil }
        return result
    }

    /// Apply only the exact positively acknowledged row delta. Retain the
    /// reader, stable selection index and all pagination metadata.
    func applyConfirmedRead(rowID: String, pageToken: UUID) {
        guard request == pageToken, !closed, case .ready = state else { return }
        page?.applyConfirmedRead(rowID)
    }
    #endif

    func triageFixture(_ action: ReadOnlyClient.TriageAction, row: ReadOnlyClient.Summary) async throws {
        try await client.triageExplicitly(action, for: row)
    }
    #endif

    #if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    func replyPlan(for row: ReadOnlyClient.Summary) async throws -> InternalOutboundReply {
        try await client.replyPlan(row)
    }
    #endif

    public func open(
        row index: Int, expectedID: String? = nil,
        expectedFolder: ReadOnlyClient.Mailbox? = nil,
        expectedFilter: ReadOnlyClient.MailboxFilter? = nil
    ) async {
        guard !closed, !Task.isCancelled, let page,
              page.messages.indices.contains(index),
              expectedID == nil || page.messages[index].id == expectedID,
              expectedFolder == nil || page.folder == expectedFolder,
              expectedFilter == nil || filter == expectedFilter else { return }
        let token = begin()
        selection = index
        do {
            let row = page.messages[index]
            let text: String
            var advertisedHTML = false
            let recipient: String?
            let metadata: [ReadOnlyClient.InboundAttachment]
            let omittedAttachments: Bool
            let recipients: InboundRecipientMetadata
            let technical: InboundTechnicalDetails?
            #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
            var binaries: [Int:ExportSource] = [:]
            var files: [Int: InboundFileTarget] = [:]
            var reply: Composition.ReaderEvidence?
            #endif
            switch row.source {
            case .inbound:
                let detail = try await client.inboundDetail(for: row)
                text = detail.body
                #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
                advertisedHTML = query?.isEmpty != false && row.allowsFormatting(detail)
                if query?.isEmpty != false { reply = row.replyEvidence(detail) }
                #endif
                recipient = detail.envelopeRecipient
                metadata = detail.attachments
                omittedAttachments = detail.hasOmittedAttachments
                recipients = detail.recipientMetadata
                technical = detail.technicalDetails
                #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
                if page.folder == .inbox, query?.isEmpty != false, let scope = row.inboundFileScope {
                    files = scope.targets(detail)
                    if row.exportProjection && detail.exportProjection {
                        binaries = ExportSource.inbox(scope,detail)
                    }
                }
                #endif
            case .workspace:
                text = try await client.sentBody(for: row).body
                recipient = nil
                metadata = []
                omittedAttachments = false
                recipients = .unavailable
                technical = nil
            }
            if let beforeApply { await beforeApply() }
            guard accept(token) else { return }
            body = text
            hasHTML = advertisedHTML
            envelopeRecipient = recipient
            attachments = metadata
            hasOmittedAttachments = omittedAttachments
            recipientMetadata = recipients
            technicalDetails = technical
            #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
            inboundFiles = files
            binaryChoices = binaries
            replyEvidence = reply
            #endif
            state = .ready
        } catch {
            await finish(error, token: token)
        }
    }

    public func signOut() async {
        guard !closed else { return }
        closed = true
        request = UUID()
        consumedCursors.removeAll()
        stoppedCursor = nil
        query = nil
        filter = .all
        page = nil
        selection = nil
        body = nil
        hasHTML = false
        envelopeRecipient = nil
        attachments = []
        #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
        inboundFiles = [:]
        binaryChoices = [:]
        replyEvidence = nil
        #endif
        hasOmittedAttachments = false
        recipientMetadata = .unavailable
        technicalDetails = nil
        state = .signedOut
        await client.invalidate()
    }

    private func begin() -> UUID {
        request = UUID()
        state = .loading
        body = nil
        hasHTML = false
        envelopeRecipient = nil
        attachments = []
        #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
        inboundFiles = [:]
        binaryChoices = [:]
        replyEvidence = nil
        #endif
        hasOmittedAttachments = false
        recipientMetadata = .unavailable
        technicalDetails = nil
        return request
    }

    private func accept(_ token: UUID) -> Bool {
        guard !closed, request == token else { return false }
        guard !Task.isCancelled else {
            settleCancellation()
            return false
        }
        return true
    }

    private func settleCancellation() {
        selection = nil
        state = page == nil ? .idle : .ready
    }

    private func finish(_ error: ReadOnlyClient.Failure, token: UUID) async {
        // A session failure is global, even if selection has changed. Never
        // retain a body already shown by another request in the retired session.
        if error == .authorizationRequired {
            await signOut()
        } else if !closed && request == token {
            if error == .cancelled || Task.isCancelled {
                settleCancellation()
            } else {
                if error == .attentionUnavailable {
                    page = nil
                    selection = nil
                }
                state = .failed(error)
            }
        }
    }
}
