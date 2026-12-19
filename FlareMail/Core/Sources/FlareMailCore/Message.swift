import Foundation

public struct Message: Identifiable, Sendable {
    public let id: String
    public let senderName: String
    public let senderAddress: String
    public let recipientAddress: String
    public let subject: String
    public let body: String
    public let receivedAt: Date
    public let isRead: Bool

    public init(
        id: String,
        senderName: String,
        senderAddress: String,
        recipientAddress: String,
        subject: String,
        body: String,
        receivedAt: Date,
        isRead: Bool = true
    ) {
        self.id = id
        self.senderName = senderName
        self.senderAddress = senderAddress
        self.recipientAddress = recipientAddress
        self.subject = subject
        self.body = body
        self.receivedAt = receivedAt
        self.isRead = isRead
    }

    func markingRead() -> Message {
        guard !isRead else { return self }
        return Message(id: id, senderName: senderName, senderAddress: senderAddress,
                       recipientAddress: recipientAddress, subject: subject, body: body,
                       receivedAt: receivedAt, isRead: true)
    }

    public var preview: String {
        String(body.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(160))
    }
}
