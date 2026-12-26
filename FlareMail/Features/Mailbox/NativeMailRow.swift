#if FLAREMAIL_SELF_HOSTED || FLAREMAIL_SELF_HOSTED_UI_TEST
import FlareMailCore
import SwiftUI

/// A presentation-only projection of the already-authorized mailbox summary.
/// It never fetches bodies, changes flags or constructs new action targets.
@MainActor
struct NativeMailRow: View {
    let row: ReadOnlyClient.Summary
    let isSelected: Bool
    var isLoading = false
    var compact = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // Workspace storage serves both directions. Use the underlying folder for presentation.
    private var received: Bool { row.folder == .inbox }
    private var unread: Bool { received && !row.read }
    private var starred: Bool { row.starred == true }
    private var name: String { NativeMailDisplay.plain(row.fromName, limit: 160) }
    private var senderAddress: String { NativeMailDisplay.plain(row.fromEmail, limit: 254) }
    private var recipient: String { NativeMailDisplay.plain(row.toEmail, limit: 254) }
    private var subject: String {
        let value = NativeMailDisplay.plain(row.subject, limit: 300)
        return value.isEmpty ? String(localized: "No subject") : value
    }
    private var snippet: String { compact ? "" : NativeMailDisplay.plain(row.preview, limit: 360) }
    private var counterpart: String {
        if !received {
            return recipient.isEmpty ? String(localized: "Recipient unavailable") : recipient
        }
        if name.isEmpty {
            return senderAddress.isEmpty ? String(localized: "Sender unavailable") : senderAddress
        }
        return name
    }
    private var metadataColor: Color { isSelected ? FlareMailDesign.secondaryText : FlareMailDesign.mutedText }

    private var sentDate: Date? { MailSummaryTimestamp.parse(row.sentAt) }
    private var dateLabel: String? {
        guard let date = sentDate else { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(.dateTime.hour().minute()) }
        if calendar.component(.year, from: date) == calendar.component(.year, from: .now) {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.year().month(.abbreviated).day())
    }

    var body: some View {
        HStack(alignment: .top, spacing: FlareMailDesign.Spacing.md) {
            // Reserve the unread indicator column so all subjects align.
            Image(systemName: "circle.fill")
                .font(.caption2)
                .foregroundStyle(FlareMailDesign.action)
                .opacity(unread ? 1 : 0)
                .padding(.top, FlareMailDesign.Spacing.sm)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                        counterpartLabel
                        metadata
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: FlareMailDesign.Spacing.sm) {
                        counterpartLabel
                        Spacer(minLength: FlareMailDesign.Spacing.sm)
                        metadata
                    }
                }
                Text(verbatim: subject)
                    .font(unread ? .subheadline.weight(.semibold) : .subheadline)
                    .foregroundStyle(FlareMailDesign.primaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                let labels = row.messageLabels
                if let first = labels.first {
                    HStack(spacing: FlareMailDesign.Spacing.xs) {
                        Image(systemName: "tag")
                        Text(verbatim: first.name).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        if labels.count > 1 {
                            Text(verbatim: "+\(labels.count - 1)").fixedSize()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(FlareMailDesign.secondaryText)
                }
                #endif
                if !snippet.isEmpty {
                    Text(verbatim: snippet)
                        .font(.subheadline)
                        .foregroundStyle(metadataColor)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: FlareMailDesign.Spacing.minimumHitTarget, alignment: .leading)
        .padding(.vertical, compact && !dynamicTypeSize.isAccessibilitySize
                 ? FlareMailDesign.Spacing.xs : FlareMailDesign.Spacing.sm)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: subject))
        .accessibilityValue(Text(verbatim: accessibilitySummary))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var counterpartLabel: some View {
        if received {
            Text(verbatim: counterpart)
                .font(.body.weight(unread ? .semibold : .medium))
                .foregroundStyle(FlareMailDesign.primaryText)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        } else {
            Text("To: \(counterpart)")
                .font(.body.weight(.medium))
                .foregroundStyle(FlareMailDesign.primaryText)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        }
    }

    private var metadata: some View {
        HStack(spacing: FlareMailDesign.Spacing.sm) {
            if let dateLabel {
                Text(verbatim: dateLabel)
                    .font(FlareMailDesign.Typography.metadata)
                    .foregroundStyle(metadataColor)
                    .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(FlareMailDesign.action)
                    .accessibilityHidden(true)
            }
            if starred {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(FlareMailDesign.star)
                    .accessibilityHidden(true)
            }
        }
    }

    private var accessibilitySummary: String {
        var parts = [received ? counterpart : String(localized: "To: \(counterpart)")]
        if received, !senderAddress.isEmpty, senderAddress != counterpart { parts.append(senderAddress) }
        if let dateLabel { parts.append(dateLabel) }
        if received { parts.append(unread ? String(localized: "Unread") : String(localized: "Read")) }
        if starred { parts.append(String(localized: "Starred")) }
        if isSelected { parts.append(String(localized: "Selected")) }
        if isLoading { parts.append(String(localized: "Loading message…")) }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        let names = row.messageLabels.map(\.name)
        if !names.isEmpty {
            parts.append(String(localized: "Labels"))
            parts.append(contentsOf: names)
        }
        #endif
        if !snippet.isEmpty { parts.append(snippet) }
        return parts.joined(separator: ", ")
    }

}

enum NativeMailDisplay {
    /// Plain bounded presentation of untrusted display strings. No links or
    /// rich text are created. Raw identifiers/addresses remain in the model.
    static func plain(_ raw: String, limit: Int) -> String {
        String(String.UnicodeScalarView(raw.unicodeScalars.prefix(limit).map { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return " "
            default: return scalar
            }
        })).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
