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
