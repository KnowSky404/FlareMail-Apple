#if !FLAREMAIL_SELF_HOSTED && !FLAREMAIL_SELF_HOSTED_UI_TEST && !FLAREMAIL_INTERNAL_FIXTURE
import SwiftUI

/// Shared controls take a static key. Keep their demo titles in the offline table.
func offlineLabel(_ key: String.LocalizationValue) -> LocalizedStringKey {
    LocalizedStringKey(String(localized: key, table: "OfflineDemoUI"))
}

struct DemoNotice: View {
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("Offline demo", tableName: "OfflineDemoUI")
                    .font(.subheadline.weight(.semibold))
                Text("Read-only sample messages", tableName: "OfflineDemoUI")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
