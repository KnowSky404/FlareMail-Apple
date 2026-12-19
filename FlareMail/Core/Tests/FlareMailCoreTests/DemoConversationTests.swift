import Foundation
import Testing
@testable import FlareMailCore

@Test func bundledLibraryConversationLinksInboxAndSentWithoutSearchingOtherIdentities() throws {
    let inbox = try #require(DemoFolder.sampleMessages(in: .inbox).first { $0.id == "library-hold" })
    let related = DemoConversation.related(to: inbox, in: .inbox, identity: .domain("demo.example"))
    #expect(related.map(\.folder) == [.sent])
    #expect(related.map(\.message.id) == ["sent-library-thanks"])
    let sent = try #require(related.first?.message)
    #expect(DemoConversation.related(to: sent, in: .sent, identity: .all).map(\.message.id) == [inbox.id])
    #expect(DemoConversation.related(to: inbox, in: .inbox, identity: .domain("studio.example")).isEmpty)
    #expect(DemoConversation.related(to: inbox, in: .archive, identity: .all).isEmpty)
}

@Test func fixtureConversationRequiresExplicitThreadAndExactAddressAndSortsByTime() {
    func message(_ id: String, _ timestamp: Double, address: String = "reader@demo.example",
                 thread: String? = "example-thread") -> Message {
        Message(id: id, senderName: "Fixture", senderAddress: "writer@demo.example",
                recipientAddress: address, subject: "Shared subject", body: "Synthetic",
                receivedAt: Date(timeIntervalSince1970: timestamp), threadID: thread)
    }
    let anchor = message("anchor", 5)
    let candidates: [DemoSearchHit] = [
        .init(folder: .inbox, message: message("newest", 10)),
        .init(folder: .inbox, message: message("not-same-address", 1, address: "other@demo.example")),
        .init(folder: .inbox, message: message("subject-only", 0, thread: nil)),
        .init(folder: .inbox, message: anchor),
        .init(folder: .archive, message: message("older", 2))
    ]
    let related = DemoConversation.related(to: anchor, in: .inbox, identity: .domain("demo.example"),
                                           candidates: candidates)
    #expect(related.map(\.message.id) == ["older", "newest"])
    #expect(DemoConversation.related(to: message("not-a-fixture", 0), in: .inbox, identity: .all,
                                    candidates: candidates).isEmpty)
}
