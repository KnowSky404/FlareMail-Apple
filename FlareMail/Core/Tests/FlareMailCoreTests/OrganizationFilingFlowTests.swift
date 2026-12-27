#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import CryptoKit
import Foundation
import Testing
@testable import FlareMailCore

// Stateful schema 52 peer. No product command builder, local account or URLSession.
// Each window has its own synthetic session. Only the server and temporary ledger are shared.
private actor FilingPeer {
    enum Fault {
        case none, stale, malformed, conflict, missingSchema, lost, corruptReceipt, unauthorized
        case holdPreview, holdCommit, missingReceipt, expired
    }
    nonisolated let host = "filing-" + UUID().uuidString.lowercased() + ".synthetic.example"
    private var fault = Fault.none
    private var authenticated = Set<UUID>()
    private var overrides = [String:String]()
    private var trash = Set<String>()
    private var receipt: (operation: String, digest: String, data: Data)?
    private var held: CheckedContinuation<Void,Never>?
    private(set) var previews = 0
    private(set) var commits = 0
    private(set) var lookups = 0
    private(set) var lastOrder = [String]()
    private(set) var lastDigest: String?
    private let ids = ["email:one", "email:two"]
    private let endpoint = "/api/workspace/organization/v1"
    var waiting: Bool { held != nil }
    func inject(_ value: Fault) { fault = value }
    func resume() { held?.resume(); held = nil }

    private func selection(_ id: String) -> [String:String] {
        ["entityKind":"inbound","folder":"inbox","id":id,"addressId":"addr",
         "domainId":"domain","addressEmail":"owner@example.test"]
    }
    private func category(_ id: String) -> String { overrides[id] ?? "updates" }
    private func manual(_ id: String) -> Any { overrides[id].map { $0 as Any } ?? NSNull() }
    private func sha(_ data: Data) -> String {
        SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }
    private func ok(_ data: [String:Any]) throws -> PREPasswordSession.Reply {
        .init(status:200,body:try JSONSerialization.data(withJSONObject:["ok":true,"requestId":"fixture","data":data]))
    }

    func exchange(_ request: URLRequest, window: UUID) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        let method = try #require(request.httpMethod)
        try #require(url.scheme == "https" && url.host == host)
        if url.path == "/api/workspace/session" {
            if method == "POST" { authenticated.insert(window) }
            if method == "DELETE" { authenticated.remove(window) }
            return try ok(["authenticated":authenticated.contains(window),"authMode":"local","authConfigured":true])
        }
        try #require(authenticated.contains(window))
        if !url.path.hasPrefix(endpoint) {
            // Any legacy mutation, destructive delete, send or mark-read is a test failure.
            try #require(method == "GET" && request.httpBody == nil)
            if url.path == "/api/workspace/mail-identities" {
                return try ok(["domains":[["id":"domain","owner_user_id":"owner","domain_name":"example.test","enabled":1]],
                    "addresses":[["id":"addr","owner_user_id":"owner","domain_id":"domain","email":"owner@example.test",
                        "receive_enabled":1,"send_enabled":1,"routing_state":"active","lifecycle_status":"active","deleted_at":NSNull()]]])
            }
            if url.path == "/api/workspace/mailbox", url.query?.contains("identity=") == true {
                let query = try #require(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems)
                try #require(query.contains(.init(name:"identity",value:"address:addr")))
                try #require(query.contains(.init(name:"folder",value:"inbox")))
                let filter = query.first { $0.name == "category" }?.value ?? "all"
                let rows: [[String:Any]] = ids.compactMap { id in
                    guard !trash.contains(id), filter == "all" || category(id) == filter else { return nil }
                    return ["id":id,"source":"inbound","entityKind":"inbound","folder":"inbox","ownerUserId":"owner",
                            "read":false,"starred":false,"recipientAddressId":"addr","toEmail":"owner@example.test",
                            "envelopeRecipient":"owner@example.test","fromEmail":"peer@example.test","subject":"Ticket " + id,
                            "sentAt":"2026-08-01T12:00:00Z","archivedAt":NSNull(),"userLabels":[],
                            "inboxCategory":category(id),"inboxCategoryOverride":manual(id)]
                }
                return try ok(["page":["messages":rows,"identityFilter":["kind":"address","id":"addr"],
                    "section":"inbox","folder":"inbox","query":"","category":filter,"filter":"all","labelId":NSNull(),
                    "deliveryStatus":NSNull(),"hasMore":false,"limit":20,"nextCursor":NSNull()]])
            }
            let demo = try BundledReadDemo.response(for:url,paginated:true)
            return .init(status:demo.status,body:demo.data)
        }
        try #require(url.query == nil)
        let op = request.value(forHTTPHeaderField:"X-Organization-Operation-Id")
        let digest = request.value(forHTTPHeaderField:"X-Organization-Request-SHA256")
        if method == "GET" {
            try #require(url.path == endpoint && request.httpBody == nil)
            if op == nil && digest == nil {
                return try ok(["version":1,"ownerUserId":"owner","items":[],"labels":[]])
            }
            lookups += 1
            let saved = try #require(receipt)
            try #require(op == saved.operation && digest == saved.digest)
            if fault == .missingReceipt { return .init(status:404,body:Data()) }
            if fault == .expired { return .init(status:410,body:Data()) }
            return .init(status:200,body:saved.data)
        }
        try #require(method == "POST" && op == nil && digest == nil)
        try #require(request.value(forHTTPHeaderField:"Origin") == "https://" + host)
        let body = try #require(request.httpBody)
        let row = try checkedWireObject(body,limit:32*1024)
        let preview = url.path == endpoint + "/selection"
        try #require(preview || url.path == endpoint)
        let fields: Set<String> = ["ownerUserId","action","scope","category","targets"]
        try #require(Set(row.keys) == (preview ? fields : fields.union(["operationId"])))
        let action = try #require(row["action"] as? String)
        let proposed = row["category"] as? String
        try #require(row["ownerUserId"] as? String == "owner" && ["trash","setCategory"].contains(action))
        try #require(row["category"] is NSNull || (action == "setCategory" && proposed != nil))
        let scope = try #require(row["scope"] as? [String:Any])
        let source = try #require(scope["category"] as? String)
        try #require(Set(scope.keys) == ["section","category","labelId"])
        try #require(scope["section"] as? String == "inbox" && scope["labelId"] is NSNull)
        let targets = try #require(row["targets"] as? [[String:String]])
        let chosen = targets.compactMap { $0["id"] }
        try #require((1...2).contains(targets.count) && Set(chosen).count == targets.count)
        var items = [[String:Any]]()
        for (target,id) in zip(targets,chosen) {
            try #require(ids.contains(id) && !trash.contains(id))
            try #require(source == "all" || source == category(id))
            try #require(action == "trash" || proposed != overrides[id])
            let evidence = [action,proposed ?? "-",source,id,overrides[id] ?? "-"].joined(separator:"|")
            let revision = sha(Data(evidence.utf8))
            var expected = selection(id)
            if !preview { expected["revision"] = revision }
            try #require(target == expected)
            var item: [String:Any] = target
            item["subject"] = "Ticket " + id
            item["read"] = false
            item["starred"] = false
            item["archivedAt"] = NSNull()
            item["labelIds"] = [String]()
            item["inboxCategory"] = category(id)
            item["inboxCategoryOverride"] = manual(id)
            item["revision"] = (fault == .stale && previews > 0) ? String(repeating:"f",count:64) : revision
            if fault == .malformed { item.removeValue(forKey:"inboxCategoryOverride") }
            items.append(item)
        }
        if preview {
            previews += 1
            if fault == .missingSchema { return .init(status:503,body:Data()) }
            let result = try ok(["version":1,"ownerUserId":"owner","scope":scope,"action":action,
                                 "category":row["category"] ?? NSNull(),"labels":[],"items":items])
            if fault == .holdPreview { await withCheckedContinuation { held = $0 } }
            return result
        }
        commits += 1
        lastOrder = chosen
        let operation = try #require(row["operationId"] as? String)
        let issued = try #require(Int(operation.prefix(10)))
        let hash = sha(body)
        lastDigest = hash
        if fault == .conflict {
            let error = #"{"ok":false,"requestId":"fixture","error":{"code":"ORGANIZATION_CONFLICT","message":"标签、邮件、身份或操作已变更，请重新检查。"}}"#
            return .init(status:409,body:Data(error.utf8))
        }
        let result = try ok(["operation":["version":1,"ownerUserId":"owner","outcome":"committed",
            "operationId":operation,"requestSha256":hash,"action":action,"affected":chosen.count,
            "committedAt":ISO8601DateFormatter().string(from:Date()),"expiresAt":issued + 86400]])
        receipt = (operation,hash,result.body)
        for id in chosen {
            if action == "trash" { trash.insert(id) } else { overrides[id] = proposed }
        }
        if fault == .holdCommit { await withCheckedContinuation { held = $0 } }
        switch fault {
        case .lost: throw URLError(.networkConnectionLost)
        case .unauthorized: return .init(status:401,body:Data())
        case .corruptReceipt:
            let corrupt = String(decoding:result.body,as:UTF8.self).replacingOccurrences(of:hash,with:String(repeating:"0",count:64))
            return .init(status:200,body:Data(corrupt.utf8))
        default: return result
        }
    }
}

