import FlareMailCore
import Testing

@Test func draftInputSizeUsesRawUTF8AndPreservesExistingLimits() {
    let empty = DraftInputSizePresentation(subject: "", body: "")
    #expect(empty.subjectBytes == 0 && empty.bodyBytes == 0 && empty.fits)
    let exact = DraftInputSizePresentation(subject: String(repeating: "a", count: 998),
                                           body: String(repeating: "🧪", count: 512))
    #expect(exact.subjectBytes == 998 && exact.bodyBytes == 2048 && exact.fits)
    #expect(!DraftInputSizePresentation(subject: String(repeating: "a", count: 999), body: "").fits)
    #expect(!DraftInputSizePresentation(subject: "", body: String(repeating: "🧪", count: 513)).fits)
    #expect(!DraftInputSizePresentation(subject: String(repeating: "a", count: 998) + " ", body: "").fits)
    #expect(!DraftInputSizePresentation(subject: "", body: String(repeating: "b", count: 2048) + "\n").fits)
    let unicode = DraftInputSizePresentation(subject: "邮件", body: "e\u{301}")
    #expect(unicode.subjectBytes == 6 && unicode.bodyBytes == 3 && unicode.fits)
}
