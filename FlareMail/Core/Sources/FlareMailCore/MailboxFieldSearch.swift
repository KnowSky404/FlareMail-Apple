import Foundation

/// Constructs a single literal field value in the pinned Web search grammar.
/// The Web server remains responsible for parsing, indexing, and mailbox scope.
public enum MailboxFieldSearch: String, CaseIterable, Sendable {
    case query, from, to, subject

    public func reviewedQuery(_ draft: String) -> String? {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let query: String
        if self == .query || trimmed.isEmpty {
            query = trimmed
        } else {
            let literal = trimmed.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            query = rawValue + ":\"" + literal + "\""
        }
        // Apply the actual Web outer bound to the completed value, including
        // the field prefix, delimiters and escaping (JS UTF-16 code units).
        return query.utf16.count <= 200 ? query : nil
    }
}
