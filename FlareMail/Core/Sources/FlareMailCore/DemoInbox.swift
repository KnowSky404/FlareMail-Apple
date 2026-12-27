#if (os(macOS) && SWIFT_PACKAGE) || (!FLAREMAIL_SELF_HOSTED && !FLAREMAIL_SELF_HOSTED_UI_TEST && !FLAREMAIL_INTERNAL_FIXTURE)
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
            receivedAt: Date(timeIntervalSince1970: 1_767_261_600),
            threadID: "sample-library-hold"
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
            receivedAt: Date(timeIntervalSince1970: 1_767_360_600),
            isRead: false
        ),
        Message(
            id: "studio-hours",
            senderName: "Northbank Studio",
            senderAddress: "hello@northbank.example",
            recipientAddress: "reader@studio.example",
            subject: "January studio hours",
            body: """
            The studio will open at 10 in the morning on Saturdays this month. The last hour is reserved for cleaning brushes and putting shared materials away.

            Paper and basic tools are available at the front counter.
            """,
            receivedAt: Date(timeIntervalSince1970: 1_767_177_000)
        )
    ])
    static let sentDemo = Inbox(messages: [
        Message(
            id: "sent-library-thanks", senderName: "Demo Reader",
            senderAddress: "reader@demo.example", recipientAddress: "desk@juniper.example",
            subject: "Thanks for holding the book",
            body: "Thanks for setting the book aside. I will stop by before Sunday.",
            receivedAt: Date(timeIntervalSince1970: 1_767_446_400),
            threadID: "sample-library-hold"
        )
    ])
}
#endif
