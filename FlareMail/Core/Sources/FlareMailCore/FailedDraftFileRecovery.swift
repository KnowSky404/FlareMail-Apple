#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Dormant schema 53–56 failed-file metadata contract. Deliberately separate
/// from Composition.Selection, binary attachment operations and real send.
/// A clear metadata result is not evidence that any ready object exists.
enum FailedDraftFileRecovery {
    private typealias W = RealSendWire
    private static let root = "/api/workspace/composition/v1/attachments"
    private static let selectionPath = root + "/recovery/selection"
    private static let abandonPath = root + "/recovery/abandon"
    private static let limit = 8192
    private static let maxCounter = 9_007_199_254_740_991

    private static func safeID(_ value: String) -> Bool {
        W.identifier(value) && value != "." && value != ".." && !value.lowercased().hasPrefix("email:")
    }
    private static func schema(_ value: Int) -> Bool { (53...56).contains(value) }
    private static func revision(_ value: String) -> Bool {
        value.hasPrefix("fr1.") && W.digest(String(value.dropFirst(4)))
    }
    private static func counter(_ value: Int) -> Bool { (0..<maxCounter).contains(value) }
    private static func scopeKey(_ origin: SelfHostedOrigin,_ owner: String) -> String {
        CreateProof.sum(Data((origin.url.absoluteString + "\n" + owner).utf8))
    }

    /// The caller must obtain the actual authenticated schema and a current
    /// unsearched managed Drafts row. Capture no subject, body, Bcc or email
    /// in the scope, and reconstruct it after asynchronous reads to check the
    /// same generation, grant and list row/page.
    struct Scope: Sendable, Equatable {
        let origin: SelfHostedOrigin
        let owner: String
        let target: Organization.Target
        let schemaVersion: Int
        let generation, grant, row, page: UUID
        fileprivate let observedAt: String

        init(origin: SelfHostedOrigin, schemaVersion: Int, generation: UUID, grant: UUID,
             source: Composition.Source, directoryBytes: Data) throws {
            let target = source.target
            guard schema(schemaVersion), target.entityKind == "draft", target.folder == "drafts", target.valid,
                  [target.id,target.addressId,target.domainId].allSatisfy(safeID),
                  source.archive == nil, source.createdBinding == nil, source.readerBinding == nil,
                  W.identifier(source.owner), source.option.kind == .address,
                  source.option.owner.map({ W.exact($0,source.owner) }) == true,
                  W.exact(source.option.key,target.addressId), W.exact(source.option.domainID,target.domainId),
                  MailSummaryTimestamp.parse(source.date) != nil else { throw W.denied }
            let raw = try strictWireObject(directoryBytes,limit:128*1024)
            guard let data = raw["data"] as? W.Object, let domains = data["domains"] as? [W.Object],
                  let addresses = data["addresses"] as? [W.Object],
                  domains.allSatisfy({ W.equal($0["owner_user_id"],source.owner) }),
                  addresses.allSatisfy({ W.equal($0["owner_user_id"],source.owner) }),
                  domains.filter({ W.equal($0["id"],target.domainId) }).count == 1,
                  addresses.filter({ W.equal($0["id"],target.addressId) &&
                      W.equal($0["domain_id"],target.domainId) && W.equal($0["email"],source.option.name) }).count == 1
            else { throw W.denied }
            var check = Organization(); try check.checkDirectory(directoryBytes)
            let directory = try VerifiedCollection.Directory(directoryBytes)
            guard W.exact(directory.owner,source.owner), directory.permits(source.option,receiving:false),
                  directory.options.filter({ $0.kind == .address && W.exact($0.key,target.addressId) &&
                      W.exact($0.domainID,target.domainId) &&
                      $0.owner.map({ W.exact($0,source.owner) }) == true &&
                      W.exact($0.name,source.option.name) }).count == 1 else { throw W.denied }
            self.origin = origin; owner = source.owner; self.target = target; self.schemaVersion = schemaVersion
            self.generation = generation; self.grant = grant; row = source.token; page = source.page; observedAt = source.date
        }
    }

    /// Authentication-bound transport-family discovery, not send capability.
    enum ModeProbe {
        static let path = "/api/workspace/send-mode"
        static func request(_ origin: SelfHostedOrigin) -> URLRequest {
            var request = URLRequest(url:origin.url.appending(path:path),cachePolicy:.reloadIgnoringLocalCacheData)
            request.httpMethod = "GET"; headers(&request)
            return request
        }
        static func inspect(_ candidate: URLRequest,origin: SelfHostedOrigin) throws {
            let expected = request(origin)
            guard candidate.url == expected.url, candidate.httpMethod == "GET",
                  candidate.httpBody == nil, candidate.httpBodyStream == nil,
                  candidate.cachePolicy == expected.cachePolicy,
                  candidate.allHTTPHeaderFields == expected.allHTTPHeaderFields else { throw W.denied }
        }
        static func parse(_ reply: PREPasswordSession.Reply,owner: String) throws -> Int {
            let data = try response(reply,keys:["version","ownerUserId","schemaVersion","mode"])
            guard W.integer(data["version"]) == 1,W.identifier(owner),W.equal(data["ownerUserId"],owner),
                  let version = W.integer(data["schemaVersion"]),schema(version),
                  W.equal(data["mode"],"real-v2") else { throw W.denied }
            return version
        }
    }

