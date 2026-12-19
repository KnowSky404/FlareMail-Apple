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
    private let loadMessages: Loader
    @ObservationIgnored private var requestNumber = 0

    public init(loader: @escaping Loader = { DemoFolder.sampleMessages(in: $0) }) {
        self.loadMessages = loader
    }

    public func load(_ folder: DemoFolder, query: String = "") async {
        guard !Task.isCancelled else { return }
        requestNumber += 1
        let current = requestNumber
        self.folder = folder
        self.query = query
        state = .loading
        do {
            let messages = try await loadMessages(folder)
            guard !Task.isCancelled, current == requestNumber else { return }
            let terms = query.split(whereSeparator: \.isWhitespace)
            let matches = terms.isEmpty ? messages : messages.filter { message in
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
}
