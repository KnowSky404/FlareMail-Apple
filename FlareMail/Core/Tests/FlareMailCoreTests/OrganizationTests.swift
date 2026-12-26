#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

// Captured from Web 61f36c7 on temporary synthetic D1, including operation
// digests computed independently by the Worker. No session material.
private let catalogWire = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","labels":[{"id":"label-1","name":"Travel","nameKey":"travel","revision":"0ccb2e7810ae95c66b6c94462cb4afd2fcdc2e0646eaf43a2138d614e186e1c9"}],"items":[]},"requestId":"de0e179b-48b9-4877-9138-7efd7d3297df"}"#
private let inboxWire = #"{"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","messages":[{"id":"email:mail-1","folder":"inbox","source":"inbound","inboxCategory":"primary","inboxCategoryOverride":null,"fromName":"sender","fromEmail":"sender@example.test","toName":"owner","toEmail":"owner@example.test","envelopeRecipient":"owner@example.test","recipientAddressId":"addr","subject":"Field notes","preview":"原始邮件已写入 R2，后续可以补充正文解析与预览。","body":"","sentAt":"2026-08-20T00:00:00Z","labels":["Inbound","Cloudflare"],"hasAttachments":false,"read":false,"starred":false,"messageId":"<notes@example.test>","inReplyTo":null,"references":null,"archivedAt":null,"searchHitFields":[],"entityKind":"inbound","ownerUserId":"owner","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"","filter":"all","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"labelId":null}},"requestId":"8e3d4ce0-1867-4fc7-8c5c-a6d075039aad"}"#
private let sentWire = #"{"ok":true,"data":{"page":{"folder":"sent","section":"sent","messages":[{"id":"sent.1","folder":"sent","source":"workspace","fromName":"Owner","fromEmail":"owner@example.test","senderAddressId":"addr","recipientAddressId":null,"replyToAddresses":[],"toName":"Reader","toEmail":"reader@example.test","subject":"Sent tickets","preview":"Test","body":"","sentAt":"2026-08-19T00:00:00Z","labels":[],"hasAttachments":false,"read":false,"starred":true,"deliveryStatus":null,"deliveryAttempts":0,"deliveryError":"","deliveredAt":null,"deliveryProvider":null,"deliveryProviderMessageId":null,"deliveryResultKind":null,"deliveryRemoteStatus":null,"deliveryResponsePreview":"","deliveryLastEvent":null,"deliveryLastEventAt":null,"deliveryIdempotencyKey":null,"deliveryAttemptStartedAt":null,"messageId":null,"inReplyTo":null,"references":null,"threadKey":null,"archivedAt":null,"searchHitFields":[],"cc":"","bcc":"","toAddresses":[{"name":"","email":"reader@example.test"}],"ccAddresses":[],"bccAddresses":[],"entityKind":"message","ownerUserId":"owner","userLabels":[{"id":"label-1","name":"Travel"}]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"","filter":"all","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"labelId":null}},"requestId":"ea6a54ba-407a-4f96-a921-fefa70c3bb06"}"#
private let draftsWire = #"{"ok":true,"data":{"page":{"folder":"drafts","section":"drafts","messages":[{"id":"draft-1","folder":"drafts","source":"workspace","fromName":"","fromEmail":"owner@example.test","senderAddressId":"addr","replyToAddresses":[],"toName":"待填写","toEmail":"","cc":"","bcc":"","toAddresses":[],"ccAddresses":[],"bccAddresses":[],"subject":"Draft","preview":"继续补充内容…","body":"","html":"","sentAt":"2026-08-19T00:00:00Z","labels":["Draft"],"read":true,"starred":false,"deliveryStatus":"draft","hasAttachments":false,"searchHitFields":[],"entityKind":"draft","ownerUserId":"owner","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"","filter":"all","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"labelId":null}},"requestId":"f34f54ea-3ee7-4731-8264-408a67c7c8f5"}"#
private let selectionWire = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","labels":[{"id":"label-1","name":"Travel","nameKey":"travel","revision":"0ccb2e7810ae95c66b6c94462cb4afd2fcdc2e0646eaf43a2138d614e186e1c9"}],"items":[{"id":"email:mail-1","entityKind":"inbound","folder":"inbox","addressId":"addr","addressEmail":"owner@example.test","domainId":"domain","subject":"Field notes","archivedAt":null,"read":false,"starred":false,"labelIds":[],"revision":"66f9e577a12bfda538c93f3d05eba966be3ec862800b5d71ac1d11f33cd4fce6"}]},"requestId":"7f5e970e-0865-44cb-a284-1c6d5df578f3"}"#
private let bodyWire = #"{"ownerUserId":"owner","targets":[{"entityKind":"inbound","id":"email:mail-1","folder":"inbox","addressId":"addr","domainId":"domain","revision":"66f9e577a12bfda538c93f3d05eba966be3ec862800b5d71ac1d11f33cd4fce6"}],"action":"star","operationId":"1798296790.a5ed028e-37a8-4951-83ff-944c032b7c97","labelId":null,"labelRevision":null,"name":null}"#
private let receiptWire = #"{"ok":true,"data":{"operation":{"version":1,"ownerUserId":"owner","outcome":"committed","operationId":"1798296790.a5ed028e-37a8-4951-83ff-944c032b7c97","requestSha256":"b4b060dc5eff3810ed86c67fb9d4850ce47453c89db486467c7e6f7a6d5b0731","action":"star","affected":1,"committedAt":"2026-12-26T14:53:10.989Z","expiresAt":1798383190}},"requestId":"2dc94b58-131b-4bfe-a30e-575b47e8109c"}"#
private let conflictWire = #"{"ok":false,"error":{"code":"ORGANIZATION_CONFLICT","message":"标签、邮件、身份或操作已变更，请重新检查。"},"requestId":"5cee0fb8-e3e0-4e3d-8727-82fda0dd7654"}"#
private let renameWire = #"{"ownerUserId":"owner","targets":[],"action":"renameLabel","operationId":"1798296791.42b29334-cfa8-43f0-b3f7-aa31d82eb0d7","labelId":"label-1","labelRevision":"0ccb2e7810ae95c66b6c94462cb4afd2fcdc2e0646eaf43a2138d614e186e1c9","name":"项目 / File"}"#
private let renamedWire = #"{"ok":true,"data":{"operation":{"version":1,"ownerUserId":"owner","outcome":"committed","operationId":"1798296791.42b29334-cfa8-43f0-b3f7-aa31d82eb0d7","requestSha256":"f068d32d41190f8ea2eb8a7a00106fdbdf53f06b93c9db16e2887bd27fc91a65","action":"renameLabel","affected":1,"committedAt":"2026-12-26T14:53:11.008Z","expiresAt":1798383191}},"requestId":"a3e212a4-b31f-4726-a65c-7573dbb77e81"}"#
private let directoryWire = #"{"ok":true,"data":{"domains":[{"id":"domain","domain_name":"example.test","owner_user_id":"owner","enabled":1}],"addresses":[{"id":"addr","email":"owner@example.test","domain_id":"domain","owner_user_id":"owner","receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":null}]}}"#

