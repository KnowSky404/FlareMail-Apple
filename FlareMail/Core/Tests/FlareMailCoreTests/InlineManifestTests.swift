#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import CryptoKit
import Testing
@testable import FlareMailCore

private enum InlineExample {
    static let expiry = 1_800_000_000
    static let revision = String(repeating: "a", count: 64)
    static let bytes = Data([1, 2, 3, 4]) // Wire checksum only. Image decoding has its own tests.
    static let hash = CreateProof.sum(bytes)
    static func target(archive: Bool = false) -> InlineTarget {
        .init(owner: "owner", id: "email:mail-1", folder: archive ? "archive" : "inbox",
              address: "addr-K", domain: "domain", recipient: "reader@example.test",
              sentAt: "2026-08-20T00:00:00Z", archivedAt: archive ? "2026-09-01T00:00:00.500Z" : nil)
    }

    static func marker(_ index: Int) -> String { "<span data-fm-slot=\"\(index)\"></span>" }

    static func envelope(_ target: InlineTarget = target(), count: Int = 1, size: Int = bytes.count,
                         change: [String: Any] = [:], first: [String: Any] = [:]) throws -> Data {
        let slots = (0..<count).map { i -> [String: Any] in
            let key = "ci1.\(expiry).\(i).\(revision)." + String(repeating: "A", count: 43)
            var row: [String: Any] = ["index": i, "slotId": key, "attachmentId": "img-\(i)",
                "contentType": i == 0 ? "image/png" : "image/jpeg", "size": size, "sha256": hash]
            if i == 0 { row.merge(first) { _, new in new } }
            return row
        }
        var body: [String: Any] = ["version": 1, "ownerUserId": target.owner, "entityKind": "inbound",
            "id": target.id, "addressId": target.address, "domainId": target.domain, "folder": target.folder,
            "envelopeRecipient": target.recipient, "sentAt": target.sentAt, "status": "active",
            "archivedAt": target.archivedAt as Any, "revision": revision, "expiresAt": expiry,
            "slots": slots, "html": (0..<count).map(marker).joined()]
        body.merge(change) { _, new in new }
        return try JSONSerialization.data(withJSONObject: ["ok": true, "requestId": "r-1", "data": body])
    }

    static func parsed(_ data: Data, now: Int = expiry - 1) throws -> InlineManifest {
        try InlineManifest(data, target: target(), now: now)
    }
}

