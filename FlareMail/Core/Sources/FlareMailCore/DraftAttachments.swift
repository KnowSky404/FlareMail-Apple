#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

private let invalidFile = PREPasswordSession.Failure.invalidResponse
private func token(_ value: String) -> Bool {
    value.utf8.allSatisfy { $0 < 128 } && value.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil
}

public struct DraftAttachments: Sendable {
    public enum Phase: Sendable { case idle, loading, ready, importing, review, saving, unknown, confirmed, blocked, empty }
    public enum Action: String, Codable, Sendable { case add, rename, remove }
    public let id = UUID()
    public internal(set) var phase = Phase.idle
    public internal(set) var review: Review?
    public internal(set) var current: Bool?
    public internal(set) var invalid = false
    public var draftID: String? { source?.target.id ?? proof?.draftID }
    public var subject: String? { source?.subject }
    public var sender: String? { source?.option.name }
    public var files: [Composition.File] { draft?.attachments ?? [] }
    public var canAdd: Bool { files.count < 10 }
    public var mayReselect: Bool { adoptedEditorWindow == nil && source != nil && receipt != nil }
    public var pendingAction: Action? { proof?.action }
    var source: Composition.Source?
    var draft: Composition.Selection?
    var proof: FileProof?
    var receipt: FileProof.Receipt?
    var epoch = UUID()
    var stamp = UUID()
    var editScope: UUID?
    var owner: String?
    var adoptedEditorWindow: UUID?
    var pendingReadback: DraftAttachmentReadback?
    public internal(set) var adoptedDidChange = false

    static func safeName(_ s: String) -> Bool {
        (1...255).contains(s.utf8.count) && s.utf16.count <= 255 &&
        s.utf8.elementsEqual(s.precomposedStringWithCompatibilityMapping.utf8) &&
        s.utf8.first != 46 && s.utf8.first != 95 &&
        s.utf8.elementsEqual(s.trimmingCharacters(in:.whitespacesAndNewlines).utf8) &&
        !s.unicodeScalars.contains { [.control,.format,.surrogate,.lineSeparator,.paragraphSeparator].contains($0.properties.generalCategory) ||
            "\\/<>:\"|?*".unicodeScalars.contains($0) }
    }

    static func mime(_ value: String) -> Bool {
        value.utf8.count <= 127 && value.utf8.allSatisfy { $0 < 128 } &&
        value.wholeMatch(of: #/[a-z0-9!#$&^_.+-]+\/[a-z0-9!#$&^_.+-]+/#) != nil
    }

    static func supported(_ draft: Composition.Selection) -> Bool {
        guard draft.isDraft, draft.target.valid, draft.archivedAt == nil,
              let count = draft.attachmentRevision, (0..<9_007_199_254_740_991).contains(count),
              draft.attachments.count <= 10, Set(draft.attachments.map(\.id)).count == draft.attachments.count,
              draft.attachments.allSatisfy({ $0.valid && safeName($0.filename) && mime($0.contentType) })
        else { return false }
        return draft.attachments.reduce(0) { $0 + $1.size } <= 12*1024*1024
    }

    enum Change {
        case add(String,String,Data), rename(String,String), remove(String)
    }

    public struct Review: Identifiable, Sendable {
        public let id = UUID()
        public let action: Action
        public let filename, contentType, sha256: String
        public let size: Int
        public let original: Composition.File?
        let frame: Data
        let proof: FileProof

        init(_ draft: Composition.Selection, change: Change, key: String, operation: String) throws {
            guard supported(draft), let previous = draft.updatedAt, let counter = draft.attachmentRevision
            else { throw invalidFile }
            var payload = Data()
            var command: [String:Any]
            switch change {
            case .add(let name,let type,let data):
                guard safeName(name), mime(type), data.count <= 8*1024*1024, draft.attachments.count < 10,
                      draft.attachments.reduce(data.count,{ $0 + $1.size }) <= 12*1024*1024 else { throw invalidFile }
                action = .add
                original = nil
                filename = name
                size = data.count
                contentType = type
                sha256 = CreateProof.sum(data)
                payload = data
                command = ["filename":name,"contentType":type,"size":size,"sha256":sha256]
            case .remove(let id), .rename(let id,_):
                guard token(id), let file = draft.attachments.first(where:{ $0.id.utf8.elementsEqual(id.utf8) })
                else { throw invalidFile }
                original = file
                contentType = file.contentType
                size = file.size
                sha256 = file.sha256
                command = ["attachmentId":id]
                if case .rename(_,let name) = change {
                    guard safeName(name), !name.utf8.elementsEqual(file.filename.utf8) else { throw invalidFile }
                    action = .rename
                    filename = name
                    command["filename"] = name
                } else {
                    action = .remove
                    filename = file.filename
                }
            }
            command["action"] = action.rawValue
            let pins = draft.attachments.map { file -> [String:Any] in
                ["id":file.id,"filename":file.filename,"contentType":file.contentType,"size":file.size,"sha256":file.sha256]
            }
            let metadata: [String:Any] = ["ownerUserId":draft.ownerUserId,"target":draft.target.fields,
                "operationId":operation,"revision":draft.revision,"expectedUpdatedAt":previous,
                "bodyRevision":draft.bodyRevision as Any? ?? NSNull(),"attachmentRevision":counter,
                "attachments":pins,"change":command]
            let json = try JSONSerialization.data(withJSONObject:metadata,options:[.sortedKeys,.withoutEscapingSlashes])
            guard json.count <= 16_384 else { throw invalidFile }
            var length = UInt32(json.count).bigEndian
            var bytes = withUnsafeBytes(of:&length) { Data($0) }
            bytes.append(json)
            bytes.append(payload)
            frame = bytes
            proof = FileProof(scope:key,operation:operation,hash:CreateProof.sum(bytes),draftID:draft.reference,
                action:action,attachmentID:original?.id ?? "",previous:previous,body:draft.bodyRevision ?? "",counter:counter)
            guard proof.current else { throw invalidFile }
        }
    }
}

struct FileProof: LedgerProof {
    static let namespace = "DraftFileReceipt-v1"
    static let fixture = "--fixture-composition"
    let scope, operation, hash, draftID: String
    let action: DraftAttachments.Action
    let attachmentID, previous, body: String
    let counter: Int
    // Only the opaque digest of the copy source proof survives interruption.
    // Older binary file markers keep their exact original stored shape.
    let copySource: String?

