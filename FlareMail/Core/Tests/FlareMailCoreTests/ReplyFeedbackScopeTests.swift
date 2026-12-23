import Foundation
import Testing
@testable import FlareMailCore

@Test func replyFailureCannotMoveToAnotherReaderConnectionOrMailboxScope() {
    let connection = NSObject()
    let otherConnection = NSObject()
    let page = UUID()
    let route = UUID()
    func scope(connection candidate: NSObject? = nil, row: String = "email:sample",
               query: String = "", filter: ReadOnlyClient.MailboxFilter = .all,
               pageToken: UUID? = nil, readerRouteID: UUID?) -> ReplyFeedbackScope {
        .init(connection: ObjectIdentifier(candidate ?? connection), rowID: row, query: query,
              filter: filter, pageToken: pageToken ?? page, readerRouteID: readerRouteID)
    }
    let attempted = scope(readerRouteID: route)
    #expect(attempted.retainedIfCurrent(scope(readerRouteID: route)) == attempted)
    #expect(attempted.retainedIfCurrent(nil) == nil)
    #expect(attempted.retainedIfCurrent(scope(connection: otherConnection, readerRouteID: route)) == nil)
    #expect(attempted.retainedIfCurrent(scope(row: "email:other", readerRouteID: route)) == nil)
    #expect(attempted.retainedIfCurrent(scope(query: "new search", readerRouteID: route)) == nil)
    #expect(attempted.retainedIfCurrent(scope(filter: .starred, readerRouteID: route)) == nil)
    #expect(attempted.retainedIfCurrent(scope(pageToken: UUID(), readerRouteID: route)) == nil)
    #expect(attempted.retainedIfCurrent(scope(readerRouteID: UUID())) == nil)
    #expect(attempted.retainedIfCurrent(scope(readerRouteID: nil)) == nil)
    let listAttempt = scope(readerRouteID: nil)
    #expect(listAttempt.retainedIfCurrent(scope(readerRouteID: nil)) == listAttempt)
    #expect(listAttempt.retainedIfCurrent(attempted) == nil)
}
