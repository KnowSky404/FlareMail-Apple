import Foundation
import Testing
@testable import FlareMailCore

private actor HostFixture {
    let origin: SelfHostedOrigin
    var signedIn = false
    var expireNext = false
    private(set) var methods: [String] = []
    let attentionRejection: PREPasswordSession.Reply?
    init(_ origin: SelfHostedOrigin, attentionRejection: PREPasswordSession.Reply? = nil) {
        self.origin = origin
        self.attentionRejection = attentionRejection
    }

    func send(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(origin.contains(url))
        let method = request.httpMethod ?? "GET"
        methods.append(method)
        if url.path == "/api/workspace/session" {
            #expect(request.value(forHTTPHeaderField: "Origin") ==
                    (method == "GET" ? nil : origin.url.absoluteString))
            if method == "POST" { signedIn = true }
            if method == "DELETE" { signedIn = false }
            let data = Data("""
                {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
                """.utf8)
            return .init(status: 200, body: data)
        }
        guard signedIn, !expireNext else { return .init(status: 401, body: Data()) }
        if let attentionRejection, url.path == "/api/workspace/mailbox",
           URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(
                URLQueryItem(name: "filter", value: "attention")) == true { return attentionRejection }
        let response = try BundledReadDemo.response(for: url, paginated: true)
        return .init(status: response.status, body: response.data)
    }

    func expire() { expireNext = true }
}

@Test @MainActor func configuredSourceVerifiesCookieReadsAndErasesExpiredInbox() async throws {
    let origin = try SelfHostedOrigin("https://first.synthetic.example:8443")
    let fixture = HostFixture(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    #expect(model.status == .ready)
    let reader = try #require(model.reader)
    #expect(reader.page?.messages.count == 1)
    await #expect(throws: ReadOnlyClient.Failure.authorizationDenied) {
        try await session.authorizedRead(URL(string: "https://other.synthetic.example:8443/api/workspace/mailbox")!)
    }
    await #expect(throws: ReadOnlyClient.Failure.authorizationDenied) {
        try await session.authorizedRead(URL(string: "https://first.synthetic.example:8443/api/workspace/settings")!)
    }
    await #expect(throws: ReadOnlyClient.Failure.authorizationDenied) {
        try await session.authorizedRead(URL(string: "https://first.synthetic.example:8443/api/workspace/messages/email%3Axyz/detail/unexpected")!)
    }
    for query in ["folder=drafts", "folder=inbox&section=sent", "folder=inbox&folder=archive", "folder=inbox&filter=arbitrary", "folder=sent&filter=unread"] {
        await #expect(throws: ReadOnlyClient.Failure.authorizationDenied) {
            try await session.authorizedRead(URL(string:
                "https://first.synthetic.example:8443/api/workspace/mailbox?"+query)!)
        }
    }
    await model.open(messageID: "email:demo-inbound", in: .inbox)
    #expect(reader.body == "The book is at the front desk through Sunday.")
    await fixture.expire()
    await model.open(messageID: "email:demo-inbound", in: .inbox)
    #expect(model.status == .disconnected)
    #expect(model.reader == nil)
    #expect(reader.body == nil && reader.page == nil)
    #expect(await fixture.methods == ["GET", "POST", "GET", "GET", "GET", "GET", "GET"])
}

@Test @MainActor func editingServerAfterLogoutStartsWithANewUnauthenticatedConnection() async throws {
    let first = try SelfHostedOrigin("https://first.synthetic.example")
    let second = try SelfHostedOrigin("https://second.synthetic.example")
    let firstService = HostFixture(first)
    let old = try PREPasswordSession(origin: first.url) { try await firstService.send($0) }
    let firstModel = SelfHostedInbox(origin: first, session: old)
    await firstModel.signIn(username: "fixture", password: "synthetic-only")
    let savedReader = try #require(firstModel.reader)
    await firstModel.signOut()
    let secondService = HostFixture(second)
    let new = try PREPasswordSession(origin: second.url) { try await secondService.send($0) }
    let secondModel = SelfHostedInbox(origin: second, session: new)
    #expect(await !new.authenticated)
    #expect(secondModel.reader == nil && savedReader.page == nil)
    #expect(await firstService.methods == ["GET", "POST", "GET", "GET", "GET", "DELETE"])
    #expect(await secondService.methods.isEmpty)
}

