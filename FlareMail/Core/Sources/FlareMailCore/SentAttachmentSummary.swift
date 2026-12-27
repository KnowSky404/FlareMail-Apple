#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import CryptoKit
import Foundation

public struct SentMessageContent: Sendable {
    let observation = UUID()
    var exportProjection = false
    public let text: String
    /// Nil means the available metadata could not be validated as a complete set.
    public let attachments: [SentAttachmentSummary]?
}

/// Display metadata from the typed body response. No URL or export capability.
public struct SentAttachmentSummary: Sendable {
    public let filename, mediaType, sha256: String
    public let byteCount: Int
    public let inline: Bool
    let id: String
    let noContentID: Bool

    /// A local eligibility hint only. The server must attest the exact selection again.
    public var supportsTextDownload: Bool {
        !inline && noContentID && mediaType == "text/plain" && byteCount <= SentFileSelection.maximum &&
            Self.safeTextName(filename)
    }

    static func safeTextName(_ filename: String) -> Bool {
        safeName(filename) && filename.utf8.elementsEqual(filename.precomposedStringWithCompatibilityMapping.utf8) &&
            filename.lowercased().hasSuffix(".txt") && !filename.hasPrefix("_") &&
            filename.rangeOfCharacter(from: CharacterSet(charactersIn: "<>\"|?*")) == nil
    }

    private enum Field: String, CodingKey {
        case id, filename, contentType, size, inline, disposition, state, sha256, contentId
    }

    struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(intValue: Int) { return nil }
        init?(stringValue: String) { self.stringValue = stringValue }
    }

    private init(_ decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: Key.self)
        let fields = try decoder.container(keyedBy: Field.self)
        id = try fields.decode(String.self, forKey: .id)
        filename = try fields.decode(String.self, forKey: .filename)
        mediaType = try fields.decode(String.self, forKey: .contentType)
        byteCount = try fields.decode(Int.self, forKey: .size)
        inline = try fields.decode(Bool.self, forKey: .inline)
        noContentID = try fields.contains(.contentId) && fields.decodeNil(forKey: .contentId)
        sha256 = try fields.decode(String.self, forKey: .sha256)
        guard keys.allKeys.allSatisfy({
            Field(rawValue: $0.stringValue) != nil || $0.stringValue == "downloadUrl"
        }), id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil,
            try fields.decode(String.self, forKey: .state) == "ready",
            try fields.decode(String.self, forKey: .disposition) == (inline ? "inline" : "attachment"),
            (0...8 * 1024 * 1024).contains(byteCount),
            sha256.wholeMatch(of: #/[a-f0-9]{64}/#) != nil,
            mediaType.utf8.count <= 127,
            mediaType.wholeMatch(of: #/[a-zA-Z0-9!$&^_.+#-]+\/[a-zA-Z0-9!$&^_.+#-]+/#) != nil,
            Self.safeName(filename)
        else { throw PREPasswordSession.Failure.invalidResponse }
    }

    private static func safeName(_ filename: String) -> Bool {
        (1...255).contains(filename.utf8.count) &&
            filename == filename.trimmingCharacters(in: .whitespacesAndNewlines) &&
            !filename.hasPrefix(".") && !filename.hasSuffix(".") &&
            !filename.contains(where: { "/\\:".contains($0) }) &&
            !filename.unicodeScalars.contains(where: {
                [.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
            })
    }

    struct List: Decodable {
        let files: [SentAttachmentSummary]?

        init(from decoder: Decoder) throws {
            var rows = try decoder.unkeyedContainer()
            var values: [SentAttachmentSummary] = []
            var ids: Set<String> = []
            var total = 0
            while !rows.isAtEnd {
                guard values.count < 10, let row = try? SentAttachmentSummary(rows.superDecoder()),
                      ids.insert(row.id).inserted, total + row.byteCount <= 12 * 1024 * 1024
                else { files = nil; return }
                total += row.byteCount
                values.append(row)
            }
            files = values
        }
    }

    /// Verify both the service digest and independently reviewed metadata against the bytes.
    func matchesContent(_ bytes: Data, mediaType: String, length: String, digest: String) -> Bool {
        Self.matchesContent(bytes, mediaType: mediaType, length: length, digest: digest,
                            byteCount: byteCount, sha256: sha256)
    }

    static func matchesContent(_ bytes: Data, mediaType: String, length: String, digest: String,
                               byteCount: Int, sha256: String) -> Bool {
        guard mediaType == "application/octet-stream", length == String(byteCount),
              bytes.count == byteCount, digest.utf8.count == 54 else { return false }
        let computed = Data(SHA256.hash(data: bytes))
        return digest == "sha-256=:\(computed.base64EncodedString()):" &&
            sha256 == computed.map { String(format: "%02x", $0) }.joined()
    }
}
#endif
