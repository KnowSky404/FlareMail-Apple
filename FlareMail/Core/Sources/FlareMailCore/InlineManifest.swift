#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import CryptoKit
import Foundation

private let invalidInline = PREPasswordSession.Failure.invalidResponse
private typealias InlineObject = [String: Any]

struct InlineTarget: Sendable {
    let owner, id, folder, address, domain, recipient, sentAt: String
    let archivedAt: String?

    var valid: Bool {
        func timestamp(_ value: String) -> Bool {
            [20, 24].contains(value.utf8.count) && value.hasSuffix("Z") && MailSummaryTimestamp.parse(value) != nil
        }
        guard ExportSource.token(owner), ExportSource.token(address), ExportSource.token(domain),
              id.utf8.allSatisfy({ $0 < 128 }), id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
              InboundRecipientMetadata.reviewedAddress(recipient) == recipient,
              recipient.utf8.allSatisfy({ $0 < 128 }),
              recipient.split(separator: "@", omittingEmptySubsequences: false).count == 2,
              !recipient.hasPrefix("@"), !recipient.hasSuffix("@"), timestamp(sentAt) else { return false }
        if let archivedAt { return folder == "archive" && timestamp(archivedAt) }
        return folder == "inbox"
    }
}

/// Ephemeral, session-bound document. Keep the capability out of UI labels, URLs and persistence.
struct InlineManifest: Sendable {
    struct Slot: Sendable {
        let index: Int
        let slotId, attachmentId, contentType, sha256: String
        let size: Int
    }

    let target: InlineTarget
    let slots: [Slot]
    let revision: String
    let expiresAt: Int
    let fragment: String

