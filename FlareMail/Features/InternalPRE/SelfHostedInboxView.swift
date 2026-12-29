#if FLAREMAIL_SELF_HOSTED || FLAREMAIL_SELF_HOSTED_UI_TEST
import FlareMailCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
private extension MailSwipeAction {
    var title: LocalizedStringKey {
        switch self {
        case .none: "None"
        case .markRead: "Mark as read"
        case .markUnread: "Mark as unread"
        case .archive: "Archive message"
        case .restoreInbox: "Move to Inbox"
        case .star: "Star message"
        case .unstar: "Remove star"
        case .replyAll: "Reply all"
        case .forward: "Forward"
        }
    }

    var symbol: String {
        switch self {
        case .none: "hand.raised.slash"
        case .markRead: "envelope.open"
        case .markUnread: "envelope.badge"
        case .archive: "archivebox"
        case .restoreInbox: "tray.and.arrow.down"
        case .star: "star"
        case .unstar: "star.slash"
        case .replyAll: "arrowshape.turn.up.left.2"
        case .forward: "arrowshape.turn.up.right"
        }
    }

    var tint: Color {
        switch self {
        case .star, .unstar: .orange
        case .archive, .restoreInbox: .indigo
        default: .blue
        }
    }

    var compositionMode: Composition.Mode? {
        switch self {
        case .replyAll: .replyAll
        case .forward: .forward
        default: nil
        }
    }
}

/// A standard List swipe only intercepts a supported edge. A plain or
/// borderless Button may otherwise activate at the end of a horizontal drag,
/// which could start the reader's delayed auto-read. Keep native Button
/// semantics and a native tap recognizer (no custom pan or swipe recognizer),
/// with explicit accessibility and hardware-keyboard activation.
private struct NativeMailboxRowTapStyle: PrimitiveButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .onTapGesture {
                if isEnabled { configuration.trigger() }
            }
            .focusable(isEnabled, interactions: .activate)
            .onKeyPress(keys: [.return, .space], phases: .down) { _ in
                guard isEnabled else { return .ignored }
                configuration.trigger()
                return .handled
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                if isEnabled { configuration.trigger() }
            }
    }
}

private struct DeviceMailSwipeOptions: DynamicProperty {
    @AppStorage(MailSwipeAction.Direction.right.storageKey)
    var rightRaw = MailSwipeAction.Direction.right.defaultAction.rawValue
    @AppStorage(MailSwipeAction.Direction.left.storageKey)
    var leftRaw = MailSwipeAction.Direction.left.defaultAction.rawValue

    var right: MailSwipeAction { .resolve(rightRaw, direction: .right) }
    var left: MailSwipeAction { .resolve(leftRaw, direction: .left) }

    /// The spoken/settings directions are physical even for RTL UI mirroring.
    func action(on edge: HorizontalEdge, layout: LayoutDirection) -> MailSwipeAction {
        (edge == .leading) == (layout == .leftToRight) ? right : left
    }

    func selection(_ direction: MailSwipeAction.Direction) -> Binding<MailSwipeAction> {
        Binding(get: { direction == .right ? right : left }, set: { value in
            if direction == .right { rightRaw = value.rawValue }
            else { leftRaw = value.rawValue }
        })
    }

    var isDefault: Bool {
        rightRaw == MailSwipeAction.Direction.right.defaultAction.rawValue &&
        leftRaw == MailSwipeAction.Direction.left.defaultAction.rawValue
    }

    func reset() {
        rightRaw = MailSwipeAction.Direction.right.defaultAction.rawValue
        leftRaw = MailSwipeAction.Direction.left.defaultAction.rawValue
    }
}

private struct MailSwipeSettingsView: View {
    private var options = DeviceMailSwipeOptions()

    var body: some View {
        Form {
            Section {
                actionPicker("Swipe right", direction: .right, id: "mail-swipe-right")
                actionPicker("Swipe left", direction: .left, id: "mail-swipe-left")
            } footer: {
                Text("Swipe to show an action, then tap it. Mailbox changes still require confirmation and session permission.")
            }
            .listRowBackground(FlareMailDesign.surface)
            Section {
                Text("In Inbox and Archive, only supported actions for the current message appear. Already-read messages do not show Mark as read.")
                Text("Reply all and Forward prepare drafts in Mail by identity when the server supports the selected source. They are not available from the ordinary inbox list. Nothing is sent by a swipe.")
            } header: {
                Text("Action availability")
            }
            .font(.subheadline)
            .foregroundStyle(FlareMailDesign.secondaryText)
            .listRowBackground(FlareMailDesign.surface)
            Section {
                Button("Reset swipe actions") { options.reset() }
                    .disabled(options.isDefault)
                    .accessibilityIdentifier("mail-swipe-reset")
            } footer: {
                Text("These choices are stored on this device and shared across saved connections. They do not enable mailbox changes.")
            }
            .listRowBackground(FlareMailDesign.surface)
        }
        .scrollContentBackground(.hidden)
        .background(FlareMailDesign.canvas)
        .navigationTitle("Swipe actions")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func actionPicker(_ title: LocalizedStringKey, direction: MailSwipeAction.Direction,
                              id: String) -> some View {
        Picker(title, selection: options.selection(direction)) {
            ForEach(MailSwipeAction.allCases, id: \.rawValue) { action in
                Label(action.title, systemImage: action.symbol).tag(action)
            }
        }
        .pickerStyle(.navigationLink)
        .accessibilityIdentifier(id)
    }
}

private struct SessionMailLayoutView: View {
    @Binding var layout: MailLayout

    var body: some View {
        Form {
            Section {
                Toggle("Compact message list", isOn: $layout.compact)
            } footer: {
                Text("Hide previews in the Mail list, including accessibility summaries.")
            }
            .listRowBackground(FlareMailDesign.surface)
            if UIDevice.current.userInterfaceIdiom == .pad {
                Section {
                    Toggle("Side-by-side reading", isOn: $layout.sideBySide)
                    if layout.sideBySide {
                        Picker("List width", selection: $layout.width) {
                            Text("Automatic").tag(MailLayout.Width.automatic)
                            Text("Narrow").tag(MailLayout.Width.narrow)
                            Text("Wide").tag(MailLayout.Width.wide)
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("mail-list-width")
                    }
                } footer: {
                    Text("Messages open full width in narrow windows and at accessibility text sizes.")
                }
                .listRowBackground(FlareMailDesign.surface)
            }
            Section {
                Button("Reset mail layout") { layout = MailLayout() }
                    .disabled(layout == MailLayout())
            } footer: {
                Text("Layout choices reset when you sign out.")
            }
            .listRowBackground(FlareMailDesign.surface)
        }
        .scrollContentBackground(.hidden)
        .background(FlareMailDesign.canvas)
        .navigationTitle("Mail layout")
        #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && DEBUG
        .overlay(alignment: .bottomTrailing) {
            if ProcessInfo.processInfo.arguments.contains("--fixture-read-audit") {
                Text(verbatim: FixtureReadAudit.shared.summary)
                    .accessibilityIdentifier("fixture-layout-read-audit")
                    .allowsHitTesting(false)
            }
        }
        #endif
    }
}
#endif

private struct MailboxRows<Content: View>: View {
    let reader: OfflineReadPresentation
    let rows: [ReadOnlyClient.Summary]
    let closeReader: () -> Void
    @ViewBuilder let content: (ReadOnlyClient.Summary) -> Content

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    @State private var grouped = false
    @State private var expanded = Set<String>()

    var body: some View {
        let groups = reader.loadedConversations
        if !groups.isEmpty {
            Button {
                closeReader()
                expanded.removeAll()
                grouped.toggle()
            } label: {
                (grouped ? Text("Show individual messages") : Text("Group loaded conversations"))
                    .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("conversation-mode")
        }
        if grouped && !groups.isEmpty {
            ForEach(groups) { group in
                if group.rows.count > 1, let first = group.rows.first {
                    disclosure(group, first: first)
                }
                if group.rows.count == 1 || expanded.contains(group.id) {
                    ForEach(group.rows, id: \.id, content: content)
                }
            }
        } else {
            ForEach(rows, id: \.id, content: content)
        }
    }

    private func disclosure(_ group: LoadedConversation, first: ReadOnlyClient.Summary) -> some View {
        let open = expanded.contains(group.id)
        let subject = NativeMailDisplay.plain(first.subject, limit: 300)
        return Button {
            if open {
                if let index = reader.selection, let page = reader.page, page.messages.indices.contains(index),
                   group.rows.contains(where: { $0.id == page.messages[index].id }) { closeReader() }
                expanded.remove(group.id)
            } else {
                expanded.insert(group.id)
            }
        } label: {
            HStack {
                Image(systemName: open ? "chevron.down" : "chevron.forward")
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                    Text(verbatim: first.fromEmail).font(.subheadline)
                    Text(verbatim: subject.isEmpty ? String(localized: "No subject") : subject)
                        .font(.headline).lineLimit(2)
                    Text("Loaded: \(group.rows.count) · Unread: \(group.unread)")
                        .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
        .accessibilityIdentifier("conversation-disclosure")
    }
    #else
    var body: some View { ForEach(rows, id: \.id, content: content) }
    #endif
}

private struct MailSearchCriteriaFields: View {
    @Binding var form: MailboxSearchForm

    var body: some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.sm) {
            field("From", text: $form.from, id: "from")
            field("To", text: $form.to, id: "to")
            field("Cc", text: $form.cc, id: "cc")
            field("Subject", text: $form.subject, id: "subject")
            field("Label name", text: $form.label, id: "label")
            Picker("Attachments", selection: $form.attachment) {
                Text("Any attachment status").tag(MailboxSearchForm.Attachment.any)
                Text("With attachments").tag(MailboxSearchForm.Attachment.present)
                Text("Without attachments").tag(MailboxSearchForm.Attachment.absent)
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("search-attachment-filter")
            .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
            Picker("Message date (UTC)", selection: $form.dateFilter) {
                Text("Any date").tag(MailboxSearchForm.DateFilter.any)
                Text("On date (UTC)").tag(MailboxSearchForm.DateFilter.day)
                Text("On or after (UTC)").tag(MailboxSearchForm.DateFilter.since)
                Text("Before (UTC)").tag(MailboxSearchForm.DateFilter.before)
                Text("Date range (UTC)").tag(MailboxSearchForm.DateFilter.range)
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("search-date-filter")
            .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
            if form.dateFilter == .day {
                DatePicker("On date (UTC)", selection: $form.start, displayedComponents: .date)
            }
            if form.dateFilter == .since || form.dateFilter == .range {
                DatePicker("On or after (UTC)", selection: $form.start, displayedComponents: .date)
            }
            if form.dateFilter == .before || form.dateFilter == .range {
                DatePicker("Before (UTC)", selection: $form.end, displayedComponents: .date)
            }
        }
        .environment(\.calendar, MailboxSearchForm.calendar)
        .environment(\.timeZone, MailboxSearchForm.calendar.timeZone)
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(FlareMailDesign.secondaryText)
            TextField(title, text: text, prompt: Text("Optional"))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, FlareMailDesign.Spacing.md)
                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                .background(FlareMailDesign.subtleSurface, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel(Text(title))
                .accessibilityIdentifier("search-criterion-\(id)")
        }
    }
}

@MainActor private enum SelfHostedConnectionStorage {
    static let shared = InstanceDirectoryStore(defaults: .standard, vault: DeviceInstancePasswordVault())
}

struct SelfHostedInboxView: View {
    @Binding var appearancePreferenceRaw: String
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var address = ""
    private enum ConnectionField: Hashable { case address, username, password }
    @FocusState private var connectionField: ConnectionField?
    @State private var instanceStore = SelfHostedConnectionStorage.shared
    @State private var selectedProfileID: UUID?
    @State private var selectedCredentialRevision: UUID?
    private var currentCredentialRevision: UUID? {
        selectedProfileID.flatMap { instanceStore.credentialRevision(for: $0) }
    }
    @State private var activeProfile: InstanceProfile?
    @State private var addingProfile = false
    @State private var rememberPassword = false
    @State private var profileStorageWarning = false
    @State private var profileToRemove: InstanceProfile?
    @State private var profileToRename: InstanceProfile?
    @State private var nicknameDraft = ""
    @State private var searchExpanded = false

    private var profilesEnabled: Bool {
        #if FLAREMAIL_SELF_HOSTED_UI_TEST || FLAREMAIL_INTERNAL_FEATURE_UI_TEST
        return ProcessInfo.processInfo.arguments.contains("--fixture-instance-workspace")
        #else
        return true
        #endif
    }
    private var profiles: [InstanceProfile] { profilesEnabled ? instanceStore.directory.profiles : [] }
    private var isConnectionLibrary: Bool {
        model == nil && selectedProfileID == nil && !addingProfile && !profiles.isEmpty
    }
    @State private var username = ""
    @State private var password = ""
    @State private var model: SelfHostedInbox?
    @State private var reviewedOrigin: SelfHostedOrigin?
    @State private var badAddress = false
    @State private var remoteLogoutUnconfirmed = false
    @State private var signingOut = false
    @State private var searchDraft = ""
    private enum SearchChoice: Hashable {
        case quick(MailboxFieldSearch)
        case advanced
    }
    @State private var searchFieldChoice: SearchChoice = .quick(.query)
    @State private var criteria = MailboxSearchForm()
    @State private var editingCriteria = true

    private var pendingQuery: String? {
        switch searchFieldChoice {
        case .quick(let field): field.reviewedQuery(searchDraft)
        case .advanced: criteria.query
        }
    }

    private func resetSearchDraft() {
        searchDraft = ""
        searchFieldChoice = .quick(.query)
        criteria = MailboxSearchForm()
        editingCriteria = true
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var folderDrawerOpen = false
    @AccessibilityFocusState private var folderDrawerFocused: Bool
    @AccessibilityFocusState private var folderMenuFocused: Bool
    @FocusState private var searchFocused: Bool
    #if FLAREMAIL_SELF_HOSTED_UI_TEST
    @State private var showPracticeDraft = false
    #endif

    #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
    private struct FixtureTriageChoice: Identifiable {
        var id: UUID { token }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        var review: SelfHostedInbox.LabelReview?
        var sender = ""
        #endif
        let model: SelfHostedInbox
        let rowID: String
        let folder: ReadOnlyClient.Mailbox
        let read: Bool
        let starred: Bool?
        let canChangeArchiveFlags: Bool
        let subject: String
        let query: String
        let filter: ReadOnlyClient.MailboxFilter
        let token: UUID
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        var requestedSwipe: MailSwipeAction?
        var swipeConsent: UUID?
        #endif
    }
    @State private var pendingFixtureChoice: FixtureTriageChoice?
    @State private var showFixtureChoices = false
    #endif

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private struct DraftEditorRoute: Identifiable {
        let model: SelfHostedInbox
        let id: UUID
    }
    @State private var draftEditor: DraftEditorRoute?
    private enum DrawerBrowser: Identifiable {
        case trash, starred, labels, counts, notices, blocked, quarantine, verifiedArchive, organize
        case messageLabel(SelfHostedInbox.MessageLabelLink)
        var id: String {
            switch self {
            case .trash: "trash"
            case .organize: "organize"
            case .verifiedArchive: "verified-archive"
            case .starred: "starred"
            case .labels: "labels"
            case .counts: "counts"
            case .notices: "notices"
            case .blocked: "blocked"
            case .quarantine: "quarantine"
            case .messageLabel: "message-label"
            }
        }
    }
    private struct SummaryTarget: Identifiable {
        let id = UUID()
        let model: SelfHostedInbox
        let pageToken: UUID
        let rowID: String
        let subject: String
        var inboxHit: ReadOnlyClient.Summary?
    }
    @State private var summaryTarget: SummaryTarget?
    @State private var editingLabels: FixtureTriageChoice?
    @State private var drawerBrowser: DrawerBrowser?
    // The sheet binding may clear before the dismissal animation finishes.
    @State private var browserPresentationActive = false
    @State private var browsingDrafts = false
    @State private var openingDraft = false
    @State private var draftStartUnavailable = false
    private struct ReaderReplyEditor: Identifiable {
        let id: UUID
        let routeID: UUID
        let model: SelfHostedInbox
        let opening: CompositionOpening
    }
    @State private var readerReplyEditor: ReaderReplyEditor?
    @State private var manualComposeAfterReply: SelfHostedInbox?
    #endif

    #if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private struct OutboundEditorRoute: Identifiable {
        let id = UUID()
        let model: SelfHostedInbox
        let reply: InternalOutboundReply?
    }
    @State private var outboundEditor: OutboundEditorRoute?
    @State private var preparingReply = false
    @State private var replyFailure: ReplyFeedbackScope?
    #endif

    /// Navigation owns an exact ephemeral model/scope/row binding, not a
    /// cached copy of the message body. A fresh ID distinguishes re-openings.
    private struct ReaderRoute: Hashable, Identifiable {
        let id = UUID()
        let model: SelfHostedInbox
        let reader: OfflineReadPresentation
        let rowID: String
        let folder: ReadOnlyClient.Mailbox
        let query: String
        let filter: ReadOnlyClient.MailboxFilter

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }
    @State private var readerRoute: ReaderRoute?
    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private struct AutomaticReadScope: Hashable {
        let routeID: UUID
        let pageToken: UUID
    }
    @State private var attemptedAutomaticReadRoute: UUID?
    #endif
    @State private var readerOpeningID: UUID?
    @State private var mailAvailableWidth: CGFloat = 0
    @State private var mailLayout = MailLayout()
    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private var swipeOptions = DeviceMailSwipeOptions()
    @Environment(\.layoutDirection) private var swipeLayoutDirection
    #endif
    @State private var splitListWidth: CGFloat?
    private var splitsMail: Bool { splitListWidth != nil }
    @State private var compactNavigationGeneration = UUID()

    /// The compact navigation path projects the single root route. Switching
    /// to a regular pane may pop the hidden compact destination, but that
    /// layout operation is not a user-initiated close.
    private var compactReaderRoute: Binding<ReaderRoute?> {
        let generation = compactNavigationGeneration
        return Binding(
            get: {
                guard generation == compactNavigationGeneration, !splitsMail else { return nil }
                return readerRoute
            },
            set: { route in
                guard generation == compactNavigationGeneration, !splitsMail, route == nil else { return }
                closeReader()
            }
        )
    }

    private func updateMailLayout(width: CGFloat) {
        mailAvailableWidth = width
        let next = mailLayout.listWidth(available: width, iPad: UIDevice.current.userInterfaceIdiom == .pad,
                                        regular: horizontalSizeClass == .regular,
                                        accessibility: dynamicTypeSize.isAccessibilitySize)
        if splitsMail != (next != nil) {
            // A delayed nil from a compact navigation generation that
            // disappeared during a resize cannot close a current route.
            compactNavigationGeneration = UUID()
        }
        splitListWidth = next
    }

    private func closeReader() {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        // Once the exact new draft was adopted, it owns its own editor
        // lifetime. Retiring a background reader route cannot change it.
        if let editor = readerReplyEditor, !editor.model.composition.isAdoptedDraft {
            editor.model.closeComposition(windowID:editor.id)
            readerReplyEditor = nil
        }
        manualComposeAfterReply = nil
        #endif
        readerRoute = nil
        readerOpeningID = nil
    }

    private func retireInvalidReader() {
        if let route = readerRoute, scopedSummary(route) == nil {
            closeReader()
        }
    }

    private enum WorkspaceTab: Hashable {
        case mail, drafts, settings
    }
    @State private var workspaceTab: WorkspaceTab = .mail

    private var sessionContent: some View {
        // The root owns session, scoped action routes and editor presentation.
        // A concrete container stays mounted when the authenticated workspace
        // disappears, so a retiring editor can still expose its recovery UI.
        ZStack {
            if let model, let reader = model.reader {
                workspace(model, reader: reader)
                    .allowsHitTesting(!folderDrawerOpen)
                    .accessibilityHidden(folderDrawerOpen)
                if folderDrawerOpen {
                    folderDrawer(model)
                        .zIndex(1)
                        .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                }
            } else {
                setupWorkspace
            }
        }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        .sheet(item: $drawerBrowser, onDismiss: { browserPresentationActive = false }) { browser in
            if let model, model.status == .ready {
                switch browser {
                case .counts: IdentityCountBrowser(model: model)
                case .organize: OrganizationBrowser(model: model)
                case .trash: OwnerTrashBrowser(model: model)
                case .verifiedArchive: VerifiedCollectionReader(model: model, source: .archive)
                case .notices: DeliveryNoticeBrowser(model: model)
                case .blocked: ProtectionBrowser(model: model, kind: .blocked)
                case .quarantine: ProtectionBrowser(model: model, kind: .quarantine)
                case .starred: MailCollectionBrowser(model: model, section: .starred)
                case .labels: MailCollectionBrowser(model: model, section: .labels)
                case let .messageLabel(link):
                    MailCollectionBrowser(model: model, section: .labels, link: link)
                }
            }
        }
        .sheet(item: $summaryTarget, onDismiss: { browserPresentationActive = false }) { target in
            if model === target.model, target.model.reader?.fixtureTriagePageToken == target.pageToken {
                if let row = target.inboxHit {
                    InboxSearchSheet(model: target.model, pageToken: target.pageToken, row: row, subject: target.subject)
                        .id(target.id)
                } else {
                    SentMetadataSheet(model: target.model, pageToken: target.pageToken,
                                      rowID: target.rowID, subject: target.subject)
                        .id(target.id)
                }
            }
        }
        .onChange(of: model?.reader?.fixtureTriagePageToken) { _, token in
            if let summaryTarget, summaryTarget.pageToken != token { self.summaryTarget = nil }
            if case .messageLabel = drawerBrowser { drawerBrowser = nil }
            if let editor = readerReplyEditor, !editor.model.composition.isAdoptedDraft, editor.opening.readerReply?.page != token {
                editor.model.closeComposition(windowID:editor.id)
                readerReplyEditor = nil; manualComposeAfterReply = nil
            }
        }
        .onChange(of: model?.mailboxSwipeConsentToken) { _, grant in
            if let editor = readerReplyEditor, editor.opening.readerReply?.grant != grant {
                editor.model.closeComposition(windowID:editor.id)
                readerReplyEditor = nil; manualComposeAfterReply = nil
            }
        }
        .sheet(item: $editingLabels, onDismiss: { browserPresentationActive = false }) { target in
            if let review = target.review {
                MessageLabelEditor(model: target.model, review: review, sender: reviewedSubject(target.sender),
                                   subject: reviewedSubject(target.subject), closeReader: closeReader)
            }
        }
        .sheet(item: $readerReplyEditor, onDismiss: {
            let fallback = manualComposeAfterReply
            manualComposeAfterReply = nil
            if let fallback, self.model === fallback, !signingOut, fallback.reader != nil { openInternalDraft(fallback) }
        }) { editor in
            CompositionPanel(model:editor.model,opening:editor.opening,manualCompose:{
                guard readerRoute?.id == editor.routeID, self.model === editor.model, !signingOut,
                      editor.model.reader != nil else { return }
                manualComposeAfterReply = editor.model
            }).presentationSizing(.page)
        }
        .sheet(item: $draftEditor) { editor in
            #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && DEBUG && targetEnvironment(simulator)
            if !ProcessInfo.processInfo.arguments.contains("--fixture-composition") {
                InternalPlainTextDraftView(model: editor.model, editor: editor.id).presentationSizing(.page)
            } else {
                NewDraftSheet(model:editor.model,windowID:editor.id).presentationSizing(.page)
            }
            #else
            NewDraftSheet(model:editor.model,windowID:editor.id).presentationSizing(.page)
            #endif
        }
        #if FLAREMAIL_INTERNAL_OUTBOUND
        .sheet(item: $outboundEditor) { editor in
            InternalOutboundEditorView(model: editor.model, reply: editor.reply)
                .presentationSizing(.page)
        }
        #endif
        #endif
        #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
        .alert(triageDialogTitle, isPresented: $showFixtureChoices, presenting: pendingFixtureChoice) { target in
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            if let choice = target.requestedSwipe {
                swipeConfirmation(choice, target: target)
            } else {
                fixtureChoiceButtons(target)
            }
            #else
            fixtureChoiceButtons(target)
            #endif
        } message: { target in
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            Text(verbatim: String(localized: "Server:") + " " + target.model.origin.url.absoluteString +
                 "\n" + String(localized: "Message:") + " " + reviewedSubject(target.subject) +
                 (target.folder == .archive && target.model.archiveRestoreNeedsRefresh(rowID: target.rowID)
                  ? "\n" + String(localized: "Archive change was not confirmed. Refresh before trying again. An earlier request may still finish.")
                  : target.folder == .inbox && target.model.hasUnconfirmedAutomaticRead(rowID: target.rowID)
                  ? "\n" + String(localized: "Read status was not confirmed. An earlier server request may still finish.") : ""))
            #else
            Text(fixtureLabel("Only this synthetic message can be changed."))
            #endif
        }
        #endif
        #if FLAREMAIL_SELF_HOSTED_UI_TEST
        .sheet(isPresented: $showPracticeDraft) {
            #if FLAREMAIL_LOOPBACK_DRAFT_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
            SaveDraftPracticeView()
                .presentationSizing(.page)
            #else
            OfflineDraftPracticeView()
            #endif
        }
        #endif
    }

    var body: some View {
        sessionContent
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        .task(id: automaticReadScope) {
            await performAutomaticRead(automaticReadScope)
        }
        #endif
        .onChange(of: mailLayout) { _, _ in
            updateMailLayout(width: mailAvailableWidth)
        }
        .onChange(of: workspaceTab) { _, tab in
            if tab != .mail {
                searchFocused = false; folderDrawerOpen = false
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                if let editor = readerReplyEditor { editor.model.closeComposition(windowID:editor.id) }
                readerReplyEditor = nil; manualComposeAfterReply = nil
                #endif
            }
        }
        .onChange(of: readerRoute?.id) { _, id in
            if id == nil, readerRoute == nil { readerOpeningID = nil }
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            if let editor = readerReplyEditor, !editor.model.composition.isAdoptedDraft, id != editor.routeID {
                editor.model.closeComposition(windowID:editor.id)
                readerReplyEditor = nil; manualComposeAfterReply = nil
            }
            #endif
            #if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            replyFailure = nil
            #endif
        }
        .onChange(of: model?.folder) { _, _ in retireInvalidReader() }
        .onChange(of: model?.activeSearch) { _, _ in retireInvalidReader() }
        .onChange(of: model?.filter) { _, _ in retireInvalidReader() }
        #if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        .onChange(of: model?.folder) { _, _ in replyFailure = nil }
        .onChange(of: model?.activeSearch) { _, _ in replyFailure = nil }
        .onChange(of: model?.filter) { _, _ in replyFailure = nil }
        .onChange(of: model?.mailboxEditsEnabled) { _, _ in replyFailure = nil }
        .onChange(of: model?.reader?.fixtureTriagePageToken) { _, _ in replyFailure = nil }
        #endif
        .onChange(of: currentCredentialRevision) { _, revision in
            guard selectedProfileID != nil, selectedCredentialRevision != revision else { return }
            // A different scene forgot or replaced this password. Do not keep
            // an old prefill or implicit save intent even if login is in flight.
            password = ""
            rememberPassword = false
            selectedCredentialRevision = revision
        }
        .onChange(of: profiles.map(\.id)) { _, ids in
            // Another window may remove this exact card while this window
            // is connecting or reading. Retire only its own session.
            guard let id = selectedProfileID ?? activeProfile?.id, !ids.contains(id) else { return }
            if let model { endConnection(model) }
            else { returnToConnections() }
        }
        .onChange(of: model?.reader != nil) { _, signedIn in
            if !signedIn {
                workspaceTab = .mail
                folderDrawerOpen = false
                closeReader()
                mailLayout = MailLayout()
                splitListWidth = nil
                compactNavigationGeneration = UUID()
                mailAvailableWidth = 0
                resetSearchDraft()
                searchExpanded = false
                searchFocused = false
                #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
                pendingFixtureChoice = nil
                showFixtureChoices = false
                #endif
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                // Do not dismiss a retired draft or outbound editor. Their
                // explicit recovery/close decisions still belong to the owner.
                drawerBrowser = nil
                editingLabels = nil
                summaryTarget = nil
                // Retirement can precede sheet mounting, with no onDismiss.
                browserPresentationActive = false
                draftStartUnavailable = false
                #if FLAREMAIL_INTERNAL_OUTBOUND
                replyFailure = nil
                #endif
                #endif
                #if FLAREMAIL_SELF_HOSTED_UI_TEST
                showPracticeDraft = false
                #endif
            }
        }
    }

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private func performAutomaticRead(_ candidate: AutomaticReadScope?) async {
        guard let scope = candidate else { return }
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
        guard !Task.isCancelled, automaticReadScope == scope,
              let route = readerRoute, route.id == scope.routeID else { return }
        guard attemptedAutomaticReadRoute != scope.routeID else { return }
        attemptedAutomaticReadRoute = scope.routeID
        await route.model.markVisibleInboundRead(rowID: route.rowID, query: route.query,
            filter: route.filter, pageToken: scope.pageToken)
    }
    #endif

    private var setupWorkspace: some View {
        NavigationStack {
            Form {
                if model == nil && (isConnectionLibrary || (profiles.isEmpty && reviewedOrigin == nil)) {
                    Section {
                        HStack(spacing: FlareMailDesign.Spacing.md) {
                            Image("FlareMailMark")
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .foregroundStyle(FlareMailDesign.star)
                                .frame(width: 54, height: 54)
                                .background(FlareMailDesign.subtleSurface, in: RoundedRectangle(cornerRadius: 16))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Your mail, your servers.")
                                    .font(.headline)
                                Text("Choose a saved connection or add your own FlareMail server.")
                                    .font(.subheadline)
                                    .foregroundStyle(FlareMailDesign.secondaryText)
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowSeparator(.hidden)
                    }
                    .listRowBackground(FlareMailDesign.canvas)
                }
                if remoteLogoutUnconfirmed {
                    Section {
                        feedbackRow("Signed out locally. The server did not confirm logout.",
                                    symbol: "exclamationmark.triangle", tone: FlareMailDesign.warning)
                    }
                    .listRowBackground(FlareMailDesign.surface)
                }
                if profilesEnabled && (profileStorageWarning || instanceStore.unavailable) {
                    Section {
                        feedbackRow("Saved connection or password unavailable. You can still sign in manually.",
                                    symbol: "exclamationmark.triangle", tone: FlareMailDesign.warning)
                    }
                    .listRowBackground(FlareMailDesign.surface)
                }
                if isConnectionLibrary {
                    ForEach(profiles) { profile in
                        Section {
                            connectionCard(profile)
                        }
                        .listRowBackground(FlareMailDesign.surface)
                    }
                    Section {
                        Button {
                            returnToConnections()
                            addingProfile = true
                        } label: {
                            Label("Add connection", systemImage: "plus.circle")
                                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                        }
                        .accessibilityIdentifier("add-connection")
                    }
                    .listRowBackground(FlareMailDesign.surface)
                } else {
                    serverSection
                    if let model {
                        sessionSection(model)
                    } else if reviewedOrigin != nil {
                        Section("Account") {
                            Text("Only sign in if this is your server.")
                                .font(.caption)
                                .foregroundStyle(FlareMailDesign.secondaryText)
                            if selectedProfileID != nil {
                                LabeledContent("Username") {
                                    Text(verbatim: username).textSelection(.enabled)
                                }
                            } else {
                                TextField("Username", text: $username)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .focused($connectionField, equals: .username)
                                    .submitLabel(.next)
                                    .onSubmit { connectionField = .password }
                            }
                            SecureField("Password", text: $password)
                                .focused($connectionField, equals: .password)
                                .submitLabel(.done)
                                .onSubmit { connectionField = nil }
                            if profilesEnabled {
                                Toggle("Remember password on this device", isOn: $rememberPassword)
                                    .disabled(instanceStore.unavailable)
                                    .accessibilityIdentifier("remember-instance-password")
                                Text("Saved connections do not sign in automatically. Passwords are kept in the device Keychain.")
                                    .font(.caption)
                                    .foregroundStyle(FlareMailDesign.secondaryText)
                            }
                            Button(action: connect) {
                                FlareMailPrimaryActionLabel("Connect")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(signingOut || !InstanceProfile.validUsername(username) || password.isEmpty)
                        }
                        .listRowBackground(FlareMailDesign.surface)
                    }
                }
                appearanceSection
            }
            .scrollContentBackground(.hidden)
            .background(FlareMailDesign.canvas)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("FlareMail")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { connectionField = nil }
                        .accessibilityIdentifier("connection-keyboard-done")
                }
                if model == nil, !isConnectionLibrary, !profiles.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Back to connections", systemImage: "chevron.backward") { returnToConnections() }
                            .accessibilityIdentifier("back-to-connections")
                    }
                }
            }
            .alert("Rename connection", isPresented: Binding(get: { profileToRename != nil },
                set: { if !$0 { profileToRename = nil } }), presenting: profileToRename) { profile in
                TextField("Connection name", text: $nicknameDraft)
                Button("Save") {
                    do { try instanceStore.rename(profile.id, to: nicknameDraft) }
                    catch { profileStorageWarning = true }
                    profileToRename = nil
                }
                Button("Cancel", role: .cancel) { profileToRename = nil }
            }
            .alert("Remove saved connection?", isPresented: Binding(get: { profileToRemove != nil },
                set: { if !$0 { profileToRemove = nil } }), presenting: profileToRemove) { profile in
                Button("Remove", role: .destructive) {
                    do { try instanceStore.remove(profile.id) }
                    catch { profileStorageWarning = true }
                    profileToRemove = nil
                }
                Button("Cancel", role: .cancel) { profileToRemove = nil }
            } message: { profile in
                Text("Only the saved connection and password on this device are removed. Server mail is unchanged.") +
                Text(verbatim: "\n" + profile.origin + "\n" + profile.username)
            }
        }
    }

    /// Equal visible names must remain distinguishable without exposing a URL
    /// in the mailbox. Use the same local ordinal as the saved card list.
    private func connectionLabel(_ profile: InstanceProfile) -> String {
        let baseName: (InstanceProfile) -> String = { $0.nickname.isEmpty ? $0.username : $0.nickname }
        let name = baseName(profile)
        guard profiles.filter({ baseName($0) == name }).count > 1,
              let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return name }
        // Prefix the distinction so tail truncation never hides it.
        return String(localized: "Connection") + " " + String(index + 1) + " · " + name
    }

    private func connectionCard(_ profile: InstanceProfile) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                openProfile(profile)
            } label: {
                HStack(spacing: FlareMailDesign.Spacing.md) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(FlareMailDesign.action)
                        .frame(width: 42, height: 42)
                        .background(FlareMailDesign.subtleSurface, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: connectionLabel(profile))
                            .font(.headline)
                            .foregroundStyle(FlareMailDesign.primaryText)
                        Text(verbatim: profile.origin)
                            .font(.caption)
                            .foregroundStyle(FlareMailDesign.secondaryText)
                        if !profile.nickname.isEmpty {
                            Text(verbatim: profile.username)
                                .font(.subheadline)
                                .foregroundStyle(FlareMailDesign.secondaryText)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(FlareMailDesign.secondaryText)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 6)
                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("connection-card")
            .accessibilityHint("Review this connection before signing in.")
            Menu {
                Button("Rename connection", systemImage: "pencil") {
                    nicknameDraft = profile.nickname
                    profileToRename = profile
                }
                Button("Forget saved password", systemImage: "key.slash") {
                    do { try instanceStore.forget(profile.id) }
                    catch { profileStorageWarning = true }
                }
                Button("Remove connection", systemImage: "trash", role: .destructive) { profileToRemove = profile }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Manage connection")
            .accessibilityIdentifier("manage-connection")
        }
    }

    private func openProfile(_ profile: InstanceProfile) {
        guard model == nil, let stored = instanceStore.profile(profile.id),
              stored.credentialAccount == profile.credentialAccount,
              let origin = stored.reviewedOrigin else { return }
        returnToConnections()
        profileStorageWarning = false
        selectedProfileID = stored.id
        selectedCredentialRevision = instanceStore.credentialRevision(for: stored.id)
        reviewedOrigin = origin
        username = stored.username
        do {
            if let saved = try instanceStore.password(for: stored) {
                password = saved
                rememberPassword = true
            }
        } catch { profileStorageWarning = true }
    }

    private func returnToConnections() {
        guard model == nil else { return }
        connectionField = nil
        selectedProfileID = nil
        selectedCredentialRevision = nil
        activeProfile = nil
        addingProfile = false
        reviewedOrigin = nil
        username = ""
        password = ""
        address = ""
        rememberPassword = false
        badAddress = false
    }

