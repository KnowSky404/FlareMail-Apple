#if DEBUG && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && os(macOS)
import Foundation
import Testing
@testable import FlareMailCore

private actor InlineService {
    private let fixture = InlineReadingFixture()
    private let fault: String
    private var signedIn = false
    private var release: CheckedContinuation<Void, Never>?
    var waiting: Bool { release != nil }
    var documents = 0, images = 0, directories = 0
    init(_ fault: String) { self.fault = fault }

    func resume() { release?.resume(); release = nil }

    func respond(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "inline.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil)
        #expect(!url.absoluteString.contains("ci1."))
        if url.path == "/api/workspace/mail-identities" {
            directories += 1
            if fault == "disabled" || (fault == "remapped" && directories > 1) {
                let raw = InlineReadingFixture.directory.replacingOccurrences(of: "library-reader", with: "gone")
                return .init(status: 200, body: Data(raw.utf8))
            }
            return try #require(fixture.response(request))
        }
        if url.path == InlineReadingFixture.path {
            let image = request.value(forHTTPHeaderField: "X-Inline-Slot") != nil
            if image { images += 1 } else { documents += 1 }
            if (image && fault == "hold") || (!image && fault == "delay") {
                await withCheckedContinuation { release = $0 }
            }
            if fault == "absent" { return .init(status: 503, body: Data()) }
            if image && fault == "stale" { return .init(status: 409, body: Data()) }
            if image && fault == "expired" { return .init(status: 401, body: Data()) }
            var reply = try #require(fixture.response(request, tamper: fault == "tamper"))
            if fault == "cache" { reply.fileHeaders["cache-control"] = "public" }
            return reply
        }
        if url.path == "/api/workspace/mailbox/metrics" {
            let result = BundledReadDemo.navigationMetrics(inbox: 2, unread: 1)
            return .init(status: result.status, body: result.data)
        }
        #expect(url.path == "/api/workspace/mailbox" || url.path == "/api/workspace/messages/email:demo-inbound/detail")
        let result = try BundledReadDemo.response(for: url, paginated: true)
        return .init(status: result.status, body: result.data)
    }
}

private let inbound = "email:demo-inbound"

@MainActor private func openInline(_ fault: String) async throws -> (SelfHostedInbox, InlineService, UUID) {
    let service = InlineService(fault)
    let origin = try SelfHostedOrigin("https://inline.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await service.respond($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.open(messageID: inbound, in: .inbox)
    let reader = try #require(model.reader)
    try #require(reader.offersFormatting)
    #expect(await service.documents == 0)
    #expect(await service.images == 0)
    return (model, service, reader.fixtureTriagePageToken)
}

@Test @MainActor func inlineTwoExplicitReadsAndNoFallback() async throws {
    for fault in ["ok","absent","cache","disabled","remapped","tamper","stale","expired"] {
        let (model, service, page) = try await openInline(fault)
        let result = await model.inlineDocument(rowID: inbound, page: page)
        #expect(await service.images == 0)
        if ["absent","cache","disabled"].contains(fault) {
            #expect(result == nil)
            #expect(await service.documents == (fault == "disabled" ? 0 : 1))
            continue
        }
        let document = try #require(result)
        #expect(String(document.text.characters) == "Library card\n[▧ 1]")
        #expect(await model.inlineImage(document, index: 1) == nil)
        #expect(await service.images == 0)
        let raster = await model.inlineImage(document, index: 0)
        #expect((raster != nil) == (fault == "ok"))
        #expect(await service.images == (fault == "remapped" ? 0 : 1))
        #expect(await service.documents == 1)
        #expect((model.reader == nil) == (fault == "expired"))
    }
}

@Test @MainActor func inlineRejectsOldOrForeignSelection() async throws {
    let (model, service, page) = try await openInline("ok")
    let other = try await openInline("ok")
    let candidate = await model.inlineDocument(rowID: inbound, page: page)
    let document = try #require(candidate)
    #expect(await other.0.inlineImage(document, index: 0) == nil)
    #expect(await other.1.directories == 0)
    let expired = InlineReading(text: document.text, manifest: document.manifest, source: document.source,
        page: page, connection: document.connection, scope: document.scope, deadline: .now)
    #expect(await model.inlineImage(expired, index: 0) == nil)
    await model.open(messageID: inbound, in: .inbox)
    #expect(await model.inlineDocument(rowID: inbound, page: page) == nil)
    #expect(await model.inlineImage(document, index: 0) == nil)
    #expect(await service.directories == 1)
    #expect(await service.images == 0)
}

@Test @MainActor func inlineDiscardsLateDocumentsAndPixels() async throws {
    for fault in ["hold", "delay"] {
        for action in ["cancel", "revoke", "signout", "selection"] {
            let (model, service, page) = try await openInline(fault)
            let task = Task {
                guard let document = await model.inlineDocument(rowID: inbound, page: page) else { return false }
                if fault == "delay" { return true }
                return await model.inlineImage(document, index: 0) != nil
            }
            for _ in 0..<2000 {
                if await service.waiting { break }
                await Task.yield()
            }
            try #require(await service.waiting)
            switch action {
            case "revoke":
                model.setMailboxEditsEnabled(true)
                model.setMailboxEditsEnabled(false)
            case "cancel": task.cancel()
            case "selection": await model.open(messageID: inbound, in: .inbox)
            default: await model.signOut()
            }
            await service.resume()
            #expect(await task.value == false)
            #expect(await service.images == (fault == "hold" ? 1 : 0))
        }
    }
}
#endif