@Test @MainActor func archiveUsesOwnedInboundDetailsWithoutGoingThroughSentOrDraftRoutes() async throws {
    let origin = try SelfHostedOrigin("https://archive.synthetic.example")
    let fixture = HostFixture(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.open(messageID: "email:demo-inbound", in: .inbox)
    let reader = try #require(model.reader)
    #expect(reader.body == "The book is at the front desk through Sunday.")
    await model.show(.archive)
    #expect(model.folder == .archive)
    #expect(reader.page?.folder == .archive)
    #expect(reader.page?.messages.first?.folder == .inbox)
    #expect(reader.body == nil)
    let issuedBefore = await fixture.methods.count
    await model.open(messageID: "email:demo-inbound", in: .inbox)
    await model.open(messageID: "email:demo-inbound", in: .archive)
    await model.open(messageID: "email:demo-archive", in: .inbox)
    #expect(await fixture.methods.count == issuedBefore)
    #expect(reader.body == nil)
    await model.open(messageID: "email:demo-archive", in: .archive)
    #expect(reader.body == "This test message is archived.")
    await model.show(.inbox)
    #expect(reader.page?.folder == .inbox)
    #expect(reader.body == nil)
}

@Test @MainActor func sentDetailHasASeparateBoundedReadAndCannotLeakAcrossFolders() async throws {
    let origin = try SelfHostedOrigin("https://sent.synthetic.example")
    let fixture = HostFixture(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session, allowsSentText: true)
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.show(.sent)
    let reader = try #require(model.reader)
    #expect(reader.page?.messages.first?.subject == "Thanks for holding the book")
    await model.open(messageID: "demo-sent", in: .inbox)
    #expect(reader.body == nil)
    await #expect(throws: ReadOnlyClient.Failure.authorizationDenied) {
        try await session.authorizedRead(URL(string: "https://sent.synthetic.example/api/workspace/messages/demo-sent/body")!)
    }
    #if FLAREMAIL_SELF_HOSTED && !DEBUG
    // Even an explicit fixture opt-in cannot grant a shipping session a body read.
    #expect(!model.canOpenCurrentFolder)
    let before = await fixture.methods.count
    await model.open(messageID: "demo-sent", in: .sent)
    #expect(await fixture.methods.count == before)
    #expect(reader.body == nil)
    #else
    await #expect(throws: ReadOnlyClient.Failure.authorizationDenied) {
        try await session.authorizedSentRead(URL(string: "https://other.synthetic.example/api/workspace/messages/demo-sent/body")!)
    }
    await model.open(messageID: "demo-sent", in: .sent)
    #expect(reader.body == "Thanks. I’ll stop by before Sunday.")
    #endif
    await model.show(.archive)
    #expect(reader.body == nil)
}