    @ViewBuilder
    private func workspace(_ model: SelfHostedInbox, reader: OfflineReadPresentation) -> some View {
        if #available(iOS 26, *) {
            workspaceTabs(model, reader: reader)
                .tabBarMinimizeBehavior(.never)
        } else {
            workspaceTabs(model, reader: reader)
        }
    }

    private func workspaceTabs(_ model: SelfHostedInbox, reader: OfflineReadPresentation) -> some View {
        // The system adapts its default tab presentation to compact and regular
        // layouts. Do not opt into sidebar-adaptable navigation or force size
        // classes. The same model and editor routes serve all destinations.
        TabView(selection: $workspaceTab) {
            Tab("Mail", systemImage: "tray", value: WorkspaceTab.mail) {
                mailWorkspace(model, reader: reader)
            }
            Tab("Drafts", systemImage: "doc.text", value: WorkspaceTab.drafts) {
                draftsWorkspace(model)
            }
            Tab("Settings", systemImage: "gearshape", value: WorkspaceTab.settings) {
                settingsWorkspace(model)
            }
        }
        .tabViewStyle(.automatic)
    }

    private func mailWorkspace(_ model: SelfHostedInbox, reader: OfflineReadPresentation) -> some View {
        // This list stays mounted across size changes. Only the contextual
        // reader becomes a second pane; workspace tabs remain system tabs.
        HStack(spacing: 0) {
            mailListStack(model, reader: reader)
                .frame(width: splitListWidth)
            if splitsMail {
                Divider()
                NavigationStack {
                    if let route = readerRoute {
                        readerWorkspace(route, close: closeReader)
                    } else {
                        ContentUnavailableView("Select a message", systemImage: "envelope",
                                               description: Text("Choose a message from the current mailbox."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(FlareMailDesign.surface)
                            .accessibilityIdentifier("mail-reader-placeholder")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && DEBUG
        .overlay(alignment: .bottomTrailing) {
            if ProcessInfo.processInfo.arguments.contains("--fixture-layout-audit") {
                Text(verbatim: FixtureReadAudit.shared.layoutSummary)
                    .accessibilityIdentifier("fixture-layout-audit")
                    .allowsHitTesting(false)
            } else if ProcessInfo.processInfo.arguments.contains("--fixture-read-audit") {
                Text(verbatim: FixtureReadAudit.shared.summary)
                    .accessibilityIdentifier("fixture-read-audit")
                    .allowsHitTesting(false)
            }
        }
        #endif
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            updateMailLayout(width: width)
        }
        .onChange(of: horizontalSizeClass) { _, _ in
            updateMailLayout(width: mailAvailableWidth)
        }
        .onChange(of: dynamicTypeSize) { _, _ in
            updateMailLayout(width: mailAvailableWidth)
        }
    }

    private func mailListStack(_ model: SelfHostedInbox, reader: OfflineReadPresentation) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                // A normal-size toolbar is outside the self-sizing list; its
                // intrinsic height cannot claim the list's remaining space.
                // Larger accessibility text and expanded search stay in the
                // scrollable list so they cannot squeeze mail off-screen.
                if !dynamicTypeSize.isAccessibilitySize {
                    mailboxControls(model)
                        .padding(.horizontal, FlareMailDesign.Spacing.lg)
                        .padding(.vertical, FlareMailDesign.Spacing.xs)
                        .background(FlareMailDesign.canvas)
                }
                ScrollViewReader { proxy in
                    List {
                        if dynamicTypeSize.isAccessibilitySize {
                            Section {
                                mailboxControls(model)
                                    .listRowBackground(FlareMailDesign.canvas)
                                    .listRowSeparator(.hidden)
                            }
                        }
                        if searchExpanded || !model.activeSearch.isEmpty {
                            mailboxSearchSection(model)
                        }
                        mailboxSection(model, reader: reader)
                        #if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                        if readerRoute == nil, replyFailureIsVisible(model) {
                            Text("Could not verify this reply’s sender, recipient and thread.")
                        }
                        #endif
                        status(model.status)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(FlareMailDesign.canvas)
                    .accessibilityIdentifier("mail-list")
                    .onChange(of: mailAvailableWidth) { previous, width in
                        guard previous > 0, splitsMail, let route = readerRoute,
                              scopedSummary(route) != nil else { return }
                        // Keep the actual selected row visible after a width change;
                        // this is purely a scroll operation, never a message open.
                        Task { @MainActor in
                            await Task.yield()
                            guard splitsMail, workspaceTab == .mail, mailAvailableWidth == width,
                                  readerRoute?.id == route.id, scopedSummary(route) != nil else { return }
                            proxy.scrollTo(route.rowID, anchor: .center)
                        }
                    }
                    .onChange(of: dynamicTypeSize) { _, size in
                        // Reflowing from accessibility single-pane to regular
                        // split preserves the same root reader and list anchor.
                        guard !size.isAccessibilitySize, let route = readerRoute,
                              scopedSummary(route) != nil else { return }
                        Task { @MainActor in
                            await Task.yield()
                            guard splitsMail, workspaceTab == .mail, dynamicTypeSize == size,
                                  readerRoute?.id == route.id, scopedSummary(route) != nil else { return }
                            proxy.scrollTo(route.rowID, anchor: .center)
                        }
                    }
                }
            }
            // In regular split iPad the custom principal title occupies a
            // separate system navigation line. Keep the native toolbar but
            // present the folder beside the account in the compact list header.
            .navigationTitle(splitsMail ? Text(verbatim: "") : Text("Mail"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: compactReaderRoute) { route in
                readerWorkspace(route)
            }
            .toolbar {
                if !splitsMail {
                    ToolbarItem(placement: .principal) {
                        Text(folderLabel(model.folder)).font(.headline)
                            .accessibilityIdentifier("active-mailbox")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        searchFocused = false
                        setFolderDrawer(true)
                    } label: {
                        Label("Mailbox", systemImage: "line.3.horizontal")
                    }
                    .accessibilityIdentifier("open-mailbox-drawer")
                    .accessibilityFocused($folderMenuFocused)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        searchExpanded.toggle()
                        if !searchExpanded { searchFocused = false }
                    } label: {
                        Label(searchExpanded ? "Hide search" : "Show search", systemImage: "magnifyingglass")
                    }
                    .accessibilityIdentifier("toggle-mail-search")
                    .accessibilityValue(searchExpanded ? Text("Expanded") : Text("Collapsed"))
                }
                #if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                if model.mailboxEditsEnabled {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            startNewOutbound(model)
                        } label: {
                            Label("New plain-text message", systemImage: "square.and.pencil")
                        }
                        .disabled(editorPresentationBusy)
                    }
                }
                #elseif FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                if model.mailboxEditsEnabled {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { openInternalDraft(model) } label: {
                            Label("New message",systemImage:"square.and.pencil")
                        }
                        .accessibilityIdentifier("mail-new-message")
                        .disabled(editorPresentationBusy)
                    }
                }
                #endif
            }
        }
    }

    private func draftsWorkspace(_ model: SelfHostedInbox) -> some View {
        NavigationStack {
            Form {
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                Section {
                    landingHeader("Plain-text drafts", description: model.mailboxEditsEnabled
                                  ? "Review supported draft changes before saving." : "Browse saved drafts as read-only text.",
                                  symbol: "doc.text")
                    Button("View server drafts") { browsingDrafts = true }
                        .disabled(editorPresentationBusy)
                        .sheet(isPresented: $browsingDrafts) {
                            ServerDraftBrowser(model: model)
                        }
                    if model.mailboxEditsEnabled {
                        Button(action: { openInternalDraft(model) }) {
                            FlareMailPrimaryActionLabel("New plain-text draft")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(editorPresentationBusy)
                    } else {
                        feedbackRow("Enable mailbox changes in Settings to save plain-text drafts.",
                                    symbol: "lock", tone: FlareMailDesign.secondaryText)
                    }
                    if draftStartUnavailable {
                        feedbackRow("Draft editor unavailable. A prior save may need to be checked on the server.",
                                    symbol: "exclamationmark.triangle", tone: FlareMailDesign.warning)
                    }
                }
                .listRowBackground(FlareMailDesign.surface)
                #if FLAREMAIL_REAL_V2
                Section("Send receipts") {
                    RealSendReceiptRows(phase:model.realSendReceiptStatus,showLookup:false) {
                        Task { await model.lookupRealSendReceipt() }
                    }
                    Button("Check pending send receipt") { Task { await model.lookupRealSendReceipt() } }
                        .accessibilityIdentifier("rs-recover")
                        .disabled(model.realSendReceiptStatus == .checking)
                }
                #endif
                #elseif FLAREMAIL_SELF_HOSTED_UI_TEST
                Section {
                    landingHeader(fixtureLabel("Draft practice"), description: fixtureLabel("Synthetic draft practice. No real mailbox is modified."),
                                  symbol: "doc.text")
                    Button(action: { showPracticeDraft = true }) {
                        FlareMailPrimaryActionLabel(fixtureLabel("Practice drafting"))
                    }
                    .buttonStyle(.borderedProminent)
                }
                .listRowBackground(FlareMailDesign.surface)
                #else
                Section {
                    ContentUnavailableView("Drafts unavailable", systemImage: "doc.text",
                                           description: Text("This connection is read-only."))
                        .listRowSeparator(.hidden)
                }
                .listRowBackground(FlareMailDesign.surface)
                #endif
            }
            .scrollContentBackground(.hidden)
            .background(FlareMailDesign.canvas)
            .navigationTitle("Drafts")
        }
    }

    private func landingHeader(_ title: LocalizedStringKey, description: LocalizedStringKey,
                               symbol: String) -> some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.sm) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(FlareMailDesign.action)
                .accessibilityHidden(true)
            Text(title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(FlareMailDesign.primaryText)
                .accessibilityAddTraits(.isHeader)
            Text(description)
                .font(.subheadline)
                .foregroundStyle(FlareMailDesign.secondaryText)
        }
        .padding(.vertical, FlareMailDesign.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func settingsWorkspace(_ model: SelfHostedInbox) -> some View {
        NavigationStack {
            Form {
                serverSection
                sessionSection(model)
                if profileStorageWarning {
                    Section {
                        feedbackRow("Saved connection or password unavailable. You can still sign in manually.",
                                    symbol: "exclamationmark.triangle", tone: FlareMailDesign.warning)
                    }
                    .listRowBackground(FlareMailDesign.surface)
                }
                appearanceSection
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                Section {
                    NavigationLink {
                        MailSwipeSettingsView()
                    } label: {
                        Label("Swipe actions", systemImage: "hand.draw")
                    }
                    .accessibilityIdentifier("mail-swipe-settings")
                }
                .listRowBackground(FlareMailDesign.surface)
                Section {
                    NavigationLink {
                        SessionMailLayoutView(layout: $mailLayout)
                    } label: {
                        Label("Mail layout", systemImage: "rectangle.split.2x1")
                    }
                    .accessibilityIdentifier("mail-layout")
                    NavigationLink {
                        deliveryStatistics(model)
                    } label: {
                        Label("Delivery statistics", systemImage: "chart.bar")
                    }
                    .accessibilityIdentifier("delivery-statistics")
                    NavigationLink {
                        SavedRoutingView(model: model)
                    } label: {
                        Label("Routing status", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .accessibilityIdentifier("routing-status")
                    NavigationLink {
                        OwnerAuditView(model: model)
                    } label: {
                        Label("MCP access and activity", systemImage: "list.clipboard")
                    }
                    .accessibilityIdentifier("owner-audit")
                    NavigationLink {
                        OwnerAIView(model: model)
                    } label: {
                        Label("AI overview", systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("owner-ai-overview")
                }
                .disabled(editorPresentationBusy || model.status != .ready)
                .listRowBackground(FlareMailDesign.surface)

                Section("Mail protection") {
                    Button("Blocked senders", systemImage: "person.crop.circle.badge.minus") {
                        presentBrowser(.blocked)
                    }
                    Button("Quarantined mail", systemImage: "shield.lefthalf.filled") {
                        presentBrowser(.quarantine)
                    }
                }
                .disabled(editorPresentationBusy || model.status != .ready)
                .listRowBackground(FlareMailDesign.surface)

                Section("Mailbox changes") {
                    Toggle("Allow mailbox changes for this session", isOn: Binding(
                        get: { model.mailboxEditsEnabled },
                        set: { model.setMailboxEditsEnabled($0) }
                    ))
                    .disabled(model.fixtureTriageStatus == .pending)
                    Toggle("Automatically mark opened messages as read", isOn: Binding(
                        get: { model.automaticReadEnabled },
                        set: { model.setAutomaticReadEnabled($0) }
                    ))
                    .disabled(model.fixtureTriageStatus == .pending)
                    Text("With mailbox changes enabled, an unread Inbox message is marked read after two seconds of viewing.")
                        .font(.caption)
                        .foregroundStyle(FlareMailDesign.secondaryText)
                    #if FLAREMAIL_INTERNAL_OUTBOUND
                    Text("Mailbox changes are off by default. Other changes, draft saves and message submissions require explicit action.")
                        .font(.caption)
                        .foregroundStyle(FlareMailDesign.secondaryText)
                    #else
                    Text("Mailbox changes are off by default. Other changes and plain-text draft saves require explicit action.")
                        .font(.caption)
                        .foregroundStyle(FlareMailDesign.secondaryText)
                    #endif
                }
                .listRowBackground(FlareMailDesign.surface)
                #elseif FLAREMAIL_SELF_HOSTED_UI_TEST
                Section("Mailbox access") {
                    feedbackRow(fixtureLabel("Synthetic test connection"), symbol: "testtube.2", tone: FlareMailDesign.secondaryText)
                }
                .listRowBackground(FlareMailDesign.surface)
                #else
                Section("Mailbox access") {
                    feedbackRow("Read-only mailbox access", symbol: "lock", tone: FlareMailDesign.secondaryText)
                    Text("This connection does not allow message changes.")
                        .font(.caption)
                        .foregroundStyle(FlareMailDesign.secondaryText)
                }
                .listRowBackground(FlareMailDesign.surface)
                #endif
            }
            .scrollContentBackground(.hidden)
            .background(FlareMailDesign.canvas)
            .navigationTitle("Settings")
        }
    }

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private func deliveryStatistics(_ model: SelfHostedInbox) -> some View {
        Form {
            Section {
                if let counts = model.deliveryStatistics, let received = model.deliveryReceivedAt {
                    LabeledContent("Queued or submitting", value: counts.queuedCount.formatted())
                    LabeledContent("Submitting without updates for 15+ min", value: counts.staleDeliveryCount.formatted())
                    LabeledContent("Delayed", value: counts.delayedCount.formatted())
                    LabeledContent("Failed or suppressed", value: counts.failedCount.formatted())
                    LabeledContent("Bounced", value: counts.bouncedCount.formatted())
                    LabeledContent("Complaint reported", value: counts.complainedCount.formatted())
                    LabeledContent("Received on this device") {
                        Text(received, format: .dateTime.year().month().day().hour().minute().second())
                            .foregroundStyle(FlareMailDesign.secondaryText)
                    }
                } else if model.refreshingDeliveryStatistics {
                    ProgressView("Loading statistics…")
                } else {
                    Text("Delivery statistics unavailable.")
                        .foregroundStyle(FlareMailDesign.secondaryText)
                }
            } header: {
                Text("Sent across all identities")
            } footer: {
                Text("Counts exclude deleted messages. Submissions with no update for at least 15 minutes are included in the queue. Delivery issues are counted separately.")
            }
            .listRowBackground(FlareMailDesign.surface)
            Section {
                Button("Refresh statistics", systemImage: "arrow.clockwise") {
                    Task { await model.refreshDeliveryStatistics() }
                }
                .disabled(model.refreshingDeliveryStatistics || model.status != .ready ||
                          model.fixtureTriageStatus == .pending || signingOut)
            }
            .listRowBackground(FlareMailDesign.surface)
        }
        .scrollContentBackground(.hidden)
        .background(FlareMailDesign.canvas)
        .navigationTitle("Delivery statistics")
        .navigationBarTitleDisplayMode(.inline)
    }
    #endif

    private func sessionPresentation(_ model: SelfHostedInbox) -> SessionStatusPresentation {
        .resolve(signingOut: signingOut, status: model.status, readerState: model.reader?.state)
    }

    private func sessionSection(_ model: SelfHostedInbox) -> some View {
        Section("Session") {
            switch sessionPresentation(model) {
            case .signingOut:
                ProgressView("Signing out…")
            case .signedIn:
                feedbackRow("Signed in", symbol: "checkmark.circle", tone: FlareMailDesign.success)
            case .ended:
                feedbackRow("Session ended", symbol: "info.circle", tone: FlareMailDesign.warning)
            case .reported(let currentStatus):
                status(currentStatus)
            }
            signOutButton(model)
        }
        .listRowBackground(FlareMailDesign.surface)
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            FlareMailAppearancePicker(storedValue: $appearancePreferenceRaw)
            Text("This changes only the app’s appearance, not your mail server.")
                .font(.caption)
                .foregroundStyle(FlareMailDesign.secondaryText)
            Button("App language", systemImage: "globe") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Text("FlareMail follows your preferred system or app language.")
                .font(.caption)
                .foregroundStyle(FlareMailDesign.secondaryText)
        }
        .listRowBackground(FlareMailDesign.surface)
    }

    private var serverSection: some View {
        Section {
            if let origin = model?.origin ?? reviewedOrigin {
                Text(verbatim: origin.url.absoluteString)
                    .font(.body.weight(.medium))
                    .foregroundStyle(FlareMailDesign.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("reviewed-server-origin")
                if model != nil && !username.isEmpty {
                    Text(verbatim: activeProfile.map { $0.displayName + " · " + $0.username } ?? username)
                        .font(.subheadline)
                        .foregroundStyle(FlareMailDesign.secondaryText)
                }
                if model == nil, selectedProfileID == nil {
                    Button("Change server") {
                        self.reviewedOrigin = nil
                        address = ""
                        username = ""
                        password = ""
                    }
                }
            } else {
                TextField("HTTPS service address", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($connectionField, equals: .address)
                    .submitLabel(.done)
                    .onSubmit { connectionField = nil }
                Button("Review server address") { reviewAddress() }
                    .disabled(address.isEmpty)
            }
            if badAddress {
                feedbackRow("Enter an HTTPS address without a path or query.",
                            symbol: "exclamationmark.triangle", tone: FlareMailDesign.warning)
            }
        } header: {
            Text("Server")
        } footer: {
            if let model {
                switch sessionPresentation(model) {
                case .signedIn, .signingOut:
                    EmptyView()
                case .ended, .reported(.disconnected), .reported(.localLogoutRemoteUnconfirmed):
                    Text("No active authenticated local session.")
                        .foregroundStyle(FlareMailDesign.secondaryText)
                case .reported:
                    Text("Address reviewed. This session is not authenticated yet.")
                        .foregroundStyle(FlareMailDesign.secondaryText)
                }
            } else if reviewedOrigin != nil {
                Text("Address reviewed. This session is not authenticated yet.")
                    .foregroundStyle(FlareMailDesign.secondaryText)
            } else {
                Text("Enter the HTTPS address of your own FlareMail server.")
                    .foregroundStyle(FlareMailDesign.secondaryText)
            }
        }
        .listRowBackground(FlareMailDesign.surface)
    }

    private func signOutButton(_ model: SelfHostedInbox) -> some View {
        Button {
            endConnection(model)
        } label: {
            Label("Change server or sign out", systemImage: "rectangle.portrait.and.arrow.right")
                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                .contentShape(Rectangle())
        }
        .disabled(signingOut)
    }

    private func endConnection(_ model: SelfHostedInbox) {
        guard !signingOut, self.model === model else { return }
        signingOut = true
        #if FLAREMAIL_SELF_HOSTED_UI_TEST
        showPracticeDraft = false
        #endif
        password = ""
        username = ""
        resetSearchDraft()
        searchExpanded = false
        setFolderDrawer(false)
        Task {
            defer { signingOut = false }
            await model.signOut()
            guard self.model === model else { return }
            remoteLogoutUnconfirmed = model.status == .localLogoutRemoteUnconfirmed
            self.model = nil
            returnToConnections()
        }
    }

    private func mailboxControls(_ model: SelfHostedInbox) -> some View {
        // Keep the account name and current filters available, not the raw
        // server URL. The exact origin remains in accessibility and the drawer.
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
            if splitsMail {
                HStack(alignment: .firstTextBaseline, spacing: FlareMailDesign.Spacing.sm) {
                    Text(folderLabel(model.folder))
                        .font(.headline)
                        .layoutPriority(1)
                        .accessibilityIdentifier("active-mailbox")
                    Spacer(minLength: FlareMailDesign.Spacing.sm)
                    mailboxAccount(model)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                mailboxAccount(model)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    filterPicker(model)
                    contextualMailboxFilter(model)
                }
            } else {
                // Both candidates report intrinsic vertical size. This avoids
                // an unbounded vertical menu proposal from measuring as a
                // near-full-screen List row on a physical device.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        filterPicker(model)
                        Spacer(minLength: 0)
                        contextualMailboxFilter(model)
                    }
                    .fixedSize(horizontal: true, vertical: true)
                    VStack(alignment: .leading, spacing: 2) {
                        filterPicker(model)
                        contextualMailboxFilter(model)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mailbox-controls")
    }

    @ViewBuilder
    private func mailboxSearchSection(_ model: SelfHostedInbox) -> some View {
        Section {
            VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                if searchExpanded {
                    if searchFieldChoice == .advanced {
                        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.sm) {
                            searchFieldPicker
                            if editingCriteria {
                                MailSearchCriteriaFields(form: $criteria)
                            } else {
                                Button("Edit search filters") { editingCriteria = true }
                                    .buttonStyle(.borderless)
                                    .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                            }
                            searchActions(model)
                        }
                    } else if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                            searchFieldPicker
                            searchField(model)
                            searchActions(model)
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: FlareMailDesign.Spacing.sm) {
                                searchFieldPicker
                                searchField(model).frame(minWidth: 126)
                                searchActions(model)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                                searchFieldPicker
                                HStack(spacing: FlareMailDesign.Spacing.sm) {
                                    searchField(model)
                                    searchActions(model)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if searchFieldChoice == .advanced && criteria.invalidDates {
                        Text("Choose a valid UTC day or an end date later than the start.")
                            .font(.footnote)
                            .foregroundStyle(FlareMailDesign.warning)
                    } else if searchFieldChoice == .advanced && criteria.isEmpty {
                        Text("Choose at least one search filter.").font(.footnote)
                            .foregroundStyle(FlareMailDesign.secondaryText)
                    } else if pendingQuery == nil {
                        Text("Search must fit within 200 UTF-16 code units.")
                            .font(.footnote)
                            .foregroundStyle(FlareMailDesign.warning)
                    }
                }
                if !model.activeSearch.isEmpty {
                    HStack(alignment: .top, spacing: 4) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Applied search").font(.caption.weight(.semibold))
                            Text(verbatim: model.activeSearch)
                                .font(.caption)
                                .accessibilityIdentifier("applied-mail-search")
                        }
                        .foregroundStyle(FlareMailDesign.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if !searchExpanded {
                            Button {
                                resetSearchDraft()
                                search(model)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Clear search")
                        }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, FlareMailDesign.Spacing.xs)
            .listRowBackground(FlareMailDesign.canvas)
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private func mailboxSection(_ model: SelfHostedInbox, reader: OfflineReadPresentation) -> some View {
        Section {
            if reader.page == nil {
                if case .loading = reader.state {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                }
            } else if reader.page?.messages.allSatisfy({ model.filter.subset == .unread && $0.read }) == true {
                Text("No messages")
                    .foregroundStyle(FlareMailDesign.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: FlareMailDesign.Spacing.minimumHitTarget)
            }
            if let page = reader.page {
                let query = model.activeSearch
                let filter = model.filter
                let selectedID = reader.selection.flatMap { index in
                    page.messages.indices.contains(index) ? page.messages[index].id : nil
                }
                MailboxRows(reader: reader, rows: page.messages.filter { filter.subset != .unread || !$0.read },
                            closeReader: closeReader) { row in
                    let selected = splitsMail
                        ? (readerRoute?.rowID == row.id && readerRoute.flatMap(scopedSummary) != nil)
                        : row.id == selectedID
                    let loading = selected && {
                        if readerOpeningID != nil, readerOpeningID == readerRoute?.id { return true }
                        if case .loading = reader.state { return true }
                        return false
                    }()
                    HStack(alignment: .center, spacing: FlareMailDesign.Spacing.xs) {
                        if model.canOpenCurrentFolder {
                            Button {
                                openReader(model, reader: reader, rowID: row.id, folder: page.folder,
                                           query: query, filter: filter)
                            } label: {
                                NativeMailRow(row: row, isSelected: selected, isLoading: loading, compact: mailLayout.compact)
                            }
                            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                            .buttonStyle(NativeMailboxRowTapStyle())
                            #else
                            .buttonStyle(.plain)
                            #endif
                        } else {
                            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                            if page.folder == .inbox && !query.isEmpty {
                                let token = reader.fixtureTriagePageToken
                                Button {
                                    guard !editorPresentationBusy, self.model === model, model.reader === reader,
                                          model.folder == .inbox, reader.fixtureTriagePageToken == token,
                                          model.activeSearch.utf8.elementsEqual(query.utf8), model.filter == filter
                                    else { return }
                                    browserPresentationActive = true
                                    summaryTarget = SummaryTarget(model: model, pageToken: token, rowID: row.id,
                                                                  subject: reviewedSubject(row.subject), inboxHit: row)
                                } label: {
                                    NativeMailRow(row: row, isSelected: false, compact: mailLayout.compact)
                                }
                                .buttonStyle(NativeMailboxRowTapStyle())
                                .disabled(editorPresentationBusy)
                                .accessibilityHint("Review search result")
                            } else if row.canShowSentMetadata {
                                let token = reader.fixtureTriagePageToken
                                Button {
                                    guard !editorPresentationBusy, self.model === model, model.reader === reader,
                                          model.folder == .sent, reader.fixtureTriagePageToken == token else { return }
                                    browserPresentationActive = true
                                    summaryTarget = SummaryTarget(model: model, pageToken: token,
                                                            rowID: row.id, subject: reviewedSubject(row.subject))
                                } label: {
                                    NativeMailRow(row: row, isSelected: false, compact: mailLayout.compact)
                                }
                                .buttonStyle(NativeMailboxRowTapStyle())
                                .disabled(editorPresentationBusy)
                                .accessibilityHint("View recipients and delivery status")
                            } else {
                                NativeMailRow(row: row, isSelected: false, compact: mailLayout.compact)
                            }
                            #else
                            NativeMailRow(row: row, isSelected: false, compact: mailLayout.compact)
                            #endif
                        }
                        #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
                        if (model.showsFixtureTriage || (model.showsArchiveRestore && row.starred != nil)) && row.source == .inbound {
                            fixtureTriageMenu(model, reader: reader, row: row, query: query, filter: filter)
                        }
                        #endif
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: FlareMailDesign.Spacing.lg,
                                             bottom: 0, trailing: FlareMailDesign.Spacing.lg))
                    .listRowBackground(selected ? FlareMailDesign.selectedSurface : FlareMailDesign.surface)
                    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        mailboxSwipeButton(swipeOptions.action(on: .leading, layout: swipeLayoutDirection),
                                           model: model, reader: reader, row: row, query: query, filter: filter)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        mailboxSwipeButton(swipeOptions.action(on: .trailing, layout: swipeLayoutDirection),
                                           model: model, reader: reader, row: row, query: query, filter: filter)
                    }
                    #endif
                    .id(row.id)
                }
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                .id(reader.latestMailboxLoadID)
                #endif
            }
            #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
            if model.showsFixtureTriage || model.showsArchiveRestore {
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                if model.fixtureTriageStatus == .pending { Text("Updating message…") }
                if model.fixtureTriageStatus == .confirmed { Text("Message updated.") }
                #else
                if model.fixtureTriageStatus == .pending { Text(fixtureLabel("Updating test message…")) }
                if model.fixtureTriageStatus == .confirmed { Text(fixtureLabel("Test message updated.")) }
                #endif
                if model.fixtureTriageStatus == .unconfirmed { Text("Update not confirmed. No automatic retry.") }
            }
            #endif
            if !model.canOpenCurrentFolder {
                #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
                if model.folder == .sent { Text("Plain text is available in eligible Sent details.") }
                #else
                Text("Sent message bodies are not available for this connection.")
                #endif
            }
            if reader.canLoadMore, let page = reader.page, let cursor = page.nextCursor {
                let query = model.activeSearch
                let filter = model.filter
                if case .loading = reader.state {
                    ProgressView()
                } else {
                    Button("Load more messages") {
                        closeReader()
                        Task { await model.loadMore(in: page.folder, expectedSearch: query,
                                                      cursor: cursor, expectedFilter: filter) }
                    }
                }
            }
            if reader.selection == nil {
                if case .failed(.attentionUnavailable) = reader.state {
                    Text("This server version doesn’t support Needs attention. Select All messages to change the filter.")
                } else if case .failed(.unexpectedStatus(400)) = reader.state, !model.activeSearch.isEmpty {
                    Text("The server rejected this search. Try changing the search text.")
                } else if case .failed = reader.state {
                    Text("Could not load mail or open this message.")
                }
            }
        }
    }

    private func folderLabel(_ folder: ReadOnlyClient.Mailbox) -> LocalizedStringKey {
        switch folder {
        case .inbox: "Inbox"
        case .archive: "Archive"
        case .sent: "Sent"
        }
    }

    private func mailboxAccount(_ model: SelfHostedInbox) -> some View {
        let profile = activeProfile.flatMap { instanceStore.profile($0.id) }
        return Text(verbatim: profile.map(connectionLabel) ?? username)
            .font(.caption)
            .foregroundStyle(FlareMailDesign.secondaryText)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .accessibilityValue(Text(verbatim: model.origin.url.absoluteString))
            .accessibilityIdentifier("mailbox-account")
    }

    @ViewBuilder
    private func contextualMailboxFilter(_ model: SelfHostedInbox) -> some View {
        #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
        if model.folder == .inbox {
            Menu {
                ForEach(IdentityMail.Category.allCases, id: \.self) { category in
                    Button(categoryTitle(category)) {
                        guard model.folder == .inbox, category != model.filter.category else { return }
                        let selection = model.filter.withCategory(category)
                        closeReader()
                        Task { await model.changeFilter(selection, in: .inbox) }
                    }
                }
            } label: {
                Label(categoryTitle(model.filter.category), systemImage: "line.3.horizontal.decrease.circle")
                    .labelStyle(.titleAndIcon)
                    .frame(minWidth: 44, minHeight: 44)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Category")
            .accessibilityValue(Text(categoryTitle(model.filter.category)))
            .accessibilityIdentifier("inbox-category")
        } else if model.folder == .archive && model.activeSearch.isEmpty && model.filter == .all {
            Button {
                presentBrowser(.verifiedArchive)
            } label: {
                Label("Full messages", systemImage: "doc.text.magnifyingglass")
                    .frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
            .disabled(editorPresentationBusy)
            .accessibilityIdentifier("verified-collection-open")
        }
        #endif
    }

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private func presentBrowser(_ browser: DrawerBrowser) {
        guard !editorPresentationBusy, model?.status == .ready else { return }
        browserPresentationActive = true
        drawerBrowser = browser
        if folderDrawerOpen { setFolderDrawer(false) }
    }

    private func drawerBrowserButton(_ browser: DrawerBrowser, title: LocalizedStringKey, icon: String) -> some View {
        Button {
            presentBrowser(browser)
        } label: {
            Label(title, systemImage: icon)
                .foregroundStyle(FlareMailDesign.primaryText)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("drawer-\(browser.id)")
        .disabled(editorPresentationBusy)
    }
    #endif

    private func setFolderDrawer(_ open: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            folderDrawerOpen = open
        }
        if !open { folderMenuFocused = true }
    }

    private func folderDrawer(_ model: SelfHostedInbox) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture { setFolderDrawer(false) }
                    .accessibilityHidden(true)
                ScrollView {
                    VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.md) {
                        HStack {
                            Text("Mailbox").font(.title2.bold())
                                .accessibilityAddTraits(.isHeader)
                            Spacer()
                            Button {
                                setFolderDrawer(false)
                            } label: {
                                Label("Close", systemImage: "xmark")
                                    .labelStyle(.iconOnly)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityIdentifier("close-mailbox-drawer")
                            .accessibilityFocused($folderDrawerFocused)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            if !username.isEmpty {
                                let profile = activeProfile.flatMap { instanceStore.profile($0.id) }
                                let name = profile.map(connectionLabel) ?? username
                                Text(verbatim: profile?.nickname.isEmpty == false ? name + " · " + username : name)
                                    .font(.subheadline.weight(.medium))
                            }
                            Text(verbatim: model.origin.url.absoluteString)
                                .font(.caption)
                                .foregroundStyle(FlareMailDesign.secondaryText)
                                .textSelection(.enabled)
                                .accessibilityIdentifier("drawer-server-origin")
                            Button {
                                endConnection(model)
                            } label: {
                                Label("Back to connections", systemImage: "rectangle.portrait.and.arrow.right")
                                    .frame(minHeight: 44, alignment: .leading)
                            }
                            .disabled(signingOut)
                            .accessibilityIdentifier("drawer-connections")
                        }
                        ForEach([ReadOnlyClient.Mailbox.inbox, .archive, .sent], id: \.self) { folder in
                            Button {
                                guard self.model === model, model.reader != nil else {
                                    setFolderDrawer(false)
                                    return
                                }
                                setFolderDrawer(false)
                                guard folder != model.folder else { return }
                                closeReader()
                                Task { await model.show(folder) }
                            } label: {
                                HStack {
                                    Label(folderLabel(folder), systemImage: folder == .inbox ? "tray" :
                                            folder == .archive ? "archivebox" : "paperplane")
                                    Spacer(minLength: 8)
                                    if folder == .inbox, let unread = model.inboxUnreadCount, unread > 0 {
                                        Text(verbatim: unread.formatted())
                                            .font(.caption.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(FlareMailDesign.secondaryText)
                                            .accessibilityHidden(true)
                                    }
                                    if folder == model.folder { Image(systemName: "checkmark") }
                                }
                                .foregroundStyle(FlareMailDesign.primaryText)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(folder == model.folder ? FlareMailDesign.selectedSurface : .clear,
                                            in: RoundedRectangle(cornerRadius: 12))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(folder == model.folder ? .isSelected : [])
                            .accessibilityValue(mailboxUnreadAccessibilityValue(folder: folder, model: model))
                        }
                        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                        drawerBrowserButton(.trash, title: "View Trash", icon: "trash")
                        drawerBrowserButton(.starred, title: "All starred", icon: "star")
                        drawerBrowserButton(.labels, title: "Labels", icon: "tag")
                        drawerBrowserButton(.counts, title: "Mail by identity", icon: "person.crop.rectangle")
                        drawerBrowserButton(.notices, title: "Delivery issues", icon: "exclamationmark.bubble")
                        drawerBrowserButton(.organize, title: "Organize mail", icon: "checklist")
                        #endif
                        Divider().accessibilityHidden(true)
                        Text("Workspaces").font(.caption.weight(.semibold))
                            .foregroundStyle(FlareMailDesign.secondaryText)
                            .accessibilityAddTraits(.isHeader)
                        drawerWorkspaceShortcut(model, tab: .drafts, title: "Drafts",
                                                icon: "doc.text", identifier: "drawer-drafts")
                        drawerWorkspaceShortcut(model, tab: .settings, title: "Settings",
                                                icon: "gearshape", identifier: "drawer-settings")
                    }
                    .padding(FlareMailDesign.Spacing.lg)
                }
                .frame(width: min(proxy.size.width * 0.88, 360))
                .frame(maxHeight: .infinity)
                .background(FlareMailDesign.surface)
                .accessibilityIdentifier("mailbox-drawer")
                .onAppear { folderDrawerFocused = true }
                .accessibilityAction(.escape) { setFolderDrawer(false) }
            }
        }
    }

    private func mailboxUnreadAccessibilityValue(folder: ReadOnlyClient.Mailbox, model: SelfHostedInbox) -> Text {
        guard folder == .inbox, let count = model.inboxUnreadCount else { return Text(verbatim: "") }
        return Text("\(count) unread")
    }

    private func drawerWorkspaceShortcut(
        _ model: SelfHostedInbox, tab: WorkspaceTab, title: LocalizedStringKey,
        icon: String, identifier: String
    ) -> some View {
        Button {
            guard self.model === model, model.reader != nil else {
                setFolderDrawer(false)
                return
            }
            setFolderDrawer(false)
            workspaceTab = tab
        } label: {
            HStack {
                Label(title, systemImage: icon)
                Spacer(minLength: 8)
            }
            .foregroundStyle(FlareMailDesign.primaryText)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func filterPicker(_ model: SelfHostedInbox) -> some View {
        let picker = Picker("Message filter", selection: Binding(
            get: { model.filter.subset }, set: { subset in
                guard subset != model.filter.subset else { return }
                #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
                let selection = subset.withCategory(model.filter.category)
                #else
                let selection = subset
                #endif
                closeReader()
                let folder = model.folder
                Task { await model.changeFilter(selection, in: folder) }
            }
        )) {
            Text("All messages").tag(ReadOnlyClient.MailboxFilter.all)
            if model.folder == .sent {
                Text("Needs attention").tag(ReadOnlyClient.MailboxFilter.attention)
                #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
                ForEach(SentMetadata.Status.allCases, id: \.self) { status in
                    if let filter = ReadOnlyClient.MailboxFilter(rawValue: status.rawValue) {
                        Text(sentDeliveryStatusLabel(status)).tag(filter)
                    }
                }
                #endif
            } else {
                Text("Unread").tag(ReadOnlyClient.MailboxFilter.unread)
                Text("Starred").tag(ReadOnlyClient.MailboxFilter.starred)
            }
        }
        // A native menu with an explicitly sized label avoids the shorter
        // Picker button's measured touch region without sacrificing its
        // system selection/checkmark semantics.
        Menu {
            picker.pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Text(mailboxFilterTitle(model.filter.subset))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .frame(minWidth: 44, minHeight: FlareMailDesign.Spacing.minimumHitTarget)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Message filter")
        .accessibilityValue(Text(mailboxFilterTitle(model.filter.subset)))
        .accessibilityIdentifier("mailbox-filter")
    }

    private func mailboxFilterTitle(_ subset: ReadOnlyClient.MailboxFilter) -> LocalizedStringKey {
        if subset == .unread { return "Unread" }
        if subset == .starred { return "Starred" }
        if subset == .attention { return "Needs attention" }
        #if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
        if let status = SentMetadata.Status(rawValue: subset.rawValue) {
            return sentDeliveryStatusLabel(status)
        }
        #endif
        return "All messages"
    }

    private var searchFieldPicker: some View {
        Picker("Search field", selection: $searchFieldChoice) {
            Text("All fields").tag(SearchChoice.quick(.query))
            Text("From").tag(SearchChoice.quick(.from))
            Text("To").tag(SearchChoice.quick(.to))
            Text("Subject").tag(SearchChoice.quick(.subject))
            Text("Advanced search").tag(SearchChoice.advanced)
        }
        .pickerStyle(.menu)
        .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
        .accessibilityIdentifier("mail-search-field")
        .onChange(of: searchFieldChoice) { _, _ in editingCriteria = true }
    }

    private func searchField(_ model: SelfHostedInbox) -> some View {
        HStack(spacing: FlareMailDesign.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(FlareMailDesign.secondaryText)
                .accessibilityHidden(true)
            TextField("Search this mailbox", text: $searchDraft, prompt:
                Text("Search this mailbox").foregroundStyle(FlareMailDesign.mutedText))
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { search(model) }
        }
        .padding(.horizontal, FlareMailDesign.Spacing.md)
        .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
        .background(FlareMailDesign.subtleSurface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func searchActions(_ model: SelfHostedInbox) -> some View {
        HStack(spacing: FlareMailDesign.Spacing.sm) {
            Button {
                search(model)
            } label: {
                Text("Search")
                    .frame(minWidth: FlareMailDesign.Spacing.minimumHitTarget,
                           minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                    .contentShape(Rectangle())
            }
            .disabled(pendingQuery == nil)
            if !searchDraft.isEmpty || !model.activeSearch.isEmpty || searchFieldChoice == .advanced || !criteria.isEmpty {
                Button {
                    resetSearchDraft()
                    search(model)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(FlareMailDesign.secondaryText)
                        .frame(minWidth: FlareMailDesign.Spacing.minimumHitTarget,
                               minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear search")
            }
        }
        .buttonStyle(.borderless)
    }

    private func scopedSummary(_ route: ReaderRoute) -> ReadOnlyClient.Summary? {
        guard !signingOut, model === route.model, route.model.reader === route.reader,
              route.model.canOpenCurrentFolder, route.model.folder == route.folder,
              route.model.activeSearch == route.query, route.model.filter == route.filter,
              let page = route.reader.page, page.folder == route.folder
        else { return nil }
        return page.messages.first { $0.id == route.rowID }
    }

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private var automaticReadScope: AutomaticReadScope? {
        guard scenePhase == .active, workspaceTab == .mail, !folderDrawerOpen, !signingOut,
              !showFixtureChoices, !editorPresentationBusy,
              let route = readerRoute, route.model.automaticReadEnabled, route.model.binaryExport == nil,
              route.model.showsFixtureTriage, route.folder == .inbox,
              let row = scopedSummary(route), row.source == .inbound, !row.read,
              phase(for: route).isReady else { return nil }
        return .init(routeID: route.id, pageToken: route.reader.fixtureTriagePageToken)
    }
    #endif

    private func phase(for route: ReaderRoute) -> NativeMailReader.Phase {
        guard readerRoute?.id == route.id, scopedSummary(route) != nil else { return .unavailable }
        // Even re-opening the same row cannot reveal a retained body until
        // this particular explicit request has completed.
        if readerOpeningID == route.id { return .loading }
        guard let page = route.reader.page, let selection = route.reader.selection,
              page.messages.indices.contains(selection), page.messages[selection].id == route.rowID
        else { return .unavailable }
        if case .loading = route.reader.state { return .loading }
        guard case .ready = route.reader.state, let body = route.reader.body else { return .unavailable }
        return .ready(body: body, envelope: route.reader.envelopeRecipient,
                      attachments: route.reader.attachments, omitted: route.reader.hasOmittedAttachments,
                      recipients: route.reader.recipientMetadata, technical: route.reader.technicalDetails)
    }

    private func openReader(
        _ model: SelfHostedInbox, reader: OfflineReadPresentation, rowID: String,
        folder: ReadOnlyClient.Mailbox, query: String, filter: ReadOnlyClient.MailboxFilter
    ) {
        if let current = readerRoute {
            guard splitsMail else { return }
            // Re-selecting the active row is not a new request. A different
            // explicit row gets a fresh identity and supersedes the old body.
            if current.model === model, current.reader === reader, current.rowID == rowID,
               current.folder == folder, current.query == query, current.filter == filter {
                return
            }
        }
        let route = ReaderRoute(model: model, reader: reader, rowID: rowID,
                                folder: folder, query: query, filter: filter)
        guard scopedSummary(route) != nil else { return }
        searchFocused = false
        readerOpeningID = route.id
        readerRoute = route
        Task {
            guard readerRoute?.id == route.id, scopedSummary(route) != nil else { return }
            await model.open(messageID: rowID, in: folder, expectedSearch: query,
                             expectedFilter: filter)
            guard readerRoute?.id == route.id else { return }
            readerOpeningID = nil
            if scopedSummary(route) == nil { closeReader() }
        }
    }

    private func fileContext(for route: ReaderRoute) -> NativeMailReader.Files? {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        let token = route.reader.fixtureTriagePageToken
        guard phase(for: route).isReady, route.folder == .inbox, route.query.isEmpty,
              route.reader.attachments.indices.contains(where: {
                  route.model.canCheckInboundFile($0, rowID: route.rowID, pageToken: token) ||
                  route.model.inboxExport($0,rowID:route.rowID,pageToken:token) != nil
              }) else { return nil }
        return .init(model: route.model, page: token) {
            readerRoute?.id == route.id && phase(for: route).isReady &&
                route.reader.fixtureTriagePageToken == token && scenePhase == .active
        }
        #else
        return nil
        #endif
    }

    private func formatting(for route: ReaderRoute) -> NativeMailReader.Formatting? {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        let token = route.reader.fixtureTriagePageToken, scope = route.model.formattingScope
        func current() -> Bool {
            scenePhase == .active && workspaceTab == .mail && !folderDrawerOpen && !editorPresentationBusy &&
            !showFixtureChoices && route.model.binaryExport == nil && readerRoute?.id == route.id &&
            route.model.formattingScope == scope && route.reader.fixtureTriagePageToken == token &&
            route.reader.offersFormatting && phase(for: route).isReady &&
            scopedSummary(route)?.source == .inbound && route.query.isEmpty
        }
        guard current() else { return nil }
        return .init(token: .init(route: route.id, page: token, scope: scope), load: {
            guard current(), !Task.isCancelled else { return nil }
            let text = await route.model.formattedText(rowID: route.rowID, pageToken: token)
            guard current(), !Task.isCancelled else { return nil }
            return text
        }, document: {
            guard current(), !Task.isCancelled else { return nil }
            let document = await route.model.inlineDocument(rowID: route.rowID, page: token)
            return current() && !Task.isCancelled ? document : nil
        }, image: { document, index in
            guard current(), !Task.isCancelled else { return nil }
            let raster = await route.model.inlineImage(document, index: index)
            return current() && !Task.isCancelled ? raster : nil
        })
        #else
        return nil
        #endif
    }

    @ViewBuilder
    private func readerWorkspace(_ route: ReaderRoute, close: (() -> Void)? = nil) -> some View {
        if readerRoute?.id != route.id {
            // Native Back/retirement may retain the outgoing destination
            // briefly during animation. Do not flash stale body or an error.
            FlareMailDesign.surface
                .navigationTitle("Message")
                .navigationBarTitleDisplayMode(.inline)
        } else if let row = scopedSummary(route) {
            let presentation = phase(for: route)
            #if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            let replyUnavailable = replyFailureIsVisible(route.model)
            #else
            let replyUnavailable = false
            #endif
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            let labelPage = route.reader.fixtureTriagePageToken
            #endif
            NativeMailReader(summary: row, origin: route.model.origin.url.absoluteString,
                             phase: presentation, replyUnavailable: replyUnavailable, close: close,
                             files: fileContext(for: route), formatting: formatting(for: route)) { labelID in
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                guard readerRoute?.id == route.id, scopedSummary(route) != nil,
                      let link = route.model.messageLabelLink(labelID, rowID: row.id, pageToken: labelPage)
                else { return }
                presentBrowser(.messageLabel(link))
                #endif
            }
                .navigationTitle("Message")
                .navigationBarTitleDisplayMode(.inline)
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                .safeAreaInset(edge: .bottom) {
                    if route.model.fixtureTriageStatus == .pending {
                        Text("Updating message…").font(.caption).padding(8).background(FlareMailDesign.surface)
                    } else if route.model.automaticReadNeedsRefresh(rowID: row.id) {
                        VStack {
                            Text("Read status was not confirmed. Refresh before changing it; the earlier server request may still finish.")
                                .font(.caption)
                            Button("Refresh mailbox") {
                                closeReader()
                                Task { await route.model.refreshAfterUnconfirmedRead(rowID: row.id) }
                            }
                        }.padding(8).background(FlareMailDesign.surface)
                    } else if route.model.fixtureTriageStatus == .unconfirmed {
                        Text("Update not confirmed. No automatic retry.").font(.caption).padding(8).background(FlareMailDesign.surface)
                    }
                }
                #endif
                #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
                .toolbar {
                    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                    let replyPage = route.reader.fixtureTriagePageToken, grant = route.model.mailboxSwipeConsentToken
                    if presentation.isReady, !editorPresentationBusy,
                       route.model.canStartReaderReply(rowID:route.rowID,page:replyPage,grant:grant) {
                        ToolbarItem(placement:.primaryAction) {
                            Button {
                                guard readerRoute?.id == route.id, scenePhase == .active, !editorPresentationBusy,
                                      route.model.canStartReaderReply(rowID:route.rowID,page:replyPage,grant:grant) else { return }
                                let window = route.model.composition.windowID
                                let opening = CompositionOpening(id:window,row:nil,initialMode:.reply,
                                    readerReply:.init(rowID:route.rowID,page:replyPage,grant:grant))
                                readerReplyEditor = .init(id:window,routeID:route.id,model:route.model,opening:opening)
                            } label: { Label("Reply",systemImage:"arrowshape.turn.up.left") }
                            .accessibilityIdentifier("mail-reader-reply")
                        }
                    }
                    #endif
                    if presentation.isReady, row.source == .inbound,
                       route.model.showsFixtureTriage || (route.model.showsArchiveRestore && row.starred != nil) {
                        ToolbarItem(placement: .primaryAction) {
                            fixtureTriageMenu(route.model, reader: route.reader, row: row,
                                              query: route.query, filter: route.filter)
                        }
                    }
                }
                #endif
        } else {
            ContentUnavailableView("Message unavailable", systemImage: "envelope")
                .navigationTitle("Message")
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let close {
                        HStack {
                            Spacer()
                            NativeReaderCloseButton(action: close)
                        }
                        .padding(.horizontal, FlareMailDesign.Spacing.xl)
                        .padding(.vertical, FlareMailDesign.Spacing.xs)
                        .background(FlareMailDesign.surface)
                    }
                }
        }
    }

    #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
    @ViewBuilder private func fixtureChoiceButtons(_ target: FixtureTriageChoice) -> some View {
            if target.folder == .archive {
                if target.model.archiveRestoreNeedsRefresh(rowID: target.rowID) {
                    Button("Refresh mailbox") {
                        pendingFixtureChoice = nil
                        guard isCurrentTriageChoice(target) else { return }
                        closeReader()
                        Task { await target.model.refreshAfterUnconfirmedRestore(rowID: target.rowID,
                            query: target.query, filter: target.filter, pageToken: target.token) }
                    }
                } else {
                    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                    labelAction(target)
                    if target.canChangeArchiveFlags, let starred = target.starred {
                        Button(target.read ? LocalizedStringKey("Mark as unread") : LocalizedStringKey("Mark as read")) {
                            runFixtureChoice(target.read ? .unread : .read, target: target)
                        }
                        Button(starred ? LocalizedStringKey("Remove star") : LocalizedStringKey("Star message")) {
                            runFixtureChoice(starred ? .unstar : .star, target: target)
                        }
                    }
                    #endif
                    Button("Move to Inbox") { runFixtureChoice(.unarchive, target: target) }
                }
            } else {
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            if target.model.automaticReadNeedsRefresh(rowID: target.rowID) {
                Button("Refresh mailbox") {
                    pendingFixtureChoice = nil
                    closeReader()
                    Task { await target.model.refreshAfterUnconfirmedRead(rowID: target.rowID) }
                }
            } else {
            Button(target.read ? LocalizedStringKey("Mark as unread") : LocalizedStringKey("Mark as read")) {
                runFixtureChoice(target.read ? .unread : .read, target: target)
            }
            labelAction(target)
            if !target.read, target.model.hasUnconfirmedAutomaticRead(rowID: target.rowID) {
                Button("Mark as unread") { runFixtureChoice(.unread, target: target) }
            }
            if let starred = target.starred {
                Button(starred ? LocalizedStringKey("Remove star") : LocalizedStringKey("Star message")) {
                    runFixtureChoice(starred ? .unstar : .star, target: target)
                }
            }
            #if FLAREMAIL_INTERNAL_OUTBOUND
            Button("Reply to this message") { startInternalReply(target) }
                .disabled(editorPresentationBusy)
            #endif
            Button("Archive message", role: .destructive) { runFixtureChoice(.archive, target: target) }
            }
            #else
            Button(target.read ? fixtureLabel("Mark test message unread") : fixtureLabel("Mark test message read")) {
                runFixtureChoice(target.read ? .unread : .read, target: target)
            }
            Button(fixtureLabel("Star test message")) { runFixtureChoice(.star, target: target) }
            Button(fixtureLabel("Unstar test message")) { runFixtureChoice(.unstar, target: target) }
            Button(fixtureLabel("Archive test message")) { runFixtureChoice(.archive, target: target) }
            #endif
            }
            Button("Cancel", role: .cancel) { pendingFixtureChoice = nil }
    }

    private func reviewedSubject(_ raw: String) -> String {
        let clean = String(String.UnicodeScalarView(raw.unicodeScalars.prefix(160).map { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return " "
            default: return scalar
            }
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? String(localized: "(no subject)") : clean
    }

    private var triageDialogTitle: LocalizedStringKey {
        if pendingFixtureChoice?.folder == .archive {
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            return "Change this archived message?"
            #else
            return "Move this message to Inbox?"
            #endif
        }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        return "Change this Inbox message?"
        #else
        return fixtureLabel("Test message actions")
        #endif
    }

    private var triageActionLabel: LocalizedStringKey {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        "Message actions"
        #else
        fixtureLabel("Test actions")
        #endif
    }

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private func currentSwipeTriage(_ choice: MailSwipeAction, target: FixtureTriageChoice)
        -> ReadOnlyClient.TriageAction? {
        guard scenePhase == .active, workspaceTab == .mail, !folderDrawerOpen,
              !editorPresentationBusy, isCurrentTriageChoice(target),
              let grant = target.swipeConsent else { return nil }
        return target.model.mailboxSwipeTriage(choice, rowID: target.rowID, query: target.query,
                                               filter: target.filter, pageToken: target.token,
                                               consentToken: grant)
    }

    @ViewBuilder private func swipeConfirmation(_ choice: MailSwipeAction, target: FixtureTriageChoice) -> some View {
        if let action = currentSwipeTriage(choice, target: target) {
            Button(choice.title) {
                guard currentSwipeTriage(choice, target: target) == action else {
                    pendingFixtureChoice = nil
                    return
                }
                runFixtureChoice(action, target: target)
            }
        }
        Button("Cancel", role: .cancel) { pendingFixtureChoice = nil }
    }

    @ViewBuilder private func mailboxSwipeButton(
        _ choice: MailSwipeAction, model: SelfHostedInbox, reader: OfflineReadPresentation,
        row: ReadOnlyClient.Summary, query: String, filter: ReadOnlyClient.MailboxFilter
    ) -> some View {
        let target = FixtureTriageChoice(model: model, rowID: row.id, folder: model.folder,
            read: row.read, starred: row.starred, canChangeArchiveFlags: row.canEditArchiveFlags,
            subject: row.subject, query: query, filter: filter, token: reader.fixtureTriagePageToken,
            requestedSwipe: choice, swipeConsent: model.mailboxSwipeConsentToken)
        if currentSwipeTriage(choice, target: target) != nil {
            Button {
                guard !showFixtureChoices, currentSwipeTriage(choice, target: target) != nil else { return }
                pendingFixtureChoice = target
                showFixtureChoices = true
            } label: {
                Label(choice.title, systemImage: choice.symbol)
            }
            .tint(choice.tint)
            .accessibilityIdentifier("mail-swipe-" + choice.rawValue)
        }
    }
    #endif

    private func fixtureTriageMenu(
        _ model: SelfHostedInbox, reader: OfflineReadPresentation, row: ReadOnlyClient.Summary,
        query: String, filter: ReadOnlyClient.MailboxFilter
    ) -> some View {
        Button {
            pendingFixtureChoice = .init(model: model, rowID: row.id, folder: model.folder, read: row.read, starred: row.starred,
                                         canChangeArchiveFlags: row.canEditArchiveFlags,
                                         subject: row.subject, query: query, filter: filter,
                                         token: reader.fixtureTriagePageToken)
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            pendingFixtureChoice?.review = model.prepareLabelReview(rowID: row.id, pageToken: reader.fixtureTriagePageToken)
            pendingFixtureChoice?.sender = row.fromEmail
            #endif
            showFixtureChoices = true
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.body)
                .foregroundStyle(FlareMailDesign.action)
                .frame(minWidth: FlareMailDesign.Spacing.minimumHitTarget,
                       minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(triageActionLabel))
        .buttonStyle(.borderless)
        .accessibilityIdentifier("triage-menu-\(row.id)")
        .disabled(model.fixtureTriageStatus == .pending)
    }

    private func isCurrentTriageChoice(_ target: FixtureTriageChoice) -> Bool {
        self.model === target.model && target.model.folder == target.folder &&
        target.model.activeSearch == target.query && target.model.filter == target.filter &&
        target.model.reader?.fixtureTriagePageToken == target.token
    }

    private func runFixtureChoice(_ action: ReadOnlyClient.TriageAction, target: FixtureTriageChoice) {
        pendingFixtureChoice = nil
        guard isCurrentTriageChoice(target) else { return }
        if let route = readerRoute, route.model === target.model, route.rowID == target.rowID,
           route.folder == target.folder, route.query == target.query, route.filter == target.filter {
            // The existing mutation refresh invalidates the old detail.
            // Return to the scoped list to show the actual update outcome.
            closeReader()
        }
        Task {
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            if let choice = target.requestedSwipe, currentSwipeTriage(choice, target: target) != action { return }
            #endif
            if action == .unarchive && target.folder == .archive {
                await target.model.restoreArchivedMessage(rowID: target.rowID, query: target.query,
                    filter: target.filter, pageToken: target.token)
            } else if target.folder == .archive {
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                await target.model.changeArchiveFlag(action, rowID: target.rowID, query: target.query,
                    filter: target.filter, pageToken: target.token)
                #endif
            } else if target.folder == .inbox {
                await target.model.triageFixture(action, rowID: target.rowID, query: target.query,
                    filter: target.filter, pageToken: target.token)
            }
        }
    }
    #endif

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    @ViewBuilder private func labelAction(_ target: FixtureTriageChoice) -> some View {
        if target.model.labelNeedsRefresh(rowID: target.rowID) {
            Button("Refresh mailbox") {
                pendingFixtureChoice = nil
                guard isCurrentTriageChoice(target) else { return }
                closeReader()
                Task { await target.model.search(target.query, in: target.folder) }
            }
        } else if target.review != nil {
            Button("Change labels") {
                pendingFixtureChoice = nil
                guard !editorPresentationBusy, isCurrentTriageChoice(target) else { return }
                browserPresentationActive = true
                editingLabels = target
            }
            .disabled(editorPresentationBusy)
        }
    }

    // One root-owned editor route or asynchronous preparation at a time,
    // even after the user switches tabs while preparing a draft or reply.
    private var editorPresentationBusy: Bool {
        if drawerBrowser != nil || editingLabels != nil || summaryTarget != nil || browserPresentationActive || readerReplyEditor != nil || manualComposeAfterReply != nil { return true }
        let draftBusy = signingOut || openingDraft || draftEditor != nil
        #if FLAREMAIL_INTERNAL_OUTBOUND
        return draftBusy || preparingReply || outboundEditor != nil
        #else
        return draftBusy
        #endif
    }

    #if FLAREMAIL_INTERNAL_OUTBOUND
    private func startNewOutbound(_ model: SelfHostedInbox) {
        guard !editorPresentationBusy, self.model === model, model.reader != nil,
              model.mailboxEditsEnabled else { return }
        outboundEditor = .init(model: model, reply: nil)
    }

    private func currentReplyFeedbackScope(_ model: SelfHostedInbox, rowID: String) -> ReplyFeedbackScope? {
        guard !signingOut, self.model === model, model.showsFixtureTriage,
              let reader = model.reader, let page = reader.page, page.folder == .inbox,
              page.messages.contains(where: { $0.id == rowID && $0.source == .inbound })
        else { return nil }
        if let route = readerRoute {
            guard route.model === model, route.reader === reader, route.rowID == rowID,
                  scopedSummary(route) != nil else { return nil }
        }
        return .init(connection: ObjectIdentifier(model), rowID: rowID, query: model.activeSearch,
                     filter: model.filter, pageToken: reader.fixtureTriagePageToken,
                     readerRouteID: readerRoute?.id)
    }

    private func replyFailureIsVisible(_ model: SelfHostedInbox) -> Bool {
        guard let failure = replyFailure else { return false }
        return failure.retainedIfCurrent(currentReplyFeedbackScope(model, rowID: failure.rowID)) != nil
    }

    private func startInternalReply(_ target: FixtureTriageChoice) {
        pendingFixtureChoice = nil
        guard !editorPresentationBusy, self.model === target.model, target.model.reader != nil else { return }
        // A reply chosen from another visible list row must not leave
        // the previous reader as the active feedback presentation.
        if let route = readerRoute, route.rowID != target.rowID {
            closeReader()
        }
        let scope = ReplyFeedbackScope(
            connection: ObjectIdentifier(target.model), rowID: target.rowID,
            query: target.query, filter: target.filter, pageToken: target.token,
            readerRouteID: readerRoute?.id
        )
        preparingReply = true
        replyFailure = nil
        Task {
            defer { preparingReply = false }
            do {
                let plan = try await target.model.replyPlan(rowID: target.rowID, query: target.query,
                                                            filter: target.filter, pageToken: target.token)
                guard !signingOut, model === target.model, target.model.reader != nil,
                      draftEditor == nil, outboundEditor == nil else { return }
                outboundEditor = .init(model: target.model, reply: plan)
            } catch {
                replyFailure = scope.retainedIfCurrent(currentReplyFeedbackScope(target.model, rowID: target.rowID))
            }
        }
    }

    #endif

    private func openInternalDraft(_ model: SelfHostedInbox) {
        guard !editorPresentationBusy, self.model === model, model.reader != nil, model.mailboxEditsEnabled else { return }
        #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--fixture-composition") {
            draftEditor = .init(model:model,id:model.creation.windowID)
            return
        }
        openingDraft = true
        draftStartUnavailable = false
        Task {
            defer { openingDraft = false }
            do {
                let id = try await model.beginPlainTextDraft()
                guard !signingOut, self.model === model, model.reader != nil else {
                    await model.closePlainTextDraft(editor: id)
                    return
                }
                draftEditor = .init(model: model, id: id)
            } catch {
                if !signingOut, self.model === model { draftStartUnavailable = model.reader != nil }
            }
        }
        #else
        draftEditor = .init(model:model,id:model.creation.windowID)
        #endif
    }
    #endif

    private func feedbackRow(_ title: LocalizedStringKey, symbol: String, tone: Color) -> some View {
        HStack(alignment: .top, spacing: FlareMailDesign.Spacing.sm) {
            Image(systemName: symbol)
                .foregroundStyle(tone)
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(FlareMailDesign.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func status(_ status: SelfHostedInbox.Status) -> some View {
        switch status {
        case .connecting: ProgressView("Connecting…")
        case .disconnected:
            feedbackRow("Disconnected", symbol: "info.circle", tone: FlareMailDesign.secondaryText)
        case .ready: EmptyView()
        case .wrongCredentials:
            feedbackRow("The server rejected the account or password.",
                        symbol: "exclamationmark.circle", tone: FlareMailDesign.warning)
        case .unsupported:
            feedbackRow("This server does not support ordinary account sign-in.",
                        symbol: "exclamationmark.circle", tone: FlareMailDesign.warning)
        case .rateLimited:
            feedbackRow("Too many attempts. Wait before trying again.",
                        symbol: "clock", tone: FlareMailDesign.warning)
        case .unavailable:
            feedbackRow("Cannot open the inbox. Check the server address and try again.",
                        symbol: "exclamationmark.circle", tone: FlareMailDesign.warning)
        case .localLogoutRemoteUnconfirmed:
            feedbackRow("Signed out locally. The server did not confirm logout.",
                        symbol: "exclamationmark.triangle", tone: FlareMailDesign.warning)
        }
    }

    private func search(_ model: SelfHostedInbox) {
        searchFocused = false
        guard !signingOut, self.model === model,
              let query = pendingQuery else { return }
        if searchFieldChoice == .advanced { editingCriteria = false }
        closeReader()
        let folder = model.folder
        Task { await model.search(query, in: folder) }
    }

    private func reviewAddress() {
        connectionField = nil
        password = ""
        rememberPassword = false
        badAddress = false
        do { reviewedOrigin = try SelfHostedOrigin(address) }
        catch { badAddress = true }
    }

    private func connect() {
        guard !signingOut, model == nil, let origin = reviewedOrigin,
              InstanceProfile.validUsername(username), !password.isEmpty else { return }
        if let selectedProfileID {
            guard selectedCredentialRevision == instanceStore.credentialRevision(for: selectedProfileID) else {
                password = ""
                rememberPassword = false
                selectedCredentialRevision = instanceStore.credentialRevision(for: selectedProfileID)
                return
            }
            guard let selected = instanceStore.profile(selectedProfileID),
                  selected.origin == origin.url.absoluteString,
                  selected.username.utf8.elementsEqual(username.utf8) else {
                returnToConnections()
                return
            }
        }
        let enteredPassword = password
        let enteredUsername = username
        connectionField = nil
        password = ""
        badAddress = false
        remoteLogoutUnconfirmed = false
        do {
#if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && FLAREMAIL_INTERNAL_FEATURE && DEBUG
            let connection = try SelfHostedInbox.expiredDraftUIFixture(origin: origin)
#elseif FLAREMAIL_SELF_HOSTED_UI_TEST
            let connection = try SelfHostedInbox.fixture(origin: origin)
#else
            let connection = try SelfHostedInbox(origin: origin)
#endif
            model = connection
            let enteredRemember = rememberPassword
            let existingID = selectedProfileID ?? profiles.first(where: {
                $0.origin == origin.url.absoluteString && $0.username.utf8.elementsEqual(enteredUsername.utf8)
            })?.id
            let enteredRevision = existingID.flatMap { instanceStore.credentialRevision(for: $0) }
            Task {
                await connection.signIn(username: enteredUsername, password: enteredPassword) {
                    guard profilesEnabled, self.model === connection, !signingOut, connection.status == .ready else { return }
                    if let existingID, instanceStore.profile(existingID) == nil {
                        endConnection(connection)
                        return
                    }
                    do {
                        activeProfile = try instanceStore.remember(origin: origin, username: enteredUsername,
                            expectedID: existingID, password: enteredRemember ? enteredPassword : nil,
                            forgetPassword: !enteredRemember, expectedCredentialRevision: enteredRevision)
                    } catch InstanceDirectory.Failure.staleCredentialIntent {
                        // Sign-in was explicit, but revocation or a newer save
                        // wins over any pending credential persistence.
                        activeProfile = instanceStore.directory.profiles.first {
                            $0.origin == origin.url.absoluteString && $0.username.utf8.elementsEqual(enteredUsername.utf8)
                        }
                    } catch {
                        profileStorageWarning = true
                        // Metadata may have succeeded before Keychain storage failed.
                        activeProfile = instanceStore.directory.profiles.first {
                            $0.origin == origin.url.absoluteString && $0.username.utf8.elementsEqual(enteredUsername.utf8)
                        }
                    }
                }
            }
        } catch {
            badAddress = true
        }
    }
}
#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
#if FLAREMAIL_INTERNAL_OUTBOUND
#if FLAREMAIL_OUTBOUND_EDITOR_UI_TEST && DEBUG && targetEnvironment(simulator)
struct SyntheticOutboundEditor: View {
    @State private var model: SelfHostedInbox?
    var body: some View {
        if let model {
            InternalOutboundEditorView(model: model, reply: nil)
        } else {
            ProgressView().task { model = try? await SelfHostedInbox.editorFixture() }
        }
    }
}
#endif

private struct InternalOutboundEditorView: View {
    let model: SelfHostedInbox
    let reply: InternalOutboundReply?
    @State private var filingEditor = UUID()
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [InternalOutboundSender] = []
    @State private var selected = ""
    @State private var to = ""
    @State private var cc = ""
    @State private var bcc = ""
    @State private var subject = ""
    @State private var text = ""
    @State private var review: InternalOutboundReview?
    @State private var state: OutboundEditorPresentationPhase = .editing
    @State private var showClose = false
    @State private var copied = false
    @State private var loadingSenders = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable { case to, cc, bcc, subject, body }
    private var recipientsValid: Bool {
        InternalOutboundReview.validRecipients(to: to, cc: cc, bcc: bcc)
    }
    private var busy: Bool { state == .reviewing || state == .submitting }
    private var canEdit: Bool { state == .editing }
    private var sender: InternalOutboundSender? { choices.first { $0.id == selected } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: (review?.origin ?? model.origin.url).absoluteString)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(FlareMailDesign.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Plain text only. No attachments.")
                        .font(FlareMailDesign.Typography.metadata)
                        .foregroundStyle(FlareMailDesign.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text("Server")
                }
                .listRowBackground(FlareMailDesign.surface)
                status
                if let review {
                    readback(review)
                } else if state == .retired || state == .uncertain {
                    recovery
                } else {
                    fields
                }
            }
            .scrollContentBackground(.hidden)
            .background(FlareMailDesign.canvas)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(reply == nil ? Text("Plain-text message") : Text("Reply"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showClose = true }.disabled(busy)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                }
            }
            .alert("Discard this local editor?", isPresented: $showClose) {
                Button("Discard and close", role: .destructive) { clear(); dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
            .interactiveDismissDisabled()
            .onAppear { model.setFilingEditor(filingEditor, active: true) }
            .onDisappear { model.setFilingEditor(filingEditor, active: false) }
            .task { await load() }
            .onChange(of: model.reader != nil) { _, active in
                if !active && state != .accepted && state != .acceptedWithCleanupWarning {
                    focusedField = nil
                    state = .retired
                    review = nil
                    clearRecipients()
                }
            }
        }
    }

    private func recipientField(_ title: LocalizedStringKey, _ binding: Binding<String>, _ field: Field,
                                id: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(FlareMailDesign.secondaryText)
                .accessibilityHidden(true)
            TextField("", text: binding)
                .accessibilityLabel(Text(title))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .disabled(!canEdit || reply != nil)
                .focused($focusedField, equals: field)
                .accessibilityIdentifier(id)
        }
    }

    private var fields: some View {
        Group {
            Section {
                Picker("Managed From", selection: $selected) {
                    Text("Choose a sender").tag("")
                    ForEach(choices) { choice in Text(verbatim: choice.email).tag(choice.id) }
                }
                .disabled(!canEdit || reply != nil)
                .accessibilityIdentifier("outbound-sender")
                recipientField("To", $to, .to, id: "outbound-to")
                if reply == nil {
                    recipientField("Cc", $cc, .cc, id: "outbound-cc")
                    recipientField("Bcc", $bcc, .bcc, id: "outbound-bcc")
                    if !recipientsValid && !(to.isEmpty && cc.isEmpty && bcc.isEmpty) {
                        Text("Check for missing, invalid or repeated addresses across To, Cc and Bcc.")
                            .font(FlareMailDesign.Typography.metadata)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(FlareMailDesign.danger)
                            .accessibilityIdentifier("outbound-recipient-error")
                    }
                }
            } header: {
                Text("Addresses")
            } footer: {
                if reply == nil {
                    Text("Choose a managed sender. Separate up to 50 unique email addresses with commas or semicolons. To is required.")
                        .foregroundStyle(FlareMailDesign.secondaryText)
                } else {
                    Text("The sender and recipient of this reply are fixed by the verified message.")
                        .foregroundStyle(FlareMailDesign.secondaryText)
                }
            }
            .listRowBackground(FlareMailDesign.surface)
            Section("Subject") {
                TextField("Subject", text: $subject).disabled(!canEdit || reply != nil)
                    .focused($focusedField, equals: .subject)
            }
            .listRowBackground(FlareMailDesign.surface)
            Section("Message body") {
                TextEditor(text: $text)
                    .frame(minHeight: 144)
                    .scrollContentBackground(.hidden)
                    .disabled(!canEdit)
                    .focused($focusedField, equals: .body)
                    .accessibilityLabel("Message body")
            }
            .listRowBackground(FlareMailDesign.surface)
            Section {
                Button(action: prepare) {
                    FlareMailPrimaryActionLabel("Review message before sending")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canEdit || sender == nil || !recipientsValid || subject.isEmpty || text.isEmpty)
            }
            .listRowBackground(FlareMailDesign.surface)
        }
    }

    private func reviewedValue(_ title: LocalizedStringKey, value: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
            Text(title)
                .font(FlareMailDesign.Typography.metadata)
                .foregroundStyle(FlareMailDesign.secondaryText)
            Text(verbatim: value)
                .foregroundStyle(FlareMailDesign.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier)
        }
    }

    private func readback(_ review: InternalOutboundReview) -> some View {
        Group {
            Section("Final message") {
                reviewedValue("From", value: review.from, identifier: "reviewed-outbound-from")
                reviewedValue("To", value: review.to.replacingOccurrences(of: ", ", with: "\n"),
                              identifier: "reviewed-outbound-to")
                if !review.cc.isEmpty {
                    reviewedValue("Cc", value: review.cc.replacingOccurrences(of: ", ", with: "\n"),
                                  identifier: "reviewed-outbound-cc")
                }
                if !review.bcc.isEmpty {
                    reviewedValue("Bcc", value: review.bcc.replacingOccurrences(of: ", ", with: "\n"),
                                  identifier: "reviewed-outbound-bcc")
                }
                reviewedValue("Subject", value: review.subject, identifier: "reviewed-outbound-subject")
                Text(verbatim: review.body)
                    .foregroundStyle(FlareMailDesign.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("reviewed-outbound-body")
            }
            .listRowBackground(FlareMailDesign.surface)
            Section {
                Button(role: .destructive, action: { send(review) }) {
                    Label("Send confirmed message", systemImage: "paperplane")
                        .frame(maxWidth: .infinity, minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                        .contentShape(Rectangle())
                }
                .disabled(state != .reviewing)
                Button("Back to editing") { abandon() }.disabled(state != .reviewing)
            }
            .listRowBackground(FlareMailDesign.surface)
        }
    }

    private var recovery: some View {
        Section("Original text on this device") {
            reviewedValue("Subject", value: subject, identifier: "retained-outbound-subject")
            reviewedValue("Message body", value: text, identifier: "retained-outbound-body")
            Button("Copy message text") {
                UIPasteboard.general.setItems([["public.utf8-plain-text": subject + "\n\n" + text]],
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                copied = true
            }
            if copied {
                DraftFeedback("Copied to this device for five minutes.", symbol: "checkmark.circle",
                              tone: FlareMailDesign.success)
            }
        }
        .listRowBackground(FlareMailDesign.surface)
    }

    @State private var preflightFailed = false

    @ViewBuilder private var status: some View {
        if preflightFailed {
            Section {
                DraftFeedback("Setup or message check failed. Nothing was submitted.",
                              symbol: "exclamationmark.circle", tone: FlareMailDesign.danger)
            }
            .listRowBackground(FlareMailDesign.surface)
        }
        let feedback = state.feedback(hasFrozenReview: review != nil, loadingSenders: loadingSenders)
        if feedback != .none {
            Section("Message status") {
                switch feedback {
                case .none: EmptyView()
                case .loadingSenders: ProgressView("Checking managed senders…")
                case .checking: ProgressView("Checking message before review…")
                case .reviewReady:
                    DraftFeedback("Review the exact message below before confirming. This message has not been submitted.",
                                  symbol: "checkmark.shield", tone: FlareMailDesign.secondaryText)
                case .submitting: ProgressView("Submitting reviewed message…")
                case .accepted:
                    DraftFeedback("Server accepted the message. Delivery is not confirmed.",
                                  symbol: "checkmark.circle", tone: FlareMailDesign.success)
                case .acceptedWithCleanupWarning:
                    DraftFeedback("Server accepted the message. Delivery is not confirmed. Local send bookkeeping could not be verified. Do not send this message again.",
                                  symbol: "exclamationmark.triangle", tone: FlareMailDesign.warning)
                case .uncertain:
                    DraftFeedback("Sending is paused for this server. Check Sent for an earlier submission. Signing in again does not clear an unresolved send, and there is no reset in this build.",
                                  symbol: "lock", tone: FlareMailDesign.warning)
                case .retired:
                    DraftFeedback("Session ended. No automatic resend. Copy the original text or discard this editor.",
                                  symbol: "lock", tone: FlareMailDesign.warning)
                }
            }
            .listRowBackground(FlareMailDesign.surface)
        }
    }

    private func load() async {
        guard state == .editing, choices.isEmpty else { return }
        loadingSenders = true
        defer { loadingSenders = false }
        do {
            let senders = try await model.senderChoices()
            guard model.reader != nil else { state = .retired; return }
            choices = senders
            if let reply {
                selected = senders.first(where: { $0.id == reply.senderID })?.id ?? ""
                to = reply.recipient
                subject = reply.subject
            }
        } catch { if model.reader == nil { state = .retired } else { preflightFailed = true } }
    }

    private func prepare() {
        guard let sender, canEdit else { return }
        focusedField = nil
        let snapshot = (to: to, cc: cc, bcc: bcc, subject: subject, body: text)
        state = .reviewing
        preflightFailed = false
        Task {
            do {
                let prepared = try await model.prepareOutboundReview(sender: sender, to: snapshot.to,
                    cc: snapshot.cc, bcc: snapshot.bcc, subject: snapshot.subject, body: snapshot.body, reply: reply)
                guard model.reader != nil else { state = .retired; return }
                review = prepared
            } catch InternalOutboundReviewFailure.pendingReconciliation {
                state = .uncertain
            } catch {
                state = model.reader != nil ? .editing : .retired
                preflightFailed = state == .editing
            }
        }
    }

    private func send(_ confirmation: InternalOutboundReview) {
        guard state == .reviewing, review == confirmation else { return }
        state = .submitting
        Task {
            let result = await model.submitOutboundReview(confirmation)
            review = nil
            if result != .rejected { clearRecipients() }
            switch result {
            case .accepted: state = .accepted
            case .acceptedWithCleanupWarning: state = .acceptedWithCleanupWarning
            case .rejected: state = .editing; preflightFailed = true
            case .uncertain: state = .uncertain
            case .retired: state = .retired
            }
        }
    }

    private func abandon() {
        if let review { Task { await model.abandonOutboundReview(review) } }
        review = nil
        state = .editing
    }

    private func clearRecipients() {
        to = ""
        cc = ""
        bcc = ""
    }

    private func clear() {
        clearRecipients()
        if let review { Task { await model.abandonOutboundReview(review) } }
        review = nil
        subject = ""
        text = ""
    }
}

#endif

private struct NewDraftSheet: View {
    let model: SelfHostedInbox
    let windowID: UUID
    @State private var closing = false
    @State private var adoptedEditor: CompositionOpening?
    private var current: Bool { !closing && model.creation.windowID == windowID }

    private func clearEditor() {
        closing = true
        focused = false
        reveal = false
        invalid = false
        discard = false
        input = DraftCreation.Fields()
        if let adoptedEditor { model.closeComposition(windowID:adoptedEditor.id) }
        model.closeCreation(windowID:windowID)
    }

    private func close() {
        guard !closing else { return }
        clearEditor()
        dismiss()
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var input = DraftCreation.Fields()
    @State private var reveal = false
    @State private var invalid = false
    @State private var discard = false
    @FocusState private var focused: Bool

    private var state: DraftCreation { model.creation }
    private var dirty: Bool {
        !input.subject.isEmpty || !input.body.isEmpty || !input.to.isEmpty || !input.cc.isEmpty || !input.bcc.isEmpty
    }

    var body: some View {
        ZStack {
            if let opening = adoptedEditor {
                CompositionPanel(model:model,opening:opening)
            } else { draftForm }
        }
        .onDisappear { clearEditor() }
    }

    private var draftForm: some View {
        NavigationStack {
            Form {
                if !closing && scene == .active {
                    DisclosureGroup("Technical details") {
                        Text(verbatim:model.origin.url.absoluteString).font(.footnote)
                    }
                    if !current || !model.mailboxEditsEnabled || model.status != .ready {
                        Text("Session ended. Local text will be discarded when you close.")
                        Text(verbatim:input.subject).accessibilityIdentifier("create-retired-subject")
                        Text(verbatim:input.body).accessibilityIdentifier("create-retired-body")
                        reviewPeople("To",input.to)
                        reviewPeople("Cc",input.cc)
                        if !input.bcc.isEmpty {
                            Toggle("Show Bcc",isOn:$reveal)
                            if reveal { reviewPeople("Bcc",input.bcc) }
                        }
                    } else {
                        creationContent
                    }
                }
            }
            .privacySensitive()
            .navigationTitle("New plain-text draft")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { creationToolbar }
            .alert("Discard local changes?",isPresented:$discard) {
                Button("Discard",role:.destructive) { close() }
                Button("Cancel",role:.cancel) {}
            }
            .alert("Check sender, recipient addresses, duplicates and text limits.",isPresented:$invalid) {
                Button("OK") {}
            }
        }
        .interactiveDismissDisabled()
        .task { if current { await model.openCreation() } }
        .onChange(of:scene) { _, phase in
            reveal = false
            guard current else { return }
            if phase != .active {
                focused = false
                model.suspendCreation()
                input.senderID = ""
            } else if state.phase == .idle { Task { if current { await model.openCreation() } } }
        }
        .onChange(of:model.mailboxEditsEnabled) { _, _ in reveal = false }
    }

    // Receipt success is followed by a read-only exact reselect within this
    // same user-initiated compose flow, not a second create or another sheet.
    private func continueWithCreatedDraft() async {
        guard current, scene == .active, state.phase == .committed else { return }
        let editor = model.composition.windowID
        guard await model.adoptCreatedDraft(creationWindowID:windowID,editorWindowID:editor) else { return }
        guard !closing, scene == .active, model.composition.windowID == editor,
              model.composition.isAdoptedDraft else {
            model.closeComposition(windowID:editor)
            return
        }
        reveal = false
        focused = false
        input = DraftCreation.Fields()
        adoptedEditor = .init(id:editor,row:nil,adopted:true)
    }

    @ViewBuilder private var creationContent: some View {
        switch state.phase {
        case .idle, .busy: ProgressView()
        case .editing: editor
        case .review:
            if let review = state.review { summary(review) }
        case .unknown:
            Text("Creation unconfirmed. Check the receipt only. Closing discards local text but keeps the pending operation.")
                .accessibilityIdentifier("create-unknown")
            Button("Check creation receipt") { Task { if current { await model.lookupCreation(); await continueWithCreatedDraft() } } }
                .accessibilityIdentifier("create-check")
            #if FLAREMAIL_REAL_V2
            Button("Check durable creation record") {
                Task {
                    guard current, scene == .active else { return }
                    let before = input
                    let ownOriginal = state.matchesOwnPendingInput(before)
                    let committed = await model.lookupDurableCreation()
                    guard current, scene == .active, committed, state.phase == .priorCommitted else { return }
                    // A prior window's reservation may have blocked this
                    // editor's unsent local text. Never discard it merely
                    // because that other operation is durably committed.
                    if ownOriginal && input.matchesExactly(before) { input = DraftCreation.Fields() }
                    reveal = false; focused = false
                }
            }.accessibilityIdentifier("create-durable-check")
            if state.durableRecord == .unavailable { DurableCreationRecordStatus(.unavailable) }
            #endif
        case .blocked:
            Text("Another window changed the pending operation. Check the original window. This text is still local.")
            if !state.reservedHere { refresh }
        case .priorCommitted:
            #if FLAREMAIL_REAL_V2
            if let record = state.durableRecord, record != .unavailable {
                DurableCreationRecordStatus(record)
                if let id = state.receiptID {
                    DisclosureGroup("Receipt details") { Text(verbatim:id).font(.caption.monospaced()) }
                }
                if dirty {
                    Text("Your unsaved message is separate from this recovered creation. Review it as a new draft only if you intend to create it.")
                        .accessibilityIdentifier("create-durable-local-preserved")
                    Button("Resume unsaved draft") {
                        Task {
                            guard current, scene == .active else { return }
                            await model.openCreation()
                            // Keep text and all recipient roles. The fresh
                            // sender directory alone determines whether the
                            // existing selection can still be used.
                            if current, state.phase == .editing,
                               !state.senders.contains(where:{ $0.id == input.senderID }) {
                                input.senderID = ""
                            }
                        }
                    }.accessibilityIdentifier("create-durable-resume")
                }
            } else { priorCreationContent }
            #else
            priorCreationContent
            #endif
        case .unavailable:
            Text("Cannot verify draft creation. Check the server and sender before reviewing again.")
            refresh
        case .committed:
            Text("Draft creation confirmed. Check current contents under Mail by identity with the original sender.")
                .accessibilityIdentifier("create-saved")
            if let id = state.receiptID {
                DisclosureGroup("Receipt details") { Text(verbatim:id).font(.caption.monospaced()) }
            }
            Button("Check current draft version") { Task { if current { await model.checkCreatedVersion() } } }
                .disabled(state.checking)
            if let matches = state.currentVersion {
                if matches { Text("The current draft matches the creation version.") }
                else { Text("Current version unavailable or changed.") }
            }
        }
    }

    @ViewBuilder private var priorCreationContent: some View {
        Text("A previous creation was confirmed. This window did not submit its text.")
            .accessibilityIdentifier("create-prior")
        if let id = state.receiptID {
            DisclosureGroup("Receipt details") { Text(verbatim:id).font(.caption.monospaced()) }
        }
        refresh
    }

    private var refresh: some View {
        Button("Refresh senders") {
            input.senderID = ""
            Task { if current { await model.openCreation() } }
        }
    }

    @ToolbarContentBuilder private var creationToolbar: some ToolbarContent {
        ToolbarItem(placement:.cancellationAction) {
            Button("Close") {
                focused = false
                if dirty && (!current || state.phase != .committed) { discard = true } else { close() }
            }.disabled(closing || (current && state.phase == .busy))
        }
        ToolbarItem(placement:.confirmationAction) {
            if current && state.phase == .editing {
                Button("Review") {
                    focused = false
                    reveal = false
                    if current { invalid = !model.reviewCreation(input) }
                }.disabled(input.senderID.isEmpty).accessibilityIdentifier("create-review")
            }
        }
    }

    @ViewBuilder private var editor: some View {
        Section("From") {
            ForEach(state.senders) { sender in
                Button {
                    input.senderID = sender.id
                } label: {
                    Label(sender.email,systemImage:input.senderID == sender.id ? "checkmark.circle.fill" : "circle")
                }.accessibilityIdentifier("create-from-\(sender.id)")
            }
        }
        Section("Subject") {
            TextField("Subject",text:$input.subject).focused($focused).accessibilityIdentifier("create-subject")
        }
        Section("Body") {
            TextEditor(text:$input.body).frame(minHeight:110).focused($focused)
                .accessibilityLabel("Body").accessibilityIdentifier("create-body")
        }
        group("To",$input.to)
        group("Cc",$input.cc)
        Toggle("Show Bcc",isOn:$reveal)
        if reveal { group("Bcc",$input.bcc,blind:true) }
    }

    private func group(_ title: LocalizedStringKey, _ values: Binding<[Composition.Person]>, blind: Bool = false) -> some View {
        Section(title) {
            ForEach(values.wrappedValue.indices,id:\.self) { i in
                let person = Binding<Composition.Person>(
                    get: { values.wrappedValue.indices.contains(i) ? values.wrappedValue[i] : .init() },
                    set: { if values.wrappedValue.indices.contains(i) { values.wrappedValue[i] = $0 } })
                VStack {
                    TextField("Display name",text:person.name).focused($focused)
                    TextField("Email address",text:person.email).focused($focused)
                        .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        #if FLAREMAIL_REAL_V2
                        .accessibilityIdentifier(blind ? "create-bcc-email" : "create-email")
                        #endif
                    Button("Remove recipient") {
                        focused = false
                        if values.wrappedValue.indices.contains(i) { values.wrappedValue.remove(at:i) }
                    }.buttonStyle(.borderless)
                }
            }
            Button("Add recipient") { values.wrappedValue.append(.init()) }
                .accessibilityIdentifier(blind ? "create-bcc-add" : "create-recipient-add")
                .disabled(input.to.count + input.cc.count + input.bcc.count >= 50)
        }
    }

    private func reviewPeople(_ title: LocalizedStringKey, _ people: [Composition.Person]) -> some View {
        Section(title) {
            if people.isEmpty { Text("None") }
            ForEach(people.indices,id:\.self) { i in
                if !people[i].name.isEmpty { Text(verbatim:people[i].name) }
                Text(verbatim:people[i].email)
            }
        }
    }

    @ViewBuilder private func summary(_ review: DraftCreation.Review) -> some View {
        Button("Back to editing") { reveal = false; if current { model.editCreation() } }.accessibilityIdentifier("create-edit")
        Section("From") {
            Text(verbatim:review.sender.name)
            Text(verbatim:review.sender.email)
        }
        reviewPeople("To",review.fields.to)
        reviewPeople("Cc",review.fields.cc)
        if !review.fields.bcc.isEmpty {
            Toggle("Show Bcc",isOn:$reveal)
            if reveal { reviewPeople("Bcc",review.fields.bcc) }
        }
        Section("Subject") { Text(verbatim:review.fields.subject) }
        Section("Body") { Text(verbatim:review.fields.body) }
        Button("Create draft without sending") {
            reveal = false
            Task { if current { await model.confirmCreation(review.id); await continueWithCreatedDraft() } }
        }.accessibilityIdentifier("create-confirm")
    }
}

private struct InternalPlainTextDraftView: View {
    let model: SelfHostedInbox
    let editor: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var subject = ""
    @State private var bodyText = ""
    @State private var state: State = .editing
    @State private var prompt: Prompt?
    @State private var showingPrompt = false
    @State private var copied = false
    @FocusState private var focusedField: DraftField?

    private enum DraftField: Hashable { case subject, body }
    private enum State { case editing, saving, reloading, saved, conflict, rejected, uncertain, retired }
    private enum Prompt { case save, replace, close }
    private var busy: Bool { state == .saving || state == .reloading }
    private var editable: Bool { !busy && state != .retired }
    private var size: DraftInputSizePresentation { .init(subject: subject, body: bodyText) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: model.origin.url.absoluteString)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(FlareMailDesign.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("draft-editor-origin")
                    Text("Plain-text draft only. This does not send mail or add recipients or attachments.")
                        .font(FlareMailDesign.Typography.metadata)
                        .foregroundStyle(FlareMailDesign.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text("Server")
                }
                .listRowBackground(FlareMailDesign.surface)
                if state == .retired {
                    // Recovery stays ahead of potentially long retained text.
                    // The original local-only Copy action and lifetime are unchanged.
                    Section {
                        status
                    }
                    .listRowBackground(FlareMailDesign.surface)
                }
                Section {
                    if state == .retired {
                        Text(verbatim: subject).accessibilityIdentifier("retired-draft-subject")
                    } else {
                        TextField("Subject", text: $subject).disabled(!editable)
                            .focused($focusedField, equals: .subject)
                    }
                } header: {
                    Text("Subject")
                } footer: {
                    DraftByteCounter(used: size.subjectBytes, limit: DraftInputSizePresentation.subjectLimit,
                                     identifier: "draft-subject-byte-count")
                }
                .listRowBackground(FlareMailDesign.surface)
                Section {
                    if state == .retired {
                        Text(verbatim: bodyText).accessibilityIdentifier("retired-draft-body")
                    } else {
                        TextEditor(text: $bodyText)
                            .frame(minHeight: 144)
                            .scrollContentBackground(.hidden)
                            .disabled(!editable)
                            .focused($focusedField, equals: .body)
                            .accessibilityLabel("Draft body")
                    }
                } header: {
                    Text("Draft body")
                } footer: {
                    DraftByteCounter(used: size.bodyBytes, limit: DraftInputSizePresentation.bodyLimit,
                                     identifier: "draft-body-byte-count")
                }
                .listRowBackground(FlareMailDesign.surface)
                Section {
                    Button(action: { ask(.save) }) {
                        FlareMailPrimaryActionLabel("Save draft")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!editable || state == .saved || state == .conflict || state == .uncertain ||
                              (subject.isEmpty && bodyText.isEmpty) || !size.fits)
                    if state != .retired { status }
                }
                .listRowBackground(FlareMailDesign.surface)
            }
            .scrollContentBackground(.hidden)
            .background(FlareMailDesign.canvas)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Plain-text draft")
            .onChange(of: model.reader != nil) { _, active in
                if !active { retireEditor() }
            }
            .onChange(of: subject) { if state == .saved || state == .rejected { state = .editing } }
            .onChange(of: bodyText) { if state == .saved || state == .rejected { state = .editing } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { ask(.close) }.disabled(busy) }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                        .accessibilityIdentifier("draft-keyboard-done")
                }
            }
            .alert(title, isPresented: $showingPrompt) {
                switch prompt {
                case .save: Button("Save to this server", action: save)
                case .replace: Button("Replace with server draft", role: .destructive, action: reload)
                case .close: Button("Close editor", role: .destructive) {
                    subject = ""
                    bodyText = ""
                    dismiss()
                }
                case nil: EmptyView()
                }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text(verbatim: model.origin.url.absoluteString)
            }
            .interactiveDismissDisabled()
            .onDisappear { Task { await model.closePlainTextDraft(editor: editor) } }
        }
    }

    @ViewBuilder private var status: some View {
        switch state {
        case .editing: EmptyView()
        case .saving: ProgressView("Saving draft…")
        case .reloading: ProgressView("Reloading server draft…")
        case .saved: DraftFeedback("Draft saved. No mail was sent.", symbol: "checkmark.circle", tone: FlareMailDesign.success)
        case .conflict:
            DraftFeedback("A newer draft exists. Your edits remain here.", symbol: "exclamationmark.triangle", tone: FlareMailDesign.warning)
            Button("Reload server draft") { ask(.replace) }
        case .rejected: DraftFeedback("Check subject and body before saving.", symbol: "exclamationmark.circle", tone: FlareMailDesign.danger)
        case .uncertain: DraftFeedback("Save not confirmed. Check the draft on this server before trying again.", symbol: "exclamationmark.triangle", tone: FlareMailDesign.warning)
        case .retired:
            DraftFeedback("Session ended. Your text is still here. Copy it or close the editor; this draft cannot be saved again.", symbol: "lock", tone: FlareMailDesign.warning)
            Button("Copy draft text") {
                UIPasteboard.general.setItems(
                    [["public.utf8-plain-text": subject + "\n\n" + bodyText]],
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)]
                )
                copied = true
            }
            if copied { DraftFeedback("Copied to this device for five minutes.", symbol: "checkmark.circle", tone: FlareMailDesign.success) }
        }
    }

    private var title: LocalizedStringKey {
        switch prompt {
        case .save: "Save draft to this server?"
        case .replace: "Replace your unsaved text with the newer draft?"
        case .close: "Close and discard unsaved changes?"
        case nil: ""
        }
    }

    private func retireEditor() {
        focusedField = nil
        state = .retired
        showingPrompt = false
        prompt = nil
    }

    private func ask(_ confirmation: Prompt) { prompt = confirmation; showingPrompt = true }

    private func save() {
        let snapshot = (subject, bodyText)
        state = .saving
        Task {
            let outcome = await model.savePlainTextDraft(editor: editor, subject: snapshot.0, body: snapshot.1)
            guard model.reader != nil else { retireEditor(); return }
            switch outcome {
            case .saved: state = .saved
            case .conflict: state = .conflict
            case .rejected: state = .rejected
            case .uncertain: state = .uncertain
            case .retired: state = .retired
            }
        }
    }

    private func reload() {
        state = .reloading
        Task {
            do {
                let draft = try await model.reloadPlainTextDraft(editor: editor)
                guard model.reader != nil else { retireEditor(); return }
                subject = draft.0
                bodyText = draft.1
                state = .saved
            } catch {
                if model.reader == nil { retireEditor() }
                else { state = .conflict }
            }
        }
    }
}
#endif

#if FLAREMAIL_SELF_HOSTED_UI_TEST
#if FLAREMAIL_LOOPBACK_DRAFT_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
private struct SaveDraftPracticeView: View {
    private enum State: Equatable { case editing, saving, saved, conflict, reloading, uncertain }
    @Environment(\.dismiss) private var dismiss
    @State private var practice = try? DraftSavePractice()
    @State private var subject = "Synthetic draft"
    @State private var bodyText = ""
    @State private var state = State.editing
    @State private var showReload = false
    @State private var showClose = false
    @FocusState private var focusedField: DraftField?
    private enum DraftField: Hashable { case subject, body }
    private var busy: Bool { state == .saving || state == .reloading }
    private var size: DraftInputSizePresentation { .init(subject: subject, body: bodyText) }

    private var saveControls: some View {
        Group {
            Button(action: save) {
                FlareMailPrimaryActionLabel(fixtureLabel("Save test draft"))
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || state == .saved || state == .conflict || state == .uncertain || !size.fits)
            statusView
        }
    }

    @ViewBuilder private var statusView: some View {
        switch state {
        case .editing: EmptyView()
        case .saving: ProgressView(fixtureLabel("Saving test draft…"))
        case .saved: DraftFeedback(fixtureLabel("Test draft saved in memory."), symbol: "checkmark.circle", tone: FlareMailDesign.success)
        case .conflict:
            DraftFeedback(fixtureLabel("A newer test draft exists. Your text is still here."), symbol: "exclamationmark.triangle", tone: FlareMailDesign.warning)
            Button(fixtureLabel("Reload newer test draft")) { showReload = true }
        case .reloading: ProgressView(fixtureLabel("Reloading test draft…"))
        case .uncertain: DraftFeedback("Save could not be confirmed. No automatic retry.", symbol: "exclamationmark.triangle", tone: FlareMailDesign.warning)
        }
    }

    private func save() {
        guard let practice else { state = .uncertain; return }
        let snapshot = (subject, bodyText)
        state = .saving
        Task {
            switch await practice.save(subject: snapshot.0, body: snapshot.1) {
            case .saved: state = .saved
            case .conflict: state = .conflict
            case .uncertain: state = .uncertain
            }
        }
    }

    private func reload() {
        guard let practice else { return }
        state = .reloading
        Task {
            do {
                let updated = try await practice.reload()
                subject = updated.subject
                bodyText = updated.body
                state = .editing
            } catch { state = .conflict }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DraftFeedback(fixtureLabel("Synthetic test only. Saves are in memory and never sent."),
                                  symbol: "testtube.2", tone: FlareMailDesign.secondaryText)
                }
                .listRowBackground(FlareMailDesign.surface)
                Section {
                    TextField("Subject", text: $subject).disabled(busy)
                        .focused($focusedField, equals: .subject)
                } header: {
                    Text("Subject")
                } footer: {
                    DraftByteCounter(used: size.subjectBytes, limit: DraftInputSizePresentation.subjectLimit,
                                     identifier: "draft-subject-byte-count")
                }
                .listRowBackground(FlareMailDesign.surface)
                Section {
                    TextField("Draft body", text: $bodyText).disabled(busy)
                        .focused($focusedField, equals: .body)
                } header: {
                    Text("Draft body")
                } footer: {
                    DraftByteCounter(used: size.bodyBytes, limit: DraftInputSizePresentation.bodyLimit,
                                     identifier: "draft-body-byte-count")
                }
                .listRowBackground(FlareMailDesign.surface)
                Section { saveControls }
                    .listRowBackground(FlareMailDesign.surface)
            }
            .scrollContentBackground(.hidden)
            .background(FlareMailDesign.canvas)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(fixtureLabel("Save Draft Practice"))
            .onChange(of: subject) { if state == .saved { state = .editing } }
            .onChange(of: bodyText) { if state == .saved { state = .editing } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showClose = true }.disabled(busy)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                        .accessibilityIdentifier("draft-keyboard-done")
                }
            }
            .alert(fixtureLabel("Replace your current text with the newer test draft?"), isPresented: $showReload) {
                Button("Replace with newer text", role: .destructive, action: reload)
                Button("Keep my text", role: .cancel) {}
            }
            .confirmationDialog(fixtureLabel("Discard this disposable test draft?"), isPresented: $showClose, titleVisibility: .visible) {
                Button(fixtureLabel("Discard test draft"), role: .destructive) {
                    if let practice { Task { await practice.retire() } }
                    dismiss()
                }
                Button("Keep editing", role: .cancel) {}
            }
            .interactiveDismissDisabled()
        }
    }
}
#endif

private struct OfflineDraftPracticeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft = OfflineComposeDraft()
    @State private var issues: [OfflineComposeDraft.Issue]?
    @State private var discard = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(fixtureLabel("Practice with synthetic data only. Nothing is saved or sent."))
                    LabeledContent("From", value: "reader@demo.example")
                    recipient("To", value: $draft.to)
                    recipient("Cc", value: $draft.cc)
                    recipient("Bcc", value: $draft.bcc)
                    TextField("Subject", text: $draft.subject)
                    TextEditor(text: $draft.body)
                        .frame(minHeight: 100)
                        .accessibilityLabel("Plain-text message")
                }
                Section {
                    Button("Check draft fields") { issues = draft.issues() }
                    if let issues {
                        if issues.isEmpty {
                            Text(fixtureLabel("No field errors. This practice draft has not been saved or sent."))
                        } else {
                            ForEach(issues, id: \.self) { Text(message($0)) }
                        }
                    }
                }
            }
            .navigationTitle(fixtureLabel("Practice draft"))
            .onChange(of: draft) { issues = nil }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if [draft.to, draft.cc, draft.bcc, draft.subject, draft.body].allSatisfy(\.isEmpty) {
                            dismiss()
                        } else {
                            discard = true
                        }
                    }
                }
            }
            .confirmationDialog(fixtureLabel("Discard this practice draft?"), isPresented: $discard, titleVisibility: .visible) {
                Button("Discard draft", role: .destructive) {
                    draft = OfflineComposeDraft()
                    dismiss()
                }
                Button("Keep editing", role: .cancel) {}
            }
            .interactiveDismissDisabled()
        }
    }

    private func recipient(_ title: String, value: Binding<String>) -> some View {
        TextField(LocalizedStringKey(title), text: value)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityIdentifier("practice-\(title.lowercased())")
    }

    private func message(_ issue: OfflineComposeDraft.Issue) -> LocalizedStringKey {
        switch issue {
        case .invalidTo: "Enter valid bare email addresses in To."
        case .invalidCc: "Enter valid bare email addresses in Cc."
        case .invalidBcc: "Enter valid bare email addresses in Bcc."
        case .tooManyRecipients: "Use at most 50 unique recipients."
        case .invalidSubject: "The subject has an invalid line break or exceeds 998 bytes."
        case .bodyTooLong: "The message text exceeds 8 MiB."
        }
    }
}
#endif

#endif

#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
private struct DraftRecipientReview: View {
    let recipients: DraftRecipients
    @Environment(\.scenePhase) private var phase
    @State private var showingBlind = false

    var body: some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.sm) {
            group("To", recipients.to)
            group("Cc", recipients.cc)
            if recipients.bcc.isEmpty {
                group("Bcc", [])
            } else {
                Button {
                    guard phase == .active else { return }
                    showingBlind.toggle()
                } label: {
                    if showingBlind && phase == .active { Text("Hide Bcc") } else { Text("Show Bcc") }
                }
                .buttonStyle(.borderless)
                if showingBlind && phase == .active {
                    group("Bcc", recipients.bcc)
                        .transition(.identity)
                }
            }
        }
        .privacySensitive()
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { showingBlind = false }
        }
        .onDisappear { showingBlind = false }
    }

    private func group(_ title: LocalizedStringKey, _ values: [String]) -> some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
            Text(title).font(.caption).foregroundStyle(FlareMailDesign.secondaryText)
            if values.isEmpty {
                Text("None")
            } else {
                ForEach(values, id: \.self) { address in
                    Text(verbatim: address).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct LocalDraftStageView: View {
    let model: SelfHostedInbox
    @State var draft: LocalDraftStage
    @State private var check: LocalDraftStage.Check?
    @State private var checking: Task<Void, Never>?
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var preview: LocalDraftStage.Preview?
    @State private var review: DraftTextReview?
    @State private var reviewOpen = false
    @State private var reviewFailed = false
    @State private var operation: Task<Void, Never>?
    @State private var submittedPreview: UUID?
    @State private var discarding = false

    var body: some View {
        Group {
            if phase == .active {
                Form {
                    Section {
                        Text("Changes stay local until a confirmed save. Saving never sends mail.")
                            .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
                        if let preview {
                            Text(verbatim: preview.subject).font(.headline)
                            if preview.body.isEmpty { Text("No plain text available.") }
                            else { Text(verbatim: preview.body) }
                        } else {
                            TextField("Subject", text: $draft.subject, axis: .vertical)
                                .accessibilityIdentifier("local-draft-subject")
                            TextEditor(text: $draft.body)
                                .accessibilityLabel("Message body")
                                .frame(minHeight: 120)
                            if draft.isDirty && draft.preview == nil {
                                Text("Check text limits, leading or trailing spaces, and the subject. The subject must be named and fit 998 bytes. The body must fit 256 KiB.")
                                    .font(.footnote).foregroundStyle(FlareMailDesign.warning)
                            }
                        }
                    }
                    if let preview {
                        Section {
                            Button("Check for conflicts") {
                                check = nil
                                checking = Task {
                                    let result = await model.checkDraftChanges(preview)
                                    guard !Task.isCancelled, self.preview?.id == preview.id else { return }
                                    checking = nil
                                    check = result ?? .unverified
                                }
                            }
                            .disabled(checking != nil || operation != nil || model.textSaveStatus != .idle)
                            if checking != nil { ProgressView("Checking draft…") }
                            if let check { resultRows(check) }
                        } footer: {
                            Text("Reads the current draft and, if unchanged, checks the saved sender. Nothing is submitted.")
                        }
                    }
                    if model.textSaveStatus != .idle || (preview != nil && model.mailboxEditsEnabled) {
                        Section { saveControls }
                    }
                    Section("Saved headers") {
                        field("From", draft.fromName, draft.fromEmail)
                        field("Reply-To", "")
                        DraftRecipientReview(recipients: draft.recipients).id(preview != nil)
                        if let id = draft.messageID { field("Message ID", id) }
                        if let parent = draft.inReplyTo { field("In-Reply-To", parent) }
                        if let refs = draft.references { field("References", refs) }
                    }
                }
                .autocorrectionDisabled()
                .writingToolsBehavior(.disabled)
                .scrollDismissesKeyboard(.interactively)
                .privacySensitive()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            if model.textSaveStatus == .committed, let preview, submittedPreview == preview.id {
                                close()
                                model.closeServerDraft()
                            } else if draft.isDirty { discarding = true } else { close() }
                        }
                        .disabled(model.textSaveStatus == .pending)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if preview != nil {
                            Button("Continue editing") { clearCheck(); preview = nil }
                                .disabled(model.textSaveStatus == .pending || model.textSaveStatus == .committed)
                        } else {
                            Button("Preview changes") { preview = draft.preview }
                                .disabled(draft.preview == nil)
                        }
                    }
                }
            } else {
                Color.clear.accessibilityHidden(true)
            }
        }
        .onChange(of: preview?.id) { clearCheck() }
        .onChange(of: phase) { clearCheck() }
        .onChange(of: model.mailboxEditsEnabled) { clearCheck() }
        .onAppear { model.setFilingEditor(draft.id, active: true) }
        .onDisappear {
            model.setFilingEditor(draft.id, active: false)
            clearCheck()
        }
        .alert("Save this draft text?", isPresented: $reviewOpen, presenting: review) { frozen in
            Button("Cancel", role: .cancel) { clearCheck() }
            Button("Confirm save") {
                guard phase == .active, let preview, review?.id == frozen.id else { return }
                submittedPreview = preview.id
                review = nil
                check = nil
                operation = Task {
                    await model.confirmTextSave(frozen)
                    operation = nil
                }
            }
        } message: { frozen in
            Text(verbatim: model.origin.url.absoluteString + "\n" + frozen.originalSubject + "\n" +
                String(localized: "Update only the previewed subject and body. Recipients and sender stay unchanged."))
        }
        .alert("Discard local changes?", isPresented: $discarding) {
            Button("Keep editing", role: .cancel) {}
            Button("Discard local changes", role: .destructive) { close() }
        }
    }

    @ViewBuilder private var saveControls: some View {
        switch model.textSaveStatus {
        case .idle:
            if let preview {
                Button("Review server save") {
                    reviewFailed = false
                    check = nil
                    operation = Task {
                        let frozen = await model.prepareTextSave(preview)
                        guard !Task.isCancelled, phase == .active, self.preview?.id == preview.id else { return }
                        operation = nil
                        review = frozen
                        reviewFailed = frozen == nil
                        reviewOpen = frozen != nil
                    }
                }
                .disabled(operation != nil || checking != nil)
                if operation != nil { ProgressView() }
                if reviewFailed {
                    Text("This version or text could not be verified for saving. Your edits are still local.")
                }
            }
        case .pending:
            ProgressView("Checking save result…")
        case .committed:
            Text("The submitted version was saved. Refresh drafts before editing again.")
        case .conflict:
            Text("Save conflict. Keep your local changes or discard them and refresh drafts.")
        case .unknown:
            Text("Save unconfirmed. Check the original receipt within 24 hours before signing out. Do not resubmit.")
            Button("Check save receipt") {
                operation = Task {
                    await model.lookupTextSave()
                    operation = nil
                }
            }
            .disabled(operation != nil)
        case .expired:
            Text("Receipt expired. Save remains unconfirmed. Check the server before making further changes.")
        }
    }

    private func clearCheck() {
        model.cancelTextReview()
        operation?.cancel()
        operation = nil
        reviewOpen = false
        reviewFailed = false
        review = nil
        checking?.cancel()
        checking = nil
        check = nil
    }

    @ViewBuilder private func resultRows(_ result: LocalDraftStage.Check) -> some View {
        switch result {
        case .match:
            Text("The draft and saved sender matched when checked.")
        case .noSender:
            Text("The draft matched when checked. No sender was selected.")
        case .senderMismatch:
            Text("The saved sender has changed or is unavailable.")
        case .unverified:
            Text("Couldn’t verify this draft. Your local changes are still here.")
        case .changed(let subject, let body):
            Text("A newer draft was found.").foregroundStyle(FlareMailDesign.warning)
            switch subject {
            case .unchanged: Text("The server subject is unchanged.")
            case .serverOnly: Text("Only the server subject changed.")
            case .sameEdit: Text("The newer subject matches your edit.")
            case .diverged: Text("Both versions changed the subject differently.")
            }
            switch body {
            case .unchanged: Text("The server body is unchanged.")
            case .serverOnly: Text("Only the server body changed.")
            case .sameEdit: Text("The newer body matches your edit.")
            case .diverged: Text("Both versions changed the body differently.")
            }
        }
    }

    private func field(_ label: LocalizedStringKey, _ values: String...) -> some View {
        VStack(alignment: .leading) {
            Text(label).font(.caption).foregroundStyle(FlareMailDesign.secondaryText)
            if values.allSatisfy(\.isEmpty) { Text("None") }
            ForEach(values.indices, id: \.self) { index in
                if !values[index].isEmpty { Text(verbatim: values[index]) }
            }
        }
    }
}

