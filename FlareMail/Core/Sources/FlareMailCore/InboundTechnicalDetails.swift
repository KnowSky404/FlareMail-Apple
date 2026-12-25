import Foundation

/// Reported by the message. Display only, never a trust or routing decision.
public struct InboundTechnicalDetails: Sendable {
    public struct Report: Decodable, Sendable {
        private enum Method: String, Decodable, Sendable { case spf, dkim, dmarc }
        private enum Outcome: String, Decodable, Sendable {
            case pass, fail, softfail, neutral, none, temperror, permerror, policy
        }
        private let method: Method
        private let result: Outcome
        public var label: String { "\(method.rawValue.uppercased())=\(result.rawValue)" }
    }

    public let reported: [Report]
    public let replyTo: [String]
    public let messageID, inReplyTo: String?
    public let date: Date?
    public let rawSize: Int?
    public let omitted: Bool

    private enum Keys: CodingKey { case authenticationResults, replyTo, messageId, inReplyTo, date, rawSize }
    private struct Mailbox: Decodable { let email: String }

    static func decode(from decoder: Decoder) -> Self? {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        guard let fields = try? decoder.container(keyedBy: Keys.self) else { return nil }
        var omitted = false
        func present(_ key: Keys) -> Bool {
            fields.contains(key) && (try? fields.decodeNil(forKey: key)) != true
        }
        func one<T>(_ key: Keys, parse: (String) -> T?) -> T? {
            guard present(key) else { return nil }
            guard let raw = try? fields.decode(String.self, forKey: key), let value = parse(raw) else {
                omitted = true
                return nil
            }
            return value
        }
        // Never present a partial list of checks or reply addresses as complete.
        func list<T: Decodable>(_ key: Keys, _ type: T.Type, max: Int) -> [T] {
            guard present(key) else { return [] }
            do {
                var items = try fields.nestedUnkeyedContainer(forKey: key)
                var values: [T] = []
                while !items.isAtEnd {
                    guard values.count < max else { omitted = true; return [] }
                    values.append(try items.decode(type))
                }
                return values
            } catch { omitted = true; return [] }
        }
        let reported = list(.authenticationResults, Report.self, max: 12)
        var replyTo = list(.replyTo, Mailbox.self, max: 32).map(\.email)
        if !replyTo.allSatisfy({ email in
            InboundRecipientMetadata.reviewedAddress(email) == email &&
                email.wholeMatch(of: #/[A-Za-z0-9.!#$%&'*+_=-]{1,64}@[A-Za-z0-9.-]{1,253}/#) != nil
        }) {
            replyTo = []
            omitted = true
        }
        func identifier(_ raw: String) -> String? {
            guard raw.utf8.count <= 254 else { return nil }
            let value = raw.hasPrefix("<") && raw.hasSuffix(">") ? String(raw.dropFirst().dropLast()) : raw
            guard value.wholeMatch(of: #/[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+/#) != nil else { return nil }
            return raw
        }
        let messageID = one(.messageId, parse: identifier)
        let parent = one(.inReplyTo, parse: identifier)
        let date = one(.date, parse: MailSummaryTimestamp.parse)
        var size: Int?
        if present(.rawSize) {
            if let bytes = try? fields.decode(Int.self, forKey: .rawSize),
               (0...9_007_199_254_740_991).contains(bytes) { size = bytes }
            else { omitted = true }
        }
        guard omitted || !reported.isEmpty || !replyTo.isEmpty || messageID != nil ||
                parent != nil || date != nil || size != nil else { return nil }
        return .init(reported: reported, replyTo: replyTo, messageID: messageID, inReplyTo: parent,
                     date: date, rawSize: size, omitted: omitted)
        #else
        return nil
        #endif
    }
}
