import Foundation

public struct Message: Identifiable, Sendable {
    public let id: String
    public let senderName: String
    public let senderAddress: String
    public let recipientAddress: String
    public let subject: String
    public let body: String
    public let receivedAt: Date

    public init(
        id: String,
        senderName: String,
        senderAddress: String,
        recipientAddress: String,
        subject: String,
        body: String,
        receivedAt: Date
    ) {
        self.id = id
        self.senderName = senderName
        self.senderAddress = senderAddress
        self.recipientAddress = recipientAddress
        self.subject = subject
        self.body = body
        self.receivedAt = receivedAt
    }

    public var preview: String {
        String(body.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(160))
    }
}
