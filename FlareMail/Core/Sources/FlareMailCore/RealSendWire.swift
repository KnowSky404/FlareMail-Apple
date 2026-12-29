#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Dormant composition v2 wire only. There is no session/transport or UI hook.
/// The current Owner, authenticated generation and selected draft must be
/// supplied by the future coordinator after verifying the v2 capability.
enum RealSendWire {
    typealias Object = [String: Any]
    typealias Person = Composition.Person
    static let invalid = PREPasswordSession.Failure.invalidResponse
    static let denied = PREPasswordSession.Failure.denied
    static let path = "/api/workspace/composition/v2/send"
    static let requestLimit = 32_768

    static func exact(_ lhs: String, _ rhs: String) -> Bool { lhs.utf8.elementsEqual(rhs.utf8) }
    static func equal(_ lhs: Any?, _ rhs: String) -> Bool { (lhs as? String).map { exact($0,rhs) } == true }
    static func same(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs,rhs) { case (.none,.none): true; case (.some(let a),.some(let b)): exact(a,b); default: false }
    }
    static func identifier(_ value: String) -> Bool {
        value.utf8.allSatisfy { $0 < 128 } && value.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil
    }
    static func draftID(_ value: String) -> Bool {
        value.utf8.allSatisfy { $0 < 128 } && value.wholeMatch(of: #/[A-Za-z0-9:._-]{1,256}/#) != nil && !value.lowercased().hasPrefix("email:")
    }
    static func digest(_ value: String) -> Bool { value.utf8.allSatisfy { $0 < 128 } && value.wholeMatch(of: #/[0-9a-f]{64}/#) != nil }
    static func operation(_ value: String) -> Bool {
        value.utf8.allSatisfy { $0 < 128 } && value.wholeMatch(of: #/real-v1\.[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/#) != nil
    }
    static func flag(_ value: Any?, _ expected: Bool) -> Bool {
        guard let n = value as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID() && n.boolValue == expected
    }
    static func integer(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              !["f","d"].contains(String(cString:n.objCType)) else { return nil }
        let number = n.intValue
        return NSNumber(value:number) == n ? number : nil
    }
    static func optional(_ value: Any?) throws -> String? {
        if value is NSNull { return nil }
        guard let value = value as? String else { throw invalid }
        return value
    }
    static func payload(_ bytes: Data, member: String, limit: Int) throws -> Object {
        let root = try strictWireObject(bytes,limit:limit)
        guard Set(root.keys) == ["ok","requestId","data"], flag(root["ok"],true),
              identifier(root["requestId"] as? String ?? ""),
              let data = root["data"] as? Object, Set(data.keys) == [member], let row = data[member] as? Object,
              integer(row["version"]) == 2, flag(row["simulation"],false),
              equal(row["entityKind"],"draft"), equal(row["folder"],"drafts") else { throw invalid }
        return row
    }
    // ECMAScript trim, including U+FEFF but excluding U+0085.
    static func trimmed(_ value: String) -> String {
        let whitespace = CharacterSet(charactersIn:"\u{0009}\u{000A}\u{000B}\u{000C}\u{000D}\u{0020}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}")
        return value.trimmingCharacters(in:whitespace)
    }
    static func person(_ p: Person, _ raw: Any?) -> Bool {
        guard let pair = raw as? Object, Set(pair.keys) == ["name","email"] else { return false }
        return equal(pair["name"],p.name) && equal(pair["email"],p.email)
    }
    static func people(_ role: [Person], _ raw: Any?) -> Bool {
        guard let rows = raw as? [Object], rows.count == role.count else { return false }
        return zip(role,rows).allSatisfy { person($0,$1) }
    }
    static func file(_ f: Composition.File, _ raw: Object) -> Bool {
        Set(raw.keys) == ["id","filename","contentType","size","sha256"] && equal(raw["id"],f.id) &&
        equal(raw["filename"],f.filename) && equal(raw["contentType"],f.contentType) &&
        integer(raw["size"]) == f.size && equal(raw["sha256"],f.sha256)
    }
    static func files(_ files: [Composition.File], _ raw: Any?) -> Bool {
        guard let rows = raw as? [Object], rows.count == files.count else { return false }
        return zip(files,rows).allSatisfy { file($0,$1) }
    }
    static func supported(_ files: [Composition.File]) -> Bool {
        files.count <= 10 && Set(files.map(\.id)).count == files.count &&
        files.allSatisfy { $0.valid && draftID($0.id) && DraftAttachments.safeName($0.filename) && DraftAttachments.mime($0.contentType) } &&
        files.reduce(0) { $0 + $1.size } <= 12 * 1024 * 1024
    }
    static func validText(_ text: String, body: String) -> Bool {
        guard text.utf8.count <= 1024 * 1024, !text.utf8.contains(0), text.utf8.starts(with:body.utf8) else { return false }
        let tail = text.utf8.dropFirst(body.utf8.count)
        if !tail.isEmpty {
            guard tail.starts(with:[10,10]), (3...16_386).contains(tail.count),
                  let signature = String(bytes:tail.dropFirst(2),encoding:.utf8), exact(signature,trimmed(signature)) else { return false }
        }
        var size = #"{"version":1,"textBody":"","htmlBody":""}"#.utf8.count
        for byte in text.utf8 {
            switch byte { case 8,9,10,12,13,34,92: size += 2; case 0...31: size += 6; default: size += 1 }
        }
        return size <= 2 * 1024 * 1024
    }
    static func thread(_ value: Any?, multiple: Bool) throws -> String? {
        guard let raw = try optional(value) else { return nil }
        guard raw.utf8.count <= 8192, raw.utf8.allSatisfy({ $0 < 128 }) else { throw invalid }
        let tokens = raw.components(separatedBy:" ")
        guard multiple || tokens.count == 1, Set(tokens).count == tokens.count,
              tokens.allSatisfy({ $0.wholeMatch(of: #/<[a-z0-9_+%!-]+(?:\.[a-z0-9_+%!-]+)*@[a-z0-9-]+(?:\.[a-z0-9-]+)*>/#) != nil })
        else { throw invalid }
        return raw
    }
    static func threadValid(_ parent: String?, _ refs: String?, message: String) -> Bool {
        if let parent {
            guard let refs, refs.components(separatedBy:" ").last == parent,
                  !refs.components(separatedBy:" ").contains(message), parent != message else { return false }
        } else if refs != nil { return false }
        return (message + (parent ?? "") + (refs ?? "") + "Message-IDIn-Reply-ToReferences").utf8.count <= 8192
    }
    static func shaFrames(_ values: [String?]) -> String {
        var framed = Data()
        for value in values {
            if let value { framed.append(contentsOf:"\(value.utf8.count):".utf8); framed.append(contentsOf:value.utf8) }
            else { framed.append(contentsOf:"-:".utf8) }
        }
        return CreateProof.sum(framed)
    }
    static func role(_ values: [Person]) -> [String?] { [String(values.count)] + values.flatMap { [$0.name,$0.email] } }
    static func scope(_ origin: SelfHostedOrigin, _ owner: String) -> String {
        CreateProof.sum(Data((origin.url.absoluteString + "\n" + owner).utf8))
    }
    static func matches(_ a: Person, _ b: Person) -> Bool { exact(a.name,b.name) && exact(a.email,b.email) }
    static func matches(_ a: [Person]?, _ b: [Person]?) -> Bool {
        switch (a,b) {
        case (.none,.none): true
        case (.some(let a),.some(let b)): a.count == b.count && zip(a,b).allSatisfy { matches($0,$1) }
        default: false
        }
    }
    static func matches(_ a: Composition.Identity, _ b: Composition.Identity) -> Bool {
        a == b && exact(a.addressId,b.addressId) && exact(a.domainId,b.domainId) && exact(a.name,b.name) && exact(a.email,b.email)
    }
    static func matches(_ a: Composition.Selection, _ b: Composition.Selection) -> Bool {
        guard a == b, a.target.fields.allSatisfy({ exact($0.value,b.target.fields[$0.key] ?? "") }),
              exact(a.ownerUserId,b.ownerUserId), exact(a.revision,b.revision), same(a.updatedAt,b.updatedAt),
              same(a.bodyRevision,b.bodyRevision), same(a.archivedAt,b.archivedAt), same(a.parent,b.parent),
              exact(a.subject,b.subject), same(a.body,b.body), matches(a.from,b.from),
              matches(a.to,b.to), matches(a.cc,b.cc), matches(a.replyTo,b.replyTo),
              let aOptions = a.options, let bOptions = b.options,
              aOptions.count == bOptions.count, zip(aOptions,bOptions).allSatisfy({ matches($0,$1) }) else { return false }
        return zip(a.attachments,b.attachments).allSatisfy { exact($0.id,$1.id) && exact($0.filename,$1.filename) &&
            exact($0.contentType,$1.contentType) && exact($0.sha256,$1.sha256) && $0.size == $1.size }
    }
    fileprivate static func request(origin: SelfHostedOrigin, preflight: Bool = false, body: Data? = nil,
                        proof: RealSendProof? = nil) throws -> URLRequest {
        guard (body != nil) != (proof != nil), !preflight || body != nil,
              body.map({ $0.count <= requestLimit }) ?? true else { throw invalid }
        var parts = URLComponents(url:origin.url,resolvingAgainstBaseURL:false)
        parts?.path = path + (preflight ? "/preflight" : "")
        if let proof {
            guard proof.valid, scope(origin,proof.owner) == proof.scope else { throw denied }
            parts?.queryItems = [.init(name:"entityKind",value:"draft"),.init(name:"folder",value:"drafts"),.init(name:"id",value:proof.draftID)]
        }
        guard let url = parts?.url, origin.contains(url) else { throw denied }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.setValue(origin.url.absoluteString,forHTTPHeaderField:"Origin")
        } else if let proof {
            request.httpMethod = "GET"
            request.setValue(proof.operation,forHTTPHeaderField:"X-Composition-Operation-Id")
            request.setValue(proof.hash,forHTTPHeaderField:"X-Composition-Request-SHA256")
        }
        return request
    }
}

/// A read-only capability is scoped to the exact authenticated context that
/// asked for it. It is not sender readiness or permission to dispatch.
struct RealSendCapability: Sendable {
    fileprivate let origin: SelfHostedOrigin
    fileprivate let owner: String
    fileprivate let generation: UUID

    private init(origin: SelfHostedOrigin, owner: String, generation: UUID) {
        self.origin = origin; self.owner = owner; self.generation = generation
    }

    struct Probe: Sendable {
        let origin: SelfHostedOrigin
        let owner: String
        let generation: UUID

        init(origin: SelfHostedOrigin, owner: String, generation: UUID) throws {
            guard RealSendWire.identifier(owner) else { throw RealSendWire.invalid }
            self.origin = origin; self.owner = owner; self.generation = generation
        }
        func request() throws -> URLRequest {
            var parts = URLComponents(url:origin.url,resolvingAgainstBaseURL:false)
            parts?.path = RealSendWire.path + "/preflight"
            guard let url = parts?.url, origin.contains(url) else { throw RealSendWire.denied }
            var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
            request.httpMethod = "GET"
            request.setValue("application/json",forHTTPHeaderField:"Accept")
            request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
            return request
        }
        func checked(_ reply: PREPasswordSession.Reply, currentGeneration: UUID) throws -> RealSendCapability {
            typealias W = RealSendWire
            guard currentGeneration == generation, reply.status == 200 else { throw W.denied }
            let root = try strictWireObject(reply.body,limit:4096)
            guard Set(root.keys) == ["ok","requestId","data"], W.flag(root["ok"],true),
                  W.identifier(root["requestId"] as? String ?? ""), let data = root["data"] as? W.Object,
                  Set(data.keys) == ["version","action","simulation","available"], W.integer(data["version"]) == 2,
                  W.equal(data["action"],"real-send"), W.flag(data["simulation"],false), W.flag(data["available"],true)
            else { throw W.invalid }
            return .init(origin:origin,owner:owner,generation:generation)
        }
    }
}

/// Read-only preflight. Bcc is explicitly re-entered, never recovered from
/// selection; To and Cc come from its exact canonical visible recipients.
struct RealSendCommand: Sendable {
    fileprivate let selection: Composition.Selection
    fileprivate let origin: SelfHostedOrigin
    fileprivate let generation: UUID
    fileprivate let operation: String
    private let to, cc, bcc, replyTo: [Composition.Person]
    let preflight: Data

    init(selection: Composition.Selection, origin: SelfHostedOrigin, generation: UUID, capability: RealSendCapability, bcc: [Composition.Person],
         operation: String = "real-v1." + UUID().uuidString.lowercased()) throws {
        typealias W = RealSendWire
        let t = selection.target, from = selection.from
        guard capability.origin == origin, capability.owner == selection.ownerUserId, capability.generation == generation,
              selection.version == 1, selection.isDraft, t.valid, W.draftID(t.id), selection.archivedAt == nil,
              W.identifier(selection.ownerUserId), W.digest(selection.revision), W.operation(operation),
              let updated = selection.updatedAt, MailSummaryTimestamp.parse(updated) != nil,
              let counter = selection.attachmentRevision, (0...9_007_199_254_740_991).contains(counter),
              selection.bodyRevision.map(W.draftID) ?? true, selection.parent == nil,
              from.canSend, from.addressId == t.addressId, from.domainId == t.domainId,
              Composition.Person(name:from.name,email:from.email).valid,
              let options = selection.options, (1...100).contains(options.count),
              Set(options.map(\.addressId)).count == options.count,
              options.allSatisfy({ W.identifier($0.addressId) && W.identifier($0.domainId) &&
                  Composition.Person(name:$0.name,email:$0.email).valid && ($0.canSend || $0.canReceive) }),
              options.contains(where:{ W.matches($0,from) }),
              let to = selection.to, !to.isEmpty, let cc = selection.cc, let reply = selection.replyTo,
              reply.count <= 1, reply.allSatisfy({ person in
                  options.contains { $0.canReceive && W.exact($0.name,person.name) && W.exact($0.email,person.email) }
              }), selection.hasBcc == !bcc.isEmpty, [to,cc,bcc,reply].allSatisfy(Composition.Person.check),
              Composition.Person.unique(to + cc + bcc), selection.subject.utf8.count <= 998,
              !W.trimmed(selection.subject).isEmpty, selection.subject.rangeOfCharacter(from:.controlCharacters) == nil,
              let body = selection.body, !W.trimmed(body).isEmpty, !body.utf8.contains(0), body.utf8.count <= 1024 * 1024,
              W.supported(selection.attachments) else { throw W.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        func quote(_ s: String) throws -> String { String(decoding:try encoder.encode(s),as:UTF8.self) }
        func role(_ values: [Composition.Person]) throws -> String {
            try values.map { try "{\"name\":\(quote($0.name)),\"email\":\(quote($0.email))}" }.joined(separator:",")
        }
        let target = try "{\"entityKind\":\"draft\",\"id\":\(quote(t.id)),\"folder\":\"drafts\",\"addressId\":\(quote(t.addressId)),\"domainId\":\(quote(t.domainId))}"
        let ids = try selection.attachments.map { try quote($0.id) }.joined(separator:",")
        let pointer = try selection.bodyRevision.map(quote) ?? "null"
        let prefix = try "{\"ownerUserId\":\(quote(selection.ownerUserId)),\"target\":\(target)," +
            "\"operationId\":\(quote(operation)),\"revision\":\(quote(selection.revision)),\"expectedUpdatedAt\":\(quote(updated))," +
            "\"bodyRevision\":\(pointer),\"attachmentRevision\":\(counter),\"attachmentIds\":[\(ids)]," +
            "\"to\":[\(role(to))],\"cc\":[\(role(cc))],\"bcc\":[\(role(bcc))]}"
        preflight = Data(prefix.utf8)
        guard preflight.count <= W.requestLimit else { throw W.invalid }
        self.selection = selection; self.origin = origin; self.generation = generation; self.operation = operation
        self.to = to; self.cc = cc; self.bcc = bcc; self.replyTo = reply
    }

    func request() throws -> URLRequest { try RealSendWire.request(origin:origin,preflight:true,body:preflight) }
    #if FLAREMAIL_REAL_V2
    func matchesContext(origin: SelfHostedOrigin, owner: String, generation: UUID) -> Bool {
        self.origin == origin && self.generation == generation && RealSendWire.exact(selection.ownerUserId,owner)
    }
    #endif

    func review(_ bytes: Data) throws -> RealSendReview {
        typealias W = RealSendWire
        let p = try W.payload(bytes,member:"preview",limit:3 * 1024 * 1024)
        let t = selection.target, sender = selection.from, from = Composition.Person(name:sender.name,email:sender.email)
        guard Set(p.keys) == ["version","simulation","ownerUserId","entityKind","id","folder","addressId","domainId",
            "revision","identityRevision","operationId","from","to","cc","bccCount","replyTo","subject","text","messageId",
            "inReplyTo","references","attachments","payloadSha256","objectPinsSha256","previewSha256"],
              W.equal(p["ownerUserId"],selection.ownerUserId), W.equal(p["operationId"],operation), W.equal(p["id"],t.id),
              W.equal(p["addressId"],t.addressId), W.equal(p["domainId"],t.domainId), W.equal(p["revision"],selection.revision),
              let identity = p["identityRevision"] as? String, W.digest(identity),
              let payloadSHA = p["payloadSha256"] as? String, W.digest(payloadSHA),
              let objectsSHA = p["objectPinsSha256"] as? String, W.digest(objectsSHA),
              W.person(from,p["from"]), W.people(to,p["to"]), W.people(cc,p["cc"]), W.people(replyTo,p["replyTo"]),
              W.integer(p["bccCount"]) == bcc.count, W.files(selection.attachments,p["attachments"]),
              let subject = p["subject"] as? String, W.exact(subject,W.trimmed(selection.subject)),
              let body = selection.body, let text = p["text"] as? String, W.validText(text,body:W.trimmed(body)),
              let domain = sender.email.split(separator:"@").last, let message = p["messageId"] as? String,
              W.exact(message,"<\(operation)@\(domain)>") else { throw W.invalid }
        let parent = try W.thread(p["inReplyTo"],multiple:false), refs = try W.thread(p["references"],multiple:true)
        guard W.threadValid(parent,refs,message:message) else { throw W.invalid }
        var frames: [String?] = ["flaremail-confirmed-real-v2",selection.ownerUserId,operation,"draft",t.id,"drafts",t.addressId,t.domainId,
                                 selection.revision,identity,from.name,from.email]
        for role in [to,cc,bcc,replyTo] { frames += W.role(role) }
        frames += [subject,text,message,parent,refs,String(selection.attachments.count)]
        for file in selection.attachments { frames += [file.id,file.filename,file.contentType,String(file.size),file.sha256] }
        frames += [payloadSHA,objectsSHA]
        let preview = W.shaFrames(frames)
        guard W.equal(p["previewSha256"],preview) else { throw W.invalid }
        var confirm = Data(preflight.dropLast())
        confirm.append(contentsOf:",\"confirm\":true,\"previewSha256\":\"\(preview)\"}".utf8)
        let proof = RealSendProof(scope:W.scope(origin,selection.ownerUserId),operation:operation,hash:CreateProof.sum(confirm),
            draftID:t.id,previewHash:preview,owner:selection.ownerUserId,addressID:t.addressId,domainID:t.domainId)
        guard confirm.count <= W.requestLimit, proof.valid else { throw W.invalid }
        return RealSendReview(command:self,from:from,to:to,cc:cc,bcc:bcc,replyTo:replyTo,subject:subject,text:text,messageId:message,
            inReplyTo:parent,references:refs,attachments:selection.attachments,identityRevision:identity,payloadSha256:payloadSHA,
            objectPinsSha256:objectsSHA,proof:proof,confirmation:confirm)
    }
}

/// In-memory review only; never encode, log or persist this value.
struct RealSendReview: Sendable, Identifiable {
    let id = UUID()
    fileprivate let command: RealSendCommand
    let from: Composition.Person
    let to, cc, bcc, replyTo: [Composition.Person]
    let subject, text, messageId: String
    let inReplyTo, references: String?
    let attachments: [Composition.File]
    let identityRevision, payloadSha256, objectPinsSha256: String
    let proof: RealSendProof
    fileprivate let confirmation: Data

    fileprivate func matches(selection: Composition.Selection, origin: SelfHostedOrigin, generation: UUID,
                             bcc: [Composition.Person]) -> Bool {
        command.origin == origin && command.generation == generation && RealSendWire.matches(command.selection,selection) &&
            RealSendWire.matches(self.bcc,bcc) && proof.hash == CreateProof.sum(confirmation)
    }
}

/// A live-only handoff; no confirmation can be reconstructed from the durable
/// receipt pin. Burn before exposing bytes, including on cancellation or drift.
@MainActor final class RealSendHandoff {
    private let store: RealSendStore
    nonisolated let proof: RealSendProof
    private let generation: UUID
    private var live: (URLRequest,RealSendReview)?

    fileprivate init(store: RealSendStore, review: RealSendReview, generation: UUID, request: URLRequest) {
        self.store = store; self.proof = review.proof; self.generation = generation; self.live = (request,review)
    }
    func take(currentSelection: Composition.Selection, generation current: UUID, bcc: [Composition.Person]) throws -> URLRequest {
        let frozen = live
        live = nil
        guard current == generation, !Task.isCancelled, let (request,review) = frozen,
              review.matches(selection:currentSelection,origin:store.origin,generation:current,bcc:bcc),
              try store.pending() == proof else { throw RealSendWire.denied }
        return request
    }
    #if FLAREMAIL_REAL_V2
    /// Burn the in-memory handoff if authorization/editor context is lost
    /// even before `take`. The write-ahead proof stays for lookup only.
    func discard() { live = nil }
    #endif
}

#if FLAREMAIL_REAL_V2
extension RealSendProof {
    func lookupRequest(origin: SelfHostedOrigin) throws -> URLRequest {
        try RealSendWire.request(origin:origin,proof:self)
    }
}
#endif

@MainActor struct RealSendStore {
    let origin: SelfHostedOrigin
    let owner: String
    let root: URL?

    init(origin: SelfHostedOrigin, owner: String, root: URL? = nil) throws {
        guard RealSendWire.identifier(owner) else { throw RealSendWire.invalid }
        self.origin = origin; self.owner = owner; self.root = root
    }

    private func ledger(_ key: String? = nil) throws -> OperationLedger<RealSendProof> {
        try OperationLedger(origin:origin.url,owner:owner + (key ?? ""),root:root)
    }
    func pending() throws -> RealSendProof? {
        guard let proof = try ledger().load() else { return nil }
        guard proof.scope == RealSendWire.scope(origin,owner), proof.owner == owner else { throw RealSendWire.denied }
        return proof
    }
    private func requireFree(_ draft: String, _ operation: String) throws {
        guard try pending() == nil, try ledger("\nconsumed\n" + draft).load() == nil,
              try ledger("\noperation\n" + operation).load() == nil else { throw RealSendWire.denied }
    }
    func prepare(selection: Composition.Selection, generation: UUID, capability: RealSendCapability, bcc: [Composition.Person],
                 operation: String = "real-v1." + UUID().uuidString.lowercased()) throws -> RealSendCommand {
        let command = try RealSendCommand(selection:selection,origin:origin,generation:generation,capability:capability,bcc:bcc,operation:operation)
        guard selection.ownerUserId == owner, capability.owner == owner, capability.origin == origin,
              capability.generation == generation else { throw RealSendWire.denied }
        try requireFree(selection.reference,operation)
        return command
    }
    /// The caller must supply the current verified selection, auth generation
    /// and explicitly entered Bcc again at the one user-confirmed action.
    func reserve(_ review: RealSendReview, currentSelection: Composition.Selection, generation: UUID,
                 bcc: [Composition.Person]) throws -> RealSendHandoff {
        let proof = review.proof
        guard !Task.isCancelled, proof.valid, proof.owner == owner, proof.scope == RealSendWire.scope(origin,owner),
              review.matches(selection:currentSelection,origin:origin,generation:generation,bcc:bcc) else { throw RealSendWire.denied }
        try requireFree(proof.draftID,proof.operation)
        let request = try RealSendWire.request(origin:origin,body:review.confirmation)
        try ledger().reserve(proof)
        return RealSendHandoff(store:self,review:review,generation:generation,request:request)
    }
    /// Recovery is always read-only, even after crash-before-dispatch or 404.
    func lookup() throws -> URLRequest? {
        guard let proof = try pending() else { return nil }
        return try RealSendWire.request(origin:origin,proof:proof)
    }
    // Explicit lookup of a previously consumed draft (e.g. after a crash
    // between showing a terminal receipt and refreshing the mailbox). Both
    // history indices must agree. A partially moved proof stays pending.
    private func completed(draftID: String) throws -> RealSendProof? {
        guard RealSendWire.draftID(draftID) else { throw RealSendWire.invalid }
        guard let proof = try ledger("\nconsumed\n" + draftID).load() else { return nil }
        guard proof.draftID == draftID, proof.owner == owner, proof.scope == RealSendWire.scope(origin,owner),
              try ledger("\noperation\n" + proof.operation).load() == proof else { throw RealSendWire.denied }
        guard try pending() != proof else { return nil }
        return proof
    }
    // Typed recovery pin for the current draft only. The transport still
    // validates exact authenticated origin and Owner before its GET.
    func completedProof(draftID: String) throws -> RealSendProof? { try completed(draftID:draftID) }

    func lookupCompleted(draftID: String) throws -> URLRequest? {
        guard let proof = try completed(draftID:draftID) else { return nil }
        return try RealSendWire.request(origin:origin,proof:proof)
    }
    func observeCompleted(draftID: String, reply: PREPasswordSession.Reply) throws -> RealSendObservation {
        guard let proof = try completed(draftID:draftID) else { throw RealSendWire.denied }
        guard reply.status == 200 else { return .unconfirmed }
        let receipt = try proof.receipt(reply.body)
        // Do not downgrade an already terminal operation based on an
        // inconsistent observation. Keep both permanent indices intact.
        guard receipt.outcome != .unknown else { throw RealSendWire.invalid }
        return .receipt(receipt)
    }
    func observe(_ proof: RealSendProof, reply: PREPasswordSession.Reply) throws -> RealSendObservation {
        guard try pending() == proof else { throw RealSendWire.denied }
        guard reply.status == 200 else { return .unconfirmed }
        let receipt = try proof.receipt(reply.body)
        guard receipt.outcome != .unknown else { return .receipt(receipt) }
        // Preserve the exclusive slot until both permanent indices are
        // durable. Partial completion can only be repaired from the same GET.
        for history in try [ledger("\nconsumed\n" + proof.draftID),ledger("\noperation\n" + proof.operation)] {
            if try history.load() == nil { try history.reserve(proof) }
            guard try history.load() == proof else { throw RealSendWire.denied }
        }
        try ledger().finish(proof)
        return .receipt(receipt)
    }
}
#endif
