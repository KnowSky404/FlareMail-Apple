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

@MainActor @Observable
public final class OfflineMailbox {
    public enum State {
        case loading, empty, failed
        case messages([Message])
    }

    public typealias Loader = @Sendable (DemoFolder) async throws -> [Message]
    public private(set) var state: State = .loading
    public private(set) var folder: DemoFolder?
    public private(set) var query = ""
    public private(set) var filter: DemoReadFilter = .all
    private let loadMessages: Loader
    @ObservationIgnored private var requestNumber = 0
    @ObservationIgnored private var readInSession: Set<ReadIdentity> = []

    private struct ReadIdentity: Hashable {
        let folder: DemoFolder
        let id: String
    }

    public init(loader: @escaping Loader = { DemoFolder.sampleMessages(in: $0) }) {
        self.loadMessages = loader
    }

    public func load(_ folder: DemoFolder, query: String = "", filter: DemoReadFilter = .all) async {
        guard !Task.isCancelled else { return }
        requestNumber += 1
        let current = requestNumber
        self.folder = folder
        self.query = query
        let filter = filter.supported(in: folder)
        self.filter = filter
        state = .loading
        do {
            let messages = try await loadMessages(folder)
            guard !Task.isCancelled, current == requestNumber else { return }
            let terms = query.split(whereSeparator: \.isWhitespace)
            let projected = messages.map { message in
                readInSession.contains(.init(folder: folder, id: message.id))
                    ? message.markingRead() : message
            }
            let visible = filter == .unread ? projected.filter { !$0.isRead } : projected
            let matches = terms.isEmpty ? visible : visible.filter { message in
                let counterparts = folder == .sent
                    ? [message.recipientAddress] : [message.senderName, message.senderAddress]
                let fields = counterparts + [message.subject, message.preview]
                return terms.allSatisfy { term in
                    fields.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil }
                }
            }
            state = matches.isEmpty ? .empty : .messages(Inbox(messages: matches).messages)
        } catch {
            guard !Task.isCancelled, current == requestNumber else { return }
            state = .failed
        }
    }


    /// Returns a stable reader snapshot only for a currently visible offline
    /// row. Marking read never writes through to a mailbox or a fixture loader.
    public func open(id: String, in expectedFolder: DemoFolder) -> Message? {
        guard folder == expectedFolder, case .messages(let messages) = state,
              let message = messages.first(where: { $0.id == id }) else { return nil }
        guard expectedFolder != .sent, !message.isRead else { return message }

        readInSession.insert(.init(folder: expectedFolder, id: id))
        let opened = message.markingRead()
        let updated = filter == .unread
            ? messages.filter { $0.id != id }
            : messages.map { $0.id == id ? opened : $0 }
        state = updated.isEmpty ? .empty : .messages(updated)
        return opened
    }
}
