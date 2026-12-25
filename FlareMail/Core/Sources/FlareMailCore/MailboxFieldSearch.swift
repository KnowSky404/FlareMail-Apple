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
            query = searchLiteral(rawValue, trimmed)
        }
        // Apply the actual Web outer bound to the completed value, including
        // the field prefix, delimiters and escaping (JS UTF-16 code units).
        return query.utf16.count <= 200 ? query : nil
    }
}

// Web tokenizes escaped characters before interpreting the field separator.
// Escape individual scalars even when a quote begins a composed character.
private func searchLiteral(_ field: String, _ value: String) -> String {
    var expression = field + ":\""
    for scalar in value.unicodeScalars {
        if scalar == "\"" || scalar == "\\" { expression.append("\\") }
        expression.unicodeScalars.append(scalar)
    }
    return expression + "\""
}

/// Draft criteria never alter the applied mailbox query until explicit submission.
public struct MailboxSearchForm: Sendable {
    public enum Attachment: Sendable { case any, present, absent }
    public enum DateFilter: Sendable { case any, day, since, before, range }
    public var from = ""
    public var to = ""
    public var cc = ""
    public var subject = ""
    public var label = ""
    public var attachment: Attachment = .any
    public var dateFilter: DateFilter = .any
    public var start: Date
    public var end: Date

    public init() {
        start = Date()
        end = start.addingTimeInterval(86400)
    }

    public static var calendar: Calendar {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        return utc
    }

    private static func day(_ value: Date) -> String? {
        guard value.timeIntervalSince1970.isFinite else { return nil }
        let parts = calendar.dateComponents([.era, .year, .month, .day], from: value)
        guard parts.era == 1, let year = parts.year, (100...9999).contains(year),
              let month = parts.month, let day = parts.day else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private var dates: [String]? {
        switch dateFilter {
        case .any: return []
        case .day: return Self.day(start).map { ["date:" + $0] }
        case .since: return Self.day(start).map { ["after:" + $0] }
        case .before: return Self.day(end).map { ["before:" + $0] }
        case .range:
            guard let first = Self.day(start), let last = Self.day(end), first < last else { return nil }
            return ["after:" + first, "before:" + last]
        }
    }

    public var invalidDates: Bool { dates == nil }
    private var fields: [(String, String)] {
        [("from", from), ("to", to), ("cc", cc), ("subject", subject), ("label", label)]
            .map { ($0.0, $0.1.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.1.isEmpty }
    }

    public var isEmpty: Bool { fields.isEmpty && attachment == .any && dateFilter == .any }

    public var query: String? {
        guard let dates else { return nil }
        var tokens: [String] = []
        for (field, value) in fields {
            guard value.utf16.count <= 200 else { return nil }
            tokens.append(searchLiteral(field, value))
        }
        switch attachment {
        case .any: break
        case .present: tokens.append("attachment:yes")
        case .absent: tokens.append("attachment:no")
        }
        tokens += dates
        let result = tokens.joined(separator: " ")
        return !result.isEmpty && result.utf16.count <= 200 ? result : nil
    }
}
