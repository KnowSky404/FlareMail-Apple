#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private let catalog = #"{"ok":true,"data":{"domains":[{"id":"domain","domain_name":"example.test","owner_user_id":"owner","enabled":1}],"addresses":[{"id":"addr","email":"owner@example.test","domain_id":"domain","owner_user_id":"owner","receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":null}]}}"#

// Real response data from #74's isolated Worker routes on synthetic D1.
// The test has no signing key. No proof from this fixture grants live access.
private let archive = #"{"page":{"version":1,"collection":"archive","labelId":null,"identityFilter":null,"limit":20,"messages":[{"status":"active","id":"email:mail-1","entityKind":"inbound","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","ownerUserId":"owner","addressId":"addr","domainId":"domain","addressEmail":"owner@example.test","labelName":null,"subject":"Field notes","sentAt":"2026-08-20T00:00:00Z","read":false,"starred":true,"deliveryStatus":null,"revision":"ssjKI4p5_i0MjC9pHk-UJ3hgSoTlL3SAnDXP6FwzYX4","expiresAt":1798295652,"proof":"cp1.1798295652.ssjKI4p5_i0MjC9pHk-UJ3hgSoTlL3SAnDXP6FwzYX4.xVU2y_a6ZlmO0wPvWQu6mZ2dE2vav8EdrmzklI0996o"},{"status":"active","id":"sent.1","entityKind":"message","folder":"sent","archivedAt":"2026-08-20T10:20:30.456Z","ownerUserId":"owner","addressId":"addr","domainId":"domain","addressEmail":"owner@example.test","labelName":null,"subject":"Sent tickets","sentAt":"2026-08-19T00:00:00Z","read":false,"starred":true,"deliveryStatus":null,"revision":"z4CZT8pPNDccf2T3Ckl8JVnqTcmuubakEpj1BLCqvOI","expiresAt":1798295652,"proof":"cp1.1798295652.z4CZT8pPNDccf2T3Ckl8JVnqTcmuubakEpj1BLCqvOI.uw80j2kt-hVgQG3X7_W-ZFX7BVAzL50a2vJk8vpS4Ec"}],"nextCursor":null,"hasMore":false}}"#
private let inbound = #"{"version":1,"collection":"archive","labelId":null,"identityFilter":null,"status":"active","id":"email:mail-1","entityKind":"inbound","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","ownerUserId":"owner","addressId":"addr","domainId":"domain","addressEmail":"owner@example.test","labelName":null,"subject":"Field notes","sentAt":"2026-08-20T00:00:00Z","read":false,"starred":true,"deliveryStatus":null,"revision":"ssjKI4p5_i0MjC9pHk-UJ3hgSoTlL3SAnDXP6FwzYX4","expiresAt":1798295652,"from":{"name":"sender","email":"sender@example.test"},"to":[],"cc":[],"replyTo":[],"body":"Sample body","bodyState":"text"}"#
private let sent = #"{"version":1,"collection":"archive","labelId":null,"identityFilter":null,"status":"active","id":"sent.1","entityKind":"message","folder":"sent","archivedAt":"2026-08-20T10:20:30.456Z","ownerUserId":"owner","addressId":"addr","domainId":"domain","addressEmail":"owner@example.test","labelName":null,"subject":"Sent tickets","sentAt":"2026-08-19T00:00:00Z","read":false,"starred":true,"deliveryStatus":null,"revision":"z4CZT8pPNDccf2T3Ckl8JVnqTcmuubakEpj1BLCqvOI","expiresAt":1798295652,"from":{"name":"Owner","email":"owner@example.test"},"to":[{"name":"","email":"reader@example.test"}],"cc":[],"replyTo":[],"body":"<b>One</b>","bodyState":"text"}"#
private let starred = #"{"page":{"version":1,"collection":"starred","labelId":null,"identityFilter":null,"limit":20,"messages":[{"status":"active","id":"email:mail-1","entityKind":"inbound","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","ownerUserId":"owner","addressId":"addr","domainId":"domain","addressEmail":"owner@example.test","labelName":null,"subject":"Field notes","sentAt":"2026-08-20T00:00:00Z","read":false,"starred":true,"deliveryStatus":null,"revision":"ssjKI4p5_i0MjC9pHk-UJ3hgSoTlL3SAnDXP6FwzYX4","expiresAt":1798295652,"proof":"cp1.1798295652.ssjKI4p5_i0MjC9pHk-UJ3hgSoTlL3SAnDXP6FwzYX4.hr4WkoEY-s4SAM_DTWFloZ1cCcM8yFHbcWzFoio2da4"},{"status":"active","id":"sent.1","entityKind":"message","folder":"sent","archivedAt":"2026-08-20T10:20:30.456Z","ownerUserId":"owner","addressId":"addr","domainId":"domain","addressEmail":"owner@example.test","labelName":null,"subject":"Sent tickets","sentAt":"2026-08-19T00:00:00Z","read":false,"starred":true,"deliveryStatus":null,"revision":"z4CZT8pPNDccf2T3Ckl8JVnqTcmuubakEpj1BLCqvOI","expiresAt":1798295652,"proof":"cp1.1798295652.z4CZT8pPNDccf2T3Ckl8JVnqTcmuubakEpj1BLCqvOI.EotsfOga6DCKzLfIX91b5S5SBPfKn40E9rgNzloRPMM"}],"nextCursor":null,"hasMore":false}}"#
private let starredDetail = #"{"version":1,"collection":"starred","labelId":null,"identityFilter":null,"status":"active","id":"email:mail-1","entityKind":"inbound","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","ownerUserId":"owner","addressId":"addr","domainId":"domain","addressEmail":"owner@example.test","labelName":null,"subject":"Field notes","sentAt":"2026-08-20T00:00:00Z","read":false,"starred":true,"deliveryStatus":null,"revision":"ssjKI4p5_i0MjC9pHk-UJ3hgSoTlL3SAnDXP6FwzYX4","expiresAt":1798295652,"from":{"name":"sender","email":"sender@example.test"},"to":[],"cc":[],"replyTo":[],"body":"Sample body","bodyState":"text"}"#
private let filtered = #"{"page":{"version":1,"collection":"starred","labelId":null,"identityFilter":{"kind":"address","id":"addr"},"limit":20,"messages":[{"status":"active","id":"email:mail-1","entityKind":"inbound","folder":"inbox","archivedAt":"2026-07-01T00:00:00Z","ownerUserId":"owner","addressId":"addr","domainId":"domain","addressEmail":"owner@example.test","labelName":null,"subject":"Field notes","sentAt":"2026-08-20T00:00:00Z","read":false,"starred":true,"deliveryStatus":null,"revision":"ssjKI4p5_i0MjC9pHk-UJ3hgSoTlL3SAnDXP6FwzYX4","expiresAt":1798295652,"proof":"cp1.1798295652.ssjKI4p5_i0MjC9pHk-UJ3hgSoTlL3SAnDXP6FwzYX4.reykv5xp0_O4lsISVGu0s08wZYHnWc7Q0PyTvEU8U_k"},{"status":"active","id":"sent.1","entityKind":"message","folder":"sent","archivedAt":"2026-08-20T10:20:30.456Z","ownerUserId":"owner","addressId":"addr","domainId":"domain","addressEmail":"owner@example.test","labelName":null,"subject":"Sent tickets","sentAt":"2026-08-19T00:00:00Z","read":false,"starred":true,"deliveryStatus":null,"revision":"z4CZT8pPNDccf2T3Ckl8JVnqTcmuubakEpj1BLCqvOI","expiresAt":1798295652,"proof":"cp1.1798295652.z4CZT8pPNDccf2T3Ckl8JVnqTcmuubakEpj1BLCqvOI.QOZ-_idzSQUQaJe1hApUdrx4mkP_lcniqhtJw7T4vOc"}],"nextCursor":null,"hasMore":false}}"#
private let labeled = #"{"page":{"version":1,"collection":"label","labelId":"label-1","identityFilter":null,"limit":20,"messages":[{"status":"active","id":"sent.1","entityKind":"message","folder":"sent","archivedAt":"2026-08-20T10:20:30.456Z","ownerUserId":"owner","addressId":"addr","domainId":"domain","addressEmail":"owner@example.test","labelName":"Travel","subject":"Sent tickets","sentAt":"2026-08-19T00:00:00Z","read":false,"starred":true,"deliveryStatus":null,"revision":"qFn_pit_wR7DPnPBpMMqHntGLkjAJAHOA49X_bEcO-Q","expiresAt":1798295652,"proof":"cp1.1798295652.qFn_pit_wR7DPnPBpMMqHntGLkjAJAHOA49X_bEcO-Q.7TA_vnJOiMP39w7Xs9kuYl1w5KGmXtb5O1HfJtZYT5o"}],"nextCursor":null,"hasMore":false}}"#
private let labeledDetail = #"{"version":1,"collection":"label","labelId":"label-1","identityFilter":null,"status":"active","id":"sent.1","entityKind":"message","folder":"sent","archivedAt":"2026-08-20T10:20:30.456Z","ownerUserId":"owner","addressId":"addr","domainId":"domain","addressEmail":"owner@example.test","labelName":"Travel","subject":"Sent tickets","sentAt":"2026-08-19T00:00:00Z","read":false,"starred":true,"deliveryStatus":null,"revision":"qFn_pit_wR7DPnPBpMMqHntGLkjAJAHOA49X_bEcO-Q","expiresAt":1798295652,"from":{"name":"Owner","email":"owner@example.test"},"to":[{"name":"","email":"reader@example.test"}],"cc":[],"replyTo":[],"body":"<b>One</b>","bodyState":"text"}"#
private let expiry = 1798295652
private func envelope(_ payload: String) -> Data {
    Data(#"{"ok":true,"requestId":"local","data":\#(payload)}"#.utf8)
}

@Test func verifiedCollectionWorkerVectors() throws {
    let directory = try VerifiedCollection.Directory(Data(catalog.utf8))
    let now = expiry - 200
    var page = VerifiedCollection(source: .archive)
    try page.receive(envelope(archive), directory: directory, now: now)
    #expect(page.rows.map(\.folder) == ["inbox", "sent"])
    let first = try page.read(envelope(inbound), item: page.rows[0], directory: directory, now: now)
    #expect(first.body == "Sample body" && first.to.isEmpty && page.rows[0].unread)
    let second = try page.read(envelope(sent), item: page.rows[1], directory: directory, now: now)
    #expect(second.body == "<b>One</b>" && second.to.first?.email == "reader@example.test")
    #expect(throws: (any Error).self) { try page.read(envelope(sent), item: page.rows[0], directory: directory, now: now) }
    #expect(throws: (any Error).self) { try page.read(envelope(inbound), item: page.rows[0], directory: directory, now: expiry) }
    var label = VerifiedCollection(source: .label(.init(id: "label-1", name: "Travel")))
    try label.receive(envelope(labeled), directory: directory, now: now)
    #expect(try label.read(envelope(labeledDetail), item: label.rows[0], directory: directory, now: now).body == second.body)
    let address = try #require(directory.options.last)
    var selected = VerifiedCollection(source: .starred, identity: address)
    try selected.receive(envelope(filtered), directory: directory, now: now)
    #expect(throws: (any Error).self) { try selected.read(envelope(starredDetail), item: selected.rows[0], directory: directory, now: now) }
    #expect(throws: (any Error).self) { try selected.receive(envelope(starred), directory: directory, now: now) }
}

@Test func verifiedCollectionRejectsMixedProofsAndUntrustedFields() throws {
    let directory = try VerifiedCollection.Directory(Data(catalog.utf8))
    let now = expiry - 10
    var page = VerifiedCollection(source: .starred)
    try page.receive(envelope(starred), directory: directory, now: now)
    let row = try #require(page.rows.first)
    for (from, to) in [
        ("\"active\"", "\"deleted\""), ("\"owner\"", "\"other\""), ("\"addr\"", "\"foreign\""),
        ("\"domain\"", "\"another\""), ("\"starred\":true", "\"starred\":false"),
        ("\"inbound\"", "\"draft\""), ("email:mail-1", "email:email:mail-1"),
        ("\"version\":1", "\"version\":1,\"version\":1"), ("owner@example.test", "other@example.test"),
        ("\"subject\":", "\"bcc\":[],\"subject\":"), ("\"labelId\":null,", ""),
        ("\"identityFilter\":null", "\"identityFilter\":{\"kind\":\"domain\",\"id\":\"domain\"}")
    ] {
        var bad = VerifiedCollection(source: .starred)
        #expect(throws: (any Error).self) {
            try bad.receive(envelope(starred.replacingOccurrences(of: from, with: to)), directory: directory, now: now)
        }
    }
    for altered in [
        starred.replacingOccurrences(of: "cp1.", with: "sp1."),
        starred.replacingOccurrences(of: row.proof, with: page.rows[1].proof),
        starred.replacingOccurrences(of: "\"hasMore\":false", with: "\"hasMore\":true")
    ] {
        var bad = VerifiedCollection(source: .starred)
        #expect(throws: (any Error).self) { try bad.receive(envelope(altered), directory: directory, now: now) }
    }
    var bad = VerifiedCollection(source: .starred)
    #expect(throws: (any Error).self) { try bad.receive(envelope(starred), directory: directory, now: expiry - 301) }
    for (from, to) in [
        ("Sample body", ""), ("Sample body", String(repeating: "界", count: 349526)),
        ("\"text\"", "\"html\""), ("Field notes", "Other"), ("\"read\":false", "\"read\":true"),
        ("\"body\":", "\"html\":\"hidden\",\"body\":"), ("\"name\":", "\"bcc\":[],\"name\":"),
        (row.wire.revision, page.rows[1].wire.revision), ("\"starred\"", "\"archive\""),
        ("\"addr\"", "\"other\""), ("\"owner\"", "\"foreign\""), ("\"domain\"", "\"foreign\""),
        ("\"expiresAt\":\(expiry)", "\"expiresAt\":\(expiry + 1)")
    ] {
        let data = envelope(starredDetail.replacingOccurrences(of: from, with: to))
        #expect(throws: (any Error).self) { try page.read(data, item: row, directory: directory, now: now) }
    }
    let empty = starredDetail.replacingOccurrences(of: "Sample body", with: "").replacingOccurrences(of: "\"text\"", with: "\"empty\"")
    #expect(try page.read(envelope(empty), item: row, directory: directory, now: now).body.isEmpty)
}