@MainActor private struct FilingCase {
    let peer = FilingPeer()
    let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    let origin: SelfHostedOrigin
    let ledger: OperationLedger<OrganizationProof>

    init() throws {
        origin = try SelfHostedOrigin("https://" + peer.host)
        ledger = try OperationLedger(origin:origin.url,owner:"owner",root:root)
    }

    func open(edit: Bool = true) async throws -> SelfHostedInbox {
        let client = UUID()
        let session = try PREPasswordSession(origin:origin.url) { [peer] in
            try await peer.exchange($0,window:client)
        }
        let model = SelfHostedInbox(origin:origin,session:session)
        model.organizationRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only")
        try #require(model.status == .ready)
        #expect(!model.mailboxEditsEnabled)
        if edit { model.setMailboxEditsEnabled(true) }
        await model.loadOrganization()
        return model
    }

    func select(_ model: SelfHostedInbox, category: IdentityMail.Category = .all) async throws {
        try #require(model.organization.state == .catalog)
        let address = try #require(model.organization.options.first)
        await model.browseOrganization(address,scope:.inbox,category:category,stamp:model.organization.stamp)
        try #require(model.organization.state == .list)
        try #require(model.organization.rows.count == 2)
        for row in model.organization.rows.reversed() {
            model.toggleOrganization(row.id,stamp:model.organization.stamp)
        }
    }

