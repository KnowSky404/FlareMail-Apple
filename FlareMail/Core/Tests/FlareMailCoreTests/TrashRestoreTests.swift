#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

// Synthetic v1 vector captured from #73's local Worker route and temporary D1.
private let sample = #"{"id":"email:mail-1","entityKind":"inbound","ownerUserId":"owner","addressId":"addr","domainId":"domain","email":"owner@example.test","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","deletedAt":"2026-08-21T00:00:00Z","subject":"Field notes","revision":"cc420e235dd30f69b4aefed8ef85308ad862f5a471cad45b7ce886d8f929acfa","originalFolder":"archive"}"#
private let second = #"{"id":"email:mail-1","entityKind":"inbound","ownerUserId":"owner","addressId":"addr","domainId":"domain","email":"owner@example.test","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","deletedAt":"2026-08-21T00:00:00Z","subject":"Field notes","revision":"aa19932f2ad42bc916b5f132dd5ea4168f0b15ce008ac4b3568fcc086a771f9b","originalFolder":"archive"}"#
private let receipt = #"{"operation":{"version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"inbound","id":"email:mail-1","operationId":"1798289887.12345678-1234-4123-8123-1234567890ab","requestSha256":"d131db6fb2cfab3faf41d8d74c493f71a2a5670d36bb83ccc73c3d1bf43aad98","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","restoredAt":"2026-12-26T12:58:07.503Z","expiresAt":1798376287}}"#
private let directory = #"{"ok":true,"data":{"domains":[{"id":"domain","owner_user_id":"owner","domain_name":"example.test"}],"addresses":[{"id":"addr","owner_user_id":"owner","domain_id":"domain","email":"owner@example.test"}]}}"#
private func envelope(_ data: String) -> Data { Data(#"{"ok":true,"data":\#(data),"requestId":"fixture"}"#.utf8) }

@Test func trashRestoreWorkerVector() throws {
    let options = try IdentityCounts.catalog(Data(directory.utf8))
    let row = try #require(TrashRestoreItem.page(envelope(#"{"version":1,"items":[{"id":"email:mail-1","entityKind":"inbound","ownerUserId":"owner","addressId":"addr","domainId":"domain","email":"owner@example.test","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","deletedAt":"2026-08-21T00:00:00Z","subject":"Field notes","revision":"cc420e235dd30f69b4aefed8ef85308ad862f5a471cad45b7ce886d8f929acfa","originalFolder":"archive"}],"nextCursor":null}"#), options).items.first)
    let proof = try RestoreProof(row, operation: "1798289887.12345678-1234-4123-8123-1234567890ab")
    #expect(proof.digest == "d131db6fb2cfab3faf41d8d74c493f71a2a5670d36bb83ccc73c3d1bf43aad98")
    #expect(proof.confirms(envelope(receipt), owner: "owner", now: 1798289890))
    #expect(!proof.confirms(envelope(receipt), owner: "owner", now: 1798376287))
    for key in ["owner", "mail-1", "inbound", "inbox", "2026-07", "1798376287", "committed", proof.digest, proof.operation] {
        #expect(!proof.confirms(envelope(receipt.replacingOccurrences(of: key, with: "bad")), owner: "owner", now: 1798289890))
    }
    try row.checkDetail(envelope(#"{"version":1,"item":{"id":"email:mail-1","entityKind":"inbound","ownerUserId":"owner","addressId":"addr","domainId":"domain","email":"owner@example.test","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","deletedAt":"2026-08-21T00:00:00Z","subject":"Field notes","revision":"cc420e235dd30f69b4aefed8ef85308ad862f5a471cad45b7ce886d8f929acfa","originalFolder":"archive"}}"#))
    for other in [second, sample.replacingOccurrences(of: "Field notes", with: "Changed"),
                  sample.replacingOccurrences(of: "2026-07", with: "2026-08")] {
        #expect(throws: (any Error).self) { try row.checkDetail(envelope(#"{"version":1,"item":\#(other)}"#)) }
    }
    for fragment in ["owner", "addr", "domain", "inbound", "archive", "2026-07", "email:mail-1", "example.test", "revision"] {
        let bad = sample.replacingOccurrences(of: fragment, with: "!")
        #expect(throws: (any Error).self) {
            try TrashRestoreItem.page(envelope(#"{"version":1,"items":[\#(bad)],"nextCursor":null}"#), options)
        }
    }
}

@Test func trashRestoreTypedCollisionAndStrictFields() throws {
    let options = try IdentityCounts.catalog(Data(directory.utf8))
    let base = sample.replacingOccurrences(of: "email:mail-1", with: "mail-1")
        .replacingOccurrences(of: #""archivedAt":"2026-07-01T00:00:00Z""#, with: #""archivedAt":null"#)
    let message = base.replacingOccurrences(of: "inbound", with: "message")
        .replacingOccurrences(of: "inbox", with: "sent").replacingOccurrences(of: "archive\"", with: "sent\"")
    let draft = message.replacingOccurrences(of: "message", with: "draft").replacingOccurrences(of: "sent", with: "drafts")
    let body = #"{"version":1,"items":[\#(sample),\#(message),\#(draft)],"nextCursor":"next_2-"}"#
    let page = try TrashRestoreItem.page(envelope(body), options)
    #expect(page.items.map(\.key) == ["inbound:email:mail-1", "message:mail-1", "draft:mail-1"])
    #expect(page.items.map(\.originalFolder) == ["archive", "sent", "drafts"])
    #expect(page.nextCursor == "next_2-")
    for malformed in [
        body.replacingOccurrences(of: "email:mail-1", with: "email:email:mail-1"),
        body.replacingOccurrences(of: "email:mail-1", with: "email:EMAIL:mail-1"),
        body.replacingOccurrences(of: "next_2-", with: "/cursor"),
        body.replacingOccurrences(of: #""archivedAt":null,"#, with: ""),
        body.replacingOccurrences(of: #""version":1"#, with: #""version":1,"version":1"#),
        body.replacingOccurrences(of: #""version":1"#, with: #""version":2"#),
        body.replacingOccurrences(of: #""folder":"sent""#, with: #""folder":"inbox""#),
        body.replacingOccurrences(of: "Field notes", with: "Bad\u{202e}title")
    ] {
        #expect(throws: (any Error).self) { try TrashRestoreItem.page(envelope(malformed), options) }
    }
}

private actor RestoreServer {
    private var auth = false
    private var mode: String
    private var proof: RestoreProof?
    private var gate: CheckedContinuation<Void, Never>?
    private(set) var posts = 0, lookups = 0, details = 0
    var held: Bool { gate != nil }
    func release() { gate?.resume(); gate = nil }
    func change(_ new: String) { mode = new }
    init(_ mode: String) { self.mode = mode }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "trash.synthetic.example" && url.scheme == "https")
        let post = request.httpMethod == "POST"
        if url.path == "/api/workspace/session" {
            if post { auth = true }
            if request.httpMethod == "DELETE" { auth = false }
            return .init(status: 200, body: Data(#"{"ok":true,"data":{"authenticated":\#(auth),"authMode":"local","authConfigured":true}}"#.utf8))
        }
        if url.path == "/api/workspace/mail-identities" {
            #expect(request.httpMethod == "GET")
            let content = mode == "foreign" ? directory.replacingOccurrences(of: "owner", with: "other") : directory
            return .init(status: 200, body: Data(content.utf8))
        }
        guard url.path == "/api/workspace/trash/restore/v1" else {
            #expect(request.httpMethod == "GET" && !url.path.contains("trash"))
            let value = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: value.status, body: value.data)
        }
        #expect(request.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        if mode == "schema45" { return .init(status: 503, body: Data()) }
        if url.query?.hasPrefix("limit=20") == true {
            #expect(!post && request.httpBody == nil)
            let cursor = mode == "cycle" ? #""more""# : "null"
            let record = mode == "again" ? second : sample
            return .init(status: 200, body: envelope(#"{"version":1,"items":[\#(record)],"nextCursor":\#(cursor)}"#))
        }
        #expect(url.query == "folder=trash&entityKind=inbound&id=email%3Amail-1")
        let parsed = try JSONDecoder().decode(TrashRestoreItem.self, from: Data(sample.utf8))
        if let rev = request.value(forHTTPHeaderField: "X-Trash-Revision") {
            details += 1
            #expect(!post && rev == parsed.revision && request.httpBody == nil)
            if mode == "hold" || mode == "late401" { await withCheckedContinuation { gate = $0 } }
            if mode == "late401" { return .init(status: 401, body: Data()) }
            let row = mode == "stale" ? second : sample
            return .init(status: 200, body: envelope(#"{"version":1,"item":\#(row)}"#))
        }
        if post {
            posts += 1
            #expect(posts == 1 && details == 2)
            #expect(request.value(forHTTPHeaderField: "Origin") == "https://trash.synthetic.example")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.value(forHTTPHeaderField: "X-Trash-Operation-Id") == nil)
            let body = try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())
            let op = try #require(body["operationId"])
            #expect(body == ["operationId": op, "ownerUserId": "owner", "revision": parsed.revision])
            proof = try RestoreProof(parsed, operation: op)
            if mode == "lost" { throw URLError(.timedOut) }
            if mode == "holdPost" { await withCheckedContinuation { gate = $0 } }
            if mode == "409" {
                return .init(status: 409, body: Data(#"{"ok":false,"error":{"code":"TRASH_RESTORE_CONFLICT"}}"#.utf8))
            }
        } else {
            lookups += 1
            #expect(request.httpMethod == "GET" && request.httpBody == nil)
            #expect(request.value(forHTTPHeaderField: "X-Trash-Operation-Id") == proof?.operation)
            #expect(request.value(forHTTPHeaderField: "X-Trash-Request-SHA256") == proof?.digest)
            if let code = Int(mode) { return .init(status: code, body: Data()) }
        }
        let marker = try #require(proof)
        let now = ISO8601DateFormatter().string(from: Date())
        let result = receipt.replacingOccurrences(of: "1798289887.12345678-1234-4123-8123-1234567890ab", with: marker.operation)
            .replacingOccurrences(of: "d131db6fb2cfab3faf41d8d74c493f71a2a5670d36bb83ccc73c3d1bf43aad98", with: mode == "wrong" ? "wrong" : marker.digest)
            .replacingOccurrences(of: "2026-12-26T12:58:07.503Z", with: now)
            .replacingOccurrences(of: "1798376287", with: String(marker.expires))
        return .init(status: 200, body: envelope(result))
    }
}

@MainActor private func opened(_ server: RestoreServer, _ root: URL) async throws -> SelfHostedInbox {
    let origin = try SelfHostedOrigin("https://trash.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await server.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    model.restoreRoot = root
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready)
    await model.loadRestore()
    return model
}

@Test @MainActor func trashRestoreGatesAndReceipt() async throws {
    for mode in ["success", "lost", "wrong", "409", "schema45", "foreign", "stale", "cycle", "revoked", "storage"] {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = RestoreServer(mode)
        let model = try await opened(server, root)
        if mode == "cycle" { await model.loadRestore(more: true) }
        if ["schema45", "foreign", "cycle"].contains(mode) {
            #expect(model.restoreState == .unavailable && model.restoreRows.isEmpty)
            #expect(await server.posts == 0)
            continue
        }
        let row = try #require(model.restoreRows.first)
        await model.reviewRestore(row)
        #expect(await server.details == 0)
        model.setMailboxEditsEnabled(true)
        await model.loadRestore()
        await model.reviewRestore(row)
        if mode == "stale" {
            #expect(model.restoreReview == nil && model.restoreState == .unavailable)
            #expect(await server.posts == 0)
            continue
        }
        let token = try #require(model.restoreReview?.token)
        if mode == "revoked" { model.setMailboxEditsEnabled(false) }
        if mode == "storage" { model.restoreRoot = root.appending(path: "file"); try Data().write(to: model.restoreRoot!) }
        await model.confirmRestore(token)
        await model.confirmRestore(token)
        if mode == "revoked" || mode == "storage" {
            #expect(await server.posts == 0)
            continue
        }
        #expect(await server.posts == 1)
        #expect(await server.lookups == 0)
        if mode == "success" { #expect(model.restoreState == .confirmed); continue }
        if mode == "409" { #expect(model.restoreState == .changed); continue }
        #expect(model.restoreState == .unknown)
        let ledger = try RestoreLedger(origin: model.origin.url, owner: "owner", root: root)
        let saved = try #require(try ledger.load())
        let stored = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        #expect(!stored.contains(row.subject) && !stored.contains(row.revision) && !stored.contains(row.email))
        #expect(throws: (any Error).self) { try ledger.reserve(saved) }
        let other = try RestoreLedger(origin: model.origin.url, owner: "other", root: root)
        #expect(try other.load() == nil)
        await model.signOut()
        let resumed = try await opened(server, root)
        #expect(resumed.restoreState == .unknown && resumed.restoreRows.isEmpty)
        for status in ["404", "503", "409", "wrong"] {
            await server.change(status)
            await resumed.checkRestoreReceipt()
            #expect(resumed.restoreState == .unknown)
        }
        await server.change("410")
        await resumed.checkRestoreReceipt()
        #expect(resumed.restoreState == .expired)
        #expect(try ledger.load() == saved)
        await server.change("again")
        await resumed.loadRestore()
        await resumed.checkRestoreReceipt()
        #expect(resumed.restoreState == .confirmed && resumed.restoreRows.isEmpty)
        #expect(try ledger.load() == nil)
        await resumed.loadRestore()
        #expect(resumed.restoreRows.first?.revision != row.revision)
        #expect(await server.posts == 1)
    }
}

@Test @MainActor func trashRestoreRejectsStaleConfirmation() async throws {
    for mode in ["foreign", "stale", "schema45", "cancel"] {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = RestoreServer("ok")
        let model = try await opened(server, root)
        model.setMailboxEditsEnabled(true)
        await model.loadRestore()
        let row = try #require(model.restoreRows.first)
        await model.reviewRestore(row)
        let token = try #require(model.restoreReview?.token)
        await server.change(mode)
        if mode == "cancel" {
            model.cancelRestoreReview()
            await model.reviewRestore(row)
            #expect(model.restoreReview?.token != token)
        }
        await model.confirmRestore(token)
        #expect(await server.posts == 0)
        if mode != "cancel" { #expect(model.restoreState == .unavailable) }
    }
}

@Test @MainActor func trashRestoreLateResponsesAndDoubleTap() async throws {
    for mode in ["hold", "late401", "holdPost"] {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = RestoreServer("ok")
        let model = try await opened(server, root)
        model.setMailboxEditsEnabled(true)
        await model.loadRestore()
        let row = try #require(model.restoreRows.first)
        await model.reviewRestore(row)
        let token = try #require(model.restoreReview?.token)
        await server.change(mode)
        let task = Task { await model.confirmRestore(token) }
        for _ in 0..<2000 {
            if await server.held { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(await server.held)
        await model.confirmRestore(token)
        model.clearTrash()
        task.cancel()
        await server.release()
        await task.value
        #expect(model.restoreReview == nil && model.restoreState == .idle)
        #expect(await server.posts == (mode == "holdPost" ? 1 : 0))
        if mode == "late401" { #expect(model.status != .ready) }
        if mode == "holdPost" {
            await model.loadRestore()
            #expect(model.restoreState == .unknown)
        }
    }
}
#endif