private func bytes(_ value: String) -> Data { Data(value.utf8) }

private func listed(_ scope: IdentityMail.Scope = .inbox) throws -> Organization {
    var page = Organization()
    try page.checkDirectory(bytes(directoryWire))
    try page.receive(bytes(catalogWire), initial: true)
    page.scope = scope
    let chosen = try #require(page.options.first)
    page.address = chosen
    try page.checkDirectory(bytes(directoryWire))
    try page.receiveList(bytes(scope == .sent ? sentWire : scope == .drafts ? draftsWire : inboxWire))
    page.selected = page.rows
    return page
}

@Test func organizationWebVectors() throws {
    var page = try listed()
    try page.receive(bytes(selectionWire))
    page.state = .preview
    let label = try #require(page.labels.first)
    #expect(page.allows(.star) && page.allows(.archive) && page.allows(.read) && page.allows(.addLabel, label: label))
    #expect(!page.allows(.unstar) && !page.allows(.unarchive) && !page.allows(.removeLabel, label: label))
    #expect(OrganizationProof.conflict(bytes(conflictWire)))
    for (action, body, result) in [(Organization.Action.star,bodyWire,receiptWire), (.renameLabel,renameWire,renamedWire)] {
        let input = try #require(JSONSerialization.jsonObject(with: bytes(body)) as? NSDictionary)
        let op = try #require(input["operationId"] as? String)
        let review = Organization.Review(action: action, label: action.catalogOnly ? label : nil,
            name: input["name"] as? String, items: action.catalogOnly ? [] : page.selected, owner: "owner")
        let (request,proof) = try review.command(operation: op)
        #expect(try JSONSerialization.jsonObject(with: request) as? NSDictionary == input)
        let issued = proof.expires - 86400
        #expect(proof.confirms(bytes(result), owner: "owner", now: issued))
        #expect(!proof.confirms(bytes(result), owner: "other", now: issued))
        #expect(!proof.confirms(bytes(result), owner: "owner", now: proof.expires))
        for change in [("\"affected\":1", "\"affected\":2"), ("committed\"", "unknown\""),
                       ("\"version\":1","\"version\":1,\"version\":1"), ("\"version\":1","\"version\":1,\"x\":1"),
                       ("\"requestSha256\":\"", "\"requestSha256\":\"0"), ("\"operationId\":\"","\"operationId\":\"1"),
                       ("\"action\":\"", "\"action\":\"un"), ("\"expiresAt\":","\"expiresAt\":1")] {
            let altered = result.replacingOccurrences(of: change.0, with: change.1)
            #expect(altered != result)
            #expect(!proof.confirms(bytes(altered), owner: "owner", now: issued))
        }
    }
}

