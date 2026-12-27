#if !FLAREMAIL_SELF_HOSTED && !FLAREMAIL_SELF_HOSTED_UI_TEST && !FLAREMAIL_INTERNAL_FIXTURE
import FlareMailCore
import SwiftUI

struct InboxView: View {
    @Binding var appearancePreferenceRaw: String
    @State private var mailbox = OfflineMailbox()
    @State private var folder: DemoFolder = .inbox
    @State private var query = ""
    @State private var reload = 0
    @State private var showsReadDemo = false
    @State private var filter: DemoReadFilter = .all
    @State private var identity: DemoIdentityScope = .all
    @State private var searchScope: DemoSearchScope = .currentFolder
    @State private var reading: ReaderSelection?

    private struct ReaderSelection: Hashable {
        let id = UUID()
        let message: Message
        let related: [DemoSearchHit]

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    private struct LoadID: Equatable {
        let folder: DemoFolder
        let query: String
        let filter: DemoReadFilter
        let identity: DemoIdentityScope
        let searchScope: DemoSearchScope
        let reload: Int
    }

    var body: some View {
        let scope = searchScope.effective(for: query)
        let load = LoadID(folder: folder, query: query, filter: scope.effectiveFilter(filter, in: folder),
                          identity: identity, searchScope: scope, reload: reload)
        NavigationStack {
            List {
                DemoNotice()
                    .listRowSeparator(.hidden, edges: .top)
                switch mailbox.folder == load.folder && mailbox.query == load.query
                    && mailbox.filter == load.filter && mailbox.identity == load.identity
                    && mailbox.searchScope == load.searchScope
                    ? mailbox.state : .loading {
                case .loading:
                    ProgressView(offlineLabel("Loading messages"))
                case .empty:
                    if load.identity != .all {
                        ContentUnavailableView {
                            Label(offlineLabel("No matching sample mail for this identity"), systemImage: "at")
                        } actions: {
                            Button(offlineLabel("Show all sample identities")) { identity = .all }
                                .buttonStyle(.borderless)
                            if !query.allSatisfy(\.isWhitespace) {
                                Button("Clear search") { query = "" }
                                    .buttonStyle(.borderless)
                            }
                            if load.filter == .unread {
                                Button(offlineLabel("Show all messages")) { filter = .all }
                                    .buttonStyle(.borderless)
                            }
                        }
                        .listRowSeparator(.hidden)
                    } else if load.filter == .unread {
                        ContentUnavailableView {
                            Label(offlineLabel("No matching unread messages"), systemImage: "envelope.open")
                        } actions: {
                            Button(offlineLabel("Show all messages")) { filter = .all }
                                .buttonStyle(.borderless)
                            if !query.allSatisfy(\.isWhitespace) {
                                Button("Clear search") { query = "" }
                                    .buttonStyle(.borderless)
                            }
                        }
                        .listRowSeparator(.hidden)
                    } else if query.allSatisfy(\.isWhitespace) {
                        ContentUnavailableView(offlineLabel("No sample messages"), systemImage: "tray")
                            .listRowSeparator(.hidden)
                    } else {
                        ContentUnavailableView {
                            Label(offlineLabel("No matching messages"), systemImage: "magnifyingglass")
                        } description: {
                            if load.searchScope == .allFolders {
                                Text("Search looked in all sample folders.", tableName: "OfflineDemoUI")
                            } else {
                                Text("Search looks in this mailbox only.", tableName: "OfflineDemoUI")
                            }
                        } actions: {
                            Button("Clear search") { query = "" }
                        }
                        .listRowSeparator(.hidden)
                    }
                case .failed:
                    ContentUnavailableView {
                        Label(offlineLabel("Could not load messages"), systemImage: "exclamationmark.circle")
                    } actions: {
                        Button(offlineLabel("Retry")) { reload += 1 }
                    }
                case .messages(let messages):
                    ForEach(messages) { message in
                        row(message, source: load.folder, load: load)
                    }
                case .searchHits(let hits):
                    ForEach(hits) { hit in
                        row(hit.message, source: hit.folder, load: load)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(FlareMailDesign.surface)
            .safeAreaInset(edge: .top, spacing: 0) {
                switch identity {
                case .all:
                    EmptyView()
                case .domain(let value), .address(let value):
                    Label {
                        Text(verbatim: value)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "person.crop.circle")
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Sample identity", tableName: "OfflineDemoUI"))
                    .accessibilityValue(Text(verbatim: value))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .background(.bar)
                }
            }
            .navigationDestination(item: $reading) { selection in
                MessageDetailView(message: selection.message, related: selection.related)
            }
            .navigationTitle(title(for: folder))
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search messages")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Mailbox", selection: $folder) {
                            ForEach(DemoFolder.allCases) { option in
                                Text(title(for: option)).tag(option)
                            }
                        }
                        Picker(offlineLabel("Sample identity"), selection: $identity) {
                            ForEach(DemoIdentityScope.demoChoices, id: \.self) { scope in
                                switch scope {
                                case .all: Text("All sample identities", tableName: "OfflineDemoUI").tag(scope)
                                case .domain(let value), .address(let value):
                                    Text(verbatim: value).tag(scope)
                                }
                            }
                        }
                        Picker(offlineLabel("Search scope"), selection: $searchScope) {
                            Text("Current folder", tableName: "OfflineDemoUI").tag(DemoSearchScope.currentFolder)
                            Text("All sample folders", tableName: "OfflineDemoUI").tag(DemoSearchScope.allFolders)
                        }
                        if folder != .sent || load.searchScope == .allFolders {
                            Picker(offlineLabel("Read status"), selection: $filter) {
                                Text("All messages").tag(DemoReadFilter.all)
                                Text("Unread").tag(DemoReadFilter.unread)
                            }
                        }
                        Divider()
                        FlareMailAppearancePicker(storedValue: $appearancePreferenceRaw)
                        Button(offlineLabel("Try read-only demo")) { showsReadDemo = true }
                    } label: {
                        Label("Mailbox", systemImage: "tray.2")
                    }
                }
            }
            .sheet(isPresented: $showsReadDemo) { BundledReadDemoView() }
            .task(id: load) {
                await mailbox.load(load.folder, query: load.query, filter: load.filter,
                                   identity: load.identity, searchScope: load.searchScope)
            }
        }
    }

