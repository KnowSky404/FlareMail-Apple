import Foundation

/// No live executor or credential storage is provided. A future integration must
/// use an approved native flow, bind authorization to this origin and reject redirects.
public actor ReadOnlyClient {
    public enum Failure: Error, Equatable {
        case authorizationRequired, authorizationDenied, unsupported, retryableFailure
        case invalidOrigin, invalidMessageID, notFound, unexpectedStatus(Int), invalidResponse
        case cancelled, transportFailure
    }

    public enum Capability: Hashable, Sendable {
        case mailbox, inboundDetail, sentBody
    }

    /// Synthetic native authorization outcome. No Web session or credential is decoded here.
    public enum Session: Sendable {
        case unsupported, signedOut, denied
        case authorized(origin: URL, ownerID: String, capabilities: Set<Capability>, expiresAt: Date)
    }

    public enum Mailbox: String, Decodable, Sendable {
        case inbox, sent, archive
    }

    public struct Summary: Decodable, Sendable {
        public enum Source: String, Decodable, Sendable { case inbound, workspace }
        public let source: Source
        public let folder: Mailbox
        public let id, fromName, fromEmail, toEmail, subject, preview, sentAt: String
        public let read: Bool

        // A row can only be opened by the client that returned it.
        fileprivate var clientID: UUID?
        private enum CodingKeys: CodingKey {
            case source, folder, id, fromName, fromEmail, toEmail, subject, preview, sentAt, read
        }
    }

    public struct Page: Decodable, Sendable {
        public let folder: Mailbox
        public fileprivate(set) var messages: [Summary]
        public let nextCursor: String?
        public let hasMore: Bool
    }

    public struct InboundDetail: Decodable, Sendable {
        public let body, envelopeRecipient: String
        public let recipientAddressId: String?
    }

    public struct SentBody: Decodable, Sendable {
        public let body: String
    }

    public struct Response: Sendable {
        public let status: Int
        public let data: Data
        public init(status: Int, data: Data) {
            self.status = status
            self.data = data
        }
    }

    /// An integration boundary, not an authentication implementation. Return only
    /// responses for the original URL, without following authentication redirects.
    public typealias AuthorizedGET = @Sendable (URL) async throws -> Response
    private let clientID = UUID()
    private let origin: URLComponents
    private let ownerID: String
    private var session: Session
    private let get: AuthorizedGET
    private let now: @Sendable () -> Date

    public init(
        origin: URL, ownerID: String, session: Session, authorizedGET: @escaping AuthorizedGET
    ) throws(Failure) {
        try self.init(origin: origin, ownerID: ownerID, session: session,
                      now: { Date() }, authorizedGET: authorizedGET)
    }

    init(
        origin: URL, ownerID: String, session: Session,
        now: @escaping @Sendable () -> Date, authorizedGET: @escaping AuthorizedGET
    ) throws(Failure) {
        guard let parsed = URLComponents(url: origin, resolvingAgainstBaseURL: false),
              parsed.scheme?.lowercased() == "https", let host = parsed.host, !host.isEmpty,
              parsed.user == nil, parsed.password == nil, parsed.query == nil, parsed.fragment == nil,
              parsed.percentEncodedPath.isEmpty || parsed.percentEncodedPath == "/" else {
            throw Failure.invalidOrigin
        }
        self.origin = parsed
        self.ownerID = ownerID
        self.session = session
        self.get = authorizedGET
        self.now = now
    }

    /// A new authorization requires a new client, even for the same Owner.
    public func invalidate() {
        session = .signedOut
    }

    private func require(_ capability: Capability) throws(Failure) {
        guard !Task.isCancelled else { throw .cancelled }
        switch session {
        case .signedOut: throw Failure.authorizationRequired
        case .denied: throw Failure.authorizationDenied
        case .unsupported: throw Failure.unsupported
        case let .authorized(instance, owner, capabilities, expiresAt):
            guard instance == origin.url, owner == ownerID,
                  !owner.allSatisfy(\.isWhitespace) else { throw Failure.authorizationDenied }
            guard expiresAt > now() else { throw Failure.authorizationRequired }
            guard capabilities.contains(capability) else { throw Failure.unsupported }
        }
    }

    /// Continue with a cursor from the same folder and query.
    public func mailbox(
        _ folder: Mailbox, cursor: String? = nil, query: String? = nil
    ) async throws(Failure) -> Page {
        var request = origin
        request.path = "/api/workspace/mailbox"
        var items = [URLQueryItem(name: "folder", value: folder.rawValue)]
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let query = query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        request.queryItems = items
        // Preserve literal plus signs when the server decodes the query.
        request.percentEncodedQuery = request.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let payload: MailboxPayload = try await load(request, requiring: .mailbox)
        var page = payload.page
        let rowFolder: Mailbox = folder == .archive ? .inbox : folder
        guard page.folder == folder, page.messages.allSatisfy({ $0.folder == rowFolder }) else {
            throw Failure.invalidResponse
        }
        for index in page.messages.indices { page.messages[index].clientID = clientID }
        return page
    }

    public func inboundDetail(for message: Summary) async throws(Failure) -> InboundDetail {
        guard message.source == .inbound, message.folder == .inbox else { throw Failure.unsupported }
        let request = try messageRequest(message)
        let payload: DetailPayload = try await load(request, requiring: .inboundDetail)
        return payload.detail
    }

    public func sentBody(for message: Summary) async throws(Failure) -> SentBody {
        guard message.source == .workspace, message.folder == .sent else { throw Failure.unsupported }
        let request = try messageRequest(message)
        return try await load(request, requiring: .sentBody)
    }

    private func messageRequest(_ message: Summary) throws(Failure) -> URLComponents {
        guard message.clientID == clientID else { throw Failure.authorizationDenied }
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        let prefix = message.source == .inbound ? "email:" : ""
        let key = message.id.dropFirst(prefix.count)
        guard message.id.hasPrefix(prefix), !key.isEmpty, key.utf8.count <= 128,
              key.unicodeScalars.allSatisfy(safe.contains),
              let id = message.id.addingPercentEncoding(withAllowedCharacters: safe) else {
            throw Failure.invalidMessageID
        }
        let endpoint = message.source == .inbound ? "detail" : "body"
        var request = origin
        request.percentEncodedPath = "/api/workspace/messages/\(id)/\(endpoint)"
        return request
    }

    private struct Envelope<T: Decodable>: Decodable {
        let ok: Bool
        let data: T?
    }

    private struct MailboxPayload: Decodable { let page: Page }
    private struct DetailPayload: Decodable { let detail: InboundDetail }

    private func load<T: Decodable>(
        _ request: URLComponents, requiring capability: Capability
    ) async throws(Failure) -> T {
        try require(capability)
        guard let url = request.url else { throw Failure.invalidOrigin }
        let response: Response
        do {
            response = try await get(url)
        } catch {
            try require(capability)
            if error is CancellationError { throw .cancelled }
            switch (error as? URLError)?.code {
            case .cancelled: throw .cancelled
            case .timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost:
                throw .retryableFailure
            default: throw .transportFailure
            }
        }
        try require(capability)
        switch response.status {
        case 200: break
        case 401:
            invalidate()
            throw Failure.authorizationRequired
        case 403: throw Failure.authorizationDenied
        case 404: throw Failure.notFound
        case 408, 429, 500, 502, 503, 504: throw Failure.retryableFailure
        default: throw Failure.unexpectedStatus(response.status)
        }
        guard let envelope = try? JSONDecoder().decode(Envelope<T>.self, from: response.data),
              envelope.ok, let result = envelope.data else { throw Failure.invalidResponse }
        return result
    }
}
