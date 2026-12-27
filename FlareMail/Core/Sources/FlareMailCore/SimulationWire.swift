#if DEBUG && FLAREMAIL_DRAFT_SIMULATION && FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE && !FLAREMAIL_INTERNAL_OUTBOUND && (targetEnvironment(simulator) || os(macOS))
import Foundation

private typealias Object = [String: Any]
private typealias Person = Composition.Person
private let invalid = PREPasswordSession.Failure.invalidResponse

private func same(_ value: Any?, _ expected: String) -> Bool {
    (value as? String)?.utf8.elementsEqual(expected.utf8) == true
}

private func identifier(_ value: String) -> Bool {
    value.utf8.allSatisfy { $0 < 128 } && value.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil
}

private func digest(_ value: String) -> Bool {
    value.wholeMatch(of: #/[0-9a-f]{64}/#) != nil
}

private func validOperation(_ value: String) -> Bool {
    value.wholeMatch(of: #/confirmed-v1\.[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/#) != nil
}

private func flag(_ value: Any?, _ expected: Bool) -> Bool {
    guard let n = value as? NSNumber else { return false }
    return CFGetTypeID(n) == CFBooleanGetTypeID() && n.boolValue == expected
}

private func count(_ value: Any?, _ expected: Int) -> Bool {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
          !["f","d"].contains(String(cString: n.objCType)) else { return false }
    return n == NSNumber(value: expected)
}

private func strictObject(_ bytes: Data, limit: Int) throws -> Object {
    guard !bytes.starts(with: [0xef, 0xbb, 0xbf]) else { throw invalid }
    let root = try checkedWireObject(bytes, limit: limit)
    // Foundation accepts a trailing comma. Reject it even in nested arrays.
    var quoted = false, escaped = false, comma = false
    for byte in bytes {
        if escaped { escaped = false }
        else if quoted && byte == 92 { escaped = true }
        else if byte == 34 { quoted.toggle(); comma = false }
        else if !quoted && byte > 32 {
            if comma && (byte == 93 || byte == 125) { throw invalid }
            comma = byte == 44
        }
    }
    return root
}

private func payload(_ data: Data, key: String, limit: Int) throws -> Object {
    let root = try strictObject(data, limit: limit)
    guard Set(root.keys) == ["requestId","ok","data"], flag(root["ok"], true),
          identifier(root["requestId"] as? String ?? ""),
          let content = root["data"] as? Object, content.count == 1, let row = content[key] as? Object,
          count(row["version"], 1), flag(row["simulation"], true),
          same(row["entityKind"], "draft"), same(row["folder"], "drafts") else { throw invalid }
    return row
}

// String.trim() in the upstream composer includes BOM but not U+0085.
private func trimmed(_ value: String) -> String {
    let whitespace = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}"))
        .subtracting(CharacterSet(charactersIn: "\u{0085}\u{200b}"))
    return value.trimmingCharacters(in: whitespace)
}

private func matches(_ value: Any?, _ expected: Person) -> Bool {
    guard let pair = value as? [String:String], pair.count == 2 else { return false }
    return same(pair["name"], expected.name) && same(pair["email"], expected.email)
}

private func matches(_ value: Any?, _ expected: [Person]) -> Bool {
    guard let people = value as? [Object], people.count == expected.count else { return false }
    return zip(people, expected).allSatisfy { matches($0, $1) }
}

private func matches(_ value: Any?, _ expected: [Composition.File]) -> Bool {
    guard let rows = value as? [Object], rows.count == expected.count else { return false }
    return zip(rows, expected).allSatisfy { row, file in
        row.count == 5 && same(row["id"], file.id) && same(row["filename"], file.filename) &&
        same(row["contentType"], file.contentType) && count(row["size"], file.size) && same(row["sha256"], file.sha256)
    }
}

private func validText(_ text: String, body: String) -> Bool {
    guard text.utf8.count <= 1024 * 1024, !text.utf8.contains(0),
          text.utf8.starts(with: body.utf8) else { return false }
    let tail = text.utf8.dropFirst(body.utf8.count)
    if !tail.isEmpty {
        guard tail.starts(with: [10,10]), (3...16_386).contains(tail.count),
              let signature = String(bytes: tail.dropFirst(2), encoding: .utf8),
              same(signature, trimmed(signature)) else { return false }
    }
    // UTF-8 size of the canonical JSON body object, including JSON string escaping.
    var size = #"{"version":1,"textBody":"","htmlBody":""}"#.utf8.count
    for byte in text.utf8 {
        switch byte {
        case 8, 9, 10, 12, 13, 34, 92: size += 2
        case 0...31: size += 6
        default: size += 1
        }
    }
    return size <= 2 * 1024 * 1024
}

private func thread(_ value: Any?, multiple: Bool) throws -> String? {
    if value is NSNull { return nil }
    guard let raw = value as? String, raw.utf8.count <= 16_384, raw.utf8.allSatisfy({ $0 < 128 }) else { throw invalid }
    let ids = raw.components(separatedBy: " ")
    guard multiple || ids.count == 1, Set(ids).count == ids.count,
          ids.allSatisfy({ $0.wholeMatch(of: #/<[a-z0-9_+%!-]+(?:\.[a-z0-9_+%!-]+)*@[a-z0-9-]+(?:\.[a-z0-9-]+)*>/#) != nil })
    else { throw invalid }
    return raw
}

public struct SimulationReview: Identifiable, Sendable {
    public let id = UUID()
    public let from: Composition.Person
    public let to, cc, bcc, replyTo: [Composition.Person]
    public let subject, text, messageId: String
    public let inReplyTo, references: String?
    public let attachments: [Composition.File]
    let bytes: Data
    let proof: SimulationProof
}

// The caller supplies a fresh selection already checked against the current directory.
struct SimulationCommand: Sendable {
    private let selection: Composition.Selection
    private let operation: String
    private let to, cc, bcc, replyTo: [Person]
    let preflight: Data

    init(selection: Composition.Selection, bcc: [Composition.Person],
         operation: String = "confirmed-v1." + UUID().uuidString.lowercased()) throws {
        let t = selection.target, from = selection.from, files = selection.attachments
        guard selection.version == 1, selection.isDraft, t.valid, selection.archivedAt == nil,
              identifier(selection.ownerUserId), digest(selection.revision), validOperation(operation),
              let updated = selection.updatedAt, MailSummaryTimestamp.parse(updated) != nil,
              let number = selection.attachmentRevision, (0...9_007_199_254_740_991).contains(number),
              selection.bodyRevision.map(identifier) ?? true, selection.parent == nil,
              from.canSend, from.addressId == t.addressId, from.domainId == t.domainId,
              Person(name: from.name, email: from.email).valid,
              let options = selection.options, options.contains(where: { $0 == from && same($0.name, from.name) }),
              let to = selection.to, !to.isEmpty, let cc = selection.cc, let reply = selection.replyTo,
              reply.count <= 1, reply.allSatisfy({ person in
                  options.contains { $0.canReceive && same($0.name, person.name) && same($0.email, person.email) }
              }), selection.hasBcc == !bcc.isEmpty, [to, cc, bcc, reply].allSatisfy(Person.check),
              Person.unique(to + cc + bcc), selection.subject.utf8.count <= 998, !trimmed(selection.subject).isEmpty,
              selection.subject.rangeOfCharacter(from: .controlCharacters) == nil,
              let body = selection.body, !trimmed(body).isEmpty, !body.utf8.contains(0), body.utf8.count <= 1024 * 1024,
              DraftAttachments.supported(selection) else { throw invalid }

        // Fixed member order for the published schema-51 request vector. JSONEncoder
        // escapes each nonliteral string. Keep the exact bytes for confirmation.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        func quote(_ s: String) throws -> String { String(decoding: try encoder.encode(s), as: UTF8.self) }
        let ids = try files.map { try quote($0.id) }.joined(separator: ",")
        let blind = try bcc.map { try "{\"name\":\(quote($0.name)),\"email\":\(quote($0.email))}" }.joined(separator: ",")
        let pointer = try selection.bodyRevision.map(quote) ?? "null"
        let target = try "{\"entityKind\":\"draft\",\"id\":\(quote(t.id)),\"folder\":\"drafts\"," +
            "\"addressId\":\(quote(t.addressId)),\"domainId\":\(quote(t.domainId))}"
        let prefix = try "{\"ownerUserId\":\(quote(selection.ownerUserId)),\"target\":\(target)," +
            "\"operationId\":\(quote(operation)),\"revision\":\(quote(selection.revision))," +
            "\"expectedUpdatedAt\":\(quote(updated)),\"bodyRevision\":\(pointer)," +
            "\"attachmentRevision\":\(number),\"attachmentIds\":[\(ids)],\"bcc\":[\(blind)]}"
        preflight = Data(prefix.utf8)
        guard preflight.count <= 32_768 else { throw invalid }
        self.selection = selection
        self.operation = operation
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.replyTo = reply
    }

    func review(_ data: Data) throws -> SimulationReview {
        let p = try payload(data, key: "preview", limit: 3 * 1024 * 1024)
        let t = selection.target, sender = selection.from
        let from = Person(name: sender.name, email: sender.email)
        guard Set(p.keys) == ["version","simulation","ownerUserId","entityKind","id","folder","addressId","domainId",
            "revision","identityRevision","operationId","from","to","cc","bccCount","replyTo","subject","text",
            "messageId","inReplyTo","references","attachments","previewSha256"],
            same(p["ownerUserId"], selection.ownerUserId), same(p["operationId"], operation), same(p["id"], t.id),
            same(p["addressId"], t.addressId), same(p["domainId"], t.domainId), same(p["revision"], selection.revision),
            let identity = p["identityRevision"] as? String, digest(identity),
            matches(p["from"], from), matches(p["to"], to), matches(p["cc"], cc), matches(p["replyTo"], replyTo),
            count(p["bccCount"], bcc.count), matches(p["attachments"], selection.attachments),
            let subject = p["subject"] as? String, same(subject, trimmed(selection.subject)),
            let body = selection.body, let text = p["text"] as? String, validText(text, body: trimmed(body)),
            let domain = sender.email.split(separator: "@").last, let message = p["messageId"] as? String,
            same(message, "<\(operation)@\(domain)>") else { throw invalid }
        let parent = try thread(p["inReplyTo"], multiple: false)
        let refs = try thread(p["references"], multiple: true)
        guard parent != nil || refs == nil else { throw invalid }

        // The identity revision, thread and signature are server facts absent
        // from selection. Bind the exact displayed bytes, including local Bcc.
        var frames = Data()
        func append(_ value: String?) {
            guard let value else { frames.append(contentsOf: "-:".utf8); return }
            frames.append(contentsOf: "\(value.utf8.count):".utf8)
            frames.append(contentsOf: value.utf8)
        }
        for field in ["flaremail-confirmed-fake-v1",selection.ownerUserId,operation,"draft",t.id,"drafts",
                      t.addressId,t.domainId,selection.revision,identity,from.name,from.email] { append(field) }
        for role in [to, cc, bcc, replyTo] {
            append(String(role.count))
            for person in role { append(person.name); append(person.email) }
        }
        append(subject)
        append(text)
        append(message)
        append(parent)
        append(refs)
        append(String(selection.attachments.count))
        for file in selection.attachments {
            for field in [file.id,file.filename,file.contentType,String(file.size),file.sha256] { append(field) }
        }
        let preview = CreateProof.sum(frames)
        guard same(p["previewSha256"], preview) else { throw invalid }
        var bytes = Data(preflight.dropLast())
        bytes.append(contentsOf: ",\"confirm\":true,\"previewSha256\":\"\(preview)\"}".utf8)
        let proof = SimulationProof(operation: operation, hash: CreateProof.sum(bytes), draftID: t.id,
                                    previewHash: preview, owner: selection.ownerUserId,
                                    addressID: t.addressId, domainID: t.domainId)
        guard bytes.count <= 32_768, proof.valid else { throw invalid }
        return SimulationReview(from: from, to: to, cc: cc, bcc: bcc, replyTo: replyTo, subject: subject, text: text,
                                messageId: message, inReplyTo: parent, references: refs, attachments: selection.attachments,
                                bytes: bytes, proof: proof)
    }
}

public enum SimulationOutcome: String, Sendable { case accepted, unknown, rejected, stopped }

struct SimulationProof: LedgerProof {
    static let namespace = "DraftSimulationReceipt-v1"
    static let fixture = "--draft-simulation"
    let operation, hash, draftID, previewHash, owner, addressID, domainID: String

    var valid: Bool {
        validOperation(operation) && digest(hash) && digest(previewHash) && identifier(owner) &&
        Organization.Target(entityKind: "draft", id: draftID, folder: "drafts", addressId: addressID, domainId: domainID).valid
    }

    static func decodeStored(_ data: Data) throws -> Self {
        let fields = try strictObject(data, limit: 4096)
        guard Set(fields.keys) == ["operation","hash","draftID","previewHash","owner","addressID","domainID"]
        else { throw invalid }
        let proof = try JSONDecoder().decode(Self.self, from: data)
        guard proof.valid else { throw invalid }
        return proof
    }

    func receipt(_ data: Data) throws -> SimulationOutcome {
        let r = try payload(data, key: "operation", limit: 16 * 1024)
        func utc(_ value: Any?) -> Date? {
            guard let date = value as? String, date.utf8.count == 24, date.utf8.last == 90 else { return nil }
            return MailSummaryTimestamp.parse(date)
        }
        guard valid, Set(r.keys) == ["version","action","simulation","ownerUserId","entityKind","folder","id",
            "operationId","requestSha256","previewSha256","outcome","claimedAt","completedAt","messageId","retryAllowed"],
            same(r["action"], "send"), flag(r["retryAllowed"], false), same(r["ownerUserId"], owner),
            same(r["id"], draftID), same(r["messageId"], draftID), same(r["operationId"], operation),
            same(r["requestSha256"], hash), same(r["previewSha256"], previewHash),
            let claimed = utc(r["claimedAt"]), let raw = r["outcome"] as? String,
            let outcome = SimulationOutcome(rawValue: raw) else { throw invalid }
        if outcome == .unknown {
            guard r["completedAt"] is NSNull else { throw invalid }
        } else {
            guard let completed = utc(r["completedAt"]), completed >= claimed else { throw invalid }
        }
        return outcome
    }
}
#endif
