#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private let opened = """
{"message":{"id":"draft-a","source":"workspace","folder":"drafts","deliveryStatus":"draft",
"subject":"Book","body":"Original","html":"","senderAddressId":"sender-a","fromName":"Library",
"fromEmail":"library@example.invalid","replyToAddresses":[],"hasAttachments":false,"starred":true,
"toAddresses":[{"name":"读者","email":"reader@example.invalid"}],"toEmail":"reader@example.invalid",
"ccAddresses":[{"name":"Copy","email":"copy@example.invalid"}],"cc":"Copy <copy@example.invalid>",
"bccAddresses":[{"name":"Hidden","email":"private@example.invalid"}],"bcc":"Hidden <private@example.invalid>",
"messageId":"<current@example.invalid>","inReplyTo":"<prev@example.invalid>","references":"<prev@example.invalid>",
"sentAt":"2026-01-01T00:00:00.000Z"},"html":"","attachments":[],"bodyRevision":null,"attachmentRevision":2,
"receipt":{"version":1,"ownerUserId":"owner","id":"draft-a","entityKind":"draft","folder":"drafts",
"status":"active","updatedAt":"2026-01-01T00:00:00.000Z","bodyRevision":null,"attachmentRevision":2}}
"""

private let expectedReplacement = """
{"draftId":"draft-a","expectedUpdatedAt":"2026-01-01T00:00:00.000Z","bodyRevision":null,"attachmentRevision":2,
"senderAddressId":"sender-a","to":[{"name":"读者","email":"reader@example.invalid"}],
"cc":[{"name":"Copy","email":"copy@example.invalid"}],"bcc":[{"name":"Hidden","email":"private@example.invalid"}],
"replyTo":[],"messageId":"<current@example.invalid>","inReplyTo":"<prev@example.invalid>","references":"<prev@example.invalid>",
"subject":"Changed","body":"Read 旅行","html":""}
"""

private func stagingSource(_ changes: [String: Any] = [:], outer: [String: Any] = [:],
                           object: Bool = false) throws -> ActiveDraft.Snapshot {
    var data = try #require(JSONSerialization.jsonObject(with: Data(opened.utf8)) as? [String: Any])
    let message = try #require(data["message"] as? [String: Any])
    data["message"] = message.merging(changes) { _, new in new }
    data.merge(outer) { _, new in new }
    if object {
        var receipt = try #require(data["receipt"] as? [String: Any])
        data["bodyRevision"] = "object-v1"
        receipt["bodyRevision"] = "object-v1"
        data["receipt"] = receipt
    }
    let row = try #require(ActiveDraft.collectionSnapshot(id: "draft-a", subject: "Book",
        sentAt: "2026-01-01T00:00:00.000Z", folder: "drafts", source: "workspace", deliveryStatus: "draft"))
    return try row.snapshot(JSONSerialization.data(withJSONObject: ["ok": true, "data": data]),
                            owner: "owner", requireStar: false)
}

@Test func localDraftPreservesTheObservedReplacementAndFreezesPreview() throws {
    let source = try stagingSource()
    var edit = try #require(source.localStage)
    #expect(!edit.isDirty && edit.preview == nil)
    #expect(edit.fromEmail == "library@example.invalid" && edit.fromName == "Library")
    #expect(edit.recipients.bcc == ["private@example.invalid"])
    edit.subject = "Changed"
    edit.body = "Read 旅行"
    let frozen = try #require(edit.preview)
    edit.subject = "Later"
    edit.body = "New typing"
    #expect(frozen.subject == "Changed" && frozen.body == "Read 旅行")
    #expect(edit.isDirty && source.text == "Original" && source.row.subject == "Book")
    let wire = try JSONSerialization.jsonObject(with: frozen.replacementJSON()) as? NSDictionary
    let expected = try JSONSerialization.jsonObject(with: Data(expectedReplacement.utf8)) as? NSDictionary
    #expect(wire != nil && wire == expected)
    edit.subject = "Book"
    edit.body = "Original"
    #expect(!edit.isDirty)
}

@Test func draftReplacementRequiresSameSourceAndFreshExactIdentity() throws {
    let opened = try stagingSource()
    let original = try #require(opened.localStage)
    var stage = original
    stage.body = "Read 旅行"
    stage.subject = "Changed"
    let preview = try #require(stage.preview)
    let refreshed = try stagingSource()
    let fresh = try #require(refreshed.localStage)
    let directory = """
    {"ok":true,"data":{"domains":[{"id":"d","owner_user_id":"owner","domain_name":"example.invalid"}],
    "addresses":[{"id":"sender-a","owner_user_id":"owner","domain_id":"d","local_part":"library",
    "email":"library@example.invalid","display_name":"Library","lifecycle_status":"active"}]}}
    """
    let bytes = Data(directory.utf8)
    let candidate = try preview.checkedReplacement(source: original, fresh: fresh, catalog: bytes)
    #expect(try candidate == preview.replacementJSON())
    #expect(try preview.checkedReplacement(source: fresh, fresh: fresh, catalog: bytes) == nil)
    let different = try stagingSource(object: true)
    let later = try #require(different.localStage)
    #expect(try preview.checkedReplacement(source: original, fresh: later, catalog: bytes) == nil)
    for token in ["Library", "sender-a", "active", "owner", "library@example.invalid"] {
        let wrong = Data(directory.replacingOccurrences(of: token, with: "other").utf8)
        let result = try? preview.checkedReplacement(source: original, fresh: fresh, catalog: wrong)
        #expect(result == nil)
    }
}

@Test func localDraftRefusesIncompleteOrLossyInputs() throws {
    for change: [String: Any] in [
        ["html": "<script>bad</script>"], ["hasAttachments": true], ["replyToAddresses": [["email": "x@example.invalid"]]],
        ["senderAddressId": NSNull()], ["fromEmail": "bad"], ["fromName": "Unsafe\n"],
        ["cc": ""], ["bccAddresses": []], ["toAddresses": [["name": " trim ", "email": "reader@example.invalid"]]],
        ["messageId": "not canonical"], ["inReplyTo": "<UPPER@example.invalid>"],
        ["references": "<dup@example.invalid> <dup@example.invalid>"], ["threadKey": "extra"],
        ["body": " text"], ["body": "text\u{feff}"]
    ] {
        #expect(try stagingSource(change).localStage == nil)
    }
    #expect(try stagingSource(outer: ["attachments": [["state": "uploading"]]]).localStage == nil)
    #expect(try stagingSource(outer: ["html": "<b>bad</b>"]).localStage == nil)
}

@Test func localDraftRetainsCanonicalRevisionAndByteExactEdits() throws {
    var edit = try #require(try stagingSource(["body": "é"], object: true).localStage)
    edit.body = "e\u{301}"
    #expect(edit.isDirty)
    let frozen = try #require(edit.preview)
    let wire = try #require(try JSONSerialization.jsonObject(with: frozen.replacementJSON()) as? [String: Any])
    #expect(wire["bodyRevision"] as? String == "object-v1")
    #expect((wire["body"] as? String)?.utf8.elementsEqual(edit.body.utf8) == true)
    for subject in ["", "未命名草稿", "space ", "bad\nheader", String(repeating: "字", count: 333)] {
        edit.subject = subject
        #expect(edit.preview == nil)
    }
    edit.subject = "Revised"
    for body in [" leading", "trailing\n", "embedded\u{0}null", String(repeating: "a", count: 262145)] {
        edit.body = body
        #expect(edit.preview == nil && edit.body == body)
    }
}
#endif
