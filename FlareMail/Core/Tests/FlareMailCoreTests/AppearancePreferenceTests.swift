import FlareMailCore
import Testing

@Test func appearancePreferenceUsesOnlyCanonicalLocalValues() {
    #expect(AppearancePreference.allCases == [.system, .light, .dark])
    #expect(AppearancePreference.storageKey == "flaremail.appearance.v1")
    for value in AppearancePreference.allCases {
        #expect(AppearancePreference.resolve(value.rawValue) == value)
    }
    for unknown in ["", "Dark", " dark", "light ", "auto", "unknown", "系统"] {
        #expect(AppearancePreference.resolve(unknown) == .system)
    }
}