    // A normal composition 409 is only a reason to investigate, never
    // authority. Require the documented conflict code and positive, strict
    // active-detail evidence before offering failed-file recovery.
    static func compositionConflict(_ reply: PREPasswordSession.Reply) -> Bool {
        CompositionProof.rejection(reply.body,status:reply.status) && reply.status == 409
    }

    /// Only this exact ordinary draft selection conflict may preserve a
    /// bounded response body in the actual URLSession loader. No other
    /// error gains response retention or authority.
    enum ConflictTransport {
        static let path = "/api/workspace/composition/v1/selection"
        static let limit = 16*1024
        static func permits(_ request: URLRequest,response: HTTPURLResponse,origin: SelfHostedOrigin) -> Bool {
            let names = (request.allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() }
            guard names.count == 3,Set(names) == ["origin","content-type","cache-control"],
                  let url = request.url,origin.contains(url),
                  URLComponents(url:url,resolvingAgainstBaseURL:false)?.percentEncodedPath == path,
                  url.query == nil,request.httpMethod == "POST",request.httpBodyStream == nil,
                  request.cachePolicy == .reloadIgnoringLocalCacheData,
                  request.value(forHTTPHeaderField:"Origin") == origin.url.absoluteString,
                  request.value(forHTTPHeaderField:"Content-Type") == "application/json",
                  request.value(forHTTPHeaderField:"Cache-Control") == "no-store",
                  let bytes = request.httpBody, let fields = try? strictWireObject(bytes,limit:8192),
                  Set(fields.keys) == ["ownerUserId","target"],let owner = fields["ownerUserId"] as? String,W.identifier(owner),
                  let target = fields["target"] as? W.Object,Set(target.keys) == ["entityKind","folder","id","addressId","domainId"],
                  W.equal(target["entityKind"],"draft"),W.equal(target["folder"],"drafts"),
                  ["id","addressId","domainId"].allSatisfy({ (target[$0] as? String).map(safeID) == true }),
                  response.statusCode == 409,response.url == url,response.mimeType == "application/json",
                  response.expectedContentLength <= limit,response.value(forHTTPHeaderField:"Content-Range") == nil
            else { return false }
            let cache = response.value(forHTTPHeaderField:"Cache-Control")?.split(separator:",").map {
                $0.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
            } ?? []
            return cache.contains("private") && cache.contains("no-store") && !cache.contains("public")
        }
        static func checkedBody(_ data: Data) -> Data {
            guard data.count <= limit,compositionConflict(.init(status:409,body:data)) else { return Data() }
            return data
        }
    }

    // Existing active detail endpoint (backend apiSuccess always supplies
    // private/no-store). Stream the same 512 KiB client ceiling, instead of
    // buffering uncontrolled bytes before the legacy post-read size check.
    enum ActiveDetailTransport {
        static let limit = 512*1024
        private static func draftPath(_ path: String) -> Bool {
            path.wholeMatch(of:#/\/api\/workspace\/drafts\/[A-Za-z0-9_-]{1,128}/#) != nil
        }
        static func handles(_ request: URLRequest) -> Bool {
            guard let url = request.url,draftPath(url.path),
                  let parts = URLComponents(url:url,resolvingAgainstBaseURL:false) else { return false }
            return parts.queryItems?.contains(where:{ $0.name == "active" }) == true
        }
        static func inspect(_ request: URLRequest,origin: SelfHostedOrigin) throws {
            guard let url = request.url,origin.contains(url),let parts = URLComponents(url:url,resolvingAgainstBaseURL:false),
                  draftPath(parts.percentEncodedPath),parts.percentEncodedPath == url.path,
                  parts.percentEncodedQuery == "active=1",request.httpMethod == "GET",
                  request.httpBody == nil,request.httpBodyStream == nil,
                  (request.allHTTPHeaderFields ?? [:]).isEmpty else { throw W.denied }
        }
        static func validateSuccess(_ response: HTTPURLResponse,request: URLRequest) throws {
            try Transport.validateSuccess(response,request:request,limit:limit)
        }
    }

    struct IncompleteDetail: Sendable {
        let scope: Scope
        private let body: String?, counter: Int, readyCount: Int, files: [File], status: Status