private struct ServerDraftBrowser: View {
    @State private var localID: UUID?
    let model: SelfHostedInbox
    @Environment(\.scenePhase) private var draftPhase
    @Environment(\.dismiss) private var dismiss
    @State private var started = false
    @State private var request: Task<Void, Never>?

    @State private var editingSearch = false
    @State private var criteria = MailboxSearchForm()
    @State private var starredOnly = false

    private var searchForm: some View {
        Form {
            Toggle("Starred drafts only", isOn: $starredOnly)
                .accessibilityIdentifier("draft-search-starred")
            MailSearchCriteriaFields(form: $criteria)
            if criteria.invalidDates {
                Text("Choose a valid UTC day or an end date later than the start.")
                    .foregroundStyle(FlareMailDesign.warning)
            } else if !criteria.isEmpty && criteria.query == nil {
                Text("Search must fit within 200 UTF-16 code units.")
                    .foregroundStyle(FlareMailDesign.warning)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder private var searchControls: some View {
        let applied = model.draftSearch
        if applied.applied {
            VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                Text("Applied search").font(.caption).foregroundStyle(FlareMailDesign.secondaryText)
                if !applied.query.isEmpty {
                    Text(verbatim: applied.query).accessibilityIdentifier("draft-applied-query")
                }
                if applied.starredOnly {
                    Text("Starred drafts only").accessibilityIdentifier("draft-applied-star")
                }
            }
        }
        Button {
            criteria = applied.criteria
            starredOnly = applied.starredOnly
            editingSearch = true
        } label: {
            Label("Search and filter", systemImage: "magnifyingglass")
        }
        .accessibilityIdentifier("draft-search")
        if applied.applied {
            Button("Clear search") {
                request = Task { await model.resetServerDraftSearch() }
            }
            .accessibilityIdentifier("draft-search-clear")
        }
    }

    private func searchHit(_ hit: SelfHostedInbox.DraftSearchHit) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.md) {
                Text(verbatim: hit.row.subject).font(.title2.bold())
                if let date = MailSummaryTimestamp.parse(hit.row.sentAt) {
                    Text(date, format: .dateTime.year().month().day().hour().minute())
                        .font(.subheadline).foregroundStyle(FlareMailDesign.secondaryText)
                }
                Divider()
                if let text = model.draftHitText {
                    if text.isEmpty {
                        Text("No plain text available.")
                    } else {
                        Text(verbatim: text)
                            .privacySensitive()
                            .accessibilityIdentifier("draft-search-text")
                    }
                } else if model.serverDraftLoading {
                    ProgressView()
                } else if model.canVerifyDraftHit(hit) {
                    Text("Check up to 120 active matches before reading. Requires server support.")
                        .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
                    Button("Verify and read text") {
                        guard draftPhase == .active else { return }
                        request = Task { await model.verifyDraftHit(hit) }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("draft-search-verify")
                } else {
                    Text("Read-only summary. Active result unavailable. Refine your search or search again.")
                        .foregroundStyle(FlareMailDesign.secondaryText)
                        .accessibilityIdentifier("draft-search-summary-only")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    @ViewBuilder private func versionReview(_ row: ActiveDraft, token: UUID) -> some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.sm) {
            if let date = MailSummaryTimestamp.parse(row.sentAt) {
                Text(date, format: .dateTime.year().month().day().hour().minute().second())
                    .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
            }
            switch model.draftComparison {
            case .opened, .unchanged:
                if model.draftComparison == .unchanged { Text("Draft version unchanged.") }
                Button("Check for draft updates") {
                    request = Task { await model.checkDraftVersion(token: token) }
                }
                .disabled(model.serverDraftLoading)
                if model.serverDraftLoading { ProgressView() }
            case .available:
                Text("Showing the draft you opened. A newer version is available.")
                Button("View newer version") { model.switchDraftVersion(token: token) }
            case .newer:
                Text("Showing the newer draft.")
                Button("Return to opened version") { model.switchDraftVersion(token: token) }
            }
        }
        .buttonStyle(.bordered)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let localID, let stage = model.localDraftStage, stage.id == localID {
                    LocalDraftStageView(model: model, draft: stage) { self.localID = nil }.id(localID)
                } else if editingSearch {
                    searchForm
                } else if let hit = model.draftHit {
                    if draftPhase == .active { searchHit(hit).id(hit.id) }
                } else if let row = model.selectedServerDraft, let text = model.serverDraftText {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(verbatim: row.subject).font(.title2.bold())
                            if let token = model.draftCheckToken { versionReview(row, token: token) }
                            if let stage = model.localDraftStage {
                                Button("Edit locally") {
                                    guard draftPhase == .active, model.localDraftStage?.id == stage.id else { return }
                                    localID = stage.id
                                }
                                .buttonStyle(.bordered)
                            }
                            if let recipients = model.serverDraftRecipients {
                                DraftRecipientReview(recipients: recipients).id(recipients.id)
                            } else {
                                Text("Draft recipients unavailable.").foregroundStyle(FlareMailDesign.secondaryText)
                            }
                            Divider()
                            if text.isEmpty {
                                Text("No plain text available.").foregroundStyle(.secondary)
                            } else {
                                Text(verbatim: text).textSelection(.enabled)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                } else {
                    List {
                        searchControls
                        if model.serverDraftFailure {
                            Text("Draft unavailable or changed. Refresh the list.")
                        } else if started && !model.serverDraftLoading && model.serverDrafts.isEmpty {
                            if model.draftSearch.applied { Text("No matching drafts.") }
                            else { Text("No active drafts.") }
                        }
                        ForEach(model.serverDrafts) { row in
                            Button {
                                guard draftPhase == .active else { return }
                                if model.draftSearch.query.isEmpty {
                                    request = Task { await model.openServerDraft(id: row.id) }
                                } else {
                                    model.selectDraftHit(row)
                                }
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(verbatim: row.subject).font(.headline)
                                    if let date = MailSummaryTimestamp.parse(row.sentAt) {
                                        Text(date, format: .dateTime.year().month().day().hour().minute())
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .accessibilityIdentifier("server-draft-row")
                        }
                        if model.serverDraftLoading {
                            ProgressView()
                        } else if model.hasMoreDrafts {
                            Button("Load more drafts") {
                                request = Task { await model.loadServerDrafts(more: true) }
                            }
                        }
                    }
                    .disabled(model.serverDraftLoading)
                }
            }
            .navigationTitle("Server drafts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if localID != nil {
                        EmptyView()
                    } else if editingSearch {
                        Button("Cancel") { editingSearch = false }
                    } else if model.selectedServerDraft != nil || model.draftHit != nil {
                        Button("Back to drafts") {
                            request?.cancel()
                            model.closeServerDraft()
                        }
                    } else {
                        Button("Done") { dismiss() }
                    }
                }
                if editingSearch {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Search") {
                            let form = criteria
                            let starred = starredOnly
                            editingSearch = false
                            request = Task { await model.searchServerDrafts(form, starredOnly: starred) }
                        }
                        .disabled(ActiveDraft.Search(criteria, starredOnly: starredOnly) == nil)
                        .accessibilityIdentifier("draft-search-apply")
                    }
                } else if model.selectedServerDraft == nil && model.draftHit == nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Refresh drafts") {
                            request = Task { await model.loadServerDrafts() }
                        }
                        .disabled(model.serverDraftLoading)
                    }
                }
            }
        }
        .task {
            guard !started else { return }
            started = true
            await model.loadServerDrafts()
        }
        .onChange(of: model.status) { _, status in
            if status != .ready { dismiss() }
        }
        .interactiveDismissDisabled(localID != nil)
        .onChange(of: model.localDraftStage?.id) { _, current in
            if current != localID { localID = nil }
        }
        .onChange(of: draftPhase) { _, phase in
            if phase != .active && localID == nil {
                request?.cancel()
                model.closeServerDraft()
            }
        }
        .onDisappear {
            request?.cancel()
            model.clearServerDrafts()
        }
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
private struct SentTextSection: View {
    let model: SelfHostedInbox
    let details: SentMetadata
    let pageToken: UUID
    @State private var request: UUID?
    @State private var content: SentMessageContent?
    @State private var failed = false

