#if FLAREMAIL_REAL_V2
import Foundation

/// Exact two read-only v2 lineage operations, separate from the real-send
/// capability/preflight/confirmation/receipt protocol and legacy creation.
/// Validates the final request at the ephemeral session boundary as well as
/// the typed actor method. POST here is classification only.
enum DraftLineageSessionTransport {
    typealias W = RealSendWire
    static let limit = DraftLineageWire.limit
    enum Scope: Equatable, Sendable {
        case classification(owner: String, target: Organization.Target, revision: String)
        case recovery(CreateProof)
    }
    static func handlesPath(_ path: String) -> Bool {
        path == DraftLineageWire.classifyPath || path == DraftLineageWire.recoveryPath
    }
    static func inspect(_ request: URLRequest, origin: SelfHostedOrigin) throws -> Scope {
        guard let url = request.url, origin.contains(url),
              let parts = URLComponents(url:url,resolvingAgainstBaseURL:false), handlesPath(parts.percentEncodedPath),
              parts.percentEncodedQuery == nil, request.httpBodyStream == nil,
              request.cachePolicy == .reloadIgnoringLocalCacheData else { throw W.denied }
        let grouped = Dictionary(grouping:request.allHTTPHeaderFields ?? [:],by:{$0.key.lowercased()})
        guard grouped.values.allSatisfy({ $0.count == 1 }) else { throw W.invalid }
        let headers = grouped.mapValues { $0[0].value }
        guard headers["accept"] == "application/json", headers["cache-control"] == "no-store" else { throw W.invalid }
        let common: Set<String> = ["accept","cache-control"]
        switch (request.httpMethod,parts.percentEncodedPath) {
        case ("POST",DraftLineageWire.classifyPath):
            guard Set(headers.keys) == common.union(["content-type","origin"]),
                  headers["content-type"] == "application/json", headers["origin"] == origin.url.absoluteString,
                  let bytes = request.httpBody, !bytes.isEmpty, bytes.count <= limit else { throw W.invalid }
            let data = try strictWireObject(bytes,limit:limit)
            guard Set(data.keys) == ["ownerUserId","target","revision"],
                  let owner = data["ownerUserId"] as? String, W.identifier(owner),
                  let revision = data["revision"] as? String, W.digest(revision),
                  let target = data["target"] as? [String:String], Set(target.keys) == ["entityKind","id","folder","addressId","domainId"],
                  target["entityKind"] == "draft", target["folder"] == "drafts",
                  let id = target["id"], let address = target["addressId"], let domain = target["domainId"] else { throw W.invalid }
            let typed = Organization.Target(entityKind:"draft",id:id,folder:"drafts",addressId:address,domainId:domain)
            guard typed.valid else { throw W.invalid }
            return .classification(owner:owner,target:typed,revision:revision)
        case ("GET",DraftLineageWire.recoveryPath):
            guard Set(headers.keys) == common.union(["x-composition-operation-id","x-composition-request-sha256"]),
                  request.httpBody == nil, let operation = headers["x-composition-operation-id"],
                  let hash = headers["x-composition-request-sha256"] else { throw W.invalid }
            let proof = CreateProof(operation:operation,hash:hash)
            guard proof.valid, proof.issued <= Int(Date().timeIntervalSince1970)+60 else { throw W.invalid }
            return .recovery(proof)
        default: throw W.denied
        }
    }
}
#endif
