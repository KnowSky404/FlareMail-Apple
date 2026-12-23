#if FLAREMAIL_SELF_HOSTED_UI_TEST && FLAREMAIL_LOOPBACK_DRAFT_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
import Foundation

public actor DraftSavePractice {
    public enum Result: Sendable { case saved, conflict, uncertain }
    private let session: PREPasswordSession

    public init() throws {
        guard let origin = URL(string: "https://127.0.0.1:44443") else { throw URLError(.badURL) }
        let fixture = PracticeDraftFixture()
        session = try PREPasswordSession(origin: origin) { try await fixture.respond($0) }
    }

    public func save(subject: String, body: String) async -> Result {
        do {
            if await !session.authenticated {
                try await session.signIn(username: "fixture", password: "in-memory-only")
            }
            _ = try await session.saveDraftExplicitly(subject: subject, body: body)
            return .saved
        } catch PREPasswordSession.DraftSaveFailure.conflict { return .conflict }
        catch { return .uncertain }
    }

    public func reload() async throws -> (subject: String, body: String) {
        let value = try await session.reloadDraftExplicitly()
        return (value.subject, value.body)
    }
    public func retire() async { try? await session.signOut() }
}

private actor PracticeDraftFixture {
    var signedIn = false
    var revision = 0
    var body = ""
    var subject = ""
    var offeredConflict = false

    func respond(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? ""
        if path == "/api/workspace/session" {
            if method == "POST" { signedIn = true }
            if method == "DELETE" { signedIn = false }
            return try response(200, ["ok": true, "data": ["authenticated": signedIn, "authMode": "local", "authConfigured": true]])
        }
        guard signedIn else { return try response(401, [:]) }
        if path == "/api/workspace/drafts/practice-draft", method == "GET", revision > 0 {
            return try record()
        }
        guard path == "/api/workspace/drafts", method == "POST",
              let bytes = request.httpBody,
              let payload = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let incomingSubject = payload["subject"] as? String,
              let incomingBody = payload["body"] as? String else { return try response(404, [:]) }
        if revision == 1 && !offeredConflict {
            offeredConflict = true
            revision += 1
            subject = "Newer synthetic subject"
            body = "Newer content from the disposable fixture"
        }
        if revision > 0, payload["expectedUpdatedAt"] as? String != timestamp {
            return try response(409, ["ok": false, "error": ["code": "DRAFT_CONFLICT"]])
        }
        revision += 1
        body = incomingBody
        subject = incomingSubject
        return try record()
    }

    private var timestamp: String { "2026-12-22T00:00:00.\(String(format: "%03d", revision))Z" }

    private func record() throws -> PREPasswordSession.Reply {
        try response(200, ["ok": true, "data": [
            "message": ["id": "practice-draft", "sentAt": timestamp, "body": body, "subject": subject],
            "bodyRevision": NSNull(), "attachments": [], "attachmentRevision": 0
        ]])
    }

    private func response(_ status: Int, _ value: [String: Any]) throws -> PREPasswordSession.Reply {
        .init(status: status, body: try JSONSerialization.data(withJSONObject: value))
    }
}
#endif
