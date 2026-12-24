#if FLAREMAIL_SELF_HOSTED || FLAREMAIL_SELF_HOSTED_UI_TEST
import FlareMailCore
import SwiftUI

/// A read-only projection of the scope-validated summary and accepted detail.
/// The owning workspace decides when a body is current; the reader never
/// starts a request or grants a capability.
struct NativeMailReader: View {
    enum Phase {
        case loading
        case ready(body: String, envelope: String?, attachments: [ReadOnlyClient.InboundAttachment], omitted: Bool,
                   recipients: InboundRecipientMetadata)
        case unavailable

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    let summary: ReadOnlyClient.Summary
    let origin: String
    let phase: Phase
    let replyUnavailable: Bool
    let close: (() -> Void)?

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var subject: String {
        let value = NativeMailDisplay.plain(summary.subject, limit: 300)
        return value.isEmpty ? String(localized: "No subject") : value
    }
    private var sender: String {
        let name = NativeMailDisplay.plain(summary.fromName, limit: 160)
        let address = NativeMailDisplay.plain(summary.fromEmail, limit: 254)
        if name.isEmpty {
            return address.isEmpty ? String(localized: "Sender unavailable") : address
        }
        return address.isEmpty ? name : "\(name) <\(address)>"
    }
    private var recipient: String {
        let address = NativeMailDisplay.plain(summary.toEmail, limit: 254)
        return address.isEmpty ? String(localized: "Recipient unavailable") : address
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xl) {
                header
                Divider()
                switch phase {
                case .loading:
                    ProgressView("Loading message…")
                        .accessibilityIdentifier("mail-reader-loading")
                        .frame(maxWidth: .infinity, minHeight: 100)
                case .ready(let body, let envelope, let attachments, let omitted, _):
                    if let envelope, !envelope.isEmpty {
                        metadata("Delivered to", value: InboundRecipientMetadata.reviewedAddress(envelope)
                                 ?? String(localized: "Recipient unavailable"), identifier: "envelope-recipient")
                    }
                    Text(verbatim: body)
                        .font(FlareMailDesign.Typography.body)
                        .foregroundStyle(FlareMailDesign.primaryText)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("mail-reader-body")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !attachments.isEmpty || omitted {
                        Divider()
                        attachmentSection(attachments, omitted: omitted)
                    }
                case .unavailable:
                    ContentUnavailableView("Could not load mail or open this message.",
                                           systemImage: "envelope")
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, horizontalSizeClass == .regular
                     ? FlareMailDesign.Spacing.xl : FlareMailDesign.Spacing.lg)
            .padding(.vertical, FlareMailDesign.Spacing.xl)
            .frame(maxWidth: .infinity)
        }
        .background(FlareMailDesign.surface)
        .accessibilityIdentifier("mail-reader")
        .safeAreaInset(edge: .top, spacing: 0) {
            if let close {
                HStack(alignment: .center, spacing: FlareMailDesign.Spacing.md) {
                    originLabel
                    Spacer(minLength: FlareMailDesign.Spacing.sm)
                    NativeReaderCloseButton(action: close)
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, FlareMailDesign.Spacing.xl)
                .padding(.vertical, FlareMailDesign.Spacing.xs)
                .frame(maxWidth: .infinity)
                .background(FlareMailDesign.surface)
            }
        }
        #if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        .safeAreaInset(edge: .top, spacing: 0) {
            if replyUnavailable {
                Label {
                    Text("Could not verify this reply’s sender, recipient and thread.")
                        .foregroundStyle(FlareMailDesign.primaryText)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(FlareMailDesign.warning)
                }
                .font(.footnote)
                .padding(FlareMailDesign.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(FlareMailDesign.subtleSurface)
                .accessibilityIdentifier("reader-reply-unavailable")
            }
        }
        #endif
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.md) {
            if close == nil { originLabel }
            Text(verbatim: subject)
                .font(FlareMailDesign.Typography.readerSubject)
                .foregroundStyle(FlareMailDesign.primaryText)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("mail-reader-subject")
                .textSelection(.enabled)
            if let date = MailSummaryTimestamp.parse(summary.sentAt) {
                Text(date, format: .dateTime.year().month(.abbreviated).day().hour().minute())
                    .font(FlareMailDesign.Typography.metadata)
                    .foregroundStyle(FlareMailDesign.secondaryText)
            }
            metadata("From", value: sender, identifier: "mail-reader-sender")
            if case .ready(_, _, _, _, let recipients) = phase {
                if let to = recipients.to {
                    metadata("To", value: to.isEmpty ? String(localized: "Recipient unavailable") : to.map(\.displayLabel).joined(separator: "\n"),
                             identifier: "mail-reader-recipient")
                } else {
                    metadata("Recipient summary", value: recipient, identifier: "mail-reader-recipient")
                }
                if let cc = recipients.cc, !cc.isEmpty {
                    metadata("Cc", value: cc.map(\.displayLabel).joined(separator: "\n"), identifier: "mail-reader-cc")
                }
                if recipients.hasOmitted {
                    Text("Some recipient details were omitted.")
                        .font(.footnote)
                        .foregroundStyle(FlareMailDesign.secondaryText)
                }
            } else {
                metadata("Recipient summary", value: recipient, identifier: "mail-reader-recipient")
            }
        }
    }

    private var originLabel: some View {
        Text(verbatim: origin)
            .font(FlareMailDesign.Typography.metadata)
            .foregroundStyle(FlareMailDesign.secondaryText)
            .accessibilityIdentifier("reader-origin")
            .textSelection(.enabled)
    }

    private func metadata(_ title: LocalizedStringKey, value: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
            Text(title)
                .font(FlareMailDesign.Typography.metadata.weight(.medium))
                .foregroundStyle(FlareMailDesign.secondaryText)
            Text(verbatim: value)
                .font(.subheadline)
                .foregroundStyle(FlareMailDesign.primaryText)
                .textSelection(.enabled)
                .accessibilityIdentifier(identifier)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func attachmentSection(_ attachments: [ReadOnlyClient.InboundAttachment], omitted: Bool) -> some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.md) {
            Text("Attachment information")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(attachments.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: FlareMailDesign.Spacing.md) {
                    Image(systemName: "doc")
                        .foregroundStyle(FlareMailDesign.secondaryText)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                        Text(verbatim: item.filename)
                            .foregroundStyle(FlareMailDesign.primaryText)
                        Text(verbatim: ByteCountFormatter.string(fromByteCount: item.byteCount, countStyle: .file))
                            .font(.footnote)
                            .foregroundStyle(FlareMailDesign.secondaryText)
                    }
                }
            }
            Text("Downloading attachments is not available.")
                .font(.footnote)
                .foregroundStyle(FlareMailDesign.secondaryText)
            if omitted {
                Text("Some attachment details were omitted.")
                    .font(.footnote)
                    .foregroundStyle(FlareMailDesign.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
/// An explicit close in the contextual detail header. Unlike a toolbar
/// item, its measured hit target cannot be compressed by system chrome.
struct NativeReaderCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(FlareMailDesign.action)
                .frame(width: FlareMailDesign.Spacing.minimumHitTarget,
                       height: FlareMailDesign.Spacing.minimumHitTarget)
                .background(FlareMailDesign.subtleSurface, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close message")
        .accessibilityIdentifier("close-split-reader")
    }
}
#endif
