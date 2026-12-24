import Foundation

/// Display-only, bounded metadata from an accepted owned inbound detail.
/// Never used to authorize a sender, recipient, reply, or other operation.
public struct InboundRecipientMetadata: Equatable, Sendable {
    public struct Address: Equatable, Sendable {
        public let name: String
        public let email: String

        public var displayLabel: String { name.isEmpty ? email : "\(name) <\(email)>" }
    }

    /// Nil distinguishes a missing/malformed legacy field from a valid empty list.
    public let to: [Address]?
    public let cc: [Address]?
    public let hasOmitted: Bool
    static let unavailable = Self(to: nil, cc: nil, hasOmitted: false)

    private enum Keys: CodingKey { case toAddresses, ccAddresses }
    private enum AddressKeys: CodingKey { case name, email }

    static func decode(from decoder: any Decoder) -> Self {
        guard let fields = try? decoder.container(keyedBy: Keys.self) else { return .unavailable }
        func list(_ key: Keys) -> ([Address]?, Bool) {
            guard fields.contains(key) else { return (nil, false) }
            guard var items = try? fields.nestedUnkeyedContainer(forKey: key) else { return (nil, true) }
            var results: [Address] = []
            var omitted = false
            for _ in 0..<32 where !items.isAtEnd {
                guard let item = try? items.superDecoder() else { omitted = true; break }
                guard let address = try? item.container(keyedBy: AddressKeys.self),
                      let rawEmail = try? address.decode(String.self, forKey: .email),
                      let email = reviewedAddress(rawEmail) else { omitted = true; continue }
                let rawName: String
                if let name = try? address.decodeIfPresent(String.self, forKey: .name) { rawName = name }
                else { rawName = ""; if address.contains(.name) { omitted = true } }
                let name = displayName(rawName)
                if name != rawName.trimmingCharacters(in: .whitespacesAndNewlines) { omitted = true }
                results.append(.init(name: name, email: email))
            }
            return (results, omitted || !items.isAtEnd)
        }
        let (to, skippedTo) = list(.toAddresses)
        let (cc, skippedCc) = list(.ccAddresses)
        return Self(to: to, cc: cc, hasOmitted: skippedTo || skippedCc)
    }

    /// This is a display safety check, not a complete RFC mailbox validator.
    /// Omit an unsafe or truncated address rather than changing its meaning.
    public static func reviewedAddress(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.unicodeScalars.count <= 254,
              !raw.unicodeScalars.contains(where: unsafe),
              !value.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }),
              !value.contains("<"), !value.contains(">")
        else { return nil }
        return value
    }

    private static func displayName(_ raw: String) -> String {
        String(String.UnicodeScalarView(raw.unicodeScalars.prefix(160).map { unsafe($0) ? "\u{FFFD}" : $0 }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unsafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }
}