    func review(_ model: SelfHostedInbox, _ action: Organization.Action = .trash,
                category: IdentityMail.Category? = nil) async throws -> UUID {
        await model.previewFiling(action,category:category,stamp:model.organization.stamp)
        try #require(model.organization.state == .review)
        let review = try #require(model.organization.review)
        #expect(review.items.map(\.reference) == ["email:two","email:one"])
        #expect(review.items.allSatisfy { !$0.read && !$0.starred })
        #expect(review.action == action)
        #expect(review.category == category)
        #expect(review.sourceCategory == model.organization.sourceCategory)
        return review.id
    }

    func waitForRequest() async throws {
        for _ in 0..<400 {
            if await peer.waiting { return }
            try await Task.sleep(for:.milliseconds(5))
        }
        try #require(await peer.waiting)
    }
}

@Test @MainActor func filingReviewConsentOverrideAndRecoverableTrash() async throws {
    let flow = try FilingCase()
    defer { try? FileManager.default.removeItem(at:flow.root) }
    let model = try await flow.open(edit:false)
    let address = try #require(model.organization.options.first)
    await model.browseOrganization(address,scope:.inbox,stamp:model.organization.stamp)
    #expect(model.organization.state == .catalog)
    model.setMailboxEditsEnabled(true)
    await model.loadOrganization()
    try await flow.select(model,category:.updates)
    #expect(model.organization.rows.allSatisfy { $0.category == .updates && $0.categoryOverride == nil })
    let initial = model.organization.stamp
    await model.previewFiling(.setCategory,stamp:initial)
    await model.previewFiling(.trash,category:.security,stamp:initial)
    #expect(await flow.peer.previews == 0)
    let cancelled = try await flow.review(model)
    model.cancelOrganizationReview()
    #expect(model.organization.state == .list)
    await model.confirmOrganization(cancelled)
    await model.previewFiling(.trash,stamp:initial)
    #expect(await flow.peer.previews == 1)
    #expect(await flow.peer.commits == 0)

    // An override matching the automatic category is still a meaningful edit.
    let set = try await flow.review(model,.setCategory,category:.updates)
    #expect(await flow.peer.previews == 2)
    #expect(await flow.peer.commits == 0)
    await model.confirmOrganization(set)
    await model.confirmOrganization(set)
    #expect(model.organization.state == .confirmed)
    #expect(await flow.peer.previews == 3)
    #expect(await flow.peer.commits == 1)
    #expect(await flow.peer.lastOrder == ["email:two","email:one"])
    #expect(try flow.ledger.load() == nil)
    await model.loadOrganization()
    try await flow.select(model)
    #expect(model.organization.rows.allSatisfy { $0.categoryOverride == .updates })
    #expect(!model.organization.canFile(.setCategory,category:.updates))
    let clear = try await flow.review(model,.setCategory)
    await model.confirmOrganization(clear)
    #expect(model.organization.state == .confirmed)
    await model.loadOrganization()
    try await flow.select(model)
    #expect(model.organization.rows.allSatisfy { $0.categoryOverride == nil && $0.category == .updates })
    let trash = try await flow.review(model)
    await model.confirmOrganization(trash)
    #expect(model.organization.state == .confirmed)
    await model.loadOrganization()
    await model.browseOrganization(address,scope:.inbox,stamp:model.organization.stamp)
    #expect(model.organization.state == .list && model.organization.rows.isEmpty)
    #expect(await flow.peer.commits == 3)
    #expect(await flow.peer.previews == 7)
    #expect(try flow.ledger.load() == nil)
}

