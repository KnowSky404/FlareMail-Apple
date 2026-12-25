#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private func document(_ fragment: String) -> Data {
    Data("""
    <!doctype html>
    <html lang="zh-CN">
    <head><style>body {background:url(https://blocked.invalid)}</style></head>
    <body><div class="fm-email-content">\(fragment)</div></body>
    </html>
    """.utf8)
}

@Test func formattedInboxOnlyEmitsInertRuns() throws {
    let result = try InboundFormatting.project(document("""
    <fm-email-html><fm-email-body><h2>Plan &amp; time</h2><p><b>Today</b> <i>at &#x31;2</i></p><ul><li>Lunch</li></ul>\
    <a href="https://blocked.invalid" onclick="bad()">R&amp;D</a><img alt="a > b" src="/cid?cid_signature=private">\
    <p>&lt;strong&gt;literal&lt;/strong&gt;</p></fm-email-body></fm-email-html>
    """))
    let text = String(result.characters)
    #expect(text.contains("Plan & time") && text.contains("Today at 12") && text.contains("• Lunch"))
    #expect(text.contains("R&D") && text.contains("<strong>literal</strong>"))
    #expect(!text.contains("bad") && !text.contains("blocked") && !text.contains("private"))
    #expect(result.runs.allSatisfy { $0.link == nil })
    #expect(result.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
    #expect(result.runs.contains { $0.inlinePresentationIntent == .emphasized })
}

@Test func formattedInboxRejectsActiveMalformedAndOversizedInput() {
    for bad in ["<script>secret</script>", "<iframe src=\"/other\"></iframe>", "<meta http-equiv=\"refresh\">",
                "<form>secret</form>", "<svg></svg>", "<style>@import url(x)</style>", "<b>unclosed",
                "<p>broken</div>", #"<img src="broken>secret"#, "<a href=bad>text</a>", "<img src=\"/img\">", String(repeating: "<div>", count: 70),
                String(repeating: "x", count: 262145), String(repeating: "<b>a</b>", count: 4097)] {
        #expect(throws: PREPasswordSession.Failure.invalidResponse) { try InboundFormatting.project(document(bad)) }
    }
    for data in [Data([0xff]), Data("<html>Login</html>".utf8)] {
        #expect(throws: PREPasswordSession.Failure.invalidResponse) { try InboundFormatting.project(data) }
    }
}

@Test func formattedInboxValidatesDeclaredAttachmentTypeAndDisposition() throws {
    let item = try JSONDecoder().decode(ReadOnlyClient.InboundAttachment.self, from: Data(
        #"{"filename":"note.txt","size":42,"contentType":"Text/Plain","inline":true,"downloadUrl":"https://blocked.invalid"}"#.utf8))
    #expect(item.mediaType == "text/plain" && item.inline == true)
    let bad = try JSONDecoder().decode(ReadOnlyClient.InboundAttachment.self, from: Data(
        #"{"filename":"note.txt","size":42,"contentType":"text/plain\nLocation: other","inline":"yes"}"#.utf8))
    #expect(bad.mediaType == nil && bad.inline == nil && bad.byteCount == 42)
}

private actor FormattedServer {
    var signedIn = false
    let mode: String
    private(set) var reads = 0
    private var held: CheckedContinuation<Void, Never>?
    init(_ mode: String) { self.mode = mode }
    var waiting: Bool { held != nil }
    func resume() { held?.resume(); held = nil }
    func handle(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "html.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil)
        if url.path.hasSuffix("/html") {
            reads += 1
            #expect(url.absoluteString == "https://html.synthetic.example/api/workspace/messages/email%3Ademo-inbound/html?mode=safe")
            #expect(request.value(forHTTPHeaderField: "Accept") == "text/html")
            if mode == "late" || mode == "expired" { await withCheckedContinuation { held = $0 } }
            return .init(status: mode == "expired" ? 401 : mode == "redirect" ? 302 : 200,
                         body: document("<p>Approved</p>"), htmlUTF8: mode != "mime")
        }
        if url.path == "/api/workspace/mailbox/metrics" {
            let result = BundledReadDemo.navigationMetrics(inbox: 2, unread: 1)
            return .init(status: result.status, body: result.data)
        }
        let result = try BundledReadDemo.response(for: url, paginated: true)
        return .init(status: result.status, body: result.data)
    }
}

@MainActor private func openedHTML(_ mode: String) async throws -> (SelfHostedInbox, FormattedServer, OfflineReadPresentation) {
    let server = FormattedServer(mode)
    let origin = try SelfHostedOrigin("https://html.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await server.handle($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    let reader = try #require(model.reader)
    let address = try #require(URL(string: "https://html.synthetic.example/api/workspace/messages/email%3Ademo-inbound/html?mode=safe"))
    await #expect(throws: ReadOnlyClient.Failure.authorizationDenied) { try await session.authorizedRead(address) }
    await model.open(messageID: "email:demo-inbound", in: .inbox)
    try #require(reader.offersFormatting)
    return (model, server, reader)
}

@Test @MainActor func formattedInboxExplicitSelectionAndSafeFallback() async throws {
    for mode in ["ok", "mime", "redirect"] {
        let (model, server, reader) = try await openedHTML(mode)
        let stamp = reader.fixtureTriagePageToken
        let wrong = await model.formattedText(rowID: "email:bad", pageToken: stamp)
        #expect(wrong == nil)
        #expect(await server.reads == 0)
        let text = await model.formattedText(rowID: "email:demo-inbound", pageToken: stamp)
        #expect(text.map { String($0.characters) } == (mode == "ok" ? "Approved" : nil))
        #expect(reader.body == "The book is at the front desk through Sunday.")
        await model.open(messageID: "email:demo-inbound", in: .inbox)
        let stale = await model.formattedText(rowID: "email:demo-inbound", pageToken: stamp)
        #expect(stale == nil)
        #expect(await server.reads == 1)
    }
}

@Test @MainActor func formattedInboxDropsLateResponsesAndRetiresOnCancelled401() async throws {
    for mode in ["late", "expired"] {
        let (model, server, reader) = try await openedHTML(mode)
        let stamp = reader.fixtureTriagePageToken
        let task = Task { await model.formattedText(rowID: "email:demo-inbound", pageToken: stamp) }
        for _ in 0..<1000 {
            if await server.waiting { break }
            await Task.yield()
        }
        try #require(await server.waiting)
        await model.show(.archive)
        #expect(!reader.offersFormatting)
        if mode == "expired" { task.cancel() }
        await server.resume()
        #expect(await task.value == nil)
        if mode == "expired" { #expect(model.reader == nil && reader.body == nil) }
        else { #expect(model.reader === reader && model.folder == .archive) }
    }
}
#endif
