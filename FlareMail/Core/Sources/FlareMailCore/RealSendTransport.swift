#if FLAREMAIL_REAL_V2
#if !FLAREMAIL_INTERNAL_FEATURE || !FLAREMAIL_SELF_HOSTED || FLAREMAIL_INTERNAL_OUTBOUND || FLAREMAIL_DRAFT_SIMULATION || FLAREMAIL_LOOPBACK_TLS_TEST || FLAREMAIL_OUTBOUND_EDITOR_UI_TEST || FLAREMAIL_OUTBOUND_STORAGE_UI_TEST
#error("Real-send v2 requires its own self-hosted internal feature profile, separate from legacy outbound and simulation.")
#endif
#if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && (!DEBUG || (!targetEnvironment(simulator) && !os(macOS)))
#error("Real-send v2 UI fixtures require a synthetic Debug simulator profile.")
#endif
import Foundation

/// The only real-v2 paths accepted by the separate typed session transport.
/// This validates the final URLRequest again, after the review/ledger gate.
/// It never executes, reconstructs or retries a request.
enum RealSendTransport {
    enum Kind: Equatable, Sendable {
        case capability, preflight, confirmation, lookup
        var limit: Int {
            switch self {
            case .capability: 4096
            case .preflight: 3 * 1024 * 1024
            case .confirmation, .lookup: 16 * 1024
            }
        }
    }
    struct Scope: Equatable, Sendable {
        let kind: Kind
        var owner, draftID, addressID, domainID, operation, requestSHA, previewSHA: String?

        func matches(_ proof: RealSendProof, origin: SelfHostedOrigin, owner expectedOwner: String) -> Bool {
            guard proof.valid, proof.owner == expectedOwner, proof.scope == RealSendWire.scope(origin,expectedOwner),
                  draftID == proof.draftID, operation == proof.operation, requestSHA == proof.hash else { return false }
            if kind == .confirmation {
                return owner == expectedOwner && addressID == proof.addressID && domainID == proof.domainID && previewSHA == proof.previewHash
            }
            return kind == .lookup && owner == nil && addressID == nil && domainID == nil && previewSHA == nil
        }
    }

    static func handlesPath(_ path: String) -> Bool {
        path == RealSendWire.path || path == RealSendWire.path + "/preflight"
    }

