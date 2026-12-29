import Foundation
import Observation

/// Owns precisely one local session and its volatile presentation. A new
/// connection requires a fresh object and transport, even for the same host.
@MainActor @Observable
public final class SelfHostedInbox {
    public enum Status: Equatable {
        case disconnected, connecting, ready, wrongCredentials, unsupported,
             rateLimited, unavailable, localLogoutRemoteUnconfirmed
    }

    public let origin: SelfHostedOrigin
    public private(set) var status: Status = .disconnected
    public private(set) var reader: OfflineReadPresentation?
    public private(set) var folder: ReadOnlyClient.Mailbox = .inbox
    public private(set) var activeSearch = ""
    public private(set) var filter: ReadOnlyClient.MailboxFilter = .all
    private let session: PREPasswordSession
    #if FLAREMAIL_SELF_HOSTED && !DEBUG
    private let allowsSentText = false
    #else
    private let allowsSentText: Bool
    #endif

    public var canOpenCurrentFolder: Bool {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        if folder == .inbox && !activeSearch.isEmpty { return false }
        #endif
        return folder != .sent || allowsSentText
    }
    private var generation = UUID()
    private var retired = false
    #if FLAREMAIL_DRAFT_SIMULATION
    public private(set) var simulation = DraftSimulation()
    private var simulationStore: SimulationStore?
    #endif
    public private(set) var inboxUnreadCount: Int?
    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    public private(set) var deliveryStatistics: DeliveryStatistics?
    public private(set) var deliveryReceivedAt: Date?
    public private(set) var refreshingDeliveryStatistics = false

    public func refreshDeliveryStatistics() async {
        guard !Task.isCancelled, metricsTask == nil else { return }
        await refreshNavigationMetrics()
    }
    #endif

    private var metricsGeneration = UUID()
    @ObservationIgnored private var metricsTask: Task<MailboxNavigationMetrics, any Error>?

    @discardableResult private func invalidateNavigationMetrics() -> UUID {
        metricsTask?.cancel()
        metricsTask = nil
        inboxUnreadCount = nil
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        deliveryStatistics = nil
        deliveryReceivedAt = nil
        refreshingDeliveryStatistics = false
        #endif
        metricsGeneration = UUID()
        return metricsGeneration
    }

    /// The mailbox is already usable before this optional count settles.
    /// A separate generation prevents stale requests from reviving the badge.
    private func refreshNavigationMetrics() async {
        guard !retired, status == .ready, let reader else { return }
        #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
        guard fixtureTriageStatus != .pending else { return }
        #endif
        let stamp = invalidateNavigationMetrics()
        let connection = generation
        let task = Task { [session] in try await session.ownerWideNavigationMetrics() }
        metricsTask = task
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        refreshingDeliveryStatistics = true
        #endif
        let outcome = await task.result
        let authenticated = await session.authenticated
        guard !retired, generation == connection, self.reader === reader else { return }
        if !authenticated { await signOut(); return }
        guard metricsGeneration == stamp else { return }
        metricsTask = nil
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        refreshingDeliveryStatistics = false
        #endif
        guard !task.isCancelled, case let .success(metrics) = outcome else { return }
        inboxUnreadCount = metrics.unreadCount
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        deliveryStatistics = metrics.delivery
        if metrics.delivery != nil { deliveryReceivedAt = Date() }
        #endif
    }

    private func settleMailboxMetrics(reader: OfflineReadPresentation, stamp: UUID) async {
        guard !retired, self.reader === reader else { return }
        if case .signedOut = reader.state { await signOut(); return }
        guard metricsGeneration == stamp, case .ready = reader.state else { return }
        await refreshNavigationMetrics()
    }

    init(origin: SelfHostedOrigin, session: PREPasswordSession, allowsSentText: Bool = false) {
        self.origin = origin
        self.session = session
        #if os(iOS) && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        _ = Self.cleanInterruptedExports
        #endif
        #if !FLAREMAIL_SELF_HOSTED || DEBUG
        self.allowsSentText = allowsSentText
        #endif
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        Self.filingWindows = Self.filingWindows.filter { $0.value.model != nil }
        Self.filingWindows[ObjectIdentifier(self)] = TextWindow(model: self)
        #endif
    }

#if FLAREMAIL_SELF_HOSTED
    public convenience init(origin: SelfHostedOrigin) throws {
        try self.init(origin: origin, session: PREPasswordSession.isolated(
            origin: origin.url, allowedOrigin: origin.url
        ))
    }
#endif

    public func signIn(username: String, password: String, onReady: (@MainActor () -> Void)? = nil) async {
        guard !retired, status != .connecting, status != .ready else { return }
        status = .connecting
        let attempt = UUID()
        generation = attempt
        do {
            try await session.signIn(username: username, password: password)
            guard generation == attempt else { return }
            // Local capability binding only. The server binds real Owner
            // through its verified cookie on every request.
            let scope = UUID().uuidString
            #if FLAREMAIL_SELF_HOSTED && !DEBUG
            let capabilities: Set<ReadOnlyClient.Capability> = [.mailbox, .inboundDetail]
            let sentReader: ReadOnlyClient.AuthorizedGET? = nil
            #else
            let capabilities: Set<ReadOnlyClient.Capability> = allowsSentText
                ? [.mailbox, .inboundDetail, .sentBody] : [.mailbox, .inboundDetail]
            let sentReader: ReadOnlyClient.AuthorizedGET?
            if allowsSentText {
                sentReader = { [session] url in try await session.authorizedSentRead(url) }
            } else {
                sentReader = nil
            }
            #endif
            let client = try ReadOnlyClient(
                origin: origin.url, ownerID: scope,
                session: .authorized(origin: origin.url, ownerID: scope,
                                     capabilities: capabilities, expiresAt: .distantFuture),
                now: { Date() },
                authorizedGET: { [session] url in try await session.authorizedRead(url) },
                authorizedSentGET: sentReader
            )
            #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            await client.bindTriageSession(session)
            #else
            if origin.url.host == "127.0.0.1", origin.url.port != nil { await client.bindTriageSession(session) }
            #endif
            #endif
            let presentation = OfflineReadPresentation(client: client)
            await presentation.load(.inbox)
            guard generation == attempt else {
                await presentation.signOut()
                return
            }
            guard case .ready = presentation.state else {
                await presentation.signOut()
                guard generation == attempt else { return }
                retired = true
                try? await session.signOut()
                guard generation == attempt else { return }
                status = .unavailable
                return
            }
            reader = presentation
            status = .ready
            onReady?()
            await refreshNavigationMetrics()
        } catch {
            guard generation == attempt else { return }
            switch error as? PREPasswordSession.Failure {
            case .denied: status = .wrongCredentials
            case .unsupported: status = .unsupported
            case .rateLimited: status = .rateLimited
            default: status = .unavailable
            }
        }
    }

    public func show(_ selection: ReadOnlyClient.Mailbox) async {
        guard !retired, let reader, selection != folder else { return }
        folder = selection
        #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
        invalidateTriageScope()
        if fixtureTriageStatus != .pending { fixtureTriageStatus = .idle }
        #endif
        filter = filter.subset.isSupported(in: selection) ? filter.subset : .all
        let metricsStamp = invalidateNavigationMetrics()
        await reader.load(selection, query: activeSearch, filter: filter)
        await settleMailboxMetrics(reader: reader, stamp: metricsStamp)
    }

    public func changeFilter(_ selected: ReadOnlyClient.MailboxFilter, in expectedFolder: ReadOnlyClient.Mailbox) async {
        guard !retired, let reader, folder == expectedFolder, selected.isSupported(in: expectedFolder), selected != filter else { return }
        filter = selected
        #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
        invalidateTriageScope()
        if fixtureTriageStatus != .pending { fixtureTriageStatus = .idle }
        #endif
        let metricsStamp = invalidateNavigationMetrics()
        await reader.load(expectedFolder, query: activeSearch, filter: selected)
        await settleMailboxMetrics(reader: reader, stamp: metricsStamp)
    }

    public func search(_ draft: String, in expectedFolder: ReadOnlyClient.Mailbox) async {
        guard !retired, let reader, expectedFolder == folder,
              let reviewed = Self.reviewSearch(draft) else { return }
        activeSearch = reviewed
        #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
        invalidateTriageScope()
        if fixtureTriageStatus != .pending { fixtureTriageStatus = .idle }
        #endif
        let metricsStamp = invalidateNavigationMetrics()
        await reader.load(expectedFolder, query: reviewed, filter: filter)
        await settleMailboxMetrics(reader: reader, stamp: metricsStamp)
    }

    public static func reviewSearch(_ draft: String) -> String? {
        MailboxFieldSearch.query.reviewedQuery(draft)
    }

    public func loadMore(
        in expectedFolder: ReadOnlyClient.Mailbox, expectedSearch: String, cursor: String,
        expectedFilter: ReadOnlyClient.MailboxFilter = .all
    ) async {
        guard let reader, !retired, folder == expectedFolder, activeSearch == expectedSearch, filter == expectedFilter,
              reader.page?.folder == expectedFolder, reader.page?.nextCursor == cursor
        else { return }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        closeBinaryExport()
        #endif
        await reader.loadMore(expectedFolder: expectedFolder, expectedQuery: expectedSearch,
                              expectedCursor: cursor, expectedFilter: expectedFilter)
        if case .signedOut = reader.state, self.reader === reader {
            await signOut()
        }
    }

    public func open(
        messageID: String, in expectedFolder: ReadOnlyClient.Mailbox,
        expectedSearch: String? = nil, expectedFilter: ReadOnlyClient.MailboxFilter? = nil
    ) async {
        guard let reader, !retired, folder == expectedFolder, canOpenCurrentFolder,
              expectedSearch == nil || activeSearch == expectedSearch,
              expectedFilter == nil || filter == expectedFilter,
              let page = reader.page, page.folder == expectedFolder,
              let row = page.messages.firstIndex(where: { $0.id == messageID })
        else { return }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        closeBinaryExport()
        #endif
        await reader.open(row: row, expectedID: messageID, expectedFolder: expectedFolder,
                          expectedFilter: expectedFilter)
        if case .signedOut = reader.state, self.reader === reader {
            await signOut()
        }
    }

    #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
    public enum FixtureTriageStatus: Equatable { case idle, pending, confirmed, unconfirmed }
    private var fixtureTriageScope = UUID()

    private func invalidateTriageScope() {
        fixtureTriageScope = UUID()
        #if FLAREMAIL_DRAFT_SIMULATION
        simulation = DraftSimulation()
        #endif
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        closeBinaryExport()
        closeDraftFiles(draftFiles.id)
        closeVerifiedCollection()
        clearOrganization()
        closeComposition()
        #endif
    }

    public private(set) var fixtureTriageStatus: FixtureTriageStatus = .idle
    public var showsFixtureTriage: Bool {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        return !retired && mailboxEditsEnabled && folder == .inbox
        #else
        return !retired && origin.url.host == "127.0.0.1" && origin.url.port != nil && folder == .inbox
        #endif
    }

    public var showsArchiveRestore: Bool {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        return !retired && mailboxEditsEnabled && folder == .archive
        #else
        return !retired && origin.url.host == "127.0.0.1" && origin.url.port != nil && folder == .archive
        #endif
    }

    private var archiveRestoreRefreshRequired: [String: UUID] = [:]
    public func archiveRestoreNeedsRefresh(rowID: String) -> Bool {
        guard let reader, let oldLoad = archiveRestoreRefreshRequired[rowID] else { return false }
        return reader.latestMailboxLoadID == oldLoad
    }

    public func refreshAfterUnconfirmedRestore(rowID: String, query: String,
                                              filter expectedFilter: ReadOnlyClient.MailboxFilter,
                                              pageToken: UUID) async {
        guard !retired, fixtureTriageStatus != .pending, showsArchiveRestore,
              activeSearch == query, filter == expectedFilter,
              archiveRestoreNeedsRefresh(rowID: rowID), let reader,
              reader.fixtureTriagePageToken == pageToken else { return }
        let metricsStamp = invalidateNavigationMetrics()
        await reader.load(.archive, query: query, filter: expectedFilter)
        await settleMailboxMetrics(reader: reader, stamp: metricsStamp)
    }

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    public func changeArchiveFlag(_ action: ReadOnlyClient.TriageAction, rowID: String, query: String,
                                  filter: ReadOnlyClient.MailboxFilter, pageToken: UUID) async {
        guard action != .unarchive, action != .archive else { return }
        await performArchiveChange(action, rowID: rowID, query: query, filter: filter, pageToken: pageToken)
    }
    #endif

    public func restoreArchivedMessage(rowID: String, query: String,
                                       filter expectedFilter: ReadOnlyClient.MailboxFilter,
                                       pageToken: UUID) async {
        await performArchiveChange(.unarchive, rowID: rowID, query: query, filter: expectedFilter, pageToken: pageToken)
    }

    private func performArchiveChange(_ action: ReadOnlyClient.TriageAction, rowID: String, query: String,
                                      filter expectedFilter: ReadOnlyClient.MailboxFilter, pageToken: UUID) async {
        guard !Task.isCancelled, showsArchiveRestore, fixtureTriageStatus != .pending,
              !archiveRestoreNeedsRefresh(rowID: rowID), let reader,
              activeSearch == query, filter == expectedFilter,
              reader.fixtureTriagePageToken == pageToken, case .ready = reader.state,
              let page = reader.page, page.folder == .archive,
              let row = page.messages.first(where: { $0.id == rowID && $0.source == .inbound && $0.folder == .inbox && $0.starred != nil })
        else { return }
        let target = row.archiveFlagTarget(action)
        guard action == .unarchive || target != nil else { return }
        let scope = fixtureTriageScope
        fixtureTriageStatus = .pending
        invalidateNavigationMetrics()
        do {
            try await reader.triageFixture(action, row: row)
            guard !retired, self.reader === reader, fixtureTriageScope == scope,
                  showsArchiveRestore, activeSearch == query, filter == expectedFilter,
                  reader.fixtureTriagePageToken == pageToken else {
                if !retired, target != nil { archiveRestoreRefreshRequired[rowID] = reader.latestMailboxLoadID }
                if !retired { fixtureTriageStatus = .idle; await refreshNavigationMetrics() }
                return
            }
            let previousLoad = reader.latestMailboxLoadID
            await reader.load(.archive, query: query, filter: expectedFilter)
            guard !retired, self.reader === reader, fixtureTriageScope == scope,
                  folder == .archive, activeSearch == query, filter == expectedFilter else {
                if !retired { fixtureTriageStatus = .idle; await refreshNavigationMetrics() }
                return
            }
            if case .signedOut = reader.state { await signOut(); return }
            // The flag receipt can be derived from a pre-write snapshot. Only a
            // fresh matching row confirms it, even if the filter hides that row.
            let verified = target.map { flags in
                reader.latestMailboxLoadID != previousLoad && reader.page?.folder == .archive &&
                reader.page?.messages.contains(where: { fresh in
                    fresh.id == rowID && fresh.canEditArchiveFlags && fresh.archivedAt == row.archivedAt &&
                    fresh.read == flags.read && fresh.starred == flags.starred
                }) == true
            } ?? (action == .unarchive)
            if case .ready = reader.state, verified {
                fixtureTriageStatus = .confirmed
                await refreshNavigationMetrics()
            } else {
                archiveRestoreRefreshRequired[rowID] = reader.latestMailboxLoadID
                fixtureTriageStatus = .unconfirmed
            }
        } catch {
            guard !retired, self.reader === reader else { return }
            invalidateNavigationMetrics()
            archiveRestoreRefreshRequired[rowID] = reader.latestMailboxLoadID
            if await !session.authenticated { await signOut(); return }
            guard !retired, self.reader === reader else { return }
            fixtureTriageStatus = fixtureTriageScope == scope ? .unconfirmed : .idle
        }
    }

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    public private(set) var mailboxEditsEnabled = false
    public private(set) var automaticReadEnabled = true
    private var labelRefreshRequired: [String: UUID] = [:]
    private var ambiguousAutomaticReads = Set<String>()
    private var automaticReadRefreshRequired: [String: UUID] = [:]
    public func automaticReadNeedsRefresh(rowID: String) -> Bool {
        guard let reader, let oldLoad = automaticReadRefreshRequired[rowID] else { return false }
        return reader.latestMailboxLoadID == oldLoad
    }
    public func refreshAfterUnconfirmedRead(rowID: String) async {
        guard !retired, fixtureTriageStatus != .pending, automaticReadNeedsRefresh(rowID: rowID),
              let reader, folder == .inbox else { return }
        let query = activeSearch
        let currentFilter = filter
        let metricsStamp = invalidateNavigationMetrics()
        await reader.load(.inbox, query: query, filter: currentFilter)
        await settleMailboxMetrics(reader: reader, stamp: metricsStamp)
    }
    public func hasUnconfirmedAutomaticRead(rowID: String) -> Bool {
        ambiguousAutomaticReads.contains(rowID)
    }
    public var mailboxSwipeConsentToken: UUID { fixtureTriageScope }

    /// Resolve a device preference against this exact visible row. Recheck at
    /// swipe reveal, tap, and explicit confirmation; never mutate on a no-op.
    public func mailboxSwipeTriage(_ choice: MailSwipeAction, rowID: String, query: String,
                                  filter expectedFilter: ReadOnlyClient.MailboxFilter,
                                  pageToken: UUID, consentToken: UUID) -> ReadOnlyClient.TriageAction? {
        guard !retired, status == .ready, mailboxEditsEnabled, fixtureTriageStatus != .pending,
              fixtureTriageScope == consentToken,
              let reader, case .ready = reader.state, reader.fixtureTriagePageToken == pageToken,
              activeSearch.utf8.elementsEqual(query.utf8), filter == expectedFilter,
              let page = reader.page, page.folder == folder,
              rowID.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
              let row = page.messages.first(where: { $0.id == rowID && $0.source == .inbound && $0.folder == .inbox }),
              expectedFilter.subset != .unread || !row.read else { return nil }
        let action: ReadOnlyClient.TriageAction
        switch choice {
        case .markRead: action = .read
        case .markUnread: action = .unread
        case .star: action = .star
        case .unstar: action = .unstar
        case .archive: action = .archive
        case .restoreInbox: action = .unarchive
        case .none, .replyAll, .forward: return nil
        }
        if showsFixtureTriage {
            guard !automaticReadNeedsRefresh(rowID: rowID) else { return nil }
            if choice == .archive { return action }
            return choice.appliesToFlags(read: row.read, starred: row.starred) ? action : nil
        }
        if showsArchiveRestore {
            guard !archiveRestoreNeedsRefresh(rowID: rowID), row.starred != nil else { return nil }
            if choice == .restoreInbox { return action }
            return row.archiveFlagTarget(action) != nil ? action : nil
        }
        return nil
    }

    public func setAutomaticReadEnabled(_ enabled: Bool) {
        automaticReadEnabled = enabled
    }

    /// Called only after the currently visible, fully loaded reader completes
    /// its dwell. Share the existing explicit mutation serialization gate.
    public func markVisibleInboundRead(
        rowID: String, query: String, filter expectedFilter: ReadOnlyClient.MailboxFilter,
        pageToken: UUID
    ) async {
        guard binaryExport == nil, activeSearch.isEmpty, automaticReadEnabled, !Task.isCancelled, showsFixtureTriage,
              fixtureTriageStatus != .pending, !ambiguousAutomaticReads.contains(rowID),
              let reader, activeSearch == query, filter == expectedFilter,
              reader.fixtureTriagePageToken == pageToken, case .ready = reader.state,
              reader.body != nil,
              let page = reader.page, page.folder == .inbox,
              let index = reader.selection, page.messages.indices.contains(index),
              let row = page.messages.first(where: { $0.id == rowID && $0.source == .inbound && !$0.read }),
              page.messages[index].id == rowID else { return }
        let scope = fixtureTriageScope
        fixtureTriageStatus = .pending
        invalidateNavigationMetrics()
        do {
            try await reader.triageFixture(.read, row: row)
            guard !retired, self.reader === reader, fixtureTriageScope == scope,
                  showsFixtureTriage, activeSearch == query, filter == expectedFilter,
                  reader.fixtureTriagePageToken == pageToken else {
                if !retired { fixtureTriageStatus = .idle; await refreshNavigationMetrics() }
                return
            }
            reader.applyConfirmedRead(rowID: rowID, pageToken: pageToken)
            fixtureTriageStatus = .confirmed
            await refreshNavigationMetrics()
        } catch {
            invalidateNavigationMetrics()
            ambiguousAutomaticReads.insert(rowID)
            automaticReadRefreshRequired[rowID] = reader.latestMailboxLoadID
            if !retired {
                if await !session.authenticated { await signOut(); return }
                fixtureTriageStatus = fixtureTriageScope == scope ? .unconfirmed : .idle
            }
        }
    }

    public func setMailboxEditsEnabled(_ enabled: Bool) {
        guard !retired, status == .ready, fixtureTriageStatus != .pending else { return }
        #if FLAREMAIL_INTERNAL_OUTBOUND
        guard !outboundOperationPending else { return }
        outboundReviewToken = nil
        #endif
        cancelNewLabel()
        cancelTextReview()
        clearRestore()
        closeCreation()
        // Invalidate the previous window synchronously before exposing the
        // new permission. An off/on cycle must never revive a frozen frame.
        invalidateTriageScope()
        mailboxEditsEnabled = enabled
        fixtureTriageStatus = .idle
    }

    public var formattingScope: UUID { fixtureTriageScope }

    private func inlineSource(rowID: String, page: UUID) -> InlineSource? {
        guard !retired, !Task.isCancelled, status == .ready, activeSearch.isEmpty, canOpenCurrentFolder,
              binaryExport == nil, fixtureTriageStatus != .pending,
              let reader, case .ready = reader.state, reader.offersFormatting,
              reader.fixtureTriagePageToken == page, let loaded = reader.page, loaded.folder == folder,
              let index = reader.selection, loaded.messages.indices.contains(index),
              loaded.messages[index].id.utf8.elementsEqual(rowID.utf8) else { return nil }
        return loaded.messages[index].inlineSource
    }

    public func inlineDocument(rowID: String, page: UUID) async -> InlineReading? {
        guard let source = inlineSource(rowID: rowID, page: page) else { return nil }
        let connection = generation, scope = formattingScope
        func current() -> Bool {
            connection == generation && scope == formattingScope && inlineSource(rowID: rowID, page: page) == source
        }
        do {
            let target = try source.resolve(await session.organizationDirectory())
            guard current() else { return nil }
            let document = try await session.inlineReading(source, target: target, page: page,
                                                            connection: connection, scope: scope)
            return current() && document.current ? document : nil
        } catch {
            if !(await session.authenticated), !retired { await signOut() }
            return nil
        }
    }

    public func inlineImage(_ document: InlineReading, index: Int) async -> InlineRaster? {
        func current() -> Bool {
            document.current && generation == document.connection && formattingScope == document.scope &&
                inlineSource(rowID: document.source.id, page: document.page) == document.source
        }
        guard current(), document.manifest.slots.indices.contains(index) else { return nil }
        do {
            let target = try document.source.resolve(await session.organizationDirectory())
            guard current(), target.domain.utf8.elementsEqual(document.manifest.target.domain.utf8) else { return nil }
            let raster = try await session.inlineRaster(document, index: index)
            return current() ? raster : nil
        } catch {
            if !(await session.authenticated), !retired { await signOut() }
            return nil
        }
    }

    public func formattedText(rowID: String, pageToken: UUID) async -> AttributedString? {
        guard !retired, status == .ready, let reader, canOpenCurrentFolder, activeSearch.isEmpty,
              reader.page?.folder == folder, !Task.isCancelled else { return nil }
        let scope = formattingScope, connection = generation
        do {
            let result = try await reader.formattedText(rowID: rowID, pageToken: pageToken)
            guard !retired, self.reader === reader, reader.fixtureTriagePageToken == pageToken,
                  status == .ready, generation == connection, formattingScope == scope,
                  reader.page?.folder == folder, activeSearch.isEmpty, !Task.isCancelled else { return nil }
            return result
        } catch {
            if !(await session.authenticated), !retired { await signOut() }
            return nil
        }
    }

    public private(set) var aiOverview: AIOverview?
    public private(set) var aiLoading = false
    public private(set) var aiDenied = false
    private var aiGeneration = UUID()

    public func clearAIOverview() {
        aiGeneration = UUID()
        aiOverview = nil
        aiLoading = false
        aiDenied = false
    }

    public func loadAIOverview() async {
        guard !retired, status == .ready, !aiLoading, !Task.isCancelled else { return }
        clearAIOverview()
        let stamp = aiGeneration
        aiLoading = true
        defer { if stamp == aiGeneration { aiLoading = false } }
        do {
            let summary = try await session.ownerAIOverview()
            guard !retired, stamp == aiGeneration, !Task.isCancelled else { return }
            aiDenied = summary == nil
            aiOverview = summary
        } catch {
            if !(await session.authenticated) { await signOut() }
        }
    }

    public private(set) var mcpAudit: MCPAudit?
    public private(set) var mcpLoading = false
    public private(set) var mcpDenied = false
    private var auditGeneration = UUID()

    public func clearMCPAudit() {
        auditGeneration = UUID()
        mcpAudit = nil
        mcpLoading = false
        mcpDenied = false
    }

    public func loadMCPAudit(older: Bool = false) async {
        guard !retired, status == .ready, !mcpLoading, !Task.isCancelled else { return }
        let cursor = older ? mcpAudit?.next : nil
        guard !older || cursor != nil else { return }
        clearMCPAudit()
        let stamp = auditGeneration
        mcpLoading = true
        defer { if stamp == auditGeneration { mcpLoading = false } }
        do {
            let page = try await session.ownerAudit(after: cursor)
            guard !retired, stamp == auditGeneration, !Task.isCancelled else { return }
            mcpDenied = page == nil
            mcpAudit = page
        } catch {
            if !(await session.authenticated) { await signOut() }
        }
    }

    public private(set) var routingStatus: RoutingStatus?
    public private(set) var routingLoading = false
    private var routingGeneration = UUID()

    public private(set) var savedSender: RoutingStatus.Sender?
    public private(set) var senderSelection: UUID?
    public private(set) var senderLoading = false
    private var senderGeneration = UUID()

    public func clearSavedSender() {
        senderGeneration = UUID()
        savedSender = nil
        senderSelection = nil
        senderLoading = false
    }

    public func loadSavedSender(_ address: RoutingStatus.Address) async {
        guard !retired, status == .ready, !Task.isCancelled, !routingLoading,
              let routingStatus, routingStatus.supportsSender(address) else { return }
        clearSavedSender()
        let stamp = senderGeneration
        senderSelection = address.observation
        senderLoading = true
        defer { if stamp == senderGeneration { senderLoading = false } }
        do {
            let value = try await session.savedSender(address, in: routingStatus)
            guard !retired, status == .ready, stamp == senderGeneration, !Task.isCancelled else { return }
            savedSender = value
        } catch {
            if !(await session.authenticated) { await signOut() }
        }
    }

    public func clearRoutingStatus() {
        clearSavedSender()
        routingGeneration = UUID()
        routingStatus = nil
        routingLoading = false
    }

    public func loadRoutingStatus() async {
        guard !retired, status == .ready, !routingLoading, !Task.isCancelled else { return }
        clearRoutingStatus()
        let stamp = routingGeneration
        routingLoading = true
        defer { if stamp == routingGeneration { routingLoading = false } }
        do {
            let value = try await session.savedRoutingStatus()
            guard !retired, stamp == routingGeneration, !Task.isCancelled else { return }
            routingStatus = value
        } catch {
            if !(await session.authenticated) { await signOut() }
        }
    }

    public private(set) var identityCounts = IdentityCounts() {
        didSet {
            if let source = composition.source, !compositionCurrent(source) { closeComposition() }
            if let source = draftFiles.source, !compositionCurrent(source) { closeDraftFiles(draftFiles.id) }
        }
    }

    private func currentSentTarget(_ details: SentMetadata, pageToken: UUID) -> SentDetailTarget? {
        guard let target = details.detailTarget, !retired, !Task.isCancelled, status == .ready,
              folder == .sent, target.isSearch == !activeSearch.isEmpty,
              let reader, reader.fixtureTriagePageToken == pageToken,
              case .ready = reader.state, let page = reader.page, page.folder == .sent,
              let proof = page.typedSent, proof.owner == target.owner,
              proof.matches(query: activeSearch, filter: filter),
              page.messages.contains(where: { $0.sentDetailTarget == target && $0.canShowSentMetadata })
        else { return nil }
        return target
    }

    public func sentPlainText(_ details: SentMetadata, pageToken: UUID) async -> String? {
        await sentContent(details, pageToken: pageToken)?.text
    }

    public func sentContent(_ details: SentMetadata, pageToken: UUID) async -> SentMessageContent? {
        guard let target = currentSentTarget(details, pageToken: pageToken) else { return nil }
        guard !target.isSearch || canVerifySentSearch(details, pageToken: pageToken) else { return nil }
        let stamp = UUID()
        closeBinaryExport()
        sentBodyObservation = (stamp, target, pageToken)
        discardSentDownload()
        let content: SentMessageContent?
        if target.isSearch {
            guard let page = reader?.page, let scope = ActiveSearchScope(page, target: target) else { return nil }
            guard let load = reader?.latestMailboxLoadID else { return nil }
            if sentSearchLoad != load {
                sentSearchLoad = load
                failedSearchReads.removeAll()
            }
            guard failedSearchReads.insert(target.nonce).inserted else { return nil }
            let selection = try? await session.selectActiveSearch(scope) {
                self.sentBodyObservation?.id == stamp && self.currentSentTarget(details, pageToken: pageToken) == target
            }
            guard await session.authenticated else { await signOut(); return nil }
            guard let selection, sentBodyObservation?.id == stamp,
                  currentSentTarget(details, pageToken: pageToken) == target else { return nil }
            let text = try? await session.readActiveSearch(selection)
            content = text.map { SentMessageContent(text: $0, attachments: nil) }
        } else {
            content = try? await session.typedSentContent(target)
        }
        guard await session.authenticated else { await signOut(); return nil }
        guard currentSentTarget(details, pageToken: pageToken) == target, sentBodyObservation?.id == stamp else { return nil }
        if target.isSearch && content != nil { failedSearchReads.remove(target.nonce) }
        sentBodyObservation = content.map { ($0.observation, target, pageToken) }
        return content
    }

