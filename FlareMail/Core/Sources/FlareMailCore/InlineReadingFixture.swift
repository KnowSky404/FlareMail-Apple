#if DEBUG && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && (FLAREMAIL_INTERNAL_FEATURE_UI_TEST || os(macOS))
import Foundation

/// Deterministic, synthetic responses for the isolated reader and Core tests.
struct InlineReadingFixture {
    static let directory = """
    {"ok":true,"data":{"domains":[{"id":"domain","owner_user_id":"owner","domain_name":"demo.example","enabled":1}],
    "addresses":[{"id":"library-reader","owner_user_id":"owner","domain_id":"domain","email":"reader@demo.example",
    "send_enabled":1,"receive_enabled":1,"routing_state":"active","lifecycle_status":"active","deleted_at":null}]}}
    """
    static let path = "/api/workspace/messages/email:demo-inbound/inline/v1"
    static let query = "ownerUserId=owner&entityKind=inbound&folder=inbox&addressId=library-reader&domainId=domain&mode="
    private let revision = String(repeating: "d", count: 64)
    private let digest = "431ced6916a2a21a156e38701afe55bbd7f88969fbbfc56d7fe099d47f265460"
    private let expires = Int(Date().timeIntervalSince1970) + 180

    func response(_ request: URLRequest, tamper: Bool = false) -> PREPasswordSession.Reply? {
        guard request.httpMethod == "GET", request.httpBody == nil, let url = request.url else { return nil }
        if url.path == "/api/workspace/mail-identities" && url.query == nil {
            return .init(status: 200, body: Data(Self.directory.utf8))
        }
        guard url.path == Self.path else { return nil }
        guard request.value(forHTTPHeaderField: "X-Inline-Recipient") == "reader@demo.example",
              request.value(forHTTPHeaderField: "Accept-Encoding") == "identity",
              request.value(forHTTPHeaderField: "Cache-Control") == "no-store" else {
            return .init(status: 400, body: Data())
        }
        let slot = request.value(forHTTPHeaderField: "X-Inline-Slot")
        let key = "ci1.\(expires).0.\(revision)." + String(repeating: "A", count: 43)
        var headers = ["cache-control":"private, no-store", "content-security-policy":"default-src 'none'; sandbox",
                       "cross-origin-resource-policy":"same-origin", "referrer-policy":"no-referrer",
                       "x-content-type-options":"nosniff", "content-type":"application/json"]
        if url.query == Self.query + "document", slot == nil {
            return .init(status: 200, body: Data("""
            {"ok":true,"requestId":"test","data":{"version":1,"ownerUserId":"owner","entityKind":"inbound",
            "id":"email:demo-inbound","folder":"inbox","status":"active","archivedAt":null,"sentAt":"2026-04-02T09:30:00Z",
            "addressId":"library-reader","domainId":"domain","envelopeRecipient":"reader@demo.example",
            "revision":"\(revision)","expiresAt":\(expires),"html":"<p>Library card</p><span data-fm-slot=\\"0\\"></span>",
            "slots":[{"index":0,"slotId":"\(key)","attachmentId":"one","contentType":"image/png","size":68,"sha256":"\(digest)"}]}}
            """.utf8), fileHeaders: headers)
        }
        guard url.query == Self.query + "image", slot == key,
              var bytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")
        else { return .init(status: 409, body: Data()) }
        if tamper { bytes[1] ^= 1 }
        headers["content-type"] = "image/png"
        headers["content-length"] = "68"
        headers["content-digest"] = "sha-256=:QxztaRaiohoVbjhwGv5Vu9f4iWn7v8Vtf+CZ1H8mVGA=:"
        headers["etag"] = "\"\(digest)\""
        headers["x-inline-revision"] = revision
        headers["x-inline-index"] = "0"
        headers["x-inline-width"] = "1"
        headers["x-inline-height"] = "1"
        return .init(status: 200, body: bytes, fileHeaders: headers)
    }
}
#endif