@Test func verifiedCollectionPagingAndTypedCollisions() throws {
    let directory = try VerifiedCollection.Directory(Data(catalog.utf8))
    let now = expiry - 60
    typealias Object = [String: Any]
    let wrapper = try JSONSerialization.jsonObject(with: Data(starred.utf8)) as? Object
    let messages = (wrapper?["page"] as? Object)?["messages"] as? [Object]
    let source = try #require(messages?.last)
    func makePage(_ count: Int, next: String?) throws -> Data {
        let rows = (0..<count).map { index in
            var row = source
            row["id"] = index <= 1 ? "shared" : "mail-\(index)"
            let revision = String(repeating: "a", count: 40) + String(format: "%03d", index)
            row["revision"] = revision
            row["proof"] = "cp1.\(expiry).\(revision)." + String(repeating: "b", count: 43)
            if index == 1 {
                row["entityKind"] = "draft"
                row["read"] = true
                row["folder"] = "drafts"
                row["deliveryStatus"] = "draft"
                row["archivedAt"] = NSNull()
            }
            return row
        }
        let page: Object = ["version": 1, "collection": "starred", "labelId": NSNull(), "identityFilter": NSNull(),
                            "limit": 20, "messages": rows, "hasMore": next != nil, "nextCursor": next as Any? ?? NSNull()]
        return try JSONSerialization.data(withJSONObject: ["ok": true, "requestId": "local", "data": ["page": page]])
    }
    var page = VerifiedCollection(source: .starred)
    let first = try makePage(20, next: "next_2")
    try page.receive(first, directory: directory, now: now)
    #expect(page.rows.count == 20 && page.cursor == "next_2")
    #expect(page.rows[0].id != page.rows[1].id && page.rows[1].folder == "drafts")
    #expect(throws: (any Error).self) { try page.receive(first, directory: directory, now: now) }
    #expect(throws: (any Error).self) { try page.receive(makePage(1, next: nil), directory: directory, now: now) }
    try page.receive(envelope(starred), directory: directory, now: now)
    #expect(page.rows.count == 22 && !page.hasMore)
}