    private var inboundSearchRequest: UUID?
    private var inboundSearchLoad: UUID?
    private var failedInboundReads = Set<UUID>()

    private func currentInboundSearch(_ row: ReadOnlyClient.Summary, pageToken: UUID) -> ActiveSearchScope? {
        guard !retired, !Task.isCancelled, status == .ready, folder == .inbox, !activeSearch.isEmpty,
              let reader, case .ready = reader.state, reader.fixtureTriagePageToken == pageToken,
              let page = reader.page, page.folder == .inbox, let scope = row.inboxSearchScope,
              scope.query.utf8.elementsEqual(activeSearch.utf8), scope.filter == filter.rawValue,
              scope.category == filter.category.rawValue,
              let current = page.messages.first(where: { $0.id == row.id }),
              current.inboxSearchScope?.nonce == scope.nonce,
              current.read == scope.read, current.starred == scope.starred else { return nil }
        return scope
    }

    public func canVerifyInboundSearch(_ row: ReadOnlyClient.Summary, pageToken: UUID) -> Bool {
        guard let scope = currentInboundSearch(row, pageToken: pageToken) else { return false }
        return reader?.latestMailboxLoadID != inboundSearchLoad || !failedInboundReads.contains(scope.nonce)
    }

    public func inboundSearchText(_ row: ReadOnlyClient.Summary, pageToken: UUID) async -> String? {
        guard let scope = currentInboundSearch(row, pageToken: pageToken), let load = reader?.latestMailboxLoadID
        else { return nil }
        if inboundSearchLoad != load {
            failedInboundReads.removeAll()
            inboundSearchLoad = load
        }
        guard failedInboundReads.insert(scope.nonce).inserted else { return nil }
        let request = UUID()
        inboundSearchRequest = request
        defer { if inboundSearchRequest == request { inboundSearchRequest = nil } }
        let selection = try? await session.selectActiveSearch(scope) {
            self.inboundSearchRequest == request &&
                self.currentInboundSearch(row, pageToken: pageToken)?.nonce == scope.nonce
        }
        guard await session.authenticated else { await signOut(); return nil }
        guard let selection, inboundSearchRequest == request,
              currentInboundSearch(row, pageToken: pageToken)?.nonce == scope.nonce else { return nil }
        if row.source == .workspace {
            // Workspace messages use a saved To mailbox, not an inbound envelope.
            let directory = try? await session.countIdentities()
            guard await session.authenticated else { await signOut(); return nil }
            guard inboundSearchRequest == request,
                  currentInboundSearch(row, pageToken: pageToken)?.nonce == scope.nonce,
                  let directory, selection.matchesWorkspaceRecipient(row.toEmail, in: directory)
            else { return nil }
        }
        let text = try? await session.readActiveSearch(selection)
        guard await session.authenticated else { await signOut(); return nil }
        guard let text, inboundSearchRequest == request,
              currentInboundSearch(row, pageToken: pageToken)?.nonce == scope.nonce else { return nil }
        failedInboundReads.remove(scope.nonce)
        return text
    }

    private var sentSearchLoad: UUID?
    private var failedSearchReads = Set<UUID>()

    public func canVerifySentSearch(_ details: SentMetadata, pageToken: UUID) -> Bool {
        guard let target = currentSentTarget(details, pageToken: pageToken), let page = reader?.page,
              sentSearchLoad != reader?.latestMailboxLoadID || !failedSearchReads.contains(target.nonce) else { return false }
        return ActiveSearchScope(page, target: target) != nil
    }

    #if os(iOS)
    private static let cleanInterruptedExports: Void = ExportLease.cleanInterrupted(in:FileManager.default.temporaryDirectory)
    #endif
    public private(set) var binaryExport: ExportWindow?

    public func inboxExport(_ index: Int, rowID: String, pageToken: UUID) -> ExportSource? {
        guard let file = reader?.binaryChoices[index], file.id == rowID, currentExport(file,page:pageToken)
        else { return nil }
        return file
    }

    public func sentExport(_ details: SentMetadata, pageToken: UUID, content: SentMessageContent,
                           index: Int) -> ExportSource? {
        guard let target = currentSentTarget(details,pageToken:pageToken), !target.isSearch,
              let row = reader?.page?.messages.first(where:{ $0.sentDetailTarget == target }),
              row.exportProjection, content.exportProjection,
              let address = row.senderAddressId, let files = content.attachments, files.indices.contains(index),
              !files[index].inline, files[index].noContentID else { return nil }
        let item = files[index]
        let file = ExportSource(observation:content.observation,inbound:false,owner:target.owner,id:target.id,
            address:address,email:details.from,sentAt:details.sentAt,fileID:item.id,filename:item.filename,
            mime:item.mediaType,size:item.byteCount,digest:item.sha256)
        return currentExport(file,page:pageToken) ? file : nil
    }

    private func currentExport(_ file: ExportSource, page: UUID) -> Bool {
        guard !retired, status == .ready, activeSearch.isEmpty, file.eligible, fixtureTriageStatus != .pending,
              let reader, case .ready = reader.state, reader.fixtureTriagePageToken == page,
              let loaded = reader.page, loaded.folder == folder else { return false }
        if file.inbound {
            guard folder == .inbox, let selected = reader.selection, loaded.messages.indices.contains(selected),
                  loaded.messages[selected].id == file.id, loaded.messages[selected].archivedAt == nil else { return false }
            return reader.binaryChoices.values.contains { $0.observation == file.observation }
        }
        guard folder == .sent, let body = sentBodyObservation, body.id == file.observation,
              body.page == page, !body.target.isSearch, body.target.id == file.id, body.target.owner == file.owner,
              loaded.typedSent?.matches(query:"",filter:filter) == true,
              let row = loaded.messages.first(where:{ $0.sentDetailTarget == body.target }) else { return false }
        return row.archivedAt == nil && row.senderAddressId == file.address && row.fromEmail == file.email &&
            row.sentAt == file.sentAt && row.canShowSentMetadata
    }

    public func beginExport(_ source: ExportSource, page: UUID) -> ExportWindow? {
        guard binaryExport == nil, currentExport(source,page:page) else { return nil }
        let window = ExportWindow(source:source,page:page,scope:fixtureTriageScope,connection:generation)
        binaryExport = window
        return window
    }

    public func exportIsCurrent(_ window: ExportWindow) -> Bool {
        binaryExport === window && generation == window.connection && fixtureTriageScope == window.scope &&
            .now < window.deadline && currentExport(window.source,page:window.page)
    }

    public func endExport(_ window: ExportWindow) {
        if binaryExport === window { closeBinaryExport() }
    }

    private func closeBinaryExport() {
        binaryExport?.clear(.closed)
        binaryExport = nil
    }

    public func checkExport(_ window: ExportWindow) async {
        guard window.phase == .initial else { return }
        await performExport(window,.checking)
    }

    public func confirmDownload(_ window: ExportWindow) async {
        guard window.phase == .review else { return }
        await performExport(window,.downloading)
    }

    public func prepareFilesCopy(_ window: ExportWindow) async {
        guard window.phase == .verified else { return }
        await performExport(window,.staging)
    }

    private func performExport(_ window: ExportWindow, _ step: ExportWindow.Phase) async {
        let file = window.source
        func check() throws {
            guard exportIsCurrent(window), !Task.isCancelled else { throw CancellationError() }
        }
        do {
            try check()
            window.phase = step
            let raw = try await session.organizationDirectory()
            try check()
            let domain = try file.domain(raw)
            if step == .checking {
                let reply = try await session.binaryFile(file,domain:domain,pin:nil)
                try check()
                window.pin = try ExportPin(file,domain:domain,metadata:reply.body)
                window.phase = .review
                return
            }
            guard let pin = window.pin, pin.domain == domain else { throw PREPasswordSession.Failure.invalidResponse }
            if step == .downloading {
                let reply = try await session.binaryFile(file,domain:domain,pin:pin)
                try check()
                window.bytes = reply.body
                window.phase = .verified
                return
            }
            // A separate Save gesture checks membership and object version again
            // without fetching the bytes a second time.
            let reply = try await session.binaryFile(file,domain:domain,pin:nil)
            try check()
            let current = try ExportPin(file,domain:domain,metadata:reply.body)
            guard current.scopeRevision == pin.scopeRevision, current.revision == pin.revision,
                  current.sha256 == pin.sha256, let bytes = window.bytes else {
                throw PREPasswordSession.Failure.invalidResponse
            }
            let lease = try await ExportLease.stage(pin,bytes:bytes)
            try check()
            window.lease = lease
            window.bytes = nil
            window.phase = .picking
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard binaryExport === window else { return }
            if !exportIsCurrent(window) || Task.isCancelled { endExport(window) }
            else { window.clear(.unavailable) }
        }
    }

    @ObservationIgnored private var inboundFileStamp = UUID()

    private func currentFile(_ index: Int, rowID: String, pageToken: UUID) -> InboundFileTarget? {
        guard !retired, !Task.isCancelled, status == .ready, folder == .inbox, activeSearch.isEmpty,
              let reader, case .ready = reader.state, reader.fixtureTriagePageToken == pageToken,
              let page = reader.page, page.folder == .inbox, let selected = reader.selection,
              page.messages.indices.contains(selected), page.messages[selected].id == rowID,
              let file = reader.inboundFiles[index], file.id == rowID else { return nil }
        return file
    }

    public func canCheckInboundFile(_ index: Int, rowID: String, pageToken: UUID) -> Bool {
        currentFile(index, rowID: rowID, pageToken: pageToken) != nil
    }

    public func discardInboundFile() { inboundFileStamp = UUID() }

    public func checkInboundFile(_ index: Int, rowID: String, pageToken: UUID,
                                 visible: @MainActor () -> Bool = { true }) async -> InboundFileSelection? {
        guard visible(), let file = currentFile(index, rowID: rowID, pageToken: pageToken) else { return nil }
        discardInboundFile()
        let stamp = inboundFileStamp
        // Client-only lifetime, measured from the first explicit gesture.
        let deadline = ContinuousClock.now.advanced(by: .seconds(300))
        func valid() -> Bool {
            visible() && inboundFileStamp == stamp && .now < deadline &&
                currentFile(index, rowID: rowID, pageToken: pageToken)?.observation == file.observation
        }
        let result = try? await session.reviewInboundFile(file, deadline: deadline)
        guard await session.authenticated else { await signOut(); return nil }
        guard valid(), let review = result else { return nil }
        let matches = try? await session.currentRecipient(review)
        guard await session.authenticated else { await signOut(); return nil }
        guard valid(), matches == true else { return nil }
        let pin = try? await session.checkInboundFile(review)
        guard await session.authenticated else { await signOut(); return nil }
        guard valid(), let pin else { return nil }
        let selection = InboundFileSelection(review: review, pin: pin)
        inboundFileStamp = selection.token
        return selection
    }

    public func readInboundFile(_ choice: InboundFileSelection, index: Int, pageToken: UUID,
                                visible: @MainActor () -> Bool = { true }) async -> String? {
        guard visible(), inboundFileStamp == choice.token,
              currentFile(index, rowID: choice.file.id, pageToken: pageToken)?.observation == choice.file.observation
        else { return nil }
        discardInboundFile()
        let stamp = inboundFileStamp
        let matches = try? await session.currentRecipient(choice.review)
        guard await session.authenticated else { await signOut(); return nil }
        guard visible(), matches == true, inboundFileStamp == stamp, .now < choice.deadline,
              currentFile(index, rowID: choice.file.id, pageToken: pageToken)?.observation == choice.file.observation
        else { return nil }
        let text = try? await session.downloadInboundText(choice)
        guard await session.authenticated else { await signOut(); return nil }
        guard visible(), inboundFileStamp == stamp, .now < choice.deadline,
              currentFile(index, rowID: choice.file.id, pageToken: pageToken)?.observation == choice.file.observation
        else { return nil }
        return text
    }

    private var sentBodyObservation: (id: UUID, target: SentDetailTarget, page: UUID)?
    private var sentFileStamp = UUID()

    public func discardSentDownload() { sentFileStamp = UUID() }

    public func prepareSentDownload(_ details: SentMetadata, pageToken: UUID, content: SentMessageContent,
                                    index: Int) async -> SentFileSelection? {
        guard let target = currentSentTarget(details, pageToken: pageToken), !target.isSearch,
              sentBodyObservation?.id == content.observation, sentBodyObservation?.target == target,
              sentBodyObservation?.page == pageToken, let files = content.attachments,
              files.indices.contains(index), files[index].supportsTextDownload else { return nil }
        discardSentDownload()
        let stamp = sentFileStamp
        let selection = try? await session.checkSentFile(target, file: files[index])
        guard await session.authenticated else { await signOut(); return nil }
        guard stamp == sentFileStamp, let selection, sentBodyObservation?.id == content.observation,
              currentSentTarget(details, pageToken: pageToken) == target else { return nil }
        sentFileStamp = selection.token
        return selection
    }

    public func readSentDownload(_ selection: SentFileSelection, details: SentMetadata, pageToken: UUID) async -> String? {
        guard selection.token == sentFileStamp, sentBodyObservation?.page == pageToken,
              currentSentTarget(details, pageToken: pageToken) == selection.target
        else { return nil }
        discardSentDownload()
        let stamp = sentFileStamp
        let value = try? await session.downloadSentText(selection)
        guard await session.authenticated else { await signOut(); return nil }
        guard sentFileStamp == stamp, currentSentTarget(details, pageToken: pageToken) == selection.target
        else { return nil }
        return value
    }

    public func sentTimeline(_ details: SentMetadata, pageToken: UUID) async -> SentDeliveryTimeline? {
        guard details.canReadTimeline, let target = currentSentTarget(details, pageToken: pageToken) else { return nil }
        let timeline = try? await session.typedSentTimeline(target, status: details.status)
        guard await session.authenticated else { await signOut(); return nil }
        return currentSentTarget(details, pageToken: pageToken) == target ? timeline : nil
    }

    public func sentHeaders(rowID: String, pageToken: UUID) async -> SentMetadata? {
        guard !retired, !Task.isCancelled, status == .ready, folder == .sent,
              let reader, reader.fixtureTriagePageToken == pageToken, case .ready = reader.state,
              let page = reader.page, page.folder == .sent,
              let row = page.messages.first(where: { $0.id == rowID }), row.canShowSentMetadata
        else { return nil }
        if row.isSentSearchResult || !activeSearch.isEmpty {
            guard let headers = row.searchedHeaders, headers.isSearchResult else { return nil }
            guard await session.authenticated else { await signOut(); return nil }
            return currentSentTarget(headers, pageToken: pageToken) == nil ? nil : headers
        }
        let result = try? await session.sentMetadata(for: row)
        guard await session.authenticated else { await signOut(); return nil }
        guard !retired, !Task.isCancelled, status == .ready, folder == .sent,
              self.reader === reader, reader.fixtureTriagePageToken == pageToken, case .ready = reader.state
        else { return nil }
        return result
    }

    public func clearIdentityCounts() { identityCounts = IdentityCounts() }

    public func backToCountIdentities() {
        let catalog = identityCounts.options
        clearIdentityCounts()
        identityCounts.options = catalog
    }

    public func showCountIdentities() async {
        guard !retired, status == .ready, !Task.isCancelled, !identityCounts.loading else { return }
        clearIdentityCounts()
        await fetchIdentityCounts()
    }

    public func showCounts(for option: IdentityCounts.Option) async {
        guard !retired, status == .ready, !Task.isCancelled, !identityCounts.loading,
              identityCounts.options.contains(option),
              identityCounts.selected == nil || identityCounts.selected == option else { return }
        backToCountIdentities()
        identityCounts.selected = option
        await fetchIdentityCounts()
    }

    public func backToCounts() { identityCounts.mail = nil }

    public func closeIdentityLabels() {
        guard identityCounts.mail == nil else { return }
        identityCounts.catalog = nil
    }

    public func showIdentityLabels(in snapshot: IdentityCounts) async {
        guard !retired, status == .ready, !Task.isCancelled,
              identityCounts.stamp == snapshot.stamp, identityCounts.catalog?.stamp == snapshot.catalog?.stamp,
              identityCounts.mail == nil, identityCounts.totals != nil,
              identityCounts.selected?.supportsSearch == true, identityCounts.catalog?.loading != true else { return }
        let request = IdentityCounts.LabelCatalog()
        identityCounts.catalog = request
        defer {
            if identityCounts.catalog?.stamp == request.stamp { identityCounts.catalog?.loading = false }
        }
        do {
            let catalog = try await verifiedLabelCatalog()
            guard !retired, identityCounts.catalog?.stamp == request.stamp, !Task.isCancelled else { return }
            identityCounts.catalog?.labels = catalog.labels
        } catch {
            guard await session.authenticated else { await signOut(); return }
            guard !retired, identityCounts.catalog?.stamp == request.stamp, !Task.isCancelled else { return }
            identityCounts.catalog?.failed = true
        }
    }

    public func chooseIdentityLabel(_ label: MailCollection.Label, in snapshot: IdentityCounts.LabelCatalog) async {
        guard !retired, status == .ready, !Task.isCancelled, identityCounts.mail == nil,
              identityCounts.selected?.supportsSearch == true, identityCounts.totals != nil,
              let catalog = identityCounts.catalog, catalog.stamp == snapshot.stamp, !catalog.loading, !catalog.failed,
              catalog.labels.contains(where: { $0.id == label.id && $0.name.utf8.elementsEqual(label.name.utf8) })
        else { return }
        identityCounts.mail = IdentityMail(scope: .label, category: .all, label: label)
        await fetchIdentityPage()
    }

    public func showIdentityMail(_ scope: IdentityMail.Scope, category: IdentityMail.Category = .all) async {
        guard scope != .label, identityCounts.catalog == nil, category == .all || scope.folder == "inbox",
              scope != .starred || identityCounts.selected?.supportsSearch == true else { return }
        guard !retired, status == .ready, !Task.isCancelled, identityCounts.selected != nil,
              identityCounts.totals != nil, !identityCounts.loading else { return }
        identityCounts.mail = IdentityMail(scope: scope, category: category)
        await fetchIdentityPage()
    }

    /// A submitted search can be widened only through an explicit clear.
    public func reviseIdentityMail(_ page: IdentityMail, _ action: IdentityMail.Action) async {
        guard !retired, status == .ready, !Task.isCancelled,
              identityCounts.mail?.stamp == page.stamp, identityCounts.mail?.reading == nil,
              let option = identityCounts.selected, identityCounts.totals != nil else { return }
        var category = page.category
        var criteria = page.criteria
        var subset = page.subset
        switch action {
        case .subset(let value):
            guard page.scope == .label, page.label != nil else { return }
            subset = value
        case .reload: break
        case .clear: criteria = nil
        case .category(let next):
            guard page.scope.folder == "inbox" else { return }
            category = next
        case .search(let form):
            guard option.supportsSearch, IdentityMail.canSearch(form) else { return }
            criteria = form
        }
        identityCounts.mail = IdentityMail(scope: page.scope, category: category, criteria: criteria,
                                           label: page.label, subset: subset)
        await fetchIdentityPage()
    }

    public func closeIdentityText() { identityCounts.mail?.reading = nil }

    public func openIdentityText(_ row: IdentityMail.Row) async {
        guard !retired, status == .ready, !Task.isCancelled, let page = identityCounts.mail,
              !page.loading, page.reading == nil,
              let current = page.rows.first(where: { $0.token == row.token }),
              let target = current.target else { return }
        let selection = IdentityMail.Reading(row: current)
        identityCounts.mail?.reading = selection
        do {
            let text = try await session.readCollectionText(target)
            guard !retired, identityCounts.mail?.reading?.stamp == selection.stamp, !Task.isCancelled else { return }
            identityCounts.mail?.reading?.text = text
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard !retired, identityCounts.mail?.reading?.stamp == selection.stamp, !Task.isCancelled else { return }
            identityCounts.mail?.reading?.failed = true
        }
    }

    /// An explicit proof read never enters the ordinary collection reader.
    public func verifyIdentityText(_ row: IdentityMail.Row) async {
        guard !retired, status == .ready, !Task.isCancelled, let option = identityCounts.selected,
              let page = identityCounts.mail, page.canVerify(row),
              let currentRow = page.rows.first(where: { $0.token == row.token }),
              let scope = currentRow.proofScope else { return }
        let opening = IdentityMail.Reading(row: currentRow)
        identityCounts.mail?.attempted.insert(row.token)
        identityCounts.mail?.reading = opening
        let current: @MainActor @Sendable () -> Bool = {
            !self.retired && self.status == .ready && !Task.isCancelled &&
                self.identityCounts.selected == option && self.identityCounts.mail?.stamp == page.stamp &&
                self.identityCounts.mail?.reading?.stamp == opening.stamp
        }
        do {
            let catalog = try await session.countIdentities()
            guard current(), catalog == identityCounts.options, catalog.contains(option)
            else { throw PREPasswordSession.Failure.denied }
            let selection = try await session.selectActiveSearch(scope, isCurrent: current)
            guard current() else { return }
            let text = try await session.readActiveSearch(selection)
            guard current() else { return }
            identityCounts.mail?.reading?.text = text
            identityCounts.mail?.attempted.remove(row.token)
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard identityCounts.mail?.reading?.stamp == opening.stamp else { return }
            identityCounts.mail?.reading?.failed = true
        }
    }

    public func moreIdentityMail() async {
        guard identityCounts.mail?.hasMore == true, identityCounts.mail?.failed == false else { return }
        await fetchIdentityPage()
    }

    private func fetchIdentityPage() async {
        guard !retired, status == .ready, !Task.isCancelled, let option = identityCounts.selected,
              let page = identityCounts.mail, page.reading == nil, !page.loading else { return }
        identityCounts.mail?.loading = true
        defer {
            if identityCounts.mail?.stamp == page.stamp { identityCounts.mail?.loading = false }
        }
        do {
            if page.requiresTypedPage {
                guard option.supportsSearch, page.criteria == nil || !page.query.isEmpty
                else { throw PREPasswordSession.Failure.invalidResponse }
                let directory = try await session.countIdentities()
                guard !retired, identityCounts.mail?.stamp == page.stamp, !Task.isCancelled else { return }
                guard directory == identityCounts.options, directory.contains(option)
                else { throw PREPasswordSession.Failure.invalidResponse }
            }
            if page.scope == .label {
                guard let label = page.label else { throw PREPasswordSession.Failure.invalidResponse }
                let fresh = try await verifiedLabelCatalog()
                guard !retired, identityCounts.mail?.stamp == page.stamp, !Task.isCancelled else { return }
                guard fresh.labels.contains(where: { $0.id == label.id && $0.name.utf8.elementsEqual(label.name.utf8) })
                else { throw PREPasswordSession.Failure.invalidResponse }
            }
            let data = try await session.identityMail(for: option, scope: page.scope, category: page.category,
                                                      query: page.query, cursor: page.cursor,
                                                      label: page.label, subset: page.subset)
            guard !retired, identityCounts.mail?.stamp == page.stamp, !Task.isCancelled else { return }
            let directory = identityCounts
            try identityCounts.mail?.receive(data, option: option, directory: directory)
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard !retired, identityCounts.mail?.stamp == page.stamp, !Task.isCancelled else { return }
            if page.requiresTypedPage {
                // A failed recheck also invalidates results from preceding pages.
                identityCounts.mail = IdentityMail(scope: page.scope, category: page.category, criteria: page.criteria,
                                                   label: page.label, subset: page.subset)
            }
            identityCounts.mail?.failed = true
        }
    }

    private func fetchIdentityCounts() async {
        let stamp = identityCounts.stamp
        identityCounts.loading = true
        defer { if identityCounts.stamp == stamp { identityCounts.loading = false } }
        do {
            if let option = identityCounts.selected {
                let totals = try await session.scopedMetrics(for: option)
                guard !retired, identityCounts.stamp == stamp, !Task.isCancelled else { return }
                identityCounts.totals = totals
            } else {
                let catalog = try await session.countIdentities()
                guard !retired, identityCounts.stamp == stamp, !Task.isCancelled else { return }
                identityCounts.options = catalog
            }
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard !retired, identityCounts.stamp == stamp, !Task.isCancelled else { return }
            identityCounts.failed = true
        }
    }

    public private(set) var verifiedCollection: VerifiedCollection?
    private var collectionExpiry: Task<Void, Never>?

    public func closeVerifiedCollection() {
        collectionExpiry?.cancel()
        collectionExpiry = nil
        verifiedCollection = nil
    }

    private func supports(_ source: VerifiedCollection.Source) -> Bool {
        guard !retired, status == .ready else { return false }
        if source == .archive { return folder == .archive && activeSearch.isEmpty && filter == .all }
        guard !collection.loading, !collection.failed, collection.reading == nil,
              collection.query.isEmpty, collection.filter == .all else { return false }
        switch source {
        case .starred: return collection.section == .starred
        case .label(let label): return collection.section == .labels && collection.selected == label
        case .archive: return false
        }
    }

    public func startVerifiedCollection(_ source: VerifiedCollection.Source) async {
        guard supports(source), !Task.isCancelled else { return }
        closeVerifiedCollection()
        await fetchVerified(VerifiedCollection(source: source))
    }

    public func reloadVerifiedCollection(identity: IdentityCounts.Option?, stamp: UUID) async {
        guard let page = verifiedCollection, page.stamp == stamp, !page.loading, page.selection == nil,
              identity == page.identity || identity.map(page.options.contains) ?? true else { return }
        var fresh = VerifiedCollection(source: page.source, identity: identity)
        fresh.owner = page.owner
        await fetchVerified(fresh)
    }

    public func moreVerifiedMessages(stamp: UUID) async {
        guard let page = verifiedCollection, page.stamp == stamp, page.hasMore, !page.loading,
              !page.failed, page.selection == nil else { return }
        await fetchVerified(page)
    }

    public func readVerifiedMessage(_ id: UUID) async {
        guard let page = verifiedCollection, !page.loading, !page.failed, page.selection == nil,
              let item = page.rows.first(where: { $0.id == id }) else { return }
        await fetchVerified(page, selection: item)
    }

    public func backToVerifiedList() {
        guard var page = verifiedCollection, page.selection != nil else { return }
        page.selection = nil
        page.detail = nil
        page.loading = false
        page.stamp = UUID()
        publishVerified(page)
    }

    private func failVerified(_ page: VerifiedCollection) {
        closeVerifiedCollection()
        var failed = VerifiedCollection(source: page.source, identity: page.identity)
        failed.owner = page.owner
        failed.loading = false
        failed.failed = true
        verifiedCollection = failed
    }

    private func publishVerified(_ page: VerifiedCollection) {
        collectionExpiry?.cancel()
        if let deadline = page.rows.map(\.deadline).min(),
           let expires = page.rows.map(\.wire.expiresAt).min() {
            guard deadline > .now, Double(expires) > Date().timeIntervalSince1970 else { failVerified(page); return }
            let stamp = page.stamp
            collectionExpiry = Task { [weak self] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard let self, let current = self.verifiedCollection, current.stamp == stamp else { return }
                self.failVerified(current)
            }
        }
        verifiedCollection = page
    }

    private func fetchVerified(_ snapshot: VerifiedCollection, selection: VerifiedCollection.Item? = nil) async {
        guard supports(snapshot.source), !Task.isCancelled else { return }
        let stamp = UUID(), parent = collection.stamp, grant = fixtureTriageScope
        var page = snapshot
        page.stamp = stamp
        page.selection = selection
        page.loading = true
        publishVerified(page)
        func check() throws {
            guard verifiedCollection?.stamp == stamp, collection.stamp == parent, grant == fixtureTriageScope,
                  !Task.isCancelled, supports(page.source) else { throw CancellationError() }
        }
        func verifyLabel() async throws {
            if let label = page.source.label {
                let catalog = try await verifiedLabelCatalog()
                try check()
                guard catalog.labels.contains(where: { $0.id == label.id && $0.name.utf8.elementsEqual(label.name.utf8) })
                else { throw PREPasswordSession.Failure.invalidResponse }
            }
        }
        do {
            try check()
            try await verifyLabel()
            let directory = try await session.collectionDirectory()
            try check()
            try page.check(directory)
            let response = try await session.verifiedCollectionGET(page, selection: selection)
            try check()
            if let selection {
                let after = try await session.collectionDirectory()
                try check()
                try await verifyLabel()
                try check()
                page.detail = try page.read(response, item: selection, directory: after, now: Int(Date().timeIntervalSince1970))
            } else {
                try page.receive(response, directory: directory, now: Int(Date().timeIntervalSince1970))
            }
            try check()
            page.loading = false
            publishVerified(page)
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            if verifiedCollection?.stamp == stamp { failVerified(page) }
        }
    }

    public private(set) var collection = MailCollection()

    public enum LabelCreation: Equatable { case idle, pending, confirmed, rejected, uncertain }
    public struct NewLabelReview: Identifiable, Sendable {
        public let id = UUID()
        public let name: String
        fileprivate let catalog, grant: UUID
    }

    public private(set) var labelCreation: LabelCreation = .idle
    private var labelReviewID: UUID?
    private var uncertainLabelKeys = Set<String>()

    public var canCreateLabel: Bool {
        #if FLAREMAIL_INTERNAL_OUTBOUND
        guard !outboundOperationPending else { return false }
        #endif
        return !retired && status == .ready && mailboxEditsEnabled && fixtureTriageStatus != .pending &&
        (labelCreation == .idle || labelCreation == .confirmed) &&
        collection.section == .labels && collection.selected == nil && collection.catalogReceived &&
        !collection.failed && !collection.loading && collection.labels.count < 100 &&
        MailCollection.Label.validSet(collection.labels)
    }

    public func cancelNewLabel() { labelReviewID = nil }

