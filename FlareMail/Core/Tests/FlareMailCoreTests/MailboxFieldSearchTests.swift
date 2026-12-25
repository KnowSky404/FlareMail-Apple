import Foundation
import Testing
@testable import FlareMailCore

@Test func fieldSearchUsesOneQuotedLiteralAndAppliesCompletedUTF16Limit() {
    #expect(MailboxFieldSearch.query.reviewedQuery("  is:unread from:a+b@example.test  ") == "is:unread from:a+b@example.test")
    #expect(MailboxFieldSearch.from.reviewedQuery("  a+b@example.test ") == #"from:"a+b@example.test""#)
    #expect(MailboxFieldSearch.to.reviewedQuery("名字: 示例") == #"to:"名字: 示例""#)
    #expect(MailboxFieldSearch.subject.reviewedQuery(#"a "quote" \ path: x"#) == #"subject:"a \"quote\" \\ path: x""#)
    #expect(MailboxFieldSearch.subject.reviewedQuery(#"x" is:trash"#) == #"subject:"x\" is:trash""#)
    #expect(MailboxFieldSearch.subject.reviewedQuery(" \n ") == "")
    #expect(MailboxFieldSearch.subject.reviewedQuery(String(repeating:"x",count:190))?.utf16.count == 200)
    #expect(MailboxFieldSearch.subject.reviewedQuery(String(repeating:"x",count:191)) == nil)
    #expect(MailboxFieldSearch.subject.reviewedQuery(String(repeating:"🍎",count:95))?.utf16.count == 200)
    #expect(MailboxFieldSearch.subject.reviewedQuery(String(repeating:"🍎",count:96)) == nil)
    #expect(MailboxFieldSearch.subject.reviewedQuery(String(repeating:"\\",count:96)) == nil)
}