    var body: some View {
        Section("Message body") {
            VStack(alignment: .leading) {
                if let content {
                    let text = content.text
                    if text.isEmpty {
                        Text("This message has no plain text.")
                    } else {
                        Text(verbatim: text)
                            .accessibilityIdentifier("sent-plain-text")
                    }
                    if !details.isSearchResult {
                        if let files = content.attachments {
                            if !files.isEmpty {
                                SentAttachmentReview(model: model, details: details, pageToken: pageToken,
                                                     content: content, files: files)
                            }
                        } else {
                            Text("Attachment details unavailable.").foregroundStyle(FlareMailDesign.secondaryText)
                        }
                    }
                } else if request != nil && !failed {
                    ProgressView()
                } else if details.isSearchResult && (failed || !model.canVerifySentSearch(details, pageToken: pageToken)) {
                    Text("Read-only summary. Active result unavailable. Refine your search or search again.")
                        .foregroundStyle(FlareMailDesign.secondaryText)
                        .accessibilityIdentifier("sent-search-summary-only")
                } else if failed {
                    Text("Could not verify this message. Refresh Sent and try again.")
                } else if details.isSearchResult {
                    Text("Check up to 120 active matches before reading. Requires server support.")
                        .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
                    Button("Verify and read text") { request = UUID() }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("sent-show-text")
                } else {
                    Button("Show plain text") { request = UUID() }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("sent-show-text")
                }
            }
            .task(id: request) {
                guard let stamp = request else { return }
                let result = await model.sentContent(details, pageToken: pageToken)
                guard !Task.isCancelled, request == stamp else { return }
                content = result
                failed = result == nil
            }
            .onDisappear {
                request = nil
                content = nil
                failed = false
            }
        }
        .listRowBackground(FlareMailDesign.surface)
    }
}

