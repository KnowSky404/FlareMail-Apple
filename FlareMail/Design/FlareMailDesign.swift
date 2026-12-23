import FlareMailCore
import SwiftUI

/// Quiet Precision reference colors are resolved by the asset catalog, following
/// the system appearance. Native controls retain their platform behavior.
enum FlareMailDesign {
    static var canvas: Color { Color("FlareMailCanvas") }
    static var surface: Color { Color("FlareMailSurface") }
    static var subtleSurface: Color { Color("FlareMailSubtleSurface") }
    static var selectedSurface: Color { Color("FlareMailSelectedSurface") }
    static var primaryText: Color { Color("FlareMailPrimaryText") }
    static var secondaryText: Color { Color("FlareMailSecondaryText") }
    static var mutedText: Color { Color("FlareMailMutedText") }
    static var action: Color { Color("FlareMailAction") }
    static var onAction: Color { Color("FlareMailOnAction") }
    /// Decorative only; never use for standalone text or actionable icons.
    static var brand: Color { Color("FlareMailBrand") }
    static var star: Color { Color("FlareMailStrongBrand") }
    static var success: Color { Color("FlareMailSuccess") }
    static var warning: Color { Color("FlareMailWarning") }
    static var danger: Color { Color("FlareMailDanger") }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
        static let minimumHitTarget: CGFloat = 44
    }

    enum Typography {
        static var readerSubject: Font { .title2.weight(.semibold) }
        static var body: Font { .body }
        static var unreadSubject: Font { .body.weight(.semibold) }
        static var metadata: Font { .footnote }
    }
}

extension AppearancePreference {
    var colorSchemeOverride: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var localizedTitle: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// A presentation-only setting: no mailbox model, server request, credential
/// or synchronized storage is involved. Forms and menus use the same binding.
struct FlareMailAppearancePicker: View {
    @Binding var storedValue: String

    var body: some View {
        Picker("Theme", selection: Binding(
            get: { AppearancePreference.resolve(storedValue) },
            set: { storedValue = $0.rawValue }
        )) {
            ForEach(AppearancePreference.allCases, id: \.self) { option in
                Text(option.localizedTitle).tag(option)
            }
        }
        .accessibilityIdentifier("appearance-picker")
    }
}

/// Shared visual feedback, not a draft state machine. Actual and practice
/// editors each retain their existing permission and confirmation rules.
struct DraftFeedback: View {
    let title: LocalizedStringKey
    let symbol: String
    let tone: Color

    init(_ title: LocalizedStringKey, symbol: String, tone: Color) {
        self.title = title
        self.symbol = symbol
        self.tone = tone
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: FlareMailDesign.Spacing.sm) {
            Image(systemName: symbol)
                .foregroundStyle(tone)
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(FlareMailDesign.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct DraftByteCounter: View {
    let used: Int
    let limit: Int
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: FlareMailDesign.Spacing.xs) {
            Text("\(used) / \(limit) bytes")
                .font(FlareMailDesign.Typography.metadata.monospacedDigit())
                .foregroundStyle(used > limit ? FlareMailDesign.danger : FlareMailDesign.secondaryText)
                .accessibilityIdentifier(identifier)
            if used > limit {
                DraftFeedback("Text exceeds the byte limit. Shorten it before saving.",
                              symbol: "exclamationmark.circle", tone: FlareMailDesign.danger)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Keep native prominent chrome and disabled appearance. The enabled text
/// uses the approved on-action token instead of the platform's default white
/// label, which is illegible on the light-blue dark-mode action fill.
struct FlareMailPrimaryActionLabel: View {
    let title: LocalizedStringKey
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Group {
            if isEnabled {
                Text(title).foregroundStyle(FlareMailDesign.onAction)
            } else {
                Text(title)
            }
        }
        .frame(maxWidth: .infinity, minHeight: FlareMailDesign.Spacing.minimumHitTarget)
        .contentShape(Rectangle())
    }
}
