import Testing
import FlareMailCore

@MainActor @Test
func bundledDemoReadsBothFoldersAndReopensWithCleanState() async throws {
    let demo = try OfflineReadPresentation.bundledDemo()
    await demo.load(.inbox)
    #expect(demo.page?.messages.first?.source == .inbound)
    await demo.open(row: 0)
    #expect(demo.body == "The book is at the front desk through Sunday.")

    await demo.load(.sent)
    #expect(demo.body == nil)
    #expect(demo.selection == nil)
    #expect(demo.page?.messages.first?.source == .workspace)
    await demo.open(row: 0)
    #expect(demo.body == "Thanks. I’ll stop by before Sunday.")

    await demo.signOut()
    #expect(demo.page == nil && demo.selection == nil && demo.body == nil)
    guard case .signedOut = demo.state else { Issue.record("Expected sign-out"); return }
    let newDemo = try OfflineReadPresentation.bundledDemo()
    #expect(newDemo.page == nil && newDemo.body == nil)
    await newDemo.load(.inbox)
    #expect(newDemo.page?.messages.count == 1)
}
