import Foundation
import Testing
@testable import FlareMailCore

private func envelope(
    _ counts: String = #"{ "inboxCount": 200, "unreadCount": 3, "draftsCount": 5, "archiveCount": 10, "sentCount": 1000, "starredCount": 12 }"#,
    scope: String = #"{"identityFilter": null}"#,
    ok: Bool = true
) -> Data {
    Data("""
        {"ok":\(ok),"data":{"metrics":\(counts),"metricsScope":\(scope)},"requestId":"synthetic"}
        """.utf8)
}

@Test func ownerWideMetricsRequireExplicitScopeAndAuthoritativeCounts() throws {
    let metrics = try MailboxNavigationMetrics.parseOwnerWide(status: 200, body: envelope())
    #expect(metrics == .init(inboxCount: 200, unreadCount: 3, draftsCount: 5))
    let empty = try MailboxNavigationMetrics.parseOwnerWide(status: 200,
        body: envelope(#"{ "inboxCount": 0, "unreadCount": 0, "draftsCount": 0 }"#))
    #expect(empty == .init(inboxCount: 0, unreadCount: 0, draftsCount: 0))
}

@Test func ownerWideMetricsRejectMissingScope() {
    #expect(throws: MailboxNavigationMetrics.Failure.invalidResponse) {
        try MailboxNavigationMetrics.parseOwnerWide(status: 200, body: envelope(scope: #"{}"#))
    }
}

@Test(arguments: [
    #"{"identityFilter": {"kind": "address", "id": "synthetic-address"}}"#,
    #"{"identityFilter": {"kind": "domain", "id": "synthetic-domain"}}"#,
    #"{"identityFilter": "null"}"#,
    #"{"identityFilter": false}"#,
])
func ownerWideMetricsRejectDifferentIdentity(scope: String) {
    #expect(throws: MailboxNavigationMetrics.Failure.wrongIdentityScope) {
        try MailboxNavigationMetrics.parseOwnerWide(status: 200, body: envelope(scope: scope))
    }
}

@Test(arguments: [
    #"{}"#,
    #"{"inboxCount": 4, "unreadCount": 5, "draftsCount": 0}"#,
    #"{"inboxCount": -1, "unreadCount": 0, "draftsCount": 0}"#,
    #"{"inboxCount": 4, "unreadCount": -1, "draftsCount": 0}"#,
    #"{"inboxCount": 4, "unreadCount": 2, "draftsCount": -1}"#,
    #"{"inboxCount": 4, "unreadCount": 2.5, "draftsCount": 0}"#,
    #"{"inboxCount": 4, "unreadCount": true, "draftsCount": 0}"#,
    #"{"inboxCount": 4, "unreadCount": "2", "draftsCount": 0}"#,
    #"{"inboxCount": 4, "unreadCount": null, "draftsCount": 0}"#,
    #"{"inboxCount": 9007199254740992, "unreadCount": 2, "draftsCount": 0}"#,
    #"{"inboxCount": 4, "unreadCount": 2, "draftsCount": 9007199254740992}"#,
    #"{"inboxCount": 4, "draftsCount": 0}"#,
])
func ownerWideMetricsRejectInvalidCounts(counts: String) {
    #expect(throws: MailboxNavigationMetrics.Failure.invalidResponse) {
        try MailboxNavigationMetrics.parseOwnerWide(status: 200, body: envelope(counts))
    }
}

@Test func navigationMetricFailureCannotBecomeAZeroBadge() {
    for (status, failure): (Int, MailboxNavigationMetrics.Failure) in [
        (401, .authenticationRequired), (403, .accessDenied),
        (404, .unsupported), (405, .unsupported), (400, .unexpectedStatus(400)),
        (429, .unexpectedStatus(429)), (502, .unexpectedStatus(502)),
    ] {
        #expect(throws: failure) {
            try MailboxNavigationMetrics.parseOwnerWide(status: status, body: envelope())
        }
    }
    for body in [Data(), Data("not JSON".utf8), envelope(ok: false),
                 Data(repeating: 0, count: MailboxNavigationMetrics.maximumResponseBytes + 1)] {
        #expect(throws: MailboxNavigationMetrics.Failure.invalidResponse) {
            try MailboxNavigationMetrics.parseOwnerWide(status: 200, body: body)
        }
    }
}
