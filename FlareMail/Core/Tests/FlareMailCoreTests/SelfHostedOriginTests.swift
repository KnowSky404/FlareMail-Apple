import Foundation
import Testing
@testable import FlareMailCore

@Test func selfHostedOriginNormalizesOnlyTheRoot() throws {
    let root = try SelfHostedOrigin("  HTTPS://MAIL.Example:443/\n")
    #expect(root.url.absoluteString == "https://mail.example")
    #expect(root.contains(URL(string: "https://mail.example/api/workspace/session")!))
    #expect(!root.contains(URL(string: "https://mail.example:8443/api/workspace/session")!))
    #expect(!root.contains(URL(string: "https://mail.example.other.example/api/workspace/session")!))
    #expect(!root.contains(URL(string: "http://mail.example/api/workspace/session")!))
    #expect(!root.contains(URL(string: "https://name@mail.example/api/workspace/session")!))
    #expect(try SelfHostedOrigin("https://mail.example:8443").url.port == 8443)
}

@Test(arguments: [
    "http://mail.example", "https://name:secret@mail.example", "https://mail.example/inbox",
    "https://mail.example/?q=x", "https://mail.example/#name", "https://mail%2eexample",
    "https://mail.example:65536", "https://mail..example", "https://mail.example\\@other.example"
])
func selfHostedOriginRejectsUnsafeInput(_ value: String) {
    #expect(throws: SelfHostedOrigin.Failure.invalidServiceURL) {
        try SelfHostedOrigin(value)
    }
}
