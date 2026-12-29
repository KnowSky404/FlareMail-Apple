#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import CryptoKit

private typealias Object = [String:Any]
private let invalid = PREPasswordSession.Failure.invalidResponse
private func identifier(_ s: String) -> Bool {
    s.utf8.allSatisfy { $0 < 128 } && s.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil
}
private func digest(_ s: String) -> Bool { s.wholeMatch(of: #/[0-9a-f]{64}/#) != nil }
private func safe(_ text: String) -> Bool {
    !text.unicodeScalars.contains { [.control,.format,.lineSeparator,.paragraphSeparator].contains($0.properties.generalCategory) }
}
private func exact(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
private struct StrictEnvelope<Value: Decodable>: Decodable {
    let ok: Bool
    let requestId: String
    let data: Value
}
private func content(_ bytes: Data, strict: Bool = false, limit: Int = 8 * 1024 * 1024) throws -> Object {
    let root = try strict ? strictWireObject(bytes,limit:limit) : checkedWireObject(bytes,limit:limit)
    guard Set(root.keys) == ["ok","requestId","data"], identifier(root["requestId"] as? String ?? ""),
          let ok = root["ok"] as? NSNumber, CFGetTypeID(ok) == CFBooleanGetTypeID(), ok.boolValue,
          let data = root["data"] as? Object else { throw invalid }
    return data
}
private func decode<T: Decodable>(_ map: Object) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: map))
}
private func encode(_ map: Object, limit: Int = 8192) throws -> Data {
    let data = try JSONSerialization.data(withJSONObject: map, options: [.withoutEscapingSlashes,.sortedKeys])
    guard data.count <= limit else { throw invalid }
    return data
}

public struct Composition: Sendable {
    // Stored only in memory, from the accepted ordinary reader. No display
    // sender or guessed address is involved. The grant must remain current.
    struct ReaderEvidence: Sendable, Equatable {
        let owner, id, address, recipient, subject, date: String
        let messageID: String?
        static func == (lhs: Self, rhs: Self) -> Bool {
            zip([lhs.owner,lhs.id,lhs.address,lhs.recipient,lhs.subject,lhs.date],
                [rhs.owner,rhs.id,rhs.address,rhs.recipient,rhs.subject,rhs.date]).allSatisfy { exact($0.0,$0.1) } &&
                lhs.messageID.map { Array($0.utf8) } == rhs.messageID.map { Array($0.utf8) }
        }
        func source(directory: VerifiedCollection.Directory, page: UUID, grant: UUID) throws -> Source {
            let matching = directory.options.filter { $0.kind == .address && exact($0.name,recipient) }
            guard exact(directory.owner,owner), matching.count == 1, let option = matching.first,
                  exact(option.key,address), option.owner.map({ exact($0,owner) }) == true,
                  directory.permits(option,receiving:true), directory.permits(option,receiving:false) else { throw invalid }
            let target = Organization.Target(entityKind:"inbound",id:id,folder:"inbox",addressId:address,domainId:option.domainID)
            guard target.valid, identifier(owner), safe(subject), subject.utf8.count <= 4096 else { throw invalid }
            return .init(target:target,owner:owner,option:option,subject:subject,date:date,archive:nil,
                         messageID:messageID,token:UUID(),page:page,readerBinding:.init(evidence:self,grant:grant))
        }
    }
    struct ReaderBinding: Sendable { let evidence: ReaderEvidence; let grant: UUID }
    // A just-created draft is not a fabricated identity-list row. Its source
    // comes from the acknowledged receipt and a strict current selection in
    // the same active editor. The binding is volatile and cannot be restored
    // from a historical receipt alone.
    struct CreatedBinding: Sendable {
        let window, generation, grant: UUID
        let receiptID: String
        #if FLAREMAIL_REAL_V2
        var sendLineage: RealSendComposer.Lineage? = nil
        #endif
    }

    struct Source: Sendable {
        let target: Organization.Target
        let owner: String
        let option: IdentityCounts.Option
        let subject, date: String
        let archive, messageID: String?
        let token, page: UUID
        var readerBinding: ReaderBinding? = nil
        var createdBinding: CreatedBinding? = nil

        func request() throws -> Data {
            guard target.valid, identifier(owner), target.addressId == option.key, target.domainId == option.domainID,
                  option.owner == owner, option.kind == .address, safe(subject), subject.utf8.count <= 4096 else { throw invalid }
            return try encode(["ownerUserId":owner,"target":target.fields])
        }
    }

