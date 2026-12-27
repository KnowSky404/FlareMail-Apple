#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private typealias Object = [String: Any]
private let op = "1800000000.12345678-1234-4abc-8def-123456789abc"
private let vector = #"{"ownerUserId":"u","action":"setCategory","category":null,"scope":{"section":"inbox","category":"updates","labelId":null},"targets":[{"entityKind":"inbound","id":"email:m","folder":"inbox","addressId":"a","domainId":"d","addressEmail":"a@example.test","revision":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}],"operationId":"1800000000.12345678-1234-4abc-8def-123456789abc"}"#
private let digest = "47b2305f07473bcc35651cdc56f760fb0cd89eba3037abaef0464d3cbed2ba35"
private let directory = #"{"ok":true,"data":{"domains":[{"id":"d","domain_name":"example.test","owner_user_id":"u","enabled":1}],"addresses":[{"id":"a","email":"a@example.test","domain_id":"d","owner_user_id":"u","receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":null}]}}"#
private let label = #"{"id":"l","name":"Trip","nameKey":"trip","revision":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}"#
private let catalog = #"{"ok":true,"requestId":"local","data":{"version":1,"ownerUserId":"u","labels":[\#(label)],"items":[]}}"#
private let receipt = #"{"ok":true,"requestId":"local","data":{"operation":{"version":1,"ownerUserId":"u","action":"setCategory","outcome":"committed","operationId":"\#(op)","requestSha256":"\#(digest)","committedAt":"2027-01-15T08:00:00.000Z","affected":1,"expiresAt":1800086400}}}"#

private func bytes(_ s: String) -> Data { Data(s.utf8) }
private func envelope(_ payload: Object) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["ok":true, "requestId":"local", "data":payload])
}

private func message(_ id: String = "email:m", folder: String = "inbox", archived: Bool = false) -> Object {
    let inbound = id.hasPrefix("email:"), draft = folder == "drafts"
    var row: Object = [
        "ownerUserId":"u", "entityKind":inbound ? "inbound" : draft ? "draft" : "message", "id":id,
        "folder":folder, "source":inbound ? "inbound" : "workspace", "read":draft, "starred":true,
        "subject":"e\u{301} · 收件", "sentAt":"2027-01-01T00:00:00Z",
        "userLabels":[["id":"l","name":"Trip"]], "toEmail":"a@example.test", "fromEmail":"a@example.test"
    ]
    if !draft { row["archivedAt"] = archived ? "2027-01-03T10:00:00Z" as Any : NSNull() }
    if folder == "inbox" {
        row["recipientAddressId"] = "a"
        row["inboxCategory"] = "updates"
        row["inboxCategoryOverride"] = "updates"
    } else { row["senderAddressId"] = "a" }
    if inbound { row["envelopeRecipient"] = "a@example.test" }
    return row
}

private func listed(_ messages: [Object] = [message()], section: IdentityMail.Scope = .inbox,
                    category: IdentityMail.Category = .all, changing: Object = [:]) throws -> Organization {
    var model = Organization()
    try model.checkDirectory(bytes(directory))
    try model.receive(bytes(catalog), initial: true)
    model.scope = section
    model.sourceLabel = section == .label ? model.labels.first : nil
    model.sourceCategory = category
    model.address = try #require(model.options.first)
    try model.checkDirectory(bytes(directory))
    var page: Object = ["section":section.rawValue,"folder":section.rawValue,"filter":"all","query":"",
        "identityFilter":["kind":"address","id":"a"],"limit":20,"hasMore":false,"nextCursor":NSNull(),
        "deliveryStatus":NSNull(),"labelId":NSNull(),"category":category.rawValue,"messages":messages]
    if section == .label { page["labelId"] = "l" }
    page.merge(changing) { _, new in new }
    try model.receiveList(envelope(["page":page]))
    model.selected = model.rows
    model.state = .list
    return model
}

private func preview(_ model: Organization, _ action: Organization.Action = .trash,
                     _ category: IdentityMail.Category? = nil, changing: Object = [:],
                     itemChange: Object = [:], reversed: Bool = false) throws -> Data {
    let request = try model.filingSelection(action, category: category)
    var payload = try checkedWireObject(request)
    let selectors = try #require(payload.removeValue(forKey: "targets") as? [Object])
    #expect(Set(payload.keys) == ["ownerUserId","action","scope","category"])
    var items = zip(selectors,model.selected).map { target, selected -> Object in
        var row = target
        row["inboxCategory"] = selected.category?.rawValue as Any
        row["inboxCategoryOverride"] = selected.categoryOverride?.rawValue as Any
        row["read"] = selected.read
        row["starred"] = selected.starred
        row["archivedAt"] = selected.archivedAt as Any
        row["labelIds"] = selected.labels.map(\.id).sorted()
        row["subject"] = selected.subject
        row["revision"] = String(repeating:"a",count:64)
        return row
    }
    items[0].merge(itemChange) { _, new in new }
    if reversed { items.reverse() }
    payload["version"] = 1
    payload["labels"] = [try checkedWireObject(bytes(label))]
    payload["items"] = items
    payload.merge(changing) { _, new in new }
    return try envelope(payload)
}

