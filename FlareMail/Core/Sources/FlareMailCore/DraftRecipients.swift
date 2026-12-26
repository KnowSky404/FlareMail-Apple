#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// One volatile opening of an active draft. No delivery authority or display names.
public struct DraftRecipients: Decodable, Identifiable, Sendable {
    public let id = UUID()
    public let to, cc, bcc: [String]

    struct Entry: Decodable, Sendable {
        let name, email: String

        var valid: Bool {
            guard name.utf16.count <= 200, !name.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
            }), email.utf8.count <= 254, email.utf8.allSatisfy({ $0 < 128 }),
                  email == email.lowercased(), !email.contains("..") else { return false }
            let parts = email.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, (1...64).contains(parts[0].count),
                  !parts[0].hasPrefix("."), !parts[0].hasSuffix("."),
                  parts[0].wholeMatch(of: #/[a-z0-9.!#$%&'*+\/=?^_`{|}~-]+/#) != nil else { return false }
            let labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
            return labels.count > 1 && labels.allSatisfy {
                $0.wholeMatch(of: #/[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?/#) != nil
            }
        }

        // Compare with the wire representation only. Never extract a recipient from free text.
        var serialized: String {
            guard !name.isEmpty else { return email }
            let prefix: String
            if name.wholeMatch(of: #/[\p{L}\p{N} _'-]+/#) != nil {
                prefix = name
            } else {
                let escaped = name.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                prefix = "\"" + escaped + "\""
            }
            return prefix + " <" + email + ">"
        }
    }

    public init(from decoder: Decoder) throws {
        enum Key: CodingKey { case toEmail, cc, bcc, toAddresses, ccAddresses, bccAddresses }
        let values = try decoder.container(keyedBy: Key.self)
        var seen = Set<String>()
        func group(_ key: Key, matching field: Key) throws -> [String] {
            var rows = try values.nestedUnkeyedContainer(forKey: key)
            var entries: [Entry] = []
            while !rows.isAtEnd {
                let entry = try rows.decode(Entry.self)
                guard seen.count < 50, entry.valid, seen.insert(entry.email).inserted else {
                    throw PREPasswordSession.Failure.invalidResponse
                }
                entries.append(entry)
            }
            let expected = field == .toEmail ? (entries.first?.email ?? "")
                : entries.map(\.serialized).joined(separator: ", ")
            let actual = try values.decode(String.self, forKey: field)
            guard actual.utf8.elementsEqual(expected.utf8) else { throw PREPasswordSession.Failure.invalidResponse }
            return entries.map(\.email)
        }
        to = try group(.toAddresses, matching: .toEmail)
        cc = try group(.ccAddresses, matching: .cc)
        bcc = try group(.bccAddresses, matching: .bcc)
    }
}
#endif
