#if (os(macOS) && SWIFT_PACKAGE) || (!FLAREMAIL_SELF_HOSTED && !FLAREMAIL_SELF_HOSTED_UI_TEST && !FLAREMAIL_INTERNAL_FIXTURE)
import Foundation
import Observation

public enum DemoFolder: String, Sendable, CaseIterable, Identifiable {
    case inbox, archive, sent

    public var id: Self { self }

    public static func sampleMessages(in folder: Self) -> [Message] {
        switch folder {
        case .inbox: Array(Inbox.demo.messages.dropLast())
        case .archive: Array(Inbox.demo.messages.suffix(1))
        case .sent: Inbox.sentDemo.messages
        }
    }
}

public enum DemoReadFilter: Sendable {
    case all, unread

    public func supported(in folder: DemoFolder) -> Self {
        folder == .sent ? .all : self
    }
}

/// The demo knows its own synthetic delivery identity; this is not a MIME
/// recipient inference or authorization rule for real messages.
public enum DemoIdentityScope: Sendable, Hashable {
    case all
    case domain(String)
    case address(String)

    public static let demoChoices: [Self] = [
        .all, .domain("demo.example"), .domain("studio.example"),
        .address("reader@demo.example"), .address("reader@studio.example")
    ]

    fileprivate static func address(of message: Message, in folder: DemoFolder) -> String {
        (folder == .sent ? message.senderAddress : message.recipientAddress).lowercased()
    }

    fileprivate func includes(_ message: Message, in folder: DemoFolder) -> Bool {
        let identity = Self.address(of: message, in: folder)
        switch self {
        case .all: return true
        case .address(let address): return identity == address.lowercased()
        case .domain(let domain):
            let parts = identity.split(separator: "@", omittingEmptySubsequences: false)
            return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty
                && parts[1] == domain.lowercased()
        }
    }
}

public enum DemoSearchScope: Sendable {
    case currentFolder, allFolders

    public func effective(for query: String) -> Self {
        query.allSatisfy(\.isWhitespace) ? .currentFolder : self
    }

    public func effectiveFilter(_ filter: DemoReadFilter, in folder: DemoFolder) -> DemoReadFilter {
        self == .allFolders ? filter : filter.supported(in: folder)
    }
}

public struct DemoSearchHit: Sendable, Identifiable {
    public struct ID: Hashable, Sendable {
        let folder: DemoFolder
        let messageID: String
    }

    public let folder: DemoFolder
    public let message: Message
    public var id: ID { ID(folder: folder, messageID: message.id) }
}

/// A preview of related bundled messages, not an RFC threading algorithm or
/// a lookup in any account. Thread and sample mailbox identity must both match.
public enum DemoConversation {
    public static func related(
        to message: Message, in folder: DemoFolder, identity: DemoIdentityScope
    ) -> [DemoSearchHit] {
        let bundled = DemoFolder.allCases.flatMap { source in
            DemoFolder.sampleMessages(in: source).map { DemoSearchHit(folder: source, message: $0) }
        }
        return related(to: message, in: folder, identity: identity, candidates: bundled)
    }

    static func related(
        to message: Message, in folder: DemoFolder,
        identity: DemoIdentityScope, candidates: [DemoSearchHit]
    ) -> [DemoSearchHit] {
        guard let thread = message.threadID, !thread.isEmpty,
              identity.includes(message, in: folder) else { return [] }
        let address = DemoIdentityScope.address(of: message, in: folder)
        guard candidates.contains(where: {
            $0.folder == folder && $0.message.id == message.id && $0.message.threadID == thread
                && DemoIdentityScope.address(of: $0.message, in: folder) == address
        }) else { return [] }
        return candidates.enumerated().filter { entry in
            let hit = entry.element
            return (hit.folder != folder || hit.message.id != message.id)
                && hit.message.threadID == thread && identity.includes(hit.message, in: hit.folder)
                && DemoIdentityScope.address(of: hit.message, in: hit.folder) == address
        }.sorted {
            if $0.element.message.receivedAt != $1.element.message.receivedAt {
                return $0.element.message.receivedAt < $1.element.message.receivedAt
            }
            return $0.offset < $1.offset
        }.map(\.element)
    }
}

@MainActor @Observable
public final class OfflineMailbox {
    public enum State {
        case loading, empty, failed
        case messages([Message])
        case searchHits([DemoSearchHit])
    }

    public typealias Loader = @Sendable (DemoFolder) async throws -> [Message]
    public private(set) var state: State = .loading
    public private(set) var folder: DemoFolder?
    public private(set) var query = ""
    public private(set) var filter: DemoReadFilter = .all
    public private(set) var identity: DemoIdentityScope = .all
    public private(set) var searchScope: DemoSearchScope = .currentFolder
    private let loadMessages: Loader
    @ObservationIgnored private var requestNumber = 0
    @ObservationIgnored private var readInSession: Set<ReadIdentity> = []

    private var starredInSession: Set<ReadIdentity> = []

    private struct ReadIdentity: Hashable {
        let folder: DemoFolder
        let id: String
    }

