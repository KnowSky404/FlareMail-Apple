/// Presentation of the existing raw UTF-8 draft-input limits. Do not trim
/// or count graphemes here: the editor's previous save gate used raw bytes,
/// while the independent session contract validates its normalized payload.
public struct DraftInputSizePresentation: Equatable {
    public static let subjectLimit = 998
    public static let bodyLimit = 2048
    public let subjectBytes: Int
    public let bodyBytes: Int

    public init(subject: String, body: String) {
        subjectBytes = subject.utf8.count
        bodyBytes = body.utf8.count
    }

    public var fits: Bool {
        subjectBytes <= Self.subjectLimit && bodyBytes <= Self.bodyLimit
    }
}