private struct SentAttachmentReview: View {
    let model: SelfHostedInbox
    let details: SentMetadata
    let pageToken: UUID
    let content: SentMessageContent
    let files: [SentAttachmentSummary]
    @Environment(\.scenePhase) private var phase
    @State private var selection: SentFileSelection?
    @State private var selectedIndex: Int?
    @State private var request: Task<Void, Never>?
    @State private var verified: String?
    @State private var failed = false
    @State private var showing = false

    var body: some View {
        Button {
            reset()
            showing.toggle()
        } label: {
            if showing { Text("Hide attachment details") } else { Text("Review attachments") }
        }
        .buttonStyle(.borderless)
        .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
        .onDisappear { reset() }
        .onChange(of: phase) { _, value in
            if value != .active { reset(); showing = false }
        }
        if showing && phase == .active {
            Text("Reported details alone do not verify file contents.")
                .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
            ForEach(files.indices, id: \.self) { index in
                let file = files[index]
                Divider()
                Text(verbatim: file.filename).font(.headline)
                if file.inline { Text("Inline attachment") }
                Text(verbatim: file.mediaType)
                LabeledContent("Size in bytes") { Text(verbatim: file.byteCount.formatted()) }
                Text("Reported SHA-256").font(.subheadline)
                Text(verbatim: file.sha256)
                    .font(.system(.footnote, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
                if file.supportsTextDownload { controls(index, file) }
                if let source = model.sentExport(details,pageToken:pageToken,content:content,index:index) {
                    BinaryExportButton(model:model,file:source,page:pageToken)
                }
            }
        }
    }

    @ViewBuilder private func controls(_ index: Int, _ file: SentAttachmentSummary) -> some View {
        if selectedIndex != index {
            Button("Check text attachment") {
                reset()
                selectedIndex = index
                request = Task {
                    let result = await model.prepareSentDownload(details, pageToken: pageToken, content: content, index: index)
                    guard !Task.isCancelled, phase == .active, selectedIndex == index else { return }
                    selection = result
                    failed = result == nil
                    request = nil
                }
            }
            .accessibilityHint(Text(verbatim: file.filename))
            .buttonStyle(.borderless)
            .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
        } else if let verified {
            Button("Hide attachment text") { reset() }
                .buttonStyle(.borderless)
                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
            Text("SHA-256 verified").font(.subheadline)
            if verified.isEmpty {
                Text("Empty text file")
            } else {
                ScrollView {
                    Text(verbatim: verified).frame(maxWidth: .infinity, alignment: .leading)
                        .privacySensitive()
                        .accessibilityIdentifier("sent-verified-file")
                }
                .frame(height: 220)
            }
        } else if failed {
            Text("Could not verify this attachment. Reopen the message to check for changes.")
                .foregroundStyle(FlareMailDesign.warning)
        } else {
            if let selection {
                Button("Download and read text") {
                    self.selection = nil
                    request = Task {
                        let result = await model.readSentDownload(selection, details: details, pageToken: pageToken)
                        guard !Task.isCancelled, phase == .active, selectedIndex == index else { return }
                        verified = result
                        failed = result == nil
                        request = nil
                    }
                }
                .accessibilityHint(Text(verbatim: file.filename))
                .buttonStyle(.borderless)
                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
            } else {
                ProgressView()
            }
            Button("Cancel", role: .cancel) { reset() }
                .buttonStyle(.borderless)
                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
        }
    }

    private func reset() {
        request?.cancel()
        request = nil
        model.discardSentDownload()
        selection = nil
        selectedIndex = nil
        verified = nil
        failed = false
    }
}

private struct SentTimelineSection: View {
    let model: SelfHostedInbox
    let details: SentMetadata
    let pageToken: UUID
    @State private var request: UUID?
    @State private var timeline: SentDeliveryTimeline?
    @State private var failed = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.sm) {
                if let timeline {
                    Button("Hide delivery timeline") { clear() }
                        .buttonStyle(.borderless)
                    if timeline.events.isEmpty {
                        Text("No delivery events reported.")
                    } else {
                        ForEach(timeline.events.indices, id: \.self) { index in
                            let event = timeline.events[index]
                            VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                                Text(label(event.kind)).font(.headline)
                                if let date = event.date {
                                    Text(date, format: .dateTime.year().month().day().hour().minute().second())
                                        .foregroundStyle(FlareMailDesign.secondaryText)
                                }
                            }
                        }
                        if timeline.events.count == 1 {
                            Text("A single event may come from a receipt. Its time is hidden.")
                                .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
                        }
                        Text("Reported events do not confirm that a person read the message.")
                            .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
                    }
                } else if failed {
                    Text("Timeline unavailable. Refresh Sent and try again.")
                } else if request != nil {
                    ProgressView()
                } else {
                    Button("Show delivery timeline") { request = UUID() }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("show-sent-timeline")
                }
            }
            .task(id: request) {
                guard let stamp = request else { return }
                let result = await model.sentTimeline(details, pageToken: pageToken)
                guard !Task.isCancelled, request == stamp else { return }
                timeline = result
                failed = result == nil
            }
            .onDisappear { clear() }
        }
        .listRowBackground(FlareMailDesign.surface)
    }

    private func clear() {
        request = nil
        timeline = nil
        failed = false
    }

    private func label(_ kind: SentDeliveryTimeline.Kind) -> LocalizedStringKey {
        switch kind {
        case .submission: "Submission recorded"
        case .sent: "Sent by provider"
        case .delivered: "Delivered"
        case .delayed: "Delayed"
        case .bounced: "Bounced"
        case .failed: "Failed"
        case .complained: "Complaint reported"
        case .suppressed: "Suppressed"
        case .opened: "Open reported"
        case .clicked: "Click reported"
        }
    }
}

private struct InboxSearchSheet: View {
    let model: SelfHostedInbox
    let pageToken: UUID
    let row: ReadOnlyClient.Summary
    let subject: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var request: UUID?
    @State private var text: String?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if phase == .active, model.reader?.fixtureTriagePageToken == pageToken {
                    Section {
                        Text(verbatim: subject).font(.headline)
                        Text(verbatim: row.fromEmail)
                        if let date = MailSummaryTimestamp.parse(row.sentAt) {
                            Text(date, format: .dateTime.year().month().day().hour().minute())
                                .foregroundStyle(FlareMailDesign.secondaryText)
                        }
                    } footer: {
                        Text("Reading this search result leaves its read status unchanged.")
                    }
                    .listRowBackground(FlareMailDesign.surface)
                    Section("Message body") {
                        if let text {
                            if text.isEmpty {
                                Text("This message has no plain text.")
                            } else {
                                Text(verbatim: text)
                                    .privacySensitive()
                                    .accessibilityIdentifier("inbox-search-text")
                            }
                        } else if request != nil && !failed {
                            ProgressView()
                        } else if !failed && model.canVerifyInboundSearch(row, pageToken: pageToken) {
                            if row.source == .workspace {
                                Text("Verification also checks the saved recipient address.")
                                    .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
                            }
                            Text("Check up to 120 active matches before reading. Requires server support.")
                                .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
                            Button("Verify and read text") { request = UUID() }
                                .buttonStyle(.borderless)
                                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                                .accessibilityIdentifier("inbox-search-verify")
                        } else {
                            Text("Read-only summary. Active result unavailable. Refine your search or search again.")
                                .foregroundStyle(FlareMailDesign.secondaryText)
                                .accessibilityIdentifier("inbox-search-summary-only")
                        }
                    }
                    .listRowBackground(FlareMailDesign.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(FlareMailDesign.canvas)
            .navigationTitle("Review search result")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { clear(); dismiss() } } }
            .task(id: request) {
                guard let current = request, phase == .active else { return }
                let value = await model.inboundSearchText(row, pageToken: pageToken)
                guard !Task.isCancelled, request == current, phase == .active else { return }
                text = value
                failed = value == nil
            }
            .onDisappear { clear() }
            .onChange(of: phase) { _, value in
                if value != .active { clear() }
            }
        }
    }

    private func clear() {
        request = nil
        text = nil
        failed = false
    }
}

private struct SentMetadataSheet: View {
    let model: SelfHostedInbox
    let pageToken: UUID
    let rowID: String
    let subject: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var value: SentMetadata?
    @State private var finished = false
    @State private var showingBlind = false

    var body: some View {
        NavigationStack {
            List {
                if let value, model.reader?.fixtureTriagePageToken == pageToken {
                    Section {
                        Text(verbatim: subject).font(.headline)
                        if let date = MailSummaryTimestamp.parse(value.sentAt) {
                            Text(date, format: .dateTime.year().month().day().hour().minute())
                                .foregroundStyle(FlareMailDesign.secondaryText)
                        }
                        if value.isSearchResult {
                            Text("Recipients and status are from this search.")
                                .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
                        }
                        LabeledContent("Delivery status") { Text(sentDeliveryStatusLabel(value.status)) }
                        LabeledContent("Submission attempts") { Text(verbatim: String(value.attempts)) }
                    } footer: {
                        Text("Submission alone does not confirm delivery.")
                    }
                    .listRowBackground(FlareMailDesign.surface)
                    if value.canReadPlainText && scenePhase == .active {
                        SentTextSection(model: model, details: value, pageToken: pageToken)
                    }
                    if value.canReadTimeline && scenePhase == .active {
                        SentTimelineSection(model: model, details: value, pageToken: pageToken)
                    }
                    addresses("From", [value.from])
                    addresses("To", value.to)
                    if !value.cc.isEmpty { addresses("Cc", value.cc) }
                    if !value.bcc.isEmpty {
                        Section("Bcc") {
                            Button { showingBlind.toggle() } label: {
                                if showingBlind { Text("Hide Bcc") } else { Text("Show Bcc") }
                            }
                            .buttonStyle(.borderless)
                            if showingBlind && scenePhase == .active {
                                ForEach(value.bcc, id: \.self) { Text(verbatim: $0) }
                            }
                        }
                        .listRowBackground(FlareMailDesign.surface)
                    }
                } else if finished {
                    Text("Sent details unavailable. Refresh Sent and try again.")
                } else {
                    ProgressView()
                }
            }
            .scrollContentBackground(.hidden)
            .background(FlareMailDesign.canvas)
            .navigationTitle("Sent details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { showingBlind = false }
            }
            .task {
                let result = await model.sentHeaders(rowID: rowID, pageToken: pageToken)
                guard !Task.isCancelled else { return }
                value = result
                finished = true
            }
        }
    }

    private func addresses(_ title: LocalizedStringKey, _ values: [String]) -> some View {
        Section {
            ForEach(values, id: \.self) { Text(verbatim: $0) }
        } header: { Text(title) }
        .listRowBackground(FlareMailDesign.surface)
    }
}

private func sentDeliveryStatusLabel(_ value: SentMetadata.Status?) -> LocalizedStringKey {
    switch value {
    case .queued: "Queued"
    case .submitting: "Submitting"
    case .submitted: "Submitted"
    case .sent: "Sent"
    case .delivered: "Delivered"
    case .delayed: "Delayed"
    case .bounced: "Bounced"
    case .failed: "Failed"
    case .complained: "Complaint reported"
    case .suppressed: "Suppressed"
    case nil: "No status recorded"
    }
}

private func categoryTitle(_ category: IdentityMail.Category) -> LocalizedStringKey {
    switch category {
    case .all: "All categories"
    case .primary: "Primary"
    case .transactions: "Transactions"
    case .security: "Security"
    case .updates: "Updates"
    case .subscriptions: "Subscriptions"
    case .promotions: "Promotions"
    }
}

private struct OwnerAIView: View {
    let model: SelfHostedInbox
    @Environment(\.scenePhase) private var phase
    @State private var request: Task<Void, Never>?
    @State private var needsReload = false

    var body: some View {
        Form {
            if phase != .active || needsReload {
                Text("Refresh to view AI settings.")
            } else if model.aiLoading {
                ProgressView()
            } else if model.aiDenied {
                Text("Owner access required.")
            } else if let summary = model.aiOverview {
                Section {
                    if summary.enabled { Text("AI switch is on") } else { Text("AI switch is off") }
                    if summary.source == .server { Text("Server settings") } else { Text("Workspace settings") }
                    if summary.classification {
                        Text("Automatic classification switch is on")
                    } else {
                        Text("Automatic classification switch is off")
                    }
                } footer: {
                    Text("This page shows saved settings only. It does not send mail to AI or check provider availability.")
                }
                Section {
                    LabeledContent("Providers listed", value: summary.providerCount.formatted())
                    LabeledContent("Enabled providers", value: summary.enabledCount.formatted())
                    if let limit = summary.largestInput {
                        if summary.strategy == .roundRobin { Text("Round robin") } else { Text("Default provider only") }
                        LabeledContent("Largest input limit in characters", value: limit.formatted())
                    } else {
                        Text("No enabled provider")
                    }
                } header: {
                    Text("Configured routing")
                } footer: {
                    Text("The limit covers the default provider or the largest limit in the rotation. Provider details stay hidden.")
                }
            } else {
                Text("AI settings unavailable. Refresh to try again.")
            }
        }
        .privacySensitive()
        .navigationTitle("AI overview")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Refresh AI overview", systemImage: "arrow.clockwise") {
                needsReload = false
                request = Task { await model.loadAIOverview() }
            }
            .disabled(model.aiLoading || phase != .active || model.status != .ready)
        }
        .task {
            guard phase == .active, !Task.isCancelled else { return }
            await model.loadAIOverview()
        }
        .onChange(of: phase) {
            if phase != .active {
                clear()
                needsReload = true
            }
        }
        .onDisappear { clear() }
    }

    private func clear() {
        request?.cancel()
        request = nil
        model.clearAIOverview()
    }
}

private struct OwnerAuditView: View {
    let model: SelfHostedInbox
    @Environment(\.scenePhase) private var phase
    @State private var request: Task<Void, Never>?
    @State private var needsReload = false

    var body: some View {
        Form {
            if phase != .active || needsReload {
                Text("Refresh to view the latest audit.")
            } else if model.mcpLoading {
                ProgressView()
            } else if model.mcpDenied {
                Text("Owner access required.")
            } else if let page = model.mcpAudit {
                Section {
                    switch page.status {
                    case .enabled: Text("MCP enabled")
                    case .disabled: Text("MCP disabled")
                    case .unavailable: Text("MCP service unavailable.")
                    case .incomplete: Text("MCP configuration incomplete.")
                    }
                }
                if let summary = page.summary {
                    activity(summary, hasMore: page.hasMore)
                    Section {
                        LabeledContent("Active grants", value: summary.active.formatted())
                        LabeledContent("Pending grants", value: summary.pending.formatted())
                        LabeledContent("Expired grants", value: summary.expired.formatted())
                        LabeledContent("Revoked grants", value: summary.revoked.formatted())
                    } header: {
                        Text("Returned grants")
                    } footer: {
                        Text("Counts cover up to 100 returned grants. Client names and identifiers are hidden.")
                    }
                    Section("Configured read scopes") {
                        if summary.scopes.isEmpty { Text("No scopes configured.") }
                        ForEach(summary.scopes, id: \.self) { scope in
                            switch scope {
                            case .mail: Text("Mail content")
                            case .metadata: Text("Mail metadata")
                            case .attachments: Text("Attachment metadata")
                            }
                        }
                    }
                }
            } else {
                Text("Audit unavailable. Refresh to try again.")
            }
        }
        .privacySensitive()
        .navigationTitle("MCP access and activity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Latest activity", systemImage: "arrow.clockwise") { load(older: false) }
                .disabled(model.mcpLoading || phase != .active || model.status != .ready)
        }
        .task {
            guard phase == .active, !Task.isCancelled else { return }
            await model.loadMCPAudit()
        }
        .onChange(of: phase) {
            if phase != .active {
                clear()
                needsReload = true
            }
        }
        .onDisappear { clear() }
    }

    private func activity(_ value: MCPAudit.Summary, hasMore: Bool) -> some View {
        Section {
            if let newest = value.newestDay, let oldest = value.oldestDay {
                LabeledContent("Most recent day") { Text(newest, style: .date) }
                if newest != oldest {
                    LabeledContent("Earliest day") { Text(oldest, style: .date) }
                }
                LabeledContent("Successful calls", value: value.count(.ok).formatted())
                LabeledContent("Access denied", value: value.count(.denied).formatted())
                LabeledContent("Invalid input", value: value.count(.invalid).formatted())
                LabeledContent("Not found", value: value.count(.missing).formatted())
                LabeledContent("Rate limited", value: value.count(.limited).formatted())
                LabeledContent("Service unavailable", value: value.count(.unavailable).formatted())
                if hasMore {
                    Button("Older activity") { load(older: true) }
                }
            } else {
                Text("No activity on this page.")
            }
        } header: {
            Text("Activity on this page")
        } footer: {
            Text("Up to 20 results per page. Refresh to return to the latest activity.")
        }
    }

    private func load(older: Bool) {
        guard phase == .active, !model.mcpLoading else { return }
        needsReload = false
        request = Task { await model.loadMCPAudit(older: older) }
    }

    private func clear() {
        request?.cancel()
        request = nil
        model.clearMCPAudit()
    }
}

private struct SavedRoutingView: View {
    @Environment(\.scenePhase) private var phase
    @State private var senderTask: Task<Void, Never>?
    @State private var signatureFor: UUID?
    let model: SelfHostedInbox
    @State private var addresses = false
    @State private var domainFilter: RoutingStatus.DomainFilter = .all
    @State private var addressFilter: RoutingStatus.AddressFilter = .current
    @State private var search = ""
    @State private var reload: Task<Void, Never>?

    var body: some View {
        List {
            Section {
                Picker("Identity type", selection: $addresses) {
                    Text("Domains").tag(false)
                    Text("Addresses").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: addresses) { search = "" }
                if addresses {
                    Picker("Address status", selection: $addressFilter) {
                        Text("Current addresses").tag(RoutingStatus.AddressFilter.current)
                        Text("All addresses").tag(RoutingStatus.AddressFilter.all)
                        Text("Active").tag(RoutingStatus.AddressFilter.active)
                        Text("Disabled").tag(RoutingStatus.AddressFilter.disabled)
                        Text("Deleted").tag(RoutingStatus.AddressFilter.deleted)
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("address-state-filter")
                } else {
                    Picker("Domain status", selection: $domainFilter) {
                        Text("All domains").tag(RoutingStatus.DomainFilter.all)
                        Text("Enabled").tag(RoutingStatus.DomainFilter.enabled)
                        Text("Disabled").tag(RoutingStatus.DomainFilter.disabled)
                    }
                    .pickerStyle(.menu)
                }
                HStack {
                    TextField("Find a domain or email", text: $search)
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)
                    if !search.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { search = "" }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
            } footer: {
                Text("Saved settings only. Delivery and sending permission have not been checked.")
            }
            if model.routingLoading {
                ProgressView()
            } else if let saved = model.routingStatus {
                Section {
                    if addresses {
                        let matches = saved.addresses(matching: search, state: addressFilter)
                        if matches.isEmpty { Text("No matching addresses.") }
                        ForEach(matches) { address in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: address.email).font(.headline)
                                statusRow("Address status", lifecycle(address.lifecycle))
                                statusRow("Route", route(address.route))
                                statusRow("Receiving switch", flag(address.receive))
                                statusRow("Sending switch", flag(address.send))
                                if saved.supportsSender(address) && phase == .active {
                                    senderDetails(address)
                                }
                            }
                        }
                    } else {
                        let matches = saved.domains(matching: search, state: domainFilter)
                        if matches.isEmpty { Text("No matching domains.") }
                        ForEach(matches) { domain in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: domain.name).font(.headline)
                                statusRow("Domain status", flag(domain.enabled))
                                statusRow("Unknown recipients", domain.policy == .collect ? "Collect" : "Reject")
                                statusRow("Catch-all target", target(domain.target))
                                statusRow("Resend verification", verification(domain.verification))
                                statusRow("Resend sending", sending(domain.sending))
                            }
                        }
                    }
                } header: {
                    VStack(alignment: .leading) {
                        Text("Received on this device")
                        Text(saved.receivedAt, format: .dateTime.year().month().day().hour().minute().second())
                    }
                }
            } else {
                Text("Saved routing status unavailable.")
            }
        }
        .onChange(of: search) { closeSender() }
        .onChange(of: addresses) { closeSender() }
        .onChange(of: addressFilter) { closeSender() }
        .onChange(of: phase) { _, value in
            if value != .active { closeSender() }
        }
        .navigationTitle("Routing status")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Refresh saved status", systemImage: "arrow.clockwise") {
                closeSender()
                reload = Task { await model.loadRoutingStatus() }
            }
            .disabled(model.routingLoading || model.status != .ready)
        }
        .task { await model.loadRoutingStatus() }
        .onDisappear {
            reload?.cancel()
            closeSender()
            model.clearRoutingStatus()
            search = ""
        }
    }

    private func statusRow(_ name: LocalizedStringKey, _ value: LocalizedStringKey) -> some View {
        LabeledContent(name) { Text(value) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(name))
            .accessibilityValue(Text(value))
    }

    private func closeSender() {
        senderTask?.cancel()
        senderTask = nil
        signatureFor = nil
        model.clearSavedSender()
    }

    @ViewBuilder private func senderDetails(_ address: RoutingStatus.Address) -> some View {
        let selected = model.senderSelection == address.observation
        Button {
            closeSender()
            if !selected {
                senderTask = Task { await model.loadSavedSender(address) }
            }
        } label: {
            Label(selected ? LocalizedStringKey("Close sender details") : "Saved sender details",
                  systemImage: selected ? "chevron.up" : "person.text.rectangle")
                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
        }
        .buttonStyle(.borderless)
        .accessibilityHint(Text(verbatim: address.email))
        .accessibilityIdentifier("saved-sender-details")
        if selected {
            if model.senderLoading {
                ProgressView()
            } else if let sender = model.savedSender {
                Text("Saved display name").font(.subheadline).foregroundStyle(.secondary)
                if sender.displayName.isEmpty {
                    Text("No display name")
                } else {
                    Text(verbatim: sender.displayName).fixedSize(horizontal: false, vertical: true).privacySensitive()
                }
                statusRow("Default sender", sender.isDefault ? "Yes" : "No")
                Text("Address updated").font(.subheadline).foregroundStyle(.secondary)
                Text(sender.updated, format: .dateTime.year().month().day().hour().minute().second())
                if sender.signature.isEmpty {
                    Text("No saved signature")
                } else {
                    let visible = signatureFor == address.observation
                    Button {
                        signatureFor = visible ? nil : address.observation
                    } label: {
                        Label(visible ? LocalizedStringKey("Hide saved signature") : "Show saved signature",
                              systemImage: visible ? "eye.slash" : "eye")
                            .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("saved-sender-signature")
                    if visible {
                        Text(verbatim: sender.signature).fixedSize(horizontal: false, vertical: true).privacySensitive()
                    }
                }
            } else {
                Text("Sender details unavailable. Refresh saved status.")
            }
        }
    }

    private func flag(_ value: RoutingStatus.Flag) -> LocalizedStringKey {
        value == .on ? "Enabled" : "Disabled"
    }

    private func lifecycle(_ value: RoutingStatus.Lifecycle) -> LocalizedStringKey {
        switch value {
        case .active: "Active"
        case .disabled: "Disabled"
        case .deleted: "Deleted"
        }
    }

    private func route(_ value: RoutingStatus.Route) -> LocalizedStringKey {
        switch value {
        case .active: "Active"
        case .pending: "Pending"
        case .provisioning: "Provisioning"
        case .deleting: "Deleting"
        case .imported: "Imported"
        case .unknown: "Unknown"
        case .error: "Error"
        case .deleted: "Deleted"
        }
    }

    private func target(_ value: RoutingStatus.Target) -> LocalizedStringKey {
        switch value {
        case .unknown: "Unknown"
        case .worker: "This Worker"
        case .external: "External"
        case .drop: "Drop"
        case .none: "None"
        }
    }

    private func verification(_ value: RoutingStatus.Verification) -> LocalizedStringKey {
        switch value {
        case .unknown: "Unknown"
        case .pending: "Pending"
        case .verified: "Verified"
        case .failed: "Failed"
        }
    }

    private func sending(_ value: RoutingStatus.Sending) -> LocalizedStringKey {
        switch value {
        case .unknown: "Unknown"
        case .enabled: "Enabled"
        case .disabled: "Disabled"
        }
    }
}

private struct CompositionOpening: Identifiable {
    let id: UUID
    let row: IdentityMail.Row?
    var initialMode: Composition.Mode = .replyAll
    var swipeConsent: UUID?
    struct ReaderReply { let rowID: String; let page, grant: UUID }
    var readerReply: ReaderReply?
    var adopted = false
}

#if FLAREMAIL_REAL_V2
private struct RealSendReceiptRows: View {
    let phase: RealSendComposer.Phase
    var showLookup = true
    var checking = false
    var recheckFailed = false
    let lookup: () -> Void
    var body: some View {
        switch phase {
        case .submitted:
            Label("Submitted to mail provider. Delivery is not confirmed.",systemImage:"checkmark.circle")
                .accessibilityIdentifier("rs-submitted")
        case .rejected:
            Label("Provider rejected this send. Do not repeat it.",systemImage:"xmark.circle")
                .accessibilityIdentifier("rs-rejected")
        case .stopped:
            Label("Send stopped. Do not repeat it.",systemImage:"stop.circle")
                .accessibilityIdentifier("rs-stopped")
        case .unknown:
            Label("Send result unknown. Check the original receipt only. Do not resend.",systemImage:"exclamationmark.triangle")
                .accessibilityIdentifier("rs-unknown")
        case .noReceipt:
            Text("No pending send receipt on this device.").accessibilityIdentifier("rs-none")
        case .checking:
            ProgressView("Checking receipt…")
        case .unavailable:
            Text("Could not check the receipt. No send was attempted by this check.")
        default: EmptyView()
        }
        if checking { ProgressView("Checking receipt…") }
        if recheckFailed { Text("Receipt recheck unavailable. The known result is unchanged.").font(.footnote) }
        if showLookup && [.unknown,.submitted,.rejected,.stopped].contains(phase) {
            Button("Check send receipt",action:lookup).accessibilityIdentifier("rs-lookup").disabled(checking)
        }
    }
}
#endif

private struct CompositionPanel: View {
    let model: SelfHostedInbox
    let opening: CompositionOpening
    let manualCompose: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var task: Task<Void,Never>?
    @State private var edit: Composition.Edit?
    @State private var displayedSaveCount = 0
    @State private var invalid = false
    @State private var discarding = false
    @State private var quote = false
    @State private var files: [String] = []
    @State private var mode: Composition.Mode
    init(model: SelfHostedInbox, opening: CompositionOpening, manualCompose: (() -> Void)? = nil) {
        self.model = model
        self.opening = opening
        self.manualCompose = manualCompose
        _mode = State(initialValue: opening.initialMode)
    }
    @State private var candidateAccepted = false
    @State private var closing = false
    @State private var confirming = false
    @State private var attachmentOpening: CompositionOpening?
    @State private var attachmentUnavailable = false
    #if FLAREMAIL_REAL_V2
    @State private var enteringBlind = false
    @State private var blindInput: [Composition.Person] = []
    #endif
    private var current: Bool { !closing && opening.id == model.composition.windowID }
    @State private var note = ""
    private var page: Composition { model.composition }
    private var dirty: Bool {
        if !note.isEmpty { return true }
        guard let edit else { return false }
        return page.selection.map { edit.hasChanges(from:$0) } ?? true
    }


