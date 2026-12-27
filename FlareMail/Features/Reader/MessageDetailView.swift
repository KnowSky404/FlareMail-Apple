#if !FLAREMAIL_SELF_HOSTED && !FLAREMAIL_SELF_HOSTED_UI_TEST && !FLAREMAIL_INTERNAL_FIXTURE
import FlareMailCore
import SwiftUI

struct MessageDetailView: View {
    let message: Message
    let related: [DemoSearchHit]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.lg) {
                DemoNotice()

                Text(verbatim: message.subject)
                    .font(FlareMailDesign.Typography.readerSubject)
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.sm) {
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
                if !related.isEmpty {
                    Divider()
                    DisclosureGroup(offlineLabel("Related sample messages")) {
                        ForEach(related) { hit in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: hit.message.subject)
                                    .font(.headline)
                                    .accessibilityAddTraits(.isHeader)
                                Text(verbatim: hit.folder == .sent
                                     ? hit.message.recipientAddress : hit.message.senderAddress)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Text(hit.message.receivedAt, format: .dateTime.year().month(.abbreviated).day().hour().minute())
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Text(verbatim: hit.message.body)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(FlareMailDesign.Spacing.lg)
        }
        .background(FlareMailDesign.surface)
        .navigationTitle("Message")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
