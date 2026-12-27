#if FLAREMAIL_SELF_HOSTED || FLAREMAIL_SELF_HOSTED_UI_TEST
import FlareMailCore
import SwiftUI

/// A read-only projection of the scope-validated summary and accepted detail.
/// The workspace supplies a scope-bound formatting action only for an accepted body.
struct NativeMailReader: View {
    enum Phase {
        case loading
        case ready(body: String, envelope: String?, attachments: [ReadOnlyClient.InboundAttachment], omitted: Bool,
                   recipients: InboundRecipientMetadata, technical: InboundTechnicalDetails?)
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
    struct Formatting {
        struct Token: Hashable {
            let route, page, scope: UUID
        }
        let token: Token
        let load: @MainActor () async -> AttributedString?
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        let document: @MainActor () async -> InlineReading?
        let image: @MainActor (InlineReading, Int) async -> InlineRaster?
        #endif
    }
    struct Files {
        let model: SelfHostedInbox
        let page: UUID
        let current: @MainActor () -> Bool
    }

    let files: Files?
    let formatting: Formatting?
    let browseLabel: (String) -> Void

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
                case .ready(let body, let envelope, let attachments, let omitted, _, let technical):
                    if let envelope, !envelope.isEmpty {
                        metadata("Delivered to", value: InboundRecipientMetadata.reviewedAddress(envelope)
                                 ?? String(localized: "Recipient unavailable"), identifier: "envelope-recipient")
                    }
                    if let formatting {
                        FormattedMessageBody(plain: body, request: formatting)
                            .id(formatting.token)
                    } else {
                        PlainMessageBody(plain: body)
                    }
                    if !attachments.isEmpty || omitted {
                        Divider()
                        attachmentSection(attachments, omitted: omitted)
                    }
                    if let technical, summary.source == .inbound {
                        Divider()
                        DisclosureGroup("Technical details") {
                            technicalSection(technical)
                        }
                        .id(summary.id)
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
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            if phase.isReady, summary.source == .inbound, !summary.messageLabels.isEmpty {
                DisclosureGroup("Message labels") {
                    ForEach(summary.messageLabels) { label in
                        Button {
                            browseLabel(label.id)
                        } label: {
                            HStack {
                                Image(systemName: "tag").accessibilityHidden(true)
                                Text(verbatim: label.name)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer()
                                Image(systemName: "chevron.right").accessibilityHidden(true)
                            }
                            .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                            .contentShape(Rectangle())
                        }
                        .accessibilityHint("View messages with this label")
                    }
                }
                .id(summary.id)
            }
            #endif
            if case .ready(_, _, _, _, let recipients, _) = phase {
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

    private func technicalSection(_ details: InboundTechnicalDetails) -> some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.md) {
            if !details.reported.isEmpty {
                Text("Reported authentication results").font(.subheadline.weight(.medium))
                Text("These results come from message headers and can be forged. FlareMail did not verify them.")
                    .font(.footnote)
                    .foregroundStyle(FlareMailDesign.secondaryText)
                Text(verbatim: details.reported.map(\.label).joined(separator: "\n"))
                    .font(.system(.subheadline, design: .monospaced))
                    .accessibilityIdentifier("mail-reported-results")
            }
            if let date = details.date {
                metadata("Message date", value: date.formatted(date: .abbreviated, time: .standard),
                         identifier: "mail-technical-date")
            }
            if let size = details.rawSize {
                metadata("Original size in bytes", value: size.formatted(), identifier: "mail-technical-size")
            }
            if !details.replyTo.isEmpty {
                metadata("Reply-To header", value: details.replyTo.joined(separator: "\n"),
                         identifier: "mail-technical-reply")
            }
            if let id = details.messageID {
                metadata("Message ID", value: id, identifier: "mail-technical-id")
            }
            if let id = details.inReplyTo {
                metadata("In-Reply-To", value: id, identifier: "mail-technical-parent")
            }
            if details.omitted {
                Text("Some technical details were omitted.")
                    .font(.footnote)
                    .foregroundStyle(FlareMailDesign.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, FlareMailDesign.Spacing.sm)
    }

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    @State private var activeFile: Int?
    #endif

    private func attachmentSection(_ attachments: [ReadOnlyClient.InboundAttachment], omitted: Bool) -> some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.md) {
            Text("Attachment information")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(attachments.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .top, spacing: FlareMailDesign.Spacing.md) {
                    Image(systemName: "doc")
                        .foregroundStyle(FlareMailDesign.secondaryText)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
                        Text(verbatim: item.filename)
                            .foregroundStyle(FlareMailDesign.primaryText)
                        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                        if let type = item.mediaType {
                            Text(verbatim: type)
                                .font(.footnote)
                                .foregroundStyle(FlareMailDesign.secondaryText)
                                .accessibilityIdentifier("attachment-media-type")
                        }
                        if item.inline == true {
                            Text("Inline attachment").font(.footnote)
                                .foregroundStyle(FlareMailDesign.secondaryText)
                        }
                        #endif
                        Text(verbatim: ByteCountFormatter.string(fromByteCount: item.byteCount, countStyle: .file))
                            .font(.footnote)
                            .foregroundStyle(FlareMailDesign.secondaryText)
                    }
                }
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                if let files, files.model.canCheckInboundFile(index, rowID: summary.id, pageToken: files.page) {
                    InboundTextCheck(files: files, rowID: summary.id, name: item.filename,
                                     index: index, active: $activeFile)
                        .id(files.page)
                }
                if let files, let file = files.model.inboxExport(index,rowID:summary.id,pageToken:files.page) {
                    BinaryExportButton(model:files.model,file:file,page:files.page)
                }
                #endif
            }
            if files == nil {
                Text("Downloading attachments is not available.")
                    .font(.footnote)
                    .foregroundStyle(FlareMailDesign.secondaryText)
            }
            if omitted {
                Text("Some attachment details were omitted.")
                    .font(.footnote)
                    .foregroundStyle(FlareMailDesign.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
private struct InboundTextCheck: View {
    let files: NativeMailReader.Files
    let rowID, name: String
    let index: Int
    @State private var deadline: ContinuousClock.Instant?
    @Binding var active: Int?
    @Environment(\.scenePhase) private var scene
    @State private var request: Task<Void, Never>?
    @State private var selection: InboundFileSelection?
    @State private var text: String?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.sm) {
            if scene == .active {
                if active != index {
                    Button("Check text attachment") {
                        guard files.current(), request == nil else { return }
                        active = index
                        request = Task {
                            guard current else { return }
                            let choice = await files.model.checkInboundFile(index, rowID: rowID, pageToken: files.page) { current }
                            guard current else { return }
                            selection = choice
                            failed = choice == nil
                            request = nil
                            deadline = choice?.deadline
                        }
                    }
                    .accessibilityHint(Text(verbatim: name))
                    .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                } else if let text {
                    Button("Hide attachment text") { reset() }
                        .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                    Text("SHA-256 verified").font(.subheadline)
                    if text.isEmpty {
                        Text("Empty text file")
                    } else {
                        ScrollView {
                            Text(verbatim: text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .privacySensitive()
                                .accessibilityIdentifier("inbound-verified-file")
                        }
                        .frame(height: 220)
                    }
                } else {
                    if failed {
                        Text("Could not verify this attachment. Reopen the message to check for changes.")
                            .foregroundStyle(FlareMailDesign.warning)
                    } else if let selection {
                        LabeledContent("Size in bytes") { Text(verbatim: selection.byteCount.formatted()) }
                        Text("Reported SHA-256").font(.subheadline)
                        Text(verbatim: selection.sha256)
                            .font(.system(.footnote, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Download and read text") {
                            guard current, request == nil else { return }
                            self.selection = nil
                            request = Task {
                                guard current else { return }
                                let result = await files.model.readInboundFile(selection, index: index, pageToken: files.page) { current }
                                guard current else { return }
                                text = result
                                failed = result == nil
                                request = nil
                            }
                        }
                        .accessibilityHint(Text(verbatim: name))
                        .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                    } else {
                        ProgressView()
                    }
                    Button("Cancel", role: .cancel) { reset() }
                        .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                }
            }
        }
        .buttonStyle(.borderless)
        .task(id: deadline) {
            guard let deadline else { return }
            try? await Task.sleep(until: deadline, clock: .continuous)
            if !Task.isCancelled, self.deadline == deadline { reset() }
        }
        .onChange(of: active) { _, next in if next != index { reset() } }
        .onChange(of: scene) { _, value in if value != .active { reset() } }
        .onDisappear { reset() }
    }

    private var current: Bool {
        !Task.isCancelled && active == index && scene == .active && files.current()
    }

    private func reset() {
        request?.cancel()
        request = nil
        selection = nil
        deadline = nil
        text = nil
        failed = false
        if active == index {
            files.model.discardInboundFile()
            active = nil
        }
    }
}
#endif

private struct PlainMessageBody: View {
    let plain: String

    var body: some View {
        Text(verbatim: plain)
            .font(FlareMailDesign.Typography.body)
            .foregroundStyle(FlareMailDesign.primaryText)
            .lineSpacing(4)
            .textSelection(.enabled)
            .accessibilityIdentifier("mail-reader-body")
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct FormattedMessageBody: View {
    let plain: String
    let request: NativeMailReader.Formatting
    @Environment(\.scenePhase) private var scene
    @State private var attempt = UUID()
    @State private var pending: Task<Void, Never>?
    @State private var formatted: AttributedString?
    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    @State private var document: InlineReading?
    @State private var raster: InlineRaster?
    @State private var selectedImage: Int?
    @State private var inlineFailure = false
    #endif
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.md) {
            if formatted != nil || pending != nil {
                Button("Show plain text", action: reset)
                    .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
            } else {
                Button("Show formatted text") {
                    guard pending == nil, scene == .active else { return }
                    reset()
                    let id = UUID()
                    attempt = id
                    pending = Task {
                        let result = await request.load()
                        guard !Task.isCancelled, scene == .active, attempt == id else { return }
                        formatted = result.map(styled)
                        failed = result == nil
                        pending = nil
                    }
                }
                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                Button("Check embedded images", action: checkImages)
                    .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                    .accessibilityHint("Checks for embedded images without downloading them.")
                #endif
            }
            if scene == .active, let formatted {
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                if let document {
                    if document.current {
                        imageControls(document)
                        projected(formatted)
                    } else { PlainMessageBody(plain: plain) }
                } else {
                    Text("Images and links are disabled.").font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
                    projected(formatted)
                }
                #endif
            } else {
                if pending != nil { ProgressView("Loading message…") }
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                if inlineFailure {
                    Text("Embedded images unavailable. Showing plain text.").font(.footnote)
                }
                #endif
                if failed {
                    Text("Formatting unavailable. Showing plain text.").font(.footnote)
                }
                PlainMessageBody(plain: plain)
            }
        }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        .task(id: document?.id) {
            let key = document?.id
            while let key, document?.id == key, !Task.isCancelled {
                guard document?.current == true else { reset(); return }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
        }
        #endif
        .onChange(of: scene) { if scene != .active { reset() } }
        .onDisappear(perform: reset)
    }

    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private func projected(_ text: AttributedString) -> some View {
        Text(text)
            .font(FlareMailDesign.Typography.body)
            .foregroundStyle(FlareMailDesign.primaryText)
            .lineSpacing(4)
            .textSelection(.disabled)
            .accessibilityIdentifier("mail-formatted-body")
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func checkImages() {
        guard pending == nil, scene == .active else { return }
        reset()
        let id = attempt
        pending = Task {
            let value = await request.document()
            guard !Task.isCancelled, scene == .active, attempt == id else { return }
            pending = nil
            guard let value, value.current else { inlineFailure = true; return }
            document = value
            formatted = styled(value.text)
        }
    }

    @ViewBuilder private func imageControls(_ value: InlineReading) -> some View {
        if let selectedImage, let raster {
            Image(decorative: raster.image, scale: 1)
                .resizable().scaledToFit().frame(maxHeight: 340)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Embedded image \(selectedImage + 1)")
                .accessibilityIdentifier("mail-inline-image")
                .privacySensitive()
        } else if pending != nil {
            ProgressView("Loading image…")
        } else {
            Text("Choose one image. Remote content stays blocked.")
                .font(.footnote).foregroundStyle(FlareMailDesign.secondaryText)
            ForEach(Array(value.formats.enumerated()), id: \.offset) { index, format in
                Button("View image \(index + 1) · \(format)") {
                    guard pending == nil, scene == .active, document?.id == value.id,
                          value.current, selectedImage == nil else { return }
                    selectedImage = index
                    let id = attempt
                    pending = Task {
                        let result = await request.image(value, index)
                        guard !Task.isCancelled, scene == .active, attempt == id else { return }
                        pending = nil
                        guard let result, value.current else { reset(); inlineFailure = true; return }
                        raster = result
                    }
                }
                .frame(minHeight: FlareMailDesign.Spacing.minimumHitTarget)
                .accessibilityIdentifier("mail-inline-slot-\(index)")
            }
        }
    }
    #endif

    private func styled(_ text: AttributedString) -> AttributedString {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        var output = AttributedString()
        for run in text.runs {
            var part = AttributedString(text[run.range])
            if let level = run[ReadingHeading.self] {
                part.font = level == 1 ? Font.title2.bold() : level == 2 ? Font.title3.bold() : Font.headline
            } else if run.inlinePresentationIntent?.contains(.code) == true {
                part.font = Font.body.monospaced()
            }
            output.append(part)
        }
        return output
        #else
        return text
        #endif
    }

    private func reset() {
        attempt = UUID()
        pending?.cancel()
        pending = nil
        formatted = nil
        failed = false
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        document = nil
        selectedImage = nil
        raster = nil
        inlineFailure = false
        #endif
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