private actor CollectionServer {
    var signedIn = false
    private var mode = ""
    private var hold: CheckedContinuation<Void, Never>?
    private(set) var details = 0
    private(set) var lists = 0
    var waiting: Bool { hold != nil }
    func set(_ mode: String) { self.mode = mode }
    func release() { hold?.resume(); hold = nil }
    let until = Int(Date().timeIntervalSince1970) + 210

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "scope.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data(#"{"ok":true,"data":{"authenticated":\#(signedIn),"authMode":"local","authConfigured":true}}"#.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil && !url.absoluteString.contains("cp1"))
        if url.path == "/api/workspace/mail-identities" {
            let body = mode == "disabled" && details > 0 ? catalog.replacingOccurrences(of: "\"enabled\":1", with: "\"enabled\":0") : catalog
            return .init(status: 200, body: Data(body.utf8))
        }
        if url.path == "/api/workspace/mailbox", url.query == "folder=starred&limit=20" {
            return .init(status: 200, body: envelope(#"{"page":{"folder":"starred","labelId":null,"query":"","filter":"all","messages":[],"identityFilter":null,"deliveryStatus":null,"limit":20,"hasMore":false,"nextCursor":null}}"#))
        }
        func live(_ value: String) -> String { value.replacingOccurrences(of: String(expiry), with: String(until)) }
        if url.path == "/api/workspace/collections/v1" {
            lists += 1
            #expect(url.query == "collection=starred&limit=20")
            #expect(request.value(forHTTPHeaderField: "X-Collection-Proof") == nil)
            return .init(status: mode == "noKey" ? 503 : 200, body: envelope(live(starred)))
        }
        if url.path == "/api/workspace/collections/v1/detail" {
            details += 1
            #expect(url.query == "collection=starred&entityKind=inbound&id=email%3Amail-1&folder=inbox&addressId=addr&domainId=domain")
            #expect(request.value(forHTTPHeaderField: "X-Collection-Proof") == live("cp1.1798295652.ssjKI4p5_i0MjC9pHk-UJ3hgSoTlL3SAnDXP6FwzYX4.hr4WkoEY-s4SAM_DTWFloZ1cCcM8yFHbcWzFoio2da4"))
            if mode.hasPrefix("late") { await withCheckedContinuation { hold = $0 } }
            let status = mode == "late401" ? 401 : mode == "changed" ? 409 : 200
            return .init(status: status, body: envelope(live(starredDetail)))
        }
        #expect(details == 0 || url.path == "/api/workspace/mailbox")
        let reply = try BundledReadDemo.response(for: url, paginated: true)
        return .init(status: reply.status, body: reply.data)
    }
}

@Test @MainActor func verifiedCollectionRequiresUserSelectionAndRejectsLateResponses() async throws {
    for mode in ["success", "noKey", "disabled", "changed", "late", "late401"] {
        let server = CollectionServer()
        await server.set(mode)
        let origin = try SelfHostedOrigin("https://scope.synthetic.example")
        let session = try PREPasswordSession(origin: origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin: origin, session: session)
        await model.signIn(username: "fixture", password: "synthetic-only")
        await model.browseCollection(.starred)
        #expect(await server.lists == 0)
        await model.startVerifiedCollection(.starred)
        #expect(await server.details == 0)
        if mode == "noKey" {
            #expect(model.verifiedCollection?.failed == true)
            continue
        }
        let item = try #require(model.verifiedCollection?.rows.first)
        let task = Task { await model.readVerifiedMessage(item.id) }
        if mode.hasPrefix("late") {
            for _ in 0..<1000 {
                if await server.waiting { break }
                try await Task.sleep(for: .milliseconds(1))
            }
            try #require(await server.waiting)
            model.closeVerifiedCollection()
            task.cancel()
            await server.release()
        }
        await task.value
        #expect(await server.details == 1)
        if mode == "success" {
            #expect(model.verifiedCollection?.detail?.body == "Sample body")
            model.backToVerifiedList()
            #expect(model.verifiedCollection?.rows.first?.id == item.id)
            await model.startVerifiedCollection(.starred)
            await model.readVerifiedMessage(item.id)
            #expect(await server.details == 1)
            await model.refreshCollection()
            #expect(model.verifiedCollection == nil)
        } else if mode.hasPrefix("late") {
            #expect(model.verifiedCollection == nil)
            if mode == "late401" { #expect(model.status != .ready) }
        } else { #expect(model.verifiedCollection?.failed == true) }
        #expect(model.verifiedCollection?.detail == nil && !model.mailboxEditsEnabled)
    }
}
#endif
