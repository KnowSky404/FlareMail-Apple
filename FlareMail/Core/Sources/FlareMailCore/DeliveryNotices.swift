#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Volatile incident list. No acknowledgement or message-action capability.
public struct DeliveryNotices: Sendable {
    public enum View: String, Sendable { case pending, history }
    public enum Kind: String, CaseIterable, Decodable, Sendable {
        case delayed, failed, bounced, complained, suppressed
        case stalled = "stale_submitting"
    }
    public enum State: String, Decodable, Sendable { case open, acknowledged, resolved, superseded }
    public struct Row: Identifiable, Sendable {
        public let id: Int
        public let subject, sender: String
        public let kind: Kind
        public let state: State
        public let occurredAt: Date
    }

    public let view: View
    public let kind: Kind?
    public private(set) var rows: [Row] = []
    public private(set) var pendingCount: Int?
    public private(set) var asOf: Date?
    public internal(set) var loading = false
    public internal(set) var failed = false
    public var hasMore: Bool { cursor != nil && !failed }
    private(set) var cursor: String?
    private var seenCursors = Set<String>()
    var stamp = UUID()

    init(view: View = .pending, kind: Kind? = nil) {
        self.view = view
        self.kind = kind
    }

    private struct Envelope: Decodable {
        let ok: Bool
        let data: Page
    }

    private struct Page: Decodable {
        struct Summary: Decodable {
            struct Snapshot: Decodable { let version: Int; let asOf: String }
            let pendingCount: Int
            let snapshot: Snapshot
        }
        struct Item: Decodable {
            let id, version: Int
            let messageId, subject, sender, occurredAt: String
            let acknowledgedAt, closedAt: String?
            let kind: Kind
            let state: State
        }
        let summary: Summary
        let notices: [Item]
        let nextCursor: String?
        private enum Keys: CodingKey { case summary, notices, nextCursor }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            summary = try fields.decode(Summary.self, forKey: .summary)
            notices = try fields.decode([Item].self, forKey: .notices)
            nextCursor = try fields.decode(String?.self, forKey: .nextCursor)
        }
    }

    mutating func append(_ data: Data) throws {
        let failure = PREPasswordSession.Failure.invalidResponse
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        let page = envelope.data
        let snapshot = page.summary.snapshot
        let count = page.summary.pendingCount
        let safe = 1...9_007_199_254_740_991
        guard envelope.ok, page.notices.count <= 20, let asOf = MailSummaryTimestamp.parse(snapshot.asOf),
              (count == 0 && snapshot.version == 0) || (safe.contains(count) && safe.contains(snapshot.version)),
              view == .history || count >= page.notices.count else { throw failure }
        if let next = page.nextCursor {
            guard !page.notices.isEmpty, !seenCursors.contains(next),
                  next.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil else { throw failure }
        }
        var ids = Set(rows.map(\.id))
        var additions: [Row] = []
        for item in page.notices {
            guard safe.contains(item.id), safe.contains(item.version), ids.insert(item.id).inserted,
                  item.messageId.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil,
                  item.subject.unicodeScalars.count <= 240, item.sender.unicodeScalars.count <= 254,
                  item.sender.isEmpty || InboundRecipientMetadata.reviewedAddress(item.sender) == item.sender,
                  kind == nil || kind == item.kind,
                  let occurredAt = MailSummaryTimestamp.parse(item.occurredAt), occurredAt <= asOf,
                  item.acknowledgedAt.map({ MailSummaryTimestamp.parse($0) != nil }) ?? true,
                  item.closedAt.map({ MailSummaryTimestamp.parse($0) != nil }) ?? true else { throw failure }
            switch (view, item.state) {
            case (.pending, .open):
                // Reopening changes state but can preserve acknowledgedAt.
                guard item.closedAt == nil, item.version <= snapshot.version else { throw failure }
            case (.history, .acknowledged):
                guard item.acknowledgedAt != nil, item.closedAt == nil else { throw failure }
            case (.history, .resolved), (.history, .superseded):
                guard item.closedAt != nil else { throw failure }
            default: throw failure
            }
            let subject = String(String.UnicodeScalarView(item.subject.unicodeScalars.map { scalar in
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator: return " "
                default: return scalar
                }
            })).trimmingCharacters(in: .whitespacesAndNewlines)
            additions.append(Row(id: item.id, subject: subject, sender: item.sender,
                                 kind: item.kind, state: item.state, occurredAt: occurredAt))
        }
        rows += additions
        cursor = page.nextCursor
        if let cursor { seenCursors.insert(cursor) }
        pendingCount = count
        self.asOf = asOf
    }
}
#endif