        static func parse(_ bytes: Data,source: Composition.Source,scope: Scope) throws -> Self {
            let root = try strictWireObject(bytes,limit:512*1024)
            guard Set(root.keys) == ["ok","requestId","data"], W.flag(root["ok"],true),
                  W.identifier(root["requestId"] as? String ?? ""),let data = root["data"] as? W.Object,
                  Set(data.keys) == ["message","html","bodyRevision","attachmentRevision","attachments","receipt"],
                  let m = data["message"] as? W.Object, W.equal(data["html"],""),W.equal(m["html"],""),
                  scope.target == source.target, W.exact(scope.owner,source.owner),scope.row == source.token,scope.page == source.page,
                  W.equal(m["id"],source.target.id),W.equal(m["folder"],"drafts"),W.equal(m["source"],"workspace"),
                  W.equal(m["senderAddressId"],source.target.addressId),W.equal(m["fromEmail"],source.option.name),
                  m["entityKind"].map({ W.equal($0,"draft") }) ?? true,
                  m["ownerUserId"].map({ W.equal($0,scope.owner) }) ?? true,
                  m["status"].map({ W.equal($0,"active") }) ?? true,
                  ["deletedAt","archivedAt","quarantinedAt","messageId"].allSatisfy({ m[$0] == nil || m[$0] is NSNull }),
                  W.equal(m["sentAt"],source.date),W.equal(m["deliveryStatus"],"draft"),
                  let subject = m["subject"] as? String, W.exact(subject,source.subject), clean(subject,max:4096,controls:false),
                  let bodyText = m["body"] as? String, clean(bodyText,max:1024*1024),
                  let fromName = m["fromName"] as? String,Composition.Person(name:fromName,email:source.option.name).valid,
                  let to = people(m["toAddresses"]),people(m["ccAddresses"]) != nil,
                  people(m["bccAddresses"]) != nil,people(m["replyToAddresses"]) != nil,
                  W.equal(m["toEmail"],to.first?.email ?? ""),let toName = m["toName"] as? String,clean(toName,max:800),
                  let preview = m["preview"] as? String,clean(preview,max:2048),
                  (W.flag(m["read"],true) || W.flag(m["read"],false)),
                  (W.flag(m["starred"],true) || W.flag(m["starred"],false)),
                  let labels = m["labels"] as? [String],labels.count <= 32,labels.allSatisfy({ clean($0,max:256) }),
                  ["inReplyTo","references"].allSatisfy({ key in m[key] == nil || m[key] is NSNull || (m[key] as? String).map({ clean($0,max:8192) }) == true }),
                  let counter = W.integer(data["attachmentRevision"]),FailedDraftFileRecovery.counter(counter),
                  let rows = data["attachments"] as? [W.Object], (1...10).contains(rows.count),
                  W.flag(m["hasAttachments"],true),let r = data["receipt"] as? W.Object,
                  Set(r.keys) == ["version","ownerUserId","entityKind","folder","id","status","updatedAt","bodyRevision","attachmentRevision"],
                  W.integer(r["version"]) == 1,W.equal(r["ownerUserId"],scope.owner),W.equal(r["entityKind"],"draft"),
                  W.equal(r["folder"],"drafts"),W.equal(r["status"],"active"),W.equal(r["id"],source.target.id),
                  W.equal(r["updatedAt"],scope.observedAt),W.integer(r["attachmentRevision"]) == counter
            else { throw W.invalid }
            let body = try W.optional(data["bodyRevision"])
            guard body.map(safeID) ?? true,W.same(body,try W.optional(r["bodyRevision"])) else { throw W.invalid }
            var seen = Set<String>(), ready = 0, uploading = false, failed: [File] = []
            for f in rows {
                guard Set(f.keys) == ["id","filename","contentType","size","inline","contentId","disposition","state","sha256"],
                      let id = f["id"] as? String,safeID(id),seen.insert(id).inserted,
                      let filename = f["filename"] as? String,DraftAttachments.safeName(filename),
                      let mime = f["contentType"] as? String,DraftAttachments.mime(mime),
                      let size = W.integer(f["size"]),(0...8*1024*1024).contains(size),
                      W.flag(f["inline"],false),f["contentId"] is NSNull,W.equal(f["disposition"],"attachment"),
                      let state = f["state"] as? String,["ready","failed","uploading"].contains(state) else { throw W.invalid }
                let digest = try W.optional(f["sha256"])
                guard digest.map(W.digest) ?? (state != "ready") else { throw W.invalid }
                switch state {
                case "ready": ready += 1
                case "uploading": uploading = true
                default: failed.append(.init(id:id,filename:filename,contentType:mime,size:size))
                }
            }
            guard uploading || !failed.isEmpty else { throw W.invalid }
            return .init(scope:scope,body:body,counter:counter,readyCount:ready,files:uploading ? [] : failed,
                         status:uploading ? .uploading : .failed)
        }

        private static func clean(_ value: String,max: Int,controls: Bool = true) -> Bool {
            value.utf8.count <= max && !value.utf8.contains(0) &&
                (controls || !value.unicodeScalars.contains { [.control,.format,.lineSeparator,.paragraphSeparator].contains($0.properties.generalCategory) })
        }
        private static func people(_ value: Any?) -> [Composition.Person]? {
            guard let rows = value as? [W.Object],rows.count <= 50 else { return nil }
            let people = rows.compactMap { row -> Composition.Person? in
                guard Set(row.keys) == ["name","email"],let name = row["name"] as? String,let email = row["email"] as? String else { return nil }
                return .init(name:name,email:email)
            }
            return people.count == rows.count && Composition.Person.check(people) ? people : nil
        }
        @MainActor func matches(_ selection: Selection) -> Bool {
            let snapshot = selection.snapshot
            return selection.scope == scope && W.same(snapshot.body,body) && snapshot.counter == counter &&
                snapshot.readyCount == readyCount && snapshot.status == status && snapshot.files.count == files.count &&
                files.allSatisfy { pin in snapshot.files.contains(where:{ $0.matches(pin) }) }
        }
    }

    enum Status: String, Sendable { case failed, clear, uploading }
    struct File: Identifiable, Sendable {
        let id, filename, contentType: String
        let size: Int

        fileprivate func matches(_ other: File) -> Bool {
            W.exact(id,other.id) && W.exact(filename,other.filename) &&
                W.exact(contentType,other.contentType) && size == other.size
        }
    }