@Test func inlineManifestScopeLifetimeAndIdentity() throws {
    let wire = try InlineExample.envelope()
    let now = InlineExample.expiry - 300
    let manifest = try InlineExample.parsed(wire, now: now)
    #expect(manifest.slots.count == 1)
    #expect(manifest.fragment == InlineExample.marker(0))
    let archive = InlineExample.target(archive: true)
    let archived = try InlineExample.envelope(archive)
    let selected = try InlineManifest(archived, target: archive, now: now)
    #expect(selected.target.archivedAt == archive.archivedAt)
    #expect(throws: (any Error).self) { try InlineExample.parsed(archived) }
    for time in [now - 1, InlineExample.expiry, InlineExample.expiry + 1] {
        #expect(throws: (any Error).self) { try InlineExample.parsed(wire, now: time) }
    }
    for change: [String: Any] in [
        ["version": true], ["version": 2], ["ownerUserId": "foreign"], ["addressId": "addr-\u{212a}"],
        ["entityKind": "message"], ["domainId": "other"], ["id": "mail-1"], ["folder": "archive"],
        ["envelopeRecipient": "Reader@example.test"], ["sentAt": "2026-08-20T00:00:01Z"],
        ["archivedAt": "2026-08-21T10:00:00Z"], ["status": "deleted"], ["mime": "extra"],
        ["revision": String(repeating: "b", count: 64)], ["expiresAt": InlineExample.expiry - 1]
    ] {
        let raw = try InlineExample.envelope(change: change)
        #expect(throws: (any Error).self) { try InlineExample.parsed(raw, now: now) }
    }
    let text = String(decoding: wire, as: UTF8.self)
    for (old, new) in [
        (#""ok":true"#, #""ok":1"#), (#""ok":true"#, #""ok":true,"ok":true"#),
        (#""index":0"#, #""index":0,"\u0069ndex":0"#), (#""version":1"#, #""version":1.0"#),
        (#""size":4"#, #""size":4e0"#), (#""requestId":"r-1""#, #""requestId":"\ufeffr-1""#),
        (#""archivedAt":null"#, #""missing":null"#)
    ] {
        let changed = text.replacingOccurrences(of: old, with: new)
        try #require(changed != text)
        #expect(throws: (any Error).self) { try InlineExample.parsed(Data(changed.utf8)) }
    }
    let trailing = Data((text.dropLast() + ",}").utf8)
    #expect(throws: (any Error).self) { try InlineExample.parsed(trailing) }
}

@Test func inlineManifestValidatesEverySlotAndAggregateBounds() throws {
    let mib = 1024 * 1024
    let eight = try InlineExample.parsed(InlineExample.envelope(count: 8, size: mib))
    #expect(eight.slots.map(\.index) == Array(0..<8))
    #expect(eight.slots.last?.contentType == "image/jpeg")
    _ = try InlineExample.parsed(InlineExample.envelope(count: 4, size: 2 * mib))
    for (count, size) in [(0, 1), (1, 0), (9, 1), (1, 2 * mib + 1), (8, mib + 1)] {
        let raw = try InlineExample.envelope(count: count, size: size)
        #expect(throws: (any Error).self) { try InlineExample.parsed(raw) }
    }
    for override: [String: Any] in [
        ["attachmentId": "img-1"], ["attachmentId": "path/item"], ["index": 1], ["index": false],
        ["slotId": eight.slots[1].slotId], ["slotId": "invalid"], ["size": true], ["sha256": "aa"],
        ["sha256": String(repeating: "A", count: 64)], ["contentType": "image/gif"], ["href": "unsafe"]
    ] {
        let raw = try InlineExample.envelope(count: 2, first: override)
        #expect(throws: (any Error).self) { try InlineExample.parsed(raw) }
    }
}

@Test func inlineManifestRequiresExactInertSlotMarkup() throws {
    let one = InlineExample.marker(0), two = InlineExample.marker(1)
    let table = "<table><tr><td colspan=\"2\" rowspan=\"3\">图\(one)</td></tr></table>"
    _ = try InlineExample.parsed(InlineExample.envelope(change: ["html": table]))
    let reordered = try InlineExample.envelope(count: 2, change: ["html": two + one])
    #expect(throws: (any Error).self) { try InlineExample.parsed(reordered) }
    for html in [
        "", two, one + one, "&lt;span data-fm-slot=\"0\"&gt;&lt;/span&gt;",
        "<span data-fm-slot=\"00\"></span>", "<span data-fm-slot=\"0\">x</span>",
        "<span data-fm-slot=\"0\" style=\"display:none\"></span>",
        "<p>\(one)</div>", "<p onclick=\"go()\">\(one)</p>", "<a href=\"https://invalid.test\">\(one)</a>",
        "<script>\(one)</script>", "<img src=\"cid:a\">\(one)", "<style>body{}</style>\(one)",
        "<td rowspan=\"1\" rowspan=\"2\">\(one)</td>", "<td colspan=\"0\">\(one)</td>",
        String(repeating: "<br>", count: 2047) + one,
        String(repeating: "<div>", count: 49) + one + String(repeating: "</div>", count: 49),
        String(repeating: "x", count: 256 * 1024) + one
    ] {
        let raw = try InlineExample.envelope(change: ["html": html])
        #expect(throws: (any Error).self) { try InlineExample.parsed(raw) }
    }
}

@Test func inlineManifestVerifiesSelectedResponseBeforeDecoding() throws {
    let raw = try InlineExample.envelope()
    let doc = try InlineExample.parsed(raw)
    let bytes = InlineExample.bytes
    let headers = [
        "content-type": "image/png", "content-length": "4", "etag": "\"\(InlineExample.hash)\"",
        "content-digest": "sha-256=:\(Data(SHA256.hash(data: bytes)).base64EncodedString()):",
        "cache-control": "private, no-store", "x-content-type-options": "nosniff",
        "content-security-policy": "default-src 'none'; sandbox", "referrer-policy": "no-referrer",
        "cross-origin-resource-policy": "same-origin", "x-inline-index": "0",
        "x-inline-revision": InlineExample.revision, "x-inline-width": "4096", "x-inline-height": "1024"
    ]
    let dimensions = try doc.verify(bytes, headers: headers, index: 0)
    #expect(dimensions.width == 4096 && dimensions.height == 1024)
    for key in headers.keys {
        var missing = headers
        missing[key] = nil
        #expect(throws: (any Error).self) { try doc.verify(bytes, headers: missing, index: 0) }
    }
    for (key, value) in ["content-range": "bytes 0-3/8", "content-encoding": "gzip",
                         "content-type": "image/jpeg", "content-length": "04", "x-inline-index": "1",
                         "x-inline-width": "4097", "x-inline-height": "1025", "x-inline-revision": "other",
                         "content-digest": "wrong", "etag": "wrong"] {
        var changed = headers
        changed[key] = value
        #expect(throws: (any Error).self) { try doc.verify(bytes, headers: changed, index: 0) }
    }
    for bad in [bytes.dropLast(), bytes + Data([5]), Data([4, 3, 2, 1])] {
        #expect(throws: (any Error).self) { try doc.verify(bad, headers: headers, index: 0) }
    }
    #expect(throws: (any Error).self) { try doc.verify(bytes, headers: headers, index: 1) }
}
#endif