    public func reviewNewLabel(_ raw: String) -> NewLabelReview? {
        cancelNewLabel()
        guard canCreateLabel, let name = MailCollection.Label.proposedName(raw),
              !uncertainLabelKeys.contains(name.lowercased()),
              !collection.labels.contains(where: { $0.name.lowercased() == name.lowercased() })
        else { return nil }
        let review = NewLabelReview(name: name, catalog: collection.stamp, grant: fixtureTriageScope)
        labelReviewID = review.id
        return review
    }

    private func verifiedLabelCatalog() async throws -> MailCollection {
        let data = try await session.readCollection(.labels, label: nil, cursor: nil)
        var snapshot = MailCollection()
        snapshot.section = .labels
        try snapshot.receive(data)
        guard MailCollection.Label.validSet(snapshot.labels) else { throw PREPasswordSession.Failure.invalidResponse }
        return snapshot
    }

    public func createLabel(_ review: NewLabelReview) async {
        guard labelReviewID == review.id else { return }
        cancelNewLabel()
        guard canCreateLabel, !Task.isCancelled, review.catalog == collection.stamp,
              review.grant == fixtureTriageScope else { return }
        let original = collection.labels
        let previousStatus = fixtureTriageStatus
        labelCreation = .pending
        fixtureTriageStatus = .pending
        var attempted = false
        defer {
            if !retired {
                fixtureTriageStatus = fixtureTriageScope == review.grant ? previousStatus : .idle
                if labelCreation == .pending {
                    if attempted { uncertainLabelKeys.insert(review.name.lowercased()) }
                    labelCreation = attempted ? .uncertain : .rejected
                }
            }
        }
        func current() -> Bool {
            !retired && !Task.isCancelled && status == .ready && mailboxEditsEnabled &&
            review.catalog == collection.stamp && review.grant == fixtureTriageScope &&
            collection.section == .labels && collection.selected == nil && labelCreation == .pending
        }
        do {
            let fresh = try await verifiedLabelCatalog()
            guard current(), MailCollection.Label.matches(fresh.labels, expected: original) else { return }
            attempted = true
            guard let created = try await session.createOwnerLabel(review, origin: origin.url) else {
                if !retired { labelCreation = .rejected }
                return
            }
            guard current(), !original.contains(where: { $0.id == created.id }) else { return }
            let updated = try await verifiedLabelCatalog()
            guard current(), MailCollection.Label.matches(updated.labels, expected: original + [created]),
                  updated.labels.contains(where: { $0.id == created.id && $0.name.utf8.elementsEqual(review.name.utf8) })
            else { return }
            collection = updated
            labelCreation = .confirmed
        } catch {
            if !(await session.authenticated) { await signOut() }
        }
    }

    public func clearCollection() {
        closeVerifiedCollection()
        cancelNewLabel()
        collection = MailCollection()
        if labelCreation == .confirmed { labelCreation = .idle }
    }

    public func closeCollectionText() { collection.reading = nil }

    public func openCollectionText(_ row: MailCollection.Row) async {
        guard !retired, status == .ready, !Task.isCancelled, !collection.loading,
              collection.reading == nil,
              let current = collection.rows.first(where: { $0.token == row.token }),
              let target = current.target else { return }
        let selection = MailCollection.Reading(row: current)
        collection.reading = selection
        do {
            let text = try await session.readCollectionText(target)
            guard !retired, collection.reading?.stamp == selection.stamp, !Task.isCancelled else { return }
            collection.reading?.text = text
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard !retired, collection.reading?.stamp == selection.stamp, !Task.isCancelled else { return }
            collection.reading?.failed = true
        }
    }

    public struct MessageLabelLink: Sendable, Equatable {
        fileprivate let rowID: String
        fileprivate let token: UUID
        fileprivate let label: MailCollection.Label
    }

    public func messageLabelLink(_ id: String, rowID: String, pageToken: UUID) -> MessageLabelLink? {
        guard !retired, status == .ready, fixtureTriageStatus != .pending,
              !labelNeedsRefresh(rowID: rowID), let reader, reader.fixtureTriagePageToken == pageToken,
              case .ready = reader.state, reader.body != nil, let page = reader.page, page.folder == folder,
              let index = reader.selection, page.messages.indices.contains(index) else { return nil }
        let row = page.messages[index]
        guard row.id == rowID, row.source == .inbound,
              let label = row.messageLabels.first(where: { $0.id == id }) else { return nil }
        return MessageLabelLink(rowID: rowID, token: pageToken, label: label)
    }

    public func browseMessageLabel(_ link: MessageLabelLink) async {
        guard !retired, status == .ready, labelCreation != .pending, !Task.isCancelled else { return }
        clearCollection()
        collection.section = .labels
        let stamp = collection.stamp
        func isCurrent() -> Bool {
            !retired && !Task.isCancelled && stamp == collection.stamp &&
                messageLabelLink(link.label.id, rowID: link.rowID, pageToken: link.token) == link
        }
        guard isCurrent() else { collection.failed = true; return }
        collection.loading = true
        defer {
            if collection.stamp == stamp {
                collection.loading = false
                collection.failed = true
            }
        }
        do {
            let fresh = try await verifiedLabelCatalog()
            guard isCurrent(), let label = fresh.labels.first(where: { $0.id == link.label.id }),
                  label.name.utf8.elementsEqual(link.label.name.utf8) else { return }
            collection = fresh
            labelCreation = .idle
            collection.selected = label
            await fetchCollection(from: link)
        } catch {
            if !(await session.authenticated) { await signOut() }
        }
    }

    public func browseCollection(_ section: MailCollection.Section) async {
        guard labelCreation != .pending, !retired, status == .ready, !Task.isCancelled else { return }
        clearCollection()
        collection.section = section
        await fetchCollection()
    }

    public func chooseLabel(_ id: String) async {
        guard !retired, status == .ready, !Task.isCancelled, collection.section == .labels,
              !collection.loading, collection.selected == nil,
              let label = collection.labels.first(where: { $0.id == id }) else { return }
        guard labelCreation != .pending else { return }
        cancelNewLabel()
        collection.selected = label
        await fetchCollection()
    }

    public func backToLabels() {
        guard collection.section == .labels else { return }
        let catalog = collection.labels
        let received = collection.catalogReceived
        clearCollection()
        collection.catalogReceived = received
        collection.section = .labels
        collection.labels = catalog
    }

    public func searchCollection(_ draft: String, filter: MailCollection.Filter, in snapshot: MailCollection) async {
        guard !retired, status == .ready, !Task.isCancelled, !collection.loading, collection.reading == nil,
              let section = collection.section, snapshot.stamp == collection.stamp,
              snapshot.selected == collection.selected, snapshot.reading == nil,
              section == .labels ? collection.selected != nil : filter != .starred,
              let query = Self.reviewSearch(draft) else { return }
        // A new generation discards both the cursor and any old reader tokens.
        closeVerifiedCollection()
        var page = MailCollection()
        page.section = section
        page.labels = collection.labels
        page.catalogReceived = collection.catalogReceived
        page.selected = collection.selected
        page.query = query
        page.filter = filter
        collection = page
        await fetchCollection()
    }

    public func refreshCollection() async {
        guard let section = collection.section, !collection.loading, !Task.isCancelled else { return }
        if section == .labels && collection.selected == nil {
            await browseCollection(section)
        } else {
            await searchCollection(collection.query, filter: collection.filter, in: collection)
        }
    }

    public func moreInCollection() async {
        guard collection.reading == nil, collection.hasMore else { return }
        await fetchCollection()
    }

    private func fetchCollection(from link: MessageLabelLink? = nil) async {
        guard !retired, status == .ready, !Task.isCancelled, !collection.loading,
              let section = collection.section else { return }
        let stamp = collection.stamp
        collection.loading = true
        collection.failed = false
        defer { if collection.stamp == stamp { collection.loading = false } }
        do {
            let data = try await session.readCollection(section, label: collection.selected, cursor: collection.cursor,
                                                        query: collection.query, filter: collection.filter)
            guard !retired, stamp == collection.stamp, !Task.isCancelled else { return }
            if let link, messageLabelLink(link.label.id, rowID: link.rowID, pageToken: link.token) != link {
                clearCollection()
                collection.section = .labels
                collection.failed = true
                return
            }
            try collection.receive(data)
            if section == .labels && collection.selected == nil { labelCreation = .idle }
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard !retired, stamp == collection.stamp, !Task.isCancelled else { return }
            collection.failed = true
        }
    }

    public private(set) var protection = MailProtection()

    public func clearProtection() { protection = MailProtection() }

    public func loadProtection(_ kind: MailProtection.ListKind) async {
        guard !retired, status == .ready, !Task.isCancelled, !protection.loading else { return }
        protection = MailProtection(kind)
        await fetchProtection(nil)
    }

    public func moveProtection(_ direction: MailProtection.Direction) async {
        guard !retired, status == .ready, !Task.isCancelled, !protection.loading,
              protection.kind == .quarantine, let cursor = protection.cursor(direction) else { return }
        await fetchProtection((direction, cursor))
    }

    private func fetchProtection(_ move: (direction: MailProtection.Direction, cursor: String)?) async {
        let stamp = UUID()
        protection.stamp = stamp
        protection.loading = true
        protection.failed = false
        defer { if protection.stamp == stamp { protection.loading = false } }
        do {
            let data = try await session.protectionPage(protection.kind, move: move)
            guard !retired, stamp == protection.stamp, !Task.isCancelled else { return }
            try protection.replace(data, moving: move?.direction)
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard !retired, stamp == protection.stamp, !Task.isCancelled else { return }
            protection.failed = true
        }
    }

    public private(set) var notices = DeliveryNotices()

    private struct IssueKey: Hashable {
        let id, version: Int
        init(_ row: DeliveryNotices.Row) { id = row.id; version = row.version }
    }
    private var unresolvedIssues: Set<IssueKey> = []
    public private(set) var changingIssue = false

    public func isIssueBlocked(_ row: DeliveryNotices.Row) -> Bool {
        unresolvedIssues.contains(IssueKey(row))
    }

    public func reviewIssue(id: Int) -> DeliveryNotices.Review? {
        guard !retired, status == .ready, mailboxEditsEnabled, fixtureTriageStatus != .pending,
              !changingIssue, !notices.loading, !notices.failed,
              let row = notices.rows.first(where: { $0.id == id }),
              row.state == .open || row.state == .acknowledged,
              !isIssueBlocked(row) else { return nil }
        #if FLAREMAIL_INTERNAL_OUTBOUND
        guard !outboundOperationPending else { return nil }
        #endif
        return .init(row: row, stamp: notices.stamp, scope: fixtureTriageScope)
    }

    public func confirmIssue(_ review: DeliveryNotices.Review) async {
        guard !Task.isCancelled, let current = reviewIssue(id: review.row.id),
              current.scope == review.scope, current.stamp == review.stamp else { return }
        let key = IssueKey(current.row)
        unresolvedIssues.insert(key)
        changingIssue = true
        let previousStatus = fixtureTriageStatus
        fixtureTriageStatus = .pending
        notices.loading = true
        notices.result = nil
        defer {
            changingIssue = false
            if !retired { fixtureTriageStatus = fixtureTriageScope == current.scope ? previousStatus : .idle }
        }
        var replacement = DeliveryNotices(view: notices.view, kind: notices.kind)
        var accepted = false
        do {
            let outcome = try await session.changeIssue(current)
            guard !retired, notices.stamp == current.stamp else { return }
            if outcome == .changed {
                replacement.result = .changed
            } else {
                accepted = true
                guard fixtureTriageScope == current.scope, !Task.isCancelled else { throw CancellationError() }
                replacement = DeliveryNotices(view: current.destination, kind: notices.kind)
                let data = try await session.deliveryNotices(view: replacement.view, kind: replacement.kind, cursor: nil)
                guard !retired, notices.stamp == current.stamp else { return }
                guard fixtureTriageScope == current.scope, !Task.isCancelled else { throw CancellationError() }
                try replacement.append(data)
                if replacement.rows.contains(where: current.matches) {
                    unresolvedIssues.remove(key)
                    replacement.result = current.reopening ? .reopened : .acknowledged
                } else {
                    replacement.result = .unverified
                }
            }
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard !retired, notices.stamp == current.stamp else { return }
            replacement.result = accepted ? .unverified : .uncertain
        }
        notices = replacement
    }

    public func clearNotices() { notices = DeliveryNotices() }

    public func loadNotices(view: DeliveryNotices.View = .pending, kind: DeliveryNotices.Kind? = nil) async {
        guard !retired, status == .ready, !Task.isCancelled, !changingIssue, !notices.loading else { return }
        notices = DeliveryNotices(view: view, kind: kind)
        await fetchNotices()
    }

    public func refreshNotices() async {
        await loadNotices(view: notices.view, kind: notices.kind)
    }

    public func moreNotices() async {
        guard !retired, status == .ready, !Task.isCancelled, !changingIssue, !notices.loading, notices.hasMore else { return }
        await fetchNotices()
    }

    private func fetchNotices() async {
        let stamp = UUID()
        notices.stamp = stamp
        notices.loading = true
        defer { if stamp == notices.stamp { notices.loading = false } }
        do {
            let data = try await session.deliveryNotices(view: notices.view, kind: notices.kind, cursor: notices.cursor)
            guard !retired, stamp == notices.stamp, !Task.isCancelled else { return }
            try notices.append(data)
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard !retired, stamp == notices.stamp, !Task.isCancelled else { return }
            notices.failed = true
        }
    }

    public private(set) var creation = DraftCreation()
    // Invalidate simultaneous reviews even if another scene already consumed its receipt.
    private static var creationEpochs: [String:UUID] = [:]

    private func closeCreation() { creation = DraftCreation() }

    public func closeCreation(windowID: UUID) {
        guard windowID == creation.windowID else { return }
        closeCreation()
    }

    public func suspendCreation() {
        if composition.source?.createdBinding != nil { closeComposition() }
        // Do not adopt a historical receipt or revive a backgrounded local
        // expected snapshot. The existing receipt lookup remains available.
        creation.initialSnapshot = nil
        switch creation.phase {
        case .committed, .priorCommitted:
            creation.stamp = UUID()
            creation.checking = false
            creation.currentVersion = nil
            return
        default: break
        }
        creation.stamp = UUID()
        creation.review = nil
        creation.senders = []
        creation.phase = creation.pendingProof == nil ? .idle : .unknown
    }

    public func reviewCreation(_ fields: DraftCreation.Fields) -> Bool {
        guard creation.phase == .editing, mailboxEditsEnabled, status == .ready, !retired,
              let review = try? creation.freeze(fields) else { return false }
        creation.review = review
        creation.phase = .review
        return true
    }

    public func editCreation() {
        guard creation.phase == .review else { return }
        creation.review = nil
        creation.phase = .editing
    }

    public func openCreation() async {
        guard creation.phase == .idle || creation.phase == .unavailable || creation.phase == .blocked || creation.phase == .priorCommitted else { return }
        await creationStep(.open)
    }

    public func confirmCreation(_ id: UUID) async {
        guard creation.phase == .review, let frozen = creation.review, frozen.id == id else { return }
        await creationStep(.submit(frozen))
    }

    public func lookupCreation() async {
        guard creation.phase == .unknown else { return }
        await creationStep(.lookup)
    }

    #if FLAREMAIL_REAL_V2
    /// Explicit read-only reconciliation of the original exact operation
    /// and digest, even after a transient V1 receipt expires. Never infer
    /// the issuing schema, fall back to another endpoint or create again.
    @discardableResult public func lookupDurableCreation() async -> Bool {
        guard creation.phase == .unknown, let proof = creation.pendingProof,
              let owner = creation.owner, mailboxEditsEnabled, status == .ready,
              !retired, !Task.isCancelled else { return false }
        let token = creation.stamp, window = creation.windowID, connection = generation, grant = fixtureTriageScope
        let sourceWindow = composition.sourceCreationWindow == window ? composition.windowID : nil
        // This is an extra consistency pin only for a genuinely observed
        // local reservation; a restored/older proof carries no kind.
        let expectedKind: DraftLineageKind? = creation.reservedHere
            ? (sourceWindow != nil ? composition.sourceCreationMode.flatMap { DraftLineageKind(rawValue:$0.rawValue) }
                                   : creation.initialSnapshot != nil ? .manual : nil)
            : nil
        creation.phase = .busy
        creation.review = nil
        creation.durableRecord = nil

        func stateCurrent() -> Bool {
            token == creation.stamp && window == creation.windowID &&
                generation == connection && fixtureTriageScope == grant && mailboxEditsEnabled &&
                status == .ready && !retired && creation.phase == .busy &&
                creation.owner.map({ RealSendWire.exact($0,owner) }) == true &&
                creation.pendingProof == proof
        }
        func check() throws {
            guard stateCurrent(), !Task.isCancelled else { throw CancellationError() }
            if let sourceWindow {
                guard composition.windowID == sourceWindow && composition.state == .creating &&
                    composition.sourceCreationWindow == window && composition.source.map(compositionCurrent) == true
                else { throw CancellationError() }
            } else if composition.sourceCreationWindow == window { throw CancellationError() }
        }
        do {
            let epoch = try await session.realSendSessionEpoch()
            try check()
            let raw = try await session.organizationDirectory()
            try check()
            let directoryEpoch = try await session.realSendSessionEpoch()
            try check()
            guard directoryEpoch == epoch else { throw PREPasswordSession.Failure.denied }
            _ = try strictWireObject(raw,limit:128*1024)
            var validation = Organization(); try validation.checkDirectory(raw)
            let directory = try VerifiedCollection.Directory(raw)
            guard RealSendWire.exact(directory.owner,owner),
                  draftOwner.map({ RealSendWire.exact($0,owner) }) ?? true else { throw PREPasswordSession.Failure.denied }
            let ledger = try OperationLedger<CreateProof>(origin:origin.url,owner:owner,root:compositionRoot)
            guard try ledger.load() == proof else { creation.phase = .blocked; return false }
            let query = try DraftCreationRecoveryQuery(origin:origin,owner:owner,generation:epoch,proof:proof)
            let evidence = try await session.readDraftCreationRecovery(query,currentProof:proof,owner:owner)
            try check()
            let observedEpoch = try await session.realSendSessionEpoch()
            try check()
            guard observedEpoch == epoch, query.matches(origin:origin,owner:owner,generation:epoch,proof:proof),
                  expectedKind.map({ $0 == evidence.kind }) ?? true else { throw PREPasswordSession.Failure.denied }
            // A different window may have reconciled this record, or created
            // an unrelated new reservation. Never finish that other proof.
            guard try ledger.load() == proof else { creation.phase = .blocked; return false }
            let active = evidence.availability == .active
            if active {
                guard evidence.activeDraftID(origin:origin,owner:owner,generation:epoch,proof:proof)
                    .map({ RealSendWire.exact($0,evidence.id) }) == true else { throw PREPasswordSession.Failure.denied }
            }
            try check()
            try ledger.finish(proof)
            creation.receiptID = evidence.id
            creation.pendingProof = nil
            // Durable correlation contains no current revision, sender or
            // body pins. Discard stale local adoption snapshot. Opening the
            // current draft always starts from a fresh authoritative row.
            creation.initialSnapshot = nil
            creation.original = nil
            creation.originalSubject = ""
            creation.savedAt = ""
            creation.savedBody = nil
            creation.senders = []
            creation.reservedHere = false
            creation.currentVersion = nil
            if sourceWindow != nil {
                composition.source = nil
                composition.selection = nil
                composition.candidate = nil
                composition.sourceReview = nil
                composition.sourceCreationMode = nil
                composition.replyAvailability = nil
                composition.adoptedForwardOrigin = nil
                composition.owner = nil
            }
            creation.durableRecord = active ? .active : .notActive
            creation.phase = .priorCommitted
            return true
        } catch {
            if !(await session.authenticated), !retired { await signOut(); return false }
            guard stateCurrent() else { return false }
            creation.durableRecord = .unavailable
            creation.phase = .unknown
            return false
        }
    }
    #endif

    private enum CreationStep { case open, submit(DraftCreation.Review), source(Composition.SourceReview), lookup }

    private func creationKey(_ owner: String) -> String {
        CreateProof.sum(Data((origin.url.absoluteString + "\n" + owner).utf8))
    }

    private func creationStep(_ step: CreationStep) async {
        #if FLAREMAIL_DRAFT_SIMULATION
        let simulationEpoch = simulationStore?.gate.epoch
        #endif
        guard mailboxEditsEnabled, status == .ready, !retired else { return }
        let token = creation.stamp, sessionStamp = generation
        let sourceWindow = composition.sourceCreationWindow == creation.windowID ? composition.windowID : nil
        creation.phase = .busy
        creation.review = nil
        #if FLAREMAIL_REAL_V2
        // A deliberate legacy/transient lookup is independently selected;
        // never invoked as a fallback from the durable lookup.
        creation.durableRecord = nil
        #endif
        var pending = false
        if case .lookup = step { pending = true }
        func check() throws {
            guard !Task.isCancelled, token == creation.stamp, generation == sessionStamp,
                  mailboxEditsEnabled, status == .ready, !retired else { throw CancellationError() }
            if let sourceWindow {
                guard composition.windowID == sourceWindow, composition.state == .creating,
                      let source = composition.source, compositionCurrent(source) else { throw CancellationError() }
            }
        }
        func directory() async throws -> VerifiedCollection.Directory {
            try check()
            let data = try await session.organizationDirectory()
            try check()
            var verified = Organization()
            if sourceWindow != nil, composition.source?.readerBinding != nil { _ = try strictWireObject(data,limit:128*1024) }
            try verified.checkDirectory(data)
            let directory = try VerifiedCollection.Directory(data)
            guard creation.owner == nil || creation.owner == directory.owner,
                  draftOwner == nil || draftOwner == directory.owner else { throw PREPasswordSession.Failure.invalidResponse }
            return directory
        }
        do {
            let dir = try await directory()
            creation.owner = dir.owner
            let ledger = try OperationLedger<CreateProof>(origin:origin.url,owner:dir.owner,root:compositionRoot)
            let key = creationKey(dir.owner)
            let epoch = Self.creationEpochs[key,default:UUID()]
            Self.creationEpochs[key] = epoch
            let proof: CreateProof
            let route: PREPasswordSession.CompositionRoute
            if case .open = step, !creation.reservedHere {
                // A different window may have reconciled or replaced its own reservation.
                creation.pendingProof = nil
                creation.receiptID = nil
            }
            if let existing = try ledger.load() {
                if case .submit = step { creation.phase = .blocked; return }
                if case .source = step { creation.phase = .blocked; return }
                if let previous = creation.pendingProof, previous != existing {
                    creation.phase = .blocked
                    return
                }
                creation.pendingProof = existing
                pending = true
                guard case .lookup = step, existing.current else { creation.phase = .unknown; return }
                proof = existing
                route = .createLookup(existing)
            } else {
                guard !pending && creation.pendingProof == nil else { creation.phase = .blocked; return }
                #if !FLAREMAIL_DRAFT_SIMULATION
                guard failedRecoveryAllowsEdit(dir.owner,nil) else { creation.phase = .blocked; return }
                #endif
                let response = try await session.compose(.createSenders)
                try check()
                guard response.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
                let choices = try DraftCreation.choices(response.body,directory:dir)
                guard Self.creationEpochs[key] == epoch, try ledger.load() == nil else {
                    creation.phase = .blocked
                    return
                }
                let original: DraftCreation.Sender
                let subject: String
                let initial: DraftCreation.InitialSnapshot
                switch step {
                case .open:
                    creation.senders = choices
                    creation.epoch = epoch
                    creation.phase = .editing
                    return
                case .lookup: throw PREPasswordSession.Failure.invalidResponse
                case .submit(let review):
                    guard epoch == creation.epoch, review.proof.current,
                          choices.contains(where: { $0.matches(review.sender) })
                    else { throw PREPasswordSession.Failure.invalidResponse }
                    proof = review.proof
                    original = review.sender
                    subject = review.fields.subject
                    initial = .init(subject:subject,body:review.fields.body,to:review.fields.to,cc:review.fields.cc,
                                    hasBcc:!review.fields.bcc.isEmpty)
                    route = .create(review)
                case .source(let review):
                    guard sourceWindow != nil, epoch == review.epoch,
                          let candidate = composition.candidate,
                          let sender = choices.first(where: { $0.id == candidate.from.id }),
                          sender.domainId == candidate.from.domainId, sender.email == candidate.from.email,
                          sender.name.utf8.elementsEqual(candidate.from.name.utf8)
                    else { throw PREPasswordSession.Failure.invalidResponse }
                    try await recheckSource(review,check:check,directory:directory)
                    try check()
                    guard Self.creationEpochs[key] == epoch, try ledger.load() == nil,
                          (0...300).contains(Int(Date().timeIntervalSince1970)-review.proof.issued)
                    else { throw PREPasswordSession.Failure.invalidResponse }
                    proof = review.proof
                    original = sender
                    subject = candidate.subject
                    initial = .init(subject:subject,body:candidate.body,to:candidate.to,cc:candidate.cc,hasBcc:false)
                    route = .createSource(review)
                }
                #if FLAREMAIL_DRAFT_SIMULATION
                try authorizeSimulationEdit(dir.owner,draft:nil,epoch:simulationEpoch)
                #endif
                #if !FLAREMAIL_DRAFT_SIMULATION
                guard failedRecoveryAllowsEdit(dir.owner,nil) else { creation.phase = .blocked; return }
                #endif
                try ledger.reserve(proof)
                creation.pendingProof = proof
                creation.reservedHere = true
                creation.original = original
                creation.initialSnapshot = initial
                creation.originalSubject = subject
                Self.creationEpochs[key] = UUID()
                pending = true
            }
            try check()
            let response = try await session.compose(route)
            try check()
            guard response.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
            let receipt = try proof.committed(response.body,owner:dir.owner)
            _ = try await directory()
            try check()
            guard proof.current else { throw PREPasswordSession.Failure.invalidResponse }
            try ledger.finish(proof)
            creation.receiptID = receipt.id
            creation.savedAt = receipt.date
            creation.savedBody = receipt.body
            creation.pendingProof = nil
            creation.phase = creation.reservedHere ? .committed : .priorCommitted
        } catch {
            if await !session.authenticated { await signOut(); return }
            guard token == creation.stamp, sessionStamp == generation else { return }
            creation.phase = pending ? .unknown : .unavailable
        }
    }

    /// Called only after the user's explicit create or receipt-check action
    /// in the still-active composer. This is a fresh read, never a second
    /// create or a save. The same normal draft editor owns subsequent edits.
    public func adoptCreatedDraft(creationWindowID: UUID, editorWindowID: UUID) async -> Bool {
        guard creation.windowID == creationWindowID, composition.windowID == editorWindowID,
              creation.phase == .committed, creation.reservedHere, !creation.checking,
              mailboxEditsEnabled, status == .ready, !retired, !Task.isCancelled,
              let expected = creation.initialSnapshot, let id = creation.receiptID,
              let owner = creation.owner, let sender = creation.original else { return false }
        let sourceHandoff = composition.state == .creating && composition.sourceCreationWindow == creationWindowID
        let originalSource = sourceHandoff ? composition.source : nil
        guard sourceHandoff ? originalSource.map(compositionCurrent) == true : composition.state == .idle else { return false }
        let token = creation.stamp, connection = generation, grant = fixtureTriageScope
        let savedAt = creation.savedAt, savedBody = creation.savedBody
        creation.checking = true
        creation.currentVersion = nil
        defer { if token == creation.stamp { creation.checking = false } }
        func check() throws {
            guard creation.windowID == creationWindowID, creation.stamp == token, creation.phase == .committed,
                  creation.reservedHere, creation.initialSnapshot != nil, creation.receiptID == id,
                  composition.windowID == editorWindowID, generation == connection, fixtureTriageScope == grant,
                  mailboxEditsEnabled, status == .ready, !retired, !Task.isCancelled,
                  sourceHandoff ? (composition.state == .creating && composition.sourceCreationWindow == creationWindowID &&
                                     originalSource.map(compositionCurrent) == true) : composition.state == .idle
            else { throw CancellationError() }
        }
        func directory() async throws -> VerifiedCollection.Directory {
            try check()
            let raw = try await session.organizationDirectory()
            try check()
            _ = try strictWireObject(raw,limit:128*1024)
            var validator = Organization()
            try validator.checkDirectory(raw)
            let directory = try VerifiedCollection.Directory(raw)
            guard directory.owner.utf8.elementsEqual(owner.utf8) else { throw PREPasswordSession.Failure.invalidResponse }
            return directory
        }
        do {
            let dir = try await directory()
            let choices = dir.options.filter { $0.kind == .address && $0.key.utf8.elementsEqual(sender.id.utf8) }
            guard choices.count == 1, let address = choices.first,
                  address.domainID.utf8.elementsEqual(sender.domainId.utf8),
                  address.name.utf8.elementsEqual(sender.email.utf8), dir.permits(address,receiving:false)
            else { throw PREPasswordSession.Failure.invalidResponse }
            let title = expected.subject.trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{FEFF}")))
            let target = Organization.Target(entityKind:"draft",id:id,folder:"drafts",addressId:sender.id,domainId:sender.domainId)
            var source = Composition.Source(target:target,owner:owner,option:address,
                subject:title.isEmpty ? "未命名草稿" : title,date:savedAt,archive:nil,messageID:nil,token:UUID(),page:editorWindowID,
                createdBinding:.init(window:editorWindowID,generation:connection,grant:grant,receiptID:id))
            #if FLAREMAIL_REAL_V2
            source.createdBinding?.sendLineage = .verified(manual:!sourceHandoff,
                mode:sourceHandoff ? composition.sourceCreationMode : nil,
                source:sourceHandoff ? composition.selection : nil,candidate:sourceHandoff ? composition.candidate : nil)
            #endif
            let reply = try await session.compose(.selection(source.request()))
            try check()
            guard reply.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
            let fresh = try await directory()
            try check()
            let selected = try Composition.Selection.parse(reply.body,source:source,directory:fresh,strictReply:true)
            guard expected.matches(selected,sender:sender), selected.bodyRevision == savedBody,
                  selected.attachmentRevision == 0, selected.attachments.isEmpty,
                  noPendingFiling(owner), filesAllowEdit(owner,id),
                  try OperationLedger<CreateProof>(origin:origin.url,owner:owner,root:compositionRoot).load() == nil,
                  try OperationLedger<CompositionProof>(origin:origin.url,owner:owner,root:compositionRoot).load() == nil
            else { throw PREPasswordSession.Failure.invalidResponse }
            try check()
            // Transfer an exact current draft into the existing editor. Its
            // source lifetime is now the adopted editor rather than the old
            // reader/identity list. No automatic change or send is made.
            if sourceHandoff, composition.sourceCreationMode == .forward,
               let prior = originalSource, let priorSelection = composition.selection, !priorSelection.isDraft {
                composition.adoptedForwardOrigin = .init(source:prior,selection:priorSelection,destinationID:id,
                    window:editorWindowID,generation:connection,grant:grant)
            } else { composition.adoptedForwardOrigin = nil }
            composition.sourceCreationMode = nil
            composition.sourceCreationWindow = nil
            composition.source = source
            composition.owner = owner
            composition.selection = selected
            composition.candidate = nil
            composition.replyAvailability = nil
            composition.sourceReview = nil
            composition.review = nil
            composition.stamp = UUID()
            composition.state = .editing
            closeCreation()
            return true
        } catch {
            if !retired, !(await session.authenticated) { await signOut() }
            if creation.stamp == token { creation.currentVersion = false }
            return false
        }
    }