    fileprivate struct Snapshot: Sendable {
        let revision, updatedAt: String
        let body: String?
        let counter, readyCount: Int
        let files: [File]
        let status: Status

        static func parse(_ reply: PREPasswordSession.Reply, scope: Scope, at expectedTime: String) throws -> Self {
            let data = try response(reply,keys:["version","ownerUserId","target","schemaVersion","revision","updatedAt",
                                                "bodyRevision","attachmentRevision","readyCount","failed","status"])
            guard W.integer(data["version"]) == 1, W.equal(data["ownerUserId"],scope.owner),
                  DraftLineageWire.target(data["target"],matches:scope.target), W.integer(data["schemaVersion"]) == scope.schemaVersion,
                  let rev = data["revision"] as? String, FailedDraftFileRecovery.revision(rev),
                  let time = data["updatedAt"] as? String, W.exact(time,expectedTime), MailSummaryTimestamp.parse(time) != nil,
                  let count = W.integer(data["attachmentRevision"]), FailedDraftFileRecovery.counter(count), let ready = W.integer(data["readyCount"]),
                  (0...10).contains(ready), let failed = data["failed"] as? [W.Object], failed.count <= 10-ready,
                  let rawStatus = data["status"] as? String, let status = Status(rawValue:rawStatus),
                  (status == .failed) == !failed.isEmpty, status != .uploading || ready < 10 else { throw W.invalid }
            let body = try W.optional(data["bodyRevision"])
            guard body.map(safeID) ?? true else { throw W.invalid }
            var ids = Set<String>()
            let files = try failed.map { raw -> File in
                guard Set(raw.keys) == ["id","filename","contentType","size"],
                      let id = raw["id"] as? String, safeID(id), ids.insert(id).inserted,
                      let name = raw["filename"] as? String, DraftAttachments.safeName(name),
                      let mime = raw["contentType"] as? String, DraftAttachments.mime(mime),
                      let size = W.integer(raw["size"]), (0...8*1024*1024).contains(size)
                else { throw W.invalid }
                return .init(id:id,filename:name,contentType:mime,size:size)
            }
            return .init(revision:rev,updatedAt:time,body:body,counter:count,readyCount:ready,files:files,status:status)
        }

        func matches(_ other: Snapshot) -> Bool {
            W.exact(revision,other.revision) && W.exact(updatedAt,other.updatedAt) &&
            W.same(body,other.body) && counter == other.counter && readyCount == other.readyCount &&
            status == other.status && files.count == other.files.count &&
            zip(files,other.files).allSatisfy { $0.0.matches($0.1) }
        }

        func commitment(schema: Int, remaining: [File], selectedID: String) -> String {
            // Length-framed exact UTF-8; no names or file contents survive in
            // the durable marker, including on later GET-only recovery.
            var fields: [String?] = ["flaremail-native-failed-abandon-v1",String(schema),body,
                                     String(readyCount),remaining.isEmpty ? "clear" : "failed",
                                     selectedID,String(remaining.count)]
            for f in remaining { fields += [f.id,f.filename,f.contentType,String(f.size)] }
            return W.shaFrames(fields)
        }
    }

    /// Read-only POST of a current managed Drafts row. No guessed attachment
    /// ID, legacy fallback, ready composition object or upload bytes.
    struct SelectionQuery: Sendable {
        let scope: Scope
        private let issuedAt = ContinuousClock.now
        func request() throws -> URLRequest { try selectionRequest(scope) }
        @MainActor func checked(_ reply: PREPasswordSession.Reply, current: Scope) throws -> Selection {
            guard scope == current else { throw W.denied }
            return .init(scope:scope,snapshot:try Snapshot.parse(reply,scope:scope,at:scope.observedAt),queryIssuedAt:issuedAt)
        }
    }

    /// MainActor one-use choice. A readback Result below cannot create a
    /// second choice; returning to the current managed row and reading again
    /// is required for another explicit abandon.
    @MainActor final class Selection {
        fileprivate let scope: Scope
        fileprivate let snapshot: Snapshot
        private let queryIssuedAt: ContinuousClock.Instant
        private var unused = true
        var status: Status { snapshot.status }
        var readyCount: Int { snapshot.readyCount }
        var failed: [File] { snapshot.files }

        fileprivate init(scope: Scope,snapshot: Snapshot,queryIssuedAt: ContinuousClock.Instant) {
            self.scope = scope; self.snapshot = snapshot; self.queryIssuedAt = queryIssuedAt
        }

        func review(attachmentID: String, current: Scope) throws -> Review {
            guard unused, scope == current, snapshot.status == .failed, snapshot.counter < maxCounter-1,
                  let selected = snapshot.files.first(where:{ W.exact($0.id,attachmentID) }) else { throw W.denied }
            unused = false
            let operationID = String(Int(Date().timeIntervalSince1970)) + "." + UUID().uuidString.lowercased()
            let fields: W.Object = ["ownerUserId":scope.owner,"target":scope.target.fields,"schemaVersion":scope.schemaVersion,
                "revision":snapshot.revision,"expectedUpdatedAt":snapshot.updatedAt,"bodyRevision":snapshot.body as Any? ?? NSNull(),
                "attachmentRevision":snapshot.counter,"attachmentId":selected.id,"operationId":operationID,"confirm":true]
            let bytes = try encoded(fields)
            let remaining = snapshot.files.filter { !W.exact($0.id,selected.id) }
            let proof = Proof(version:1,scope:scopeKey(scope.origin,scope.owner),owner:scope.owner,draftID:scope.target.id,
                              addressID:scope.target.addressId,domainID:scope.target.domainId,schemaVersion:scope.schemaVersion,
                              revision:snapshot.revision,previous:snapshot.updatedAt,bodyRevision:snapshot.body ?? "",
                              counter:snapshot.counter,attachmentID:selected.id,operation:operationID,hash:CreateProof.sum(bytes),
                              expectedMetadataSHA:snapshot.commitment(schema:scope.schemaVersion,remaining:remaining,selectedID:selected.id))
            guard proof.current else { throw W.invalid }
            return .init(scope:scope,snapshot:snapshot,selected:selected,proof:proof,bytes:bytes)
        }

