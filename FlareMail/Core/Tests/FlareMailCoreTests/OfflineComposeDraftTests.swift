#if FLAREMAIL_SELF_HOSTED_UI_TEST
import Testing
@testable import FlareMailCore

@Test func draftAllowsMissingFieldsButRejectsUnsafeSuppliedValues() {
    var draft = OfflineComposeDraft()
    #expect(draft.issues().isEmpty)
    draft.to = "First+tag@example.invalid，second@example.invalid\r\nthird@example.invalid"
    draft.cc = "name <unsupported@example.invalid>"
    draft.bcc = "bad..part@example.invalid"
    draft.subject = "First\r\nBcc: second"
    #expect(draft.issues() == [.invalidCc, .invalidBcc, .invalidSubject])
    draft.cc = ""
    draft.bcc = ""
    draft.subject = String(repeating: "杨", count: 333)
    #expect(draft.issues() == [.invalidSubject])
}

@Test func draftBoundsUniqueRecipientsWithoutCountingCrossFieldDuplicates() {
    var draft = OfflineComposeDraft()
    draft.to = (0..<50).map { "p\($0)@example.invalid" }.joined(separator: ", ")
    draft.cc = "P0@example.invalid"
    draft.bcc = "p49@example.invalid"
    #expect(draft.issues().isEmpty)
    draft.bcc = "new@example.invalid"
    #expect(draft.issues() == [.tooManyRecipients])
}
#endif
