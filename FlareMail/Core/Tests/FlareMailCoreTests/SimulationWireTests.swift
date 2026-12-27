#if DEBUG && FLAREMAIL_DRAFT_SIMULATION && FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE && !FLAREMAIL_INTERNAL_OUTBOUND && (targetEnvironment(simulator) || os(macOS))
import Foundation
import Testing
@testable import FlareMailCore

// Schema 51, f45d9f5b, synthetic vector in docs/API.md and draft.integration.test.ts.
private let op = "confirmed-v1.12345678-1234-4abc-8def-123456789abc"
private let previewHash = "787e617c9f97fc720ab9f519fa9a36f6bce363913ceda5356fa310e4859312e3"
private let requestHash = "c1219a41c8fd7fda8b757b71f3bff6e98e7c4e0abab779142a476891577dc63c"
private let request = #"{"ownerUserId":"owner","target":{"entityKind":"draft","id":"d1","folder":"drafts","addressId":"a1","domainId":"zone"},"operationId":"confirmed-v1.12345678-1234-4abc-8def-123456789abc","revision":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","expectedUpdatedAt":"2026-08-10T00:00:00.000Z","bodyRevision":null,"attachmentRevision":1,"attachmentIds":["f1"],"bcc":[{"name":"","email":"hidden@example.test"}],"confirm":true,"previewSha256":"787e617c9f97fc720ab9f519fa9a36f6bce363913ceda5356fa310e4859312e3"}"#
private let preview = #"""
{"ok":true,"requestId":"fake","data":{"preview":{
"version":1,"simulation":true,"entityKind":"draft","folder":"drafts",
"ownerUserId":"owner","operationId":"\#(op)","id":"d1","addressId":"a1","domainId":"zone",
"revision":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
"identityRevision":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
"from":{"name":"Ada","email":"ada@example.test"},"to":[{"name":"李🙂","email":"to@example.test"}],
"cc":[],"replyTo":[{"name":"Team","email":"team@example.test"}],"bccCount":1,
"subject":"A/B","text":"e\u0301\r\n内容\n\n署名","messageId":"<\#(op)@example.test>",
"inReplyTo":null,"references":null,
"attachments":[{"id":"f1","filename":"附件.bin","contentType":"application/octet-stream","size":2,
"sha256":"06eb7d6a69ee19e5fbdf749018d3d2abfa04bcbd1365db312eb86dc7169389b8"}],
"previewSha256":"\#(previewHash)"}}}
"""#
private let receipt = #"""
{"ok":true,"requestId":"fake","data":{"operation":{
"version":1,"simulation":true,"entityKind":"draft","folder":"drafts","action":"send","ownerUserId":"owner",
"id":"d1","messageId":"d1","operationId":"\#(op)","requestSha256":"\#(requestHash)","previewSha256":"\#(previewHash)",
"claimedAt":"2026-08-10T00:00:00.001Z","completedAt":"2026-08-10T00:00:00.003Z",
"outcome":"accepted","retryAllowed":false}}}
"""#
private let hidden = [Composition.Person(email: "hidden@example.test")]
private let attachment = Composition.File(id: "f1", filename: "附件.bin", contentType: "application/octet-stream",
    sha256: "06eb7d6a69ee19e5fbdf749018d3d2abfa04bcbd1365db312eb86dc7169389b8", size: 2)

private func draft(body: String = " \u{feff}e\u{301}\r\n内容 \n", subject: String = " A/B ",
                   hasBcc: Bool? = true, cc: [Composition.Person] = [], files: [Composition.File] = [attachment],
                   receiving: Bool = true, archived: String? = nil) -> Composition.Selection {
    let from = Composition.Identity(addressId: "a1", domainId: "zone", name: "Ada", email: "ada@example.test",
                                    canSend: true, canReceive: false)
    let reply = Composition.Identity(addressId: "a2", domainId: "zone", name: "Team", email: "team@example.test",
                                     canSend: false, canReceive: receiving)
    return Composition.Selection(version: 1,
        target: .init(entityKind: "draft", id: "d1", folder: "drafts", addressId: "a1", domainId: "zone"),
        ownerUserId: "owner", revision: String(repeating: "a", count: 64), archivedAt: archived,
        updatedAt: "2026-08-10T00:00:00.000Z", bodyRevision: nil, attachmentRevision: 1,
        subject: subject, body: body, options: [from, reply], from: from, to: [.init(name: "李🙂", email: "to@example.test")],
        cc: cc, replyTo: [.init(name: "Team", email: "team@example.test")], hasBcc: hasBcc, attachments: files)
}

private func command() throws -> SimulationCommand {
    try SimulationCommand(selection: draft(), bcc: hidden, operation: op)
}

@Test func simulationPublishedBytesAndMinimalProof() throws {
    let input = try command()
    let fields = try checkedWireObject(input.preflight)
    #expect(Set(fields.keys) == ["ownerUserId","operationId","target","revision","expectedUpdatedAt","bodyRevision",
                                 "attachmentRevision","attachmentIds","bcc"])
    #expect(fields["bodyRevision"] is NSNull)
    let review = try input.review(Data(preview.utf8))
    #expect(review.bytes == Data(request.utf8))
    #expect(review.proof.previewHash == previewHash)
    #expect(review.proof.hash == requestHash)
    #expect(CreateProof.sum(review.bytes + Data([32])) != requestHash)
    #expect(review.bcc == hidden && review.attachments == [attachment])
    #expect(review.subject == "A/B" && review.replyTo.first?.name == "Team")
    #expect(review.text.utf8.elementsEqual("e\u{301}\r\n内容\n\n署名".utf8))
    let record = try JSONEncoder().encode(review.proof)
    #expect(try SimulationProof.decodeStored(record) == review.proof)
    #expect(try Set(checkedWireObject(record).keys) == ["operation","hash","draftID","previewHash","owner","addressID","domainID"])
    for extra in [#""bcc":[],"#, #""operation":"other","#, #""preview\u0048ash":"other","#] {
        let corrupt = Data(("{"+extra).utf8) + record.dropFirst()
        #expect(throws: (any Error).self) { try SimulationProof.decodeStored(corrupt) }
    }
}

@Test func simulationReplyThreadWithoutBccOrSignature() throws {
    let selection = draft(hasBcc: false, cc: [.init(name: "Copy", email: "copy@example.test")])
    let input = try SimulationCommand(selection: selection, bcc: [], operation: op)
    let wire = preview.replacingOccurrences(of: #""bccCount":1"#, with: #""bccCount":0"#)
        .replacingOccurrences(of: #""cc":[]"#, with: #""cc":[{"name":"Copy","email":"copy@example.test"}]"#)
        .replacingOccurrences(of: #"\n\n署名"#, with: "")
        .replacingOccurrences(of: #""inReplyTo":null,"references":null"#,
                              with: #""inReplyTo":"<direct@example.test>","references":"<earlier@example.test> <direct@example.test>""#)
        .replacingOccurrences(of: previewHash, with: "8cacb116967118ef1cf1d5ed59483f67aba67c8eb5a97e5c48387aafc2ccacec")
    let result = try input.review(Data(wire.utf8))
    #expect(result.bcc.isEmpty && result.cc == selection.cc)
    #expect(result.inReplyTo == "<direct@example.test>")
    #expect(result.references == "<earlier@example.test> <direct@example.test>")
}

@Test func simulationRejectsUnverifiedSelectionsAndBlindCopies() throws {
    let invalid = [
        draft(body: " \r\n "), draft(subject: " "), draft(subject: String(repeating: "信", count: 333)),
        draft(body: String(repeating: "a", count: 1_048_577)), draft(hasBcc: nil), draft(hasBcc: false),
        draft(files: [attachment, attachment]), draft(receiving: false), draft(archived: "2026-08-10T00:00:00Z")
    ]
    for selection in invalid {
        #expect(throws: (any Error).self) { try SimulationCommand(selection: selection, bcc: hidden) }
    }
    for bcc: [Composition.Person] in [[], [.init(email: "to@example.test")], [.init(email: "Upper@example.test")],
        Array(repeating: hidden[0], count: 50), [.init(name: "Ada\nBcc", email: "hidden@example.test")]] {
        #expect(throws: (any Error).self) { try SimulationCommand(selection: draft(), bcc: bcc) }
    }
    for bad in [op.uppercased(), op + "\n", op.replacingOccurrences(of: "4abc", with: "5abc")] {
        #expect(throws: (any Error).self) { try SimulationCommand(selection: draft(), bcc: hidden, operation: bad) }
    }
    let other = try SimulationCommand(selection: draft(), bcc: [.init(email: "other@example.test")], operation: op)
    #expect(throws: (any Error).self) { try other.review(Data(preview.utf8)) }
    let a = try SimulationCommand(selection: draft(), bcc: hidden)
    let b = try SimulationCommand(selection: draft(), bcc: hidden)
    #expect(a.preflight != b.preflight)
}

@Test func simulationRejectsAmbiguousOrChangedPreviews() throws {
    let input = try command()
    let corruptions = [
        (#""ok":true"#, #""ok":1"#), (#""simulation":true"#, #""simulation":false"#),
        (#""version":1"#, #""version":true"#), (#""version":1"#, #""version":1.0"#),
        (#""bccCount":1"#, #""bccCount":true"#), (#""bccCount":1"#, #""bccCount":1,"bcc":[]"#),
        (#""name":"Ada""#, #""name":"Ada","na\u006de":"Ada""#), (#""name":"Team""#, #""name":"Team","id":"a2""#),
        (#""size":2"#, #""size":2,"extra":null"#), (#""size":2"#, #""size":2,"#),
        ("owner\"", "foreign\""), ("a1\"", "a2\""), ("zone", "other"), ("d1\"", "d2\""),
        ("drafts", "inbox"), ("附件.bin", "附件.txt"), ("f1\"", "f2\""), ("to@example.test", "alt@example.test"),
        ("Team", "Alias"), ("bbbbbbbb", "cccccccc"), (previewHash, requestHash),
        (#"\r\n"#, #"\n"#), ("署名", "其他"), ("A/B", "A/C"), (op, op.replacingOccurrences(of: "1234", with: "1122"))
    ]
    for (before, after) in corruptions {
        let data = Data(preview.replacingOccurrences(of: before, with: after).utf8)
        #expect(data != Data(preview.utf8))
        #expect(throws: (any Error).self) { try input.review(data) }
    }
    // Recomputed, matching digests must not override a body or thread mismatch.
    for (before, after, replacement) in [
        (#"e\u0301"#, "é", "2684442a4fbc21c42e4b196300c716bcf0d35e119e68c4ce969ac6317cf0938d"),
        ("署名", " 署名", "a0f105221feb70fc17acb718bcb33e52f790e10b7b20252a0c52266e99d427f6"),
        (#""inReplyTo":null"#, #""inReplyTo":"<Mixed@example.test>""#, "092ec49e6deefdbfbb70d130a948039dc2cf0278cd32d96963723fc05f69e2e8"),
        (#""references":null"#, #""references":"<direct@example.test>""#, "72c814ecd91c6e31e44c6c4004dea072a5fdb91a10b755d3cb7c7ecca0254436")
    ] {
        let modified = preview.replacingOccurrences(of: before, with: after).replacingOccurrences(of: previewHash, with: replacement)
        #expect(throws: (any Error).self) { try input.review(Data(modified.utf8)) }
    }
}

@Test func simulationReceiptOnlyRecognizesBoundOutcomes() throws {
    let proof = try command().review(Data(preview.utf8)).proof
    for expected: SimulationOutcome in [.accepted, .rejected, .stopped, .unknown] {
        var wire = receipt.replacingOccurrences(of: "accepted", with: expected.rawValue)
        if expected == .unknown { wire = wire.replacingOccurrences(of: #""2026-08-10T00:00:00.003Z""#, with: "null") }
        #expect(try proof.receipt(Data(wire.utf8)) == expected)
    }
    for (before, after) in [
        ("accepted", "delivered"), ("accepted", "unknown"), ("003Z", "000Z"), ("08-10", "02-31"),
        ("001Z", "001+00:00"), (#""2026-08-10T00:00:00.003Z""#, "null"), ("owner\"", "other\""),
        ("drafts", "sent"), ("send", "create"), (op, op.uppercased()), (requestHash, previewHash),
        (previewHash, requestHash), (#""messageId":"d1""#, #""messageId":"d2""#), (#""id":"d1""#, #""id":"d2""#),
        (#""simulation":true"#, #""simulation":1"#), (#""simulation":true,"#, ""),
        (#""retryAllowed":false"#, #""retryAllowed":true"#), (#""retryAllowed":false"#, #""retryAllowed":0"#),
        (#""retryAllowed":false"#, #""retryAllowed":true,"retryAllowed":false"#),
        (#""version":1"#, #""version":1,"expiresAt":86400"#), (#""version":1"#, #""version":true"#)
    ] {
        let modified = receipt.replacingOccurrences(of: before, with: after)
        #expect(modified != receipt)
        #expect(throws: (any Error).self) { try proof.receipt(Data(modified.utf8)) }
    }
}
#endif