@Test func filingExactSchema52VectorAndReceipt() throws {
    var model = try listed(category: .updates)
    #expect(!model.canFile(.setCategory, category: .updates))
    #expect(model.canFile(.setCategory, category: nil))
    let selection = try model.filingSelection(.setCategory, category: nil)
    let request = try checkedWireObject(selection)
    let selectors = try #require(request["targets"] as? [[String:String]])
    #expect(Set(selectors[0].keys) == ["id","entityKind","folder","addressId","domainId","addressEmail"])
    let response = try preview(model,.setCategory)
    let review = try model.receiveFiling(response, action: .setCategory, category: nil)
    #expect(review.sourceScope == .inbox && review.sourceCategory == .updates && review.category == nil)
    #expect(try model.filingSelection(.setCategory, category: nil) == selection)
    let fresh = try model.receiveFiling(response, action: .setCategory, category: nil)
    #expect(fresh.items == review.items)
    let (requestBody,proof) = try review.command(operation: op)
    #expect(requestBody == bytes(vector))
    #expect(requestBody.count == 396)
    #expect(proof.digest == digest && proof.affected == 1 && proof.action == .setCategory)
    #expect(CreateProof.sum(requestBody + Data([10])) != digest)
    #expect(try OrganizationProof.decodeStored(JSONEncoder().encode(proof)) == proof)
    #expect(proof.confirms(bytes(receipt), owner: "u", now: 1_800_000_000))
    #expect(!proof.confirms(bytes(receipt), owner: "alien", now: 1_800_000_000))
    #expect(!proof.confirms(bytes(receipt), owner: "u", now: proof.expires))
    for (before, after) in [("setCategory","trash"),("committed\"","unknown\""),(digest,String(repeating:"c",count:64)),
        (#""affected":1"#,#""affected":true"#), (#""affected":1"#,#""affected":1.0"#),
        (#""affected":1"#,#""affected":2"#), (#""affected":1"#,#""affected":1,"aff\u0065cted":1"#),
        (#""version":1"#,#""version":1,"extra":null"#),("1800086400","1800086401")] {
        let changed = receipt.replacingOccurrences(of: before, with: after)
        #expect(changed != receipt)
        #expect(!proof.confirms(bytes(changed), owner: "u", now: 1_800_000_000))
    }
}

@Test func filingAutomaticOverrideIsNotTheEffectiveCategory() throws {
    var automatic = message()
    automatic["inboxCategoryOverride"] = NSNull()
    let model = try listed([automatic])
    #expect(!model.canFile(.setCategory, category: nil))
    #expect(!model.canFile(.setCategory, category: .all))
    #expect(!model.canFile(.trash, category: .updates))
    #expect(!model.canFile(.read, category: nil))
    for choice in IdentityMail.Category.allCases where choice != .all {
        var page = model
        #expect(page.canFile(.setCategory, category: choice))
        let reply = try preview(page,.setCategory,choice)
        let review = try page.receiveFiling(reply, action: .setCategory, category: choice)
        #expect(review.category == choice)
        #expect(throws: (any Error).self) { try page.filingSelection(.trash, category: nil) }
        #expect(throws: (any Error).self) { try page.selectionBody() }
        let legacy = Organization.Review(action:.star,label:nil,name:nil,items:review.items,owner:"u")
        #expect(throws: (any Error).self) { try legacy.command(operation: op) }
    }
    var missing = automatic
    missing["inboxCategoryOverride"] = nil
    #expect(throws: (any Error).self) { try listed([missing]) }
    missing["inboxCategory"] = nil
    let legacy = try listed([missing])
    #expect(!legacy.canFile(.trash, category: nil))
    #expect(try !legacy.selectionBody().isEmpty)
}

@Test func filingTypedScopesAndOrder() throws {
    let inbox = message("same"), archive = message("email:archive",archived:true)
    let sent = message("sent",folder:"sent",archived:true), draft = message("same",folder:"drafts")
    let sources: [(IdentityMail.Scope,[Object])] = [
        (.archive,[archive]), (.sent,[sent]), (.drafts,[draft]), (.starred,[inbox,archive,sent,draft]),
        (.label,[draft,sent,archive,inbox])
    ]
    for (section,rows) in sources {
        var page = try listed(rows,section:section)
        #expect(page.canFile(.trash, category:nil))
        #expect(!page.canFile(.setCategory, category:.primary))
        let first = try preview(page)
        if rows.count > 1 {
            let wrong = try preview(page,reversed:true)
            #expect(throws: (any Error).self) { try page.receiveFiling(wrong,action:.trash,category:nil) }
        }
        let review = try page.receiveFiling(first,action:.trash,category:nil)
        let (body,proof) = try review.command(operation: op)
        let fields = try checkedWireObject(body)
        let targets = try #require(fields["targets"] as? [[String:String]])
        #expect(targets.map { $0["id"] } == rows.map { $0["id"] as? String })
        #expect(proof.digest == CreateProof.sum(body) && proof.affected == rows.count)
        #expect(review.sourceLabel?.id == (section == .label ? "l" : nil))
        #expect(review.items.filter(\.archived).allSatisfy { $0.category == nil })
        if rows.count > 1 {
            page.selected.reverse()
            #expect(throws: (any Error).self) { try page.filingSelection(.trash, category:nil) }
        }
    }
}

@Test func filingRejectsStaleOrAmbiguousSelections() throws {
    var page = try listed(category:.updates)
    let response = try preview(page)
    for item in [
        ["addressId":"b"], ["addressEmail":"b@example.test"], ["domainId":"other"], ["entityKind":"message"],
        ["subject":"é · 收件"], ["read":true], ["starred":false], ["labelIds":[] as [String]],
        ["archivedAt":"2027-01-02T00:00:00Z"], ["inboxCategory":"primary"], ["inboxCategoryOverride":NSNull()],
        ["subjectExtra":"untrusted"], ["revision":String(repeating:"F",count:64)]
    ] as [Object] {
        let altered = try preview(page,itemChange:item)
        #expect(throws: (any Error).self) { try page.receiveFiling(altered,action:.trash,category:nil) }
    }
    for fields in [
        ["version":true], ["ownerUserId":"other"], ["action":"setCategory"], ["category":"updates"],
        ["labels":[] as [String]], ["scope":["section":"inbox","category":"all","labelId":NSNull()] as Object],
        ["scope":["section":"starred","category":"updates","labelId":NSNull()] as Object], ["extra":0]
    ] as [Object] {
        let altered = try preview(page,changing:fields)
        #expect(throws: (any Error).self) { try page.receiveFiling(altered,action:.trash,category:nil) }
    }
    let duplicate = bytes(String(decoding:response,as:UTF8.self).replacingOccurrences(of: #""id":"email:m""#,
        with: #""id":"other","\u0069d":"email:m""#))
    #expect(duplicate != response)
    #expect(throws: (any Error).self) { try page.receiveFiling(duplicate,action:.trash,category:nil) }
    _ = try page.receiveFiling(response,action:.trash,category:nil)
    let changed = try preview(page,itemChange:["revision":String(repeating:"f",count:64)])
    #expect(throws: (any Error).self) { try page.receiveFiling(changed,action:.trash,category:nil) }
    page.sourceCategory = .all
    #expect(throws: (any Error).self) { try page.filingSelection(.trash,category:nil) }
}

@Test func filingRequiresExactMembershipAndRestoreIdentifiers() throws {
    for item in [
        ["ownerUserId":"other"], ["recipientAddressId":"wrong"], ["envelopeRecipient":"A@example.test"],
        ["toEmail":"foreign@example.test"], ["deletedAt":"then"], ["quarantinedAt":"then"],
        ["inboxCategoryOverride":"primary"], ["inboxCategory":"forums"], ["id":"email:email:m"]
    ] as [Object] {
        let row = message().merging(item) { _, new in new }
        #expect(throws: (any Error).self) { try listed([row]) }
    }
    #expect(throws: (any Error).self) { try listed(category: .primary) }
    #expect(throws: (any Error).self) { try listed(changing:["query":"q"]) }
    #expect(throws: (any Error).self) { try listed(section:.label, changing:["labelId":"foreign"]) }
    #expect(throws: (any Error).self) { try listed([message().merging(["starred":false]) { _,v in v }],section:.starred) }
    #expect(throws: (any Error).self) { try listed([message().merging(["userLabels":[] as [Object]]) { _,v in v }],section:.label) }
    let dotted = try listed([message("email:m.old")])
    #expect(!dotted.canFile(.trash,category:nil))
    #expect(dotted.canFile(.setCategory,category:.primary))
    var page = try listed((1...9).map { message("email:\($0)") })
    #expect(!page.canFile(.trash,category:nil))
    page.selected.removeLast()
    #expect(page.canFile(.trash,category:nil))
    var mixed = page
    mixed.selected[7] = page.selected[0]
    #expect(!mixed.canFile(.trash,category:nil))
    let eight = try preview(page)
    let full = try page.receiveFiling(eight, action:.trash, category:nil)
    let (_, proof) = try full.command(operation:op)
    #expect(proof.action == .trash && proof.affected == 8)
    #expect(throws: (any Error).self) { try full.command(operation:op.uppercased()) }

    var cross = try listed([message(), message("sent",folder:"sent")],section:.starred)
    for permission in ["receive_enabled","send_enabled"] {
        let denied = directory.replacingOccurrences(of:"\"" + permission + "\":1",with:"\"" + permission + "\":0")
        #expect(throws: (any Error).self) { try cross.checkDirectory(bytes(denied)) }
    }
}

@Test func filingFreezesTheStoredSubjectBehindTheMailboxTitle() throws {
    let draft = message("draft", folder: "drafts")
    let cases: [(Object, String, String, String)] = [
        (draft, "未命名草稿", "", "未命名草稿"),
        (draft, "未命名草稿", "  ", ""),
        (draft, "e\u{301} · 收件", "  e\u{301} · 收件\u{3000}", "e\u{301} · 收件"),
        (draft, "Title", "\u{feff}Title\u{a0}", " Title "),
        (message(), "(no subject)", "", "(no subject)"),
        (message(), "(no subject)", "(no subject)", "")
    ]
    for (row, title, stored, drift) in cases {
        var page = try listed([row.merging(["subject":title]) { _,new in new }], section:.starred)
        #expect(page.selected.first?.reviewSubject == title)
        let response = try preview(page,itemChange:["subject":stored])
        let review = try page.receiveFiling(response,action:.trash,category:nil)
        let item = try #require(review.items.first)
        #expect(item.subject == title && item.reviewSubject.utf8.elementsEqual(stored.utf8))
        let fresh = try page.receiveFiling(response,action:.trash,category:nil)
        #expect(fresh.items == review.items)
        _ = try fresh.command(operation:op)
        let changed = try preview(page,itemChange:["subject":drift])
        #expect(throws: (any Error).self) { try page.receiveFiling(changed,action:.trash,category:nil) }
        let stale = try preview(page,itemChange:["subject":stored,"revision":String(repeating:"f",count:64)])
        #expect(throws: (any Error).self) { try page.receiveFiling(stale,action:.trash,category:nil) }
    }
}

@Test func filingNeverNormalizesScopeOrReceiptFields() throws {
    var page = try listed()
    let response = String(decoding:try preview(page), as:UTF8.self)
    for prefix in ["\u{feff}", "\\uFeFf"] {
        for part in ["inbox", "ownerUserId", "email:m", "a@example.test"] {
            let modified = response.replacingOccurrences(of:"\"" + part + "\"",with:"\"" + prefix + part + "\"")
            #expect(modified != response)
            #expect(throws: (any Error).self) {
                try page.receiveFiling(bytes(modified),action:.trash,category:nil)
            }
        }
        let bad = #"{"ok":false,"requestId":"fixture","error":{"code":"ORGANIZATION_CONFLICT","message":"标签、邮件、身份或操作已变更，请重新检查。"}}"#
        #expect(!OrganizationProof.conflict(bytes(bad.replacingOccurrences(of:"ORGANIZATION_CONFLICT",
                                                                          with:prefix+"ORGANIZATION_CONFLICT"))))
    }
}

@Test func filingSubjectProjectionIsTypedAndBounded() throws {
    let draft = message("draft", folder:"drafts")
    let cases: [(Object, String, String)] = [
        (draft, "Title", " Title\n"),
        (draft, "Title", "\u{200b}Title"),
        (draft, "Title", "\u{202e}Title"),
        (draft, "é", " e\u{301} "),
        (draft, "未命名草稿", String(repeating:" ",count:4097)),
        (message(), "(no subject)", " "),
        (message(), "Title", " Title "),
        (message("workspace"), "(no subject)", ""),
        (message("sent",folder:"sent"), "Title", " Title ")
    ]
    for (row, title, stored) in cases {
        var page = try listed([row.merging(["subject":title]) { _,new in new }],section:.starred)
        let response = try preview(page,itemChange:["subject":stored])
        #expect(throws: (any Error).self) { try page.receiveFiling(response,action:.trash,category:nil) }
    }
}
#endif