@Test @MainActor func filingRejectsStaleOrUnsupportedSelections() async throws {
    for fault in [FilingPeer.Fault.missingSchema,.malformed,.stale,.holdPreview,.conflict] {
        let flow = try FilingCase()
        defer { try? FileManager.default.removeItem(at:flow.root) }
        let model = try await flow.open()
        try await flow.select(model)
        await flow.peer.inject(fault)
        if fault == .holdPreview {
            let stamp = model.organization.stamp
            let task = Task { await model.previewFiling(.trash,stamp:stamp) }
            try await flow.waitForRequest()
            model.setMailboxEditsEnabled(false)
            model.setMailboxEditsEnabled(true)
            await model.loadOrganization()
            let fresh = model.organization.stamp
            await flow.peer.resume()
            await task.value
            #expect(model.organization.state == .catalog && model.organization.stamp == fresh)
        } else if fault == .missingSchema || fault == .malformed {
            await model.previewFiling(.trash,stamp:model.organization.stamp)
            #expect(model.organization.state == .unavailable)
        } else {
            let id = try await flow.review(model)
            await model.confirmOrganization(id)
            #expect(model.organization.state == (fault == .stale ? .unavailable : .changed))
            #expect(await flow.peer.previews == 2)
        }
        #expect(model.organization.review == nil)
        #expect(await flow.peer.commits == (fault == .conflict ? 1 : 0))
        #expect(try flow.ledger.load() == nil)
    }
}

