/// Device-only action choice. Raw values grant no session capability, and a
/// missing or outdated preference resolves to that direction's default.
public enum MailSwipeAction: String, CaseIterable, Sendable, Hashable {
    case none, markRead, markUnread, archive, restoreInbox, star, unstar, replyAll, forward

    public enum Direction: CaseIterable, Sendable {
        case right, left

        public var storageKey: String {
            switch self {
            case .right: "flaremail.mail-swipe-right.v1"
            case .left: "flaremail.mail-swipe-left.v1"
            }
        }

        public var defaultAction: MailSwipeAction {
            switch self {
            case .right: .markRead
            case .left: .archive
            }
        }
    }

    public static func resolve(_ storedValue: String, direction: Direction) -> Self {
        Self(rawValue: storedValue) ?? direction.defaultAction
    }

    /// Read and star choices are deliberately directional, never toggles.
    /// Availability also depends on the exact live mailbox scope and grant.
    public func appliesToFlags(read: Bool, starred: Bool?) -> Bool {
        switch self {
        case .markRead: !read
        case .markUnread: read
        case .star: starred == false
        case .unstar: starred == true
        default: false
        }
    }
}
