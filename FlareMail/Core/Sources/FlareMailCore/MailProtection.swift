#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// One volatile page. Rule membership is independent of previously held mail.
public struct MailProtection: Sendable {
    public enum ListKind: Sendable { case blocked, quarantine }
    public enum Direction: String, Sendable { case next, previous }
    public struct Rule: Sendable {
        public let email: String
        public let createdAt: Date
    }
    public struct Message: Identifiable, Sendable {
        public let id, sender, subject: String
        public let timestamp, quarantinedAt: Date
        fileprivate let sortTime: String

        fileprivate func precedes(_ other: Message) -> Bool {
            sortTime == other.sortTime ? other.id.utf8.lexicographicallyPrecedes(id.utf8)
                : sortTime > other.sortTime
        }
    }

    public let kind: ListKind
    public private(set) var rules: [Rule] = []
    public private(set) var messages: [Message] = []
    public internal(set) var loading = false
    public internal(set) var failed = false
    public var hasPrevious: Bool { previous != nil }
    public var hasNext: Bool { next != nil }
    private var previous, next: String?
    var stamp = UUID()

    init(_ kind: ListKind = .blocked) { self.kind = kind }

    func cursor(_ direction: Direction) -> String? {
        direction == .next ? next : previous
    }

    private struct Envelope<Value: Decodable>: Decodable {
        let ok: Bool
        let data: Value
    }
    private struct Rules: Decodable {
        struct Item: Decodable { let email, createdAt: String }
        let senders: [Item]
    }
    private struct Page: Decodable {
        struct Item: Decodable { let id, sender, subject, timestamp, quarantinedAt: String }
        let items: [Item]
        let previousCursor, nextCursor: String?
        enum Keys: CodingKey { case items, previousCursor, nextCursor }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            items = try fields.decode([Item].self, forKey: .items)
            previousCursor = try fields.decode(String?.self, forKey: .previousCursor)
            nextCursor = try fields.decode(String?.self, forKey: .nextCursor)
        }
    }

    static func validCursor(_ value: String) -> Bool {
        value.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil
    }

    private static func validRule(_ address: String) -> Bool {
        guard address.utf8.count <= 254, address.utf8.allSatisfy({ (33...126).contains($0) }) else { return false }
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...64).contains(parts[0].count),
              !parts[0].hasPrefix("."), !parts[0].hasSuffix("."), !parts[0].contains(".."),
              parts[0].allSatisfy({ "abcdefghijklmnopqrstuvwxyz0123456789.!#$%&'*+/=?^_{|}~-\u{60}".contains($0) })
        else { return false }
        let labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { part in
            (1...63).contains(part.count) && !part.hasPrefix("-") && !part.hasSuffix("-") &&
                part.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" }
        }
    }

    private static func header(_ raw: String) -> String {
        let scalars = raw.unicodeScalars
        let display = String(String.UnicodeScalarView(scalars.prefix(512).map { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return " "
            default: return scalar
            }
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        return scalars.count > 512 ? display + "…" : display
    }

    mutating func replace(_ data: Data, moving direction: Direction?) throws {
        let invalid = PREPasswordSession.Failure.invalidResponse
        var ids = Set<String>()
        switch kind {
        case .blocked:
            let response = try JSONDecoder().decode(Envelope<Rules>.self, from: data)
            guard response.ok, direction == nil, response.data.senders.count <= 2_000 else { throw invalid }
            rules = try response.data.senders.map { item in
                guard Self.validRule(item.email),
                      ids.insert(item.email).inserted, let date = MailSummaryTimestamp.parse(item.createdAt)
                else { throw invalid }
                return Rule(email: item.email, createdAt: date)
            }
        case .quarantine:
            let response = try JSONDecoder().decode(Envelope<Page>.self, from: data)
            let page = response.data
            let cursors = [page.previousCursor, page.nextCursor].compactMap { $0 }
            guard response.ok, page.items.count <= 20, cursors.allSatisfy(Self.validCursor),
                  !page.items.isEmpty || cursors.isEmpty, direction != nil || page.previousCursor == nil
            else { throw invalid }
            let rows = try page.items.map { item in
                guard item.id.wholeMatch(of: #/[A-Za-z0-9:_\-.]{1,256}/#) != nil,
                      ids.insert(item.id).inserted, let received = MailSummaryTimestamp.parse(item.timestamp),
                      let held = MailSummaryTimestamp.parse(item.quarantinedAt) else { throw invalid }
                return Message(id: item.id, sender: Self.header(item.sender), subject: Self.header(item.subject),
                               timestamp: received, quarantinedAt: held, sortTime: item.quarantinedAt)
            }
            guard zip(rows, rows.dropFirst()).allSatisfy({ $0.precedes($1) }) else { throw invalid }
            if let direction, !rows.isEmpty {
                guard let used = cursor(direction), !cursors.contains(used),
                      ids.isDisjoint(with: messages.map(\.id)) else { throw invalid }
                switch direction {
                case .next:
                    guard page.previousCursor != nil, let last = messages.last, let first = rows.first,
                          last.precedes(first) else { throw invalid }
                case .previous:
                    guard page.nextCursor != nil, let first = messages.first, let last = rows.last,
                          last.precedes(first) else { throw invalid }
                }
            }
            previous = page.previousCursor
            next = page.nextCursor
            messages = rows
        }
    }
}
#endif