        fileprivate func takeMatching(_ expected: Snapshot,scope: Scope,after reviewTime: ContinuousClock.Instant) -> Bool {
            // Parsing an earlier query response again after review does not
            // give it new authority. The next query must begin after review.
            guard unused, queryIssuedAt > reviewTime, self.scope == scope, snapshot.matches(expected) else { return false }
            unused = false
            return true
        }
    }

    @MainActor final class Review {
        let selected: File
        let proof: Proof
        private let scope: Scope
        private let snapshot: Snapshot
        private var bytes: Data?
        private let reviewedAt = ContinuousClock.now

        fileprivate init(scope: Scope,snapshot: Snapshot,selected: File,proof: Proof,bytes: Data) {
            self.scope = scope; self.snapshot = snapshot; self.selected = selected; self.proof = proof; self.bytes = bytes
        }
        func cancel() { bytes = nil }

        /// A fresh read of the exact original scope and selection is mandatory.
        /// Take the only POST after an exact, synchronous reservation by the
        /// future coordinator. Neither constructing this plan nor reserving
        /// the proof executes a network request. A failed attempt is consumed.
        func confirm(current: Scope, fresh: Selection, reserve: (Proof) throws -> Void) throws -> Confirmation {
            guard let body = bytes else { throw W.denied }
            bytes = nil
            guard .now < reviewedAt.advanced(by:.seconds(300)), scope == current,
                  fresh.takeMatching(snapshot,scope:scope,after:reviewedAt), proof.matches(scope),
                  proof.current, CreateProof.sum(body) == proof.hash else { throw W.denied }
            let request = try post(scope:scope,path:abandonPath,body:body)
            let receipt = try ReceiptQuery(proof:proof,scope:scope)
            try reserve(proof)
            return .init(request:request,receipt:receipt)
        }
    }

    /// Volatile single-use handoff. The original request is not a public
    /// descriptor or reconstructible from the persisted proof. The actor
    /// must also verify its live auth epoch and caller's current grant.
    @MainActor final class Confirmation {
        nonisolated let receipt: ReceiptQuery
        private var live: URLRequest?

        fileprivate init(request: URLRequest, receipt: ReceiptQuery) {
            live = request; self.receipt = receipt
        }
        func discard() { live = nil }
        func take(current: Scope, store: Store) throws -> URLRequest {
            guard let request = live else { throw W.denied }
            live = nil // burn before scope, reservation and cancellation checks
            let proof = receipt.proof
            guard !Task.isCancelled, current == receipt.scope, proof.current, proof.matches(current),
                  store.matches(current), try store.pending() == proof, let bytes = request.httpBody, CreateProof.sum(bytes) == proof.hash
            else { throw W.denied }
            return request
        }
    }

    /// Dormant opaque marker; deliberately distinct from the normal ready
    /// file proof. Future transport/model integration must share the existing
    /// Owner mutation admission with both marker kinds and every other draft
    /// mutation, then reserve this marker before taking the one POST.
    struct Proof: LedgerProof {
        static let namespace = "DraftFailedFileReceipt-v1"
        static let fixture = "--fixture-composition"
        let version: Int
        let scope, owner, draftID, addressID, domainID: String
        let schemaVersion: Int
        let revision, previous, bodyRevision: String
        let counter: Int
        let attachmentID, operation, hash, expectedMetadataSHA: String

        var valid: Bool {
            version == 1 && W.digest(scope) && W.identifier(owner) &&
                [draftID,addressID,domainID,attachmentID].allSatisfy(safeID) && schema(schemaVersion) &&
                FailedDraftFileRecovery.revision(revision) && MailSummaryTimestamp.parse(previous) != nil &&
                (bodyRevision.isEmpty || safeID(bodyRevision)) && FailedDraftFileRecovery.counter(counter) &&
                CreateProof(operation:operation,hash:hash).valid && W.digest(expectedMetadataSHA)
        }
        var current: Bool { valid && CreateProof(operation:operation,hash:hash).current }

