@testable import FlareMailCore
import Foundation
import Testing

private func response(_ state: String, status: Int = 200) -> PREPasswordSession.Reply {
    .init(status: status, body: Data(state.utf8))
}

private actor FixtureJar {
    private var signedIn = false
    func set(_ value: Bool) { signedIn = value }
    func snapshot() -> FixturePasswordReply {
        signedIn
            ? response(#"{"ok":true,"data":{"authenticated":true,"authMode":"local","authConfigured":true}}"#)
            : response(#"{"ok":true,"data":{"authenticated":false,"authMode":"local","authConfigured":true}}"#)
    }
}

private typealias FixturePasswordReply = PREPasswordSession.Reply

@Test func passwordFixtureAllowsOnlyFreshLocalSessionAndExplicitLogout() async throws {
    let jar = FixtureJar()
    let fixture = try PREPasswordSession(origin: URL(string: "https://isolated.example")!) { request in
        #expect(request.url?.absoluteString == "https://isolated.example/api/workspace/session")
        switch request.httpMethod {
        case "GET":
            #expect(request.httpBody == nil)
            return await jar.snapshot()
        case "POST":
            let body = try #require(request.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect(fields["username"] as? String == "fixture")
            #expect(fields["password"] as? String == "synthetic-only")
            #expect(fields["remember"] as? Bool == false)
            await jar.set(true)
            return response(#"{"ok":true,"data":{"authenticated":true}}"#)
        case "DELETE":
            #expect(request.httpBody == nil)
            return response(#"{"ok":true,"data":{"authenticated":false}}"#)
        default:
            Issue.record("Unexpected synthetic request")
            return response("", status: 500)
        }
    }

    try await fixture.signIn(username: "fixture", password: "synthetic-only")
    #expect(await fixture.authenticated)
    try await fixture.signOut()
    #expect(await !fixture.authenticated)
}

@Test func passwordFixtureNeverSubmitsCredentialsToAccessMode() async throws {
    let fixture = try PREPasswordSession(origin: URL(string: "https://isolated.example")!) { request in
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
        return response(#"{"ok":true,"data":{"authenticated":false,"authMode":"cloudflare-access","authConfigured":true}}"#)
    }
    await #expect(throws: PREPasswordSession.Failure.unsupported) {
        try await fixture.signIn(username: "fixture", password: "synthetic-only")
    }
    #expect(await !fixture.authenticated)
}

@Test func passwordFixtureCannotRestoreALateSignInAfterLogout() async throws {
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let fixture = try PREPasswordSession(origin: URL(string: "https://isolated.example")!) { request in
        switch request.httpMethod {
        case "GET":
            return response(#"{"ok":true,"data":{"authenticated":false,"authMode":"local","authConfigured":true}}"#)
        case "POST":
            started.continuation.yield()
            for await _ in release.stream { break }
            return response(#"{"ok":true,"data":{"authenticated":true}}"#)
        case "DELETE":
            return response(#"{"ok":true,"data":{"authenticated":false}}"#)
        default:
            Issue.record("Unexpected synthetic request")
            return response("", status: 500)
        }
    }
    let pending = Task { try await fixture.signIn(username: "fixture", password: "synthetic-only") }
    for await _ in started.stream { break }
    await #expect(throws: PREPasswordSession.Failure.revocationUnconfirmed) {
        try await fixture.signOut()
    }
    release.continuation.finish()
    await #expect(throws: PREPasswordSession.Failure.superseded) { try await pending.value }
    #expect(await !fixture.authenticated)
}

#if FLAREMAIL_PRE_SESSION && DEBUG
@Test func passwordTransportRejectsDifferentOrUnsafePREOriginsAtConstruction() throws {
    let clean = URL(string: "https://isolated.example")!
    let unsafe = URL(string: "https://isolated.example/skipped")!
    let differentPort = URL(string: "https://isolated.example:444")!
    #expect(throws: PREPasswordSession.Failure.invalidOrigin) {
        try PREPasswordSession.isolated(origin: differentPort, allowedOrigin: clean)
    }
    #expect(throws: PREPasswordSession.Failure.invalidOrigin) {
        try PREPasswordSession.isolated(origin: unsafe, allowedOrigin: unsafe)
    }
}
#endif

@Test func failedServerLogoutStillRetiresLocalSession() async throws {
    let jar = FixtureJar()
    let session = try PREPasswordSession(origin: URL(string: "https://isolated.example")!) { request in
        if request.httpMethod == "DELETE" { return response("", status: 503) }
        if request.httpMethod == "GET" { return await jar.snapshot() }
        await jar.set(true)
        return response(#"{"ok":true,"data":{"authenticated":true}}"#)
    }
    try await session.signIn(username: "fixture", password: "synthetic-only")
    await #expect(throws: PREPasswordSession.Failure.revocationUnconfirmed) { try await session.signOut() }
    #expect(await !session.authenticated)
    await #expect(throws: PREPasswordSession.Failure.unsupported) {
        try await session.signIn(username: "fixture", password: "synthetic-only")
    }
}

@Test func loginSuccessWithoutSameSessionReadbackDoesNotAuthorizeLocalState() async throws {
    let jar = FixtureJar()
    let session = try PREPasswordSession(origin: URL(string: "https://isolated.example")!) { request in
        if request.httpMethod == "GET" { return await jar.snapshot() }
        return response(#"{"ok":true,"data":{"authenticated":true}}"#)
    }
    await #expect(throws: PREPasswordSession.Failure.invalidResponse) {
        try await session.signIn(username: "fixture", password: "synthetic-only")
    }
    #expect(await !session.authenticated)
}