@Test func organizationTransitionsAndNames() throws {
    for scope in [IdentityMail.Scope.sent, .drafts] {
        let row = try #require(listed(scope).rows.first)
        #expect(!row.allows(.archive,label: nil) && !row.allows(.unarchive,label: nil))
        if scope == .drafts {
            #expect(!row.allows(.read,label:nil) && !row.allows(.unread,label:nil))
            #expect(row.allows(.star,label:nil))
        } else {
            #expect(row.allows(.unstar,label:nil) && row.allows(.removeLabel,label:row.labels.first))
        }
    }
    var sent = try listed(.sent)
    sent.rows = []
    try sent.receiveList(bytes(sentWire.replacingOccurrences(of: "\"archivedAt\":null",
        with: "\"archivedAt\":\"2026-08-20T10:20:30.456Z\"")))
    let archived = try #require(sent.rows.first)
    #expect(archived.archived && !archived.allows(.unarchive, label:nil))
    #expect(Organization.validName("项目 / Work"))
    for name in ["", " leading","trailing ", "two  spaces", "a\tb", "a\u{202e}", "e\u{301}",
                 String(repeating:"x", count:49), String(repeating:"汉",count:33)] {
        #expect(!Organization.validName(name))
    }
    var catalog = try listed()
    catalog.state = .catalog
    #expect(!catalog.allows(.renameLabel,label:catalog.labels.first,name:"Travel"))
}

@Test func organizationRejectsAmbiguousEvidence() throws {
    var page = try listed()
    for change in [("\"id\":","\"id\":\"wrong\",\"\\u0069d\":"), ("\"owner\"", "\"other\""),
        ("\"addr\"","\"addr2\""), ("\"domain\"","\"x\""), ("\"inbound\"","\"message\""),
        ("\"Field notes\"", "\"Other\""), ("\"read\":false","\"read\":true"),
        ("\"archivedAt\":null","\"archivedAt\":\"then\""), ("\"labelIds\":[]","\"labelIds\":[\"foreign\"]"),
        ("\"starred\":false","\"starred\":false,\"bcc\":null"), ("\"revision\":\"","\"revision\":\"A"),
        ("\"Travel\"","\"Changed\""), ("\"inbox\"","\"sent\""), ("email:mail-1","email:email:mail-1")] {
        let altered = selectionWire.replacingOccurrences(of: change.0, with: change.1)
        #expect(altered != selectionWire)
        #expect(throws: (any Error).self) { try page.receive(bytes(altered)) }
    }
    for change in [("\"code\":","\"code\":\"x\",\"code\":"), ("false","0"), ("\"message\":","\"extra\":0,\"message\":"),
                   ("\"requestId\"","\"other\""), ("CONFLICT","UNKNOWN")] {
        #expect(!OrganizationProof.conflict(bytes(conflictWire.replacingOccurrences(of: change.0, with: change.1))))
    }
    for change in [("owner@example.test","wrong@example.test"), ("email:mail-1","email:email:z"),
                   ("\"addr\"","\"ADDR\""), ("\"inbox\"","\"archive\""), ("\"owner\"","\"other\""),
                   ("\"entityKind\":\"inbound\"","\"entityKind\":\"draft\"")] {
        var fresh = try listed()
        fresh.rows = []
        #expect(throws: (any Error).self) { try fresh.receiveList(bytes(inboxWire.replacingOccurrences(of: change.0, with: change.1))) }
    }
    #expect(throws: (any Error).self) { try page.checkDirectory(bytes(directoryWire.replacingOccurrences(of:"\"enabled\":1",with:"\"enabled\":0"))) }
    #expect(throws: (any Error).self) { try page.receiveList(bytes(inboxWire)) }
    page.selected += page.rows
    #expect(throws: (any Error).self) { try page.selectionBody() }
}