    // A historical receipt cannot authorize adoption of a later edit or another identity.
    public func checkCreatedVersion() async {
        guard creation.phase == .committed, !creation.checking, mailboxEditsEnabled, !retired,
              let id = creation.receiptID, let owner = creation.owner, let sender = creation.original else { return }
        let token = creation.stamp
        creation.checking = true
        creation.currentVersion = nil
        defer { if creation.stamp == token { creation.checking = false } }
        func verifiedDirectory() async throws -> VerifiedCollection.Directory {
            let raw = try await session.organizationDirectory()
            var validator = Organization()
            try validator.checkDirectory(raw)
            let dir = try VerifiedCollection.Directory(raw)
            guard token == creation.stamp, mailboxEditsEnabled, !retired, !Task.isCancelled,
                  dir.owner == owner else { throw CancellationError() }
            return dir
        }
        do {
            let dir = try await verifiedDirectory()
            guard let address = dir.options.first(where: { $0.kind == .address && $0.key == sender.id }),
                  address.domainID == sender.domainId, address.name == sender.email, dir.permits(address,receiving:false)
            else { throw PREPasswordSession.Failure.invalidResponse }
            let title = creation.originalSubject.trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{FEFF}")))
            let target = Organization.Target(entityKind:"draft",id:id,folder:"drafts",addressId:sender.id,domainId:sender.domainId)
            let source = Composition.Source(target:target,owner:owner,option:address,
                                             subject:title.isEmpty ? "未命名草稿" : title,date:creation.savedAt,
                                             archive:nil,messageID:nil,token:token,page:token)
            let result = try await session.compose(.selection(source.request()))
            guard result.status == 200, token == creation.stamp else { throw PREPasswordSession.Failure.invalidResponse }
            let snapshot = try await verifiedDirectory()
            let selected = try Composition.Selection.parse(result.body,source:source,directory:snapshot)
            creation.currentVersion = selected.bodyRevision == creation.savedBody && selected.attachmentRevision == 0
                && selected.attachments.isEmpty && selected.subject.utf8.elementsEqual(creation.originalSubject.utf8)
        } catch {
            if await !session.authenticated { await signOut() }
            if creation.stamp == token { creation.currentVersion = false }
        }
    }

    public private(set) var draftFiles = DraftAttachments()
    public enum DraftFilePresentation: Equatable, Sendable {
        case loading, text(String), raster(Data), saveOnly, unavailable, saving, picking
    }
    private static let draftDownloadOwners = DraftDownloadRegistry()
    private var draftDownload: DraftDownloadWindow?
    private var downloadPresentation: DraftFilePresentation?

    /// Only current, explicitly verified content may reach the UI. No raw
    /// document bytes or arbitrary remote URL are exposed by this accessor.
    public var draftFilePresentation: DraftFilePresentation? {
        guard let download = draftDownload, draftDownloadIsCurrent(download) else { return nil }
        return downloadPresentation
    }

    public var draftFilePreviewID: UUID? { draftDownload?.id }

    public var draftFilePreviewAttachmentID: String? {
        guard let download = draftDownload, draftDownloadIsCurrent(download) else { return nil }
        return download.plan.file.id
    }

    private func draftDownloadIsCurrent(_ download: DraftDownloadWindow) -> Bool {
        guard draftFiles.adoptedEditorWindow == nil || adoptedFilesCurrent(),
              draftDownload === download, !download.expired, download.origin == origin, draftFiles.phase == .ready,
              draftFiles.editScope == fixtureTriageScope, mailboxEditsEnabled, status == .ready, !retired,
              let source = draftFiles.source, canManageFiles(source), let selected = draftFiles.draft,
              let current = try? DraftFileSnapshot(selected), download.plan.draft.matches(current),
              draftFiles.epoch == Self.fileEpochs[creationKey(source.owner)],
              (try? fileLedger(source.owner).load() == nil) == true else { return false }
        return true
    }

    // Re-select from the server, never substitute a cached file or newer
    // draft. Check the grant, window, owner and exact ordered pins again.
    private func refreshDraftDownload(_ download: DraftDownloadWindow) async throws {
        guard draftDownloadIsCurrent(download), !Task.isCancelled, let source = draftFiles.source
        else { throw CancellationError() }
        let result = try await session.compose(.selection(source.request()))
        guard result.status == 200, draftDownloadIsCurrent(download), !Task.isCancelled
        else { throw PREPasswordSession.Failure.invalidResponse }
        let raw = try await session.organizationDirectory()
        guard draftDownloadIsCurrent(download), !Task.isCancelled else { throw CancellationError() }
        if draftFiles.adoptedEditorWindow != nil { _ = try strictWireObject(raw,limit:128*1024) }
        var validation = Organization()
        try validation.checkDirectory(raw)
        let directory = try VerifiedCollection.Directory(raw)
        guard directory.owner == source.owner, directory.permits(source.option,receiving:false),
              draftOwner == nil || draftOwner == directory.owner else { throw PREPasswordSession.Failure.denied }
        try download.plan.draft.requireRefresh(result.body,source:source,directory:directory)
        if draftFiles.adoptedEditorWindow != nil {
            let fresh = try Composition.Selection.parse(result.body,source:source,directory:directory,strictReply:true)
            guard composition.selection?.exactDraftSnapshot(fresh) == true, adoptedFilesCurrent()
            else { throw PREPasswordSession.Failure.invalidResponse }
        }
    }

    public func previewDraftFile(_ id: String,window: UUID) async {
        guard window == draftFiles.id, draftFiles.phase == .ready, let selection = draftFiles.draft,
              let snapshot = try? DraftFileSnapshot(selection), let plan = try? DraftFileExport(snapshot,fileID:id)
        else { return }
        dismissDraftPreview(window:window)
        let download = DraftDownloadWindow(plan:plan,origin:origin)
        draftDownload = download
        guard draftDownloadIsCurrent(download), !Task.isCancelled else { dismissDraftPreview(window:window); return }
        let ownerKey = creationKey(plan.draft.owner)
        Self.draftDownloadOwners.register(ownerKey,window:download) { [weak self, weak download] in
            guard let self, let download, self.draftDownload === download else { return }
            self.dismissDraftPreview(window:window)
        }
        downloadPresentation = .loading
        await download.download(perform:{ command, expectedOrigin in
            try await self.refreshDraftDownload(download)
            let response = try await self.session.draftTransfer(command,expectedOrigin:expectedOrigin)
            try await self.refreshDraftDownload(download)
            return response
        },current:{ self.draftDownloadIsCurrent(download) })
        if !(await session.authenticated) { await signOut(); return }
        guard draftDownloadIsCurrent(download), !Task.isCancelled else {
            if draftDownload === download { dismissDraftPreview(window:window) }
            return
        }
        switch download.preview(current:{ self.draftDownloadIsCurrent(download) }) {
        case .text(let text): downloadPresentation = .text(text)
        case .pdf, .image:
            let raster = await download.rasterPreview(current:{ self.draftDownloadIsCurrent(download) })
            guard draftDownloadIsCurrent(download), !Task.isCancelled else {
                if draftDownload === download { dismissDraftPreview(window:window) }
                return
            }
            downloadPresentation = download.phase == .verified ?
                (raster.map(DraftFilePresentation.raster) ?? .saveOnly) : .unavailable
        case .fileOnly: downloadPresentation = .saveOnly
        case nil: downloadPresentation = .unavailable
        }
    }

    public func prepareDraftFileCopy(window: UUID) async {
        guard window == draftFiles.id, let download = draftDownload, draftDownloadIsCurrent(download),
              download.phase == .verified else { return }
        downloadPresentation = .saving
        do {
            try await refreshDraftDownload(download)
            await download.stage(current:{ self.draftDownloadIsCurrent(download) })
            try await refreshDraftDownload(download)
            guard download.fileURL(current:{ self.draftDownloadIsCurrent(download) }) != nil
            else { throw PREPasswordSession.Failure.invalidResponse }
            downloadPresentation = .picking
        } catch {
            download.close()
            if !(await session.authenticated) { await signOut(); return }
            if draftDownload === download { downloadPresentation = .unavailable }
        }
    }

    public func draftFileCopyURL(window: UUID) -> URL? {
        guard window == draftFiles.id, let download = draftDownload, draftDownloadIsCurrent(download) else { return nil }
        return download.fileURL(current:{ self.draftDownloadIsCurrent(download) })
    }

    public func dismissDraftPreview(window: UUID) {
        guard draftFiles.id == window else { return }
        if let download = draftDownload {
            Self.draftDownloadOwners.retire(creationKey(download.plan.draft.owner),window:download)
            download.close()
        }
        draftDownload = nil
        downloadPresentation = nil
    }
    // Serialize reservations across windows for this origin and Owner, even
    // after a different window has consumed the receipt.
    private static var fileEpochs: [String:UUID] = [:]
    // Old text operations are session-local. Observe live sessions without
    // retaining proof or content beyond the original session's lifetime.
    private struct TextWindow { weak var model: SelfHostedInbox? }
    private static var textWindows: [ObjectIdentifier:TextWindow] = [:]

    private static func pruneTextWindows() {
        textWindows = textWindows.filter { _, window in
            guard let model = window.model, !model.retired else { return false }
            return model.textOperations.values.contains { [.pending,.unknown,.expired].contains($0.status) }
        }
    }

    private func liveTextOperation(_ key: String, id: String) -> Bool {
        Self.pruneTextWindows()
        return Self.textWindows.values.contains { window in
            guard let model = window.model, let record = model.textOperations[id],
                  [.pending,.unknown,.expired].contains(record.status) else { return false }
            return model.creationKey(record.proof.version.ownerUserId) == key
        }
    }

    /// Only the currently adopted editor owns this attachment window. A
    /// separate owner/draft in another local window is not globally locked.
    public var adoptedDraftFilesActive: Bool {
        draftFiles.adoptedEditorWindow == composition.windowID
    }

    private func adoptedFilesCurrent() -> Bool {
        #if FLAREMAIL_REAL_V2
        guard !realSend.blocksEditor else { return false }
        #endif
        guard adoptedDraftFilesActive, composition.state == .editing, !composition.forwardCopy.blocksEditing,
              let source = draftFiles.source, let current = composition.source,
              let binding = source.createdBinding, let active = current.createdBinding,
              binding.window == active.window, binding.generation == active.generation, binding.grant == active.grant,
              binding.receiptID.utf8.elementsEqual(active.receiptID.utf8),
              source.target == current.target, source.owner.utf8.elementsEqual(current.owner.utf8),
              source.subject.utf8.elementsEqual(current.subject.utf8), source.date.utf8.elementsEqual(current.date.utf8),
              source.token == current.token, source.page == current.page, source.option == current.option,
              let draft = draftFiles.draft, composition.selection?.exactDraftSnapshot(draft) == true,
              draftFiles.editScope == fixtureTriageScope, canManageFiles(source)
        else { return false }
        #if FLAREMAIL_REAL_V2
        guard binding.sendLineage == active.sendLineage else { return false }
        #endif
        return true
    }

    /// Prepare the same already saved editor's attachment sheet. The user
    /// must explicitly save or cancel local text changes first. Neither
    /// opening the sheet nor selecting a file writes to the server.
    public func beginAdoptedDraftFiles(editor: UUID, edit: Composition.Edit) -> UUID? {
        #if FLAREMAIL_REAL_V2
        guard !realSend.blocksEditor else { return nil }
        #endif
        guard editor == composition.windowID, composition.state == .editing,
              !adoptedDraftFilesActive, !composition.forwardCopy.blocksEditing,
              draftFiles.phase == .idle, draftFiles.source == nil,
              let source = composition.source, source.createdBinding != nil,
              let draft = composition.selection, !edit.hasChanges(from:draft),
              (try? DraftFileSnapshot(draft)) != nil, canManageFiles(source),
              (try? fileLedger(source.owner).load() == nil) == true, !Task.isCancelled
        else { return nil }
        #if FLAREMAIL_REAL_V2
        // Cancel any old read-only capability probe; a new version must
        // be observed after the attachment window closes.
        realSend = RealSendComposer()
        #endif
        draftFiles.source = source
        draftFiles.draft = draft
        draftFiles.owner = source.owner
        draftFiles.editScope = fixtureTriageScope
        draftFiles.adoptedEditorWindow = editor
        return draftFiles.id
    }

    public func loadAdoptedDraftFiles(window: UUID) async {
        guard window == draftFiles.id, draftFiles.phase == .idle, adoptedFilesCurrent() else { return }
        await draftFileStep(.open)
    }

    public func closeDraftFiles(_ window: UUID) {
        guard draftFiles.id == window else { return }
        dismissDraftPreview(window:window)
        if adoptedDraftFilesActive, composition.state == .editing {
            if draftFiles.receipt != nil || draftFiles.proof != nil || draftFiles.pendingReadback != nil {
                // A closed uncertain/committed but unverified file mutation
                // may have changed the server draft. Never revive its old
                // text/send baseline; the generic receipt path stays useful.
                composition.attachmentRecoveryRequired = draftFiles.receipt == nil
                composition.selection = nil
                composition.state = draftFiles.receipt == nil ? .unavailable : .confirmed
            } else {
                composition.stamp = UUID()
            }
        }
        draftFiles = DraftAttachments()
    }

    private func fileLedger(_ owner: String) throws -> OperationLedger<FileProof> {
        try OperationLedger(origin:origin.url,owner:owner,root:compositionRoot)
    }

    private func filesAllowEdit(_ owner: String, _ draftID: String) -> Bool {
        #if !FLAREMAIL_DRAFT_SIMULATION
        guard failedRecoveryAllowsEdit(owner,draftID) else { return false }
        #endif
        #if FLAREMAIL_REAL_V2
        guard noPendingRealSendForDraft(owner,draftID) else { return false }
        #endif
        do {
            guard let proof = try fileLedger(owner).load() else { return true }
            return proof.scope == creationKey(owner) && proof.draftID != draftID
        } catch { return false }
    }

    private func canManageFiles(_ source: Composition.Source) -> Bool {
        #if !FLAREMAIL_DRAFT_SIMULATION
        guard failedRecoveryAllowsEdit(source.owner,source.target.id) else { return false }
        #endif
        #if FLAREMAIL_REAL_V2
        guard noPendingRealSendForDraft(source.owner,source.target.id) else { return false }
        #endif
        guard source.target.entityKind == "draft", source.archive == nil, compositionCurrent(source),
              !liveTextOperation(creationKey(source.owner),id:source.target.id)
        else { return false }
        do {
            let edits = try OperationLedger<CompositionProof>(origin:origin.url,owner:source.owner,root:compositionRoot)
            let organization = try OperationLedger<OrganizationProof>(origin:origin.url,owner:source.owner,root:organizationRoot)
            // Earlier organization markers do not store item IDs. A pending
            // non-catalog operation could include this draft.
            if let batch = try organization.load(), !batch.action.catalogOnly { return false }
            return try edits.load()?.draftID != source.target.id
        } catch { return false }
    }

    public func openDraftFiles(_ row: IdentityMail.Row, window: UUID) async {
        guard window == draftFiles.id, draftFiles.phase == .idle, draftFiles.adoptedEditorWindow == nil,
              mailboxEditsEnabled else { return }
        guard let source = row.compositionSource, canManageFiles(source) else { draftFiles.phase = .blocked; return }
        draftFiles.source = source
        draftFiles.editScope = fixtureTriageScope
        await draftFileStep(.open)
    }

    public func lookupDraftFileReceipt(window: UUID) async {
        guard window == draftFiles.id, draftFiles.phase == .idle || draftFiles.phase == .unknown,
              draftFiles.adoptedEditorWindow == nil || (draftFiles.phase == .unknown && adoptedFilesCurrent()) else { return }
        if draftFiles.phase == .idle { draftFiles.editScope = fixtureTriageScope }
        await draftFileStep(.lookup)
    }

    public func importDraftFile(_ url: URL, window: UUID) async {
        let scope = fixtureTriageScope
        guard draftFiles.adoptedEditorWindow == nil || adoptedFilesCurrent(),
              window == draftFiles.id, draftFiles.editScope == scope, draftFiles.phase == .ready, draftFiles.canAdd,
              let source = draftFiles.source, canManageFiles(source) else { return }
        dismissDraftPreview(window:window)
        draftFiles.phase = .importing
        let stamp = UUID()
        draftFiles.stamp = stamp
        let change = try? await DraftFileImport.selected(url)
        guard draftFiles.adoptedEditorWindow == nil || adoptedFilesCurrent(),
              window == draftFiles.id, stamp == draftFiles.stamp, scope == fixtureTriageScope,
              mailboxEditsEnabled, !retired, status == .ready else { return }
        draftFiles.phase = .ready
        guard let change, !Task.isCancelled else { draftFiles.invalid = true; return }
        prepareFileReview(change,window:window)
    }

    public func renameDraftFile(_ id: String, to name: String, window: UUID) {
        prepareFileReview(.rename(id,name),window:window)
    }

    public func removeDraftFile(_ id: String, window: UUID) {
        prepareFileReview(.remove(id),window:window)
    }

    func prepareFileReview(_ change: DraftAttachments.Change, window: UUID) {
        guard draftFiles.adoptedEditorWindow == nil || adoptedFilesCurrent(),
              draftFiles.id == window, draftFiles.phase == .ready, draftFiles.editScope == fixtureTriageScope,
              let source = draftFiles.source, let draft = draftFiles.draft else { return }
        dismissDraftPreview(window:window)
        let key = creationKey(source.owner)
        guard canManageFiles(source), draftFiles.epoch == Self.fileEpochs[key],
              (try? fileLedger(source.owner).load() == nil) == true
        else { draftFiles.phase = .blocked; return }
        let operation = "\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString.lowercased())"
        do {
            draftFiles.review = try .init(draft,change:change,key:key,operation:operation)
            draftFiles.invalid = false
            draftFiles.phase = .review
        } catch { draftFiles.invalid = true }
    }

    public func cancelDraftFileReview(window: UUID) {
        guard draftFiles.id == window, draftFiles.phase == .review else { return }
        draftFiles.review = nil
        draftFiles.phase = .ready
    }

    public func confirmDraftFile(_ id: UUID, window: UUID) async {
        guard draftFiles.adoptedEditorWindow == nil || adoptedFilesCurrent(),
              draftFiles.id == window, draftFiles.phase == .review, let review = draftFiles.review,
              draftFiles.editScope == fixtureTriageScope, mailboxEditsEnabled, status == .ready, !retired,
              review.id == id, !Task.isCancelled else { return }
        draftFiles.review = nil
        await draftFileStep(.change(review))
    }

    public func checkDraftFileVersion(window: UUID) async {
        guard draftFiles.id == window, draftFiles.phase == .confirmed, draftFiles.mayReselect else { return }
        await draftFileStep(.reselect)
    }

    private enum DraftFileStep { case open, lookup, change(DraftAttachments.Review), reselect }
    private func draftFileStep(_ step: DraftFileStep) async {
        #if FLAREMAIL_DRAFT_SIMULATION
        let simulationEpoch = simulationStore?.gate.epoch
        #endif
        guard mailboxEditsEnabled, status == .ready, !retired, !Task.isCancelled else { return }
        guard let scope = draftFiles.editScope, scope == fixtureTriageScope else { return }
        let adopted = draftFiles.adoptedEditorWindow != nil
        guard !adopted || adoptedFilesCurrent() else { return }
        let stamp = UUID(), sessionID = generation, source = draftFiles.source
        draftFiles.stamp = stamp
        draftFiles.phase = .loading
        var uncertain = draftFiles.proof != nil
        func check() throws {
            guard stamp == draftFiles.stamp, scope == fixtureTriageScope, sessionID == generation,
                  status == .ready, mailboxEditsEnabled,
                  !retired, !Task.isCancelled, source.map(compositionCurrent) ?? true,
                  !adopted || adoptedFilesCurrent() else { throw CancellationError() }
        }
        func directory() async throws -> VerifiedCollection.Directory {
            try check()
            let raw = try await session.organizationDirectory()
            try check()
            if adopted { _ = try strictWireObject(raw,limit:128*1024) }
            var validator = Organization()
            try validator.checkDirectory(raw)
            let dir = try VerifiedCollection.Directory(raw)
            guard draftOwner == nil || draftOwner == dir.owner, draftFiles.owner == nil || draftFiles.owner == dir.owner,
                  source.map({ $0.owner == dir.owner && dir.permits($0.option,receiving:false) }) ?? true
            else { throw PREPasswordSession.Failure.invalidResponse }
            return dir
        }
        func select(_ selected: Composition.Source) async throws -> Composition.Selection {
            try check()
            let response = try await session.compose(.selection(selected.request()))
            try check()
            guard response.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
            let dir = try await directory()
            try check()
            let draft = try Composition.Selection.parse(response.body,source:selected,directory:dir,strictReply:adopted)
            guard DraftAttachments.supported(draft) else { throw PREPasswordSession.Failure.invalidResponse }
            return draft
        }
        do {
            let dir = try await directory()
            try check()
            draftFiles.owner = dir.owner
            let ledger = try fileLedger(dir.owner)
            let key = creationKey(dir.owner)
            let epoch = Self.fileEpochs[key,default:UUID()]
            Self.fileEpochs[key] = epoch
            let proof: FileProof
            let route: PREPasswordSession.CompositionRoute
            let pending = try ledger.load()
            switch step {
            case .lookup:
                guard let found = pending else {
                    draftFiles.phase = uncertain ? .blocked : .empty
                    return
                }
                guard found.scope == key, draftFiles.proof == nil || draftFiles.proof == found,
                      source == nil || source?.target.id == found.draftID else { draftFiles.phase = .blocked; return }
                guard !adopted || (draftFiles.pendingReadback?.proof == found && draftFiles.epoch == epoch)
                else { draftFiles.phase = .blocked; return }
                draftFiles.proof = found
                uncertain = true
                guard found.current else { draftFiles.phase = .unknown; return }
                proof = found
                route = .fileLookup(found)
            case .open:
                guard let source, pending == nil, canManageFiles(source) else { draftFiles.phase = .blocked; return }
                let draft = try await select(source)
                try check()
                guard canManageFiles(source), try ledger.load() == nil, Self.fileEpochs[key] == epoch,
                      !adopted || composition.selection?.exactDraftSnapshot(draft) == true
                else { draftFiles.phase = .blocked; return }
                draftFiles.draft = draft
                draftFiles.epoch = epoch
                draftFiles.phase = .ready
                return
            case .change(let review):
                guard pending == nil, review.proof.scope == key, epoch == draftFiles.epoch,
                      let source, canManageFiles(source), let previous = draftFiles.draft
                else { draftFiles.phase = .blocked; return }
                let fresh = try await select(source)
                try check()
                guard canManageFiles(source), fresh == previous,
                      fresh.from.name.utf8.elementsEqual(previous.from.name.utf8),
                      fresh.subject.utf8.elementsEqual(previous.subject.utf8),
                      fresh.body?.utf8.elementsEqual((previous.body ?? "").utf8) == true,
                      epoch == Self.fileEpochs[key], try ledger.load() == nil, review.proof.current,
                      (0...300).contains(Int(Date().timeIntervalSince1970)-review.proof.issued),
                      !adopted || (fresh.exactDraftSnapshot(previous) && composition.selection?.exactDraftSnapshot(fresh) == true)
                else { draftFiles.phase = .blocked; return }
                proof = review.proof
                let readback = adopted ? try DraftAttachmentReadback(review,draft:fresh) : nil
                #if FLAREMAIL_DRAFT_SIMULATION
                try authorizeSimulationEdit(dir.owner,draft:proof.draftID,epoch:simulationEpoch)
                #endif
                try ledger.reserve(proof)
                let reservedEpoch = UUID()
                Self.fileEpochs[key] = reservedEpoch
                Self.draftDownloadOwners.invalidate(key)
                if adopted {
                    draftFiles.epoch = reservedEpoch
                    draftFiles.pendingReadback = readback
                }
                draftFiles.proof = proof
                draftFiles.phase = .saving
                uncertain = true
                route = .fileChange(review)
            case .reselect:
                guard !adopted, pending == nil, let source, let receipt = draftFiles.receipt, canManageFiles(source) else {
                    draftFiles.phase = .blocked
                    return
                }
                let updated = Composition.Source(target:source.target,owner:dir.owner,option:source.option,
                    subject:source.subject,date:receipt.updatedAt,archive:nil,messageID:nil,token:source.token,page:source.page)
                let fresh = try await select(updated)
                try check()
                draftFiles.current = fresh.attachmentRevision == receipt.attachmentRevision &&
                    fresh.bodyRevision == receipt.bodyRevision && epoch == Self.fileEpochs[key] &&
                    (try? ledger.load() == nil) == true && canManageFiles(source)
                draftFiles.phase = .confirmed
                return
            }
            try check()
            let result = try await session.compose(route)
            try check()
            guard result.status == 200 else { draftFiles.phase = .unknown; return }
            if adopted { _ = try strictWireObject(result.body,limit:16*1024) }
            let receipt = try proof.confirm(result.body,owner:dir.owner)
            _ = try await directory()
            try check()
            guard proof.current else { draftFiles.phase = .unknown; return }
            try ledger.finish(proof)
            draftFiles.receipt = receipt
            if adopted {
                // Receipt proves one committed change, not the live draft.
                // Maintain the same editor only after strict exact readback.
                do {
                    guard let source, let previous = draftFiles.draft, let expected = draftFiles.pendingReadback,
                          expected.proof == proof, draftFiles.epoch == Self.fileEpochs[key] else {
                        throw PREPasswordSession.Failure.invalidResponse
                    }
                    let updated = Composition.Source(target:source.target,owner:source.owner,option:source.option,
                        subject:source.subject,date:receipt.updatedAt,archive:nil,messageID:nil,
                        token:source.token,page:source.page,createdBinding:source.createdBinding)
                    let fresh = try await select(updated)
                    try check()
                    guard expected.accepts(previous:previous,current:fresh,receipt:receipt),
                          draftFiles.epoch == Self.fileEpochs[key], try ledger.load() == nil, canManageFiles(source)
                    else { throw PREPasswordSession.Failure.invalidResponse }
                    composition.source = updated
                    composition.selection = fresh
                    composition.stamp = UUID()
                    draftFiles.source = updated
                    draftFiles.draft = fresh
                    draftFiles.proof = nil
                    draftFiles.receipt = nil
                    draftFiles.pendingReadback = nil
                    draftFiles.adoptedDidChange = true
                    draftFiles.phase = .ready
                    return
                } catch {
                    if !retired, !(await session.authenticated) { await signOut(); return }
                    guard stamp == draftFiles.stamp, scope == fixtureTriageScope, sessionID == generation,
                          status == .ready, mailboxEditsEnabled, !retired, adoptedDraftFilesActive
                    else { return }
                    composition.selection = nil
                    composition.state = .confirmed
                    draftFiles.pendingReadback = nil
                    draftFiles.proof = nil
                }
            }
            draftFiles.draft = nil
            draftFiles.phase = .confirmed
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard stamp == draftFiles.stamp, scope == fixtureTriageScope, sessionID == generation,
                  status == .ready, mailboxEditsEnabled, !retired else { return }
            if case .reselect = step {
                draftFiles.current = false
                draftFiles.phase = .confirmed
            } else {
                draftFiles.phase = uncertain ? .unknown : .blocked
            }
        }
    }

    // Forward-copy actions belong to the adopted editor. The original
    // ordinary managed row is re-read; no attachment ID or URL comes from
    // an editable field, and no source bytes are downloaded to the client.
    private struct ForwardCopyContext {
        let window, stamp, grant, connection: UUID
        let source: Composition.Source
        let draft: Composition.Selection
        let original: Composition.AdoptedForwardOrigin
        var owner: String { source.owner }
    }

    private func forwardCopyContext(window: UUID, requiringOriginal: Bool = true) throws -> ForwardCopyContext {
        #if FLAREMAIL_REAL_V2
        guard !realSend.blocksEditor else { throw PREPasswordSession.Failure.denied }
        #endif
        guard window == composition.windowID, composition.state == .editing, !adoptedDraftFilesActive,
              !retired, status == .ready, mailboxEditsEnabled, !Task.isCancelled,
              let source = composition.source, let draft = composition.selection,
              source.createdBinding != nil, let original = composition.adoptedForwardOrigin,
              original.window == window, original.generation == generation, original.grant == fixtureTriageScope,
              original.destinationID == draft.reference, source.target == draft.target,
              original.source.owner.utf8.elementsEqual(source.owner.utf8),
              original.source.target.addressId == source.target.addressId,
              original.source.target.domainId == source.target.domainId,
              original.selection.from.email.utf8.elementsEqual(draft.from.email.utf8),
              DraftAttachments.supported(draft), canManageFiles(source),
              !requiringOriginal || compositionCurrent(original.source)
        else { throw PREPasswordSession.Failure.denied }
        return .init(window:window,stamp:composition.forwardCopy.stamp,grant:fixtureTriageScope,
                     connection:generation,source:source,draft:draft,original:original)
    }

