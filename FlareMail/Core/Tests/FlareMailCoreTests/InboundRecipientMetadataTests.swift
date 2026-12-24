import Foundation
import Testing
@testable import FlareMailCore

private func detail(_ additional: [String: Any]) throws -> ReadOnlyClient.InboundDetail {
    var payload = ["body":"Synthetic body", "envelopeRecipient":"envelope@example.test"] as [String: Any]
    for (key, value) in additional { payload[key] = value }
    return try JSONDecoder().decode(ReadOnlyClient.InboundDetail.self, from: JSONSerialization.data(withJSONObject: payload))
}

@Test func recipientMetadataKeepsCanonicalFieldsSeparateAndIgnoresUnapprovedFields() throws {
    let decoded = try detail([
        "toAddresses":[["name":"Primary", "email":"to@example.test"]],
        "ccAddresses":[["name":"", "email":"cc@example.test"]],
        "bccAddresses":[["name":"Hidden", "email":"hidden@example.test"]],
        "replyTo":[["name":"Reply", "email":"reply@example.test"]],
        "deliveredTo":"different@example.test"
    ])
    #expect(decoded.envelopeRecipient == "envelope@example.test")
    #expect(decoded.recipientMetadata.to?.map(\.displayLabel) == ["Primary <to@example.test>"])
    #expect(decoded.recipientMetadata.cc?.map(\.displayLabel) == ["cc@example.test"])
    #expect(!decoded.recipientMetadata.hasOmitted)
    #expect(try detail([:]).recipientMetadata == .unavailable)
    let empty = try detail(["toAddresses":[],"ccAddresses":[]])
    #expect(empty.recipientMetadata.to == [] && empty.recipientMetadata.cc == [] && !empty.recipientMetadata.hasOmitted)
}

@Test func malformedOrOversizedRecipientMetadataNeverDestroysBodyOrCreatesAnAddress() throws {
    let bad: [[String: Any]] = [
        ["name":"Name\u{202E}", "email":"safe@example.test"],
        ["name":"Bad", "email":"evil\u{202E}@example.test"],
        ["email":"\nleading@example.test"], ["email":"a b@example.test"],
        ["email":String(repeating:"x",count:255)], ["email":true],
        ["name":String(repeating:"N",count:170),"email":"bounded@example.test"],
        ["name":true,"email":"name-invalid@example.test"], ["email":"raw@example.test"]
    ]
    let decoded = try detail(["toAddresses":bad,"ccAddresses":"not an array"])
    #expect(decoded.body == "Synthetic body" && decoded.envelopeRecipient == "envelope@example.test")
    let metadata = decoded.recipientMetadata
    #expect(metadata.hasOmitted && metadata.cc == nil)
    #expect(metadata.to?.map(\.email) == ["safe@example.test","bounded@example.test","name-invalid@example.test","raw@example.test"])
    #expect(metadata.to?.first?.name == "Name\u{FFFD}")
    #expect(metadata.to?[1].name.unicodeScalars.count == 160)
    #expect(InboundRecipientMetadata.reviewedAddress("a\u{2066}@example.test") == nil)
    #expect(InboundRecipientMetadata.reviewedAddress("\nvalid@example.test") == nil)
    #expect(InboundRecipientMetadata.reviewedAddress(" valid@example.test ") == "valid@example.test")
    let oversized = try detail(["toAddresses":Array(repeating:["email":"a@example.test"], count:40)])
    #expect(oversized.recipientMetadata.to?.count == 32 && oversized.recipientMetadata.hasOmitted)
}
