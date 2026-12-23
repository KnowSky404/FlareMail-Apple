import Foundation

/// A user-typed HTTPS service root, not a URL to a mailbox, proxy, or login page.
public struct SelfHostedOrigin: Equatable, Sendable {
    public enum Failure: Error { case invalidServiceURL }
    public let url: URL

    public init(_ value: String) throws {
        let input = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.utf8.isEmpty, input.utf8.count <= 512,
              input.unicodeScalars.allSatisfy({ $0.isASCII && (33...126).contains($0.value) }),
              !input.contains("%"), !input.contains("\\"),
              var parts = URLComponents(string: input),
              parts.scheme?.lowercased() == "https", let host = parts.host?.lowercased(),
              !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, ["", "/"].contains(parts.path),
              parts.port.map({ (1...65535).contains($0) }) ?? true
        else { throw Failure.invalidServiceURL }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let asciiHost = labels.allSatisfy { label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
        guard asciiHost, host.utf8.count <= 253 else { throw Failure.invalidServiceURL }
        parts.scheme = "https"
        parts.host = host
        parts.path = ""
        if parts.port == 443 { parts.port = nil }
        guard let url = parts.url else { throw Failure.invalidServiceURL }
        self.url = url
    }

    func contains(_ candidate: URL) -> Bool {
        guard let parts = URLComponents(url: candidate, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.fragment == nil, parts.host?.lowercased() == url.host?.lowercased() else { return false }
        return (parts.port ?? 443) == (url.port ?? 443)
    }
}