@Test @MainActor func filingPreservesUncertainCommitAcrossRelaunch() async throws {
    for fault in [FilingPeer.Fault.lost,.corruptReceipt,.unauthorized,.holdCommit,.expired] {
        let flow = try FilingCase()
        defer { try? FileManager.default.removeItem(at:flow.root) }
        let model = try await flow.open()
        try await flow.select(model)
        let id = try await flow.review(model,.setCategory,category:.security)
        await flow.peer.inject(fault == .expired ? .lost : fault)
        let task = Task { await model.confirmOrganization(id) }
        if fault == .holdCommit {
            try await flow.waitForRequest()
            #expect(try flow.ledger.load() != nil)
            task.cancel()
            await flow.peer.resume()
        }
        await task.value
        await model.confirmOrganization(id)
        if fault == .unauthorized { #expect(model.status == .disconnected) }
        else if fault != .holdCommit { #expect(model.organization.state == .unknown) }
        let saved = try #require(try flow.ledger.load())
        #expect(saved.action == .setCategory && saved.affected == 2)
        #expect(await flow.peer.lastDigest == saved.digest)
        #expect(await flow.peer.commits == 1)
        let fresh = try await flow.open(edit:false)
        #expect(fresh.organization.state == .unknown)
        #expect(await flow.peer.lookups == 0)
        await flow.peer.inject(.missingReceipt)
        await fresh.checkOrganizationReceipt()
        #expect(fresh.organization.state == .unknown)
        #expect(try flow.ledger.load() == saved)
        await flow.peer.inject(fault == .expired ? .expired : .none)
        await fresh.checkOrganizationReceipt()
        #expect(fresh.organization.state == (fault == .expired ? .expired : .confirmed))
        #expect(try flow.ledger.load() == (fault == .expired ? saved : nil))
        #expect(await flow.peer.lookups == 2)
        #expect(await flow.peer.previews == 2)
        #expect(await flow.peer.commits == 1)
    }
}

@Test @MainActor func filingSiblingEditorAndCompletedWindowInvalidateReview() async throws {
    let flow = try FilingCase()
    defer { try? FileManager.default.removeItem(at:flow.root) }
    let first = try await flow.open()
    let second = try await flow.open()
    try await flow.select(first)
    let stale = try await flow.review(first)
    let editor = UUID()
    second.setFilingEditor(editor,active:true)
    await first.confirmOrganization(stale)
    #expect(first.organization.state == .unavailable)
    #expect(await flow.peer.commits == 0)
    second.setFilingEditor(editor,active:false)
    await first.loadOrganization()
    try await flow.select(first)
    try await flow.select(second)
    let old = try await flow.review(first)
    let current = try await flow.review(second,.setCategory,category:.security)
    await second.confirmOrganization(current)
    #expect(second.organization.state == .confirmed)
    #expect(try flow.ledger.load() == nil)
    let previews = await flow.peer.previews
    await first.confirmOrganization(old)
    #expect(first.organization.state == .changed)
    #expect(await flow.peer.previews == previews)
    #expect(await flow.peer.commits == 1)
}

@Test @MainActor func filingStaleConfirmCannotAdoptAnotherWindowsReceipt() async throws {
    let flow = try FilingCase()
    defer { try? FileManager.default.removeItem(at:flow.root) }
    let first = try await flow.open()
    let second = try await flow.open()
    try await flow.select(first)
    try await flow.select(second)
    let move = try await flow.review(first)
    let categorize = try await flow.review(second,.setCategory,category:.security)
    await flow.peer.inject(.lost)
    await second.confirmOrganization(categorize)
    let marker = try #require(try flow.ledger.load())
    #expect(second.pendingOrganizationAction == .setCategory)
    await first.confirmOrganization(move)
    #expect(first.organization.state == .changed)
    #expect(first.pendingOrganizationAction == nil)
    await first.checkOrganizationReceipt()
    #expect(await flow.peer.lookups == 0)
    #expect(try flow.ledger.load() == marker)
    #expect(await flow.peer.commits == 1)
    await flow.peer.inject(.none)
    await second.checkOrganizationReceipt()
    #expect(second.organization.state == .confirmed)
    #expect(await flow.peer.lookups == 1)
    #expect(try flow.ledger.load() == nil)
}

@Test @MainActor func filingHonorsUnresolvedSiblingDraft() async throws {
    let flow = try FilingCase()
    defer { try? FileManager.default.removeItem(at:flow.root) }
    let model = try await flow.open()
    try await flow.select(model)
    let drafts = try OperationLedger<CreateProof>(origin:flow.origin.url,owner:"owner",root:flow.root)
    let op = "\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString.lowercased())"
    let marker = CreateProof(operation:op,hash:String(repeating:"1",count:64))
    try drafts.reserve(marker)
    await model.previewFiling(.trash,stamp:model.organization.stamp)
    #expect(model.organization.state == .unavailable)
    #expect(await flow.peer.previews == 0)
    #expect(await flow.peer.commits == 0)
    #expect(try drafts.load() == marker)
    #expect(try flow.ledger.load() == nil)
}
#endif
