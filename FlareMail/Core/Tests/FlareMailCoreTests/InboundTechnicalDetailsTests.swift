#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation
import Testing
@testable import FlareMailCore

private func headerFixture(_ fields: [String: Any]) throws -> ReadOnlyClient.InboundDetail {
    var payload = fields
    payload["body"] = "Synthetic body"
    payload["envelopeRecipient"] = "inbox@example.invalid"
    payload["toAddresses"] = [["email": "reader@example.invalid"]]
    return try JSONDecoder().decode(ReadOnlyClient.InboundDetail.self,
                                    from: JSONSerialization.data(withJSONObject: payload))
}

@Test func technicalFieldsPreserveConflictsAndDoNotChooseRecipients() throws {
    let fields: [String: Any] = [
        "date": "2026-05-01T10:30:00.000Z", "rawSize": 8321,
        "messageId": "<a@example.invalid>", "inReplyTo": "b@example.invalid",
        "replyTo": [["name": "Someone Else", "email": "separate@example.invalid"]],
        "authenticationResults": [["method": "spf", "result": "pass"],
                                  ["method": "spf", "result": "fail"],
                                  ["method": "dkim", "result": "temperror"],
                                  ["method": "dmarc", "result": "policy"]],
        "headers": [["name": "Bcc", "value": "secret@example.invalid"]],
        "bccAddresses": [["email": "secret@example.invalid"]]
    ]
    let detail = try headerFixture(fields)
    let technical = try #require(detail.technicalDetails)
    #expect(technical.reported.map(\.label) == ["SPF=pass", "SPF=fail", "DKIM=temperror", "DMARC=policy"])
    #expect(technical.date != nil && technical.rawSize == 8321)
    #expect(technical.messageID == "<a@example.invalid>" && technical.inReplyTo == "b@example.invalid")
    #expect(technical.replyTo == ["separate@example.invalid"])
    #expect(!technical.omitted)
    #expect(detail.recipientMetadata.to?.map(\.email) == ["reader@example.invalid"])
    #expect(detail.envelopeRecipient == "inbox@example.invalid")
    #expect(!String(reflecting: technical).contains("secret@example.invalid"))
}

@Test func technicalFieldsRejectUnsafeOrPartialResultsWithoutDroppingMail() throws {
    let pass = ["method": "spf", "result": "pass"]
    let sets: [Any] = [[pass, ["method": "invalid", "result": "fail"]],
                       [pass, ["method": "dkim", "result": "https://untrusted.invalid"]],
                       Array(repeating: pass, count: 13), [pass, NSNull()] as [Any], "bad"]
    for entries in sets {
        let detail = try headerFixture([
            "authenticationResults": entries, "messageId": "a\u{202E}@example.invalid",
            "inReplyTo": "<url:https://invalid.example>", "date": "2026-02-30T12:00:00Z",
            "replyTo": [["email": "safe@example.invalid"], ["email": "a\n@example.invalid"]],
            "rawSize": -1
        ])
        let technical = try #require(detail.technicalDetails)
        #expect(technical.omitted && technical.reported.isEmpty && technical.replyTo.isEmpty)
        #expect(technical.date == nil && technical.messageID == nil && technical.inReplyTo == nil)
        #expect(technical.rawSize == nil && detail.body == "Synthetic body")
    }
    #expect(try headerFixture([:]).technicalDetails == nil)
    #expect(try headerFixture(["authenticationResults": [], "replyTo": [], "messageId": NSNull()]).technicalDetails == nil)
    let long = try #require(try headerFixture(["replyTo": Array(repeating: ["email": "owner@example.invalid"], count: 33)]).technicalDetails)
    #expect(long.omitted && long.replyTo.isEmpty)
}

private actor HeaderTransport {
    var requests: [String] = []
    func read(_ url: URL) throws -> ReadOnlyClient.Response {
        requests.append(url.path)
        return try BundledReadDemo.response(for: url, paginated: true)
    }
}

@Test @MainActor func technicalFieldsFollowOnlyTheCurrentInboundResponse() async throws {
    let source = HeaderTransport()
    let origin = try #require(URL(string: "https://mail.example.test"))
    let client = try ReadOnlyClient(origin: origin, ownerID: "fixture",
                                    session: .authorized(origin: origin, ownerID: "fixture",
                                                         capabilities: [.mailbox, .inboundDetail], expiresAt: .distantFuture),
                                    authorizedGET: { try await source.read($0) })
    let model = OfflineReadPresentation(client: client)
    await model.load(.inbox)
    await model.open(row: 0)
    #expect(model.technicalDetails?.messageID == "<hold.42@demo.example>")
    #expect(await source.requests.count == 2)
    await model.load(.archive)
    #expect(model.technicalDetails == nil)
    await model.open(row: 0)
    #expect(model.body != nil && model.technicalDetails == nil)
    await model.load(.inbox)
    await model.open(row: 0)
    #expect(model.technicalDetails != nil)
    await model.signOut()
    #expect(model.technicalDetails == nil)
}
#endif
