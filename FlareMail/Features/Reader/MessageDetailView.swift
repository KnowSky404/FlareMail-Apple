import FlareMailCore
import SwiftUI

struct MessageDetailView: View {
    let message: Message

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DemoNotice()

                Text(verbatim: message.subject)
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("From")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(verbatim: message.senderName)
                            .font(.headline)
                        Text(verbatim: message.senderAddress)
                            .font(.subheadline)
                    }
                    .accessibilityElement(children: .combine)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("To")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(verbatim: message.recipientAddress)
                            .font(.subheadline)
                    }
                    .accessibilityElement(children: .combine)

                    Text(message.receivedAt, format: .dateTime.year().month(.wide).day().hour().minute())
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Divider()

                Text(verbatim: message.body)
                    .font(.body)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Message")
        .navigationBarTitleDisplayMode(.inline)
    }
}