    private func requireForwardCopy(_ context: ForwardCopyContext, requiringOriginal: Bool = true) throws {
        let active = try forwardCopyContext(window:context.window,requiringOriginal:requiringOriginal)
        guard active.stamp == context.stamp, active.grant == context.grant, active.connection == context.connection,
              active.source.token == context.source.token, active.source.page == context.source.page,
              active.draft.exactDraftSnapshot(context.draft),
              active.original.source.token == context.original.source.token,
              active.original.source.page == context.original.source.page,
              active.original.selection.revision == context.original.selection.revision,
              let epoch = composition.forwardCopy.epoch, Self.fileEpochs[creationKey(context.owner)] == epoch
        else { throw CancellationError() }
    }

    private func forwardDirectory(_ context: ForwardCopyContext, requiringOriginal: Bool) async throws -> (Data,VerifiedCollection.Directory) {
        try requireForwardCopy(context,requiringOriginal:requiringOriginal)
        let raw = try await session.organizationDirectory()
        try requireForwardCopy(context,requiringOriginal:requiringOriginal)
        _ = try strictWireObject(raw,limit:128*1024)
        var validator = Organization()
        try validator.checkDirectory(raw)
        let dir = try VerifiedCollection.Directory(raw)
        guard dir.owner.utf8.elementsEqual(context.source.owner.utf8),
              dir.permits(context.source.option,receiving:false)
        else { throw PREPasswordSession.Failure.invalidResponse }
        return (raw,dir)
    }

    private func selectForwardCopyDraft(_ context: ForwardCopyContext, source: Composition.Source,
                                        requiringOriginal: Bool = true) async throws -> Composition.Selection {
        try requireForwardCopy(context,requiringOriginal:requiringOriginal)
        let response = try await session.compose(.selection(source.request()))
        try requireForwardCopy(context,requiringOriginal:requiringOriginal)
        guard response.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
        let (_,dir) = try await forwardDirectory(context,requiringOriginal:requiringOriginal)
        let fresh = try Composition.Selection.parse(response.body,source:source,directory:dir,strictReply:true)
        guard DraftAttachments.supported(fresh) else { throw PREPasswordSession.Failure.invalidResponse }
        return fresh
    }

    private func freshOriginalChoices(_ context: ForwardCopyContext) async throws -> [OriginalFileChoice] {
        try requireForwardCopy(context)
        let original = context.original.source
        guard let row = identityCounts.mail?.rows.first(where: { $0.token == original.token }) else {
            throw PREPasswordSession.Failure.denied
        }
        func selection() async throws -> Data {
            try requireForwardCopy(context)
            let response = try await session.compose(.selection(original.request()))
            try requireForwardCopy(context)
            guard response.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
            return response.body
        }
        let first = try await selection()
        let (raw,_) = try await forwardDirectory(context,requiringOriginal:true)
        let reader = try ForwardOriginalReader(row:row,source:original,preserved:context.original.selection,
                                               selectionReply:first,directoryReply:raw)
        let choices = try await session.readForwardOriginalFiles(reader,expectedOrigin:origin)
        try requireForwardCopy(context)
        let last = try await selection()
        let (current,_) = try await forwardDirectory(context,requiringOriginal:true)
        try reader.requireCurrent(selectionReply:last,directoryReply:current)
        try requireForwardCopy(context)
        return choices
    }

    private func freshCopyPin(_ context: ForwardCopyContext, choice: OriginalFileChoice) async throws -> OriginalFilePin {
        let choices = try await freshOriginalChoices(context)
        guard choices.filter({ choice.sameCurrentFile($0) }).count == 1 else { throw PREPasswordSession.Failure.invalidResponse }
        try requireForwardCopy(context)
        let response = try await session.draftTransfer(.selectCopy(choice),expectedOrigin:origin)
        try requireForwardCopy(context)
        return try OriginalFilePin(choice,reply:response)
    }

    private func forwardCopyFailed(_ context: ForwardCopyContext, uncertain: Bool) async {
        if !retired, !(await session.authenticated) { await signOut(); return }
        guard composition.windowID == context.window, composition.forwardCopy.stamp == context.stamp,
              generation == context.connection, fixtureTriageScope == context.grant, status == .ready, !retired
        else { return }
        composition.forwardCopy.rows = []
        if !uncertain {
            composition.forwardCopy.review = nil
            composition.forwardCopy.chosen = nil
        }
        composition.forwardCopy.phase = uncertain ? .unknown : .unavailable
    }

    public func loadForwardOriginalFiles(window: UUID, edit: Composition.Edit) async {
        guard window == composition.windowID, !adoptedDraftFilesActive,
              composition.forwardCopy.phase == .idle || composition.forwardCopy.phase == .unavailable,
              let draft = composition.selection, !edit.hasChanges(from:draft) else { return }
        guard let context = try? forwardCopyContext(window:window), draft.attachments.count < 10,
              (try? fileLedger(context.owner).load() == nil) == true else {
            composition.forwardCopy.phase = .unavailable
            return
        }
        let key = creationKey(context.owner), epoch = Self.fileEpochs[key,default:UUID()]
        Self.fileEpochs[key] = epoch
        composition.forwardCopy = ForwardCopyFlow()
        composition.forwardCopy.epoch = epoch
        composition.forwardCopy.phase = .loading
        guard let context = try? forwardCopyContext(window:window) else {
            composition.forwardCopy.phase = .unavailable
            return
        }
        do {
            let choices = try await freshOriginalChoices(context)
            let fresh = try await selectForwardCopyDraft(context,source:context.source)
            try requireForwardCopy(context)
            guard fresh.exactDraftSnapshot(context.draft),
                  try fileLedger(context.owner).load() == nil else { throw PREPasswordSession.Failure.invalidResponse }
            let remaining = 12*1024*1024 - fresh.attachments.reduce(0) { $0 + $1.size }
            composition.forwardCopy.rows = choices.filter { $0.size <= remaining }.map(ForwardCopyFlow.Row.init)
            composition.forwardCopy.phase = .choices
        } catch { await forwardCopyFailed(context,uncertain:false) }
    }

    public func chooseForwardOriginalFile(_ id: UUID, window: UUID, edit: Composition.Edit) async {
        guard window == composition.windowID, composition.forwardCopy.phase == .choices,
              let row = composition.forwardCopy.rows.first(where:{ $0.id == id }),
              let draft = composition.selection, !edit.hasChanges(from:draft) else { return }
        guard let context = try? forwardCopyContext(window:window) else {
            composition.forwardCopy = ForwardCopyFlow()
            composition.forwardCopy.phase = .unavailable
            return
        }
        composition.forwardCopy.phase = .loading
        do {
            try requireForwardCopy(context)
            guard try fileLedger(context.owner).load() == nil else { throw PREPasswordSession.Failure.denied }
            let pin = try await freshCopyPin(context,choice:row.choice)
            let fresh = try await selectForwardCopyDraft(context,source:context.source)
            try requireForwardCopy(context)
            guard fresh.exactDraftSnapshot(context.draft), try fileLedger(context.owner).load() == nil
            else { throw PREPasswordSession.Failure.invalidResponse }
            let operation = "\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString.lowercased())"
            composition.forwardCopy.review = try ForwardFileCopyReview(pin,destination:DraftFileSnapshot(fresh),
                                                                       scope:creationKey(context.owner),operation:operation)
            composition.forwardCopy.rows = []
            composition.forwardCopy.chosen = row
            composition.forwardCopy.phase = .review
        } catch { await forwardCopyFailed(context,uncertain:false) }
    }

    public func cancelForwardCopy(window: UUID) {
        guard window == composition.windowID,
              [.loading,.choices,.review,.unavailable].contains(composition.forwardCopy.phase) else { return }
        composition.forwardCopy = ForwardCopyFlow()
    }

    public func confirmForwardCopy(_ id: UUID, window: UUID, edit: Composition.Edit) async {
        #if FLAREMAIL_DRAFT_SIMULATION
        let simulationEpoch = simulationStore?.gate.epoch
        #endif
        guard window == composition.windowID, composition.forwardCopy.phase == .review,
              let review = composition.forwardCopy.review, review.id == id,
              let draft = composition.selection, !edit.hasChanges(from:draft) else { return }
        guard let context = try? forwardCopyContext(window:window) else {
            composition.forwardCopy = ForwardCopyFlow()
            composition.forwardCopy.phase = .unavailable
            return
        }
        composition.forwardCopy.phase = .loading
        var uncertain = false
        do {
            try requireForwardCopy(context)
            let ledger = try fileLedger(context.owner)
            guard try ledger.load() == nil else { throw PREPasswordSession.Failure.denied }
            let pin = try await freshCopyPin(context,choice:review.original.choice)
            let fresh = try await selectForwardCopyDraft(context,source:context.source)
            try requireForwardCopy(context)
            guard fresh.exactDraftSnapshot(context.draft), try ledger.load() == nil,
                  review.proof.scope == creationKey(context.owner),
                  review.matches(pin,destination:try DraftFileSnapshot(fresh))
            else { throw PREPasswordSession.Failure.invalidResponse }
            #if FLAREMAIL_DRAFT_SIMULATION
            try authorizeSimulationEdit(context.owner,draft:review.proof.draftID,epoch:simulationEpoch)
            #endif
            try ledger.reserve(review.proof)
            uncertain = true
            let key = creationKey(context.owner), epoch = UUID()
            Self.fileEpochs[key] = epoch
            Self.draftDownloadOwners.invalidate(key)
            composition.forwardCopy.epoch = epoch
            composition.forwardCopy.phase = .submitting
            try requireForwardCopy(context)
            let result = try await session.draftTransfer(.copy(review),expectedOrigin:origin)
            try await finishForwardCopy(context,review:review,result:result)
        } catch { await forwardCopyFailed(context,uncertain:uncertain) }
    }

    /// No replay of an uncertain copy, even after a conflict, timeout or
    /// malformed receipt. The exact shared operation/body digest GET is the
    /// only allowed recovery; the separate draft-files ledger can also
    /// recover it following a closed or backgrounded editor.
    public func lookupForwardCopy(window: UUID) async {
        guard composition.forwardCopy.phase == .unknown, let review = composition.forwardCopy.review,
              let context = try? forwardCopyContext(window:window,requiringOriginal:false) else { return }
        composition.forwardCopy.phase = .submitting
        do {
            try requireForwardCopy(context,requiringOriginal:false)
            guard review.proof.current, review.proof.scope == creationKey(context.owner),
                  try fileLedger(context.owner).load() == review.proof else { throw PREPasswordSession.Failure.denied }
            _ = try await forwardDirectory(context,requiringOriginal:false)
            try requireForwardCopy(context,requiringOriginal:false)
            let result = try await session.compose(.fileLookup(review.proof))
            try await finishForwardCopy(context,review:review,result:result)
        } catch { await forwardCopyFailed(context,uncertain:true) }
    }

    private func finishForwardCopy(_ context: ForwardCopyContext, review: ForwardFileCopyReview,
                                   result: PREPasswordSession.Reply) async throws {
        try requireForwardCopy(context,requiringOriginal:false)
        guard result.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
        let receipt = try review.proof.confirm(result.body,owner:context.owner)
        _ = try await forwardDirectory(context,requiringOriginal:false)
        try requireForwardCopy(context,requiringOriginal:false)
        let ledger = try fileLedger(context.owner)
        guard review.proof.current, try ledger.load() == review.proof else { throw PREPasswordSession.Failure.denied }
        try ledger.finish(review.proof)
        // The receipt is now authoritative, but not a new editing baseline.
        // Fresh exact content + ordered file pins are required to continue.
        do {
            let source = Composition.Source(target:context.source.target,owner:context.owner,option:context.source.option,
                subject:context.source.subject,date:receipt.updatedAt,archive:nil,messageID:nil,
                token:context.source.token,page:context.source.page,createdBinding:context.source.createdBinding)
            let fresh = try await selectForwardCopyDraft(context,source:source,requiringOriginal:false)
            try requireForwardCopy(context,requiringOriginal:false)
            guard context.draft.matchesCopiedFile(fresh,receipt:receipt,reviewed:review), try ledger.load() == nil
            else { throw PREPasswordSession.Failure.invalidResponse }
            composition.source = source
            composition.selection = fresh
            composition.stamp = UUID()
            composition.forwardCopy = ForwardCopyFlow()
            composition.forwardCopy.didCopy = true
            // Text was pinned unchanged. Keep the existing local edit value
            // intact (including any late input), not a newly reset form.
        } catch {
            if !retired, !(await session.authenticated) { await signOut(); return }
            guard composition.windowID == context.window, composition.forwardCopy.stamp == context.stamp,
                  generation == context.connection, fixtureTriageScope == context.grant, !retired else { return }
            composition.selection = nil
            composition.forwardCopy = ForwardCopyFlow()
            composition.state = .confirmed
        }
    }

    #if !FLAREMAIL_DRAFT_SIMULATION
    public private(set) var failedRecovery = FailedDraftRecoveryPresentation()
    private enum FailedRecoveryOpen: Error { case incompleteCandidate }

    private func failedRecoveryStore(_ owner: String) throws -> FailedDraftFileRecovery.Store {
        try .init(origin:origin,owner:owner,root:compositionRoot)
    }

    // MainActor admission: no suspension between all ledger checks and
    // reserve. Existing file/text/send operations use the exact draft gate;
    // create and filing have no reliable draft ID and use the owner gate.
    private func failedRecoveryAllowsEdit(_ owner: String,_ draftID: String?) -> Bool {
        do {
            guard let proof = try failedRecoveryStore(owner).pending() else { return true }
            return draftID.map { !RealSendWire.exact($0,proof.draftID) } ?? false
        } catch { return false }
    }

    private func failedRecoveryMutationFree(_ scope: FailedDraftFileRecovery.Scope) -> Bool {
        let owner = scope.owner,id = scope.target.id
        #if FLAREMAIL_REAL_V2
        guard noPendingRealSendForDraft(owner,id) else { return false }
        #endif
        guard !liveTextOperation(creationKey(owner),id:id),noPendingFiling(owner),
              !filingWindowsHere().contains(where:{ !$0.filingEditors.isEmpty }) else { return false }
        do {
            return try OperationLedger<CreateProof>(origin:origin.url,owner:owner,root:compositionRoot).load() == nil &&
                OperationLedger<CompositionProof>(origin:origin.url,owner:owner,root:compositionRoot).load()?.draftID != id &&
                fileLedger(owner).load()?.draftID != id &&
                (OperationLedger<OrganizationProof>(origin:origin.url,owner:owner,root:organizationRoot).load()?.action.catalogOnly ?? true) &&
                RestoreLedger(origin:origin.url,owner:owner,root:restoreRoot ?? organizationRoot).load() == nil
        } catch { return false }
    }

    private struct RecoveryOpening {
        let window,stamp,connection,grant: UUID
        let source: Composition.Source
    }

    private func recoveryOpening(_ window: UUID,stamp: UUID? = nil) -> RecoveryOpening? {
        guard composition.windowID == window,stamp.map({ $0 == composition.stamp }) ?? true,
              composition.state == .unavailable,composition.selection == nil,let source = composition.source,
              source.target.entityKind == "draft",source.createdBinding == nil,source.readerBinding == nil,
              source.archive == nil,compositionCurrent(source),mailboxEditsEnabled else { return nil }
        return .init(window:window,stamp:composition.stamp,connection:generation,grant:fixtureTriageScope,source:source)
    }

    private func recoveryCurrent(_ opening: RecoveryOpening) -> Bool {
        guard let now = recoveryOpening(opening.window,stamp:opening.stamp),
              now.connection == opening.connection,now.grant == opening.grant,
              now.source.token == opening.source.token,now.source.page == opening.source.page,
              now.source.target == opening.source.target,RealSendWire.exact(now.source.owner,opening.source.owner),
              RealSendWire.exact(now.source.date,opening.source.date),!Task.isCancelled else { return false }
        return true
    }

    private func recoveryScope(_ opening: RecoveryOpening,epoch: UUID) async throws -> FailedDraftFileRecovery.Scope {
        guard recoveryCurrent(opening) else { throw CancellationError() }
        let schema = try await session.failedFileRecoverySchema(owner:opening.source.owner,sessionEpoch:epoch)
        guard recoveryCurrent(opening) else { throw CancellationError() }
        let directory = try await session.organizationDirectory()
        guard recoveryCurrent(opening),try await session.failedFileRecoverySessionEpoch() == epoch,
              recoveryCurrent(opening) else { throw CancellationError() }
        return try .init(origin:origin,schemaVersion:schema,generation:opening.connection,grant:opening.grant,
                         source:opening.source,directoryBytes:directory)
    }

    private func readFailedRecovery(_ opening: RecoveryOpening,scope: FailedDraftFileRecovery.Scope,
                                    epoch: UUID) async throws -> FailedDraftFileRecovery.Selection {
        guard recoveryCurrent(opening),failedRecoveryMutationFree(scope),failedRecoveryAllowsEdit(scope.owner,nil) else { throw CancellationError() }
        let detail = try await session.readServerDrafts(.active(id:scope.target.id))
        guard recoveryCurrent(opening) else { throw CancellationError() }
        let evidence = try FailedDraftFileRecovery.IncompleteDetail.parse(detail,source:opening.source,scope:scope)
        let selection = try await session.readFailedDraftFileSelection(.init(scope:scope),current:scope,sessionEpoch:epoch,
            isCurrent:{ self.recoveryCurrent(opening) && self.failedRecoveryMutationFree(scope) && self.failedRecoveryAllowsEdit(scope.owner,nil) })
        guard recoveryCurrent(opening),evidence.matches(selection),
              try await recoveryScope(opening,epoch:epoch) == scope,
              recoveryCurrent(opening),failedRecoveryMutationFree(scope),failedRecoveryAllowsEdit(scope.owner,nil)
        else { throw PREPasswordSession.Failure.invalidResponse }
        return selection
    }

    private func openFailedRecovery(window: UUID,stamp: UUID) async {
        guard let opening = recoveryOpening(window,stamp:stamp),failedRecovery.phase == .idle else { return }
        // Do not expose a recovery UI until both positive active-detail
        // evidence and the exact typed recovery selection have succeeded.
        do {
            let epoch = try await session.failedFileRecoverySessionEpoch()
            let scope = try await recoveryScope(opening,epoch:epoch)
            let selection = try await readFailedRecovery(opening,scope:scope,epoch:epoch)
            guard recoveryCurrent(opening) else { return }
            failedRecovery.context = scope
            failedRecovery.sessionEpoch = epoch
            failedRecovery.selection = selection
            failedRecovery.items = selection.failed.map(FailedDraftRecoveryPresentation.Item.init)
            failedRecovery.phase = selection.status == .uploading ? .uploading : .choose
        } catch {
            if !retired, !(await session.authenticated) { await signOut() }
        }
    }

    public func selectFailedRecoveryFile(_ id: String,window: UUID) {
        guard let opening = recoveryOpening(window),recoveryCurrent(opening),failedRecovery.phase == .choose,
              let scope = failedRecovery.context,let selection = failedRecovery.selection,
              failedRecovery.items.contains(where:{ RealSendWire.exact($0.id,id) }),
              failedRecoveryMutationFree(scope),failedRecoveryAllowsEdit(scope.owner,nil) else { return }
        do {
            let review = try selection.review(attachmentID:id,current:scope)
            failedRecovery.selection = nil
            failedRecovery.review = review
            failedRecovery.chosen = .init(review.selected)
            failedRecovery.phase = .review
        } catch { failedRecovery = .init(); failedRecovery.phase = .blocked }
    }

    public func cancelFailedRecoveryReview(window: UUID) {
        guard recoveryOpening(window) != nil,failedRecovery.phase == .review else { return }
        failedRecovery.review?.cancel()
        failedRecovery = .init()
        // The one-use choice was consumed. Don't reuse old evidence.
        failedRecovery.phase = .cancelled
    }

    public func confirmFailedRecovery(window: UUID) async {
        guard let opening = recoveryOpening(window),recoveryCurrent(opening),failedRecovery.phase == .review,
              let previous = failedRecovery.context,let previousEpoch = failedRecovery.sessionEpoch,
              let review = failedRecovery.review else { return }
        failedRecovery.phase = .submitting
        failedRecovery.review = nil
        failedRecovery.items = []; failedRecovery.chosen = nil
        var reserved = false
        defer { review.cancel() }
        do {
            let epoch = try await session.failedFileRecoverySessionEpoch()
            guard epoch == previousEpoch else { throw CancellationError() }
            let scope = try await recoveryScope(opening,epoch:epoch)
            guard scope == previous else { throw CancellationError() }
            let fresh = try await readFailedRecovery(opening,scope:scope,epoch:epoch)
            let store = try failedRecoveryStore(scope.owner)
            let confirmation = try review.confirm(current:scope,fresh:fresh) { proof in
                guard self.recoveryCurrent(opening),self.failedRecoveryMutationFree(scope),
                      self.failedRecoveryAllowsEdit(scope.owner,nil) else { throw PREPasswordSession.Failure.denied }
                try store.reserve(proof)
                reserved = true
                let key = creationKey(scope.owner)
                Self.fileEpochs[key] = UUID(); Self.creationEpochs[key] = UUID()
                Self.draftDownloadOwners.invalidate(key)
            }
            let receipt = try await session.abandonFailedDraftFile(confirmation,current:scope,sessionEpoch:epoch,store:store,
                isCurrent:{ self.recoveryCurrent(opening) && self.failedRecoveryMutationFree(scope) })
            try await finishFailedRecovery(receipt,opening:opening,scope:scope,epoch:epoch,store:store)
        } catch { await failedRecoveryError(opening,prior:reserved) }
    }

    public func lookupFailedRecovery(window: UUID) async {
        guard let opening = recoveryOpening(window),recoveryCurrent(opening),failedRecovery.phase == .unknown,
              !failedRecovery.expired else { return }
        failedRecovery.phase = .checking
        do {
            let epoch = try await session.failedFileRecoverySessionEpoch()
            let scope = try await recoveryScope(opening,epoch:epoch)
            let store = try failedRecoveryStore(scope.owner)
            guard let proof = try store.pending(),proof.matches(scope) else { throw PREPasswordSession.Failure.denied }
            guard proof.current else { failedRecovery.expired = true; failedRecovery.phase = .unknown; return }
            guard failedRecoveryMutationFree(scope) else { throw PREPasswordSession.Failure.denied }
            let receipt = try await session.lookupFailedDraftFileReceipt(.init(proof:proof,scope:scope),current:scope,sessionEpoch:epoch,store:store,
                isCurrent:{ self.recoveryCurrent(opening) && self.failedRecoveryMutationFree(scope) })
            try await finishFailedRecovery(receipt,opening:opening,scope:scope,epoch:epoch,store:store)
        } catch { await failedRecoveryError(opening,prior:true) }
    }

    private func finishFailedRecovery(_ receipt: FailedDraftFileRecovery.Receipt,opening: RecoveryOpening,
                                      scope: FailedDraftFileRecovery.Scope,epoch: UUID,store: FailedDraftFileRecovery.Store) async throws {
        guard try await recoveryScope(opening,epoch:epoch) == scope, recoveryCurrent(opening),failedRecoveryMutationFree(scope)
        else { throw CancellationError() }
        let result = try await session.readbackFailedDraftFile(receipt,current:scope,sessionEpoch:epoch,store:store,
            isCurrent:{ self.recoveryCurrent(opening) && self.failedRecoveryMutationFree(scope) })
        guard try await recoveryScope(opening,epoch:epoch) == scope,recoveryCurrent(opening),failedRecoveryMutationFree(scope)
        else { throw CancellationError() }
        try store.finish(result,current:scope)
        failedRecovery = .init()
        failedRecovery.remainingCount = result.remaining.count
        failedRecovery.phase = .finished
        // Do not adopt any partial metadata into the editor. Close, refresh
        // the managed Drafts list, and explicitly open a fresh strict draft.
    }

    private func failedRecoveryError(_ opening: RecoveryOpening,prior: Bool) async {
        if !retired, !(await session.authenticated) { await signOut(); return }
        guard recoveryCurrent(opening) else { return }
        failedRecovery = .init()
        failedRecovery.phase = prior ? .unknown : .blocked
    }
    #endif

    public private(set) var composition = Composition()
    var compositionRoot: URL?
    #if FLAREMAIL_REAL_V2
    public private(set) var realSend = RealSendComposer()
    public private(set) var realSendReceiptStatus: RealSendComposer.Phase = .idle
    private var realSendReceiptToken = UUID()
    #endif

    public func closeComposition(windowID: UUID) {
        if composition.windowID == windowID { closeComposition() }
    }

    private func closeComposition() {
        #if !FLAREMAIL_DRAFT_SIMULATION
        failedRecovery.review?.cancel()
        failedRecovery = FailedDraftRecoveryPresentation()
        #endif
        if adoptedDraftFilesActive { closeDraftFiles(draftFiles.id) }
        #if FLAREMAIL_REAL_V2
        realSend = RealSendComposer()
        realSendReceiptToken = UUID()
        realSendReceiptStatus = .idle
        #endif
        #if FLAREMAIL_DRAFT_SIMULATION
        if simulation.source != nil { simulation = DraftSimulation() }
        #endif
        if let id = composition.sourceCreationWindow { closeCreation(windowID:id) }
        composition = Composition()
    }

    public func useLocalCandidate(stamp: UUID) {
        guard composition.stamp == stamp, composition.state == .candidate else { return }
        composition.sourceReview = nil
    }

    public func confirmSourceDraft(_ id: UUID) async {
        guard composition.state == .candidate, let review = composition.sourceReview, review.id == id,
              let source = composition.source, compositionCurrent(source), mailboxEditsEnabled,
              review.mode != .reply || validReplyAvailability,
              creation.phase == .idle, !Task.isCancelled else { return }
        composition.sourceReview = nil
        composition.sourceCreationWindow = creation.windowID
        composition.sourceCreationMode = review.mode
        composition.state = .creating
        creation.owner = source.owner
        await creationStep(.source(review))
    }

    private func recheckSource(_ review: Composition.SourceReview, check: () throws -> Void,
                               directory: () async throws -> VerifiedCollection.Directory) async throws {
        guard let source = composition.source, let selected = composition.selection,
              review.proof.current else { throw PREPasswordSession.Failure.invalidResponse }
        let response = try await session.compose(.selection(source.request()))
        try check()
        guard response.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
        let dir = try await directory()
        try check()
        let fresh = try Composition.Selection.parse(response.body,source:source,directory:dir,strictReply:review.mode == .reply)
        guard fresh == selected, fresh.archivedAt == nil else { throw PREPasswordSession.Failure.invalidResponse }
        if review.mode == .reply {
            guard validReplyAvailability else { throw PREPasswordSession.Failure.invalidResponse }
            guard let expected = composition.replyAvailability, expected.historical == (review.historicalProof != nil),
                  try await verifyReplyAvailability(fresh,requiring:expected,check:check) == expected else { throw PREPasswordSession.Failure.invalidResponse }
            try check()
        }
        let request = try Composition.Candidate.request(fresh,mode:review.mode,quote:review.quote,pins:[])
        let result = try await session.compose(review.historicalProof == nil ? .preview(request) : .historicalReplyPreview(request))
        try check()
        guard result.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
        let data = try await session.organizationDirectory()
        try check()
        var validator = Organization()
        if source.readerBinding != nil { _ = try strictWireObject(data,limit:128*1024) }
        try validator.checkDirectory(data)
        let current = try VerifiedCollection.Directory(data)
        let own = Set(try IdentityCounts.catalog(data).filter { $0.kind == .address }.map { $0.name.lowercased() })
        guard own == review.aliases, current.owner == source.owner, fresh.from.matches(current)
        else { throw PREPasswordSession.Failure.invalidResponse }
        let candidate = try Composition.Candidate.parse(result.body,source:fresh,mode:review.mode,
                                                         quote:review.quote,pins:[],own:own,historical:review.historicalProof != nil)
        let frozen = try Composition.SourceReview(source:source,selection:fresh,draft:candidate,mode:review.mode,
                                                   quote:review.quote,aliases:own,epoch:review.epoch,
                                                   operation:review.proof.operation)
        guard frozen.bytes == review.bytes else { throw PREPasswordSession.Failure.invalidResponse }
    }

    private func readerReplyEvidence(rowID: String, page: UUID, grant: UUID) -> Composition.ReaderEvidence? {
        guard !retired, status == .ready, mailboxEditsEnabled, fixtureTriageStatus != .pending,
              folder == .inbox, activeSearch.isEmpty, !automaticReadNeedsRefresh(rowID:rowID),
              binaryExport == nil, fixtureTriageScope == grant, let reader, case .ready = reader.state,
              reader.fixtureTriagePageToken == page, reader.body != nil,
              let list = reader.page, list.folder == .inbox, let index = reader.selection,
              list.messages.indices.contains(index), let evidence = reader.replyEvidence,
              evidence.id.utf8.elementsEqual(rowID.utf8),
              list.messages[index].id.utf8.elementsEqual(rowID.utf8) else { return nil }
        return evidence
    }

    public func canStartReaderReply(rowID: String, page: UUID, grant: UUID) -> Bool {
        composition.state == .idle && readerReplyEvidence(rowID:rowID,page:page,grant:grant) != nil
    }