    init(scope: String,operation: String,hash: String,draftID: String,action: DraftAttachments.Action,
         attachmentID: String,previous: String,body: String,counter: Int,copySource: String? = nil) {
        self.scope = scope; self.operation = operation; self.hash = hash; self.draftID = draftID
        self.action = action; self.attachmentID = attachmentID; self.previous = previous; self.body = body
        self.counter = counter; self.copySource = copySource
    }

    static func decodeStored(_ data: Data) throws -> Self {
        let record = try strictWireObject(data,limit:4096)
        var keys: Set<String> = ["scope","operation","hash","draftID","action","attachmentID","previous","body","counter"]
        if let source = record["copySource"] {
            guard let digest = source as? String, ExportSource.checksum(digest) else { throw invalidFile }
            keys.insert("copySource")
        }
        guard Set(record.keys) == keys else { throw invalidFile }
        return try JSONDecoder().decode(Self.self,from:data)
    }

    var issued: Int { Int(operation.prefix(10)) ?? 0 }
    var valid: Bool {
        CreateProof(operation:operation,hash:hash).valid && scope.wholeMatch(of:#/[a-f0-9]{64}/#) != nil &&
        draftID.utf8.allSatisfy { $0 < 128 } && draftID.wholeMatch(of:#/[a-zA-Z0-9:._-]{1,256}/#) != nil &&
        !draftID.lowercased().hasPrefix("email:") && (body.isEmpty || token(body)) &&
        MailSummaryTimestamp.parse(previous) != nil && (0..<9_007_199_254_740_991).contains(counter) &&
        (action == .add ? attachmentID.isEmpty : token(attachmentID)) &&
        (copySource.map({ action == .add && ExportSource.checksum($0) }) ?? true)
    }
    var current: Bool { valid && CreateProof(operation:operation,hash:hash).current }

    struct Receipt: Decodable, Sendable {
        let version, expiresAt, attachmentRevision: Int
        let outcome, ownerUserId, entityKind, folder, id, operationId, requestSha256, action, attachmentId, updatedAt: String
        let bodyRevision: String?
    }

    func confirm(_ bytes: Data, owner: String) throws -> Receipt {
        let root = try copySource == nil ? checkedWireObject(bytes,limit:16_384) : strictWireObject(bytes,limit:16_384)
        guard current, Set(root.keys) == ["ok","requestId","data"],
              let ok = root["ok"] as? NSNumber, CFGetTypeID(ok) == CFBooleanGetTypeID(), ok.boolValue,
              token(root["requestId"] as? String ?? ""), let data = root["data"] as? [String:Any], data.count == 1,
              let row = data["operation"] as? [String:Any], Set(row.keys) == ["version","outcome","ownerUserId",
                "entityKind","folder","id","operationId","requestSha256","action","attachmentId","updatedAt",
                "bodyRevision","attachmentRevision","expiresAt"] else { throw invalidFile }
        let r: Receipt
        if copySource != nil {
            struct Envelope: Decodable {
                struct Payload: Decodable { let operation: Receipt }
                let ok: Bool
                let requestId: String
                let data: Payload
            }
            let original = try JSONDecoder().decode(Envelope.self,from:bytes)
            guard original.ok, token(original.requestId) else { throw invalidFile }
            r = original.data.operation
        } else {
            r = try JSONDecoder().decode(Receipt.self,from:JSONSerialization.data(withJSONObject:row))
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions.insert(.withFractionalSeconds)
        guard r.version == 1, r.outcome == "committed", r.ownerUserId.utf8.elementsEqual(owner.utf8),
              r.entityKind == "draft", r.folder == "drafts", r.id.utf8.elementsEqual(draftID.utf8),
              r.operationId.utf8.elementsEqual(operation.utf8), r.requestSha256.utf8.elementsEqual(hash.utf8),
              r.action == action.rawValue, r.expiresAt == issued+86400, r.attachmentRevision == counter+1,
              r.bodyRevision.map({ $0.utf8.elementsEqual(body.utf8) && !body.isEmpty }) ?? body.isEmpty,
              action == .add ? r.attachmentId.wholeMatch(of:#/[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}/#) != nil
                             : r.attachmentId.utf8.elementsEqual(attachmentID.utf8),
              let old = MailSummaryTimestamp.parse(previous), let date = MailSummaryTimestamp.parse(r.updatedAt),
              formatter.string(from:date) == r.updatedAt, date > old, date.timeIntervalSince1970 >= Double(issued-60),
              date.timeIntervalSince1970 < Double(r.expiresAt), date.timeIntervalSince1970 <= Date().timeIntervalSince1970+60
        else { throw invalidFile }
        return r
    }
}
#endif