    var body: some View {
        NavigationStack {
            List {
                if current && phase == .active {
                    if let item = page.selection, !page.isAdoptedDraft, opening.readerReply == nil || page.state == .source {
                        Section("Selected message") {
                            Text(verbatim:item.subject).font(.headline)
                            LabeledContent("Sending identity") { Text(verbatim:item.from.email) }
                                .accessibilityIdentifier("dc-sending-identity")
                            DisclosureGroup("Technical details") {
                                Text(verbatim:model.origin.url.absoluteString).font(.caption)
                                    .accessibilityIdentifier("dc-technical-origin")
                                Text(verbatim:item.reference).font(.caption.monospaced())
                                    .accessibilityIdentifier("dc-technical-reference")
                            }
                        }
                    }
                    if let prior = page.pendingID {
                        DisclosureGroup("Technical details") {
                            LabeledContent("Earlier operation for draft") { Text(verbatim:prior) }
                        }
                    }
                    switch page.state {
                    case .idle, .loading, .saving: ProgressView()
                    case .editing:
                        if let draft = page.selection, let binding = Binding($edit) {
                            #if FLAREMAIL_REAL_V2
                            if model.realSend.blocksEditor || enteringBlind {
                                realSendContent(binding.wrappedValue)
                            } else { editableDraftContent(draft,binding) }
                            #else
                            editableDraftContent(draft,binding)
                            #endif
                        }
                    case .review:
                        if let draft = page.selection, let review = page.review { confirmation(draft, review) }
                    case .source:
                        if let source = page.selection { choose(source) }
                    case .candidate:
                        if let result = page.candidate { candidate(result) }
                    case .creating:
                        if page.sourceCreationWindow == model.creation.windowID { creationResult }
                    case .confirmed:
                        Text(page.isAdoptedDraft ? LocalizedStringKey("Draft change confirmed. Open Drafts to continue.") : LocalizedStringKey("Draft change confirmed. Refresh to see the latest version."))
                            .accessibilityIdentifier("dc-saved")
                    case .noReceipt: Text("No pending draft change on this device.")
                    case .unknown:
                        Text("The result is unknown. Do not repeat this operation.")
                        Button("Check receipt") { task = Task { await model.lookupComposition() } }
                            .accessibilityIdentifier("dc-lookup")
                    case .expired: Text("Receipt expired. The change remains unconfirmed and saving is locked.")
                    case .changed, .unavailable:
                        #if !FLAREMAIL_DRAFT_SIMULATION
                        if model.failedRecovery.phase != .idle {
                            failedRecoveryContent
                        } else {
                            unavailableCompositionContent
                        }
                        #else
                        unavailableCompositionContent
                        #endif
                    }
                    if [.changed,.unavailable,.expired,.unknown].contains(page.state), let edit {
                        Section("Unsaved local text") {
                            Text(verbatim:edit.subject)
                            Text(verbatim:edit.body)
                        }
                    }
                }
            }
            .privacySensitive()
            .id(page.state)
            .navigationTitle(page.isAdoptedDraft || opening.row?.isDraft == true ? Text("Edit draft") : opening.readerReply != nil ? Text("Reply") : Text("Draft preparation"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Close") {
                        if dirty { discarding = true }
                        else { close() }
                    }
                    .accessibilityIdentifier("dc-close")
                }
                #if FLAREMAIL_REAL_V2
                if current, page.state == .editing, !model.realSend.blocksEditor, !page.forwardCopy.blocksEditing,
                   !model.adoptedDraftFilesActive, !enteringBlind, let edit {
                    if dirty {
                        ToolbarItem(placement:.confirmationAction) {
                            Button("Save") { invalid = !model.reviewComposition(edit,stamp:page.stamp) }
                                .accessibilityIdentifier("dc-review")
                        }
                    } else if model.realSend.offersSend {
                        ToolbarItem(placement:.confirmationAction) {
                            Button { beginRealSend(edit) } label: { Label("Send",systemImage:"arrow.up.circle.fill") }
                                .accessibilityIdentifier("rs-start")
                                .disabled(model.realSend.requirement != nil && model.realSend.requirement != .blindRecipients)
                        }
                    }
                }
                #endif
            }
            .confirmationDialog("Discard local changes?", isPresented:$discarding, titleVisibility:.visible) {
                Button("Discard local changes", role:.destructive) { close() }
                Button("Cancel",role:.cancel) {}
            }
        }
        .interactiveDismissDisabled()
        .sheet(item:$attachmentOpening) { item in
            // The child closes only its own immutable window ID, including
            // on disappearance. A late parent callback cannot close a newer
            // attachment sheet opened in this same editor.
            DraftFilesPanel(model:model,opening:item)
        }
        .task {
            guard current, phase == .active else { close(); return }
            if opening.adopted {
                guard page.isAdoptedDraft, page.state == .editing else { close(); return }
            } else if let request = opening.readerReply {
                await model.openReaderReply(rowID:request.rowID,page:request.page,grant:request.grant,windowID:opening.id)
            } else if let row = opening.row { await model.openComposition(row, swipeConsent: opening.swipeConsent) }
            else { await model.lookupComposition() }
            guard current else { return }
            refreshEditBaselineIfNeeded()
            if page.state == .idle { close() }
        }
        #if FLAREMAIL_REAL_V2
        .task(id:page.state == .editing ? page.stamp : nil) {
            if current, phase == .active, page.state == .editing { await model.probeRealSend(window:opening.id) }
        }
        .onChange(of:model.realSend.phase) { _, next in
            if [.review,.sending,.unknown,.submitted,.rejected,.stopped,.blocked,.unavailable].contains(next) {
                blindInput = []; enteringBlind = false
            }
        }
        #endif
        .onChange(of: page.adoptedSaveCount) { _, _ in refreshEditBaselineIfNeeded() }
        .onChange(of: page.state) { _, next in
            if next == .confirmed { edit = nil }
            if next == .editing { refreshEditBaselineIfNeeded() }
            if next == .idle { close() }
        }
        .onChange(of: phase) { _, next in
            #if !FLAREMAIL_DRAFT_SIMULATION
            if next != .active && [.review,.submitting].contains(model.failedRecovery.phase) { close(); return }
            #endif
            #if FLAREMAIL_REAL_V2
            if next != .active && (model.realSend.blocksEditor || enteringBlind) { close(); return }
            #endif
            if next == .background || (next != .active && (page.state == .creating || confirming)) { close() }
        }
        .onDisappear { clearPanel() }
    }

    @ViewBuilder private var unavailableCompositionContent: some View {
        if page.attachmentRecoveryRequired {
            Text("Attachment change unconfirmed. Close and check the attachment receipt in Drafts before reopening.")
                .accessibilityIdentifier("dc-attachment-recovery")
        } else {
            Text(opening.readerReply != nil && !page.isAdoptedDraft ? LocalizedStringKey("Could not verify a reply recipient. No draft was created.") : LocalizedStringKey("Could not verify this version. Close and refresh before making another change."))
                .accessibilityIdentifier("dc-unavailable")
        }
        if opening.readerReply != nil, !page.isAdoptedDraft, let manualCompose {
            Button("New message instead") { manualCompose(); close() }
                .accessibilityIdentifier("dc-manual-compose")
        }
    }


    #if !FLAREMAIL_DRAFT_SIMULATION
    @ViewBuilder private var failedRecoveryContent: some View {
        let recovery = model.failedRecovery
        Section("Incomplete attachments") {
            switch recovery.phase {
            case .idle: EmptyView()
            case .checking, .submitting:
                ProgressView().accessibilityIdentifier("failed-file-progress")
            case .choose:
                Text("A previous attachment attempt failed. Remove only the failed entry to continue.")
                ForEach(recovery.items) { file in
                    Button {
                        model.selectFailedRecoveryFile(file.id,window:opening.id)
                    } label: {
                        VStack(alignment:.leading,spacing:4) {
                            Text(verbatim:file.filename).foregroundStyle(.primary)
                            Text(ByteCountFormatter.string(fromByteCount:Int64(file.size),countStyle:.file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("failed-file-choice-"+file.id)
                }
            case .uploading:
                Text("An upload is still in progress. Wait, then close and refresh Drafts.")
                    .accessibilityIdentifier("failed-file-uploading")
            case .review:
                if let file = recovery.chosen {
                    Text(verbatim:file.filename).font(.headline)
                    Text("Remove the failed attachment entry? Other attachments and the draft text will not change.")
                    Button("Remove failed entry",role:.destructive) {
                        task = Task { await model.confirmFailedRecovery(window:opening.id) }
                    }.accessibilityIdentifier("failed-file-confirm")
                    Button("Cancel") { model.cancelFailedRecoveryReview(window:opening.id) }
                        .accessibilityIdentifier("failed-file-cancel")
                }
            case .unknown:
                if recovery.expired {
                    Text("Receipt expired. The attachment change remains unconfirmed.")
                } else {
                    Text("The result is unknown. Do not repeat this operation.")
                    Button("Check receipt") { task = Task { await model.lookupFailedRecovery(window:opening.id) } }
                        .accessibilityIdentifier("failed-file-lookup")
                }
            case .finished:
                Text(recovery.remainingCount == 0 ?
                     LocalizedStringKey("Failed entry removed. Close and refresh Drafts to verify the draft again.") :
                     LocalizedStringKey("Failed entry removed. Close and refresh Drafts before choosing another failed entry."))
                    .accessibilityIdentifier("failed-file-finished")
            case .cancelled:
                Text("No change made. Close and refresh Drafts before trying again.")
                    .accessibilityIdentifier("failed-file-cancelled")
            case .blocked:
                Text("Could not verify recovery. Close and refresh Drafts before trying again.")
                    .accessibilityIdentifier("failed-file-blocked")
            }
        }
    }
    #endif

    private func refreshEditBaselineIfNeeded() {
        guard current, page.state == .editing, let draft = page.selection,
              edit == nil || displayedSaveCount != page.adoptedSaveCount else { return }
        edit = .init(draft)
        displayedSaveCount = page.adoptedSaveCount
        invalid = false
    }

    private func continueWithCreatedDraft() async {
        guard current, phase == .active, let creationWindow = page.sourceCreationWindow,
              model.creation.phase == .committed else { return }
        _ = await model.adoptCreatedDraft(creationWindowID:creationWindow,editorWindowID:opening.id)
        if !current || phase != .active { model.closeComposition(windowID:opening.id) }
    }


    private func clearPanel() {
        closing = true
        attachmentOpening = nil
        attachmentUnavailable = false
        task?.cancel()
        task = nil
        edit = nil
        note = ""
        files = []
        invalid = false
        confirming = false
        candidateAccepted = false
        #if FLAREMAIL_REAL_V2
        blindInput = []; enteringBlind = false
        #endif
        discarding = false
        model.closeComposition(windowID:opening.id)
    }

    private func close() {
        guard !closing else { return }
        clearPanel()
        dismiss()
    }

    @ViewBuilder private func people(_ title: LocalizedStringKey, _ list: [Composition.Person]?) -> some View {
        Section(title) {
            if let list {
                if list.isEmpty { Text("None") }
                ForEach(list.indices,id:\.self) { i in
                    VStack(alignment:.leading) {
                        if !list[i].name.isEmpty { Text(verbatim:list[i].name) }
                        Text(verbatim:list[i].email)
                    }
                }
            } else { Text("Stored value unavailable. Preserved unless explicitly replaced.") }
        }
    }

    private func roleAction(_ key: String, replace: Bool) -> LocalizedStringKey {
        switch (key,replace) {
        case ("to",true): "Replace To recipients"
        case ("to",false): "Clear To recipients"
        case ("cc",true): "Replace Cc recipients"
        case ("cc",false): "Clear Cc recipients"
        case (_,true): "Replace Bcc recipients"
        case (_,false): "Clear Bcc recipients"
        }
    }

    @ViewBuilder private func recipientRows(key: String, current: [Composition.Person]?,
                                             changes: Binding<[Composition.Person]?>) -> some View {
        if let list = Binding(changes) {
            if list.wrappedValue.isEmpty { Text("This entire recipient group will be cleared.") }
            ForEach(list.wrappedValue.indices,id:\.self) { i in
                VStack(alignment:.leading) {
                    let person = Binding<Composition.Person>(
                        get: { list.wrappedValue.indices.contains(i) ? list.wrappedValue[i] : .init() },
                        set: { if list.wrappedValue.indices.contains(i) { list.wrappedValue[i] = $0 } })
                    TextField("Display name", text:person.name)
                    TextField("Email address", text:person.email)
                        .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().accessibilityIdentifier("dc-email-\(key)")
                    Button("Remove recipient") {
                        if list.wrappedValue.indices.contains(i) { list.wrappedValue.remove(at:i) }
                    }.buttonStyle(.borderless)
                }
            }
            Button("Add recipient") { list.wrappedValue.append(.init()) }.disabled(list.wrappedValue.count >= 50)
            Button("Keep stored group") { changes.wrappedValue = nil }
        } else {
            if key != "bcc" {
                if let current {
                    if current.isEmpty { Text("None").foregroundStyle(.secondary) }
                    ForEach(current.indices,id:\.self) { i in
                        Text(verbatim:current[i].name.isEmpty ? current[i].email : current[i].name + " <" + current[i].email + ">")
                    }
                } else { Text("Stored value unavailable. Preserved unless explicitly replaced.") }
            }
            HStack {
                Button("Replace group") {
                    changes.wrappedValue = current?.isEmpty == false ? current : [.init()]
                }.accessibilityIdentifier("dc-replace-\(key)")
                    .accessibilityLabel(Text(roleAction(key,replace:true)))
                Spacer()
                Button("Clear group",role:.destructive) { changes.wrappedValue = [] }
                    .accessibilityIdentifier("dc-clear-\(key)")
                    .accessibilityLabel(Text(roleAction(key,replace:false)))
            }.buttonStyle(.borderless)
        }
    }

    @ViewBuilder private func recipients(_ title: LocalizedStringKey, key: String, current: [Composition.Person]?,
                                         changes: Binding<[Composition.Person]?>) -> some View {
        Section(title) { recipientRows(key:key,current:current,changes:changes) }
    }

    private func identityLabel(_ identity: Composition.Identity) -> String {
        identity.name.isEmpty ? identity.email : identity.name + " <" + identity.email + ">"
    }

    @ViewBuilder private func editableDraftContent(_ draft: Composition.Selection, _ binding: Binding<Composition.Edit>) -> some View {
        if page.isAdoptedDraft {
            if dirty {
                Text("Unsaved changes. Nothing has been sent.").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("dc-unsaved-edit")
            } else if page.adoptedSaveCount > 0 {
                Text("Draft changes saved. No mail sent.").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("dc-saved")
            } else {
                Text("Draft saved. No mail sent.").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("dc-adopted")
            }
        }
        #if FLAREMAIL_REAL_V2
        if model.realSend.offersSend {
            if dirty { Text("Save changes before sending.").font(.footnote).foregroundStyle(.secondary) }
            else if let requirement = model.realSend.requirement {
                Text(realSendRequirement(requirement)).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("rs-requirement")
                if requirement == .locked {
                    Button("Refresh send availability") { task = Task { await model.probeRealSend(window:opening.id) } }
                        .font(.footnote)
                }
            }
            if model.realSend.inputRejected { Text("Could not verify this message for sending. Check recipients and the saved draft.").font(.footnote) }
        } else if model.realSend.phase == .blocked {
            Text("The draft changed or sending is locked. Close and refresh before another review.").font(.footnote)
        }
        #endif
        if page.rejected { Text("The server rejected these fields. Check addresses and limits.") }
        editor(draft,binding).disabled(page.forwardCopy.blocksEditing || model.adoptedDraftFilesActive)
        if page.isAdoptedDraft {
            Section {
                Button {
                    guard current, phase == .active, !dirty else { return }
                    if let id = model.beginAdoptedDraftFiles(editor:opening.id,edit:binding.wrappedValue) {
                        attachmentUnavailable = false
                        attachmentOpening = .init(id:id,row:nil,adopted:true)
                    } else { attachmentUnavailable = true }
                } label: {
                    Label(draft.attachments.isEmpty ? LocalizedStringKey("Add attachment") : LocalizedStringKey("Manage attachments"),
                          systemImage:"paperclip")
                }
                .disabled(dirty || page.forwardCopy.blocksEditing || model.adoptedDraftFilesActive)
                .accessibilityIdentifier("dc-manage-attachments")
                if dirty {
                    Text("Save your draft changes before managing attachments.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("dc-attachments-dirty")
                } else if attachmentUnavailable {
                    Text("Could not open draft attachments. Check pending changes or reopen the draft.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("dc-attachments-unavailable")
                }
            }
        }
        if page.hasForwardOrigin { originalFiles(draft,binding.wrappedValue).disabled(model.adoptedDraftFilesActive) }
    }

    #if FLAREMAIL_REAL_V2
    private func realSendRequirement(_ requirement: RealSendComposer.Requirement) -> LocalizedStringKey {
        switch requirement {
        case .recipients: "Add at least one To recipient before sending."
        case .subject: "Enter a subject before sending."
        case .body: "Enter message text before sending."
        case .attachments: "Check attachment types and sizes before sending."
        case .blindRecipients: "Re-enter the saved Bcc recipients before review."
        case .locked: "Finish the earlier operation before sending."
        }
    }

    private func beginRealSend(_ saved: Composition.Edit) {
        guard current, !dirty, !model.adoptedDraftFilesActive, let draft = page.selection else { return }
        if draft.hasBcc == true { blindInput = [.init()]; enteringBlind = true }
        else { task = Task { await model.prepareRealSend(window:opening.id,edit:saved,bcc:[]) } }
    }

    @ViewBuilder private func realSendContent(_ saved: Composition.Edit) -> some View {
        if enteringBlind && model.realSend.phase != .preparing {
            Section("Verify Bcc") {
                Text("For privacy, saved Bcc recipients are not returned. Re-enter their exact names and addresses, in order. This does not change the draft.").font(.footnote)
                ForEach(blindInput.indices,id:\.self) { index in
                    let person = Binding<Composition.Person>(get:{ blindInput.indices.contains(index) ? blindInput[index] : .init() },set:{ if blindInput.indices.contains(index) { blindInput[index] = $0 } })
                    TextField("Display name",text:person.name).accessibilityIdentifier("rs-bcc-name")
                    TextField("Email address",text:person.email).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("rs-bcc-email")
                    Button("Remove recipient",role:.destructive) { if blindInput.indices.contains(index) { blindInput.remove(at:index) } }
                }
                Button("Add recipient") { blindInput.append(.init()) }.disabled(blindInput.count >= 50)
                if model.realSend.inputRejected || model.realSend.requirement == .blindRecipients {
                    Text("Could not verify Bcc. Correct the entries or explicitly change the draft's Bcc and save it before sending.").font(.footnote)
                        .accessibilityIdentifier("rs-bcc-rejected")
                }
                Button("Review message") {
                    let entered = blindInput
                    task = Task { await model.prepareRealSend(window:opening.id,edit:saved,bcc:entered) }
                }.accessibilityIdentifier("rs-bcc-review").disabled(blindInput.isEmpty || blindInput.contains{ $0.email.isEmpty })
                Button("Cancel") { blindInput = []; enteringBlind = false }.accessibilityIdentifier("rs-cancel-bcc")
            }
        } else if model.realSend.phase == .preparing {
            ProgressView("Checking saved message…").accessibilityIdentifier("rs-preparing")
            Button("Cancel review") { model.cancelRealSendReview(window:opening.id);task?.cancel();blindInput = [];enteringBlind = false }
                .accessibilityIdentifier("rs-cancel")
        } else if let review = model.realSend.preview, model.realSend.phase == .review {
            Section("Review message") {
                Text("Send exactly this message? Provider acceptance is not delivery confirmation.").font(.footnote)
                LabeledContent("From") { Text(verbatim:personLabel(review.from)) }
                finalRecipients("To",review.to)
                if !review.cc.isEmpty { finalRecipients("Cc",review.cc) }
                if !review.bcc.isEmpty { finalRecipients("Bcc",review.bcc) }
                if !review.replyTo.isEmpty { finalRecipients("Reply-To",review.replyTo) }
            }
            Section("Subject and message") {
                Text(verbatim:review.subject).font(.headline).accessibilityIdentifier("rs-preview-subject")
                Text(verbatim:review.text).textSelection(.enabled).accessibilityIdentifier("rs-preview-body")
            }
            if !review.attachments.isEmpty {
                Section("Attachments") {
                    ForEach(review.attachments) { file in
                        LabeledContent { Text(ByteCountFormatter.string(fromByteCount:Int64(file.size),countStyle:.file)) } label: { Text(verbatim:file.filename) }
                    }
                }
            }
            Section {
                Button("Send message") {
                    task = Task { await model.confirmRealSend(window:opening.id,reviewID:review.id) }
                }.accessibilityIdentifier("rs-confirm")
                Button("Continue editing") { model.cancelRealSendReview(window:opening.id);blindInput = [];enteringBlind = false }
                    .accessibilityIdentifier("rs-cancel")
            }
        } else if model.realSend.phase == .sending {
            ProgressView("Submitting message…").accessibilityIdentifier("rs-submitting")
            Text("Please do not repeat this send.").font(.footnote)
        } else {
            RealSendReceiptRows(phase:model.realSend.phase,checking:model.realSend.checkingReceipt,recheckFailed:model.realSend.receiptCheckFailed) {
                task = Task { await model.lookupRealSendReceipt(window:opening.id) }
            }
        }
    }

    private func personLabel(_ person: Composition.Person) -> String {
        person.name.isEmpty ? person.email : person.name + " <" + person.email + ">"
    }

    @ViewBuilder private func finalRecipients(_ title: LocalizedStringKey, _ values: [Composition.Person]) -> some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer();Text(values.count,format:.number).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(values.indices,id:\.self) { index in Text(verbatim:personLabel(values[index])) }
        }
    }

    @ViewBuilder private func compactRecipients(_ title: LocalizedStringKey,key: String,current: [Composition.Person]?,changes: Binding<[Composition.Person]?>) -> some View {
        if changes.wrappedValue != nil {
            Text(title).font(.caption).foregroundStyle(.secondary)
            recipientRows(key:key,current:current,changes:changes)
        } else {
            VStack(alignment:.leading,spacing:6) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                if let current {
                    ForEach(current.indices,id:\.self) { index in Text(verbatim:personLabel(current[index])) }
                    if current.isEmpty { Text("None").foregroundStyle(.secondary) }
                } else { Text("Stored value unavailable. Preserved unless explicitly replaced.").font(.footnote) }
                HStack {
                    Button(current?.isEmpty == false ? LocalizedStringKey("Edit recipients") : LocalizedStringKey("Add recipient")) { changes.wrappedValue = current?.isEmpty == false ? current : [.init()] }
                        .accessibilityIdentifier("dc-replace-\(key)").accessibilityLabel(Text(roleAction(key,replace:true)))
                    if current?.isEmpty != true {
                        Spacer();Button("Clear group",role:.destructive) { changes.wrappedValue = [] }
                            .accessibilityIdentifier("dc-clear-\(key)").accessibilityLabel(Text(roleAction(key,replace:false)))
                    }
                }.buttonStyle(.borderless)
            }
        }
    }
    #endif

    @ViewBuilder private func editor(_ draft: Composition.Selection, _ form: Binding<Composition.Edit>) -> some View {
        let sender = (draft.options ?? []).first { $0.id == form.wrappedValue.sender && $0.canSend } ?? draft.from
        Section {
            // Default shows the actual bound sender, not an opaque action.
            // The nil choice preserves that sender; choosing another is a
            // normal explicit edit that will be reviewed before saving.
            Picker("From",selection:form.sender) {
                Text(verbatim:identityLabel(draft.from)).tag(String?.none)
                ForEach((draft.options ?? []).filter { $0.canSend && $0.id != draft.from.id }) { item in
                    Text(verbatim:identityLabel(item)).tag(Optional(item.id))
                }
            }
            .accessibilityIdentifier("dc-current-sender")
            .accessibilityValue(Text(verbatim:identityLabel(sender)))
            #if FLAREMAIL_REAL_V2
            compactRecipients("To",key:"to",current:draft.to,changes:form.to)
            compactRecipients("Cc",key:"cc",current:draft.cc,changes:form.cc)
            #endif
        }
        #if !FLAREMAIL_REAL_V2
        recipients("To",key:"to",current:draft.to,changes:form.to)
        recipients("Cc",key:"cc",current:draft.cc,changes:form.cc)
        #endif
        Section {
            TextField("Subject",text:form.subject).accessibilityIdentifier("dc-subject")
            TextEditor(text:form.body).frame(minHeight:120).accessibilityLabel("Plain text")
                .accessibilityIdentifier("dc-body")
        }
        Section {
            DisclosureGroup("Bcc and Reply-To") {
                Text(draft.hasBcc == true ? "Hidden or unavailable. Preserved by default." : "No stored blind copies.")
                    .font(.footnote)
                recipientRows(key:"bcc",current:nil,changes:form.bcc)
                Picker("Reply-To",selection:form.reply) {
                    Text("Keep stored reply address").tag(String?.none)
                    Text("Clear reply address").tag(Optional(""))
                    ForEach((draft.options ?? []).filter(\.canReceive)) { item in
                        Text(verbatim:item.email).tag(Optional(item.id))
                    }
                }
                if let addresses = draft.replyTo {
                    ForEach(addresses.indices,id:\.self) { index in
                        Text(verbatim:addresses[index].email)
                    }
                } else { Text("Stored value unavailable. Preserved unless explicitly replaced.").font(.footnote) }
                #if !FLAREMAIL_REAL_V2
                Text("Reply-To is draft metadata. Existing Web sends do not transmit it.").font(.footnote)
                #endif
            }
            #if !FLAREMAIL_REAL_V2
            Button("Review draft changes") {
                invalid = !model.reviewComposition(form.wrappedValue,stamp:page.stamp)
            }.accessibilityIdentifier("dc-review")
            #endif
            if invalid { Text("Make a change and check the addresses, duplicates and field sizes.") }
            Text("Changes stay here until confirmed. Backgrounding closes this editor and discards local changes.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        attachments(draft.attachments)
    }

    @ViewBuilder private func originalFiles(_ draft: Composition.Selection, _ localEdit: Composition.Edit) -> some View {
        let flow = page.forwardCopy
        Section("Original attachments") {
            switch flow.phase {
            case .idle, .unavailable:
                if flow.didCopy {
                    Label("Attachment added to draft. Nothing sent.",systemImage:"checkmark.circle")
                        .foregroundStyle(.secondary).accessibilityIdentifier("dc-original-copied")
                }
                if flow.phase == .unavailable {
                    Text("Could not verify the original attachment or this draft. No new copy was confirmed.")
                        .font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("dc-original-unavailable")
                }
                Button {
                    guard current, phase == .active, !dirty else { return }
                    task = Task { await model.loadForwardOriginalFiles(window:opening.id,edit:localEdit) }
                } label: {
                    Label("Choose original attachment",systemImage:"paperclip")
                }
                .disabled(dirty || draft.attachments.count >= 10)
                .accessibilityIdentifier("dc-original-choose")
                if dirty {
                    Text("Save your draft changes before adding an original attachment.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("dc-original-dirty")
                }
            case .loading:
                ProgressView()
                Button("Cancel",role:.cancel) { cancelOriginalCopy() }
                    .accessibilityIdentifier("dc-original-cancel")
            case .choices:
                if flow.rows.isEmpty { Text("No eligible original attachments.").foregroundStyle(.secondary) }
                ForEach(Array(flow.rows.enumerated()),id:\.element.id) { index,row in
                    Button {
                        guard current, phase == .active, !dirty else { return }
                        task = Task { await model.chooseForwardOriginalFile(row.id,window:opening.id,edit:localEdit) }
                    } label: {
                        Label {
                            VStack(alignment:.leading) {
                                Text(verbatim:row.filename)
                                Text(verbatim:ByteCountFormatter.string(fromByteCount:Int64(row.size),countStyle:.file)).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName:"doc") }
                    }
                    .disabled(dirty)
                    .accessibilityIdentifier("dc-original-file-\(index)")
                }
                Button("Cancel",role:.cancel) { cancelOriginalCopy() }
                    .accessibilityIdentifier("dc-original-cancel")
            case .review:
                if let row = flow.selected, let review = flow.reviewID {
                    LabeledContent("Attachment") {
                        VStack(alignment:.trailing) {
                            Text(verbatim:row.filename)
                            Text(verbatim:ByteCountFormatter.string(fromByteCount:Int64(row.size),countStyle:.file)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("Copy only this attachment to this draft. Nothing is sent.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Add to draft") {
                        guard current, phase == .active, !dirty else { return }
                        task = Task { await model.confirmForwardCopy(review,window:opening.id,edit:localEdit) }
                    }.disabled(dirty).accessibilityIdentifier("dc-original-confirm")
                    if dirty {
                        Text("Cancel and save your draft changes before continuing.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Button("Cancel",role:.cancel) { cancelOriginalCopy() }
                    .accessibilityIdentifier("dc-original-cancel")
            case .submitting:
                ProgressView("Checking attachment copy…")
            case .unknown:
                Text("The result is unknown. Do not repeat this operation.")
                    .accessibilityIdentifier("dc-original-unknown")
                Button("Check receipt") {
                    guard current, phase == .active else { return }
                    task = Task { await model.lookupForwardCopy(window:opening.id) }
                }.accessibilityIdentifier("dc-original-lookup")
            }
        }
    }

    private func cancelOriginalCopy() {
        task?.cancel()
        task = nil
        model.cancelForwardCopy(window:opening.id)
    }

    private func fileInfo(_ file: Composition.File) -> some View {
        VStack(alignment:.leading) {
            Text(verbatim:file.filename)
            Text(verbatim:"\(file.contentType) · \(file.size) B").font(.caption)
            Text(verbatim:file.sha256).font(.caption2)
        }
    }

    @ViewBuilder private func attachments(_ files: [Composition.File]) -> some View {
        if !files.isEmpty {
            if page.isAdoptedDraft {
                Section("Draft attachments") {
                    ForEach(files) { file in
                        Label {
                            VStack(alignment:.leading) {
                                Text(verbatim:file.filename)
                                Text(verbatim:ByteCountFormatter.string(fromByteCount:Int64(file.size),countStyle:.file)).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName:"paperclip") }
                    }
                }
            } else { Section("Attachment references only") { ForEach(files) { fileInfo($0) } } }
        }
    }

    @ViewBuilder private func change(_ value: String, title: LocalizedStringKey, clear: LocalizedStringKey) -> some View {
        if value.isEmpty { Text(clear).bold() }
        else {
            Text(title).bold()
            if value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { Text("Whitespace only") }
            Text(verbatim:value)
        }
    }

    @ViewBuilder private func confirmation(_ draft: Composition.Selection, _ review: Composition.Review) -> some View {
        let value = review.edit
        Section("Review draft changes") {
            Text("Only chosen fields will change. Attachments and threading are preserved. Nothing will be sent.")
            if !value.subject.utf8.elementsEqual(draft.subject.utf8) {
                change(value.subject, title:"New subject", clear:"Clear subject")
            }
            if !value.body.utf8.elementsEqual((draft.body ?? "").utf8) {
                change(value.body, title:"New body", clear:"Clear body")
            }
            if let id = value.sender, let sender = draft.options?.first(where:{ $0.id == id }) {
                Text("From")
                Text(verbatim:sender.email)
            }
            if let reply = value.reply {
                if reply.isEmpty { Text("Clear reply address") }
                else if let item = draft.options?.first(where:{ $0.id == reply }) {
                    Text("Reply-To")
                    Text(verbatim:item.email)
                }
            }
        }
        if let bcc = value.bcc { people(bcc.isEmpty ? "Clear Bcc" : "Replace Bcc", bcc) }
        else { Text("Bcc unchanged").accessibilityIdentifier("dc-bcc-kept") }
        if let to = value.to { people(to.isEmpty ? "Clear To" : "Replace To",to) }
        if let cc = value.cc { people(cc.isEmpty ? "Clear Cc" : "Replace Cc",cc) }
        attachments(draft.attachments)
        Section {
            Button("Confirm draft change") { task = Task { await model.confirmComposition(review.id) } }
                .accessibilityIdentifier("dc-confirm")
            Button("Continue editing") { model.cancelCompositionReview() }.accessibilityIdentifier("dc-back")
        }
    }

    @ViewBuilder private func choose(_ source: Composition.Selection) -> some View {
        let singleReplyAvailable = model.canPrepareSingleReply(stamp:page.stamp)
        if opening.readerReply == nil {
            Picker("Prepare",selection:$mode) {
                if singleReplyAvailable { Text("Reply").tag(Composition.Mode.reply) }
                Text("Reply all").tag(Composition.Mode.replyAll)
                Text("Forward").tag(Composition.Mode.forward)
            }.pickerStyle(.segmented)
            .onChange(of:mode) { files = [] }
        }
        Toggle("Include verified plain text",isOn:$quote).accessibilityIdentifier("dc-quote")
        if mode == .forward {
            #if FLAREMAIL_DRAFT_SIMULATION
            Text("A simulated forward starts without recipients. Include plain text only. Add sample files after saving.")
            #else
            Text("Forward starts without recipients. Save verified text as a draft to choose original attachments there. File references below stay preview-only.")
            if source.supportsFiles {
                ForEach(source.attachments.filter(\.canReference)) { file in
                    Button {
                        if let i = files.firstIndex(of:file.id) { files.remove(at:i) }
                        else if files.count < 3 { files.append(file.id) }
                    } label: {
                        HStack {
                            Image(systemName:files.contains(file.id) ? "checkmark.circle.fill" : "circle")
                            fileInfo(file)
                        }
                    }
                    .disabled(files.count >= 3 && !files.contains(file.id))
                    .accessibilityAddTraits(files.contains(file.id) ? .isSelected : [])
                }
            }
            #endif
        }
        Button("Confirm source and preview") {
            let stamp = page.stamp, chosen = files, include = quote, choice = mode
            task = Task { await model.previewComposition(choice,quote:include,files:chosen,stamp:stamp) }
        }
        .accessibilityIdentifier("dc-preview")
        .disabled((mode == .forward && !quote && files.isEmpty) || (mode == .reply && !singleReplyAvailable))
    }

    @ViewBuilder private func candidate(_ result: Composition.Candidate) -> some View {
        Text("Preview only. Nothing has been saved or sent.").accessibilityIdentifier("dc-local")
        Text(verbatim:result.subject).accessibilityIdentifier("dc-result")
        people("To",result.to)
        if opening.readerReply == nil { people("Cc",result.cc) }
        else { Text("One recipient. No copies or attachments.").font(.footnote).foregroundStyle(.secondary) }
        LabeledContent("From") { Text(verbatim:result.from.name + " <" + result.from.email + ">") }
        if result.inReplyTo != nil || result.references != nil {
            DisclosureGroup("Thread details") {
                if let thread = result.inReplyTo { LabeledContent("In reply to") { Text(verbatim:thread) } }
                if let refs = result.references { LabeledContent("References") { Text(verbatim:refs) } }
            }
        }
        if opening.readerReply == nil { attachments(result.attachments) }
        if candidateAccepted {
            TextEditor(text:$note).frame(minHeight:160).accessibilityLabel("Plain text")
        } else {
            if !result.body.isEmpty { Text(verbatim:result.body).accessibilityIdentifier("dc-quote-text") }
            else { Text("Original text excluded") }
            if !result.attachments.isEmpty {
                Text("File references stay local. To save text only, close and preview again without files.")
            } else if let id = page.sourceReviewID {
                Button("Save preview as draft") { confirming = true }
                    .accessibilityIdentifier("dc-create")
                    .alert("Create this draft without sending?",isPresented:$confirming) {
                        Button("Create draft") {
                            task = Task {
                                guard current, phase == .active else { return }
                                await model.confirmSourceDraft(id)
                                await continueWithCreatedDraft()
                            }
                        }
                        Button("Cancel",role:.cancel) {}
                    } message: {
                        Text("Save the reviewed text and visible recipients only. No Bcc or attachments.")
                    }
            } else if model.mailboxEditsEnabled {
                Text("Saving unavailable. Check pending creation in Drafts or refresh the original.")
            } else {
                Text("To save a preview, enable mailbox changes for this session before opening the message.")
            }
            Button("Use as local text") {
                guard current else { return }
                model.useLocalCandidate(stamp:page.stamp)
                note = result.body
                candidateAccepted = true
            }.accessibilityIdentifier("dc-use-local")
        }
    }

    @ViewBuilder private var creationResult: some View {
        let state = model.creation
        switch state.phase {
        case .busy: ProgressView()
        case .unknown:
            Text("Creation unconfirmed. Check the receipt here or in Drafts. Do not repeat.")
                .accessibilityIdentifier("dc-create-unknown")
            Button("Check creation receipt") {
                task = Task {
                    guard current, phase == .active, page.sourceCreationWindow == model.creation.windowID else { return }
                    await model.lookupCreation()
                    await continueWithCreatedDraft()
                }
            }.accessibilityIdentifier("dc-create-check")
            #if FLAREMAIL_REAL_V2
            Button("Check durable creation record") {
                task = Task {
                    guard current, phase == .active, page.sourceCreationWindow == model.creation.windowID else { return }
                    let committed = await model.lookupDurableCreation()
                    if current, committed, model.creation.phase == .priorCommitted, note.isEmpty {
                        candidateAccepted = false
                    }
                }
            }.accessibilityIdentifier("dc-durable-check")
            if state.durableRecord == .unavailable { DurableCreationRecordStatus(.unavailable) }
            #endif
        #if FLAREMAIL_REAL_V2
        case .priorCommitted:
            if let record = state.durableRecord, record != .unavailable {
                DurableCreationRecordStatus(record)
                if let id = state.receiptID {
                    DisclosureGroup("Receipt details") { Text(verbatim:id).font(.caption.monospaced()) }
                }
            } else {
                Text("Could not verify creation. Check pending operations in Drafts before preparing another preview.")
            }
        #endif
        case .committed:
            Text("Draft creation confirmed. No mail sent.").accessibilityIdentifier("dc-created")
            if let id = state.receiptID {
                DisclosureGroup("Receipt details") {
                    Text(verbatim:id).font(.caption.monospaced())
                        .accessibilityIdentifier("dc-receipt-id")
                }
            }
            Text("Open Drafts with the original identity to review current contents.")
            Button("Check current draft version") {
                task = Task {
                    guard current, phase == .active, page.sourceCreationWindow == model.creation.windowID else { return }
                    await model.checkCreatedVersion()
                }
            }.disabled(state.checking)
            if let matches = state.currentVersion {
                if matches { Text("The current draft matches the creation version.") }
                else { Text("Current version unavailable or changed.") }
            }
        default:
            Text("Could not verify creation. Check pending operations in Drafts before preparing another preview.")
        }
    }
}

#if FLAREMAIL_REAL_V2
/// A durable create observation describes only the original committed
/// operation, not a current draft snapshot, send result, or retry action.
private struct DurableCreationRecordStatus: View {
    let record: DraftCreation.DurableRecord
    init(_ record: DraftCreation.DurableRecord) { self.record = record }
    var body: some View {
        switch record {
        case .active:
            Text("Creation confirmed. The draft is active. Close and open its current version in Mail by identity → Drafts.")
                .accessibilityIdentifier("create-durable-active")
        case .notActive:
            Text("Creation confirmed. The original draft is no longer active. This check did not recreate or send it.")
                .accessibilityIdentifier("create-durable-inactive")
        case .unavailable:
            Text("Durable creation record unavailable. The original operation remains pending. Do not repeat creation.")
                .font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("create-durable-unavailable")
        }
    }
}
#endif

private struct DraftFilesPanel: View {
    let model: SelfHostedInbox
    let opening: CompositionOpening
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var task: Task<Void,Never>?
    @State private var picking = false
    @State private var exporting = false
    @State private var closing = false
    @State private var name = ""
    @State private var renaming: String?
    private var state: DraftAttachments { model.draftFiles }
    private var active: Bool {
        !closing && model.mailboxEditsEnabled && model.status == .ready &&
        state.id == opening.id && scene == .active
    }

    var body: some View {
        NavigationStack {
            List {
                if active {
                    if !opening.adopted {
                        Section("Selected draft") {
                            if let subject = state.subject { Text(verbatim:subject).font(.headline) }
                            if let sender = state.sender { Text(verbatim:sender) }
                        }
                    }
                    switch state.phase {
                    case .idle, .loading, .importing, .saving: ProgressView()
                    case .ready: files
                    case .review:
                        if let review = state.review { confirmation(review) }
                    case .blocked:
                        Text("Cannot verify this draft. Check pending changes or refresh Mail by identity.")
                    case .empty:
                        Text("No pending attachment operation on this device.")
                    case .unknown:
                        Text("Attachment change unconfirmed. Check the receipt only. An expired or missing receipt keeps changes locked.")
                            .accessibilityIdentifier("df-unknown")
                        Button("Check attachment receipt") { lookup() }.accessibilityIdentifier("df-lookup")
                    case .confirmed:
                        Text("Attachment change confirmed. Refresh the draft to see its current state.")
                            .accessibilityIdentifier("df-confirmed")
                        if state.mayReselect {
                            Button("Check current draft version") {
                                task = Task { if active { await model.checkDraftFileVersion(window:opening.id) } }
                            }.accessibilityIdentifier("df-reselect")
                            if let matches = state.current {
                                if matches { Text("The current draft matches the recorded version.").accessibilityIdentifier("df-current") }
                                else { Text("Current version unavailable or changed.") }
                            }
                        }
                    }
                }
            }
            .id(state.phase)
            .privacySensitive()
            .navigationTitle("Draft attachments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Close") { close() }.accessibilityIdentifier("df-close")
                }
            }
        }
        .interactiveDismissDisabled()
        .fileImporter(isPresented:$picking,allowedContentTypes:[.data],allowsMultipleSelection:false) { result in
            guard active, case .success(let urls) = result, urls.count == 1, let url = urls.first else { return }
            task = Task { if active { await model.importDraftFile(url,window:opening.id) } }
        }
        .task {
            guard active else { close(); return }
            if opening.adopted { await model.loadAdoptedDraftFiles(window:opening.id) }
            else if let row = opening.row { await model.openDraftFiles(row,window:opening.id) }
            else { await model.lookupDraftFileReceipt(window:opening.id) }
            if state.phase == .idle { close() }
        }
        .task(id:model.draftFilePreviewID) {
            guard let id = model.draftFilePreviewID else { return }
            do { try await Task.sleep(for:.seconds(300)) } catch { return }
            guard model.draftFilePreviewID == id else { return }
            closePreview()
        }
        .sheet(isPresented:$exporting,onDismiss:closePreview) {
            if !closing, state.id == opening.id, let url = model.draftFileCopyURL(window:opening.id) {
                #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("--fixture-draft-files") ||
                    ProcessInfo.processInfo.arguments.contains("--fixture-adopted-draft-files") {
                    Button("Cancel simulated export") { closePreview() }
                        .accessibilityIdentifier("df-export-cancel-fixture")
                } else { FilesCopyPicker(source:url,finish:closePreview) }
                #else
                FilesCopyPicker(source:url,finish:closePreview)
                #endif
            }
        }
        .onChange(of:model.draftFilePreviewID) { _, id in if id == nil { exporting = false } }
        .onChange(of:state.id) { _, id in if id != opening.id { close() } }
        .onChange(of:scene) { _, next in
            if next == .background { close() }
            else if next != .active && !exporting && !picking { closePreview() }
        }
        .onDisappear { clear() }
    }

    private func clear() {
        closing = true
        picking = false
        exporting = false
        name = ""
        renaming = nil
        task?.cancel()
        task = nil
        model.closeDraftFiles(opening.id)
    }

    private func close() {
        guard !closing else { return }
        clear()
        dismiss()
    }

    private func closePreview() {
        task?.cancel()
        task = nil
        exporting = false
        model.dismissDraftPreview(window:opening.id)
    }

    private func lookup() {
        task = Task { if active { await model.lookupDraftFileReceipt(window:opening.id) } }
    }

    private func chooseFile() {
        closePreview()
        #if FLAREMAIL_DRAFT_SIMULATION
        model.addSimulationFixture(window:opening.id)
        #else
        #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--fixture-draft-files") ||
            ProcessInfo.processInfo.arguments.contains("--fixture-adopted-draft-files") {
            model.stageSyntheticAttachment(window:opening.id)
            return
        }
        #endif
        picking = true
        #endif
    }

    @ViewBuilder private var files: some View {
        if opening.adopted && state.adoptedDidChange {
            Label("Draft attachments saved. No mail sent.",systemImage:"checkmark.circle")
                .foregroundStyle(.secondary).accessibilityIdentifier("df-adopted-saved")
        }
        if state.invalid {
            Text("Check filename, file access and size limits. No change was submitted.").foregroundStyle(.red)
        }
        if let id = renaming, let file = state.files.first(where:{ $0.id == id }) {
            Section("Rename attachment") {
                Text(verbatim:file.filename)
                TextField("New filename",text:$name).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().accessibilityIdentifier("df-filename")
                Button("Review new name") {
                    model.renameDraftFile(id,to:name,window:opening.id)
                    if state.phase == .review { renaming = nil; name = "" }
                }.accessibilityIdentifier("df-review-name")
                Button("Cancel",role:.cancel) { renaming = nil; name = "" }
            }
        } else {
            Section {
                #if FLAREMAIL_DRAFT_SIMULATION
                Text("Only a built-in sample text file is available in this simulation.")
                Button("Add sample file") { chooseFile() }
                    .disabled(!state.canAdd).accessibilityIdentifier("df-add")
                #else
                Button("Choose one file") { chooseFile() }
                    .disabled(!state.canAdd || picking).accessibilityIdentifier("df-add")
                #endif
                Text("Up to 8 MiB per file, 10 files and 12 MiB total. Review before uploading.").font(.footnote)
            }
            ForEach(state.files) { file in
                Section {
                    Text(verbatim:file.filename).accessibilityIdentifier("df-name")
                    Text(verbatim:"\(file.contentType) · \(file.size) B").font(.caption).foregroundStyle(.secondary)
                    #if !FLAREMAIL_DRAFT_SIMULATION
                    Button("Preview or download",systemImage:"doc") {
                        closePreview()
                        task = Task { if active { await model.previewDraftFile(file.id,window:opening.id) } }
                    }.accessibilityIdentifier("df-preview")
                    #endif
                    if model.draftFilePreviewAttachmentID == file.id, let presentation = model.draftFilePresentation {
                        previewContent(presentation)
                    }
                    Button("Rename attachment") { closePreview(); renaming = file.id; name = "" }
                        .accessibilityIdentifier("df-rename")
                    Button("Review removal") { model.removeDraftFile(file.id,window:opening.id) }
                        .accessibilityIdentifier("df-remove")
                }
            }
        }
    }

    @ViewBuilder private func previewContent(_ presentation: SelfHostedInbox.DraftFilePresentation) -> some View {
        switch presentation {
        case .loading, .saving, .picking: ProgressView()
        case .text(let text):
            ScrollView {
                Text(verbatim:text).font(.body.monospaced()).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }.frame(maxHeight:260).accessibilityIdentifier("df-verified-text")
        case .raster(let data):
            if let image = UIImage(data:data) {
                Image(uiImage:image).resizable().scaledToFit()
                    .frame(maxHeight:320).accessibilityLabel(Text("Verified attachment preview"))
                    .accessibilityIdentifier("df-verified-image")
            }
            Text("First page or frame only.").font(.caption).foregroundStyle(.secondary)
        case .saveOnly:
            Text("No safe preview. Save only if you trust this file.").font(.footnote)
                .accessibilityIdentifier("df-verified-file")
        case .unavailable:
            Text("Could not verify the current attachment.").accessibilityIdentifier("df-preview-unavailable")
        }
        switch presentation {
        case .text, .raster, .saveOnly:
            Button("Save to Files",systemImage:"square.and.arrow.down") {
                task = Task {
                    guard active else { return }
                    await model.prepareDraftFileCopy(window:opening.id)
                    if active, !Task.isCancelled, model.draftFileCopyURL(window:opening.id) != nil {
                        exporting = true
                    }
                }
            }.accessibilityIdentifier("df-export-save")
        default: EmptyView()
        }
        Button("Close preview",role:.cancel) { closePreview() }
            .accessibilityIdentifier("df-preview-close")
    }

    @ViewBuilder private func confirmation(_ review: DraftAttachments.Review) -> some View {
        Section("Review attachment change") {
            if let original = review.original {
                Text(verbatim:original.id).font(.caption)
                if review.action == .rename { Text(verbatim:original.filename).foregroundStyle(.secondary) }
            }
            Text(verbatim:review.filename).bold().accessibilityIdentifier("df-review-file")
            Text(verbatim:"\(review.contentType) · \(review.size) B")
            Text(verbatim:review.sha256).font(.caption.monospaced())
            Text("Only this attachment will change. No mail will be sent.")
            Button(role:review.action == .remove ? .destructive : nil) {
                task = Task { if active { await model.confirmDraftFile(review.id,window:opening.id) } }
            } label: {
                switch review.action {
                case .add: Text("Confirm upload")
                case .rename: Text("Confirm rename")
                case .remove: Text("Confirm removal")
                }
            }.accessibilityIdentifier("df-confirm")
            Button("Cancel",role:.cancel) { model.cancelDraftFileReview(window:opening.id) }
                .accessibilityIdentifier("df-cancel")
        }
    }
}

private struct IdentityCountBrowser: View {
    @State private var managing: CompositionOpening?
    @State private var composing: CompositionOpening?
    let model: SelfHostedInbox
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var request: Task<Void, Never>?
    @State private var started = false
    @State private var editingSearch = false
    @State private var criteria = MailboxSearchForm()
    private var swipeOptions = DeviceMailSwipeOptions()
    @Environment(\.layoutDirection) private var swipeLayoutDirection

    private func revise(_ page: IdentityMail, _ action: IdentityMail.Action) {
        request?.cancel()
        editingSearch = false
        criteria = MailboxSearchForm()
        request = Task { await model.reviseIdentityMail(page, action) }
    }

    var body: some View {
        let state = model.identityCounts
        NavigationStack {
            List {
                if let page = state.mail {
                    if let reading = page.reading {
                        VStack(alignment: .leading, spacing: 4) { summary(reading.row) }
                        if phase != .active && page.criteria != nil {
                            EmptyView()
                        } else if let text = reading.text {
                            if text.isEmpty {
                                Text("No plain text available.")
                            } else {
                                Text(verbatim: text)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .privacySensitive()
                                    .accessibilityIdentifier("identity-plain-text")
                            }
                        } else if reading.failed {
                            if page.criteria != nil {
                                Text("Read-only summary. Active result unavailable. Refine your search or search again.")
                                    .accessibilityIdentifier("identity-search-summary-only")
                            } else {
                                Text("Could not verify this message. Return to the list and refresh.")
                            }
                        } else {
                            ProgressView()
                        }
                    } else if editingSearch {
                        MailSearchCriteriaFields(form: $criteria)
                        if criteria.invalidDates {
                            Text("Check the date range.")
                        } else if !criteria.isEmpty && !IdentityMail.canSearch(criteria) {
                            Text("Use a single line per field and up to 200 UTF-16 code units in total.")
                        }
                    } else {
                        if page.label != nil {
                            labelFilters(page)
                        }
                        if state.selected?.supportsSearch == true {
                            Button {
                                criteria = page.criteria ?? MailboxSearchForm()
                                editingSearch = true
                            } label: {
                                Label("Search and filter", systemImage: "magnifyingglass")
                                    .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                            }
                            .disabled(page.loading)
                            .accessibilityIdentifier("identity-search")
                        }
                        if page.criteria != nil {
                            Section {
                                Text(verbatim: page.query).accessibilityIdentifier("identity-applied-query")
                                Button("Clear search") { revise(page, .clear) }
                                    .accessibilityIdentifier("identity-search-clear")
                            } header: { Text("Applied search") } footer: {
                                if page.rows.contains(where: page.canVerify) {
                                    Text("Check up to 120 active matches before reading. Requires server support.")
                                } else {
                                    Text("Search results show summaries only.")
                                }
                            }
                        }
                        if page.label != nil && page.criteria == nil {
                            Text("Matching messages across folders. Summaries only.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if page.scope == .starred && page.criteria == nil {
                            Text("Starred messages across folders. Summaries only.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        messages(page)
                    }
                } else if let selected = state.selected {
                    Button("Back to identities") {
                        request?.cancel()
                        model.backToCountIdentities()
                    }
                    Text(verbatim: selected.name)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    if let catalog = state.catalog {
                        labelCatalog(catalog)
                    } else if let totals = state.totals {
                        Section {
                            count("Unread", totals.unreadCount, scope: .unread)
                            count("Inbox", totals.inboxCount, scope: .inbox)
                        }
                        Section {
                            count("Archive", totals.archiveCount, scope: .archive)
                            count("Sent", totals.sentCount, scope: .sent)
                            count("Drafts", totals.draftsCount, scope: .drafts)
                            if selected.supportsSearch {
                                count("Starred", totals.starredCount, scope: .starred)
                            } else {
                                count("Starred", totals.starredCount, id: "starred")
                            }
                            count("Trash", totals.trashCount, id: "trash")
                        }
                    }
                } else {
                    if model.mailboxEditsEnabled {
                        Button("Check attachment receipt") { managing = .init(id:model.draftFiles.id,row:nil) }
                            .accessibilityIdentifier("df-recover")
                    }
                    Button("Check draft change receipt") { composing = .init(id:model.composition.windowID,row:nil) }
                        .accessibilityIdentifier("dc-recover")
                    options("Domains", state.options.filter { $0.kind == .domain })
                    options("Addresses", state.options.filter { $0.kind == .address })
                }
                if state.loading {
                    ProgressView()
                } else if state.failed {
                    Text("Counts unavailable. Refresh or choose another identity.")
                } else if started && state.options.isEmpty {
                    Text("No mailbox identities.")
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let page = state.mail, let selected = state.selected {
                    VStack(alignment: .leading, spacing: 4) {
                        if editingSearch {
                            Text("Search and filter").font(.subheadline)
                        } else if page.reading != nil {
                            Button("Back to messages") {
                                request?.cancel()
                                model.closeIdentityText()
                            }
                            .frame(minHeight: 44)
                        } else if page.label != nil {
                            Button("Back to labels") {
                                request?.cancel()
                                model.backToCounts()
                            }
                            .frame(minHeight: 44)
                        } else {
                            Button("Back to counts") {
                                request?.cancel()
                                model.backToCounts()
                            }
                            .frame(minHeight: 44)
                        }
                        Text(verbatim: selected.name).font(.headline).accessibilityAddTraits(.isHeader)
                        if let label = page.label {
                            Text(verbatim: label.name).font(.subheadline).accessibilityIdentifier("identity-label-name")
                        }
                        if page.reading != nil || editingSearch {
                            if page.category != .all { Text(categoryTitle(page.category)).font(.subheadline) }
                        } else if page.scope == .inbox || page.scope == .unread {
                            Menu {
                                ForEach(IdentityMail.Category.allCases, id: \.self) { category in
                                    Button(categoryTitle(category)) {
                                        revise(page, .category(category))
                                    }
                                }
                            } label: {
                                Label(categoryTitle(page.category), systemImage: "line.3.horizontal.decrease.circle")
                                    .frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("identity-category")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                    .background(FlareMailDesign.surface)
                }
            }
            .navigationTitle(title(state.mail?.scope))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if editingSearch {
                        Button("Cancel") {
                            editingSearch = false
                            criteria = MailboxSearchForm()
                        }
                    } else { Button("Done") { dismiss() } }
                }
                if state.mail == nil, state.catalog == nil, state.totals != nil,
                   state.selected?.supportsSearch == true {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            request = Task { await model.showIdentityLabels(in: state) }
                        } label: {
                            Label("Labels", systemImage: "tag")
                        }
                        .accessibilityIdentifier("identity-labels")
                    }
                }
                if editingSearch, let page = state.mail {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Search") { revise(page, .search(criteria)) }
                            .disabled(!IdentityMail.canSearch(criteria))
                            .accessibilityIdentifier("identity-search-apply")
                    }
                } else {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            request = Task {
                                if let page = state.mail {
                                    await model.reviseIdentityMail(page, .reload)
                                } else if state.catalog != nil {
                                    await model.showIdentityLabels(in: state)
                                } else if let selected = state.selected {
                                    await model.showCounts(for: selected)
                                } else {
                                    await model.showCountIdentities()
                                }
                            }
                        } label: {
                            if state.mail != nil {
                                Label("Refresh messages", systemImage: "arrow.clockwise")
                            } else if state.catalog != nil {
                                Label("Refresh collection", systemImage: "arrow.clockwise")
                            } else {
                                Label("Refresh counts", systemImage: "arrow.clockwise")
                            }
                        }
                        .disabled(state.loading || state.catalog?.loading == true || state.mail?.loading == true || state.mail?.reading != nil)
                    }
                }
            }
        }
        .sheet(item:$managing) { opening in
            DraftFilesPanel(model:model,opening:opening)
        }
        .sheet(item:$composing) { opening in
            CompositionPanel(model:model,opening:opening)
        }
        .task {
            guard !started else { return }
            started = true
            await model.showCountIdentities()
        }
        .onChange(of: phase) { _, next in
            if next != .active, model.identityCounts.mail?.criteria != nil, model.identityCounts.mail?.reading != nil {
                request?.cancel()
                model.closeIdentityText()
            }
        }
        .onDisappear {
            request?.cancel()
            model.clearIdentityCounts()
        }
    }

    @ViewBuilder private func labelCatalog(_ catalog: IdentityCounts.LabelCatalog) -> some View {
        Button("Back to counts") {
            request?.cancel()
            model.closeIdentityLabels()
        }
        Section {
            if catalog.loading {
                ProgressView()
            } else if catalog.failed {
                Text("Could not load this list. Refresh to try again.")
            } else if catalog.labels.isEmpty {
                Text("No labels yet.")
            } else {
                ForEach(catalog.labels) { label in
                    Button {
                        request = Task { await model.chooseIdentityLabel(label, in: catalog) }
                    } label: {
                        Text(verbatim: label.name)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                }
            }
        } header: {
            Text("Owner labels")
        }
    }

    private func labelFilters(_ page: IdentityMail) -> some View {
        Picker("Filter messages", selection: Binding(
            get: { page.subset },
            set: { revise(page, .subset($0)) }
        )) {
            Text("All messages").tag(MailCollection.Filter.all)
            Text("Unread").tag(MailCollection.Filter.unread)
            Text("Starred").tag(MailCollection.Filter.starred)
        }
        .pickerStyle(.menu)
        .disabled(page.loading)
        .accessibilityIdentifier("identity-label-filter")
    }

    @ViewBuilder private func options(_ title: LocalizedStringKey, _ values: [IdentityCounts.Option]) -> some View {
        if !values.isEmpty {
            Section {
                ForEach(values) { option in
                    Button {
                        request = Task { await model.showCounts(for: option) }
                    } label: {
                        HStack {
                            Text(verbatim: option.name)
                            Spacer()
                            Image(systemName: "chevron.right").accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                }
            } header: { Text(title) }
        }
    }

    private func title(_ scope: IdentityMail.Scope?) -> LocalizedStringKey {
        switch scope {
        case .inbox: "Inbox"
        case .unread: "Unread Inbox"
        case .archive: "Archive"
        case .sent: "Sent"
        case .drafts: "Drafts"
        case .starred: "Starred"
        case .label: "Labels"
        case nil: "Mail by identity"
        }
    }

    @ViewBuilder private func summary(_ row: IdentityMail.Row) -> some View {
        if let origin = row.origin {
            Group {
                switch origin {
                case .inbox: Text("Inbox")
                case .archive: Text("Archive")
                case .sent: Text("Sent")
                case .drafts: Text("Drafts")
                }
            }
            .font(.caption.bold())
            .foregroundStyle(FlareMailDesign.secondaryText)
            .accessibilityIdentifier("starred-origin")
        }
        if !row.read { Text("Unread").font(.caption.bold()).foregroundStyle(FlareMailDesign.action) }
        if row.subject.isEmpty {
            Text("No subject").font(.headline)
        } else {
            Text(verbatim: row.subject).font(.headline)
        }
        Text(row.date, format: .dateTime.year().month().day().hour().minute())
            .font(.caption).foregroundStyle(.secondary)
    }

    private func canSwipeCompose(_ row: IdentityMail.Row) -> Bool {
        phase == .active && managing == nil && composing == nil && model.canStartSwipeComposition(row)
    }

    @ViewBuilder private func identitySwipeButton(_ choice: MailSwipeAction, row: IdentityMail.Row) -> some View {
        if let mode = choice.compositionMode, canSwipeCompose(row) {
            let grant = model.mailboxSwipeConsentToken
            Button {
                guard grant == model.mailboxSwipeConsentToken, canSwipeCompose(row) else { return }
                composing = .init(id: model.composition.windowID, row: row, initialMode: mode, swipeConsent: grant)
            } label: {
                Label(choice.title, systemImage: choice.symbol)
            }
            .tint(choice.tint)
            .accessibilityIdentifier("identity-swipe-" + choice.rawValue)
        }
    }

    @ViewBuilder private func messages(_ page: IdentityMail) -> some View {
        ForEach(page.rows) { row in
            VStack(alignment: .leading, spacing: 4) {
                summary(row)
                if !row.labels.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "tag").accessibilityHidden(true)
                        Text(verbatim: row.labels.map(\.name).joined(separator: " · "))
                    }
                    .font(.subheadline)
                    .foregroundStyle(FlareMailDesign.secondaryText)
                }
                if row.canCompose && (!row.isDraft || model.mailboxEditsEnabled) {
                    Button {
                        guard phase == .active else { return }
                        composing = .init(id:model.composition.windowID,row:row)
                    } label: {
                        Text(row.isDraft ? "Edit draft" : "Prepare response").frame(minHeight:44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("dc-open")
                    .disabled(page.loading || page.failed)
                }
                if row.canCompose && row.isDraft && model.mailboxEditsEnabled {
                    Button("Draft attachments") {
                        guard phase == .active else { return }
                        managing = .init(id:model.draftFiles.id,row:row)
                    }.buttonStyle(.borderless).frame(minHeight:44).accessibilityIdentifier("df-open")
                        .disabled(page.loading || page.failed)
                }
                if page.canVerify(row) {
                    Button("Verify and read text") {
                        guard phase == .active else { return }
                        request = Task { @MainActor in
                            guard phase == .active else { return }
                            await model.verifyIdentityText(row)
                        }
                    }
                    .frame(minHeight: 44)
                    .buttonStyle(.borderless)
                    .accessibilityHint(Text(verbatim: row.subject))
                    .accessibilityIdentifier("identity-search-verify")
                } else if row.canReadText {
                    Button {
                        request = Task { await model.openIdentityText(row) }
                    } label: {
                        Label("Read plain text", systemImage: "doc.plaintext")
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .disabled(page.loading)
                    .accessibilityHint(Text(verbatim: row.subject))
                    .accessibilityIdentifier("identity-read-text")
                }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                identitySwipeButton(swipeOptions.action(on: .leading, layout: swipeLayoutDirection), row: row)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                identitySwipeButton(swipeOptions.action(on: .trailing, layout: swipeLayoutDirection), row: row)
            }
        }
        if page.loading {
            ProgressView()
        } else if page.failed {
            Text("Could not verify this page. Refresh or go back to counts.")
        } else if page.rows.isEmpty {
            Text("No messages")
        } else if page.hasMore {
            Button("Load more messages") {
                request = Task { await model.moreIdentityMail() }
            }
        }
    }

    private func count(_ title: LocalizedStringKey, _ value: Int, scope: IdentityMail.Scope) -> some View {
        Button {
            request = Task { await model.showIdentityMail(scope) }
        } label: {
            HStack {
                LabeledContent(title) { Text(value, format: .number).monospacedDigit() }
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value, format: .number))
        .accessibilityIdentifier("identity-\(scope.rawValue)")
    }

    private func count(_ title: LocalizedStringKey, _ value: Int, id: String) -> some View {
        LabeledContent(title) { Text(value, format: .number).monospacedDigit() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(value, format: .number))
            .accessibilityIdentifier("identity-\(id)")
    }
}

private struct OrganizationBrowser: View {
    let model: SelfHostedInbox
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var request: Task<Void, Never>?
    @State private var editing: Organization.Label?
    @State private var name = ""
    @State private var folder: IdentityMail.Scope = .inbox
    @State private var filterCategory = IdentityMail.Category.all
    @State private var showingCategories = false
    @State private var labelID: String?

    private var page: Organization { model.organization }

    var body: some View {
        NavigationStack {
            List {
                switch page.state {
                case .idle, .loading, .submitting: ProgressView()
                case .catalog:
                    if model.mailboxEditsEnabled { catalog(page) }
                    else { Text("Enable mailbox editing for this session to organize mail.") }
                case .list, .preview:
                    if let address = page.address {
                        Text(verbatim: address.name).font(.headline)
                        source(page)
                    }
                    if page.state == .list { rows(page) }
                    else { actions(page) }
                    refresh
                case .review:
                    if let review = page.review { confirmation(review) }
                case .unknown:
                    if let action = model.pendingOrganizationAction { Text(title(action)).font(.headline) }
                    Text("The result is unknown. Do not repeat this operation.")
                    Button("Check receipt") { request = Task { await model.checkOrganizationReceipt() } }
                case .expired:
                    Text("The receipt expired. The outcome is unresolved. Further organizing is locked.")
                case .confirmed:
                    Text("Operation confirmed. Refresh for current labels and mail.")
                        .accessibilityIdentifier("org-confirmed")
                    refresh
                case .changed:
                    Text("The selection changed. Refresh before reviewing again.")
                    refresh
                case .unavailable:
                    Text("Could not verify the current labels or messages.")
                    Text("Check server support and finish pending edits or receipt checks before selecting again.")
                        .font(.footnote)
                    refresh
                }
            }
            .id(page.state)
            .navigationTitle("Organize mail")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { close(); dismiss() }.accessibilityIdentifier("org-done")
                }
            }
        }
        .onChange(of: page.state) { showingCategories = false }
        .onChange(of: page.selected) { showingCategories = false }
        .task { if phase == .active { await model.loadOrganization() } }
        .onChange(of: phase) { if phase != .active { close(); dismiss() } }
        .onDisappear { close() }
    }

    private func close() {
        request?.cancel()
        editing = nil
        name = ""
        model.clearOrganization()
    }

    private var refresh: some View {
        Button("Refresh labels and mail") {
            editing = nil
            name = ""
            labelID = nil
            request = Task { await model.loadOrganization() }
        }.accessibilityIdentifier("org-refresh")
    }

    @ViewBuilder private func folderText(_ scope: IdentityMail.Scope) -> some View {
        switch scope {
        case .inbox: Text("Inbox")
        case .archive: Text("Archive")
        case .sent: Text("Sent")
        case .drafts: Text("Drafts")
        case .starred: Text("Starred")
        case .label: Text("Label")
        case .unread: Text("Unread")
        }
    }

    @ViewBuilder private func source(_ snapshot: Organization) -> some View {
        HStack {
            folderText(snapshot.scope)
            Spacer()
            if snapshot.scope == .inbox {
                Text(categoryTitle(snapshot.sourceCategory)).foregroundStyle(.secondary)
            } else if let label = snapshot.sourceLabel {
                Text(verbatim: label.name).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func catalog(_ snapshot: Organization) -> some View {
        if let label = editing {
            Section("Labels") {
                Text(verbatim: label.name)
                TextField("New label name", text: $name)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("org-name")
                Text("Use 1–48 characters, up to 96 UTF-8 bytes, with single spaces and a unique name.")
                    .font(.footnote)
                Button("Review rename") {
                    model.reviewOrganization(.renameLabel, label: label, name: name, stamp: snapshot.stamp)
                }
                .disabled(!snapshot.allows(.renameLabel, label: label, name: name))
                .accessibilityIdentifier("org-rename")
                Button("Review label deletion") {
                    model.reviewOrganization(.deleteLabel, label: label, stamp: snapshot.stamp)
                }.accessibilityIdentifier("org-delete")
                Button("Cancel") { editing = nil; name = "" }
            }
        } else {
            Section("Choose a folder and address") {
                Picker("Folder", selection: $folder) {
                    ForEach([IdentityMail.Scope.inbox, .archive, .sent, .drafts, .starred, .label], id: \.self) { scope in
                        folderText(scope).tag(scope)
                    }
                }
                if folder == .inbox {
                    Picker("Category", selection: $filterCategory) {
                        ForEach(IdentityMail.Category.allCases, id: \.self) { item in
                            Text(categoryTitle(item)).tag(item)
                        }
                    }.accessibilityIdentifier("org-category-filter")
                } else if folder == .label {
                    Picker("Label", selection: $labelID) {
                        Text("Choose a label").tag(String?.none)
                        ForEach(snapshot.labels) { item in
                            Text(verbatim: item.name).tag(Optional(item.id))
                        }
                    }
                }
                let selectedLabel = folder == .label ? snapshot.labels.first { $0.id == labelID } : nil
                ForEach(snapshot.options) { option in
                    Button {
                        let chosen = folder
                        let category = chosen == .inbox ? filterCategory : .all
                        request = Task {
                            await model.browseOrganization(option, scope: chosen, category: category,
                                                           label: selectedLabel, stamp: snapshot.stamp)
                        }
                    } label: { Text(verbatim: option.name) }
                    .disabled(folder == .label && selectedLabel == nil)
                    .accessibilityIdentifier("org-address")
                }
            }
            Section("Labels") {
                ForEach(snapshot.labels) { label in
                    Button { editing = label; name = "" } label: { Text(verbatim: label.name) }
                        .accessibilityIdentifier("org-label")
                }
            }
            refresh
        }
    }

    @ViewBuilder private func rows(_ snapshot: Organization) -> some View {
        Section {
            Text("Selected messages").font(.headline)
            Text(verbatim: "\(snapshot.selected.count) / 8")
            Button("Review selection") {
                request = Task { await model.previewOrganization(stamp: snapshot.stamp) }
            }.disabled(snapshot.selected.isEmpty).accessibilityIdentifier("org-preview")
            if !snapshot.selected.isEmpty {
                if snapshot.scope == .inbox {
                    Button("Change category", systemImage: showingCategories ? "chevron.up" : "chevron.down") {
                        showingCategories.toggle()
                    }
                    .accessibilityIdentifier("org-category")
                    if showingCategories {
                        ForEach(IdentityMail.Category.allCases.filter { $0 != .all }, id: \.self) { target in
                            Button(categoryTitle(target)) { file(snapshot, .setCategory, target) }
                                .disabled(!snapshot.canFile(.setCategory, category: target))
                        }
                        Button("Use automatic category") { file(snapshot, .setCategory, nil) }
                            .disabled(!snapshot.canFile(.setCategory, category: nil))
                    }
                }
                Button("Review move to Trash") { file(snapshot, .trash, nil) }
                    .disabled(!snapshot.canFile(.trash, category: nil))
                    .accessibilityIdentifier("org-trash")
            }
        }
        if snapshot.rows.isEmpty { Text("No matching messages.") }
        ForEach(snapshot.rows) { row in
            let selected = snapshot.selected.contains(row)
            Button { model.toggleOrganization(row.id, stamp: snapshot.stamp) } label: {
                HStack {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
                    summary(row)
                }
            }
            .disabled(!selected && snapshot.selected.count >= 8)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("org-item")
        }
        if snapshot.hasMore {
            Button("Load more messages") {
                request = Task { await model.moreOrganization(stamp: snapshot.stamp) }
            }
        }
    }

    private func file(_ snapshot: Organization, _ action: Organization.Action, _ category: IdentityMail.Category?) {
        showingCategories = false
        request = Task { await model.previewFiling(action, category: category, stamp: snapshot.stamp) }
    }

    private func summary(_ item: Organization.Item) -> some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
            if item.reviewSubject.isEmpty { Text("No subject") }
            else { Text(verbatim: item.reviewSubject) }
            Text(verbatim: item.addressEmail)
            Text(verbatim: item.id).font(.caption2)
            if item.folder == "drafts" { Text("Drafts") }
            else if item.folder == "sent" { Text("Sent") }
            else { Text("Inbox") }
            if let category = item.category {
                HStack {
                    Text(categoryTitle(category))
                    if item.categoryOverride == nil { Text("Automatic") } else { Text("Manual") }
                }.font(.caption)
            }
            if item.read { Text("Read") } else { Text("Unread") }
            if item.starred { Text("Starred") }
            if item.archived { Text("Archive") }
            ForEach(item.labels) { label in Text(verbatim: label.name) }
        }
        .font(.subheadline).foregroundStyle(FlareMailDesign.primaryText)
        .frame(maxWidth: .infinity, minHeight: FlareMailDesign.Spacing.minimumHitTarget, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func title(_ action: Organization.Action) -> LocalizedStringKey {
        switch action {
        case .renameLabel: "Rename label"
        case .deleteLabel: "Delete label"
        case .addLabel: "Add label"
        case .removeLabel: "Remove label"
        case .star: "Star"
        case .unstar: "Unstar"
        case .read: "Mark as read"
        case .unread: "Mark as unread"
        case .archive: "Archive"
        case .unarchive: "Move to Inbox"
        case .trash: "Move to Trash"
        case .setCategory: "Change category"
        }
    }

    @ViewBuilder private func actions(_ snapshot: Organization) -> some View {
        Section("Selected messages") {
            ForEach(snapshot.selected) { summary($0) }
        }
        Section("Changes available for every selected message") {
            ForEach(Organization.Action.allCases, id: \.self) { action in
                if snapshot.allows(action) {
                    Button(title(action)) { model.reviewOrganization(action, stamp: snapshot.stamp) }
                        .accessibilityIdentifier("org-\(action.rawValue)")
                }
            }
            ForEach(snapshot.labels) { label in
                ForEach([Organization.Action.addLabel, .removeLabel], id: \.self) { action in
                    if snapshot.allows(action, label: label) {
                        Button { model.reviewOrganization(action, label: label, stamp: snapshot.stamp) } label: {
                            VStack(alignment: .leading) { Text(title(action)); Text(verbatim: label.name) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func confirmation(_ review: Organization.Review) -> some View {
        Section {
            Text(title(review.action)).font(.headline)
            Text(verbatim: model.origin.url.absoluteString).font(.caption)
            if let owner = page.ownerID { Text(verbatim: owner).font(.caption) }
            if let label = review.label { Text(verbatim: label.name) }
            if let name = review.name {
                Text("New label name")
                Text(verbatim: name)
            }
            if review.action == .deleteLabel {
                Text("This removes the label from every linked message. All messages are kept.")
            }
            if !review.items.isEmpty { source(page) }
            if review.action == .trash {
                Text("Move only the selected messages to Trash. Restore them individually from Trash.")
                    .accessibilityIdentifier("org-trash-effect")
            } else if review.action == .setCategory {
                if let category = review.category {
                    LabeledContent("Set manual category") { Text(categoryTitle(category)) }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("org-category-effect")
                } else {
                    Text("Remove the manual category and use automatic classification.")
                        .accessibilityIdentifier("org-reset-effect")
                }
            }
            ForEach(review.items) { summary($0) }
        }
        Section {
            Button("Confirm change", role: [.deleteLabel,.trash].contains(review.action) ? .destructive : nil) {
                request = Task { await model.confirmOrganization(review.id) }
            }.accessibilityIdentifier("org-confirm")
            Button("Cancel") { model.cancelOrganizationReview() }.accessibilityIdentifier("org-cancel")
        }
    }
}


private struct VerifiedCollectionReader: View {
    let model: SelfHostedInbox
    let source: VerifiedCollection.Source
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var request: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                switch source {
                case .archive: Text("Archive").font(.headline)
                case .starred: Text("All starred").font(.headline)
                case .label(let label): Text(verbatim: label.name).font(.headline)
                }
                if let page = model.verifiedCollection, page.source == source {
                    if let item = page.selection {
                        if let identity = page.identity { Text(verbatim: identity.name) }
                        summary(item)
                        if let detail = page.detail {
                            Section("Message headers") {
                                addresses("From", [detail.from])
                                addresses("To", detail.to)
                                addresses("Cc", detail.cc)
                                addresses("Reply-To", detail.replyTo)
                            }
                            Section("Plain text") {
                                if detail.body.isEmpty { Text("Empty message body") }
                                else {
                                    Text(verbatim: detail.body)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .accessibilityIdentifier("verified-message-body")
                                }
                            }
                        }
                    } else if page.failed {
                        if let identity = page.identity { Text(verbatim: identity.name) }
                        Text("Could not verify these messages. Refresh and select again, or return to the original list.")
                        Button("Refresh messages") { reload(page, identity: page.identity) }
                    } else if !page.rows.isEmpty || !page.loading {
                        Menu {
                            Button("All identities") { reload(page, identity: nil) }
                            ForEach(page.options) { option in
                                Button { reload(page, identity: option) } label: { Text(verbatim: option.name) }
                            }
                        } label: {
                            HStack {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                if let identity = page.identity { Text(verbatim: identity.name) }
                                else { Text("All identities") }
                            }
                            .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                        }
                        .disabled(page.loading)
                        .accessibilityIdentifier("verified-identity")
                        Text("Only current matches are listed. Opening a message here keeps its read status.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if page.rows.isEmpty { Text("No matching messages.") }
                        ForEach(page.rows) { item in
                            Button {
                                request = Task { await model.readVerifiedMessage(item.id) }
                            } label: {
                                summary(item)
                            }
                            .disabled(page.loading)
                            .accessibilityIdentifier("verified-message")
                        }
                        if page.hasMore {
                            Button("Load more messages") {
                                request = Task { await model.moreVerifiedMessages(stamp: page.stamp) }
                            }
                            .disabled(page.loading)
                        }
                    }
                    if page.loading { ProgressView() }
                } else {
                    Button("Refresh messages") { request = Task { await model.startVerifiedCollection(source) } }
                }
            }
            .privacySensitive()
            .navigationTitle("Full messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.accessibilityIdentifier("verified-close")
                }
                ToolbarItem(placement: .primaryAction) {
                    if let page = model.verifiedCollection {
                        if page.selection != nil {
                            Button("Back to messages") {
                                request?.cancel()
                                model.backToVerifiedList()
                            }
                        } else if !page.failed {
                            Button { reload(page, identity: page.identity) } label: {
                                Label("Refresh messages", systemImage: "arrow.clockwise")
                            }
                            .disabled(page.loading)
                        }
                    }
                }
            }
        }
        .task { if phase == .active { await model.startVerifiedCollection(source) } }
        .onChange(of: phase) {
            if phase != .active { request?.cancel(); model.closeVerifiedCollection() }
        }
        .onDisappear { request?.cancel(); model.closeVerifiedCollection() }
    }

    private func reload(_ page: VerifiedCollection, identity: IdentityCounts.Option?) {
        request = Task { await model.reloadVerifiedCollection(identity: identity, stamp: page.stamp) }
    }

    private func summary(_ item: VerifiedCollection.Item) -> some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
            if item.subject.isEmpty { Text("No subject").font(.headline) }
            else { Text(verbatim: item.subject).font(.headline) }
            Text(verbatim: item.address).font(.subheadline)
            HStack {
                switch item.folder {
                case "sent": Text("Sent")
                case "drafts": Text("Drafts")
                default: Text("Inbox")
                }
                if item.archived { Image(systemName: "archivebox").accessibilityLabel("Archive") }
                if item.starred { Image(systemName: "star.fill").accessibilityLabel("Starred") }
                if item.unread { Text("Unread") }
            }
            if let date = item.date { Text(date, format: .dateTime.year().month().day().hour().minute()) }
        }
        .font(.caption)
        .foregroundStyle(FlareMailDesign.primaryText)
        .frame(maxWidth: .infinity, minHeight: FlareMailDesign.Spacing.minimumHitTarget, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func addresses(_ title: LocalizedStringKey, _ values: [VerifiedCollection.Address]) -> some View {
        if !values.isEmpty {
            VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                ForEach(values.indices, id: \.self) { index in
                    let value = values[index]
                    if !value.name.isEmpty { Text(verbatim: value.name) }
                    Text(verbatim: value.email).font(.subheadline)
                }
            }
        }
    }
}

private struct MailCollectionBrowser: View {
    @State private var fullMessages = false
    @State private var editingLabel = false
    @State private var draftLabel = ""
    @State private var labelInputInvalid = false
    @State private var newReview: SelfHostedInbox.NewLabelReview?
    @State private var confirmingCreation = false
    @State private var editingSearch = false
    @State private var draftQuery = ""
    @State private var draftFilter: MailCollection.Filter = .all
    let model: SelfHostedInbox
    let section: MailCollection.Section
    var link: SelfHostedInbox.MessageLabelLink? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var request: Task<Void, Never>?
    @State private var started = false

    var body: some View {
        let page = model.collection
        let catalog = section == .labels && page.selected == nil
        NavigationStack {
            List {
                if let reading = page.reading {
                    if let label = page.selected {
                        Text(verbatim: label.name).font(.subheadline)
                    }
                    VStack(alignment: .leading, spacing: 4) { summary(reading.row) }
                    if let text = reading.text {
                        if text.isEmpty {
                            Text("No plain text available.")
                        } else {
                            Text(verbatim: text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("collection-plain-text")
                        }
                    } else if reading.failed {
                        Text("Could not verify this message. Return to the list and refresh.")
                    } else {
                        ProgressView()
                    }
                } else if catalog {
                    if model.mailboxEditsEnabled { createLabelControls }
                    ForEach(page.labels) { label in
                        Button {
                            resetLabelDraft()
                            request = Task { await model.chooseLabel(label.id) }
                        } label: {
                            HStack {
                                Text(verbatim: label.name)
                                Spacer()
                                Image(systemName: "chevron.right").accessibilityHidden(true)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .disabled(page.loading || model.labelCreation == .pending)
                    }
                } else {
                    if let label = page.selected {
                        Button("Back to labels") {
                            request?.cancel()
                            resetSearchDraft()
                            model.backToLabels()
                        }
                        Text(verbatim: label.name).font(.headline).accessibilityAddTraits(.isHeader)
                    }
                    if started { searchControls(page) }
                    ForEach(page.rows) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            summary(row)
                            if row.canReadText {
                                Button {
                                    request = Task { await model.openCollectionText(row) }
                                } label: {
                                    Label("Read plain text", systemImage: "doc.plaintext")
                                        .frame(minHeight: 44)
                                }
                                .buttonStyle(.borderless)
                                .disabled(page.loading)
                                .accessibilityHint(Text(verbatim: row.subject))
                                .accessibilityIdentifier("collection-read-text")
                            }
                        }
                    }
                }
                if page.reading == nil {
                    listStatus(page, catalog: catalog)
                }
            }
            .navigationTitle(section == .starred ? Text("All starred") : Text("Labels"))
            .sheet(isPresented: $fullMessages) {
                if section == .starred {
                    VerifiedCollectionReader(model: model, source: .starred)
                } else if let label = page.selected {
                    VerifiedCollectionReader(model: model, source: .label(label))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .disabled(model.labelCreation == .pending)
                    #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && DEBUG
                    .accessibilityValue(Text(verbatim: FixtureReadAudit.shared.summary))
                    #endif
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !catalog, !page.loading, !page.failed, !editingSearch, page.reading == nil,
                       page.query.isEmpty, page.filter == .all {
                        Button { fullMessages = true } label: {
                            Label("Full messages", systemImage: "doc.text.magnifyingglass")
                        }
                        .accessibilityIdentifier("verified-collection-open")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if page.reading != nil {
                        Button("Back to messages") {
                            request?.cancel()
                            model.closeCollectionText()
                        }
                    } else {
                        Button {
                            resetLabelDraft()
                            request = Task { await model.refreshCollection() }
                        } label: {
                            Label("Refresh collection", systemImage: "arrow.clockwise")
                        }
                        .disabled(page.loading || model.labelCreation == .pending)
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.labelCreation == .pending)
        .alert("Create this label?", isPresented: $confirmingCreation, presenting: newReview) { review in
            Button("Cancel", role: .cancel) {
                model.cancelNewLabel()
                newReview = nil
            }
            Button("Create label") {
                editingLabel = false
                draftLabel = ""
                newReview = nil
                request = Task { await model.createLabel(review) }
            }
        } message: { review in
            Text(verbatim: model.origin.url.absoluteString + "\n" + review.name)
        }
        .task {
            guard !started else { return }
            started = true
            if let link {
                await model.browseMessageLabel(link)
            } else {
                await model.browseCollection(section)
            }
        }
        .onDisappear {
            request?.cancel()
            if !fullMessages { model.clearCollection() }
        }
    }

    @ViewBuilder private var createLabelControls: some View {
        switch model.labelCreation {
        case .pending:
            ProgressView("Creating label…")
        case .uncertain:
            Text("Creation could not be verified. Refresh labels. This name is blocked for this session.")
        case .rejected:
            Text("Label not created. Refresh labels before trying again.")
        case .idle, .confirmed:
            if !editingLabel && model.labelCreation == .confirmed { Text("Label created.") }
            if model.canCreateLabel {
                if editingLabel {
                    TextField("Label name", text: $draftLabel)
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)
                        .onChange(of: draftLabel) { labelInputInvalid = false }
                    if labelInputInvalid {
                        Text("Use an available name up to 48 characters and 96 UTF-8 bytes, without control characters.")
                    }
                    Button("Review new label") {
                        guard let review = model.reviewNewLabel(draftLabel) else {
                            labelInputInvalid = true
                            return
                        }
                        newReview = review
                        confirmingCreation = true
                    }
                    Button("Cancel", role: .cancel) { resetLabelDraft() }
                } else {
                    Button("New label", systemImage: "plus") { editingLabel = true }
                }
            }
        }
    }

    private func resetLabelDraft() {
        model.cancelNewLabel()
        newReview = nil
        draftLabel = ""
        editingLabel = false
        labelInputInvalid = false
    }

    private func resetSearchDraft() {
        editingSearch = false
        draftQuery = ""
        draftFilter = .all
    }

    private func applySearch(_ page: MailCollection, clear: Bool = false) {
        let query = clear ? "" : draftQuery
        let filter: MailCollection.Filter = clear ? .all : draftFilter
        guard !page.loading, SelfHostedInbox.reviewSearch(query) != nil else { return }
        resetSearchDraft()
        request = Task { await model.searchCollection(query, filter: filter, in: page) }
    }

    @ViewBuilder private func searchControls(_ page: MailCollection) -> some View {
        let applied = !page.query.isEmpty || page.filter != .all
        if applied {
            VStack(alignment: .leading, spacing: 4) {
                Text("Applied search").font(.caption).foregroundStyle(.secondary)
                if !page.query.isEmpty { Text(verbatim: page.query).accessibilityIdentifier("collection-applied-query") }
                if page.filter == .unread { Text("Unread") }
                if page.filter == .starred { Text("Starred") }
            }
        }
        if editingSearch {
            VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.md) {
                TextField("Search messages", text: $draftQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { applySearch(page) }
                    .accessibilityIdentifier("collection-query")
                Picker("Filter messages", selection: $draftFilter) {
                    Text("All messages").tag(MailCollection.Filter.all)
                    Text("Unread").tag(MailCollection.Filter.unread)
                    if page.selected != nil { Text("Starred").tag(MailCollection.Filter.starred) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("collection-filter")
                let invalid = SelfHostedInbox.reviewSearch(draftQuery) == nil
                if invalid {
                    Text("Search must fit within 200 UTF-16 code units.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Cancel") { resetSearchDraft() }
                    Spacer()
                    Button("Search") { applySearch(page) }
                        .disabled(invalid)
                        .accessibilityIdentifier("collection-apply")
                }
                .buttonStyle(.borderless)
                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
            }
            .disabled(page.loading)
        } else {
            Button {
                draftQuery = page.query
                draftFilter = page.filter
                editingSearch = true
            } label: {
                Label("Search and filter", systemImage: "magnifyingglass")
            }
            .disabled(page.loading)
            .accessibilityIdentifier("collection-search")
            if applied {
                Button("Clear search") { applySearch(page, clear: true) }
                    .disabled(page.loading)
                    .accessibilityIdentifier("collection-clear")
            }
        }
    }

    @ViewBuilder private func summary(_ row: MailCollection.Row) -> some View {
        if row.subject.isEmpty {
            Text("No subject").font(.headline)
        } else {
            Text(verbatim: row.subject).font(.headline)
        }
        Text(folderLabel(row.folder)).font(.subheadline)
        Text(row.date, format: .dateTime.year().month().day().hour().minute())
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private func listStatus(_ page: MailCollection, catalog: Bool) -> some View {
        if page.loading {
            ProgressView()
        } else if page.failed {
            if link != nil && catalog {
                Text("Could not verify this label. Refresh to view the label directory.")
            } else {
                Text("Could not load this list. Refresh to try again.")
            }
        } else if started && catalog && page.labels.isEmpty {
            Text("No labels yet.")
        } else if started && !catalog && page.rows.isEmpty {
            Text("No messages")
        } else if page.hasMore {
            Button("Load more messages") {
                request = Task { await model.moreInCollection() }
            }
        }
    }

    private func folderLabel(_ folder: MailCollection.Row.Folder) -> LocalizedStringKey {
        switch folder {
        case .inbox: "Inbox"
        case .archive: "Archive"
        case .sent: "Sent"
        case .drafts: "Drafts"
        }
    }
}

private struct ProtectionBrowser: View {
    let model: SelfHostedInbox
    let kind: MailProtection.ListKind
    @Environment(\.dismiss) private var dismiss
    @State private var started = false
    @State private var request: Task<Void, Never>?

    var body: some View {
        let page = model.protection
        NavigationStack {
            List {
                Section {
                    if kind == .blocked {
                        Text("These rules match exact addresses. A message’s From address can be forged.")
                    } else {
                        Text("Sender headers are unverified. Removing a rule does not release held mail.")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(FlareMailDesign.secondaryText)
                .listRowBackground(FlareMailDesign.surface)

                if !started || page.loading {
                    ProgressView()
                } else if page.failed {
                    Text("Could not load this list. Refresh or try another page.")
                } else if page.rules.isEmpty && page.messages.isEmpty {
                    if kind == .blocked { Text("No blocked senders.") }
                    else { Text("No quarantined messages on this page.") }
                }
                if page.kind == kind {
                    ForEach(page.rules, id: \.email) { rule in
                        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                            Text(verbatim: rule.email).font(.headline)
                            date("Blocked since", rule.createdAt)
                        }
                        .listRowBackground(FlareMailDesign.surface)
                    }
                    ForEach(page.messages) { message in
                        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                            if message.subject.isEmpty { Text("No subject").font(.headline) }
                            else { Text(verbatim: message.subject).font(.headline) }
                            if !message.sender.isEmpty { Text(verbatim: message.sender).font(.subheadline) }
                            date("Quarantined", message.quarantinedAt)
                            date("Message date", message.timestamp)
                        }
                        .listRowBackground(FlareMailDesign.surface)
                    }
                }
            }
            .id(page.messages.first?.id)
            .scrollContentBackground(.hidden)
            .background(FlareMailDesign.canvas)
            .navigationTitle(kind == .blocked ? LocalizedStringKey("Blocked senders") : "Quarantined mail")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        request = Task { await model.loadProtection(kind) }
                    } label: { Label("Refresh list", systemImage: "arrow.clockwise") }
                    .disabled(page.loading)
                }
                if kind == .quarantine {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Previous page") { request = Task { await model.moveProtection(.previous) } }
                            .disabled(page.loading || !page.hasPrevious)
                        Spacer()
                        Button("Next page") { request = Task { await model.moveProtection(.next) } }
                            .disabled(page.loading || !page.hasNext)
                    }
                }
            }
        }
        .task {
            guard !started else { return }
            started = true
            await model.loadProtection(kind)
        }
        .onDisappear {
            request?.cancel()
            model.clearProtection()
        }
    }

    private func date(_ label: LocalizedStringKey, _ value: Date) -> some View {
        LabeledContent(label) { Text(value, format: .dateTime.year().month().day().hour().minute()) }
            .font(FlareMailDesign.Typography.metadata)
            .foregroundStyle(FlareMailDesign.secondaryText)
    }
}

private struct DeliveryNoticeBrowser: View {
    let model: SelfHostedInbox
    @Environment(\.dismiss) private var dismiss
    @State private var started = false
    @State private var review: DeliveryNotices.Review?
    @State private var request: Task<Void, Never>?

    var body: some View {
        let page = model.notices
        NavigationStack {
            List {
                Section {
                    Picker("Issue view", selection: Binding(get: { page.view }, set: { view in
                        request = Task { await model.loadNotices(view: view, kind: page.kind) }
                    })) {
                        Text("Pending").tag(DeliveryNotices.View.pending)
                        Text("History").tag(DeliveryNotices.View.history)
                    }
                    .pickerStyle(.segmented)
                    Picker("Issue type", selection: Binding(get: { page.kind }, set: { kind in
                        request = Task { await model.loadNotices(view: page.view, kind: kind) }
                    })) {
                        Text("All types").tag(DeliveryNotices.Kind?.none)
                        ForEach(DeliveryNotices.Kind.allCases, id: \.self) { kind in
                            Text(title(kind)).tag(Optional(kind))
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("issue-kind")
                    if let total = page.pendingCount, let date = page.asOf {
                        LabeledContent("All pending issues") { Text(verbatim: String(total)) }
                        LabeledContent("As of") {
                            Text(date, format: .dateTime.year().month().day().hour().minute())
                        }
                    }
                } footer: {
                    Text("The pending total includes all issue types. Viewing an issue leaves it unchanged.")
                }
                .disabled(page.loading)
                .listRowBackground(FlareMailDesign.surface)

                if let result = page.result {
                    VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                        Text(feedback(result))
                        if model.folder == .sent && model.filter == .attention {
                            Text("Refresh Needs attention in Sent for updated results.")
                                .font(.caption)
                        }
                    }
                }

                ForEach(page.rows) { row in
                    VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                        if row.subject.isEmpty { Text("No subject").font(.headline) }
                        else { Text(verbatim: row.subject).font(.headline) }
                        if !row.sender.isEmpty { Text(verbatim: row.sender).font(.subheadline) }
                        ViewThatFits(in: .horizontal) {
                            HStack { Text(title(row.kind)); Spacer(); Text(state(row.state)) }
                            VStack(alignment: .leading) { Text(title(row.kind)); Text(state(row.state)) }
                        }
                        .font(.subheadline.weight(.medium))
                        Text(row.occurredAt, format: .dateTime.year().month().day().hour().minute())
                            .font(FlareMailDesign.Typography.metadata)
                            .foregroundStyle(FlareMailDesign.secondaryText)
                        if !page.loading && model.mailboxEditsEnabled && model.isIssueBlocked(row) {
                            Text("This issue version is locked for this session after an unconfirmed change.")
                                .font(.caption)
                        } else if let choice = model.reviewIssue(id: row.id) {
                            Button(row.state == .open ? LocalizedStringKey("Acknowledge") : "Reopen") { review = choice }
                                .buttonStyle(.borderless)
                                .frame(minHeight: 44)
                        }
                    }
                    .foregroundStyle(FlareMailDesign.primaryText)
                    .listRowBackground(FlareMailDesign.surface)
                }
                if page.loading {
                    ProgressView()
                } else if page.failed {
                    Text("Could not load delivery issues. Refresh to try again.")
                } else if started && page.rows.isEmpty && page.result == nil {
                    Text("No issues in this view.")
                } else if page.hasMore {
                    Button("Load more issues") { request = Task { await model.moreNotices() } }
                }
            }
            .scrollContentBackground(.hidden)
            .background(FlareMailDesign.canvas)
            .navigationTitle("Delivery issues")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(model.changingIssue) }
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh issues") { request = Task { await model.refreshNotices() } }
                        .disabled(page.loading)
                }
            }
        }
        .interactiveDismissDisabled(model.changingIssue)
        .alert("Change this delivery issue?", isPresented: Binding(
            get: { review != nil }, set: { if !$0 { review = nil } }
        ), presenting: review) { choice in
            Button("Cancel", role: .cancel) {}
            Button(choice.row.state == .open ? LocalizedStringKey("Confirm acknowledgement") : "Confirm reopening") {
                request = Task { await model.confirmIssue(choice) }
            }
        } message: { choice in
            let row = choice.row
            Text("\(Text(title(row.kind))) · \(row.occurredAt.formatted())\n\(row.sender)\n\(row.subject)\n\nOnly this issue changes. The app will check the first page of the destination list. No mail will be sent.")
        }
        .task {
            guard !started else { return }
            started = true
            await model.loadNotices()
        }
        .onDisappear {
            request?.cancel()
            model.clearNotices()
        }
    }

    private func feedback(_ result: DeliveryNotices.Result) -> LocalizedStringKey {
        switch result {
        case .acknowledged: "Confirmed in History as acknowledged."
        case .reopened: "Confirmed in Pending as open."
        case .changed: "This issue changed or is unavailable. Refresh the list."
        case .uncertain: "Change not confirmed. Refresh to check. No automatic retry."
        case .unverified: "Request accepted. The updated issue could not be verified on this page."
        }
    }

    private func title(_ kind: DeliveryNotices.Kind) -> LocalizedStringKey {
        switch kind {
        case .delayed: "Delayed"
        case .failed: "Failed"
        case .bounced: "Bounced"
        case .complained: "Complaint reported"
        case .suppressed: "Suppressed"
        case .stalled: "Submission stalled"
        }
    }

    private func state(_ value: DeliveryNotices.State) -> LocalizedStringKey {
        switch value {
        case .open: "Pending"
        case .acknowledged: "Acknowledged"
        case .resolved: "Resolved"
        case .superseded: "Superseded"
        }
    }
}

private struct SingleTrashRestore: View {
    let model: SelfHostedInbox
    @Binding var needsRefresh: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var request: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                Text(verbatim: model.origin.url.absoluteString).font(.caption).foregroundStyle(.secondary)
                switch model.restoreState {
                case .idle:
                    refresh
                case .loading:
                    ProgressView()
                case .listing:
                    Text("Only eligible items are listed. Other deleted mail stays in Trash.")
                    if !model.mailboxEditsEnabled {
                        Text("Enable mailbox changes in Settings for this session to restore mail.")
                    }
                    if model.restoreRows.isEmpty { Text("No eligible items.") }
                    ForEach(model.restoreRows, id: \.key) { row in
                        Section {
                            summary(row)
                            if model.mailboxEditsEnabled {
                                Button("Review restore") {
                                    request = Task { await model.reviewRestore(row) }
                                }
                                .accessibilityHint(Text(verbatim: row.subject))
                            }
                        }
                    }
                    if model.hasMoreRestore {
                        Button("Load more eligible items") {
                            request = Task { await model.loadRestore(more: true) }
                        }
                    }
                    refresh
                case .review:
                    if let review = model.restoreReview {
                        Section("Restore this item?") { summary(review.item) }
                        Button("Confirm restore") {
                            needsRefresh = true
                            request = Task { await model.confirmRestore(review.token) }
                        }
                        Button("Cancel", role: .cancel) { model.cancelRestoreReview() }
                    }
                case .submitting:
                    ProgressView("Restoring…")
                case .unknown:
                    Text("Restore unconfirmed. Check the original receipt before restoring another item.")
                    Button("Check restore receipt") {
                        needsRefresh = true
                        request = Task { await model.checkRestoreReceipt() }
                    }
                case .expired:
                    Text("Receipt expired. Restore remains unconfirmed. Further restores are blocked for this account.")
                case .changed:
                    Text("Restore conflicted. Refresh and review the current item.")
                    refresh
                case .unavailable:
                    Text("Cannot verify restore. You can still browse Trash.")
                    refresh
                case .confirmed:
                    Text("Restore confirmed. Refresh the destination to see the current status.")
                }
            }
            .privacySensitive()
            .navigationTitle("Restorable items")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back to Trash") { dismiss() }
                }
            }
        }
        .task { if phase == .active { await model.loadRestore() } }
        .onChange(of: phase) {
            if phase != .active { request?.cancel(); model.clearRestore() }
        }
        .onDisappear { request?.cancel(); model.clearRestore() }
    }

    private var refresh: some View {
        Button("Refresh eligible items") { request = Task { await model.loadRestore() } }
    }

    @ViewBuilder private func summary(_ row: TrashRestoreItem) -> some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.sm) {
            if row.subject.isEmpty { Text("No subject").font(.headline) }
            else { Text(verbatim: row.subject).font(.headline) }
            Text(verbatim: row.email)
            HStack {
                switch row.entityKind {
                case "draft": Text("Draft")
                case "inbound": Text("Inbound")
                default: Text("Message")
                }
                Text(verbatim: row.id)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        LabeledContent("Deleted") { Text(verbatim: row.deletedAt) }
        LabeledContent("Restore to") {
            switch row.originalFolder {
            case "archive": Text("Archive")
            case "sent": Text("Sent")
            case "drafts": Text("Drafts")
            case "inbox": Text("Inbox")
            default: EmptyView()
            }
        }
    }
}

private struct OwnerTrashBrowser: View {
    @State private var restoring = false
    @State private var refreshAfterRestore = false
    let model: SelfHostedInbox
    @Environment(\.dismiss) private var dismiss
    @State private var started = false
    @State private var request: Task<Void, Never>?

    @State private var filter = TrashSummary.Filter()
    @State private var expanded: UUID?
    @FocusState private var searching: Bool

    var body: some View {
        let results = filter.results(in: model.trashRows)
        NavigationStack {
            List {
                if !model.trashRows.isEmpty || filter.active {
                    filters
                }
                if !results.isEmpty {
                    Section {
                        ForEach(results) { row in
                            VStack(alignment: .leading, spacing: 4) {
                                if row.subject.isEmpty {
                                    Text("No subject").font(.headline)
                                } else {
                                    Text(verbatim: row.subject).font(.headline)
                                }
                                Text(folderLabel(row.originalFolder)).font(.subheadline)
                                Text(row.deletedAt, format: .dateTime.year().month().day().hour().minute())
                                    .font(.caption).foregroundStyle(.secondary)
                                let open = expanded == row.observation
                                Button {
                                    searching = false
                                    expanded = open ? nil : row.observation
                                } label: {
                                    Label(open ? LocalizedStringKey("Hide details") : "Show details",
                                          systemImage: open ? "chevron.up" : "chevron.down")
                                        .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityHint(Text(verbatim: row.subject))
                                .accessibilityIdentifier("trash-item-details")
                                if open { metadata(row) }
                            }
                        }
                    } header: {
                        Text("Deleted mail · original folder and deletion time")
                    }
                } else if !model.trashLoading && !model.trashFailure && started {
                    if model.trashRows.isEmpty { Text("Trash is empty.") }
                    else { Text("No matches in loaded Trash.") }
                }
                if model.trashLoading {
                    ProgressView()
                } else if model.trashFailure {
                    Text("Trash unavailable. Refresh to load the latest list.")
                } else if model.hasMoreTrash {
                    Button("Load more deleted mail") {
                        searching = false
                        request = Task { await model.loadTrash(more: true) }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: filter) { expanded = nil }
            .navigationTitle("Trash")
            .sheet(isPresented: $restoring, onDismiss: {
                guard refreshAfterRestore else { return }
                refreshAfterRestore = false
                request = Task { await model.loadTrash() }
            }) {
                SingleTrashRestore(model: model, needsRefresh: $refreshAfterRestore)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                    #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && DEBUG
                    .accessibilityValue(Text(verbatim: FixtureReadAudit.shared.summary))
                    #endif
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        expanded = nil
                        searching = false
                        restoring = true
                    } label: {
                        Label("Restorable items", systemImage: "arrow.uturn.backward.circle")
                    }
                    .disabled(model.trashLoading)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh Trash") {
                        searching = false
                        expanded = nil
                        request = Task { await model.loadTrash() }
                    }
                    .disabled(model.trashLoading)
                }
            }
        }
        .task {
            guard !started else { return }
            started = true
            await model.loadTrash()
        }
        .onDisappear {
            request?.cancel()
            filter = TrashSummary.Filter()
            expanded = nil
            model.clearTrash()
        }
    }

    private var filters: some View {
        Section {
            TextField("Find a subject", text: $filter.subject)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .writingToolsBehavior(.disabled)
                .focused($searching)
                .submitLabel(.done)
                .onSubmit { searching = false }
                .accessibilityIdentifier("trash-subject")
            Picker("Original folder", selection: $filter.folder) {
                Text("All folders").tag(TrashSummary.Folder?.none)
                ForEach(TrashSummary.Folder.allCases, id: \.self) { folder in
                    Text(folderLabel(folder)).tag(Optional(folder))
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("trash-folder")
            Picker("Filter messages", selection: $filter.flag) {
                Text("All messages").tag(TrashSummary.Filter.Flag.all)
                Text("Unread").tag(TrashSummary.Filter.Flag.unread)
                Text("Starred").tag(TrashSummary.Filter.Flag.starred)
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("trash-flag")
            if filter.active {
                Button("Clear filters") {
                    searching = false
                    filter = TrashSummary.Filter()
                }
                .accessibilityIdentifier("trash-reset")
            }
        } header: {
            Text("Filter loaded Trash")
        } footer: {
            if model.hasMoreTrash { Text("Load more to include older items in these filters.") }
        }
    }

    @ViewBuilder private func metadata(_ row: TrashSummary) -> some View {
        switch row.kind {
        case .inbound: Text("Inbound message")
        case .workspace: Text("Workspace message")
        case .draft: Text("Draft")
        }
        if let time = row.messageTime {
            LabeledContent(row.kind == .draft ? LocalizedStringKey("Draft updated") : "Message time") {
                Text(time, format: .dateTime.year().month().day().hour().minute())
            }
        }
        if let time = row.archiveTime {
            LabeledContent("Archived") {
                Text(time, format: .dateTime.year().month().day().hour().minute())
            }
        }
        if let read = row.read {
            Text(read ? LocalizedStringKey("Read") : "Unread")
        }
        if let starred = row.starred {
            Text(starred ? LocalizedStringKey("Starred") : "Not starred")
        }
    }

    private func folderLabel(_ folder: TrashSummary.Folder) -> LocalizedStringKey {
        switch folder {
        case .inbox: "Inbox"
        case .archive: "Archive"
        case .sent: "Sent"
        case .drafts: "Drafts"
        }
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
private struct MessageLabelEditor: View {
    let model: SelfHostedInbox
    let review: SelfHostedInbox.LabelReview
    let sender, subject: String
    let closeReader: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [SelfHostedInbox.LabelChoice]?
    @State private var failed = false
    @State private var saving = false
    @State private var selected: SelfHostedInbox.LabelChoice?
    @State private var confirming = false

    private var context: String {
        String(localized: "Server:") + " " + model.origin.url.absoluteString + "\n" +
        String(localized: "Sender:") + " " + sender + "\n" +
        String(localized: "Message:") + " " + subject
    }

    var body: some View {
        NavigationStack {
            List {
                Text(verbatim: context).font(.subheadline)
                if let choices {
                    if choices.isEmpty { Text("No labels yet.") }
                    ForEach(choices) { choice in
                        Button {
                            selected = choice
                            confirming = true
                        } label: {
                            HStack {
                                Text(verbatim: choice.label.name)
                                    .foregroundStyle(FlareMailDesign.primaryText)
                                Spacer()
                                Text(choice.adding ? LocalizedStringKey("Add label") : LocalizedStringKey("Remove label"))
                                    .font(.subheadline)
                                    .foregroundStyle(FlareMailDesign.action)
                            }
                            .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("message-label-\(choice.id)")
                    }
                } else if failed {
                    Text("Labels unavailable. Refresh the mailbox before trying again.")
                } else {
                    ProgressView()
                }
                if saving { Text("Updating message…") }
            }
            .disabled(saving)
            .navigationTitle("Change labels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
            }
            .alert("Change labels", isPresented: $confirming, presenting: selected) { choice in
                Button(choice.adding ? LocalizedStringKey("Add label") : LocalizedStringKey("Remove label")) {
                    guard !saving else { return }
                    saving = true
                    closeReader()
                    Task {
                        await model.changeLabel(choice, in: review)
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) { selected = nil }
            } message: { choice in
                Text(verbatim: choice.label.name + "\n" + context + "\n" +
                     String(localized: "The mailbox will reload to verify the change."))
            }
        }
        .interactiveDismissDisabled(saving)
        .task {
            choices = await model.labelChoices(review)
            failed = choices == nil
        }
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
/// Only the active row owns a modal. No preview or byte request on mount.
struct BinaryExportButton: View {
    let model: SelfHostedInbox
    let file: ExportSource
    let page: UUID
    @Environment(\.scenePhase) private var phase
    @State private var window: ExportWindow?

    var body: some View {
        Button("Review file export") {
            guard phase == .active, window == nil else { return }
            window = model.beginExport(file,page:page)
        }
        .buttonStyle(.borderless)
        .frame(minHeight:44)
        .accessibilityValue(Text(verbatim:file.filename))
        .accessibilityIdentifier("export-review")
        .sheet(item:$window) { opening in
            BinaryExportPanel(model:model,opening:opening)
        }
        .onDisappear { if let window { model.endExport(window) } }
    }
}

private struct BinaryExportPanel: View {
    let model: SelfHostedInbox
    let opening: ExportWindow
    @Environment(\.scenePhase) private var scene
    @Environment(\.dismiss) private var dismiss
    @State private var task: Task<Void,Never>?
    @State private var picking = false
    @State private var closing = false
    private var active: Bool { !closing && model.exportIsCurrent(opening) }

    var body: some View {
        NavigationStack {
            List {
                if active && scene == .active {
                    Section {
                        Text(verbatim:model.origin.url.absoluteString).font(.caption)
                        Text(verbatim:opening.source.filename).font(.headline)
                        Text(verbatim:opening.source.mime)
                        LabeledContent("Size in bytes") { Text(verbatim:String(opening.source.size)) }
                        if let digest = opening.sha256 {
                            Text("Expected SHA-256").font(.subheadline)
                            Text(verbatim:digest).font(.caption.monospaced())
                                .fixedSize(horizontal:false,vertical:true)
                        }
                    }
                    Section {
                        Text("Matching file details do not mean the file is safe to open.")
                            .font(.footnote)
                        switch opening.phase {
                        case .review:
                            Button("Confirm download") {
                                task = Task {
                                    if active && scene == .active { await model.confirmDownload(opening) }
                                }
                            }.accessibilityIdentifier("export-download")
                        case .verified:
                            Text("Size and SHA-256 verified. Only save files you trust.")
                                .accessibilityIdentifier("export-verified")
                            Button("Save to Files") {
                                task = Task {
                                    guard active, scene == .active else { return }
                                    await model.prepareFilesCopy(opening)
                                    guard active, scene == .active, !Task.isCancelled else { close(); return }
                                    if opening.pickerSource != nil { picking = true }
                                }
                            }.accessibilityIdentifier("export-save")
                        case .unavailable:
                            Text("Could not verify this file. Reopen the message to check the current version.")
                                .accessibilityIdentifier("export-unavailable")
                        case .closed: EmptyView()
                        default: ProgressView()
                        }
                    }
                }
            }
            .privacySensitive()
            .navigationTitle("File export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Cancel") { close() }.accessibilityIdentifier("export-cancel")
                }
            }
        }
        .interactiveDismissDisabled()
        .task {
            guard active && scene == .active else { close(); return }
            await model.checkExport(opening)
        }
        .task {
            do { try await Task.sleep(until:opening.deadline,clock:.continuous) }
            catch { return }
            close()
        }
        .sheet(isPresented:$picking,onDismiss:close) {
            if active, let url = opening.pickerSource {
                picker(url)
            }
        }
        .onChange(of:active) { _, current in if !current { close() } }
        .onChange(of:scene) { _, next in
            if next == .background || (next != .active && !picking) { close() }
        }
        .onDisappear { if !picking { clear() } }
    }

    @ViewBuilder private func picker(_ url: URL) -> some View {
        #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--fixture-binary-export") {
            // Exercise the protected staging path and cancellation without
            // ever presenting the device's real document providers in tests.
            Button("Cancel simulated export") { close() }.accessibilityIdentifier("export-cancel-fixture")
        } else {
            FilesCopyPicker(source:url,finish:close)
        }
        #else
        FilesCopyPicker(source:url,finish:close)
        #endif
    }

    private func clear() {
        task?.cancel()
        task = nil
        picking = false
        model.endExport(opening)
    }

    private func close() {
        guard !closing else { return }
        closing = true
        clear()
        dismiss()
    }
}

private struct FilesCopyPicker: UIViewControllerRepresentable {
    let source: URL
    let finish: @MainActor () -> Void

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finish: @MainActor () -> Void
        init(_ finish: @escaping @MainActor () -> Void) { self.finish = finish }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish() }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting:[source],asCopy:true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
#endif

#if DEBUG && FLAREMAIL_DRAFT_SIMULATION && targetEnvironment(simulator)
private struct SimulationBanner: View {
    var body: some View {
        Label("Local simulation · No email leaves this test", systemImage:"testtube.2")
            .font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
            .padding(10).frame(maxWidth:.infinity).background(.orange.opacity(0.18))
    }
}

/// The disposable runner launches this process with a test-only leaf and
/// generated fixture login in memory. There is no editable service field.
struct DraftSimulationRoot: View {
    @Environment(\.scenePhase) private var phase
    @State private var model: SelfHostedInbox?
    @State private var attempt = UUID()
    @State private var connecting = false
    @State private var failed = false

    var body: some View {
        Group {
            if phase != .active { Color.clear }
            else if let model, model.status == .ready {
                SimulationWorkspace(model:model)
            } else {
                VStack(spacing:20) {
                    Image(systemName:"envelope.badge.shield.half.filled").font(.largeTitle)
                    Text("Draft simulation").font(.title2.bold())
                    Text("Use the temporary sample mailbox on this computer. No real accounts or delivery.")
                    if failed || model != nil { Text("Session unavailable. Check the local test fixture.") }
                    Button("Start local simulation") {
                        connecting = true
                        let id = UUID()
                        attempt = id
                        Task { await connect(id) }
                    }.buttonStyle(.borderedProminent).disabled(connecting).accessibilityIdentifier("sim-start")
                }.multilineTextAlignment(.center).padding()
            }
        }
        .safeAreaInset(edge:.top) { SimulationBanner() }
        .privacySensitive()
        .onChange(of:phase) { _, state in
            if state != .active {
                attempt = UUID()
                connecting = false
                retire()
            }
        }
        .onDisappear { attempt = UUID(); retire() }
    }

    private func retire() {
        guard let old = model else { return }
        model = nil
        old.setMailboxEditsEnabled(false)
        old.closeSimulation(old.simulation.id)
        Task { await old.signOut() }
    }

    @MainActor private func connect(_ id: UUID) async {
        defer { if attempt == id { connecting = false } }
        let process = ProcessInfo.processInfo
        guard phase == .active, id == attempt, process.arguments.contains("--draft-simulation"),
              let origin = process.environment["FM_SIM_ORIGIN"],
              let encoded = process.environment["FM_SIM_LEAF"], let leaf = Data(base64Encoded:encoded),
              let password = process.environment["FM_SIM_FIXTURE"], !password.isEmpty,
              let active = try? SelfHostedInbox.localSimulation(origin:origin,certificate:leaf)
        else { failed = true; return }
        await active.signIn(username:"fixture",password:password)
        do {
            guard id == attempt, phase == .active else { throw CancellationError() }
            try await active.bindSimulation()
            guard id == attempt, phase == .active else { throw CancellationError() }
            model = active
            failed = false
        } catch {
            if attempt == id { failed = true }
            await active.signOut()
        }
    }
}

private struct SimulationWorkspace: View {
    let model: SelfHostedInbox
    private struct Route: Identifiable {
        enum Kind { case new, compose, files, simulate }
        let kind: Kind
        let id: UUID
        var row: IdentityMail.Row?
    }
    @State private var route: Route?
    @State private var request: Task<Void,Never>?

    var body: some View {
        NavigationStack {
            List {
                if model.simulationLocked {
                    Section("Unconfirmed simulation") {
                        Text("Do not repeat the operation. Only the original receipt can be checked.")
                        Button("Check simulation receipt") { simulate(nil) }.accessibilityIdentifier("sim-lookup")
                    }
                } else {
                    Toggle("Allow changes for this simulation",isOn:Binding(
                        get:{ model.mailboxEditsEnabled },set:{ model.setMailboxEditsEnabled($0) }
                    )).accessibilityIdentifier("sim-grant")
                    if model.mailboxEditsEnabled {
                        Button("New draft") { route = .init(kind:.new,id:model.creation.windowID) }
                            .accessibilityIdentifier("sim-new")
                        directory
                        Section("Earlier draft operations") {
                            Button("Check draft change") { route = .init(kind:.compose,id:model.composition.windowID) }
                            Button("Check attachment change") { route = .init(kind:.files,id:model.draftFiles.id) }
                        }
                    }
                }
            }
            .navigationTitle("Draft simulation").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("End test") { Task { await model.signOut() } } }
            .task { await model.showCountIdentities() }
            .onDisappear { request?.cancel() }
            .sheet(item:$route,onDismiss:{ model.backToCounts() }) { item in
                Group {
                    switch item.kind {
                    case .new: NewDraftSheet(model:model,windowID:item.id)
                    case .compose: CompositionPanel(model:model,opening:.init(id:item.id,row:item.row))
                    case .files: DraftFilesPanel(model:model,opening:.init(id:item.id,row:item.row))
                    case .simulate: SimulationPanel(model:model,window:item.id,row:item.row)
                    }
                }
                .id(item.id).safeAreaInset(edge:.top) { SimulationBanner() }
            }
        }
    }

    private func simulate(_ row: IdentityMail.Row?) {
        if row == nil { model.selectSimulationReceipt() }
        route = .init(kind:.simulate,id:model.simulation.id,row:row)
    }

    @ViewBuilder private var directory: some View {
        let counts = model.identityCounts
        if counts.loading || counts.mail?.loading == true { ProgressView() }
        else if let option = counts.selected, counts.totals != nil {
            Section {
                Button("Saved drafts") { request = Task { await model.showIdentityMail(.drafts) } }
                    .accessibilityIdentifier("sim-drafts")
                Button("Inbox · Reply all or forward") { request = Task { await model.showIdentityMail(.inbox) } }
                Button("Change identity") { model.backToCountIdentities() }
            } header: { Text(verbatim:option.name) }
            if let page = counts.mail {
                if page.failed { Text("Refresh this folder to check the current version.") }
                else if page.rows.isEmpty { Text("No messages in this folder.") }
                else {
                    ForEach(page.rows.filter(\.canCompose)) { row in
                        Section {
                            Text(verbatim:row.subject).font(.headline)
                            Button(row.isDraft ? "Edit draft" : "Reply all or forward") {
                                route = .init(kind:.compose,id:model.composition.windowID,row:row)
                            }
                            if row.isDraft {
                                Button("Manage attachments") {
                                    route = .init(kind:.files,id:model.draftFiles.id,row:row)
                                }.accessibilityIdentifier("sim-files")
                                Button("Review simulation") { simulate(row) }
                                    .accessibilityIdentifier("sim-open")
                            }
                        }
                    }
                    if page.hasMore { Button("More messages") { request = Task { await model.moreIdentityMail() } } }
                }
            }
        } else {
            Section("Select a sample identity") {
                ForEach(counts.options.filter { $0.kind == .address && $0.supportsSearch }) { option in
                    Button { request = Task { await model.showCounts(for:option) } }
                        label: { Text(verbatim:option.name) }
                        .accessibilityIdentifier("sim-" + option.id)
                }
                if counts.failed { Button("Reload identities") { request = Task { await model.showCountIdentities() } } }
            }
        }
    }
}
#endif

#if DEBUG && FLAREMAIL_DRAFT_SIMULATION && targetEnvironment(simulator)
private struct SimulationPanel: View {
    let model: SelfHostedInbox
    let window: UUID
    let row: IdentityMail.Row?
    @Environment(\.scenePhase) private var scene
    @Environment(\.dismiss) private var dismiss
    @State private var task: Task<Void,Never>?
    @State private var hidden: [Composition.Person] = [.init()]
    @State private var reveal = false
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            List {
                if model.simulation.id == window && scene == .active {
                    switch model.simulation.phase {
                    case .idle,.loading,.claiming: ProgressView()
                    case .input:
                        if let saved = model.composition.selection {
                            Section("Selected draft") {
                                Text(verbatim:saved.reference).font(.caption)
                                Text(verbatim:saved.subject).font(.headline)
                                Text(verbatim:saved.from.email)
                            }
                            if saved.hasBcc == true {
                                Section("Re-enter all Bcc recipients in order") {
                                    Text("Hidden recipients are never retrieved. To replace or clear them, close and edit the saved draft first.")
                                    ForEach(hidden.indices,id:\.self) { i in
                                        TextField("Name",text:$hidden[i].name)
                                        TextField("Bcc address",text:$hidden[i].email)
                                            .textInputAutocapitalization(.never).keyboardType(.emailAddress)
                                    }
                                    if hidden.count < 50 { Button("Add Bcc") { hidden.append(.init()) } }
                                    if hidden.count > 1 { Button("Remove last entry") { hidden.removeLast() } }
                                    Button("Review with these Bcc recipients") { preview(hidden) }
                                        .disabled(hidden.contains { $0.email.isEmpty })
                                }.autocorrectionDisabled()
                            } else if saved.hasBcc == false {
                                Button("Review without Bcc") { preview([]) }.accessibilityIdentifier("sim-review")
                            }
                        }
                    case .review:
                        if let item = model.currentSimulationReview { review(item) }
                        else { unavailable }
                    case .blocked: unavailable
                    case .unknown:
                        Text("Simulation result unknown. Do not repeat this operation.").accessibilityIdentifier("sim-unknown")
                        Button("Check simulation receipt") {
                            task = Task { await model.lookupSimulation(window) }
                        }.accessibilityIdentifier("sim-check")
                    case .finished:
                        if let outcome = model.simulation.outcome {
                            switch outcome {
                            case .accepted:
                                Text("Accepted by the simulator only. No email delivered.").accessibilityIdentifier("sim-accepted")
                            case .stopped: Text("Simulation stopped before handoff. Do not retry this draft.")
                            case .rejected: Text("Simulator rejected the request. Do not retry this draft.")
                            case .unknown: unavailable
                            }
                        }
                    }
                }
            }
            .privacySensitive()
            .navigationTitle("Simulation review").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Close") { clear(); dismiss() }.accessibilityIdentifier("sim-close")
                }
            }
        }
        .interactiveDismissDisabled()
        .task {
            guard window == model.simulation.id, scene == .active else { return }
            if let row { await model.openSimulation(row,window:window) }
            else { await model.lookupSimulation(window) }
        }
        .onChange(of:model.simulation.id) { _, id in if id != window { dismiss() } }
        .onDisappear { clear() }
    }

    private var unavailable: some View {
        Text("Simulation unavailable. Verify the saved fields, attachments and pending receipts before opening a new review.")
            .accessibilityIdentifier("sim-unavailable")
    }

    private func clear() {
        task?.cancel()
        hidden.removeAll()
        reveal = false
        confirming = false
        model.closeSimulation(window)
    }

    private func preview(_ people: [Composition.Person]) {
        guard scene == .active, model.simulation.id == window else { return }
        task = Task { await model.previewSimulation(window,confirmedBcc:people); hidden = [.init()] }
    }

    @ViewBuilder private func people(_ title: LocalizedStringKey, _ values: [Composition.Person]) -> some View {
        Section(title) {
            if values.isEmpty { Text("None") }
            ForEach(values.indices,id:\.self) { i in
                VStack(alignment:.leading) {
                    if !values[i].name.isEmpty { Text(verbatim:values[i].name).bold() }
                    Text(verbatim:values[i].email)
                }
            }
        }
    }

    @ViewBuilder private func review(_ item: SimulationReview) -> some View {
        people("From",[item.from])
        people("To",item.to)
        people("Cc",item.cc)
        if item.bcc.isEmpty || reveal { people("Bcc",item.bcc) }
        if !item.bcc.isEmpty { Toggle("Show re-entered Bcc",isOn:$reveal) }
        people("Reply-To",item.replyTo)
        Section("Subject and final text including any signature") {
            Text(verbatim:item.subject).font(.headline)
            Text(verbatim:item.text).accessibilityIdentifier("sim-final-text")
        }
        Section("Thread") {
            LabeledContent("Message-ID") { Text(verbatim:item.messageId) }
            LabeledContent("In-Reply-To") { Text(verbatim:item.inReplyTo ?? "—") }
            LabeledContent("References") { Text(verbatim:item.references ?? "—") }
        }.font(.footnote)
        Section("Attachments in order") {
            if item.attachments.isEmpty { Text("None") }
            ForEach(item.attachments) { file in
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:file.filename).bold()
                    Text(verbatim:file.id)
                    Text(verbatim:"\(file.contentType) · \(file.size) B")
                    Text(verbatim:file.sha256).font(.caption.monospaced())
                }
            }
        }
        Section {
            Text("One simulation uses this saved draft. A sealed result cannot be retried. No real email will be sent.")
            Button("Simulate once") { confirming = true }
                .disabled(!item.bcc.isEmpty && !reveal).accessibilityIdentifier("sim-confirm")
                .alert("Confirm local simulation?",isPresented:$confirming) {
                    Button("Cancel",role:.cancel) {}
                    Button("Confirm simulation") {
                        guard scene == .active, window == model.simulation.id, item.bcc.isEmpty || reveal else { return }
                        task = Task { await model.confirmSimulation(item.id) }
                    }
                } message: { Text("This moves the sample draft to Sent if claimed. No message will be delivered.") }
        }
    }
}
#endif