    public struct Person: Codable, Sendable, Equatable {
        public var name, email: String
        public init(name: String = "", email: String = "") { self.name = name; self.email = email }
        var valid: Bool {
            guard email.utf8.count <= 254, email.utf8.allSatisfy({ $0 < 128 }),
                  email.wholeMatch(of: #/[a-z0-9.!#$%&'*+\/=?^_\u{60}{|}~-]{1,64}@[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+/#) != nil,
                  !email.hasPrefix("."), !email.contains(".."), !email.contains(".@") else { return false }
            return safe(name) && name.utf16.count <= 200 && name.trimmingCharacters(in:.whitespacesAndNewlines) == name
        }
        var serialized: String {
            if name.isEmpty { return email }
            let escaped = name.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")
            let display = name.wholeMatch(of: #/[\p{L}\p{N} _'-]+/#) == nil ? "\"\(escaped)\"" : name
            return "\(display) <\(email)>"
        }
        static func check(_ values: [Person]) -> Bool {
            values.count <= 50 && values.allSatisfy(\.valid) &&
                values.map(\.serialized).joined(separator:", ").utf8.count <= 4096
        }
        static func unique(_ values: [Person]) -> Bool {
            values.count <= 50 && Set(values.map(\.email)).count == values.count
        }
    }

    public struct Identity: Decodable, Identifiable, Sendable, Equatable {
        public let addressId, domainId, name, email: String
        public let canSend, canReceive: Bool
        public var id: String { addressId }
        func matches(_ dir: VerifiedCollection.Directory) -> Bool {
            guard identifier(addressId), identifier(domainId), Person(name:name,email:email).valid,
                  let address = dir.options.first(where: { $0.kind == .address && $0.key == addressId }),
                  address.domainID == domainId, address.name == email, canSend || canReceive else { return false }
            return canSend == dir.permits(address, receiving:false) && canReceive == dir.permits(address, receiving:true)
        }
    }

    public struct File: Decodable, Identifiable, Sendable, Equatable {
        public let id, filename, contentType, sha256: String
        public let size: Int
        public var canReference: Bool {
            contentType == "text/plain" && size <= 256 * 1024 && SentAttachmentSummary.safeTextName(filename) &&
                id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil
        }
        var valid: Bool {
            id.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil && id.utf8.allSatisfy { $0 < 128 } &&
            !filename.isEmpty && safe(filename) && filename.utf8.count <= 255 && !filename.contains("/") &&
            !filename.contains("\\") && digest(sha256) && (0...8*1024*1024).contains(size) &&
            contentType.wholeMatch(of: #/[A-Za-z0-9_!#$&^.+-]+\/[A-Za-z0-9_!#$&^.+-]+/#) != nil
        }
    }

    public struct Selection: Decodable, Sendable, Equatable {
        let version: Int
        let target: Organization.Target
        let ownerUserId, revision: String
        let archivedAt, updatedAt, bodyRevision: String?
        let attachmentRevision: Int?
        public let subject: String
        public let body: String?
        public let options: [Identity]?
        public let from: Identity
        public let to, cc, replyTo: [Person]?
        public let hasBcc: Bool?
        public let attachments: [File]
        var parent: String?
        private var listSubject: String {
            if isDraft {
                let whitespace = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{FEFF}"))
                let trimmed = subject.trimmingCharacters(in:whitespace)
                return trimmed.isEmpty ? "未命名草稿" : trimmed
            }
            return target.entityKind == "inbound" && subject.isEmpty ? "(no subject)" : subject
        }
        // Swift String equality deliberately treats canonically equivalent
        // Unicode as equal; an adopted editor instead pins exact wire text
        // and visible recipient/identity names at each explicit save.
        func exactDraftSnapshot(_ other: Selection) -> Bool {
            func strings(_ a: String?, _ b: String?) -> Bool {
                a.map { Array($0.utf8) } == b.map { Array($0.utf8) }
            }
            func persons(_ a: [Person]?, _ b: [Person]?) -> Bool {
                if a == nil || b == nil { return a == nil && b == nil }
                guard let a, let b, a.count == b.count else { return false }
                return zip(a,b).allSatisfy { exact($0.0.name,$0.1.name) && exact($0.0.email,$0.1.email) }
            }
            func identities(_ a: Identity, _ b: Identity) -> Bool {
                exact(a.name,b.name) && exact(a.email,b.email) && exact(a.id,b.id) && exact(a.domainId,b.domainId)
            }
            guard self == other, isDraft, exact(subject,other.subject), strings(body,other.body),
                  identities(from,other.from), persons(to,other.to), persons(cc,other.cc), persons(replyTo,other.replyTo),
                  let options, let fresh = other.options, options.count == fresh.count,
                  zip(options,fresh).allSatisfy({ identities($0.0,$0.1) }) else { return false }
            return zip(attachments,other.attachments).allSatisfy { exact($0.0.filename,$0.1.filename) }
        }
        public var isDraft: Bool { target.entityKind == "draft" }
        public var reference: String { target.id }
        public var supportsFiles: Bool {
            (target.entityKind == "inbound" && archivedAt == nil &&
                target.id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil) ||
            (target.folder == "sent" && target.id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil)
        }

        static func parse(_ bytes: Data, source: Source, directory: VerifiedCollection.Directory,
                          strictReply: Bool = false) throws -> Self {
            let data = try content(bytes,strict:strictReply)
            var keys: Set<String> = ["version","target","revision","ownerUserId","subject","archivedAt","from","attachments"]
            if source.target.entityKind == "draft" {
                keys.formUnion(["updatedAt","bodyRevision","attachmentRevision","body","options","to","cc","hasBcc","replyTo"])
                guard let choices = data["options"] as? [Object], (1...100).contains(choices.count),
                      choices.allSatisfy({ Set($0.keys) == identityKeys }) else { throw invalid }
                for role in ["to","cc","replyTo"] where !(data[role] is NSNull) { try checkPeople(data[role]) }
            }
            guard Set(data.keys) == keys, let sender = data["from"] as? Object, Set(sender.keys) == identityKeys,
                  let files = data["attachments"] as? [Object], files.count <= 10,
                  files.allSatisfy({ Set($0.keys) == fileKeys }) else { throw invalid }
            var result: Self
            if strictReply {
                let envelope = try JSONDecoder().decode(StrictEnvelope<Self>.self,from:bytes)
                guard envelope.ok, identifier(envelope.requestId),
                      exact(envelope.data.ownerUserId,source.owner),
                      sameTarget(envelope.data.target,source.target) else { throw invalid }
                result = envelope.data
            } else {
                result = try decode(data)
            }
            if !result.isDraft, let id = source.messageID, !id.isEmpty {
                var value = id.trimmingCharacters(in:.whitespacesAndNewlines)
                if value.hasPrefix("<") { value.removeFirst() }
                if value.hasSuffix(">") { value.removeLast() }
                result.parent = "<" + value.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() + ">"
            }
            try check(data, owner:source.owner, target:source.target, revision:result.revision)
            guard result.version == 1, directory.owner == source.owner, result.from.matches(directory),
                  result.from.addressId == source.target.addressId, result.from.domainId == source.target.domainId,
                  result.from.email == source.option.name, result.from.canSend,
                  source.target.folder != "inbox" || result.from.canReceive,
                  safe(result.subject), exact(result.listSubject,source.subject), result.archivedAt == source.archive,
                  result.attachments.allSatisfy(\.valid), Set(result.attachments.map(\.id)).count == files.count
            else { throw invalid }
            if result.isDraft {
                guard let options = result.options, options.allSatisfy({ $0.matches(directory) }),
                      Set(options.map(\.id)).count == options.count, options.contains(result.from),
                      let sender = options.first(where: { $0.id == result.from.id }), exact(sender.name,result.from.name),
                      result.updatedAt == source.date, let time = result.updatedAt, MailSummaryTimestamp.parse(time) != nil,
                      result.bodyRevision.map(identifier) ?? true, let revision = result.attachmentRevision,
                      (0...9_007_199_254_740_991).contains(revision), result.hasBcc != nil,
                      let body = result.body, !body.utf8.contains(0), body.utf8.count <= 1024*1024,
                      result.attachments.map(\.size).reduce(0,+) <= 12*1024*1024,
                      [result.to,result.cc,result.replyTo].compactMap({$0}).allSatisfy(Person.check)
                else { throw invalid }
            } else if !files.isEmpty {
                guard result.attachments.allSatisfy({ $0.contentType == "text/plain" &&
                    $0.filename.lowercased().hasSuffix(".txt") && $0.size <= 256*1024 }) else { throw invalid }
            }
            return result
        }
    }

    private static let identityKeys: Set<String> = ["name","email","addressId","domainId","canSend","canReceive"]
    private static let fileKeys: Set<String> = ["id","filename","size","contentType","sha256"]
    private static func checkPeople(_ raw: Any?) throws {
        guard let rows = raw as? [Object], rows.count <= 50,
              rows.allSatisfy({ Set($0.keys) == ["name","email"] }) else { throw invalid }
    }
    private static func sameTarget(_ value: Organization.Target, _ expected: Organization.Target) -> Bool {
        expected.fields.allSatisfy { exact(value.fields[$0.key] ?? "",$0.value) }
    }
    private static func check(_ data: Object, owner: String, target: Organization.Target, revision: String) throws {
        guard let echo = data["target"] as? [String:String], Set(echo.keys) == Set(target.fields.keys),
              target.fields.allSatisfy({ exact(echo[$0.key] ?? "",$0.value) }),
              exact(data["ownerUserId"] as? String ?? "",owner), digest(revision),
              data["revision"] as? String == revision else { throw invalid }
    }

    public struct Edit: Sendable {
        public var subject, body: String
        public var to, cc, bcc: [Person]?
        public var sender: String?
        // nil preserves opaque or external Reply-To. Empty clears explicitly.
        public var reply: String?
        public init(_ draft: Selection) {
            subject = draft.subject
            body = draft.body ?? ""
        }

        func expectedSender(_ draft: Selection) -> Identity? {
            guard let sender, !exact(sender,draft.from.id) else { return draft.from }
            return draft.options?.first { exact($0.id,sender) && $0.canSend }
        }

        func matchesSaved(_ saved: Selection, previous: Selection) -> Bool {
            func persons(_ a: [Person]?, _ b: [Person]?) -> Bool {
                if a == nil || b == nil { return a == nil && b == nil }
                guard let a, let b, a.count == b.count else { return false }
                return zip(a,b).allSatisfy { exact($0.0.name,$0.1.name) && exact($0.0.email,$0.1.email) }
            }
            guard let from = expectedSender(previous), saved.isDraft, saved.revision != previous.revision,
                  saved.from == from, exact(saved.from.name,from.name), exact(saved.from.email,from.email), saved.from.canSend,
                  exact(saved.subject,subject), saved.body.map({ exact($0,body) }) == true,
                  persons(saved.to,to ?? previous.to), persons(saved.cc,cc ?? previous.cc),
                  saved.hasBcc == (bcc.map { !$0.isEmpty } ?? previous.hasBcc),
                  saved.attachments == previous.attachments,
                  zip(saved.attachments,previous.attachments).allSatisfy({ exact($0.0.filename,$0.1.filename) })
            else { return false }
            if let reply {
                if reply.isEmpty { return saved.replyTo?.isEmpty == true }
                guard let expected = previous.options?.first(where:{ exact($0.id,reply) && $0.canReceive }),
                      let addresses = saved.replyTo, addresses.count == 1 else { return false }
                return exact(addresses[0].email,expected.email) && exact(addresses[0].name,expected.name)
            }
            return persons(saved.replyTo,previous.replyTo)
        }

        public func hasChanges(from draft: Selection) -> Bool {
            !exact(subject,draft.subject) || !exact(body,draft.body ?? "") ||
                to != nil || cc != nil || bcc != nil || reply != nil ||
                (sender.map { !exact($0,draft.from.id) } ?? false)
        }

        func patch(_ draft: Selection) throws -> [String:Any] {
            guard draft.isDraft, let options = draft.options else { throw invalid }
            var result = Object()
            if !exact(subject,draft.subject) {
                guard safe(subject), subject.utf8.count <= 998 else { throw invalid }
                result["subject"] = subject
            }
            if !exact(body,draft.body ?? "") {
                guard !body.utf8.contains(0), body.utf8.count <= 1024*1024 else { throw invalid }
                result["body"] = body
            }
            if let sender, !exact(sender,draft.from.id) {
                guard options.contains(where: { exact($0.id,sender) && $0.canSend }) else { throw invalid }
                result["senderAddressId"] = sender
            }
            if let reply {
                guard reply.isEmpty || options.contains(where: { exact($0.id,reply) && $0.canReceive }) else { throw invalid }
                result["replyToAddressId"] = reply.isEmpty ? NSNull() : reply as Any
            }
            if to != nil || cc != nil || bcc != nil {
                guard let primary = to ?? draft.to, let copies = cc ?? draft.cc,
                      Person.unique(primary + copies + (bcc ?? [])) else { throw invalid }
                for (key,group) in [("to",to),("cc",cc),("bcc",bcc)] {
                    guard let group else { continue }
                    guard Person.check(group) else { throw invalid }
                    result[key] = group.map { ["name":$0.name,"email":$0.email] }
                }
            }
            guard !result.isEmpty else { throw invalid }
            return result
        }
    }

    public struct Review: Identifiable, Sendable {
        public let id = UUID()
        public let edit: Edit
        let bytes: Data
        let proof: CompositionProof
        init(_ draft: Selection, edit: Edit, operation: String) throws {
            self.edit = edit
            let fields = try edit.patch(draft)
            guard let updated = draft.updatedAt, let revision = draft.attachmentRevision else { throw invalid }
            bytes = try encode(["target":draft.target.fields,"ownerUserId":draft.ownerUserId,"revision":draft.revision,
                "expectedUpdatedAt":updated,"bodyRevision":draft.bodyRevision as Any,"attachmentRevision":revision,
                "attachmentIds":draft.attachments.map(\.id),"operationId":operation,"patch":fields], limit:2*1024*1024)
            proof = CompositionProof(bytes, draft:draft, operation:operation, changesBody:fields["body"] != nil)
            guard proof.valid else { throw invalid }
        }
    }

    public enum Mode: String, Sendable { case replyAll, forward, reply }

    // The optional service capability proves only eligibility of this exact
    // active source/revision. It never carries an address or authorizes a write.
    struct ReplyAvailability: Sendable, Equatable {
        private let selection: Selection
        let historical: Bool

        static func eligible(_ selection: Selection) -> Bool {
            selection.target.valid && selection.target.entityKind == "inbound" &&
                selection.target.folder == "inbox" && selection.archivedAt == nil &&
                selection.from.canSend && selection.from.canReceive
        }

        static func request(_ selection: Selection) throws -> Data {
            guard eligible(selection), identifier(selection.ownerUserId), digest(selection.revision) else { throw invalid }
            return try encode(["ownerUserId":selection.ownerUserId,"target":selection.target.fields,
                               "revision":selection.revision])
        }

        static func parse(_ bytes: Data, selection: Selection, historical: Bool = false) throws -> Self {
            guard bytes.count <= 8192, eligible(selection) else { throw invalid }
            let data = try content(bytes,strict:true,limit:8192)
            try check(data, owner:selection.ownerUserId, target:selection.target, revision:selection.revision)
            struct Header: Decodable {
                let version: Int
                let ownerUserId, revision, mode: String
                let target: Organization.Target
                let available, verificationRequired: Bool?
            }
            let envelope = try JSONDecoder().decode(StrictEnvelope<Header>.self,from:bytes)
            let header = envelope.data
            let marker = historical ? "verificationRequired" : "available"
            guard Set(data.keys) == ["version","ownerUserId","target","revision","mode",marker],
                  envelope.ok, identifier(envelope.requestId), header.version == 1,
                  exact(header.ownerUserId,selection.ownerUserId), exact(header.revision,selection.revision),
                  sameTarget(header.target,selection.target), exact(header.mode,Mode.reply.rawValue),
                  (historical ? header.verificationRequired : header.available) == true,
                  let available = data[marker] as? NSNumber, CFGetTypeID(available) == CFBooleanGetTypeID()
            else { throw invalid }
            return .init(selection:selection,historical:historical)
        }

        static func mayCheckHistorical(_ bytes: Data) -> Bool {
            struct Failure: Decodable {
                struct Detail: Decodable { let code: String }
                let ok: Bool; let requestId: String; let error: Detail
            }
            guard let root = try? strictWireObject(bytes,limit:8192),
                  Set(root.keys) == ["ok","requestId","error"],
                  let raw = root["ok"] as? NSNumber, CFGetTypeID(raw) == CFBooleanGetTypeID(), !raw.boolValue,
                  let failure = try? JSONDecoder().decode(Failure.self,from:bytes), !failure.ok,
                  identifier(failure.requestId), exact(failure.error.code,"COMPOSITION_CONFLICT") else { return false }
            return true
        }

        func matches(_ current: Selection) -> Bool { selection == current && Self.eligible(current) }
    }
    struct Pin: Sendable {
        let file: File
        let exportRevision: String
        let inboxRevision: String?
        var fields: [String:Any] {
            ["id":file.id,"sha256":file.sha256,"exportRevision":exportRevision,"inboxRevision":inboxRevision as Any]
        }
    }

    public struct Candidate: Decodable, Sendable {
        public let from: Identity
        public let to, cc: [Person]
        public let subject, body: String
        public let inReplyTo, references: String?
        public let attachments: [File]
        // This proof is carried at the response envelope, not in draft fields.
        var historicalProof: String? = nil

        static func request(_ source: Selection, mode: Mode, quote: Bool, pins: [Pin]) throws -> Data {
            guard !source.isDraft, pins.count <= 3, Set(pins.map(\.file.id)).count == pins.count,
                  mode == .forward ? quote || !pins.isEmpty : pins.isEmpty,
                  mode != .reply || ReplyAvailability.eligible(source) else { throw invalid }
            for pin in pins {
                let inbound = source.target.entityKind == "inbound"
                guard source.supportsFiles, source.attachments.contains(pin.file), pin.file.canReference,
                      pin.exportRevision.hasPrefix(inbound ? "v3." : "v2."),
                      digest(String(pin.exportRevision.dropFirst(3))),
                      inbound ? pin.inboxRevision?.wholeMatch(of: #/i3\.[a-f0-9]{64}/#) != nil : pin.inboxRevision == nil
                else { throw invalid }
            }
            return try encode(["ownerUserId":source.ownerUserId,"target":source.target.fields,"revision":source.revision,
                               "mode":mode.rawValue,"includeText":quote,"attachments":pins.map(\.fields)])
        }

        static func parse(_ bytes: Data, source: Selection, mode: Mode, quote: Bool, pins: [Pin],
                          own: Set<String>, historical: Bool = false) throws -> Self {
            guard !historical || mode == .reply else { throw invalid }
            struct Header: Decodable { let version: Int; let localOnly, includeText: Bool; let mode: String }
            let data = try content(bytes,strict:mode == .reply)
            try check(data, owner:source.ownerUserId, target:source.target, revision:source.revision)
            let header: Header = try decode(data)
            let keys: Set<String> = ["version","ownerUserId","target","revision","localOnly","mode","includeText","draft"]
            guard Set(data.keys) == (historical ? keys.union(["historicalProof"]) : keys),
                  header.version == 1, header.localOnly, header.includeText == quote, header.mode == mode.rawValue,
                  let draft = data["draft"] as? Object,
                  Set(draft.keys) == ["from","to","cc","subject","body","inReplyTo","references","attachments"],
                  let sender = draft["from"] as? Object, Set(sender.keys) == identityKeys,
                  let files = draft["attachments"] as? [Object], files.count == pins.count else { throw invalid }
            try checkPeople(draft["to"])
            try checkPeople(draft["cc"])
            var result: Self
            if mode == .reply {
                struct Reply: Decodable {
                    let version: Int
                    let ownerUserId, revision, mode: String
                    let target: Organization.Target
                    let localOnly, includeText: Bool
                    let historicalProof: String?
                    let draft: Candidate
                }
                let envelope = try JSONDecoder().decode(StrictEnvelope<Reply>.self,from:bytes)
                let raw = envelope.data
                guard envelope.ok, identifier(envelope.requestId), raw.version == 1,
                      exact(raw.ownerUserId,source.ownerUserId), exact(raw.revision,source.revision),
                      sameTarget(raw.target,source.target), exact(raw.mode,Mode.reply.rawValue),
                      raw.localOnly, raw.includeText == quote else { throw invalid }
                result = raw.draft
                if historical {
                    guard let proof = raw.historicalProof, digest(proof) else { throw invalid }
                    result.historicalProof = proof
                }
            } else {
                result = try decode(draft)
            }
            let prefix = mode == .forward ? "Fwd:" : "Re:"
            let expected = source.subject.lowercased().hasPrefix(prefix.lowercased()) ? source.subject : prefix+" "+source.subject
            let recipients = result.to + result.cc
            guard result.from == source.from, exact(result.from.name,source.from.name),
                  exact(result.from.addressId,source.from.id), exact(result.from.domainId,source.from.domainId),
                  exact(result.from.email,source.from.email), exact(result.subject,expected), result.subject.utf8.count <= 998,
                  Person.check(result.to), Person.check(result.cc), Person.unique(recipients),
                  !result.body.utf8.contains(0), result.body.utf8.count <= 4*1024*1024 else { throw invalid }
            if mode == .forward {
                guard recipients.isEmpty, result.inReplyTo == nil, result.references == nil else { throw invalid }
            } else {
                guard !result.to.isEmpty, files.isEmpty,
                      mode != .reply || (ReplyAvailability.eligible(source) && pins.isEmpty &&
                                         result.to.count == 1 && result.cc.isEmpty) else { throw invalid }
                for item in recipients {
                    let parts = item.email.split(separator:"@")
                    let local = String(parts[0].prefix { $0 != "+" })
                    guard !own.contains(item.email), !own.contains(local+"@"+parts[1]) else { throw invalid }
                }
                guard result.inReplyTo == source.parent else { throw invalid }
                if let parent = result.inReplyTo {
                    guard let refs = result.references, refs.utf8.count <= 16384 else { throw invalid }
                    let ids = refs.components(separatedBy:" ")
                    guard ids.contains(parent), Set(ids).count == ids.count,
                          ids.allSatisfy({ value in
                              value.utf8.allSatisfy { (33...126).contains($0) } &&
                              value == value.lowercased() && value.wholeMatch(of: #/<[^<>@]+@[^<>@]+>/#) != nil
                          }) else { throw invalid }
                } else if result.references != nil { throw invalid }
            }
            if quote {
                let lead = mode == .forward ? "\n\n---------- Forwarded message ----------\n" : "\n\n> "
                guard result.body.hasPrefix(lead) else { throw invalid }
                let quoted = String(result.body.dropFirst(lead.count))
                let plain = mode == .forward ? quoted : quoted.replacingOccurrences(of:"\n> ",with:"\n")
                guard plain.utf8.count <= 1024*1024,
                      mode == .forward || exact(quoted,plain.replacingOccurrences(of:"\n",with:"\n> ")) else { throw invalid }
            } else if !result.body.isEmpty { throw invalid }
            for (index,pin) in pins.enumerated() {
                let echo = files[index]
                guard Set(echo.keys) == fileKeys.union(["exportRevision","inboxRevision"]),
                      result.attachments[index] == pin.file, exact(result.attachments[index].filename,pin.file.filename),
                      exact(result.attachments[index].id,pin.file.id), echo["exportRevision"] as? String == pin.exportRevision,
                      pin.inboxRevision == nil ? echo["inboxRevision"] is NSNull : echo["inboxRevision"] as? String == pin.inboxRevision
                else { throw invalid }
            }
            return result
        }
    }

    // Web #78 hashes UTF-8 frames, independently of the raw request receipt.
    struct SourceReview: Sendable {
        let id = UUID()
        let mode: Mode
        let quote: Bool
        let epoch: UUID
        let aliases: Set<String>
        let proof: CreateProof
        let historicalProof: String?
        let bytes: Data

        static func framed(owner: String, target: Organization.Target, revision: String,
                           mode: Mode, quote: Bool, draft: Candidate) -> Data {
            var data = Data()
            func append(_ value: String?) {
                guard let value else { data.append(contentsOf:"-:".utf8); return }
                data.append(contentsOf:String(value.utf8.count).utf8)
                data.append(58)
                data.append(contentsOf:value.utf8)
            }
            let from = draft.from
            for field in [draft.historicalProof == nil ? "flaremail-candidate-v1" : "flaremail-candidate-historical-v1",owner,target.entityKind,target.id,target.folder,
                          target.addressId,target.domainId,revision,mode.rawValue,quote ? "1" : "0",
                          from.addressId,from.domainId,from.name,from.email,
                          from.canSend ? "1" : "0",from.canReceive ? "1" : "0"] { append(field) }
            for group in [draft.to,draft.cc] {
                append(String(group.count))
                for person in group { append(person.name); append(person.email) }
            }
            append(draft.subject)
            append(draft.body)
            append(draft.inReplyTo)
            append(draft.references)
            append("0")
            if let proof = draft.historicalProof { append(proof) }
            return data
        }

        init(source: Source, selection: Selection, draft: Candidate, mode: Mode, quote: Bool,
             aliases: Set<String>, epoch: UUID, operation: String) throws {
            let t = source.target
            guard t.valid, ["inbox","sent"].contains(t.folder), t == selection.target,
                  source.archive == nil, selection.archivedAt == nil, selection.ownerUserId == source.owner,
                  draft.attachments.isEmpty, draft.body.utf8.count <= 1024*1024,
                  draft.historicalProof.map({ mode == .reply && digest($0) }) ?? true,
                  draft.from == selection.from, exact(draft.from.name,selection.from.name),
                  (draft.inReplyTo ?? "").utf8.count + (draft.references ?? "").utf8.count <= 8192
            else { throw invalid }
            if mode == .forward {
                guard quote, draft.to.isEmpty, draft.cc.isEmpty, draft.inReplyTo == nil,
                      draft.references == nil else { throw invalid }
            } else {
                guard !draft.to.isEmpty, draft.inReplyTo == selection.parent,
                      mode != .reply || (ReplyAvailability.eligible(selection) &&
                                         draft.to.count == 1 && draft.cc.isEmpty) else { throw invalid }
                if let parent = draft.inReplyTo {
                    guard let raw = source.messageID, raw.utf8.allSatisfy({ (33...126).contains($0) }),
                          raw.lowercased() == parent || raw.lowercased() == String(parent.dropFirst().dropLast()),
                          let refs = draft.references, refs.components(separatedBy:" ").allSatisfy({
                              $0.wholeMatch(of: #/<[a-z0-9_+%!-]+(?:\.[a-z0-9_+%!-]+)*@[a-z0-9-]+(?:\.[a-z0-9-]+)*>/#) != nil
                          }) else { throw invalid }
                } else if draft.references != nil { throw invalid }
            }
            self.epoch = epoch
            self.aliases = aliases
            self.mode = mode
            self.quote = quote
            historicalProof = draft.historicalProof
            let frames = Self.framed(owner:source.owner,target:t,revision:selection.revision,
                                     mode:mode,quote:quote,draft:draft)
            var fields: Object = ["ownerUserId":source.owner,"operationId":operation,"target":t.fields,
                                "revision":selection.revision,"mode":mode.rawValue,"includeText":quote,
                                "candidateDigest":CreateProof.sum(frames),"attachments":[] as [String]]
            if let historicalProof { fields["historicalProof"] = historicalProof }
            bytes = try encode(fields)
            proof = CreateProof(operation:operation,hash:CreateProof.sum(bytes))
            guard proof.current else { throw invalid }
        }
    }

    public let windowID = UUID()
    var sourceReview: SourceReview?
    // Optional, non-authoritative metadata seam for later selected-file
    // forwarding. Nothing is downloaded or copied by retaining this source.
    // A future copy must strictly reselect both exact source and destination.
    struct AdoptedForwardOrigin: Sendable {
        let source: Source
        let selection: Selection
        let destinationID: String
        let window, generation, grant: UUID
    }
    var adoptedForwardOrigin: AdoptedForwardOrigin?
    public internal(set) var forwardCopy = ForwardCopyFlow()
    public var hasForwardOrigin: Bool { adoptedForwardOrigin != nil }
    var sourceCreationMode: Mode?
    public var sourceReviewID: UUID? { sourceReview?.id }
    public var isAdoptedDraft: Bool { source?.createdBinding != nil }
    public internal(set) var adoptedSaveCount = 0
    public internal(set) var attachmentRecoveryRequired = false
    public internal(set) var sourceCreationWindow: UUID?

    public enum State: Sendable {
        case idle, loading, editing, review, noReceipt, saving, confirmed, unknown, expired, changed, unavailable, source, candidate, creating
    }
    public internal(set) var state: State = .idle
    public internal(set) var pendingID: String?
    public internal(set) var rejected = false
    public internal(set) var selection: Selection?
    public internal(set) var candidate: Candidate?
    public internal(set) var review: Review?
    public internal(set) var stamp = UUID()
    var source: Source?
    var replyAvailability: ReplyAvailability?
    var owner: String?
}

struct CompositionProof: LedgerProof {
    static let namespace = "CompositionReceipt-v1"
    static let fixture = "--fixture-composition"
    let operation, hash, draftID, previous: String
    let previousBody: String?
    let attachmentRevision: Int
    let changesBody: Bool
    var issued: Int { Int(operation.prefix(10)) ?? 0 }
    var expires: Int { issued+86400 }
    var valid: Bool {
        operation.wholeMatch(of: #/[0-9]{10}\.[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}/#) != nil &&
            digest(hash) && draftID.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil &&
            draftID.utf8.allSatisfy { $0 < 128 } && !draftID.lowercased().hasPrefix("email:") &&
            attachmentRevision >= 0 && MailSummaryTimestamp.parse(previous) != nil && (previousBody.map(identifier) ?? true)
    }
    init(_ bytes: Data, draft: Composition.Selection, operation: String, changesBody: Bool) {
        hash = SHA256.hash(data: bytes).map { String(format:"%02x",$0) }.joined()
        self.operation = operation
        draftID = draft.target.id
        previous = draft.updatedAt ?? ""
        previousBody = draft.bodyRevision
        attachmentRevision = draft.attachmentRevision ?? -1
        self.changesBody = changesBody
    }

    struct Confirmed: Sendable {
        let updatedAt: String
        let bodyRevision: String?
        let attachmentRevision: Int
    }

    func confirms(_ bytes: Data, owner: String, now: Int = Int(Date().timeIntervalSince1970)) -> Bool {
        committedReceipt(bytes,owner:owner,now:now) != nil
    }

    func committedReceipt(_ bytes: Data, owner: String, now: Int = Int(Date().timeIntervalSince1970)) -> Confirmed? {
        struct Receipt: Decodable {
            let version, expiresAt, attachmentRevision: Int
            let outcome, ownerUserId, entityKind, folder, id, operationId, requestSha256, updatedAt: String
            let bodyRevision: String?
        }
        struct Result: Decodable { let operation: Receipt }
        guard valid, now >= issued-60, now < expires, let fields = try? content(bytes,strict:true,limit:16*1024), fields.count == 1,
              let row = fields["operation"] as? Object,
              Set(row.keys) == ["version","outcome","ownerUserId","entityKind","folder","id","operationId",
                                "requestSha256","updatedAt","bodyRevision","attachmentRevision","expiresAt"],
              let envelope = try? JSONDecoder().decode(StrictEnvelope<Result>.self,from:bytes),
              envelope.ok, identifier(envelope.requestId) else { return nil }
        let r = envelope.data.operation
        guard r.version == 1, r.outcome == "committed",
              exact(r.ownerUserId,owner), r.entityKind == "draft", r.folder == "drafts", exact(r.id,draftID),
              r.operationId == operation, r.requestSha256 == hash, r.expiresAt == expires,
              r.attachmentRevision == attachmentRevision, r.bodyRevision.map(identifier) ?? true,
              let before = MailSummaryTimestamp.parse(previous), let after = MailSummaryTimestamp.parse(r.updatedAt),
              after > before else { return nil }
        guard changesBody ? previousBody == nil || r.bodyRevision != previousBody : r.bodyRevision == previousBody else { return nil }
        return .init(updatedAt:r.updatedAt,bodyRevision:r.bodyRevision,attachmentRevision:r.attachmentRevision)
    }

    static func rejection(_ data: Data, status: Int) -> Bool {
        guard let root = try? strictWireObject(data,limit:16*1024), Set(root.keys) == ["ok","error","requestId"],
              identifier(root["requestId"] as? String ?? ""),
              let ok = root["ok"] as? NSNumber, CFGetTypeID(ok) == CFBooleanGetTypeID(), !ok.boolValue,
              let error = root["error"] as? [String:String], Set(error.keys) == ["code","message"] else { return false }
        if status == 400 {
            return error["code"] == "COMPOSITION_INVALID" && error["message"] == "草稿字段或选择参数无效。"
        }
        return status == 409 && error["code"] == "COMPOSITION_CONFLICT" && error["message"] == "邮件、身份、附件或草稿版本不可用，请重新核对。"
    }
}

// Schema 49. A new draft has neither an existing selection nor a client-assigned draft ID.
public struct DraftCreation: Sendable {
    public let windowID = UUID()
    public enum Phase: Sendable { case idle, busy, editing, review, unknown, unavailable, committed, priorCommitted, blocked }
    public struct Sender: Codable, Identifiable, Sendable {
        public let addressId, domainId, name, email: String
        let revision: String
        public var id: String { addressId }
        func matches(_ other: Self) -> Bool {
            addressId == other.addressId && domainId == other.domainId && exact(name,other.name)
                && email == other.email && revision == other.revision
        }
    }
    public struct Fields: Sendable {
        public var senderID = "", subject = "", body = ""
        public var to: [Composition.Person] = [], cc: [Composition.Person] = [], bcc: [Composition.Person] = []
        public init() {}
        #if FLAREMAIL_REAL_V2
        /// Compare the actual view input before/after an asynchronous
        /// receipt read, including unnormalized local role text and order.
        public func matchesExactly(_ other: Self) -> Bool {
            func people(_ a: [Composition.Person], _ b: [Composition.Person]) -> Bool {
                a.count == b.count && zip(a,b).allSatisfy {
                    exact($0.0.name,$0.1.name) && exact($0.0.email,$0.1.email)
                }
            }
            return exact(senderID,other.senderID) && exact(subject,other.subject) && exact(body,other.body) &&
                people(to,other.to) && people(cc,other.cc) && people(bcc,other.bcc)
        }
        #endif
    }
    public struct Review: Identifiable, Sendable {
        public let id = UUID()
        public let fields: Fields
        public let sender: Sender
        let proof: CreateProof
        let bytes: Data
    }
    public internal(set) var phase = Phase.idle
    public internal(set) var senders: [Sender] = []
    public internal(set) var review: Review?
    public internal(set) var receiptID: String?
    var stamp = UUID()
    var owner: String?
    var epoch = UUID()
    var pendingProof: CreateProof?
    public internal(set) var reservedHere = false
    var original: Sender?
    // Never retain blind addresses in the adoption proof. The user may
    // explicitly replace Bcc later; presence alone is exposed by selection.
    struct InitialSnapshot: Sendable {
        let subject, body: String
        let to, cc: [Composition.Person]
        let hasBcc: Bool
        func matches(_ selection: Composition.Selection, sender: Sender) -> Bool {
            func people(_ actual: [Composition.Person]?, _ expected: [Composition.Person]) -> Bool {
                guard let actual, actual.count == expected.count else { return false }
                return zip(actual,expected).allSatisfy { exact($0.0.email,$0.1.email) && exact($0.0.name,$0.1.name) }
            }
            return selection.isDraft && exact(selection.subject,subject) &&
                selection.body.map { exact($0,body) } == true &&
                people(selection.to,to) && people(selection.cc,cc) && selection.hasBcc == hasBcc &&
                exact(selection.from.id,sender.id) && exact(selection.from.domainId,sender.domainId) &&
                exact(selection.from.name,sender.name) && exact(selection.from.email,sender.email) && selection.from.canSend
        }
    }
    var initialSnapshot: InitialSnapshot?
    var originalSubject = ""
    var savedAt = ""
    var savedBody: String?
    public internal(set) var checking = false
    public internal(set) var currentVersion: Bool?
    #if FLAREMAIL_REAL_V2
    /// Observation of an exact durable creation record, never a current
    /// draft snapshot or permission to create, edit or send.
    public enum DurableRecord: Equatable, Sendable { case active, notActive, unavailable }
    public internal(set) var durableRecord: DurableRecord?
    #endif

    static func choices(_ bytes: Data, directory: VerifiedCollection.Directory) throws -> [Sender] {
        struct List: Decodable { let version: Int; let ownerUserId: String; let senders: [Sender] }
        let map = try content(bytes,strict:true)
        guard Set(map.keys) == ["version","ownerUserId","senders"],
              let rows = map["senders"] as? [Object], (1...100).contains(rows.count),
              rows.allSatisfy({ Set($0.keys) == ["addressId","domainId","name","email","revision"] })
        else { throw invalid }
        let envelope = try JSONDecoder().decode(StrictEnvelope<List>.self,from:bytes)
        guard envelope.ok, identifier(envelope.requestId) else { throw invalid }
        let value = envelope.data
        guard value.version == 1, identifier(value.ownerUserId), exact(value.ownerUserId,directory.owner),
              Set(value.senders.map(\.id)).count == rows.count,
              Set(value.senders.map(\.email)).count == rows.count else { throw invalid }
        for s in value.senders {
            guard identifier(s.id), identifier(s.domainId), digest(s.revision),
                  Composition.Person(name:s.name,email:s.email).valid,
                  let option = directory.options.first(where: { $0.kind == .address && $0.key == s.id }),
                  option.domainID == s.domainId, option.name == s.email, directory.permits(option,receiving:false)
            else { throw invalid }
        }
        return value.senders
    }

    func freeze(_ input: Fields) throws -> Review {
        let operation = String(Int(Date().timeIntervalSince1970))+"."+UUID().uuidString.lowercased()
        return try freeze(input,operation:operation)
    }

    #if FLAREMAIL_REAL_V2
    /// True only for this editor's actual still-pending local submission.
    /// Reconstruct the exact original request transiently rather than
    /// retaining Bcc or claiming a foreign/recovered proof owns local text.
    public func matchesOwnPendingInput(_ input: Fields) -> Bool {
        guard phase == .unknown, reservedHere, initialSnapshot != nil,
              let proof = pendingProof, let original,
              let reviewed = try? freeze(input,operation:proof.operation),
              reviewed.sender.matches(original) else { return false }
        return reviewed.proof == proof
    }
    #endif

    private func freeze(_ input: Fields, operation: String) throws -> Review {
        guard let owner, identifier(owner), let sender = senders.first(where: { $0.id == input.senderID }),
              input.subject.utf8.count <= 998, safe(input.subject),
              input.body.utf8.count <= 1024*1024, !input.body.utf8.contains(0) else { throw invalid }
        func normalize(_ people: [Composition.Person]) throws -> [Composition.Person] {
            guard people.count <= 50, people.allSatisfy({ $0.email.utf8.allSatisfy { $0 < 128 } }) else { throw invalid }
            let list = people.map { Composition.Person(name:$0.name,email:$0.email.lowercased()) }
            guard Composition.Person.check(list) else { throw invalid }
            return list
        }
        var fields = input
        fields.to = try normalize(input.to)
        fields.cc = try normalize(input.cc)
        fields.bcc = try normalize(input.bcc)
        guard Composition.Person.unique(fields.to + fields.cc + fields.bcc) else { throw invalid }
        var map: Object = ["ownerUserId":owner,"operationId":operation,
            "from":["addressId":sender.id,"domainId":sender.domainId,"name":sender.name,
                    "email":sender.email,"revision":sender.revision],
            "subject":fields.subject,"body":fields.body]
        var size = sender.email.utf8.count + sender.name.utf8.count + 2
        size += fields.to.first?.email.utf8.count ?? 0
        size += fields.cc.map(\.serialized).joined(separator:", ").utf8.count
        for (key,list) in [("to",fields.to),("cc",fields.cc),("bcc",fields.bcc)] {
            let values = list.map { ["email":$0.email,"name":$0.name] }
            size += try JSONSerialization.data(withJSONObject:values,options:.withoutEscapingSlashes).count
            map[key] = values
        }
        guard size <= 16384 else { throw invalid }
        let bytes = try encode(map,limit:2*1024*1024)
        return Review(fields:fields,sender:sender,proof:CreateProof(operation:operation,hash:CreateProof.sum(bytes)),bytes:bytes)
    }
}

struct CreateProof: LedgerProof {
    static let namespace = "NewDraftReceipt-v1"
    static let fixture = "--fixture-composition"
    let operation, hash: String
    static func sum(_ bytes: Data) -> String {
        SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
    }
    var issued: Int { Int(operation.prefix(10)) ?? 0 }
    var valid: Bool {
        operation.wholeMatch(of: #/[0-9]{10}\.[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}/#) != nil && digest(hash)
    }
    var current: Bool {
        let now = Int(Date().timeIntervalSince1970)
        return valid && now >= issued-60 && now < issued+86400
    }
    func committed(_ bytes: Data, owner: String) throws -> (id:String,date:String,body:String?) {
        struct Receipt: Decodable {
            let version, expiresAt, attachmentRevision: Int
            let action, outcome, ownerUserId, entityKind, folder, id, operationId, requestSha256, updatedAt: String
            let bodyRevision: String?
        }
        func uuid(_ s: String) -> Bool {
            s.wholeMatch(of: #/[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}/#) != nil
        }
        let data = try content(bytes,strict:true,limit:16*1024)
        guard current, data.count == 1, let row = data["operation"] as? Object,
              Set(row.keys) == ["version","action","outcome","ownerUserId","entityKind","folder","id","operationId",
                                "requestSha256","updatedAt","bodyRevision","attachmentRevision","expiresAt"]
        else { throw invalid }
        struct Result: Decodable { let operation: Receipt }
        let envelope = try JSONDecoder().decode(StrictEnvelope<Result>.self,from:bytes)
        guard envelope.ok, identifier(envelope.requestId) else { throw invalid }
        let r = envelope.data.operation
        let format = ISO8601DateFormatter()
        format.formatOptions.insert(.withFractionalSeconds)
        guard r.version == 1, r.action == "create", r.outcome == "committed", exact(r.ownerUserId,owner),
              r.entityKind == "draft", r.folder == "drafts", uuid(r.id), r.operationId == operation,
              r.requestSha256 == hash, r.expiresAt == issued+86400, r.attachmentRevision == 0,
              r.bodyRevision.map(uuid) ?? true, let date = format.date(from:r.updatedAt),
              format.string(from:date) == r.updatedAt,
              date.timeIntervalSince1970 >= Double(issued-60), date.timeIntervalSince1970 < Double(r.expiresAt)
        else { throw invalid }
        return (r.id,r.updatedAt,r.bodyRevision)
    }
}
#endif
