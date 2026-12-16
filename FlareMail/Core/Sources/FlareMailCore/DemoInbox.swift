import Foundation

extension Inbox {
    public static let demo = Inbox(messages: [
        Message(
            id: "library-hold",
            senderName: "Juniper Library",
            senderAddress: "desk@juniper.example",
            recipientAddress: "reader@demo.example",
            subject: "Your library hold is ready",
            body: """
            Your copy of The Field Guide to Clouds is ready at the front desk.

            We’ll keep it on the hold shelf through Sunday. Bring your library card when you stop by.
            """,
            receivedAt: Date(timeIntervalSince1970: 1_767_261_600)
        ),
        Message(
            id: "garden-notes",
            senderName: "Maya Chen",
            senderAddress: "maya@copperleaf.example",
            recipientAddress: "reader@demo.example",
            subject: "Notes from the community garden",
            body: """
            We moved the seed trays into the greenhouse this morning. The labels on the left mark the herbs, and the trays on the right are for tomatoes.

            I’ll bring a few extra pots to our next workday.
            """,
            receivedAt: Date(timeIntervalSince1970: 1_767_360_600)
        ),
        Message(
            id: "studio-hours",
            senderName: "Northbank Studio",
            senderAddress: "hello@northbank.example",
            recipientAddress: "reader@demo.example",
            subject: "January studio hours",
            body: """
            The studio will open at 10 in the morning on Saturdays this month. The last hour is reserved for cleaning brushes and putting shared materials away.

            Paper and basic tools are available at the front counter.
            """,
            receivedAt: Date(timeIntervalSince1970: 1_767_177_000)
        )
    ])
}