    public func openReaderReply(rowID: String, page: UUID, grant: UUID, windowID: UUID) async {
        guard composition.windowID == windowID, canStartReaderReply(rowID:rowID,page:page,grant:grant),
              let evidence = readerReplyEvidence(rowID:rowID,page:page,grant:grant), !Task.isCancelled else { return }
        let connection = generation
        composition.state = .loading
        do {
            let wire = try await session.organizationDirectory()
            guard generation == connection, composition.windowID == windowID, !Task.isCancelled,
                  readerReplyEvidence(rowID:rowID,page:page,grant:grant) == evidence else { throw CancellationError() }
            // Both the strict shape and the complete active send/receive
            // directory must be verified before building a target.
            _ = try strictWireObject(wire,limit:128*1024)
            var validator = Organization()
            try validator.checkDirectory(wire)
            let source = try evidence.source(directory:VerifiedCollection.Directory(wire),page:page,grant:grant)
            guard compositionCurrent(source) else { throw CancellationError() }
            composition.source = source
            composition.owner = source.owner
            await compositionStep(.open)
        } catch {
            if !(await session.authenticated), !retired { await signOut() }
            if composition.windowID == windowID { composition.state = .unavailable }
        }
    }

    // Acknowledged one-shot PATCH is never retried. Continue the same adopted
    // editor only after another current, exact, read-only draft selection.
    private func reselectSavedDraft(_ original: Composition.Source, previous: Composition.Selection,
                                    review: Composition.Review, receipt: CompositionProof.Confirmed,
                                    check: () throws -> Void,
                                    directory: () async throws -> (VerifiedCollection.Directory,Set<String>)) async throws -> (Composition.Source,Composition.Selection) {
        guard let binding = original.createdBinding, let sender = review.edit.expectedSender(previous) else {
            throw PREPasswordSession.Failure.invalidResponse
        }
        try check()
        let (dir,_) = try await directory()
        try check()
        guard let option = dir.options.first(where:{ $0.kind == .address && $0.key.utf8.elementsEqual(sender.id.utf8) }),
              option.domainID.utf8.elementsEqual(sender.domainId.utf8), option.name.utf8.elementsEqual(sender.email.utf8),
              dir.permits(option,receiving:false) else { throw PREPasswordSession.Failure.invalidResponse }
        let title = review.edit.subject.trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{FEFF}")))
        let target = Organization.Target(entityKind:"draft",id:original.target.id,folder:"drafts",addressId:sender.id,domainId:sender.domainId)
        let source = Composition.Source(target:target,owner:original.owner,option:option,
            subject:title.isEmpty ? "未命名草稿" : title,date:receipt.updatedAt,archive:nil,messageID:nil,
            token:original.token,page:original.page,createdBinding:binding)
        let response = try await session.compose(.selection(source.request()))
        try check()
        guard response.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
        let (fresh,_) = try await directory()
        try check()
        let selected = try Composition.Selection.parse(response.body,source:source,directory:fresh,strictReply:true)
        guard selected.bodyRevision == receipt.bodyRevision, selected.attachmentRevision == receipt.attachmentRevision,
              review.edit.matchesSaved(selected,previous:previous),
              noPendingFiling(original.owner), filesAllowEdit(original.owner,source.target.id),
              try OperationLedger<CompositionProof>(origin:origin.url,owner:original.owner,root:compositionRoot).load() == nil
        else { throw PREPasswordSession.Failure.invalidResponse }
        try check()
        return (source,selected)
    }

    private func compositionCurrent(_ source: Composition.Source) -> Bool {
        if let binding = source.createdBinding {
            guard !retired, status == .ready, mailboxEditsEnabled, fixtureTriageStatus != .pending,
                  binding.window == composition.windowID, binding.generation == generation,
                  binding.grant == fixtureTriageScope, source.target.entityKind == "draft", source.target.folder == "drafts",
                  source.target.id.utf8.elementsEqual(binding.receiptID.utf8), source.archive == nil else { return false }
            if let record = textOperations[source.target.id], [.unknown,.expired,.pending].contains(record.status) { return false }
            return true
        }
        if let binding = source.readerBinding {
            return readerReplyEvidence(rowID:source.target.id,page:source.page,grant:binding.grant) == binding.evidence
        }
        guard !retired, status == .ready, let page = identityCounts.mail,
              page.stamp == source.page, identityCounts.selected == source.option,
              !page.loading, !page.failed, page.reading == nil, page.criteria == nil,
              page.rows.contains(where: { $0.token == source.token }) else { return false }
        if source.target.folder == "drafts" {
            guard mailboxEditsEnabled, fixtureTriageStatus != .pending else { return false }
            if let record = textOperations[source.target.id],
               [.unknown,.expired,.pending].contains(record.status) { return false }
        }
        return true
    }

    /// Gesture shortcuts may only open an ordinary, already-authoritative
    /// identity source for the existing reply-all/forward preparation flow.
    public func canStartSwipeComposition(_ row: IdentityMail.Row) -> Bool {
        guard composition.state == .idle, mailboxEditsEnabled, fixtureTriageStatus != .pending,
              !row.isDraft, let source = row.compositionSource, source.archive == nil,
              compositionCurrent(source) else { return false }
        return source.target.folder == "inbox" || source.target.folder == "sent"
    }

    public func openComposition(_ row: IdentityMail.Row, swipeConsent: UUID? = nil) async {
        if let swipeConsent {
            guard swipeConsent == fixtureTriageScope, canStartSwipeComposition(row) else { return }
        }
        guard composition.state == .idle, let source = row.compositionSource,
              compositionCurrent(source), !Task.isCancelled else { return }
        composition.source = source
        composition.owner = source.owner
        await compositionStep(.open)
    }

    public func reviewComposition(_ edit: Composition.Edit, stamp: UUID) -> Bool {
        #if FLAREMAIL_REAL_V2
        guard !realSend.blocksEditor else { return false }
        #endif
        guard composition.stamp == stamp, composition.state == .editing, !composition.forwardCopy.blocksEditing, !adoptedDraftFilesActive,
              let source = composition.source, compositionCurrent(source),
              let draft = composition.selection, draft.isDraft, filesAllowEdit(source.owner,source.target.id) else { return false }
        let operation = "\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString.lowercased())"
        guard let review = try? Composition.Review(draft,edit:edit,operation:operation) else { return false }
        #if FLAREMAIL_REAL_V2
        realSend = RealSendComposer()
        #endif
        composition.review = review
        composition.state = .review
        return true
    }

    public func cancelCompositionReview() {
        guard composition.state == .review else { return }
        composition.review = nil
        composition.state = .editing
    }

    public func confirmComposition(_ id: UUID) async {
        #if FLAREMAIL_REAL_V2
        guard !realSend.blocksEditor else { return }
        #endif
        guard !adoptedDraftFilesActive, composition.state == .review, let review = composition.review, review.id == id,
              let source = composition.source, compositionCurrent(source) else { return }
        await compositionStep(.save(review))
    }

    // Eligibility is scoped to the current panel and edit consent. No address
    // is inferred in the client, and a capability is never permission to save.
    private var validReplyAvailability: Bool {
        guard mailboxEditsEnabled, fixtureTriageStatus != .pending,
              let source = composition.source, compositionCurrent(source),
              let selection = composition.selection else { return false }
        return composition.replyAvailability?.matches(selection) == true
    }

    public func canPrepareSingleReply(stamp: UUID) -> Bool {
        composition.state == .source && composition.stamp == stamp && validReplyAvailability
    }

    private func verifyReplyAvailability(_ selection: Composition.Selection,
                                         requiring expected: Composition.ReplyAvailability? = nil,
                                         check: () throws -> Void) async throws -> Composition.ReplyAvailability {
        guard mailboxEditsEnabled, fixtureTriageStatus != .pending else { throw PREPasswordSession.Failure.denied }
        try check()
        let request = try Composition.ReplyAvailability.request(selection)
        if expected?.historical == true {
            let result = try await session.compose(.historicalReplyAvailability(request))
            guard result.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
            return try Composition.ReplyAvailability.parse(result.body,selection:selection,historical:true)
        }
        let result = try await session.compose(.replyAvailability(request))
        if result.status == 409, expected == nil, Composition.ReplyAvailability.mayCheckHistorical(result.body) {
            try check()
            let historical = try await session.compose(.historicalReplyAvailability(request))
            guard historical.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
            return try Composition.ReplyAvailability.parse(historical.body,selection:selection,historical:true)
        }
        guard result.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
        return try Composition.ReplyAvailability.parse(result.body,selection:selection)
    }

    public func previewComposition(_ mode: Composition.Mode, quote: Bool, files: [String], stamp: UUID) async {
        guard composition.state == .source, stamp == composition.stamp,
              let source = composition.source, compositionCurrent(source),
              let selection = composition.selection, !selection.isDraft,
              files.count <= 3, Set(files).count == files.count,
              source.readerBinding == nil || mode == .reply,
              mode == .forward ? quote || !files.isEmpty : files.isEmpty,
              mode != .reply || canPrepareSingleReply(stamp:stamp) else { return }
        let chosen = files.compactMap { id in selection.attachments.first { $0.canReference && $0.id.utf8.elementsEqual(id.utf8) } }
        guard chosen.count == files.count, files.isEmpty || selection.supportsFiles else { return }
        await compositionStep(.preview(mode,quote,chosen))
    }

    public func lookupComposition() async {
        guard composition.state == .idle || composition.state == .unknown else { return }
        await compositionStep(.lookup)
    }

    private enum CompositionStep {
        case open, save(Composition.Review), preview(Composition.Mode,Bool,[Composition.File]), lookup
    }

    private func compositionStep(_ step: CompositionStep) async {
        #if FLAREMAIL_DRAFT_SIMULATION
        let simulationEpoch = simulationStore?.gate.epoch
        #endif
        guard !retired, status == .ready, !Task.isCancelled else { return }
        let grant = fixtureTriageScope, stamp = UUID(), source = composition.source, connection = generation
        let previous = composition.selection
        // Observe before the first suspension so a concurrent reservation invalidates this preview.
        var previewEpoch: UUID?
        if case .preview = step, let source, mailboxEditsEnabled, source.archive == nil,
           let ledger = try? OperationLedger<CreateProof>(origin:origin.url,owner:source.owner,root:compositionRoot),
           (try? ledger.load() == nil) == true {
            let key = creationKey(source.owner)
            let epoch = Self.creationEpochs[key,default:UUID()]
            Self.creationEpochs[key] = epoch
            previewEpoch = epoch
        }
        composition.stamp = stamp
        composition.review = nil
        composition.state = .loading
        var pending = false
        func check() throws {
            guard composition.stamp == stamp, fixtureTriageScope == grant, generation == connection, !Task.isCancelled,
                  !retired, status == .ready, source.map(compositionCurrent) ?? true else { throw CancellationError() }
        }
        func directory() async throws -> (VerifiedCollection.Directory,Set<String>) {
            try check()
            let data = try await session.organizationDirectory()
            try check()
            var verified = Organization()
            if source?.readerBinding != nil || source?.createdBinding != nil { _ = try strictWireObject(data,limit:128*1024) }
            try verified.checkDirectory(data)
            let directory = try VerifiedCollection.Directory(data)
            guard composition.owner == nil || composition.owner == directory.owner else {
                throw PREPasswordSession.Failure.invalidResponse
            }
            if let source {
                guard directory.permits(source.option,receiving:false),
                      source.target.folder != "inbox" || directory.permits(source.option,receiving:true)
                else { throw PREPasswordSession.Failure.invalidResponse }
            }
            let all = try IdentityCounts.catalog(data)
            return (directory, Set(all.filter { $0.kind == .address }.map { $0.name.lowercased() }))
        }
        func select(_ source: Composition.Source) async throws -> (Composition.Selection,Bool) {
            try check()
            let reply = try await session.compose(.selection(source.request()))
            try check()
            #if !FLAREMAIL_DRAFT_SIMULATION
            if case .open = step, source.target.entityKind == "draft",source.createdBinding == nil,
               source.readerBinding == nil,FailedDraftFileRecovery.compositionConflict(reply) {
                throw FailedRecoveryOpen.incompleteCandidate
            }
            #endif
            guard reply.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
            let (dir,_) = try await directory()
            let observed = try Composition.Selection.parse(reply.body,source:source,directory:dir,strictReply:source.target.entityKind == "draft" || source.readerBinding != nil || source.createdBinding != nil)
            guard previous.map({ source.createdBinding == nil ? $0 == observed : $0.exactDraftSnapshot(observed) }) ?? true else { throw PREPasswordSession.Failure.invalidResponse }
            let needsReplyCheck: Bool
            switch step {
            case .open: needsReplyCheck = mailboxEditsEnabled
            case .preview(let mode,_,_): needsReplyCheck = mode == .reply
            default: needsReplyCheck = false
            }
            // The existing source protocol remains unchanged for older modes.
            // Only a strict, raw-bound source can enable the new reply path.
            let strictReply = needsReplyCheck && Composition.ReplyAvailability.eligible(observed) &&
                (try? Composition.Selection.parse(reply.body,source:source,directory:dir,strictReply:true)) == observed
            return (observed,strictReply)
        }
        func finish(_ state: Composition.State) {
            composition.review = nil
            composition.state = state
        }
        do {
            let (dir,own) = try await directory()
            composition.owner = dir.owner
            let ledger = try OperationLedger<CompositionProof>(origin:origin.url,owner:dir.owner,root:compositionRoot)
            #if !FLAREMAIL_DRAFT_SIMULATION
            if case .open = step,let source,source.target.entityKind == "draft",
               let prior = try failedRecoveryStore(dir.owner).pending(),prior.draftID == source.target.id {
                // An uncertain recovery takes precedence over ordinary edit,
                // even when the server now returns a normal ready draft.
                composition.selection = nil
                failedRecovery.phase = .unknown
                failedRecovery.expired = !prior.current
                finish(.unavailable)
                return
            }
            #endif
            let proof: CompositionProof
            let route: PREPasswordSession.CompositionRoute
            if source == nil || source?.target.entityKind == "draft", let existing = try ledger.load() {
                composition.pendingID = existing.draftID
                if source?.target.id != existing.draftID { composition.selection = nil }
                pending = true
                guard Int(Date().timeIntervalSince1970) < existing.expires else { finish(.expired); return }
                guard case .lookup = step else { finish(.unknown); return }
                proof = existing
                route = .lookup(existing)
            } else {
                guard let source else { finish(.noReceipt); return }
                let (current,strictReply) = try await select(source)
                try check()
                switch step {
                case .lookup: finish(.noReceipt); return
                case .open:
                    composition.selection = current
                    // Older servers and invalid capability evidence must not
                    // hide the independently supported reply-all/forward modes.
                    if mailboxEditsEnabled, fixtureTriageStatus != .pending, strictReply {
                        let available = try? await verifyReplyAvailability(current,check:check)
                        try check()
                        guard await session.authenticated else { throw PREPasswordSession.Failure.denied }
                        try check()
                        composition.replyAvailability = available
                    }
                    finish(source.readerBinding != nil && !validReplyAvailability ? .unavailable : (current.isDraft ? .editing : .source))
                    return
                case .preview(let mode,let quote,let files):
                    if mode == .reply {
                        guard strictReply, validReplyAvailability else { throw PREPasswordSession.Failure.invalidResponse }
                        guard let expected = composition.replyAvailability,
                              try await verifyReplyAvailability(current,requiring:expected,check:check) == expected else { throw PREPasswordSession.Failure.invalidResponse }
                        try check()
                    }
                    var pins: [Composition.Pin] = []
                    for file in files {
                        try check()
                        pins.append(try await session.compositionPin(source,file:file))
                    }
                    try check()
                    let payload = try Composition.Candidate.request(current,mode:mode,quote:quote,pins:pins)
                    let historical = mode == .reply && composition.replyAvailability?.historical == true
                    let result = try await session.compose(historical ? .historicalReplyPreview(payload) : .preview(payload))
                    try check()
                    guard result.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
                    let (_,fresh) = try await directory()
                    try check()
                    guard fresh == own else { throw PREPasswordSession.Failure.invalidResponse }
                    composition.candidate = try Composition.Candidate.parse(result.body,source:current,mode:mode,
                                                                          quote:quote,pins:pins,own:fresh,historical:historical)
                    if let epoch = previewEpoch, epoch == Self.creationEpochs[creationKey(source.owner)],
                       let candidate = composition.candidate, pins.isEmpty, creation.phase == .idle {
                        let op = "\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString.lowercased())"
                        composition.sourceReview = try? .init(source:source,selection:current,draft:candidate,
                            mode:mode,quote:quote,aliases:fresh,epoch:epoch,operation:op)
                    }
                    finish(.candidate)
                    return
                case .save(let review):
                    guard current.isDraft, mailboxEditsEnabled, noPendingFiling(dir.owner),
                          filesAllowEdit(dir.owner,current.reference),
                          (0...300).contains(Int(Date().timeIntervalSince1970)-review.proof.issued),
                          try Composition.Review(current,edit:review.edit,operation:review.proof.operation).bytes == review.bytes
                    else { throw PREPasswordSession.Failure.invalidResponse }
                    try check()
                    #if FLAREMAIL_DRAFT_SIMULATION
                    try authorizeSimulationEdit(dir.owner,draft:review.proof.draftID,epoch:simulationEpoch)
                    #endif
                    try ledger.reserve(review.proof)
                    Self.draftDownloadOwners.invalidate(creationKey(dir.owner))
                    pending = true
                    composition.state = .saving
                    proof = review.proof
                    route = .save(review)
                }
            }
            let result = try await session.compose(route)
            try check()
            if result.status == 200, let receipt = proof.committedReceipt(result.body,owner:dir.owner) {
                try ledger.finish(proof)
                pending = false // the write is confirmed even if readback fails
                if case .save(let review) = step, let source, source.createdBinding != nil, let previous {
                    do {
                        let (updated,fresh) = try await reselectSavedDraft(source,previous:previous,review:review,
                            receipt:receipt,check:check,directory:directory)
                        try check()
                        composition.source = updated
                        composition.selection = fresh
                        composition.adoptedSaveCount += 1
                        composition.rejected = false
                        composition.stamp = UUID()
                        finish(.editing)
                        return
                    } catch {
                        if !retired, !(await session.authenticated) { await signOut(); return }
                        guard composition.stamp == stamp, generation == connection else { return }
                        // Receipt remains confirmed; don't speculate about a
                        // changed draft or reissue the PATCH. Use Drafts.
                    }
                }
                composition.selection = nil
                finish(.confirmed)
            } else if case .save = step, CompositionProof.rejection(result.body,status:result.status) {
                try ledger.finish(proof)
                composition.rejected = result.status == 400
                finish(composition.rejected ? .editing : .changed)
            } else {
                finish(result.status == 410 ? .expired : .unknown)
            }
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard composition.stamp == stamp else { return }
            finish(pending ? .unknown : .unavailable)
            #if !FLAREMAIL_DRAFT_SIMULATION
            if error is FailedRecoveryOpen, let source,source.target.entityKind == "draft",
               !pending,compositionCurrent(source) {
                await openFailedRecovery(window:composition.windowID,stamp:stamp)
            }
            #endif
        }
    }

    private func priorCompositionAllowsText(_ version: DraftVersion) -> Bool {
        do {
            let ledger = try OperationLedger<CompositionProof>(origin:origin.url,owner:version.ownerUserId,root:compositionRoot)
            return try ledger.load()?.draftID != version.id && filesAllowEdit(version.ownerUserId,version.id)
        } catch { return false }
    }


    public private(set) var organization = Organization()
    var organizationRoot: URL?

    // A different scene can finish an operation before this scene's
    // confirmation returns. A vacant ledger alone cannot validate that review.
    private static var filingWindows: [ObjectIdentifier:TextWindow] = [:]
    private static var organizationEpochs: [String:UUID] = [:]
    private var filingEditors = Set<UUID>()
    private var organizationEpoch: UUID?
    private var pendingOrganization: OrganizationProof?
    public var pendingOrganizationAction: Organization.Action? {
        organization.state == .unknown ? pendingOrganization?.action : nil
    }

    public func setFilingEditor(_ id: UUID, active: Bool) {
        if active { filingEditors.insert(id) } else { filingEditors.remove(id) }
    }

    public func clearOrganization() {
        organization = Organization()
        pendingOrganization = nil
        organizationEpoch = nil
    }

    private func filingWindowsHere() -> [SelfHostedInbox] {
        Self.filingWindows.values.compactMap { entry in
            guard let window = entry.model, !window.retired, window.status == .ready,
                  window.origin.url == origin.url, window.organizationRoot == organizationRoot else { return nil }
            return window
        }
    }

    private var filingWindowFree: Bool {
        #if FLAREMAIL_INTERNAL_OUTBOUND
        guard !outboundOperationPending, outboundReviewToken == nil else { return false }
        #endif
        #if FLAREMAIL_DRAFT_SIMULATION
        guard simulation.phase == .idle else { return false }
        #endif
        return filingEditors.isEmpty && creation.phase == .idle && draftFiles.phase == .idle &&
            composition.state == .idle && labelReviewID == nil && labelCreation != .pending &&
            uncertainLabelKeys.isEmpty && [.idle,.confirmed].contains(fixtureTriageStatus) &&
            ![.loading,.review,.submitting,.unknown,.expired].contains(restoreState) &&
            !textOperations.values.contains { [.pending,.unknown,.expired].contains($0.status) }
    }

    private func requireFilingReady(_ owner: String) throws {
        #if !FLAREMAIL_DRAFT_SIMULATION
        guard failedRecoveryAllowsEdit(owner,nil) else { throw PREPasswordSession.Failure.denied }
        #endif
        let root = compositionRoot ?? organizationRoot
        guard mailboxEditsEnabled, filingWindowsHere().allSatisfy(\.filingWindowFree),
              try OperationLedger<CreateProof>(origin:origin.url,owner:owner,root:root).load() == nil,
              try OperationLedger<CompositionProof>(origin:origin.url,owner:owner,root:root).load() == nil,
              try OperationLedger<FileProof>(origin:origin.url,owner:owner,root:root).load() == nil,
              try RestoreLedger(origin:origin.url,owner:owner,root:restoreRoot ?? organizationRoot).load() == nil
        else { throw PREPasswordSession.Failure.denied }
        #if FLAREMAIL_DRAFT_SIMULATION
        if let simulationStore, try simulationStore.pending() != nil { throw PREPasswordSession.Failure.denied }
        #endif
    }

    private func noPendingFiling(_ owner: String) -> Bool {
        do {
            let ledger = try OperationLedger<OrganizationProof>(origin:origin.url,owner:owner,root:organizationRoot)
            return try ledger.load()?.action.isFiling != true
        } catch { return false }
    }

    public func loadOrganization() async {
        guard organization.state != .loading, organization.state != .submitting else { return }
        await organizationStep(.open)
    }

    public func browseOrganization(_ address: IdentityCounts.Option, scope: IdentityMail.Scope,
                                   category: IdentityMail.Category = .all, label: Organization.Label? = nil,
                                   stamp: UUID) async {
        guard organization.stamp == stamp, organization.options.contains(address),
              organization.state == .catalog, scope != .unread, mailboxEditsEnabled,
              scope == .inbox || category == .all, (scope == .label) == (label != nil),
              label.map(organization.labels.contains) ?? true else { return }
        organization.address = address
        organization.scope = scope
        organization.sourceCategory = category
        organization.sourceLabel = label
        await organizationStep(.list)
    }

    public func moreOrganization(stamp: UUID) async {
        guard organization.stamp == stamp, organization.state == .list, organization.hasMore else { return }
        await organizationStep(.list)
    }

    public func toggleOrganization(_ id: String, stamp: UUID) {
        guard organization.stamp == stamp, organization.state == .list, mailboxEditsEnabled,
              let item = organization.rows.first(where: { $0.id == id }) else { return }
        if let i = organization.selected.firstIndex(of: item) { organization.selected.remove(at: i) }
        else if organization.selected.count < 8 { organization.selected.append(item) }
    }

    public func previewOrganization(stamp: UUID) async {
        guard organization.stamp == stamp, organization.state == .list, mailboxEditsEnabled,
              !organization.selected.isEmpty else { return }
        await organizationStep(.preview)
    }

    public func previewFiling(_ action: Organization.Action, category: IdentityMail.Category? = nil, stamp: UUID) async {
        guard organization.stamp == stamp, organization.state == .list, mailboxEditsEnabled,
              organization.canFile(action, category: category) else { return }
        await organizationStep(.filing(action, category))
    }

    public func reviewOrganization(_ action: Organization.Action, label: Organization.Label? = nil,
                                   name: String? = nil, stamp: UUID) {
        guard !retired, status == .ready, mailboxEditsEnabled, fixtureTriageStatus != .pending,
              organization.stamp == stamp, let owner = organization.owner,
              organization.allows(action, label: label, name: name) else { return }
        organization.review = .init(action: action, label: label, name: name, items: organization.selected, owner: owner)
        organization.state = .review
    }

    public func cancelOrganizationReview() {
        guard organization.state == .review, let review = organization.review else { return }
        organization.review = nil
        organization.stamp = UUID()
        if review.action.isFiling {
            let selection = organization.selected
            organization.selected = selection.compactMap { item in organization.rows.first { $0.id == item.id } }
            organization.state = .list
        } else {
            organization.state = review.action.catalogOnly ? .catalog : .preview
        }
    }

    public func confirmOrganization(_ id: UUID) async {
        guard organization.state == .review, let review = organization.review,
              review.id == id, mailboxEditsEnabled, review.items == organization.selected else { return }
        await organizationStep(.submit(review))
    }

    public func checkOrganizationReceipt() async {
        guard organization.state == .unknown else { return }
        await organizationStep(.lookup)
    }

    private enum OrganizationStep {
        case open, list, preview, submit(Organization.Review), lookup
        case filing(Organization.Action, IdentityMail.Category?)

        var filingRequest: (Organization.Action, IdentityMail.Category?)? {
            switch self {
            case let .filing(action, category): (action, category)
            case let .submit(review) where review.action.isFiling: (review.action, review.category)
            default: nil
            }
        }
    }

    private func organizationStep(_ step: OrganizationStep) async {
        guard !retired, status == .ready, !Task.isCancelled, fixtureTriageStatus != .pending else { return }
        var page = organization
        if case .open = step {
            page = Organization()
            page.owner = organization.owner
            pendingOrganization = nil
            organizationEpoch = nil
        }
        let stamp = UUID(), grant = fixtureTriageScope
        page.stamp = stamp
        page.state = .loading
        page.review = nil
        organization = page
        var pending = false
        func current() -> Bool {
            organization.stamp == stamp && !retired && status == .ready && fixtureTriageScope == grant &&
                !Task.isCancelled && fixtureTriageStatus != .pending
        }
        func check() throws {
            guard current() else { throw CancellationError() }
        }
        func finish(_ state: Organization.State) {
            var fresh = Organization()
            fresh.owner = page.owner
            fresh.state = state
            if state != .unknown { pendingOrganization = nil }
            organization = fresh
        }
        defer {
            if organization.stamp == stamp && !current() { clearOrganization() }
        }
        do {
            try page.checkDirectory(await session.organizationDirectory())
            try check()
            guard let owner = page.owner else { throw PREPasswordSession.Failure.invalidResponse }
            let ledger = try OperationLedger<OrganizationProof>(origin: origin.url, owner: owner, root: organizationRoot)
            let proof: OrganizationProof
            let route: PREPasswordSession.OrganizationRoute
            if let existing = try ledger.load() {
                // Only a fresh opening can adopt another window's unresolved
                // operation. A stale confirm must never report that result.
                switch step {
                case .open:
                    pendingOrganization = existing
                    finish(Int(Date().timeIntervalSince1970) < existing.expires ? .unknown : .expired)
                    return
                case .lookup:
                    guard pendingOrganization == existing else { finish(.changed); return }
                default:
                    finish(.changed)
                    return
                }
                guard Int(Date().timeIntervalSince1970) < existing.expires else { finish(.expired); return }
                pending = true
                proof = existing
                route = .lookup(existing)
            } else {
                if case .lookup = step { finish(.unavailable); return }
                let key = creationKey(owner)
                if case .open = step {
                    let epoch = Self.organizationEpochs[key, default: UUID()]
                    Self.organizationEpochs[key] = epoch
                    organizationEpoch = epoch
                }
                if case .list = step {
                    guard let address = page.address else { throw CancellationError() }
                    let label = page.sourceLabel.map { MailCollection.Label(id:$0.id, name:$0.name) }
                    let data = try await session.identityMail(for: address, scope: page.scope, category: page.sourceCategory,
                        query: "", cursor: page.cursor, label: label, subset: .all)
                    try check()
                    try page.receiveList(data)
                    page.state = .list
                    organization = page
                    return
                }
                if !page.selected.isEmpty && !mailboxEditsEnabled { throw CancellationError() }
                let read: PREPasswordSession.OrganizationRoute
                if let (action, category) = step.filingRequest {
                    guard organizationEpoch == Self.organizationEpochs[key] else { finish(.changed); return }
                    try requireFilingReady(owner)
                    read = .selection(try page.filingSelection(action, category: category))
                } else {
                    read = page.selected.isEmpty ? .catalog : .selection(try page.selectionBody())
                }
                let reply = try await session.organize(read)
                try check()
                guard reply.status == 200 else {
                    finish(reply.status == 409 ? .changed : .unavailable)
                    return
                }
                if case .open = step {
                    try page.receive(reply.body, initial: true)
                    page.state = .catalog
                    organization = page
                    return
                }
                let freshReview: Organization.Review?
                if let (action, category) = step.filingRequest {
                    freshReview = try page.receiveFiling(reply.body, action: action, category: category)
                    for window in filingWindowsHere() {
                        try await window.session.checkFilingSession()
                        try check()
                    }
                } else {
                    freshReview = nil
                    try page.receive(reply.body)
                }
                try page.checkDirectory(await session.organizationDirectory())
                try check()
                guard mailboxEditsEnabled else { throw CancellationError() }
                if let freshReview {
                    guard organizationEpoch == Self.organizationEpochs[key], try ledger.load() == nil
                    else { finish(.changed); return }
                    try requireFilingReady(owner)
                    if case .filing = step {
                        page.review = freshReview
                        page.state = .review
                        organization = page
                        return
                    }
                }
                if case .preview = step {
                    page.state = .preview
                    organization = page
                    return
                }
                guard case .submit(let review) = step, review.owner == owner, review.items == page.selected else {
                    throw CancellationError()
                }
                if let freshReview {
                    guard review.sourceScope == freshReview.sourceScope, review.sourceLabel == freshReview.sourceLabel,
                          review.sourceCategory == freshReview.sourceCategory, review.action == freshReview.action,
                          review.category == freshReview.category, review.items == freshReview.items
                    else { finish(.changed); return }
                } else {
                    page.state = review.action.catalogOnly ? .catalog : .preview
                    guard page.allows(review.action, label: review.label, name: review.name) else { throw CancellationError() }
                }
                let operation = "\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString.lowercased())"
                let command = try review.command(operation: operation)
                proof = command.1
                try check()
                #if !FLAREMAIL_DRAFT_SIMULATION
                guard review.action.catalogOnly || failedRecoveryAllowsEdit(owner,nil) else { finish(.unavailable); return }
                #endif
                guard review.items.allSatisfy({ $0.folder != "drafts" || filesAllowEdit(owner,$0.reference) })
                else { finish(.unavailable); return }
                try ledger.reserve(proof)
                if !review.action.catalogOnly { Self.draftDownloadOwners.invalidate(creationKey(owner)) }
                Self.organizationEpochs[key] = UUID()
                pendingOrganization = proof
                pending = true
                organization.state = .submitting
                route = .commit(command.0)
            }
            let response = try await session.organize(route)
            try check()
            guard pendingOrganization == proof, try ledger.load() == proof else { finish(.unavailable); return }
            if response.status == 200, proof.confirms(response.body, owner: owner) {
                try ledger.finish(proof)
                finish(.confirmed)
                // Invalidate the old reader observation before dismissing the
                // sheet. A historical receipt alone says nothing about today's flags.
                if let reader {
                    let metrics = invalidateNavigationMetrics()
                    await reader.load(folder, query: activeSearch, filter: filter)
                    await settleMailboxMetrics(reader: reader, stamp: metrics)
                }
            } else if case .submit = step, response.status == 409, OrganizationProof.conflict(response.body) {
                try ledger.finish(proof)
                finish(.changed)
            } else {
                finish(response.status == 410 ? .expired : .unknown)
            }
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard current() else { return }
            finish(pending ? .unknown : .unavailable)
        }
    }


