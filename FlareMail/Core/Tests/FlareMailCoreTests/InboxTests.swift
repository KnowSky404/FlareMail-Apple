import Foundation
import Testing
import FlareMailCore

@Test func inboxSortsNewestFirstAndKeepsInputOrderForTies() {
    let inbox = Inbox(messages: [
        message(id: "oldest", timestamp: 10),
        message(id: "first-newest", timestamp: 30),
        message(id: "middle", timestamp: 20),
        message(id: "second-newest", timestamp: 30)
    ])

    #expect(inbox.messages.map(\.id) == ["first-newest", "second-newest", "middle", "oldest"])
}

@Test func emptyInboxHasNoMessages() {
    #expect(Inbox(messages: []).messages.isEmpty)
}

@Test func previewNormalizesWhitespaceAndPreservesTheBody() {
    let body = "  First line\n\nSecond\tline.  "
    let message = message(body: body)

    #expect(message.preview == "First line Second line.")
    #expect(message.body == body)
}

@Test func whitespaceOnlyMessageHasAnEmptyPreview() {
    #expect(message(body: " \n\t").preview.isEmpty)
}

@Test func demoHasUniqueMessageIDsAndSyntheticAddresses() {
    let messages = Inbox.demo.messages

    #expect(!messages.isEmpty)
    #expect(Set(messages.map(\.id)).count == messages.count)
    for message in messages {
        #expect(message.senderAddress.hasSuffix(".example"))
        #expect(message.recipientAddress.hasSuffix(".example"))
        #expect(!message.subject.isEmpty)
        #expect(!message.preview.isEmpty)
    }
}

private func message(id: String = "sample", timestamp: TimeInterval = 0, body: String = "") -> Message {
    Message(
        id: id,
        senderName: "Demo Sender",
        senderAddress: "sender@demo.example",
        recipientAddress: "reader@demo.example",
        subject: "Sample subject",
        body: body,
        receivedAt: Date(timeIntervalSince1970: timestamp)
    )
}
