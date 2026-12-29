#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Server-controlled classification, never inferred from headers or the
/// current editor. Even an eligible classification cannot authorize send.
enum DraftLineageKind: String, Sendable {
    case manual, reply, replyAll, forward, unknown
    var allowsRealReview: Bool {
        switch self {
        case .manual, .reply, .forward: true
        case .replyAll, .unknown: false
        }
    }
}

private enum DraftLineageWire {
    typealias W = RealSendWire
    static let classifyPath = "/api/workspace/composition/v2/draft-lineage"
    static let recoveryPath = "/api/workspace/composition/v2/create/operation"
    static let limit = 8192
    static func request(origin: SelfHostedOrigin, path: String) throws -> URLRequest {
        var parts = URLComponents(url:origin.url,resolvingAgainstBaseURL:false)
        parts?.path = path
        guard let url = parts?.url, origin.contains(url), parts?.query == nil else { throw W.denied }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        return request
    }
    static func response(_ reply: PREPasswordSession.Reply, action: String, keys: Set<String>) throws -> W.Object {
        guard reply.status == 200 else { throw W.denied }
        let root = try strictWireObject(reply.body,limit:limit)
        guard Set(root.keys) == ["ok","requestId","data"], W.flag(root["ok"],true),
              W.identifier(root["requestId"] as? String ?? ""), let data = root["data"] as? W.Object,
              Set(data.keys) == keys, W.integer(data["version"]) == 1, W.equal(data["action"],action)
        else { throw W.invalid }
        return data
    }
    static func active(_ selection: Composition.Selection, owner: String) -> Bool {
        selection.version == 1 && selection.isDraft && selection.target.valid && selection.archivedAt == nil &&
        W.exact(selection.ownerUserId,owner) && W.digest(selection.revision) &&
        W.exact(selection.from.addressId,selection.target.addressId) && W.exact(selection.from.domainId,selection.target.domainId)
    }
    static func target(_ raw: Any?, matches target: Organization.Target) -> Bool {
        guard let fields = raw as? [String:String], Set(fields.keys) == Set(target.fields.keys) else { return false }
        return target.fields.allSatisfy { W.equal(fields[$0.key],$0.value) }
    }
    static func uuid4(_ id: String) -> Bool {
        id.utf8.allSatisfy { $0 < 128 } && id.wholeMatch(of: #/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/#) != nil
    }
}

/// Volatile pin to the exact current typed active draft. Stores no content,
/// hidden recipients, source fields, or stale selection snapshot.
struct DraftLineageQuery: Sendable {
    typealias W = RealSendWire
    let origin: SelfHostedOrigin
    let owner: String
    let generation: UUID
    private let target: Organization.Target
    private let revision: String

    init(origin: SelfHostedOrigin, owner: String, generation: UUID, selection: Composition.Selection) throws {
        guard W.identifier(owner), DraftLineageWire.active(selection,owner:owner) else { throw W.invalid }
        self.origin = origin; self.owner = owner; self.generation = generation
        target = selection.target; revision = selection.revision
    }
    func matches(origin: SelfHostedOrigin, owner: String, generation: UUID, selection: Composition.Selection) -> Bool {
        self.origin == origin && W.exact(self.owner,owner) && self.generation == generation &&
        DraftLineageWire.active(selection,owner:owner) &&
        DraftLineageWire.target(selection.target.fields,matches:target) && W.exact(revision,selection.revision)
    }
    func request() throws -> URLRequest {
        var request = try DraftLineageWire.request(origin:origin,path:DraftLineageWire.classifyPath)
        let bytes = try JSONSerialization.data(withJSONObject:["ownerUserId":owner,"target":target.fields,"revision":revision],
                                               options:[.withoutEscapingSlashes,.sortedKeys])
        guard bytes.count <= DraftLineageWire.limit else { throw W.invalid }
        request.httpMethod = "POST" // read-only classifier, no content/write action
        request.httpBody = bytes
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue(origin.url.absoluteString,forHTTPHeaderField:"Origin")
        return request
    }
    func checked(_ reply: PREPasswordSession.Reply, currentOrigin: SelfHostedOrigin, currentOwner: String,
                 currentGeneration: UUID, currentSelection: Composition.Selection) throws -> DraftLineageEvidence {
        guard matches(origin:currentOrigin,owner:currentOwner,generation:currentGeneration,selection:currentSelection) else { throw W.denied }
        let data = try DraftLineageWire.response(reply,action:"draft-lineage",keys:["version","action","ownerUserId","target","revision","kind"])
        guard W.equal(data["ownerUserId"],owner), DraftLineageWire.target(data["target"],matches:target),
              W.equal(data["revision"],revision), let raw = data["kind"] as? String, let kind = DraftLineageKind(rawValue:raw)
        else { throw W.invalid }
        return .init(query:self,kind:kind)
    }
}

struct DraftLineageEvidence: Sendable {
    fileprivate let query: DraftLineageQuery
    let kind: DraftLineageKind
    /// Only the current matching selection may enter the independent real
    /// review flow, which must still enforce capability, exact payload and
    /// explicit confirmation. Never a send grant, inferred, or persisted.
    func allowsRealReview(origin: SelfHostedOrigin, owner: String, generation: UUID, selection: Composition.Selection) -> Bool {
        kind.allowsRealReview && query.matches(origin:origin,owner:owner,generation:generation,selection:selection)
    }
}

/// Read-only durable correlation for a previously reserved typed create.
/// The original operation and SHA are from the same Owner+origin ledger;
/// a fresh auth epoch may read them even after the transient 24h V1 receipt
/// expires. No body, recipient, URL, or create/retry authority is retained.
struct DraftCreationRecoveryQuery: Sendable {
    typealias W = RealSendWire
    let origin: SelfHostedOrigin
    let owner: String
    let generation: UUID
    private let proof: CreateProof

