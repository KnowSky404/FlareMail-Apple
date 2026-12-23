/// The only persisted appearance value is an app-local display preference.
/// Unknown values are never interpreted as a new feature or an account setting.
public enum AppearancePreference: String, CaseIterable, Sendable, Hashable {
    case system
    case light
    case dark

    public static let storageKey = "flaremail.appearance.v1"

    public static func resolve(_ storedValue: String) -> Self {
        Self(rawValue: storedValue) ?? .system
    }
}