        static func decodeStored(_ bytes: Data) throws -> Self {
            let raw = try strictWireObject(bytes,limit:4096)
            guard Set(raw.keys) == ["version","scope","owner","draftID","addressID","domainID","schemaVersion","revision",
                                    "previous","bodyRevision","counter","attachmentID","operation","hash","expectedMetadataSHA"],
                  W.integer(raw["version"]) == 1, W.integer(raw["schemaVersion"]) != nil,
                  W.integer(raw["counter"]) != nil else { throw W.invalid }
            let value = try JSONDecoder().decode(Self.self,from:bytes)
            let strings = ["scope":value.scope,"owner":value.owner,"draftID":value.draftID,"addressID":value.addressID,
                           "domainID":value.domainID,"revision":value.revision,"previous":value.previous,"bodyRevision":value.bodyRevision,
                           "attachmentID":value.attachmentID,"operation":value.operation,"hash":value.hash,
                           "expectedMetadataSHA":value.expectedMetadataSHA]
            guard value.valid, W.integer(raw["schemaVersion"]) == value.schemaVersion, W.integer(raw["counter"]) == value.counter,
                  strings.allSatisfy({ W.equal(raw[$0.key],$0.value) }) else { throw W.invalid }
            return value
        }
        func matches(_ current: Scope) -> Bool {
            valid && W.exact(scope,scopeKey(current.origin,current.owner)) && W.exact(owner,current.owner) &&
                current.schemaVersion == schemaVersion && W.exact(current.target.id,draftID) &&
                W.exact(current.target.addressId,addressID) && W.exact(current.target.domainId,domainID)
        }
        fileprivate var fileReceipt: FileProof {
            .init(scope:scope,operation:operation,hash:hash,draftID:draftID,action:.remove,attachmentID:attachmentID,
                  previous:previous,body:bodyRevision,counter:counter)
        }
    }

    /// One exact Owner/instance ledger. Its durable content is still only
    /// the existing opaque proof, never the confirmation request. Admission
    /// across normal files, edits, creation and send belongs to the current
    /// controller; finishing requires checked receipt + metadata readback.
    @MainActor struct Store {
        let origin: SelfHostedOrigin
        let owner: String
        private let ledger: OperationLedger<Proof>

        init(origin: SelfHostedOrigin, owner: String, root: URL? = nil) throws {
            guard W.identifier(owner) else { throw W.invalid }
            self.origin = origin; self.owner = owner
            ledger = try OperationLedger(origin:origin.url,owner:owner,root:root)
        }
        func matches(_ current: Scope) -> Bool { origin == current.origin && W.exact(owner,current.owner) }
        func pending() throws -> Proof? {
            guard let proof = try ledger.load() else { return nil }
            guard proof.valid, W.exact(proof.owner,owner), W.exact(proof.scope,scopeKey(origin,owner)) else { throw W.denied }
            return proof
        }
        func reserve(_ proof: Proof) throws {
            guard proof.current, W.exact(proof.owner,owner), W.exact(proof.scope,scopeKey(origin,owner)), try pending() == nil else { throw W.denied }
            try ledger.reserve(proof)
        }
        func finish(_ result: Result,current: Scope) throws {
            let proof = result.proof
            guard current == result.scope, matches(current), proof.current, proof.matches(current), try pending() == proof else { throw W.denied }
            try ledger.finish(proof)
        }
    }

    /// The same exact remove receipt, never a new POST, can be correlated in
    /// a fresh current authentication generation at the originally issued
    /// schema. A recovery proof cannot become a normal file/draft selection.
    struct ReceiptQuery: Sendable {
        let proof: Proof
        let scope: Scope

        init(proof: Proof,scope: Scope) throws {
            guard proof.current, proof.matches(scope) else { throw W.denied }
            self.proof = proof; self.scope = scope
        }
        func request() throws -> URLRequest {
            guard proof.current, proof.matches(scope) else { throw W.denied }
            var parts = URLComponents(url:scope.origin.url,resolvingAgainstBaseURL:false)
            parts?.path = root
            let id = proof.draftID.replacingOccurrences(of:":",with:"%3A")
            parts?.percentEncodedQuery = "entityKind=draft&folder=drafts&id="+id
            guard let url = parts?.url, scope.origin.contains(url) else { throw W.denied }
            var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
            request.httpMethod = "GET"
            headers(&request)
            request.setValue(proof.operation,forHTTPHeaderField:"X-Composition-Operation-Id")
            request.setValue(proof.hash,forHTTPHeaderField:"X-Composition-Request-SHA256")
            return request
        }
        func checked(_ reply: PREPasswordSession.Reply,current: Scope) throws -> Receipt {
            guard scope == current, proof.current, proof.matches(scope) else { throw W.denied }
            let data = try response(reply,keys:["operation"])
            guard let row = data["operation"] as? W.Object,
                  Set(row.keys) == ["version","outcome","ownerUserId","entityKind","folder","id","operationId","requestSha256",
                                    "action","attachmentId","updatedAt","bodyRevision","attachmentRevision","expiresAt"],
                  W.integer(row["version"]) == 1, W.equal(row["outcome"],"committed"), W.equal(row["ownerUserId"],proof.owner),
                  W.equal(row["entityKind"],"draft"), W.equal(row["folder"],"drafts"), W.equal(row["id"],proof.draftID),
                  W.equal(row["operationId"],proof.operation), W.equal(row["requestSha256"],proof.hash),
                  W.equal(row["action"],"remove"), W.equal(row["attachmentId"],proof.attachmentID),
                  W.integer(row["attachmentRevision"]) == proof.counter+1, W.integer(row["expiresAt"]) == proof.fileReceipt.issued+86400
            else { throw W.invalid }
            let body = try W.optional(row["bodyRevision"])
            guard W.same(body,proof.bodyRevision.isEmpty ? nil : proof.bodyRevision) else { throw W.invalid }
            // Reuse the existing exact receipt time and operation validity
            // checks only after verifying the original strict raw strings.
            let received = try proof.fileReceipt.confirm(reply.body,owner:proof.owner)
            guard W.equal(row["updatedAt"],received.updatedAt) else { throw W.invalid }
            return .init(proof:proof,scope:scope,updatedAt:received.updatedAt)
        }
    }