@Test @MainActor func nativeSearchScopesRowsToSubmittedQueryAndCurrentFolder() async throws {
    let origin = try SelfHostedOrigin("https://search.synthetic.example")
    let fixture = HostFixture(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.search("  Second test \n", in: .inbox)
    let reader = try #require(model.reader)
    #expect(model.activeSearch == "Second test")
    #expect(reader.page?.messages.map(\.id) == ["email:demo-inbound-second"])
    await model.open(messageID: "email:demo-inbound-second", in: .inbox, expectedSearch: "stale")
    #expect(reader.body == nil)
    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    // This legacy fixture has no typed Owner or recipient mapping. The internal
    // profile must not send a detail request even with the correct query.
    let before = await fixture.methods.count
    await model.open(messageID: "email:demo-inbound-second", in: .inbox, expectedSearch: "Second test")
    let hit = try #require(reader.page?.messages.first)
    #expect(!model.canVerifyInboundSearch(hit, pageToken: reader.fixtureTriagePageToken))
    #expect(reader.body == nil && reader.selection == nil)
    #expect(await fixture.methods.count == before)
    #else
    await model.open(messageID: "email:demo-inbound-second", in: .inbox, expectedSearch: "Second test")
    #expect(reader.body == "Your second test message is ready.")
    #endif
    await model.show(.sent)
    #expect(reader.page?.messages.isEmpty == true)
    await model.search("", in: .inbox)
    #expect(model.activeSearch == "Second test")
    await model.search("", in: .sent)
    #expect(reader.page?.messages.first?.id == "demo-sent")
    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    await model.show(.inbox)
    let cursor = try #require(reader.page?.nextCursor)
    await model.loadMore(in: .inbox, expectedSearch: "", cursor: cursor)
    await model.open(messageID: "email:demo-inbound-second", in: .inbox, expectedSearch: "")
    #expect(reader.body == "Your second test message is ready.")
    #endif
    await model.signOut()
    #expect(model.activeSearch.isEmpty)
}

@Test @MainActor func searchLimitMatchesServerUTF16Units() {
    #expect(SelfHostedInbox.reviewSearch(String(repeating: "🍎", count: 100)) != nil)
    #expect(SelfHostedInbox.reviewSearch(String(repeating: "🍎", count: 101)) == nil)
    #expect(SelfHostedInbox.reviewSearch(" \n ") == "")
}

@Test @MainActor func realProfileDefaultsToSentSummariesWithoutBodyRequests() async throws {
    let origin = try SelfHostedOrigin("https://sent.synthetic.example")
    let service = HostFixture(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await service.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.show(.sent)
    #expect(model.reader?.page?.messages.first?.id == "demo-sent")
    #expect(!model.canOpenCurrentFolder)
    let dispatched = await service.methods.count
    await model.open(messageID: "demo-sent", in: .sent)
    #expect(await service.methods.count == dispatched)
    #expect(model.reader?.body == nil)
}

@Test @MainActor func staleContinuationDoesNotDispatchAgainstChangedFolderQueryOrCursor() async throws {
    let origin = try SelfHostedOrigin("https://pagination.synthetic.example")
    let service = HostFixture(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await service.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    let reader = try #require(model.reader)
    let cursor = try #require(reader.page?.nextCursor)
    let start = await service.methods.count
    await model.loadMore(in: .archive, expectedSearch: "", cursor: cursor)
    await model.loadMore(in: .inbox, expectedSearch: "obsolete", cursor: cursor)
    await model.loadMore(in: .inbox, expectedSearch: "", cursor: "obsolete")
    await model.loadMore(in: .inbox, expectedSearch: "", cursor: cursor, expectedFilter: .unread)
    #expect(await service.methods.count == start)
    #expect(reader.page?.messages.count == 1)
    await model.loadMore(in: .inbox, expectedSearch: "", cursor: cursor)
    #expect(await service.methods.count == start + 1)
    #expect(reader.page?.messages.count == 2)
    await model.loadMore(in: .inbox, expectedSearch: "", cursor: cursor)
    #expect(await service.methods.count == start + 1)
}

@Test @MainActor func attachmentLabelsStayInMemoryAndNeverCreateADownloadRequest() async throws {
    let origin = try SelfHostedOrigin("https://metadata.synthetic.example")
    let fixture = HostFixture(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.open(messageID: "email:demo-inbound", in: .inbox)
    let reader = try #require(model.reader)
    #expect(reader.attachments.map(\.filename) == ["library-note.txt"])
    #expect(reader.attachments.map(\.byteCount) == [815])
    #expect(reader.recipientMetadata.to?.map(\.email) == ["primary@demo.example", "observer@demo.example"])
    #expect(reader.recipientMetadata.cc?.map(\.email) == ["team@demo.example"])
    #expect(reader.envelopeRecipient == "reader@demo.example")
    #expect(await fixture.methods == ["GET", "POST", "GET", "GET", "GET", "GET"])
    await model.show(.archive)
    #expect(reader.attachments.isEmpty && reader.recipientMetadata == .unavailable)
    await model.signOut()
    #expect(reader.attachments.isEmpty && reader.recipientMetadata == .unavailable)
}

@Test func attachmentDecodingBoundsAndSanitizesUntrustedLabelsWithoutLosingBody() throws {
    let malicious: [String: Any] = ["filename": "name\u{202E}.txt", "size": 2, "downloadUrl": "https://unsafe.example"]
    let invalid: [String: Any] = ["filename": "bad", "size": -1]
    let values = [malicious, invalid] + Array(repeating: malicious, count: 40)
    let bytes = try JSONSerialization.data(withJSONObject: [
        "body": "safe plain text", "envelopeRecipient": "recipient@example.test", "attachments": values
    ])
    let detail = try JSONDecoder().decode(ReadOnlyClient.InboundDetail.self, from: bytes)
    #expect(detail.body == "safe plain text")
    #expect(detail.attachments.count == 31)
    #expect(detail.attachments.first?.filename == "name\u{FFFD}.txt")
    #expect(detail.hasOmittedAttachments)
}

@Test @MainActor func mailboxFiltersUseWebScopeAndDoNotMutateAnyMessages() async throws {
    let origin = try SelfHostedOrigin("https://filter.synthetic.example")
    let service = HostFixture(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await service.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    let before = await service.methods.count
    await model.changeFilter(.unread, in: .inbox)
    #expect(model.reader?.page?.messages.map(\.id) == ["email:demo-inbound-second"])
    await model.changeFilter(.starred, in: .inbox)
    #expect(model.reader?.page?.messages.map(\.id) == ["email:demo-inbound"])
    await model.open(messageID: "email:demo-inbound", in: .inbox, expectedFilter: .unread)
    #expect(model.reader?.body == nil)
    await model.show(.sent)
    #expect(model.filter == .all)
    #expect(model.reader?.page?.messages.map(\.id) == ["demo-sent", "demo-delivery-issue"])
    await model.changeFilter(.unread, in: .sent)
    #expect(model.filter == .all)
    await model.changeFilter(.attention, in: .sent)
    #expect(model.reader?.page?.messages.map(\.id) == ["demo-delivery-issue"])
    await model.open(messageID: "demo-delivery-issue", in: .sent, expectedFilter: .all)
    #expect(model.reader?.body == nil)
    await model.show(.archive)
    #expect(model.filter == .all)
    await model.changeFilter(.attention, in: .archive)
    #expect(model.filter == .all)
    #expect(Array(await service.methods.dropFirst(before)) == Array(repeating: "GET", count: 10))
}

@Test @MainActor func olderServerDoesNotFallBackToBroaderSentResults() async throws {
    let origin = try SelfHostedOrigin("https://older.synthetic.example")
    let error = Data(#"{"ok":false,"error":{"code":"INVALID_FILTER"},"requestId":"fixture"}"#.utf8)
    let service = HostFixture(origin, attentionRejection: .init(status: 400, body: error))
    let session = try PREPasswordSession(origin: origin.url) { try await service.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.show(.sent)
    let before = await service.methods.count
    await model.changeFilter(.attention, in: .sent)
    #expect(model.filter == .attention)
    expectReaderFailure(.attentionUnavailable, in: model)
    #expect(model.reader?.page == nil)
    #expect(Array(await service.methods.dropFirst(before)) == ["GET"])
    await model.changeFilter(.all, in: .sent)
    #expect(model.reader?.page?.messages.count == 2)
    #expect(Array(await service.methods.dropFirst(before)) == ["GET", "GET", "GET"])
}

@Test(arguments: [400, 401, 403, 503])
@MainActor func attentionPreservesOtherFailures(status: Int) async throws {
    let origin = try SelfHostedOrigin("https://errors.synthetic.example")
    let error = Data(#"{"ok":false,"error":{"code":"INVALID_QUERY"}}"#.utf8)
    let service = HostFixture(origin, attentionRejection: .init(status: status, body: error))
    let session = try PREPasswordSession(origin: origin.url) { try await service.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.show(.sent)
    await model.changeFilter(.attention, in: .sent)
    switch status {
    case 400: expectReaderFailure(.unexpectedStatus(400), in: model)
    case 401: #expect(model.status == .disconnected && model.reader == nil)
    case 403: expectReaderFailure(.authorizationDenied, in: model)
    case 503: expectReaderFailure(.retryableFailure, in: model)
    default: Issue.record("Unexpected test status")
    }
}

@MainActor private func expectReaderFailure(_ expected: ReadOnlyClient.Failure, in model: SelfHostedInbox) {
    guard case let .failed(actual) = model.reader?.state else {
        Issue.record("Expected reader failure")
        return
    }
    #expect(actual == expected)
}


#if FLAREMAIL_SELF_HOSTED_UI_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
@Test @MainActor func largeSyntheticMailboxPreservesAll500OrderedIdentitiesAndScope() async throws {
    let model = try SelfHostedInbox.fixture(origin: SelfHostedOrigin("https://large-list.synthetic.example"))
    await model.signIn(username: "fixture", password: "synthetic-only")
    let reader = try #require(model.reader)
    let page = try #require(reader.page)
    #expect(page.messages.count == 500)
    #expect(page.messages.map(\.id) == (1...500).map { "email:large-list-" + String(format: "%03d", $0) })
    #expect(MailSummaryTimestamp.parse(page.messages[3].sentAt) == nil)
    #expect(MailSummaryTimestamp.parse(page.messages[1].sentAt) != nil)
    #expect(page.messages[4].preview.isEmpty)
    await model.open(messageID: "email:large-list-010", in: .inbox, expectedSearch: "", expectedFilter: .all)
    #expect(reader.body == "Synthetic body for message 010.")
    #expect(reader.selection == 9)
    await model.changeFilter(.unread, in: .inbox)
    #expect(reader.page?.messages.count == 250)
    #expect(reader.body == nil)
    await model.changeFilter(.starred, in: .inbox)
    #expect(reader.page?.messages.count == 71)
    #expect(reader.page?.messages.allSatisfy { $0.starred == true } == true)
    await model.search("Synthetic message 014", in: .inbox)
    #expect(reader.page?.messages.map(\.id) == ["email:large-list-014"])
    await model.signOut()
    #expect(reader.page == nil)
    #expect(reader.body == nil)
}
#endif


#if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
@Test @MainActor func unavailableReplyPlanDoesNotReplaceTheAcceptedReaderOrPageScope() async throws {
    let origin = try SelfHostedOrigin("https://first.synthetic.example")
    let fixture = HostFixture(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    model.setMailboxEditsEnabled(true)
    let reader = try #require(model.reader)
    let row = try #require(reader.page?.messages.first)
    await model.open(messageID: row.id, in: .inbox, expectedSearch: "", expectedFilter: .all)
    let body = try #require(reader.body)
    let token = reader.fixtureTriagePageToken
    let postsBeforeReply = await fixture.methods.filter { $0 == "POST" }.count
    // This in-memory fixture has no managed sender or reply context route.
    // The existing outbound reply verification must fail without mutation.
    do {
        _ = try await model.replyPlan(rowID: row.id, query: "", filter: .all, pageToken: token)
        Issue.record("Expected the fixture's unavailable reply context to fail")
    } catch {
        #expect(model.reader === reader)
        #expect(reader.body == body)
        #expect(reader.fixtureTriagePageToken == token)
        #expect(model.activeSearch.isEmpty && model.filter == .all)
    }
    #expect(await fixture.methods.filter { $0 == "POST" }.count == postsBeforeReply)
    await model.signOut()
}
#endif

@Test @MainActor func connectionReadyCallbackOnlyObservesVerifiedCurrentSession() async throws {
    let origin = try SelfHostedOrigin("https://ready.synthetic.example")
    let fixture = HostFixture(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await fixture.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    var calls = 0
    await model.signIn(username: "fixture", password: "synthetic-only") {
        #expect(model.status == .ready)
        #expect(model.reader?.page != nil)
        calls += 1
    }
    #expect(calls == 1)
    await model.signIn(username: "fixture", password: "synthetic-only") { calls += 1 }
    #expect(calls == 1)
    await model.signOut()
    await model.signIn(username: "fixture", password: "synthetic-only") { calls += 1 }
    #expect(calls == 1)
    let denied = try PREPasswordSession(origin: origin.url) { request in
        if request.httpMethod == "POST" { return .init(status: 401, body: Data()) }
        return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":false,"authMode":"local","authConfigured":true}}
            """.utf8))
    }
    let failure = SelfHostedInbox(origin: origin, session: denied)
    await failure.signIn(username: "fixture", password: "wrong") { calls += 1 }
    #expect(failure.status == .wrongCredentials && calls == 1)
}

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
@Test @MainActor func swipeActionsResolveOnlyForLiveScopedRowsAndCurrentSessionConsent() async throws {
    let origin = try SelfHostedOrigin("https://swipe.synthetic.example")
    let service = HostFixture(origin)
    let session = try PREPasswordSession(origin: origin.url) { try await service.send($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    let reader = try #require(model.reader)
    func action(_ choice: MailSwipeAction, id: String = "email:demo-inbound",
                token: UUID? = nil, consent: UUID? = nil, query: String = "", filter: ReadOnlyClient.MailboxFilter = .all)
        -> ReadOnlyClient.TriageAction? {
        model.mailboxSwipeTriage(choice, rowID: id, query: query, filter: filter,
                                pageToken: token ?? reader.fixtureTriagePageToken,
                                consentToken: consent ?? model.mailboxSwipeConsentToken)
    }
    #expect(action(.archive) == nil)
    model.setMailboxEditsEnabled(true)
    let first = reader.fixtureTriagePageToken
    #expect(action(.markRead) == nil)
    #expect(action(.markUnread) == .unread)
    #expect(action(.star) == nil)
    #expect(action(.unstar) == .unstar)
    #expect(action(.archive) == .archive)
    for choice in [MailSwipeAction.none, .restoreInbox, .replyAll, .forward] {
        #expect(action(choice) == nil)
    }
    #expect(action(.archive, id: "email:missing") == nil)
    #expect(action(.archive, token: UUID()) == nil)
    #expect(action(.archive, query: "unexpected") == nil)
    #expect(action(.archive, filter: .unread) == nil)
    await model.changeFilter(.unread, in: .inbox)
    #expect(action(.archive, token: first, filter: .unread) == nil)
    #expect(action(.archive, filter: .unread) == nil)
    #expect(action(.markRead, id: "email:demo-inbound-second", filter: .unread) == .read)
    #expect(action(.markUnread, id: "email:demo-inbound-second", filter: .unread) == nil)
    let oldGrant = model.mailboxSwipeConsentToken
    model.setMailboxEditsEnabled(false)
    #expect(action(.markRead, id: "email:demo-inbound-second", filter: .unread) == nil)
    model.setMailboxEditsEnabled(true)
    #expect(action(.markRead, id: "email:demo-inbound-second", consent: oldGrant, filter: .unread) == nil)
    #expect(action(.markRead, id: "email:demo-inbound-second", filter: .unread) == .read)
    await model.show(.sent)
    #expect(action(.archive, id: "demo-sent") == nil)
    await model.signOut()
    #expect(action(.archive) == nil)
    // Preferences and eligibility perform no mailbox mutations.
    #expect(await service.methods.filter { $0 == "POST" }.count == 1)
}
#endif
