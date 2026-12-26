import Foundation

/// Presentation state for one signed-in workspace. A preference can opt
/// out of a second pane, but cannot override device or accessibility limits.
public struct MailLayout: Equatable, Sendable {
    public enum Width: CaseIterable, Sendable { case automatic, narrow, wide }

    public var compact = false
    public var sideBySide = true
    public var width = Width.automatic

    public init() {}

    public func listWidth(available: CGFloat, iPad: Bool, regular: Bool, accessibility: Bool) -> CGFloat? {
        guard sideBySide, iPad, regular, !accessibility, available.isFinite, available >= 760 else { return nil }
        switch width {
        case .automatic: return min(400, max(318, available * 0.36))
        case .narrow: return 318
        case .wide: return min(480, available - 401)
        }
    }
}