    init(origin: SelfHostedOrigin, owner: String, generation: UUID, proof: CreateProof) throws {
        guard W.identifier(owner), proof.valid, proof.issued <= Int(Date().timeIntervalSince1970)+60 else { throw W.invalid }
        self.origin = origin; self.owner = owner; self.generation = generation; self.proof = proof
    }
    func matches(origin: SelfHostedOrigin, owner: String, generation: UUID, proof: CreateProof) -> Bool {
        self.origin == origin && W.exact(self.owner,owner) && self.generation == generation &&
        proof.valid && W.exact(self.proof.operation,proof.operation) && W.exact(self.proof.hash,proof.hash)
    }
    func request() throws -> URLRequest {
        var request = try DraftLineageWire.request(origin:origin,path:DraftLineageWire.recoveryPath)
        request.httpMethod = "GET"
        request.setValue(proof.operation,forHTTPHeaderField:"X-Composition-Operation-Id")
        request.setValue(proof.hash,forHTTPHeaderField:"X-Composition-Request-SHA256")
        return request
    }
    func checked(_ reply: PREPasswordSession.Reply, currentOrigin: SelfHostedOrigin, currentOwner: String,
                 currentGeneration: UUID, currentProof: CreateProof) throws -> DraftCreationRecoveryEvidence {
        guard matches(origin:currentOrigin,owner:currentOwner,generation:currentGeneration,proof:currentProof) else { throw W.denied }
        let data = try DraftLineageWire.response(reply,action:"draft-lineage-create",keys:["version","action","outcome","ownerUserId","id",
            "operationId","requestSha256","kind","draftAvailability"])
        guard W.equal(data["outcome"],"committed"), W.equal(data["ownerUserId"],owner),
              W.equal(data["operationId"],proof.operation), W.equal(data["requestSha256"],proof.hash),
              let id = data["id"] as? String, DraftLineageWire.uuid4(id),
              let raw = data["kind"] as? String, let kind = DraftLineageKind(rawValue:raw), kind != .unknown,
              let availability = data["draftAvailability"] as? String, let state = DraftCreationRecoveryEvidence.Availability(rawValue:availability)
        else { throw W.invalid }
        return .init(query:self,id:id,kind:kind,availability:state)
    }
}

struct DraftCreationRecoveryEvidence: Sendable {
    enum Availability: String, Sendable { case active, notActive = "not-active" }
    fileprivate let query: DraftCreationRecoveryQuery
    let id: String
    let kind: DraftLineageKind
    let availability: Availability
    /// Active means a fresh explicit typed selection may be requested. No
    /// retained editor revision, sender, origin source or send eligibility.
    func activeDraftID(origin: SelfHostedOrigin, owner: String, generation: UUID, proof: CreateProof) -> String? {
        availability == .active && query.matches(origin:origin,owner:owner,generation:generation,proof:proof) ? id : nil
    }
}
#endif
