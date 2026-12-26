#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation
import Testing
@testable import FlareMailCore

private actor LabelCreationServer {
    private let mode: String
    private var signedIn = false
    private var labels = [["id": "existing", "name": "Travel"]]
    private(set) var writes = 0
    private(set) var reads = 0
    private var gate: CheckedContinuation<Void, Never>?
    var waiting: Bool { gate != nil }
    func resume() { gate?.resume(); gate = nil }

    init(_ mode: String) {
        self.mode = mode
        if mode == "limit" { labels = (1...100).map { ["id": "id-\($0)", "name": "Label \($0)"] } }
    }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "label.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        if url.path != "/api/workspace/labels" {
            #expect(request.httpMethod == "GET")
            let value = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: value.status, body: value.data)
        }
        #expect(signedIn && url.query == nil)
        if request.httpMethod == "GET" {
            reads += 1
            if mode == "preflight" && reads == 2 { labels[0]["name"] = "Changed" }
            if mode == "pause" && reads == 2 { await withCheckedContinuation { gate = $0 } }
            if mode == "expiredRead" && reads == 3 { return .init(status: 401, body: Data()) }
            return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["labels": labels]]))
        }
        writes += 1
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Origin") == "https://label.synthetic.example")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(request.httpBody)
        #expect(try JSONDecoder().decode([String: String].self, from: body) == ["name": "Café 工作"])
        if mode == "hold" || mode == "expiredLate" { await withCheckedContinuation { gate = $0 } }
        if mode == "expired" || mode == "expiredLate" { return .init(status: 401, body: Data()) }
        if mode == "full" {
            return .init(status: 409, body: Data(#"{"ok":false,"error":{"code":"MAIL_LABEL_LIMIT"}}"#.utf8))
        }
        if mode == "invalid" {
            return .init(status: 400, body: Data(#"{"ok":false,"error":{"code":"INVALID_LABEL_NAME"}}"#.utf8))
        }
        if mode == "conflict" {
            return .init(status: 409, body: Data(#"{"ok":false,"error":{"code":"MAIL_LABEL_EXISTS"}}"#.utf8))
        }
        let created = ["id": "0dc3dd4e-42e0-4dce-89ad-58a0c371739f", "name": "Café 工作"]
        if mode != "missing" { labels.append(created) }
        if mode == "lost" { throw URLError(.timedOut) }
        if mode == "damaged" { return .init(status: 201, body: Data()) }
        if mode == "otherChange" { labels[0]["name"] = "Other" }
        var result = created
        if mode == "wrongName" { result["name"] = "Other" }
        if mode == "wrongID" { result["id"] = "existing" }
        let data = try JSONSerialization.data(withJSONObject: ["ok": true, "data": ["label": result]])
        return .init(status: mode == "wrongStatus" ? 200 : 201, body: data)
    }
}

@MainActor private func creationSession(_ mode: String = "") async throws -> (SelfHostedInbox, LabelCreationServer) {
    let origin = try SelfHostedOrigin("https://label.synthetic.example")
    let server = LabelCreationServer(mode)
    let session = try PREPasswordSession(origin: origin.url) { try await server.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready)
    await model.browseCollection(.labels)
    return (model, server)
}

@Test @MainActor func labelCreationRequiresReviewedNormalizedNameAndCurrentGrant() async throws {
    let (model, server) = try await creationSession()
    #expect(model.reviewNewLabel("Café 工作") == nil)
    model.setMailboxEditsEnabled(true)
    for name in ["", " TRAVEL ", "  ", "a\u{202E}b", "a\nb", "a\u{0000}b",
                 String(repeating: "a", count: 49), String(repeating: "中", count: 33)] {
        #expect(model.reviewNewLabel(name) == nil)
    }
    #expect(model.reviewNewLabel(String(repeating: "中", count: 32)) != nil)
    let review = try #require(model.reviewNewLabel("  Cafe\u{301}    工作 "))
    #expect(review.name.utf8.elementsEqual("Café 工作".utf8))
    model.cancelNewLabel()
    await model.createLabel(review)
    let stale = try #require(model.reviewNewLabel("Café 工作"))
    model.setMailboxEditsEnabled(false)
    model.setMailboxEditsEnabled(true)
    await model.createLabel(stale)
    #expect(await server.writes == 0)
    let valid = try #require(model.reviewNewLabel("Café 工作"))
    await model.createLabel(valid)
    await model.createLabel(valid)
    #expect(model.labelCreation == .confirmed)
    #expect(model.collection.labels.map(\.name) == ["Travel", "Café 工作"])
    #expect(await server.writes == 1)
    #expect(await server.reads == 3)
    let (full, _) = try await creationSession("limit")
    full.setMailboxEditsEnabled(true)
    #expect(full.reviewNewLabel("Café 工作") == nil)
}

@Test @MainActor func labelCreationStopsOnStaleCatalogOrKnownRejection() async throws {
    for mode in ["preflight", "full", "invalid"] {
        let (model, server) = try await creationSession(mode)
        model.setMailboxEditsEnabled(true)
        let review = try #require(model.reviewNewLabel("Café 工作"))
        await model.createLabel(review)
        #expect(model.labelCreation == .rejected)
        #expect(model.reviewNewLabel("Another") == nil)
        await model.refreshCollection()
        #expect(model.reviewNewLabel("Another") != nil)
        #expect(await server.writes == (mode == "preflight" ? 0 : 1))
    }
}

@Test @MainActor func labelCreationDoesNotReplayAmbiguousResults() async throws {
    for mode in ["conflict", "lost", "missing", "damaged", "wrongID", "wrongName", "wrongStatus", "otherChange"] {
        let (model, server) = try await creationSession(mode)
        model.setMailboxEditsEnabled(true)
        let review = try #require(model.reviewNewLabel("Café 工作"))
        await model.createLabel(review)
        #expect(model.labelCreation == .uncertain)
        model.clearCollection()
        await model.browseCollection(.labels)
        #expect(model.reviewNewLabel("CAFÉ 工作") == nil)
        await model.createLabel(review)
        #expect(await server.writes == 1)
    }
}

@Test @MainActor func labelCreationSerializesAndRetiresLateResponses() async throws {
    for mode in ["expired", "expiredRead", "pause", "hold", "expiredLate"] {
        let (model, server) = try await creationSession(mode)
        model.setMailboxEditsEnabled(true)
        let review = try #require(model.reviewNewLabel("Café 工作"))
        let operation = Task { await model.createLabel(review) }
        if ["pause", "hold", "expiredLate"].contains(mode) {
            for _ in 0..<1000 {
                if await server.waiting { break }
                await Task.yield()
            }
            try #require(await server.waiting)
            await model.createLabel(review)
            #expect(model.reviewNewLabel("Another") == nil)
            operation.cancel()
            model.clearCollection()
            await server.resume()
        }
        await operation.value
        #expect(await server.writes == (mode == "pause" ? 0 : 1))
        if mode.hasPrefix("expired") {
            #expect(model.reader == nil && !model.mailboxEditsEnabled)
        }
        #expect(model.collection.labels.isEmpty)
    }
}
#endif
