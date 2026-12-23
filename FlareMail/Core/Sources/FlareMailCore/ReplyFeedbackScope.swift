import Foundation

/// Ephemeral matching value for a presentation-only reply preparation error.
/// It has no transport, authorization, mailbox mutation or persistence role.
public struct ReplyFeedbackScope: Equatable, Sendable {
    public let connection: ObjectIdentifier
    public let rowID: String
    public let query: String
    public let filter: ReadOnlyClient.MailboxFilter
    public let pageToken: UUID
    public let readerRouteID: UUID?

    public init(connection: ObjectIdentifier, rowID: String, query: String,
                filter: ReadOnlyClient.MailboxFilter, pageToken: UUID, readerRouteID: UUID?) {
        self.connection = connection
        self.rowID = rowID
        self.query = query
        self.filter = filter
        self.pageToken = pageToken
        self.readerRouteID = readerRouteID
    }

    /// A delayed failure belongs only to the original, still-current action.
    public func retainedIfCurrent(_ current: Self?) -> Self? {
        current == self ? self : nil
    }
}