    public enum RestoreState: Equatable {
        case idle, loading, listing, review, submitting, unknown, expired, unavailable, changed, confirmed
    }
    public struct RestoreReview {
        public let item: TrashRestoreItem
        public let token = UUID()
        fileprivate let grant: UUID
    }

    public private(set) var restoreState: RestoreState = .idle
    public private(set) var restoreRows: [TrashRestoreItem] = []
    public private(set) var restoreReview: RestoreReview?
    public var hasMoreRestore: Bool { restoreCursor != nil }
    private var restoreCursor: String?
    private var restoreCursors = Set<String>()
    private var restoreStamp = UUID()
    private var restoreOwner: String?
    var restoreRoot: URL?

    public func clearRestore() {
        restoreStamp = UUID()
        restoreState = .idle
        restoreReview = nil
        restoreRows = []
        restoreCursor = nil
        restoreCursors = []
        restoreOwner = nil
    }

    public func cancelRestoreReview() {
        guard restoreState == .review else { return }
        restoreReview = nil
        restoreState = .listing
    }

    private enum RestoreAction {
        case load, more, review(TrashRestoreItem), confirm(TrashRestoreItem), lookup
    }

    public func loadRestore(more: Bool = false) async {
        guard ![.loading, .submitting, .review].contains(restoreState),
              !more || (restoreState == .listing && hasMoreRestore) else { return }
        if !more { clearRestore() }
        await restoreAction(more ? .more : .load)
    }

    public func reviewRestore(_ row: TrashRestoreItem) async {
        guard restoreState == .listing, mailboxEditsEnabled, restoreRows.contains(row) else { return }
        await restoreAction(.review(row))
    }

    public func confirmRestore(_ token: UUID) async {
        guard restoreState == .review, let review = restoreReview, token == review.token,
              review.grant == fixtureTriageScope, mailboxEditsEnabled, fixtureTriageStatus != .pending,
              restoreRows.contains(review.item) else { return }
        restoreReview = nil
        await restoreAction(.confirm(review.item))
    }

    public func checkRestoreReceipt() async {
        guard restoreState == .unknown else { return }
        await restoreAction(.lookup)
    }

    // One scoped operation at a time. Invalidation never erases an in-flight
    // marker. A subsequent opening discovers it without resending anything.
    private func restoreAction(_ action: RestoreAction) async {
        guard !retired, status == .ready, !Task.isCancelled else { return }
        let stamp = UUID(), grant = fixtureTriageScope
        restoreStamp = stamp
        restoreState = .loading
        var unresolved = false
        func current() -> Bool {
            !retired && status == .ready && restoreStamp == stamp && fixtureTriageScope == grant && !Task.isCancelled
        }
        func check() throws {
            guard current() else { throw CancellationError() }
        }
        defer {
            if stamp == restoreStamp && !current() { clearRestore() }
        }
        do {
            let options = try await session.countIdentities()
            try check()
            guard let owner = options.first?.owner, restoreOwner == nil || restoreOwner == owner,
                  restoreRows.allSatisfy({ $0.matches(options) }) else { throw PREPasswordSession.Failure.invalidResponse }
            restoreOwner = owner
            let ledger = try RestoreLedger(origin: origin.url, owner: owner, root: restoreRoot)
            let proof: RestoreProof
            let route: PREPasswordSession.RestoreRoute
            if let existing = try ledger.load() {
                unresolved = true
                restoreRows = []
                guard Int(Date().timeIntervalSince1970) < existing.expires else { restoreState = .expired; return }
                guard case .lookup = action else { restoreState = .unknown; return }
                proof = existing
                route = .lookup(existing)
            } else {
                switch action {
                case .lookup:
                    restoreState = .unknown
                    return
                case .load, .more:
                    let reply = try await session.restoreExchange(.list(restoreCursor))
                    try check()
                    guard reply.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
                    let page = try TrashRestoreItem.page(reply.body, options)
                    let rows = restoreRows + page.items
                    guard Set(rows.map(\.key)).count == rows.count,
                          page.nextCursor.map({ !restoreCursors.contains($0) }) ?? true
                    else { throw PREPasswordSession.Failure.invalidResponse }
                    restoreRows = rows
                    restoreCursor = page.nextCursor
                    if let cursor = restoreCursor { restoreCursors.insert(cursor) }
                    restoreState = .listing
                    return
                case .review(let row), .confirm(let row):
                    let reply = try await session.restoreExchange(.detail(row))
                    try check()
                    guard reply.status == 200 else {
                        if reply.status == 409 { restoreState = .changed; return }
                        throw PREPasswordSession.Failure.invalidResponse
                    }
                    try row.checkDetail(reply.body)
                    guard row.ownerUserId == owner, row.matches(options), mailboxEditsEnabled,
                          fixtureTriageStatus != .pending else { throw CancellationError() }
                    if case .review = action {
                        restoreReview = RestoreReview(item: row, grant: grant)
                        restoreState = .review
                        return
                    }
                    let operation = "\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString.lowercased())"
                    proof = try RestoreProof(row, operation: operation)
                    guard noPendingFiling(owner) else { throw PREPasswordSession.Failure.denied }
                    #if !FLAREMAIL_DRAFT_SIMULATION
                    guard failedRecoveryAllowsEdit(owner,nil) else { throw PREPasswordSession.Failure.denied }
                    #endif
                    try ledger.reserve(proof)
                    Self.organizationEpochs[creationKey(owner)] = UUID()
                    unresolved = true
                    restoreRows = []
                    restoreState = .submitting
                    route = .commit(row, proof)
                }
            }
            let result = try await session.restoreExchange(route)
            try check()
            if result.status == 200, proof.confirms(result.body, owner: owner) {
                try ledger.finish(proof)
                restoreState = .confirmed
                // Refresh the legacy list independently of this historical
                // receipt. Do not open or mark the destination message read.
                await refreshNavigationMetrics()
            } else if case .confirm = action, result.status == 409,
                      RestoreConflict.isDefinitive(result.body) {
                try ledger.finish(proof)
                restoreState = .changed
            } else {
                restoreState = result.status == 410 ? .expired : .unknown
            }
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard current() else { return }
            restoreRows = []
            restoreState = unresolved ? .unknown : .unavailable
        }
    }

    public private(set) var trashRows: [TrashSummary] = []
    public private(set) var trashLoading = false
    public private(set) var trashFailure = false
    public var hasMoreTrash: Bool { trashCursor != nil }
    private var trashCursor: String?
    private var trashCursors: Set<String> = []
    private var trashStamp = UUID()

    public func clearTrash() {
        clearRestore()
        trashStamp = UUID()
        trashRows = []
        trashLoading = false
        trashFailure = false
        trashCursors = []
        trashCursor = nil
    }

    public func loadTrash(more: Bool = false) async {
        guard !retired, status == .ready, !trashLoading, !Task.isCancelled, !more || hasMoreTrash else { return }
        if !more { clearTrash() }
        let stamp = UUID()
        trashStamp = stamp
        trashLoading = true
        trashFailure = false
        defer { if stamp == trashStamp { trashLoading = false } }
        do {
            let page = try await session.trashPage(cursor: trashCursor)
            guard !retired, stamp == trashStamp, !Task.isCancelled else { return }
            let rows = trashRows + page.items
            guard Set(rows.map(\.id)).count == rows.count,
                  page.nextCursor.map({ !trashCursors.contains($0) }) ?? true
            else { throw PREPasswordSession.Failure.invalidResponse }
            trashRows = rows
            trashCursor = page.nextCursor
            if let trashCursor { trashCursors.insert(trashCursor) }
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard !retired, stamp == trashStamp, !Task.isCancelled else { return }
            trashFailure = true
        }
    }

    /// A search opening has no full snapshot, recipients, editable stage or write receipt.
    public struct DraftSearchHit: Identifiable, Sendable {
        public let id = UUID()
        public let row: ActiveDraft
    }

    public private(set) var draftHit: DraftSearchHit?
    public private(set) var draftHitText: String?
    private var failedDraftHits = Set<UUID>()

    public func selectDraftHit(_ row: ActiveDraft) {
        guard !retired, status == .ready, !serverDraftLoading, !draftSearch.query.isEmpty,
              selectedServerDraft == nil, draftHit == nil, row.searchRow != nil, serverDrafts.contains(row)
        else { return }
        draftHit = DraftSearchHit(row: row)
    }

    private func draftHitScope(_ hit: DraftSearchHit) -> ActiveSearchScope? {
        guard !retired, status == .ready, !Task.isCancelled, draftHit?.id == hit.id,
              selectedServerDraft == nil, !serverDraftFailure, serverDrafts.contains(hit.row)
        else { return nil }
        return ActiveSearchScope(draft: hit.row, owner: draftOwner, search: draftSearch)
    }

    public func canVerifyDraftHit(_ hit: DraftSearchHit) -> Bool {
        guard let nonce = hit.row.searchRow?.nonce, !failedDraftHits.contains(nonce),
              !serverDraftLoading, draftHitText == nil else { return false }
        return draftHitScope(hit) != nil
    }

    public func verifyDraftHit(_ hit: DraftSearchHit) async {
        guard canVerifyDraftHit(hit), let scope = draftHitScope(hit), let nonce = hit.row.searchRow?.nonce,
              failedDraftHits.insert(nonce).inserted else { return }
        let stamp = UUID()
        draftReadStamp = stamp
        serverDraftLoading = true
        defer { if stamp == draftReadStamp { serverDraftLoading = false } }
        let selection = try? await session.selectActiveSearch(scope) {
            self.draftReadStamp == stamp && self.draftHitScope(hit) != nil
        }
        guard await session.authenticated else { await signOut(); return }
        guard stamp == draftReadStamp, draftHitScope(hit) != nil, let selection else { return }
        let text = try? await session.readActiveSearch(selection)
        guard await session.authenticated else { await signOut(); return }
        guard stamp == draftReadStamp, draftHitScope(hit) != nil, let text else { return }
        draftHitText = text
        failedDraftHits.remove(nonce)
    }

    public private(set) var draftSearch = ActiveDraft.Search()
    public private(set) var serverDrafts: [ActiveDraft] = []
    public enum DraftComparison: Sendable { case opened, unchanged, available, newer }
    public private(set) var draftComparison: DraftComparison = .opened
    private var draftOwner: String?
    private var observedDraftReceipt = false
    private var openedDraft: ActiveDraft.Snapshot?
    private var newerDraft: ActiveDraft.Snapshot?
    private var visibleDraft: ActiveDraft.Snapshot? { draftComparison == .newer ? newerDraft : openedDraft }
    public var selectedServerDraft: ActiveDraft? { visibleDraft?.row }
    public var serverDraftText: String? { visibleDraft?.text }
    public var serverDraftRecipients: DraftRecipients? { visibleDraft?.recipients }
    public var localDraftStage: LocalDraftStage? {
        guard !retired, status == .ready, !serverDraftLoading, draftCheckToken != nil,
              draftComparison != .available, let visibleDraft,
              visibleDraft.version?.ownerUserId == draftOwner else { return nil }
        return visibleDraft.localStage
    }
    public var draftCheckToken: UUID? {
        guard !draftSearch.applied, let openedDraft, openedDraft.version != nil else { return nil }
        return openedDraft.token
    }
    public private(set) var serverDraftLoading = false
    public private(set) var serverDraftFailure = false
    public var hasMoreDrafts: Bool { draftCursor != nil }
    private var draftCursor: String?
    private var draftCursors: Set<String> = []
    private var draftReadStamp = UUID()
    private var draftChangeStamp = UUID()

    private var textReviewStamp = UUID()
    private struct TextRecord {
        let proof: DraftTextProof
        let opening: UUID?
        var status: DraftTextStatus
    }
    private var textOperations: [String: TextRecord] = [:]

    public var textSaveStatus: DraftTextStatus {
        guard let version = localDraftStage?.version, let record = textOperations[version.id],
              version.ownerUserId == record.proof.version.ownerUserId else { return .idle }
        switch record.status {
        case .conflict, .committed:
            if localDraftStage?.id == record.opening { return record.status }
            return version.updatedAt > record.proof.version.updatedAt ? .idle : record.status
        default: return record.status
        }
    }

    public func cancelTextReview() { textReviewStamp = UUID() }

    private var canReviewText: Bool {
        mailboxEditsEnabled && !retired && status == .ready && !Task.isCancelled &&
            fixtureTriageStatus != .pending && textSaveStatus == .idle
    }

    public func prepareTextSave(_ preview: LocalDraftStage.Preview) async -> DraftTextReview? {
        guard canReviewText, let source = localDraftStage, source.id == preview.openingID else { return nil }
        cancelTextReview()
        let stamp = textReviewStamp
        let read = draftReadStamp
        do {
            let data = try await session.readDraftTextVersion(source.version.id)
            guard canReviewText, stamp == textReviewStamp, read == draftReadStamp,
                  source.id == localDraftStage?.id else { return nil }
            let review = try DraftTextReview(source: source, preview: preview, data: data)
            textReviewStamp = review.id
            return review
        } catch {
            if !(await session.authenticated) { await signOut() }
            return nil
        }
    }

    public func confirmTextSave(_ review: DraftTextReview) async {
        guard canReviewText, textReviewStamp == review.id, let source = localDraftStage,
              review.opening == source.id, review.version == source.version, priorCompositionAllowsText(source.version) else { return }
        cancelTextReview()
        guard let (bytes, proof) = try? review.freeze() else { return }
        await performTextOperation(proof, submission: bytes)
    }

    public func lookupTextSave() async {
        guard !retired, status == .ready, !Task.isCancelled, textSaveStatus == .unknown,
              let version = localDraftStage?.version, let record = textOperations[version.id] else { return }
        await performTextOperation(record.proof, submission: nil)
    }

    private func performTextOperation(_ proof: DraftTextProof, submission: Data?) async {
        let id = proof.version.id
        let scope = fixtureTriageScope
        let read = draftReadStamp
        if submission != nil {
            guard noPendingFiling(proof.version.ownerUserId), filesAllowEdit(proof.version.ownerUserId,id) else { return }
            // Observe every open editor without imposing a new exclusion
            // between otherwise independent legacy text sessions.
            Self.pruneTextWindows()
            Self.textWindows[ObjectIdentifier(self)] = TextWindow(model:self)
            Self.draftDownloadOwners.invalidate(creationKey(proof.version.ownerUserId))
        }
        // Record before the first suspension. Dismissal cannot unlock another PATCH.
        textOperations[id] = TextRecord(proof: proof, opening: localDraftStage?.id, status: .pending)
        let result = try? await session.draftTextOperation(proof, submission: submission)
        guard await session.authenticated else { await signOut(); return }
        guard !retired, textOperations[id]?.proof.operation == proof.operation else { return }
        let current = !Task.isCancelled && scope == fixtureTriageScope && read == draftReadStamp
        textOperations[id]?.status = current ? (result ?? .unknown) : .unknown
        Self.pruneTextWindows()
    }

    /// Explicit read only. Do not reuse a preview result as consent to write.
    public func checkDraftChanges(_ preview: LocalDraftStage.Preview) async -> LocalDraftStage.Check? {
        guard !Task.isCancelled, let source = localDraftStage, source.id == preview.openingID,
              let original = visibleDraft, let owner = draftOwner else { return nil }
        let scope = fixtureTriageScope
        let read = draftReadStamp
        let stamp = UUID()
        draftChangeStamp = stamp
        func current() -> Bool {
            !Task.isCancelled && draftChangeStamp == stamp && fixtureTriageScope == scope &&
                draftReadStamp == read && localDraftStage?.id == source.id
        }
        do {
            let data = try await session.readServerDrafts(.active(id: original.row.id))
            guard current() else { return nil }
            let fresh = try original.row.snapshot(data, owner: owner, requireStar: false, comparing: original)
            guard let stage = fresh.localStage else { return .unverified }
            guard fresh.version == original.version else { return preview.changes(from: stage) }
            guard preview.hasSender else { return .noSender }
            let matches = try await session.matchesDraftSender(preview, source: source, fresh: stage)
            guard current() else { return nil }
            return matches ? .match : .senderMismatch
        } catch {
            if !(await session.authenticated) { await signOut(); return nil }
            return current() ? .unverified : nil
        }
    }

    public func clearServerDrafts() {
        draftSearch = ActiveDraft.Search()
        resetDraftPage()
    }

    private func resetDraftPage() {
        draftReadStamp = UUID()
        serverDraftLoading = false
        serverDraftFailure = false
        serverDrafts = []
        failedDraftHits.removeAll()
        draftCursors = []
        draftCursor = nil
        closeServerDraft()
    }

    public func closeServerDraft() {
        cancelTextReview()
        draftReadStamp = UUID()
        serverDraftLoading = false
        openedDraft = nil
        draftHit = nil
        draftHitText = nil
        newerDraft = nil
        draftComparison = .opened
    }

    public func switchDraftVersion(token: UUID) {
        guard !retired, status == .ready, !serverDraftLoading, token == draftCheckToken, newerDraft != nil else { return }
        cancelTextReview()
        draftChangeStamp = UUID()
        draftComparison = draftComparison == .newer ? .available : .newer
    }

    public func checkDraftVersion(token: UUID) async {
        guard status == .ready, !retired, !Task.isCancelled, !serverDraftLoading, token == draftCheckToken,
              let openedDraft, newerDraft == nil, serverDrafts.contains(openedDraft.row) else { return }
        await readDraftSnapshot(openedDraft.row, comparing: openedDraft)
    }

    public func searchServerDrafts(_ criteria: MailboxSearchForm, starredOnly: Bool) async {
        guard let search = ActiveDraft.Search(criteria, starredOnly: starredOnly) else { return }
        await applyDraftSearch(search)
    }

    public func resetServerDraftSearch() async {
        await applyDraftSearch(ActiveDraft.Search())
    }

    private func applyDraftSearch(_ search: ActiveDraft.Search) async {
        guard !Task.isCancelled, status == .ready, !retired, !serverDraftLoading,
              selectedServerDraft == nil, draftHit == nil else { return }
        draftSearch = search
        await loadServerDrafts()
    }

    public func loadServerDrafts(more: Bool = false) async {
        guard !Task.isCancelled, status == .ready, !retired, !serverDraftLoading,
              selectedServerDraft == nil, draftHit == nil, !more || hasMoreDrafts else { return }
        if !more { resetDraftPage() }
        await readDraftSnapshot(nil)
    }

    public func openServerDraft(id: String) async {
        guard status == .ready, !retired, !Task.isCancelled, !serverDraftLoading, selectedServerDraft == nil,
              draftHit == nil, draftSearch.query.isEmpty,
              let row = serverDrafts.first(where: { $0.id == id }), row.searchRow == nil else { return }
        await readDraftSnapshot(row)
    }

    private func readDraftSnapshot(_ row: ActiveDraft?, comparing: ActiveDraft.Snapshot? = nil) async {
        guard draftHit == nil, row == nil || (draftSearch.query.isEmpty && row?.searchRow == nil) else { return }
        cancelTextReview()
        serverDraftLoading = true
        serverDraftFailure = false
        let stamp = UUID()
        draftReadStamp = stamp
        defer { if draftReadStamp == stamp { serverDraftLoading = false } }
        do {
            let request = row.map { PREPasswordSession.DraftRead.active(id: $0.id) }
                ?? .list(cursor: draftCursor, search: draftSearch)
            let bytes = try await session.readServerDrafts(request)
            guard !retired, stamp == draftReadStamp, !Task.isCancelled else { return }
            if let row {
                let detail = try row.snapshot(bytes, owner: draftOwner, requireStar: draftSearch.starredOnly,
                                              comparing: comparing)
                guard !observedDraftReceipt || detail.version != nil else { throw PREPasswordSession.Failure.invalidResponse }
                if detail.version != nil { observedDraftReceipt = true }
                if let comparing {
                    guard draftCheckToken == comparing.token else { return }
                    if detail.version == comparing.version {
                        draftComparison = .unchanged
                    } else {
                        newerDraft = detail
                        draftComparison = .available
                    }
                } else {
                    openedDraft = detail
                }
            } else {
                let (page, owner) = try ActiveDraft.page(bytes, search: draftSearch)
                guard page.messages.isEmpty || (draftOwner == nil && serverDrafts.isEmpty) || draftOwner == owner
                else { throw PREPasswordSession.Failure.invalidResponse }
                let combined = serverDrafts + page.messages
                guard Set(combined.map(\.id)).count == combined.count,
                      page.nextCursor.map({ !draftCursors.contains($0) }) ?? true
                else { throw PREPasswordSession.Failure.invalidResponse }
                if let owner { draftOwner = owner }
                serverDrafts = combined
                draftCursor = page.nextCursor
                if let draftCursor { draftCursors.insert(draftCursor) }
            }
        } catch {
            if !(await session.authenticated) { await signOut(); return }
            guard !retired, stamp == draftReadStamp, !Task.isCancelled else { return }
            if comparing != nil { resetDraftPage() }
            serverDraftFailure = true
        }
    }

    public enum DraftEditorOutcome: Sendable {
        case saved, conflict, rejected, uncertain, retired
    }

    public func beginPlainTextDraft() async throws -> UUID {
        guard status == .ready, mailboxEditsEnabled, !retired else { throw CancellationError() }
        let stamp = generation
        let editor = try await session.beginInternalDraftEditor()
        guard stamp == generation, mailboxEditsEnabled, !retired else {
            await session.closeInternalDraftEditor(editor)
            throw CancellationError()
        }
        return editor
    }

    public func savePlainTextDraft(editor: UUID, subject: String, body: String) async -> DraftEditorOutcome {
        guard status == .ready, mailboxEditsEnabled, !retired else { return .retired }
        let stamp = generation
        do {
            _ = try await session.saveDraftExplicitly(subject: subject, body: body, editor: editor)
            return stamp == generation && !retired ? .saved : .retired
        } catch PREPasswordSession.DraftSaveFailure.conflict { return .conflict }
        catch PREPasswordSession.DraftSaveFailure.invalidFields { return .rejected }
        catch PREPasswordSession.DraftSaveFailure.unauthorized {
            if await !session.authenticated { await signOut() }
            return .retired
        } catch PREPasswordSession.DraftSaveFailure.retired { return .retired }
        catch { return .uncertain }
    }

    public func reloadPlainTextDraft(editor: UUID) async throws -> (String, String) {
        guard status == .ready, mailboxEditsEnabled, !retired else { throw CancellationError() }
        let stamp = generation
        let saved = try await session.reloadDraftExplicitly(editor: editor)
        guard stamp == generation, mailboxEditsEnabled, !retired else { throw CancellationError() }
        return (saved.subject, saved.body)
    }

    public func closePlainTextDraft(editor: UUID) async { await session.closeInternalDraftEditor(editor) }



#if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private var outboundOperationPending = false
    private var outboundReviewToken: UUID?

    public func senderChoices() async throws -> [InternalOutboundSender] {
        guard mailboxEditsEnabled, status == .ready, !retired else { throw CancellationError() }
        let stamp = generation
        let senders: [InternalOutboundSender]
        do { senders = try await session.internalSenders() }
        catch { if await !session.authenticated { await signOut() }; throw error }
        guard stamp == generation, mailboxEditsEnabled, !retired else { throw CancellationError() }
        return senders
    }

    public func replyPlan(rowID: String, query: String, filter expectedFilter: ReadOnlyClient.MailboxFilter,
                          pageToken: UUID) async throws -> InternalOutboundReply {
        guard showsFixtureTriage, let reader, activeSearch == query, filter == expectedFilter,
              reader.fixtureTriagePageToken == pageToken,
              let row = reader.page?.messages.first(where: { $0.id == rowID && $0.source == .inbound })
        else { throw CancellationError() }
        let stamp = generation
        let plan: InternalOutboundReply
        do { plan = try await reader.replyPlan(for: row) }
        catch { if await !session.authenticated { await signOut() }; throw error }
        guard stamp == generation, showsFixtureTriage, self.reader === reader,
              activeSearch == query, filter == expectedFilter, reader.fixtureTriagePageToken == pageToken
        else { throw CancellationError() }
        return plan
    }

    public func prepareOutboundReview(sender: InternalOutboundSender, to: String, cc: String = "", bcc: String = "",
                                      subject: String, body: String,
                                      reply: InternalOutboundReply?) async throws -> InternalOutboundReview {
        guard mailboxEditsEnabled, status == .ready, !retired else { throw CancellationError() }
        let stamp = generation
        let scope = fixtureTriageScope
        let prepared: InternalOutboundReview
        do {
            prepared = try await session.prepareInternalSend(sender: sender, to: to, cc: cc, bcc: bcc,
                                                             subject: subject, body: body, reply: reply)
        }
        catch { if await !session.authenticated { await signOut() }; throw error }
        guard stamp == generation, scope == fixtureTriageScope, mailboxEditsEnabled, !retired, !Task.isCancelled else {
            await session.abandonInternalSend(prepared)
            throw CancellationError()
        }
        outboundReviewToken = prepared.token
        return prepared
    }

    public func abandonOutboundReview(_ review: InternalOutboundReview) async {
        if outboundReviewToken == review.token { outboundReviewToken = nil }
        await session.abandonInternalSend(review)
    }

    public func submitOutboundReview(_ review: InternalOutboundReview) async -> InternalOutboundOutcome {
        guard mailboxEditsEnabled, status == .ready, !retired else { return .retired }
        guard !outboundOperationPending, outboundReviewToken == review.token else { return .rejected }
        outboundReviewToken = nil
        outboundOperationPending = true
        defer { outboundOperationPending = false }
        let stamp = generation
        let result = await session.confirmInternalSend(review)
        if await !session.authenticated { await signOut() }
        return stamp == generation && !retired ? result : .retired
    }
    #endif
    #endif

    public func triageFixture(
        _ action: ReadOnlyClient.TriageAction, rowID: String,
        query: String, filter expectedFilter: ReadOnlyClient.MailboxFilter, pageToken: UUID
    ) async {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        guard !automaticReadNeedsRefresh(rowID: rowID) else { return }
        #endif
        guard action != .unarchive, showsFixtureTriage, fixtureTriageStatus != .pending, let reader,
              activeSearch == query, filter == expectedFilter,
              reader.fixtureTriagePageToken == pageToken, case .ready = reader.state,
              let page = reader.page, page.folder == .inbox,
              let row = page.messages.first(where: { $0.id == rowID && $0.source == .inbound })
        else { return }
        let scope = fixtureTriageScope
        fixtureTriageStatus = .pending
        invalidateNavigationMetrics()
        do {
            try await reader.triageFixture(action, row: row)
            guard !retired, self.reader === reader, fixtureTriageScope == scope,
                  showsFixtureTriage, activeSearch == query, filter == expectedFilter,
                  reader.fixtureTriagePageToken == pageToken else {
                if !retired { fixtureTriageStatus = .idle; await refreshNavigationMetrics() }
                return
            }
            await reader.load(.inbox, query: query, filter: expectedFilter)
            guard !retired, self.reader === reader, fixtureTriageScope == scope, folder == .inbox,
                  activeSearch == query, filter == expectedFilter else {
                if !retired { fixtureTriageStatus = .idle; await refreshNavigationMetrics() }
                return
            }
            if case .signedOut = reader.state { await signOut(); return }
            if case .ready = reader.state { fixtureTriageStatus = .confirmed; await refreshNavigationMetrics() }
            else { fixtureTriageStatus = .unconfirmed }
        } catch {
            invalidateNavigationMetrics()
            if !retired {
                if await !session.authenticated { await signOut(); return }
                fixtureTriageStatus = fixtureTriageScope == scope ? .unconfirmed : .idle
            }
        }
    }
    #endif