    private func row(_ message: Message, source: DemoFolder, load: LoadID) -> some View {
        let starred = mailbox.isStarred(id: message.id, in: source)
        return Button {
            let currentScope = searchScope.effective(for: query)
            guard folder == load.folder, query == load.query, identity == load.identity,
                  currentScope == load.searchScope,
                  currentScope.effectiveFilter(filter, in: folder) == load.filter,
                  let snapshot = mailbox.open(id: message.id, in: source, identity: load.identity,
                                              searchScope: load.searchScope) else { return }
            let related = DemoConversation.related(to: snapshot, in: source, identity: load.identity)
            reading = ReaderSelection(message: snapshot, related: related)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if load.searchScope == .allFolders {
                        Text(title(for: source))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    MessageRow(message: message, showsRecipient: source == .sent)
                }
                Spacer(minLength: 8)
                if starred {
                    Image(systemName: "star.fill")
                        .foregroundStyle(FlareMailDesign.star)
                        .accessibilityLabel(Text("Starred sample message", tableName: "OfflineDemoUI"))
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                let scope = searchScope.effective(for: query)
                guard folder == load.folder, query == load.query, identity == load.identity,
                      scope == load.searchScope, scope.effectiveFilter(filter, in: folder) == load.filter,
                      mailbox.folder == load.folder, mailbox.query == load.query,
                      mailbox.identity == load.identity, mailbox.searchScope == load.searchScope,
                      mailbox.filter == load.filter else { return }
                mailbox.setStarred(!starred, id: message.id, in: source)
            } label: {
                Label {
                    if starred { Text("Unstar sample message", tableName: "OfflineDemoUI") }
                    else { Text("Star sample message", tableName: "OfflineDemoUI") }
                } icon: {
                    Image(systemName: starred ? "star.slash" : "star")
                }
            }
        }
    }

    private func title(for folder: DemoFolder) -> LocalizedStringKey {
        switch folder {
        case .inbox: "Inbox"
        case .archive: "Archive"
        case .sent: "Sent"
        }
    }

}

private struct MessageRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let message: Message
    let showsRecipient: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let senderLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

            senderLayout {
                Text(verbatim: showsRecipient ? message.recipientAddress : message.senderName)
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(message.receivedAt, format: .dateTime.month(.abbreviated).day())
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if !showsRecipient && !message.isRead {
                    Image(systemName: "circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Unread")
                }
                Text(verbatim: message.subject)
                    .font(.subheadline.weight(.semibold))
            }
            Text(verbatim: message.preview)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}


private struct BundledReadDemoView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var session = try? OfflineReadPresentation.bundledDemo()
    @State private var folder: ReadOnlyClient.Mailbox = .inbox

    var body: some View {
        NavigationStack {
            List {
                DemoNotice()
                if let session {
                    if case .signedOut = session.state {
                        Text("Demo session ended", tableName: "OfflineDemoUI")
                    } else {
                        Picker("Mailbox", selection: $folder) {
                            Text("Inbox").tag(ReadOnlyClient.Mailbox.inbox)
                            Text("Sent").tag(ReadOnlyClient.Mailbox.sent)
                        }
                        if let page = session.page, page.folder == folder {
                            ForEach(Array(page.messages.enumerated()), id: \.element.id) { index, row in
                                Button {
                                    Task {
                                        guard session.page?.folder == folder,
                                              session.page?.messages[safe: index]?.id == row.id else { return }
                                        await session.open(row: index)
                                    }
                                } label: {
                                    Text(verbatim: row.subject)
                                }
                            }
                            if let body = session.body {
                                Text(verbatim: body).textSelection(.enabled)
                            }
                        }
                        if case .loading = session.state {
                            ProgressView(offlineLabel("Loading messages"))
                        } else if case .failed = session.state {
                            Text("Could not load messages", tableName: "OfflineDemoUI")
                        }
                        Button(offlineLabel("End demo session")) { Task { await session.signOut() } }
                    }
                } else {
                    Text("Could not load messages", tableName: "OfflineDemoUI")
                }
            }
            .navigationTitle(offlineLabel("Read-only demo"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task(id: folder) { [folder] in await session?.load(folder) }
            .onDisappear {
                if let session { Task { await session.signOut() } }
            }
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
#endif
