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
        private let scope: Scope
        private let snapshot: Snapshot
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

    struct Confirmation {
        let request: URLRequest
        let receipt: ReceiptQuery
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
        fileprivate let proof: Proof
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
            return .init(status:actual.status,readyCount:actual.readyCount,remaining:actual.files)
        }
    }

    /// Metadata-only receipt readback. This has no conversion to a ready
    /// draft or further write plan, even when status becomes clear.
    struct Result: Sendable {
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
#endif