@Test func organizationBoundsOrderAndVersions() throws {
    var page = try listed()
    page.rows = []
    for i in 1...9 {
        try page.receiveList(bytes(inboxWire.replacingOccurrences(of: "mail-1", with: "mail-\(i)")))
    }
    page.selected = page.rows
    #expect(throws: (any Error).self) { try page.selectionBody() }
    page.selected = Array(page.rows.prefix(8))
    let data = try page.selectionBody()
    let body = try #require(JSONSerialization.jsonObject(with: data) as? [String:Any])
    let targets = try #require(body["targets"] as? [[String:String]])
    #expect(targets.count == 8 && targets[7]["id"] == "email:mail-8")
    var envelope = try #require(JSONSerialization.jsonObject(with: bytes(selectionWire)) as? [String:Any])
    var content = try #require(envelope["data"] as? [String:Any])
    let item = try #require((content["items"] as? [[String:Any]])?.first)
    let rows = targets.map { item.merging($0) { _,b in b } }
    func preview(_ items: [[String:Any]]) throws -> Data {
        content["items"] = items
        envelope["data"] = content
        return try JSONSerialization.data(withJSONObject: envelope)
    }
    #expect(throws: (any Error).self) { try page.receive(preview(rows.reversed())) }
    try page.receive(preview(rows))
    var changed = rows
    changed[7]["revision"] = String(repeating:"f",count:64)
    #expect(throws: (any Error).self) { try page.receive(preview(changed)) }
}

private actor OrganizationServer {
    var signedIn = false
    // A relaunched ephemeral client has no cookie. Preserve server receipts.
    func newClient() { signedIn = false }
    var mode = "success"
    var posts = 0
    var previews = 0
    var checks = 0
    var receipt: String?
    var hold: CheckedContinuation<Void, Never>?
    func set(_ value: String) { mode = value }
    func release() { hold?.resume(); hold = nil }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        let method = request.httpMethod
        #expect(url.host == "organization.synthetic.example")
        func result(_ body: String, _ status: Int = 200) -> PREPasswordSession.Reply {
            .init(status: status, body: bytes(body))
        }
        if url.path == "/api/workspace/session" {
            if method == "POST" { signedIn = true }
            if method == "DELETE" { signedIn = false }
            return result(#"{"ok":true,"data":{"authenticated":\#(signedIn),"authMode":"local","authConfigured":true}}"#)
        }
        if url.path == "/api/workspace/mail-identities" {
            #expect(method == "GET")
            return result(directoryWire)
        }
        if url.path == "/api/workspace/mailbox", url.query?.contains("identity=address") == true {
            #expect(method == "GET")
            return result(inboxWire)
        }
        let path = "/api/workspace/organization/v1"
        if !url.path.hasPrefix(path) {
            #expect(method == "GET")
            let demo = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: demo.status, body: demo.data)
        }
        #expect(url.query == nil && request.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        if method == "GET" {
            #expect(request.httpBody == nil && url.path == path)
            guard let id = request.value(forHTTPHeaderField: "X-Organization-Operation-Id") else {
                return result(catalogWire,mode == "legacy" ? 503 : 200)
            }
            checks += 1
            let digest = try #require(request.value(forHTTPHeaderField: "X-Organization-Request-SHA256"))
            let value = try #require(receipt)
            #expect(value.contains(id) && value.contains(digest))
            if mode == "missing" { return result("",404) }
            if mode == "expired" { return result("",410) }
            return result(value)
        }
        #expect(method == "POST" && request.value(forHTTPHeaderField: "Origin") == "https://organization.synthetic.example")
        let data = try #require(request.httpBody)
        let input = try #require(JSONSerialization.jsonObject(with: data) as? [String:Any])
        if url.path == path + "/selection" {
            previews += 1
            #expect(Set(input.keys) == ["ownerUserId","targets"])
            let targets = try #require(input["targets"] as? [[String:String]])
            #expect(targets.count == 1 && targets[0].count == 5 && targets[0]["id"] == "email:mail-1")
            if previews > 1, mode == "stale" {
                return result(selectionWire.replacingOccurrences(of:"66f9e577",with:"ff000000"))
            }
            return result(selectionWire)
        }
        posts += 1
        #expect(url.path == path && input["action"] as? String == "star")
        let op = try #require(input["operationId"] as? String)
        let issued = try #require(Int(op.prefix(10)))
        var page = try listed()
        try page.receive(bytes(selectionWire))
        let review = Organization.Review(action:.star,label:nil,name:nil,items:page.selected,owner:"owner")
        let (expected,proof) = try review.command(operation: op)
        #expect(try JSONSerialization.jsonObject(with: expected) as? NSDictionary == input as NSDictionary)
        let value = #"{"ok":true,"requestId":"r","data":{"operation":{"version":1,"operationId":"\#(op)","ownerUserId":"owner","requestSha256":"\#(proof.digest)","action":"star","outcome":"committed","affected":1,"expiresAt":\#(proof.expires),"committedAt":"\#(ISO8601DateFormatter().string(from: Date(timeIntervalSince1970:Double(issued))))"}}}"#
        receipt = value
        if mode == "late" || mode == "late401" { await withCheckedContinuation { hold = $0 } }
        switch mode {
        case "loss": throw URLError(.timedOut)
        case "late401": return result("",401)
        case "conflict": return result(conflictWire,409)
        case "ambiguous": return result(conflictWire.replacingOccurrences(of:"\"ok\":false",with:"\"ok\":true,\"ok\":false"),409)
        case "mismatch": return result(value.replacingOccurrences(of:"\"star\"",with:"\"unstar\""))
        default: return result(value)
        }
    }
}

