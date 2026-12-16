import Foundation

/// No live executor or credential storage is provided. A future integration must
/// use an approved native flow, bind authorization to this origin and reject redirects.
public struct ReadOnlyClient: Sendable {
    public enum Failure: Error, Equatable {
        case invalidOrigin, invalidMessageID, authorizationRequired, notFound, unexpectedStatus(Int), invalidResponse
    }

    public enum Mailbox: String, Sendable {
        case inbox, sent, archive
    }

    public struct Summary: Decodable, Sendable {
        public let id, fromName, fromEmail, toEmail, subject, preview, sentAt: String
        public let read: Bool
    }

    public struct Page: Decodable, Sendable {
        public let messages: [Summary]
        public let nextCursor: String?
        public let hasMore: Bool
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
    private let origin: URLComponents
    private let get: AuthorizedGET

    public init(origin: URL, authorizedGET: @escaping AuthorizedGET) throws {
        guard let parsed = URLComponents(url: origin, resolvingAgainstBaseURL: false),
              parsed.scheme?.lowercased() == "https", let host = parsed.host, !host.isEmpty,
              parsed.user == nil, parsed.password == nil, parsed.query == nil, parsed.fragment == nil,
              parsed.percentEncodedPath.isEmpty || parsed.percentEncodedPath == "/" else {
            throw Failure.invalidOrigin
        }
        self.origin = parsed
        self.get = authorizedGET
    }

    /// Continue with a cursor from the same folder and query.
    public func mailbox(_ folder: Mailbox, cursor: String? = nil, query: String? = nil) async throws -> Page {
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
        let payload: MailboxPayload = try await load(request)
        return payload.page
    }

    public func body(messageID: String) async throws -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        guard !messageID.isEmpty, messageID.utf8.count <= 128,
              messageID.unicodeScalars.allSatisfy(safe.contains) else { throw Failure.invalidMessageID }
        var request = origin
        request.path = "/api/workspace/messages/\(messageID)/body"
        let payload: BodyPayload = try await load(request)
        return payload.body
    }

    private struct Envelope<T: Decodable>: Decodable {
        let ok: Bool
        let data: T?
    }

    private struct MailboxPayload: Decodable { let page: Page }
    private struct BodyPayload: Decodable { let body: String }

    private func load<T: Decodable>(_ request: URLComponents) async throws -> T {
        guard let url = request.url else { throw Failure.invalidOrigin }
        let response = try await get(url)
        switch response.status {
        case 200: break
        case 401, 403: throw Failure.authorizationRequired
        case 404: throw Failure.notFound
        default: throw Failure.unexpectedStatus(response.status)
        }
        guard let envelope = try? JSONDecoder().decode(Envelope<T>.self, from: response.data),
              envelope.ok, let result = envelope.data else { throw Failure.invalidResponse }
        return result
    }
}
