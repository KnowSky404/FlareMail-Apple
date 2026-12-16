import FlareMailCore
import SwiftUI

struct InboxView: View {
    let inbox: Inbox

    var body: some View {
        NavigationStack {
            List {
                DemoNotice()
                    .listRowSeparator(.hidden, edges: .top)

                if inbox.messages.isEmpty {
                    ContentUnavailableView("No sample messages", systemImage: "tray")
                        .listRowSeparator(.hidden)
                } else {
                    ForEach(inbox.messages) { message in
                        NavigationLink {
                            MessageDetailView(message: message)
                        } label: {
                            MessageRow(message: message)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Inbox")
        }
    }
}

private struct MessageRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let message: Message

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let senderLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

            senderLayout {
                Text(verbatim: message.senderName)
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(message.receivedAt, format: .dateTime.month(.abbreviated).day())
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
            }

            Text(verbatim: message.subject)
                .font(.subheadline.weight(.semibold))
            Text(verbatim: message.preview)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}