    static func inspect(_ request: URLRequest, origin: SelfHostedOrigin) throws -> Scope {
        typealias W = RealSendWire
        guard let url = request.url, origin.contains(url),
              let parts = URLComponents(url:url,resolvingAgainstBaseURL:false),
              handlesPath(parts.percentEncodedPath), request.httpBodyStream == nil,
              request.cachePolicy == .reloadIgnoringLocalCacheData else { throw W.denied }
        let headers = request.allHTTPHeaderFields ?? [:]
        let normalized = Dictionary(grouping:headers,by:{$0.key.lowercased()})
        guard normalized.values.allSatisfy({ $0.count == 1 }) else { throw W.invalid }
        let fields = normalized.mapValues { $0[0].value }
        guard fields["accept"] == "application/json", fields["cache-control"] == "no-store" else { throw W.invalid }
        let common: Set<String> = ["accept","cache-control"]
        switch (request.httpMethod,parts.percentEncodedPath) {
        case ("GET",W.path + "/preflight"):
            guard parts.percentEncodedQuery == nil, request.httpBody == nil, Set(fields.keys) == common else { throw W.invalid }
            return Scope(kind:.capability)
        case ("GET",W.path):
            guard request.httpBody == nil, Set(fields.keys) == common.union(["x-composition-operation-id","x-composition-request-sha256"]),
                  let operation = fields["x-composition-operation-id"], W.operation(operation),
                  let sum = fields["x-composition-request-sha256"], W.digest(sum),
                  let query = parts.queryItems, query.count == 3,
                  Set(query.map(\.name)) == ["entityKind","folder","id"],
                  query.first(where:{$0.name == "entityKind"})?.value == "draft",
                  query.first(where:{$0.name == "folder"})?.value == "drafts",
                  let id = query.first(where:{$0.name == "id"})?.value, W.draftID(id) else { throw W.invalid }
            return Scope(kind:.lookup,draftID:id,operation:operation,requestSHA:sum)
        case ("POST",W.path + "/preflight"),("POST",W.path):
            let confirm = parts.percentEncodedPath == W.path
            guard parts.percentEncodedQuery == nil, Set(fields.keys) == common.union(["content-type","origin"]),
                  fields["content-type"] == "application/json", fields["origin"] == origin.url.absoluteString,
                  let bytes = request.httpBody, !bytes.isEmpty, bytes.count <= W.requestLimit else { throw W.invalid }
            let raw = try strictWireObject(bytes,limit:W.requestLimit)
            var keys: Set<String> = ["ownerUserId","target","operationId","revision","expectedUpdatedAt","bodyRevision","attachmentRevision","attachmentIds","to","cc","bcc"]
            if confirm { keys.formUnion(["confirm","previewSha256"]) }
            guard Set(raw.keys) == keys, let owner = raw["ownerUserId"] as? String, W.identifier(owner),
                  let operation = raw["operationId"] as? String, W.operation(operation),
                  let revision = raw["revision"] as? String, W.digest(revision),
                  let target = raw["target"] as? [String:String], Set(target.keys) == ["entityKind","id","folder","addressId","domainId"],
                  target["entityKind"] == "draft", target["folder"] == "drafts",
                  let id = target["id"], W.draftID(id), let address = target["addressId"], W.identifier(address),
                  let domain = target["domainId"], W.identifier(domain),
                  let update = raw["expectedUpdatedAt"] as? String, MailSummaryTimestamp.parse(update) != nil,
                  let counter = W.integer(raw["attachmentRevision"]), (0...9_007_199_254_740_991).contains(counter),
                  let ids = raw["attachmentIds"] as? [String], ids.count <= 10, Set(ids).count == ids.count, ids.allSatisfy(W.draftID)
            else { throw W.invalid }
            if let body = try W.optional(raw["bodyRevision"]), !W.draftID(body) { throw W.invalid }
            func recipients(_ field: String) throws -> [Composition.Person] {
                guard let rows = raw[field] as? [W.Object], rows.count <= 50 else { throw W.invalid }
                let list = try rows.map { row in
                    guard Set(row.keys) == ["name","email"], let name = row["name"] as? String, let email = row["email"] as? String else { throw W.invalid }
                    return Composition.Person(name:name,email:email)
                }
                guard Composition.Person.check(list) else { throw W.invalid }
                return list
            }
            let to = try recipients("to"), cc = try recipients("cc"), bcc = try recipients("bcc")
            guard !to.isEmpty, Composition.Person.unique(to + cc + bcc) else { throw W.invalid }
            if confirm {
                guard W.flag(raw["confirm"],true), let preview = raw["previewSha256"] as? String, W.digest(preview) else { throw W.invalid }
                return Scope(kind:.confirmation,owner:owner,draftID:id,addressID:address,domainID:domain,operation:operation,requestSHA:CreateProof.sum(bytes),previewSHA:preview)
            }
            return Scope(kind:.preflight,owner:owner,draftID:id,addressID:address,domainID:domain,operation:operation)
        default: throw W.denied
        }
    }

    // Only a current private JSON response, never range data or a public cache
    // entry, is eligible for the strict Core envelope parser. Errors are
    // returned by status only, without retaining backend/provider response text.
    static func validateSuccess(_ response: HTTPURLResponse, request: URLRequest, kind: Kind) throws {
        try validateSuccess(response,request:request,limit:kind.limit)
    }

    static func validateSuccess(_ response: HTTPURLResponse, request: URLRequest, limit: Int) throws {
        let cache = response.value(forHTTPHeaderField:"Cache-Control")?.split(separator:",").map {
            $0.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        } ?? []
        guard response.statusCode == 200, response.url == request.url, response.mimeType == "application/json",
              cache.contains("private"), cache.contains("no-store"), !cache.contains("public"),
              response.expectedContentLength <= limit,
              response.value(forHTTPHeaderField:"Content-Range") == nil else { throw RealSendWire.invalid }
    }
}
#endif
