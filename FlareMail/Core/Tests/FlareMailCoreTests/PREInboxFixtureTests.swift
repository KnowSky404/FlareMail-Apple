import Testing
import FlareMailCore

@Test @MainActor func fixtureNormalPasswordOpensReadOnlyInboxAndClearsItOnLogout() async throws {
    let flow = PREInboxFixture()
    await flow.login(username: "fixture", password: "wrong")
    #expect(flow.status == .denied)
    #expect(flow.reader == nil)
    await flow.login(username: "fixture", password: "synthetic-only")
    #expect(flow.status == .inbox)
    let reader = try #require(flow.reader)
    #expect(reader.page?.messages.first?.subject == "Your library hold is ready")
    await reader.open(row: 0)
    #expect(reader.body == "The book is at the front desk through Sunday.")
    await flow.logout()
    #expect(flow.status == .signedOut)
    #expect(flow.reader == nil)
    #expect(reader.body == nil)
    #expect(reader.page == nil)
    await reader.open(row: 0)
    #expect(reader.body == nil)
    #expect(PREInboxFixture().reader == nil)
}
