public struct Inbox: Sendable {
    public let messages: [Message]

    public init(messages: [Message]) {
        self.messages = messages.sorted { $0.receivedAt > $1.receivedAt }
    }
}