    public func signOut() async {
        guard !retired else { return }
        retired = true
        #if FLAREMAIL_DRAFT_SIMULATION
        simulation = DraftSimulation()
        simulationStore = nil
        #endif
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        closeBinaryExport()
        #endif
        invalidateNavigationMetrics()
        #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
        fixtureTriageStatus = .idle
        archiveRestoreRefreshRequired.removeAll()
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        sentBodyObservation = nil
        discardSentDownload()
        sentSearchLoad = nil
        failedSearchReads.removeAll()
        inboundSearchRequest = nil
        inboundSearchLoad = nil
        failedInboundReads.removeAll()
        clearAIOverview()
        clearMCPAudit()
        clearRoutingStatus()
        textOperations.removeAll()
        clearIdentityCounts()
        clearCollection()
        clearNotices()
        clearProtection()
        unresolvedIssues.removeAll()
        uncertainLabelKeys.removeAll()
        labelCreation = .idle
        clearTrash()
        clearOrganization()
        closeDraftFiles(draftFiles.id)
        closeComposition()
        closeCreation()
        clearServerDrafts()
        draftOwner = nil
        observedDraftReceipt = false
        mailboxEditsEnabled = false
        labelRefreshRequired.removeAll()
        #endif
        #endif
        generation = UUID()
        let oldReader = reader
        reader = nil
        activeSearch = ""
        filter = .all
        status = .disconnected
        await oldReader?.signOut()
        do { try await session.signOut() }
        catch { status = .localLogoutRemoteUnconfirmed }
    }
}

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
extension SelfHostedInbox {
    public struct LabelReview: Identifiable, Sendable {
        public let id = UUID()
        fileprivate let scope, token: UUID
        fileprivate let folder: ReadOnlyClient.Mailbox
        fileprivate let query: String
        fileprivate let filter: ReadOnlyClient.MailboxFilter
        fileprivate let row: ReadOnlyClient.Summary
        fileprivate let linked: [MailCollection.Label]
    }

    public struct LabelChoice: Identifiable, Sendable {
        public var id: String { label.id }
        public let label: MailCollection.Label
        public let adding: Bool
        fileprivate let reviewID: UUID
        let expected: [MailCollection.Label]
    }

    public func labelNeedsRefresh(rowID: String) -> Bool {
        guard let reader, let load = labelRefreshRequired[rowID] else { return false }
        return reader.latestMailboxLoadID == load
    }

    public func prepareLabelReview(rowID: String, pageToken: UUID) -> LabelReview? {
        guard showsFixtureTriage || showsArchiveRestore, status == .ready, fixtureTriageStatus != .pending,
              !labelNeedsRefresh(rowID: rowID), !automaticReadNeedsRefresh(rowID: rowID),
              !archiveRestoreNeedsRefresh(rowID: rowID), let reader, case .ready = reader.state,
              reader.fixtureTriagePageToken == pageToken, reader.page?.folder == folder,
              let row = reader.page?.messages.first(where: { $0.id == rowID }),
              let linked = row.editableLabels else { return nil }
        return LabelReview(scope: fixtureTriageScope, token: pageToken, folder: folder, query: activeSearch,
                           filter: filter, row: row, linked: linked)
    }

    private func currentLabelScope(_ review: LabelReview) -> Bool {
        !retired && status == .ready && mailboxEditsEnabled && fixtureTriageScope == review.scope &&
        folder == review.folder && activeSearch == review.query && filter == review.filter
    }

    public func labelChoices(_ review: LabelReview) async -> [LabelChoice]? {
        guard currentLabelScope(review), !Task.isCancelled,
              prepareLabelReview(rowID: review.row.id, pageToken: review.token) != nil else { return nil }
        do {
            var catalog = MailCollection()
            catalog.section = .labels
            try catalog.receive(await session.readCollection(.labels, label: nil, cursor: nil))
            guard !Task.isCancelled, currentLabelScope(review),
                  prepareLabelReview(rowID: review.row.id, pageToken: review.token) != nil,
                  MailCollection.Label.validSet(catalog.labels), review.linked.allSatisfy(catalog.labels.contains)
            else { return nil }
            return catalog.labels.map { label in
                let adding = !review.linked.contains(label)
                return LabelChoice(label: label, adding: adding, reviewID: review.id,
                                   expected: adding ? review.linked + [label] : review.linked.filter { $0 != label })
            }
        } catch {
            if await !session.authenticated { await signOut() }
            return nil
        }
    }

    public func changeLabel(_ choice: LabelChoice, in review: LabelReview) async {
        let rowID = review.row.id
        guard choice.reviewID == review.id, currentLabelScope(review), !Task.isCancelled, let reader,
              prepareLabelReview(rowID: rowID, pageToken: review.token) != nil else { return }
        fixtureTriageStatus = .pending
        defer { if fixtureTriageStatus == .pending { fixtureTriageStatus = .idle } }
        do {
            try await session.changeInboundLabel(choice, rowID: rowID, origin: origin.url)
            guard currentLabelScope(review), reader.fixtureTriagePageToken == review.token else {
                if !retired { labelRefreshRequired[rowID] = reader.latestMailboxLoadID }
                return
            }
            // The Web receipt contains no message ID. Require the independent
            // mailbox observation before reporting a confirmed change.
            let oldLoad = reader.latestMailboxLoadID
            await reader.load(review.folder, query: review.query, filter: review.filter)
            if case .signedOut = reader.state { await signOut(); return }
            guard currentLabelScope(review) else { return }
            guard !Task.isCancelled, case .ready = reader.state,
                  reader.latestMailboxLoadID != oldLoad, reader.page?.folder == review.folder,
                  let row = reader.page?.messages.first(where: { $0.id == rowID }),
                  row.archivedAt == review.row.archivedAt, let labels = row.editableLabels,
                  MailCollection.Label.matches(labels, expected: choice.expected)
            else { throw PREPasswordSession.Failure.invalidResponse }
            labelRefreshRequired[rowID] = nil
            fixtureTriageStatus = .confirmed
        } catch {
            if await !session.authenticated { await signOut(); return }
            guard !retired, self.reader === reader else { return }
            labelRefreshRequired[rowID] = reader.latestMailboxLoadID
            if currentLabelScope(review) { fixtureTriageStatus = .unconfirmed }
        }
    }
}
#endif

#if FLAREMAIL_DRAFT_SIMULATION
extension SelfHostedInbox {
    public static func localSimulation(origin: String, certificate: Data) throws -> SelfHostedInbox {
        let local = try SelfHostedOrigin(origin)
        guard local.url.absoluteString == origin, SimulationTrust.permits(local.url) else {
            throw PREPasswordSession.Failure.invalidOrigin
        }
        return SelfHostedInbox(origin:local,session:try .simulation(origin:local.url,leaf:certificate))
    }

    public func bindSimulation() async throws {
        guard status == .ready, !retired, simulationStore == nil, SimulationTrust.permits(origin.url)
        else { throw PREPasswordSession.Failure.denied }
        let stamp = generation
        let directory = try VerifiedCollection.Directory(await session.organizationDirectory())
        guard !Task.isCancelled, generation == stamp, !retired, simulationStore == nil else { throw CancellationError() }
        simulationStore = SimulationStore(origin:origin.url,owner:directory.owner,root:compositionRoot)
    }

    public var simulationLocked: Bool {
        guard let store = simulationStore else { return true }
        _ = store.gate.epoch
        do { return try store.pending() != nil }
        catch { return true }
    }

    private func authorizeSimulationEdit(_ owner: String, draft: String?, epoch: UUID?) throws {
        guard let store = simulationStore, store.owner == owner, store.gate.epoch == epoch,
              simulation.source == nil else { throw PREPasswordSession.Failure.denied }
        try store.requireFree(draft)
        store.gate.epoch = UUID()
    }

    public func addSimulationFixture(window: UUID) {
        guard !simulationLocked else { return }
        prepareFileReview(.add("example.txt","text/plain",Data("Local fixture".utf8)),window:window)
    }

    public func closeSimulation(_ id: UUID) {
        guard simulation.id == id else { return }
        if simulation.source != nil { closeComposition() }
        simulation = DraftSimulation()
    }

    public func openSimulation(_ row: IdentityMail.Row, window: UUID) async {
        guard window == simulation.id, simulation.phase == .idle, let store = simulationStore,
              row.isDraft, let source = row.compositionSource, source.owner == store.owner,
              composition.state == .idle, compositionCurrent(source), mailboxEditsEnabled,
              !simulationLocked else { return }
        simulation.phase = .loading
        simulation.source = source
        simulation.epoch = store.gate.epoch
        await openComposition(row)
        guard window == simulation.id else { return }
        do {
            try checkSimulation(window,source,store)
            simulation.phase = .input
        } catch { simulation.phase = .blocked }
    }

    public var currentSimulationReview: SimulationReview? {
        guard simulation.phase == .review, let source = simulation.source,
              let store = simulationStore, store.gate.epoch == simulation.epoch,
              compositionCurrent(source), mailboxEditsEnabled else { return nil }
        return simulation.frozen
    }

    private func checkSimulation(_ id: UUID, _ source: Composition.Source, _ store: SimulationStore) throws {
        guard !Task.isCancelled, simulation.id == id, simulation.epoch == store.gate.epoch,
              simulationStore?.key == store.key, store.owner == source.owner, compositionCurrent(source),
              composition.source?.token == source.token, composition.state == .editing,
              composition.selection?.target == source.target, mailboxEditsEnabled,
              creation.phase == .idle, draftFiles.phase == .idle,
              !liveTextOperation(store.key,id:source.target.id),
              try OperationLedger<CreateProof>(origin:origin.url,owner:store.owner,root:compositionRoot).load() == nil,
              try OperationLedger<CompositionProof>(origin:origin.url,owner:store.owner,root:compositionRoot).load() == nil,
              try fileLedger(store.owner).load() == nil,
              try OperationLedger<OrganizationProof>(origin:origin.url,owner:store.owner,root:organizationRoot).load() == nil
        else { throw PREPasswordSession.Failure.denied }
        try store.requireFree(source.target.id)
        if let deadline = simulation.deadline, .now >= deadline { throw CancellationError() }
    }

    public func previewSimulation(_ id: UUID, confirmedBcc: [Composition.Person]) async {
        guard id == simulation.id, simulation.phase == .input, let source = simulation.source,
              let saved = composition.selection, let store = simulationStore else { return }
        simulation.phase = .loading
        do {
            try checkSimulation(id,source,store)
            let command = try SimulationCommand(selection:saved,bcc:confirmedBcc)
            let frozen = try await verifySimulation(id,source,store,command)
            try checkSimulation(id,source,store)
            simulation.command = command
            simulation.frozen = frozen
            simulation.deadline = .now.advanced(by:.seconds(300))
            simulation.phase = .review
        } catch { await simulationFailure(id) }
    }

    private func verifySimulation(_ id: UUID, _ source: Composition.Source, _ store: SimulationStore,
                                  _ command: SimulationCommand) async throws -> SimulationReview {
        let result = try await session.compose(.selection(source.request()))
        try checkSimulation(id,source,store)
        let directory = try VerifiedCollection.Directory(await session.organizationDirectory())
        try checkSimulation(id,source,store)
        guard result.status == 200, directory.owner == store.owner,
              try Composition.Selection.parse(result.body,source:source,directory:directory) == composition.selection
        else { throw PREPasswordSession.Failure.invalidResponse }
        let response = try await session.compose(.simulationPreview(command))
        try checkSimulation(id,source,store)
        guard response.status == 200 else { throw PREPasswordSession.Failure.invalidResponse }
        return try command.review(response.body)
    }

    public func confirmSimulation(_ reviewID: UUID) async {
        guard let frozen = currentSimulationReview, frozen.id == reviewID,
              let store = simulationStore, let source = simulation.source,
              let command = simulation.command else { return }
        let id = simulation.id
        simulation.phase = .claiming
        simulation.command = nil
        simulation.frozen = nil
        do {
            try checkSimulation(id,source,store)
            let fresh = try await verifySimulation(id,source,store,command)
            try checkSimulation(id,source,store)
            guard frozen.proof == fresh.proof, frozen.bytes == fresh.bytes
            else { throw PREPasswordSession.Failure.invalidResponse }
            try store.reserve(frozen.proof)
            try simulation.bind(frozen.proof)
            let response = try await session.compose(.simulationConfirm(frozen))
            guard simulation.id == id, !Task.isCancelled, compositionCurrent(source),
                  mailboxEditsEnabled, simulationStore?.key == store.key else { return }
            let result = try store.reconcile(frozen.proof,reply:response)
            simulation.outcome = result
            simulation.phase = result == .unknown ? .unknown : .finished
        } catch { await simulationFailure(id) }
    }

    /// Freeze the recovery target at the gesture, before presenting a sheet.
    public func selectSimulationReceipt() {
        guard simulation.phase == .idle, status == .ready, !retired, let store = simulationStore else { return }
        do {
            guard let proof = try store.pending() else { throw PREPasswordSession.Failure.denied }
            try simulation.bind(proof)
            simulation.phase = .unknown
        } catch { simulation.phase = .blocked }
    }

    /// May run with editing disabled. Only the saved binding can be queried.
    public func lookupSimulation(_ id: UUID) async {
        guard id == simulation.id, simulation.phase == .unknown,
              status == .ready, !retired, let store = simulationStore else { return }
        simulation.phase = .loading
        do {
            guard let proof = simulation.reservation, simulation.ownsPending(store)
            else { throw PREPasswordSession.Failure.invalidResponse }
            let response = try await session.compose(.simulationLookup(proof))
            guard id == simulation.id, !Task.isCancelled, !retired, simulationStore?.key == store.key else { return }
            let result = try store.reconcile(proof,reply:response)
            simulation.outcome = result
            simulation.phase = result == .unknown ? .unknown : .finished
        } catch { await simulationFailure(id) }
    }

    private func simulationFailure(_ id: UUID) async {
        if !(await session.authenticated) { await signOut(); return }
        guard simulation.id == id else { return }
        simulation.command = nil
        simulation.frozen = nil
        if let store = simulationStore, simulation.ownsPending(store) { simulation.phase = .unknown }
        else { simulation.phase = .blocked }
    }
}
#endif

#if FLAREMAIL_REAL_V2 && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
extension SelfHostedInbox {
    // Durable send pins never authorize another mutation of the same draft.
    // Unrelated saved drafts remain usable even with an ambiguous send.
    func noPendingRealSendForDraft(_ owner: String, _ id: String) -> Bool {
        do {
            let store = try RealSendStore(origin:origin,owner:owner,root:compositionRoot)
            return try store.pending()?.draftID != id && store.lookupCompleted(draftID:id) == nil
        } catch { return false }
    }

    private func sendScopeCurrent(_ scope: RealSendComposer.Scope) -> Bool {
        guard !retired, status == .ready, mailboxEditsEnabled, fixtureTriageStatus != .pending,
              composition.state == .editing, !composition.forwardCopy.blocksEditing, !adoptedDraftFilesActive,
              composition.windowID == scope.window, composition.stamp == scope.stamp, generation == scope.connection,
              fixtureTriageScope == scope.grant, let source = composition.source,
              let selected = composition.selection, source.target == scope.source.target,
              RealSendWire.exact(source.owner,scope.source.owner), compositionCurrent(source),
              source.createdBinding?.sendLineage == scope.source.createdBinding?.sendLineage,
              RealSendWire.matches(selected,scope.selection) else { return false }
        return true
    }

    private func sendMutationFree(_ owner: String, _ draftID: String) -> Bool {
        guard noPendingRealSendForDraft(owner,draftID), !liveTextOperation(creationKey(owner),id:draftID),
              noPendingFiling(owner), filesAllowEdit(owner,draftID) else { return false }
        do {
            // An ongoing creation may not yet have obtained its draft ID.
            // Organization and restore evidence can lack item identifiers.
            return try OperationLedger<CreateProof>(origin:origin.url,owner:owner,root:compositionRoot).load() == nil &&
                OperationLedger<CompositionProof>(origin:origin.url,owner:owner,root:compositionRoot).load()?.draftID != draftID &&
                RestoreLedger(origin:origin.url,owner:owner,root:restoreRoot ?? organizationRoot).load() == nil
        } catch { return false }
    }

    private func sendRequirement(_ selected: Composition.Selection) -> RealSendComposer.Requirement? {
        if selected.to?.isEmpty != false { return .recipients }
        if RealSendWire.trimmed(selected.subject).isEmpty { return .subject }
        if selected.body.map({ !RealSendWire.trimmed($0).isEmpty }) != true { return .body }
        if !RealSendWire.supported(selected.attachments) { return .attachments }
        return nil
    }

    private func sendFreshSelection(_ scope: RealSendComposer.Scope) async throws -> Composition.Selection {
        guard sendScopeCurrent(scope), !Task.isCancelled,
              try await session.realSendSessionEpoch() == scope.epoch else { throw CancellationError() }
        let raw = try await session.organizationDirectory()
        guard sendScopeCurrent(scope), !Task.isCancelled else { throw CancellationError() }
        _ = try strictWireObject(raw,limit:128*1024)
        var validation = Organization(); try validation.checkDirectory(raw)
        let directory = try VerifiedCollection.Directory(raw)
        guard RealSendWire.exact(directory.owner,scope.source.owner),
              directory.permits(scope.source.option,receiving:false),
              draftOwner.map({ RealSendWire.exact(directory.owner,$0) }) ?? true else { throw PREPasswordSession.Failure.denied }
        let response = try await session.compose(.selection(scope.source.request()))
        guard sendScopeCurrent(scope), !Task.isCancelled, response.status == 200,
              try await session.realSendSessionEpoch() == scope.epoch else { throw CancellationError() }
        let observed = try Composition.Selection.parse(response.body,source:scope.source,directory:directory,strictReply:true)
        guard RealSendWire.matches(observed,scope.selection), sendScopeCurrent(scope) else { throw PREPasswordSession.Failure.invalidResponse }
        return observed
    }

    /// Fresh server-owned classification on every preflight and before
    /// reservation. This read-only evidence cannot substitute for the
    /// authenticated directory, current draft pins or user confirmation.
    private func sendFreshLineage(_ scope: RealSendComposer.Scope, selection: Composition.Selection,
                                  matching previous: DraftLineageEvidence? = nil) async throws -> DraftLineageEvidence {
        guard sendScopeCurrent(scope), !Task.isCancelled, RealSendWire.matches(selection,scope.selection)
        else { throw CancellationError() }
        do {
            let query = try DraftLineageQuery(origin:origin,owner:scope.source.owner,generation:scope.epoch,selection:selection)
            let evidence = try await session.readDraftLineage(query,currentSelection:selection,owner:scope.source.owner)
            guard sendScopeCurrent(scope), !Task.isCancelled,
                  evidence.allowsRealReview(origin:origin,owner:scope.source.owner,generation:scope.epoch,selection:selection),
                  previous.map({
                      $0.kind == evidence.kind && $0.allowsRealReview(origin:origin,owner:scope.source.owner,
                                                                    generation:scope.epoch,selection:selection)
                  }) ?? true,
                  scope.source.createdBinding.map({ $0.sendLineage?.kind == evidence.kind }) ?? true
            else { throw PREPasswordSession.Failure.unsupported }
            return evidence
        } catch {
            // No classification, including malformed/changed/unknown, may
            // leave a prior Send affordance actionable. No legacy fallback.
            throw PREPasswordSession.Failure.unsupported
        }
    }

    /// Read-only, strict capability. An absent old-server route never becomes
    /// a disabled legacy Send button. This performs no preflight or mutation.
    public func probeRealSend(window: UUID) async {
        guard composition.windowID == window, composition.state == .editing, !composition.forwardCopy.blocksEditing, !adoptedDraftFilesActive,
              let source = composition.source, let selection = composition.selection,
              source.target.entityKind == "draft", selection.isDraft, compositionCurrent(source),
              mailboxEditsEnabled, !realSend.blocksEditor, !Task.isCancelled else { return }
        realSend = RealSendComposer(); realSend.phase = .checking
        let token = realSend.operation, connection = generation, grant = fixtureTriageScope, stamp = composition.stamp
        do {
            let epoch = try await session.realSendSessionEpoch()
            let scope = RealSendComposer.Scope(window:window,stamp:stamp,connection:connection,grant:grant,epoch:epoch,source:source,selection:selection)
            guard token == realSend.operation, sendScopeCurrent(scope) else { return }
            // Current authenticated Owner is checked before the capability probe.
            let fresh = try await sendFreshSelection(scope)
            guard token == realSend.operation, sendScopeCurrent(scope) else { return }
            let store = try RealSendStore(origin:origin,owner:source.owner,root:compositionRoot)
            if let pending = try store.pending(), pending.draftID == selection.reference {
                realSend.scope = scope; realSend.proof = pending; realSend.phase = .unknown; return
            }
            if try store.lookupCompleted(draftID:selection.reference) != nil {
                realSend.scope = scope; realSend.phase = .unknown; return
            }
            let probe = try RealSendCapability.Probe(origin:origin,owner:source.owner,generation:epoch)
            let capability = try await session.realSendCapability(probe,owner:source.owner)
            guard token == realSend.operation, sendScopeCurrent(scope), !Task.isCancelled else { return }
            let evidence = try await sendFreshLineage(scope,selection:fresh)
            guard token == realSend.operation, sendScopeCurrent(scope), !Task.isCancelled else { return }
            realSend.scope = scope; realSend.capability = capability; realSend.lineage = evidence; realSend.phase = .ready
            let free = try store.pending() == nil && sendMutationFree(source.owner,selection.reference)
            realSend.requirement = sendRequirement(selection) ?? (free ? nil : .locked)
        } catch {
            if !(await session.authenticated), !retired { await signOut(); return }
            if token == realSend.operation { realSend = RealSendComposer(); realSend.phase = .unavailable }
        }
    }

    /// Bcc must be explicit and exact for this review. The current draft
    /// only reveals a presence bit; the server independently checks equality.
    public func prepareRealSend(window: UUID, edit: Composition.Edit, bcc: [Composition.Person]) async {
        guard realSend.phase == .ready, let scope = realSend.scope, scope.window == window,
              let capability = realSend.capability, let lineage = realSend.lineage,
              sendScopeCurrent(scope), !edit.hasChanges(from:scope.selection), !Task.isCancelled else { return }
        guard sendRequirement(scope.selection) == nil, sendMutationFree(scope.source.owner,scope.selection.reference) else {
            realSend.requirement = sendRequirement(scope.selection) ?? .locked; return
        }
        guard scope.selection.hasBcc == !bcc.isEmpty, Composition.Person.check(bcc),
              Composition.Person.unique((scope.selection.to ?? []) + (scope.selection.cc ?? []) + bcc) else {
            realSend.requirement = .blindRecipients; return
        }
        realSend.clearReview(); realSend.phase = .preparing; realSend.requirement = nil
        let token = realSend.operation
        do {
            let fresh = try await sendFreshSelection(scope)
            guard token == realSend.operation, sendScopeCurrent(scope), sendMutationFree(scope.source.owner,fresh.reference) else { throw CancellationError() }
            let evidence = try await sendFreshLineage(scope,selection:fresh,matching:lineage)
            guard token == realSend.operation, sendScopeCurrent(scope), sendMutationFree(scope.source.owner,fresh.reference) else { throw CancellationError() }
            let store = try RealSendStore(origin:origin,owner:scope.source.owner,root:compositionRoot)
            let command = try store.prepare(selection:fresh,generation:scope.epoch,capability:capability,bcc:bcc)
            let review = try await session.realSendPreflight(command,owner:scope.source.owner)
            guard RealSendComposer.threadMatches(evidence.kind,adopted:scope.source.createdBinding?.sendLineage,review:review)
            else { throw PREPasswordSession.Failure.invalidResponse }
            guard token == realSend.operation, !Task.isCancelled, sendScopeCurrent(scope),
                  sendMutationFree(scope.source.owner,fresh.reference), try store.pending() == nil else { throw CancellationError() }
            realSend.lineage = evidence; realSend.review = review; realSend.preview = .init(review); realSend.phase = .review
        } catch {
            if !(await session.authenticated), !retired { await signOut(); return }
            guard token == realSend.operation, sendScopeCurrent(scope) else { return }
            realSend.clearReview()
            if case PREPasswordSession.Failure.unsupported = error {
                realSend = RealSendComposer(); realSend.phase = .unavailable
            } else {
                realSend.phase = .ready; realSend.inputRejected = true
            }
        }
    }

    public func cancelRealSendReview(window: UUID) {
        guard realSend.scope?.window == window, [.review,.preparing].contains(realSend.phase) else { return }
        realSend.clearReview(); realSend.operation = UUID(); realSend.phase = .ready
    }

    public func confirmRealSend(window: UUID, reviewID: UUID) async {
        guard realSend.phase == .review, let scope = realSend.scope, scope.window == window,
              let review = realSend.review, review.id == reviewID, let lineage = realSend.lineage,
              RealSendComposer.threadMatches(lineage.kind,adopted:scope.source.createdBinding?.sendLineage,review:review),
              sendScopeCurrent(scope), !Task.isCancelled else { return }
        let token = realSend.operation, bcc = review.bcc
        realSend.phase = .preparing
        var reserved = false
        do {
            let fresh = try await sendFreshSelection(scope)
            guard token == realSend.operation, realSend.phase == .preparing, sendScopeCurrent(scope),
                  sendMutationFree(scope.source.owner,fresh.reference), !Task.isCancelled else { throw CancellationError() }
            let evidence = try await sendFreshLineage(scope,selection:fresh,matching:lineage)
            guard token == realSend.operation, realSend.phase == .preparing, sendScopeCurrent(scope),
                  RealSendComposer.threadMatches(evidence.kind,adopted:scope.source.createdBinding?.sendLineage,review:review),
                  sendMutationFree(scope.source.owner,fresh.reference), !Task.isCancelled else { throw CancellationError() }
            let store = try RealSendStore(origin:origin,owner:scope.source.owner,root:compositionRoot)
            let handoff = try store.reserve(review,currentSelection:fresh,generation:scope.epoch,bcc:bcc)
            reserved = true
            realSend.proof = handoff.proof; realSend.clearReview(); realSend.phase = .sending
            Self.draftDownloadOwners.invalidate(creationKey(scope.source.owner))
            let result = try await session.realSendConfirm(handoff,currentSelection:fresh,generation:scope.epoch,bcc:bcc,owner:scope.source.owner,
                isCurrent: { [weak self] in
                    guard let self else { return false }
                    return self.realSend.phase == .sending && self.realSend.operation == token &&
                        self.realSend.proof == handoff.proof && self.sendScopeCurrent(scope)
                })
            guard token == realSend.operation, sendScopeCurrent(scope), !Task.isCancelled else { return }
            let observed = try store.observe(handoff.proof,reply:result)
            realSend.phase = sendObservationPhase(observed)
            realSend.capability = nil
        } catch {
            if !(await session.authenticated), !retired { await signOut(); return }
            guard token == realSend.operation, sendScopeCurrent(scope) else { return }
            realSend.clearReview()
            realSend.phase = reserved ? .unknown : .blocked
        }
    }

    private func sendObservationPhase(_ result: RealSendObservation) -> RealSendComposer.Phase {
        switch result {
        case .unconfirmed: .unknown
        case .receipt(let receipt):
            switch receipt.outcome {
            case .accepted: .submitted
            case .rejected: .rejected
            case .stopped: .stopped
            case .unknown: .unknown
            }
        }
    }

    /// Explicit read-only recovery survives close/relaunch and does not depend
    /// on provider capability. Never regenerate a command or retry its POST.
    public func lookupRealSendReceipt(window: UUID? = nil) async {
        guard !retired, status == .ready, !Task.isCancelled else { return }
        let scope = window == nil ? nil : realSend.scope
        if let window {
            guard scope?.window == window, realSend.canCheckReceipt, !realSend.checkingReceipt else { return }
        } else { guard realSendReceiptStatus != .checking else { return } }
        let token = UUID(), connection = generation, previous = realSend.phase
        let terminal = [.submitted,.rejected,.stopped].contains(previous)
        realSendReceiptToken = token
        var observedPending = false
        if window == nil { realSendReceiptStatus = .checking }
        else { realSend.checkingReceipt = true; realSend.receiptCheckFailed = false }
        defer { if realSendReceiptToken == token, window != nil { realSend.checkingReceipt = false } }
        func current() -> Bool {
            realSendReceiptToken == token && generation == connection && !retired && status == .ready && !Task.isCancelled &&
                (scope.map(sendScopeCurrent) ?? true)
        }
        do {
            let epoch = try await session.realSendSessionEpoch()
            let raw = try await session.organizationDirectory()
            guard current(), try await session.realSendSessionEpoch() == epoch else { return }
            _ = try strictWireObject(raw,limit:128*1024)
            var validation = Organization(); try validation.checkDirectory(raw)
            let owner = try VerifiedCollection.Directory(raw).owner
            guard draftOwner.map({ RealSendWire.exact(owner,$0) }) ?? true,
                  scope.map({ RealSendWire.exact(owner,$0.source.owner) }) ?? true else { throw PREPasswordSession.Failure.denied }
            let store = try RealSendStore(origin:origin,owner:owner,root:compositionRoot)
            let phase: RealSendComposer.Phase
            if let pending = try store.pending(), scope == nil || pending.draftID == scope?.selection.reference {
                observedPending = true
                let reply = try await session.realSendLookup(pending,owner:owner,generation:epoch)
                guard current() else { return }
                phase = sendObservationPhase(try store.observe(pending,reply:reply))
            } else if let scope, let proof = try store.completedProof(draftID:scope.selection.reference) {
                // Recover only the stored exact completed proof through the
                // typed transport; do not expose an arbitrary network URL.
                let reply = try await session.realSendLookup(proof,owner:owner,generation:epoch)
                guard current() else { return }
                phase = sendObservationPhase(try store.observeCompleted(draftID:scope.selection.reference,reply:reply))
            } else { phase = .noReceipt }
            if window == nil { realSendReceiptStatus = phase }
            else if terminal {
                // An unavailable/inconsistent later GET cannot downgrade or
                // replace an already acknowledged terminal observation.
                realSend.receiptCheckFailed = phase != previous
            } else { realSend.phase = phase == .noReceipt ? .unknown : phase; realSend.clearReview() }
        } catch {
            if !(await session.authenticated), !retired { await signOut(); return }
            guard current() else { return }
            if window == nil { realSendReceiptStatus = observedPending ? .unknown : .unavailable }
            else if terminal { realSend.receiptCheckFailed = true }
            else { realSend.phase = .unknown }
        }
    }
}
#endif