    struct Receipt: Sendable {
        let proof: Proof
        fileprivate let scope: Scope
        fileprivate let updatedAt: String

        func readbackRequest(current: Scope) throws -> URLRequest {
            guard proof.current, current == scope, proof.matches(current) else { throw W.denied }
            return try selectionRequest(scope)
        }

        func checkedReadback(_ reply: PREPasswordSession.Reply,current: Scope) throws -> Result {
            guard proof.current, current == scope, proof.matches(current) else { throw W.denied }
            let actual = try Snapshot.parse(reply,scope:scope,at:updatedAt)
            guard !W.exact(actual.revision,proof.revision), actual.counter == proof.counter+1,
                  W.same(actual.body,proof.bodyRevision.isEmpty ? nil : proof.bodyRevision), actual.status != .uploading,
                  !actual.files.contains(where:{ W.exact($0.id,proof.attachmentID) }),
                  W.exact(actual.commitment(schema:proof.schemaVersion,remaining:actual.files,selectedID:proof.attachmentID),
                          proof.expectedMetadataSHA) else { throw W.invalid }
            return .init(proof:proof,scope:scope,status:actual.status,readyCount:actual.readyCount,remaining:actual.files)
        }
    }

    /// Metadata-only receipt readback. This has no conversion to a ready
    /// draft or further write plan, even when status becomes clear.
    struct Result: Sendable {
        fileprivate let proof: Proof
        fileprivate let scope: Scope
        let status: Status
        let readyCount: Int
        let remaining: [File]
    }

    private static func encoded(_ fields: W.Object) throws -> Data {
        let bytes = try JSONSerialization.data(withJSONObject:fields,options:[.sortedKeys,.withoutEscapingSlashes])
        guard (1...limit).contains(bytes.count) else { throw W.invalid }
        return bytes
    }
    private static func selectionRequest(_ scope: Scope) throws -> URLRequest {
        try post(scope:scope,path:selectionPath,body:encoded(["ownerUserId":scope.owner,"target":scope.target.fields]))
    }
    private static func post(scope: Scope,path: String,body: Data) throws -> URLRequest {
        guard [selectionPath,abandonPath].contains(path), (1...limit).contains(body.count) else { throw W.invalid }
        var parts = URLComponents(url:scope.origin.url,resolvingAgainstBaseURL:false)
        parts?.path = path
        guard let url = parts?.url, scope.origin.contains(url), parts?.query == nil else { throw W.denied }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"; request.httpBody = body
        headers(&request)
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue(scope.origin.url.absoluteString,forHTTPHeaderField:"Origin")
        return request
    }
    private static func headers(_ request: inout URLRequest) {
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
    }
    private static func response(_ reply: PREPasswordSession.Reply,keys: Set<String>) throws -> W.Object {
        guard reply.status == 200 else { throw W.denied }
        let root = try strictWireObject(reply.body,limit:16*1024)
        guard Set(root.keys) == ["ok","requestId","data"], W.flag(root["ok"],true),
              W.identifier(root["requestId"] as? String ?? ""), let data = root["data"] as? W.Object,
              Set(data.keys) == keys else { throw W.invalid }
        return data
    }
}

// The exact final request/response boundary, usable with the ordinary
// self-hosted internal profile. These three wire shapes never accept a raw
// URL, binary payload, physical file or a fallback elsewhere in the client.
extension FailedDraftFileRecovery {
    enum Transport {
        static let responseLimit = 16 * 1024
        enum Kind: Equatable, Sendable { case selection, abandon, receipt }
        struct Pin: Sendable {
            let kind: Kind
            var owner: String? = nil
            var target: Organization.Target? = nil
            var draftID: String? = nil
            var schemaVersion: Int? = nil
            var revision, updatedAt, bodyRevision: String?
            var attachmentRevision: Int? = nil
            var attachmentID, operation, hash: String?

