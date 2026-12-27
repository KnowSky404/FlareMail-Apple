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
        if url.path == "/api/workspace/mailbox", url.query == "folder=archive", mode.hasPrefix("archive") {
            let owner = mode == "archive-swapped" ? "other" : "owner"
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"page":{"folder":"archive","section":"archive","limit":40,"query":"",
            "filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,
            "nextCursor":null,"hasMore":false,"messages":[{"id":"email:demo-inbound","folder":"inbox",
            "source":"inbound","entityKind":"inbound","ownerUserId":"\(owner)","body":"","read":false,
            "fromName":"Juniper Library","fromEmail":"desk@juniper.example","toEmail":"reader@demo.example",
            "envelopeRecipient":"reader@demo.example","recipientAddressId":"library-reader","subject":"Library",
            "messageId":"<hold.42@demo.example>","preview":"Loan","sentAt":"2026-04-02T09:30:00Z",
            "archivedAt":"2026-04-03T10:00:00Z","quarantinedAt":null}]}}}
            """.utf8))
        }
        let result = try BundledReadDemo.response(for: url, paginated: true)
        if mode.hasPrefix("wrong-") {
            var wire = String(decoding: result.data, as: UTF8.self)
            if url.path == "/api/workspace/mailbox" {
                switch mode {
                case "wrong-query": wire = wire.replacingOccurrences(of: #""query":"""#, with: #""query":"is:trash""#)
                case "wrong-section": wire = wire.replacingOccurrences(of: #""section":"inbox""#, with: #""section":"archive""#)
                case "wrong-filter": wire = wire.replacingOccurrences(of: #""filter":"all""#, with: #""filter":"starred""#)
                case "wrong-address-bytes": wire = wire.replacingOccurrences(of: "library-reader", with: "library-K")
                case "wrong-category": wire = wire.replacingOccurrences(of: #""category":"all""#, with: #""category":"primary""#)
                case "wrong-identity": wire = wire.replacingOccurrences(of: #""identityFilter":null"#, with: #""identityFilter":"other""#)
                case "wrong-label": wire = wire.replacingOccurrences(of: #""labelId":null"#, with: #""labelId":"label""#)
                case "wrong-delivery": wire = wire.replacingOccurrences(of: #""deliveryStatus":null"#, with: #""deliveryStatus":"sent""#)
                case "wrong-legacy": wire = wire.replacingOccurrences(of: #""section":"#, with: #""absent":"#)
                case "wrong-archive": wire = wire.replacingOccurrences(of: #""source":"inbound""#, with: #""source":"inbound","archivedAt":"2026-04-02T10:00:00Z""#)
                case "wrong-type": wire = wire.replacingOccurrences(of: #""entityKind":"inbound""#, with: #""entityKind":"message""#)
                case "wrong-deleted": wire = wire.replacingOccurrences(of: #""source":"inbound""#, with: #""source":"inbound","deletedAt":"2026-04-02T10:00:00Z""#)
                case "wrong-owner": wire = wire.replacingOccurrences(of: #""ownerUserId":"owner""#, with: #""ownerUserId":"owner","ownerUserId":"other""#)
                default: break
                }
            } else if url.path.hasSuffix("/detail") {
                switch mode {
                case "wrong-address-bytes": wire = wire.replacingOccurrences(of: "library-reader", with: "library-\u{212A}")
                case "wrong-date": wire = wire.replacingOccurrences(of: "2026-04-02T09:30:00Z", with: "2026-04-02T09:31:00Z")
                case "wrong-missing-date": wire = wire.replacingOccurrences(of: #""date":"#, with: #""absent":"#)
                case "wrong-message": wire = wire.replacingOccurrences(of: "hold.42", with: "hold.43")
                case "wrong-missing-message": wire = wire.replacingOccurrences(of: #""messageId":"#, with: #""absent":"#)
                case "wrong-address": wire = wire.replacingOccurrences(of: "library-reader", with: "swapped")
                case "wrong-envelope": wire = wire.replacingOccurrences(of: "reader@demo.example", with: "Reader@demo.example")
                case "wrong-duplicate": wire = wire.replacingOccurrences(of: #""hasHtml":true"#, with: #""hasHtml":true,"hasHtml":true"#)
                default: break
                }
            }
            return .init(status: result.status, body: Data(wire.utf8))
        }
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
    if !mode.hasPrefix("wrong-") { try #require(reader.offersFormatting) }
    return (model, server, reader)
}

@Test @MainActor func formattedInboxRejectsAmbiguousOrMismatchedDetail() async throws {
    for mode in ["wrong-archive", "wrong-type", "wrong-deleted", "wrong-owner", "wrong-address", "wrong-address-bytes",
                 "wrong-envelope", "wrong-duplicate", "wrong-date", "wrong-missing-date",
                 "wrong-message", "wrong-missing-message", "wrong-query", "wrong-section", "wrong-filter",
                 "wrong-category", "wrong-identity", "wrong-label", "wrong-delivery", "wrong-legacy"] {
        let (model, server, reader) = try await openedHTML(mode)
        #expect(!reader.offersFormatting, "\(mode)")
        #expect(reader.body == "The book is at the front desk through Sunday.")
        let text = await model.formattedText(rowID: "email:demo-inbound", pageToken: reader.fixtureTriagePageToken)
        #expect(text == nil)
        #expect(await server.reads == 0)
    }
}

@Test @MainActor func formattedInboxRechecksTheArchiveAndOwner() async throws {
    for mode in ["archive", "archive-swapped"] {
        let (model, server, reader) = try await openedHTML(mode)
        let inbox = reader.fixtureTriagePageToken
        await model.show(.archive)
        await model.open(messageID: "email:demo-inbound", in: .archive)
        #expect(reader.body == "The book is at the front desk through Sunday.")
        #expect(reader.offersFormatting == (mode == "archive"))
        let stale = await model.formattedText(rowID: "email:demo-inbound", pageToken: inbox)
        #expect(stale == nil)
        let current = await model.formattedText(rowID: "email:demo-inbound", pageToken: reader.fixtureTriagePageToken)
        #expect(current.map { String($0.characters) } == (mode == "archive" ? "Approved" : nil))
        #expect(await server.reads == (mode == "archive" ? 1 : 0))
    }
}

@Test @MainActor func formattedInboxBindsWindowGrantAndCancellation() async throws {
    for mode in ["grant", "cancel", "window", "message"] {
        let (model, server, reader) = try await openedHTML("late")
        let other = try await openedHTML("ok")
        let token = reader.fixtureTriagePageToken
        let crossed = await other.0.formattedText(rowID: "email:demo-inbound", pageToken: token)
        #expect(crossed == nil)
        #expect(await other.1.reads == 0)
        model.setMailboxEditsEnabled(true)
        let task = Task { await model.formattedText(rowID: "email:demo-inbound", pageToken: token) }
        for _ in 0..<2000 {
            if await server.waiting { break }
            await Task.yield()
        }
        try #require(await server.waiting)
        switch mode {
        case "grant":
            model.setMailboxEditsEnabled(false)
            model.setMailboxEditsEnabled(true)
        case "cancel": task.cancel()
        case "window": await model.signOut()
        default: await model.open(messageID: "email:demo-inbound", in: .inbox)
        }
        await server.resume()
        #expect(await task.value == nil)
        #expect(await server.reads == 1)
        #expect(other.2.offersFormatting)
        #expect(await other.1.reads == 0)
    }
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
