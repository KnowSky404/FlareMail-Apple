#if DEBUG && FLAREMAIL_DRAFT_SIMULATION && FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE && !FLAREMAIL_INTERNAL_OUTBOUND && (targetEnvironment(simulator) || os(macOS))
import Foundation
import Security

/// A single test process supplies the exact ephemeral leaf. No system trust
/// changes, ambient credentials, arbitrary service field or real send route.
final class SimulationTrust: NoRedirects, @unchecked Sendable {
    private let leaf: SecCertificate
    init(_ leaf: SecCertificate) { self.leaf = leaf }

    static func permits(_ origin: URL) -> Bool {
        guard let port = origin.port, (1024...65535).contains(port) else { return false }
        return origin.absoluteString == "https://127.0.0.1:\(port)"
    }

    static func allows(_ request: URLRequest) -> Bool {
        guard let url = request.url, let origin = try? SelfHostedOrigin("https://127.0.0.1:\(url.port ?? 0)"),
              permits(origin.url), origin.contains(url), url.fragment == nil else { return false }
        let root = "/api/workspace/"
        guard url.path.hasPrefix(root) else { return false }
        let path = String(url.path.dropFirst(root.count))
        switch request.httpMethod {
        case "GET":
            return ["session","mailbox","mailbox/metrics","mail-identities",
                    "composition/v1","composition/v1/create","composition/v1/create/senders",
                    "composition/v1/attachments","composition/v1/send"].contains(path)
        case "POST":
            return url.query == nil && ["session","composition/v1/create","composition/v1/create/from-source",
                "composition/v1/selection","composition/v1/preview","composition/v1/attachments",
                "composition/v1/send/preflight","composition/v1/send"].contains(path)
        case "PATCH": return url.query == nil && path == "composition/v1"
        case "DELETE": return url.query == nil && path == "session"
        default: return false
        }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host == "127.0.0.1", let trust = space.serverTrust,
              SecTrustSetPolicies(trust,SecPolicyCreateSSL(true,space.host as CFString)) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust,[leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust,true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust,false) == errSecSuccess,
              SecTrustEvaluateWithError(trust,nil),
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let presented = chain.first, CFEqual(presented,leaf)
        else { completionHandler(.cancelAuthenticationChallenge,nil); return }
        completionHandler(.useCredential,URLCredential(trust:trust))
    }
}
#endif