@Test @MainActor func organizationConsentAndReconciliation() async throws {
    for mode in ["success","legacy","stale","conflict","ambiguous","mismatch","loss","late","late401","expired"] {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = OrganizationServer()
        await server.set(mode == "expired" ? "loss" : mode)
        let origin = try SelfHostedOrigin("https://organization.synthetic.example")
        func open() async throws -> SelfHostedInbox {
            await server.newClient()
            let session = try PREPasswordSession(origin: origin.url) { try await server.reply($0) }
            let model = SelfHostedInbox(origin: origin, session: session)
            model.organizationRoot = root
            await model.signIn(username: "fixture", password: "synthetic-only")
            #expect(model.status == .ready)
            #expect(!model.mailboxEditsEnabled)
            await model.loadOrganization()
            return model
        }
        let model = try await open()
        if mode == "legacy" {
            #expect(model.organization.state == .unavailable)
            #expect(await server.posts == 0)
            continue
        }
        let label = try #require(model.organization.labels.first)
        model.reviewOrganization(.deleteLabel,label:label,stamp:model.organization.stamp)
        #expect(model.organization.review == nil)
        model.setMailboxEditsEnabled(true)
        await model.loadOrganization()
        model.reviewOrganization(.deleteLabel,label:label,stamp:model.organization.stamp)
        let canceled = try #require(model.organization.review?.id)
        model.cancelOrganizationReview()
        await model.confirmOrganization(canceled)
        #expect(await server.posts == 0)
        let address = try #require(model.organization.options.first)
        await model.browseOrganization(address,scope:.inbox,stamp:model.organization.stamp)
        let row = try #require(model.organization.rows.first)
        model.toggleOrganization(row.id,stamp:model.organization.stamp)
        await model.previewOrganization(stamp:model.organization.stamp)
        model.reviewOrganization(.star, stamp:model.organization.stamp)
        let id = try #require(model.organization.review?.id)
        #expect(await server.posts == 0)
        let task = Task { await model.confirmOrganization(id) }
        if mode.hasPrefix("late") {
            for _ in 0..<200 where await server.hold == nil { try await Task.sleep(for:.milliseconds(5)) }
            #expect(await server.hold != nil)
            model.setMailboxEditsEnabled(false)
            await server.release()
        }
        await task.value
        await model.confirmOrganization(id)
        let ledger = try OperationLedger<OrganizationProof>(origin:origin.url,owner:"owner",root:root)
        #expect(await server.posts == (mode == "stale" ? 0 : 1))
        if ["success","stale","conflict"].contains(mode) {
            #expect(try ledger.load() == nil)
            #expect(model.organization.state == (mode == "success" ? .confirmed : mode == "stale" ? .unavailable : .changed))
            continue
        }
        if mode == "late401" { #expect(model.status == .disconnected) }
        let saved = try #require(try ledger.load())
        #expect(throws: (any Error).self) { try ledger.reserve(saved) }
        let other = try OperationLedger<OrganizationProof>(origin:origin.url,owner:"other",root:root)
        #expect(try other.load() == nil)
        let fresh = try await open()
        #expect(fresh.organization.state == .unknown)
        #expect(await server.checks == 0)
        await server.set("missing")
        await fresh.checkOrganizationReceipt()
        #expect(fresh.organization.state == .unknown)
        #expect(try ledger.load() == saved)
        await server.set(mode)
        await fresh.checkOrganizationReceipt()
        #expect(fresh.organization.state == (mode == "expired" ? .expired : .confirmed))
        #expect(try ledger.load() == (mode == "expired" ? saved : nil))
        #expect(await server.posts == 1)
    }
}
#endif
