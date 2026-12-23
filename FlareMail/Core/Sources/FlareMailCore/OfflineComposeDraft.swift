#if FLAREMAIL_SELF_HOSTED_UI_TEST
import Foundation

/// Synthetic editor only. Nothing here can serialize a request or save a draft.
public struct OfflineComposeDraft: Equatable {
    public enum Issue: Hashable {
        case invalidTo, invalidCc, invalidBcc, tooManyRecipients, invalidSubject, bodyTooLong
    }

    public var to = ""
    public var cc = ""
    public var bcc = ""
    public var subject = ""
    public var body = ""

    public init() {}

    public func issues() -> [Issue] {
        var issues: [Issue] = []
        var unique = Set<String>()
        for (raw, issue) in [(to, Issue.invalidTo), (cc, .invalidCc), (bcc, .invalidBcc)] {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.utf16.count <= 4096 else { issues.append(issue); continue }
            let addresses = text.split(whereSeparator: { $0.unicodeScalars.allSatisfy { [44, 59, 65292, 65307, 13, 10].contains($0.value) } })
            var invalid = false
            for address in addresses {
                let entry = address.trimmingCharacters(in: .whitespacesAndNewlines)
                if entry.isEmpty { continue }
                guard let mailbox = Self.normalize(entry) else { invalid = true; continue }
                unique.insert(mailbox)
            }
            if invalid { issues.append(issue) }
        }
        if unique.count > 50 { issues.append(.tooManyRecipients) }
        let trimmedSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSubject.utf8.count > 998 || trimmedSubject.contains(where: {
            $0.unicodeScalars.contains { [0, 10, 13].contains($0.value) }
        }) { issues.append(.invalidSubject) }
        if body.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count > 8 * 1024 * 1024 {
            issues.append(.bodyTooLong)
        }
        return issues
    }

    private static func normalize(_ value: String) -> String? {
        guard value.utf8.count <= 254, value.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        let pieces = value.lowercased().split(separator: "@", omittingEmptySubsequences: false)
        guard pieces.count == 2, let local = pieces.first, let domain = pieces.last,
              (1...64).contains(local.count), !local.hasPrefix("."), !local.hasSuffix("."),
              !local.contains(".."), local.wholeMatch(of: #/[a-z0-9.!#$%&'*+\/=\?^_`{|}~-]+/#) != nil
        else { return nil }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, labels.allSatisfy({
            $0.wholeMatch(of: #/[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?/#) != nil
        }) else { return nil }
        return value.lowercased()
    }
}
#endif