private actor ScopedFieldSearchFixture {
    var urls: [URL] = []
    func get(_ url: URL) throws -> ReadOnlyClient.Response {
        urls.append(url)
        let parts = try #require(URLComponents(url: url,resolvingAgainstBaseURL:false))
        #expect(parts.host == "fields.synthetic.example" && parts.path == "/api/workspace/mailbox")
        let items = try #require(parts.queryItems)
        let query = items.first { $0.name == "q" }?.value
        if query == "unknown:word" { return .init(status:400,data:Data(#"{"ok":false,"error":{"code":"INVALID_SEARCH_QUERY"}}"#.utf8)) }
        let folder = try #require(items.first { $0.name == "folder" }?.value)
        return .init(status:200,data:Data("""
            {"ok":true,"data":{"page":{"folder":"\(folder)","messages":[],"nextCursor":null,"hasMore":false}}}
            """.utf8))
    }
}

@Test func fieldSearchKeepsExactEncodingAndDoesNotBroadenFailedRequest() async throws {
    let origin = URL(string:"https://fields.synthetic.example")!
    let fake = ScopedFieldSearchFixture()
    let client = try ReadOnlyClient(origin:origin,ownerID:"synthetic",session:.authorized(origin:origin,ownerID:"synthetic",capabilities:[.mailbox],expiresAt:.distantFuture)) { try await fake.get($0) }
    let query = try #require(MailboxFieldSearch.subject.reviewedQuery(#"a+b: 中文 "quoted" \ path"#))
    _ = try await client.mailbox(.inbox,cursor:"cursor+one",query:query,filter:.starred)
    let first = try #require((await fake.urls).first)
    let parts = try #require(URLComponents(url:first,resolvingAgainstBaseURL:false))
    let items = try #require(parts.queryItems)
    #expect(items == [URLQueryItem(name:"folder",value:"inbox"),URLQueryItem(name:"filter",value:"starred"),URLQueryItem(name:"cursor",value:"cursor+one"),URLQueryItem(name:"q",value:query)])
    #expect(parts.percentEncodedQuery?.contains("a%2Bb") == true && parts.percentEncodedQuery?.contains("cursor%2Bone") == true)
    await #expect(throws:ReadOnlyClient.Failure.unexpectedStatus(400)) {
        _ = try await client.mailbox(.inbox,query:"unknown:word",filter:.starred)
    }
    #expect((await fake.urls).count == 2)
    let rejected = try #require(URLComponents(url:(await fake.urls)[1],resolvingAgainstBaseURL:false)?.queryItems)
    #expect(rejected.contains(URLQueryItem(name:"q",value:"unknown:word")) && rejected.contains(URLQueryItem(name:"filter",value:"starred")))
}

@Test func combinedSearchQuotesEveryValueAndUsesOneAttachmentChoice() throws {
    var form = MailboxSearchForm()
    #expect(form.query == nil)
    form.attachment = .absent
    #expect(form.query == "attachment:no")
    form.attachment = .present
    form.from = "  a+b@example.invalid "
    form.to = "reader"
    form.cc = #"team" is:trash"#
    form.subject = #"x\y"#
    form.label = "Customer: reply"
    #expect(form.query == #"from:"a+b@example.invalid" to:"reader" cc:"team\" is:trash" subject:"x\\y" label:"Customer: reply" attachment:yes"#)
    form = MailboxSearchForm()
    form.cc = "   "
    #expect(form.query == nil)
    form.cc = "\"\u{0301} is:trash"
    #expect(form.query == "cc:\"\\\"\u{0301} is:trash\"")
    form = MailboxSearchForm()
    form.subject = String(repeating: "🍎", count: 95)
    #expect(form.query?.utf16.count == 200)
    form.attachment = .present
    #expect(form.query == nil)
}

@Test func combinedSearchUsesUTCAndRejectsEmptyIntervals() throws {
    var form = MailboxSearchForm()
    let iso = ISO8601DateFormatter()
    form.start = try #require(iso.date(from: "2024-03-01T00:01:00+01:00"))
    form.end = try #require(iso.date(from: "2024-03-01T00:00:00Z"))
    form.dateFilter = .day
    #expect(form.query == "date:2024-02-29")
    form.dateFilter = .since
    #expect(form.query == "after:2024-02-29")
    form.dateFilter = .before
    #expect(form.query == "before:2024-03-01")
    form.dateFilter = .range
    #expect(form.query == "after:2024-02-29 before:2024-03-01")
    form.end = form.start.addingTimeInterval(1)
    #expect(form.invalidDates && form.query == nil)
    form.end = form.start.addingTimeInterval(-86400)
    #expect(form.invalidDates && form.query == nil)
    form.start = Date(timeIntervalSince1970: .nan)
    form.dateFilter = .day
    #expect(form.invalidDates && form.query == nil)
}

@Test func combinedSearchBindsCursorFilterAndMailboxToCompleteQuery() async throws {
    let origin = try #require(URL(string: "https://fields.synthetic.example"))
    let fake = ScopedFieldSearchFixture()
    let client = try ReadOnlyClient(origin: origin, ownerID: "synthetic",
        session: .authorized(origin: origin, ownerID: "synthetic", capabilities: [.mailbox], expiresAt: .distantFuture)
    ) { try await fake.get($0) }
    var form = MailboxSearchForm()
    form.cc = "team+dev@example.invalid"
    form.attachment = .absent
    let query = try #require(form.query)
    for cursor in [nil, "cursor+two"] as [String?] {
        _ = try await client.mailbox(.archive, cursor: cursor, query: query, filter: .unread)
    }
    let urls = await fake.urls
    #expect(urls.count == 2)
    for (index, url) in urls.enumerated() {
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = try #require(parts.queryItems)
        #expect(items.filter { $0.name == "q" }.map(\.value) == [#"cc:"team+dev@example.invalid" attachment:no"#])
        #expect(items.contains(URLQueryItem(name: "folder", value: "archive")))
        #expect(items.contains(URLQueryItem(name: "filter", value: "unread")))
        #expect(items.contains(URLQueryItem(name: "cursor", value: "cursor+two")) == (index == 1))
        #expect(parts.percentEncodedQuery?.contains("team%2Bdev") == true)
    }
}