    init(_ data: Data, target: InlineTarget, now: Int) throws {
        let root = try Self.envelope(data)
        guard target.valid, Set(root.keys) == ["ok", "data", "requestId"],
              let ok = root["ok"] as? NSNumber, CFGetTypeID(ok) == CFBooleanGetTypeID(), ok.boolValue,
              ExportSource.token(root["requestId"] as? String ?? ""),
              let body = root["data"] as? InlineObject, body.count == 15,
              Self.integer(body["version"]) == 1,
              let revision = body["revision"] as? String, ExportSource.checksum(revision),
              let expiry = Self.integer(body["expiresAt"]), (1_000_000_000...9_999_999_999).contains(expiry),
              now < expiry, now >= expiry - 300,
              let fragment = body["html"] as? String, fragment.utf8.count <= 256 * 1024,
              let rows = body["slots"] as? [InlineObject], (1...8).contains(rows.count)
        else { throw invalidInline }

        let expected = [
            "ownerUserId": target.owner, "entityKind": "inbound", "id": target.id, "folder": target.folder,
            "status": "active", "sentAt": target.sentAt, "addressId": target.address,
            "domainId": target.domain, "envelopeRecipient": target.recipient
        ]
        guard expected.allSatisfy({ key, value in (body[key] as? String)?.utf8.elementsEqual(value.utf8) == true }),
              target.archivedAt.map({ (body["archivedAt"] as? String) == $0 }) ?? (body["archivedAt"] is NSNull)
        else { throw invalidInline }

        var total = 0, ids = Set<String>()
        var slots: [Slot] = []
        for (index, row) in rows.enumerated() {
            guard row.count == 6, Self.integer(row["index"]) == index,
                  let id = row["attachmentId"] as? String, ExportSource.token(id), ids.insert(id).inserted,
                  let type = row["contentType"] as? String, type == "image/png" || type == "image/jpeg",
                  let size = Self.integer(row["size"]), (1...2 * 1024 * 1024).contains(size),
                  total + size <= 8 * 1024 * 1024,
                  let digest = row["sha256"] as? String, ExportSource.checksum(digest),
                  let token = row["slotId"] as? String, token.utf8.allSatisfy({ $0 < 128 }),
                  token.hasPrefix("ci1.\(expiry).\(index).\(revision)."),
                  token.wholeMatch(of: #/ci1\.[0-9]{10}\.[0-7]\.[0-9a-f]{64}\.[A-Za-z0-9_-]{43}/#) != nil
            else { throw invalidInline }
            total += size
            slots.append(.init(index: index, slotId: token, attachmentId: id, contentType: type, sha256: digest, size: size))
        }
        try Self.validateFragment(fragment, count: slots.count)
        self.target = target
        self.slots = slots
        self.revision = revision
        self.expiresAt = expiry
        self.fragment = fragment
    }

    // Require the exact serializer subset for inline/v1, narrower than the ordinary safe HTML reader.
    // Work on ASCII delimiters so adjacent combining marks cannot hide a tag from validation.
    private static func validateFragment(_ fragment: String, count: Int) throws {
        let names: Set<String> = [
            "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "b", "strong", "i", "em", "u", "del", "s",
            "span", "ul", "ol", "li", "blockquote", "pre", "code", "table", "thead", "tbody", "tfoot", "tr", "th", "td"
        ]
        let parts = fragment.utf8.split(separator: 60, maxSplits: 2049, omittingEmptySubsequences: false)
        guard parts.count <= 2049, parts.first?.contains(62) == false else { throw invalidInline }
        var stack: [String] = []
        var next = 0, pending = false
        for part in parts.dropFirst() {
            try Task.checkCancellation()
            let tag = part.prefix(48).prefix { $0 != 62 }
            guard tag.endIndex != part.endIndex, part[tag.endIndex] == 62,
                  tag.allSatisfy({ $0 < 128 }) else { throw invalidInline }
            let text = part[tag.endIndex...].dropFirst()
            guard !text.contains(62) else { throw invalidInline }
            let value = String(decoding: tag, as: UTF8.self)
            if pending {
                guard value == "/span" else { throw invalidInline }
                pending = false
            } else if value == "span data-fm-slot=\"\(next)\"" {
                guard text.isEmpty, next < count, stack.count < 48 else { throw invalidInline }
                next += 1
                pending = true
            } else if value.hasPrefix("/") {
                guard stack.popLast() == String(value.dropFirst()) else { throw invalidInline }
            } else if value != "br" {
                guard stack.count < 48 else { throw invalidInline }
                if names.contains(value) {
                    stack.append(value)
                } else {
                    guard value.wholeMatch(of: #/t[hd]( colspan="[1-9][0-9]{0,2}")?( rowspan="[1-9][0-9]{0,2}")?/#) != nil
                    else { throw invalidInline }
                    stack.append(String(value.prefix(2)))
                }
            }
        }
        guard stack.isEmpty, !pending, next == count else { throw invalidInline }
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              !["f", "d"].contains(String(cString: number.objCType)) else { return nil }
        return Int(number.stringValue)
    }

    private static func envelope(_ data: Data) throws -> InlineObject {
        let object = try checkedWireObject(data)
        // Foundation accepts trailing commas and may consume a leading BOM inside strings.
        guard data.range(of: Data([0xef, 0xbb, 0xbf])) == nil,
              !String(decoding: data, as: UTF8.self).lowercased().contains("\\ufeff") else { throw invalidInline }
        var quoted = false, escaped = false, comma = false
        for byte in data {
            if escaped { escaped = false }
            else if quoted && byte == 92 { escaped = true }
            else if byte == 34 { quoted.toggle(); comma = false }
            else if !quoted && byte > 32 {
                if comma && (byte == 93 || byte == 125) { throw invalidInline }
                comma = byte == 44
            }
        }
        return object
    }

    /// Check the exact response for the selected slot before passing bytes to any decoder.
    func verify(_ data: Data, headers: [String: String], index: Int) throws -> (width: Int, height: Int) {
        func dimension(_ field: String) -> Int? {
            guard let raw = headers[field], let n = Int(raw), (1...4096).contains(n), raw == String(n) else { return nil }
            return n
        }
        guard slots.indices.contains(index) else { throw invalidInline }
        let slot = slots[index]
        guard data.count == slot.size, headers["content-type"] == slot.contentType,
              headers["content-length"] == String(slot.size), headers["content-range"] == nil,
              headers["content-encoding"] == nil || headers["content-encoding"] == "identity",
              headers["cache-control"] == "private, no-store", headers["x-content-type-options"] == "nosniff",
              headers["content-security-policy"] == "default-src 'none'; sandbox",
              headers["cross-origin-resource-policy"] == "same-origin", headers["referrer-policy"] == "no-referrer",
              headers["x-inline-revision"] == revision, headers["x-inline-index"] == String(index),
              headers["etag"] == "\"\(slot.sha256)\"",
              let width = dimension("x-inline-width"), let height = dimension("x-inline-height"),
              width * height <= 4_194_304 else { throw invalidInline }
        try Task.checkCancellation()
        let digest = Data(SHA256.hash(data: data))
        guard digest.map({ String(format: "%02x", $0) }).joined() == slot.sha256,
              headers["content-digest"]?.utf8.elementsEqual("sha-256=:\(digest.base64EncodedString()):".utf8) == true
        else { throw invalidInline }
        return (width, height)
    }
}
#endif
