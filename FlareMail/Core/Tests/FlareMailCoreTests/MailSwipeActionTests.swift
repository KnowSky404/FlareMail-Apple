import FlareMailCore
import Testing

@Test func swipePreferencesHaveIndependentSafeDirectionalDefaults() {
    #expect(MailSwipeAction.Direction.right.defaultAction == .markRead)
    #expect(MailSwipeAction.Direction.left.defaultAction == .archive)
    #expect(MailSwipeAction.Direction.right.storageKey != MailSwipeAction.Direction.left.storageKey)
    for value in MailSwipeAction.allCases {
        for direction in MailSwipeAction.Direction.allCases {
            #expect(MailSwipeAction.resolve(value.rawValue, direction: direction) == value)
        }
    }
    for invalid in ["", "read", "MarkRead", "markRead ", "unknown", "删除"] {
        #expect(MailSwipeAction.resolve(invalid, direction: .right) == .markRead)
        #expect(MailSwipeAction.resolve(invalid, direction: .left) == .archive)
    }
}

@Test func swipeFlagChoicesNeverToggleOrGuessMissingStarState() {
    for read in [true, false] {
        for starred: Bool? in [true, false, nil] {
            #expect(MailSwipeAction.markRead.appliesToFlags(read: read, starred: starred) == !read)
            #expect(MailSwipeAction.markUnread.appliesToFlags(read: read, starred: starred) == read)
            #expect(MailSwipeAction.star.appliesToFlags(read: read, starred: starred) == (starred == false))
            #expect(MailSwipeAction.unstar.appliesToFlags(read: read, starred: starred) == (starred == true))
            for other: MailSwipeAction in [.none, .archive, .restoreInbox, .replyAll, .forward] {
                #expect(!other.appliesToFlags(read: read, starred: starred))
            }
        }
    }
}