            func matches(_ current: Scope, proof: Proof? = nil) -> Bool {
                switch kind {
                case .selection:
                    return proof == nil && owner == current.owner && target == current.target
                case .abandon:
                    guard let proof, proof.current, proof.matches(current) else { return false }
                    return owner == current.owner && target == current.target && schemaVersion == proof.schemaVersion &&
                        revision == proof.revision && updatedAt == proof.previous && bodyRevision == (proof.bodyRevision.isEmpty ? nil : proof.bodyRevision) &&
                        attachmentRevision == proof.counter && attachmentID == proof.attachmentID && operation == proof.operation && hash == proof.hash
                case .receipt:
                    guard let proof, proof.current, proof.matches(current) else { return false }
                    return draftID == proof.draftID && operation == proof.operation && hash == proof.hash
                }
            }
        }
        /// Reserve the entire recovery namespace; unknown/encoded paths never
        /// reach the generic v1 loader. The shared legacy receipt path remains
        /// unchanged unless the typed recovery descriptor's exact Accept is
        /// present; that GET is independently inspected here.
        static func handles(_ request: URLRequest) -> Bool {
            guard let url = request.url, let parts = URLComponents(url:url,resolvingAgainstBaseURL:false) else { return false }
            let prefix = root + "/recovery"
            if [parts.percentEncodedPath,url.path].contains(where:{ $0 == prefix || $0.hasPrefix(prefix+"/") }) { return true }
            return url.path == root && request.httpMethod == "GET" && request.value(forHTTPHeaderField:"Accept") == "application/json"
        }
        private static func target(_ raw: Any?) throws -> Organization.Target {
            guard let fields = raw as? [String:String], Set(fields.keys) == ["entityKind","id","folder","addressId","domainId"],
                  fields["entityKind"] == "draft", fields["folder"] == "drafts",
                  let id = fields["id"], let address = fields["addressId"], let domain = fields["domainId"],
                  [id,address,domain].allSatisfy(safeID) else { throw W.invalid }
            let typed = Organization.Target(entityKind:"draft",id:id,folder:"drafts",addressId:address,domainId:domain)
            guard typed.valid else { throw W.invalid }
            return typed
        }
        static func inspect(_ request: URLRequest, origin: SelfHostedOrigin) throws -> Pin {
            guard let url = request.url, origin.contains(url),
                  let parts = URLComponents(url:url,resolvingAgainstBaseURL:false), request.httpBodyStream == nil,
                  request.cachePolicy == .reloadIgnoringLocalCacheData else { throw W.denied }
            let grouped = Dictionary(grouping:request.allHTTPHeaderFields ?? [:],by:{$0.key.lowercased()})
            guard grouped.values.allSatisfy({ $0.count == 1 }) else { throw W.invalid }
            let h = grouped.mapValues { $0[0].value }, common: Set<String> = ["accept","cache-control"]
            guard h["accept"] == "application/json", h["cache-control"] == "no-store" else { throw W.invalid }
            switch (request.httpMethod,parts.percentEncodedPath) {
            case ("GET",root):
                guard Set(h.keys) == common.union(["x-composition-operation-id","x-composition-request-sha256"]), request.httpBody == nil,
                      let op = h["x-composition-operation-id"], let hash = h["x-composition-request-sha256"],
                      CreateProof(operation:op,hash:hash).current,
                      let entries = parts.queryItems, entries.count == 3, Set(entries.map(\.name)) == ["entityKind","folder","id"],
                      entries.first(where:{$0.name == "entityKind"})?.value == "draft", entries.first(where:{$0.name == "folder"})?.value == "drafts",
                      let id = entries.first(where:{$0.name == "id"})?.value, safeID(id),
                      parts.percentEncodedQuery == "entityKind=draft&folder=drafts&id="+id.replacingOccurrences(of:":",with:"%3A")
                else { throw W.invalid }
                return .init(kind:.receipt,draftID:id,operation:op,hash:hash)
            case ("POST",selectionPath),("POST",abandonPath):
                guard parts.percentEncodedQuery == nil, Set(h.keys) == common.union(["content-type","origin"]),
                      h["content-type"] == "application/json", h["origin"] == origin.url.absoluteString,
                      let bytes = request.httpBody, (1...limit).contains(bytes.count) else { throw W.invalid }
                let fields = try strictWireObject(bytes,limit:limit)
                let abandon = parts.percentEncodedPath == abandonPath
                var keys: Set<String> = ["ownerUserId","target"]
                if abandon { keys.formUnion(["schemaVersion","revision","expectedUpdatedAt","bodyRevision","attachmentRevision","attachmentId","operationId","confirm"]) }
                guard Set(fields.keys) == keys, let owner = fields["ownerUserId"] as? String, W.identifier(owner) else { throw W.invalid }
                let typed = try target(fields["target"])
                if !abandon { return .init(kind:.selection,owner:owner,target:typed) }
                guard let v = W.integer(fields["schemaVersion"]), schema(v), let rev = fields["revision"] as? String, revision(rev),
                      let time = fields["expectedUpdatedAt"] as? String, MailSummaryTimestamp.parse(time) != nil,
                      let count = W.integer(fields["attachmentRevision"]), counter(count), count < maxCounter-1,
                      let id = fields["attachmentId"] as? String, safeID(id), let op = fields["operationId"] as? String,
                      W.flag(fields["confirm"],true) else { throw W.invalid }
                let body = try W.optional(fields["bodyRevision"]), hash = CreateProof.sum(bytes)
                guard body.map(safeID) ?? true, CreateProof(operation:op,hash:hash).current else { throw W.invalid }
                return .init(kind:.abandon,owner:owner,target:typed,schemaVersion:v,revision:rev,updatedAt:time,bodyRevision:body,
                             attachmentRevision:count,attachmentID:id,operation:op,hash:hash)
            default: throw W.denied
            }
        }
        static func validateSuccess(_ response: HTTPURLResponse, request: URLRequest,limit: Int = responseLimit) throws {
            let cache = response.value(forHTTPHeaderField:"Cache-Control")?.split(separator:",").map {
                $0.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
            } ?? []
            guard response.statusCode == 200, response.url == request.url, response.mimeType == "application/json",
                  cache.contains("private"), cache.contains("no-store"), !cache.contains("public"),
                  response.expectedContentLength <= limit,
                  response.value(forHTTPHeaderField:"Content-Range") == nil else { throw W.invalid }
        }
    }
}
#endif