    public init(loader: @escaping Loader = { DemoFolder.sampleMessages(in: $0) }) {
        self.loadMessages = loader
    }

    public func load(
        _ folder: DemoFolder, query: String = "", filter: DemoReadFilter = .all,
        identity: DemoIdentityScope = .all, searchScope: DemoSearchScope = .currentFolder
    ) async {
        guard !Task.isCancelled else { return }
        requestNumber += 1
        let current = requestNumber
        self.folder = folder
        self.query = query
        let searchScope = searchScope.effective(for: query)
        let filter = searchScope.effectiveFilter(filter, in: folder)
        self.filter = filter
        self.identity = identity
        self.searchScope = searchScope
        state = .loading
        let terms = query.split(whereSeparator: \.isWhitespace)
        let folders: [DemoFolder] = searchScope == .allFolders
            ? DemoFolder.allCases.filter { $0 != .sent || filter != .unread } : [folder]
        do {
            var hits: [DemoSearchHit] = []
            for source in folders {
                let messages = try await loadMessages(source)
                guard !Task.isCancelled, current == requestNumber else { return }
                hits += matching(messages, in: source, terms: terms, filter: filter, identity: identity)
                    .map { DemoSearchHit(folder: source, message: $0) }
            }
            if hits.isEmpty { state = .empty }
            else if searchScope == .currentFolder {
                state = .messages(Inbox(messages: hits.map(\.message)).messages)
            } else {
                state = .searchHits(hits.enumerated().sorted {
                    if $0.element.message.receivedAt != $1.element.message.receivedAt {
                        return $0.element.message.receivedAt > $1.element.message.receivedAt
                    }
                    return $0.offset < $1.offset
                }.map(\.element))
            }
        } catch {
            guard !Task.isCancelled, current == requestNumber else { return }
            state = .failed
        }
    }

    private func matching(
        _ messages: [Message], in folder: DemoFolder, terms: [Substring],
        filter: DemoReadFilter, identity: DemoIdentityScope
    ) -> [Message] {
        messages.compactMap { message in
            guard identity.includes(message, in: folder) else { return nil }
            let visible = readInSession.contains(.init(folder: folder, id: message.id))
                ? message.markingRead() : message
            guard filter != .unread || !visible.isRead else { return nil }
            let counterparts = folder == .sent
                ? [message.recipientAddress] : [message.senderName, message.senderAddress]
            let fields = counterparts + [message.subject, message.preview]
            guard terms.allSatisfy({ term in
                fields.contains {
                    $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
                }
            }) else { return nil }
            return visible
        }
    }

    /// Returns a stable reader snapshot only for a currently visible offline
    /// row. Marking read never writes through to a mailbox or a fixture loader.
    public func open(
        id: String, in expectedFolder: DemoFolder, identity expectedIdentity: DemoIdentityScope = .all,
        searchScope expectedSearchScope: DemoSearchScope = .currentFolder
    ) -> Message? {
        guard identity == expectedIdentity, searchScope == expectedSearchScope else { return nil }
        let row = ReadIdentity(folder: expectedFolder, id: id)
        switch state {
        case .messages(let messages):
            guard folder == expectedFolder,
                  let message = messages.first(where: { $0.id == id }) else { return nil }
            let opened = openedMessage(message, row: row)
            if opened.isRead != message.isRead {
                let updated = filter == .unread
                    ? messages.filter { $0.id != id }
                    : messages.map { $0.id == id ? opened : $0 }
                state = updated.isEmpty ? .empty : .messages(updated)
            }
            return opened
        case .searchHits(let hits):
            guard let index = hits.firstIndex(where: {
                $0.folder == expectedFolder && $0.message.id == id
            }) else { return nil }
            let message = hits[index].message
            let opened = openedMessage(message, row: row)
            if opened.isRead != message.isRead {
                var updated = hits
                if filter == .unread { updated.remove(at: index) }
                else { updated[index] = DemoSearchHit(folder: expectedFolder, message: opened) }
                state = updated.isEmpty ? .empty : .searchHits(updated)
            }
            return opened
        default:
            return nil
        }
    }

    public func isStarred(id: String, in folder: DemoFolder) -> Bool {
        starredInSession.contains(.init(folder: folder, id: id))
    }

    /// Marks a visible sample row only; no persistence or provider writes.
    @discardableResult
    public func setStarred(_ starred: Bool, id: String, in source: DemoFolder) -> Bool {
        let visible: Bool
        switch state {
        case .messages(let messages):
            visible = folder == source && messages.contains { $0.id == id }
        case .searchHits(let hits):
            visible = hits.contains { $0.folder == source && $0.message.id == id }
        default:
            visible = false
        }
        guard visible else { return false }
        let row = ReadIdentity(folder: source, id: id)
        if starred { starredInSession.insert(row) }
        else { starredInSession.remove(row) }
        return true
    }

    private func openedMessage(_ message: Message, row: ReadIdentity) -> Message {
        guard row.folder != .sent, !message.isRead else { return message }
        readInSession.insert(row)
        return message.markingRead()
    }
}
#endif
