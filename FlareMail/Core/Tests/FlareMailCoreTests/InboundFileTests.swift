#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

// Synthetic v3 responses from Web #72 local Worker, D1 and R2 with a text/plain fixture.
private actor FileService {
    let fault: String
    init(_ fault: String) { self.fault = fault }
    private var signedIn = false
    private(set) var requests: [String] = []
    private var gate: CheckedContinuation<Void, Never>?
    var waiting: Bool { gate != nil }
    func release() { gate?.resume(); gate = nil }

    func exchange(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "search.synthetic.example")
        if url.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signedIn = true }
            if request.httpMethod == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        #expect(request.httpMethod == "GET" && request.httpBody == nil && signedIn)
        if url.path == "/api/workspace/mailbox/metrics" { return .init(status: 404, body: Data()) }
        let base = "/api/workspace/messages/email:mail-1"
        if url.path == "/api/workspace/mailbox" {
            return json(Self.page, faults: ["legacy": ("ownerUserId","oldOwner"),
                "missing": ("recipientAddressId","missing"), "query": ("\"query\":\"\"","\"query\":\"other\""),
                "archived": ("\"archivedAt\":null","\"archivedAt\":\"now\""), "wrongKind": ("\"entityKind\":\"inbound\"","\"entityKind\":\"message\""),
                "none": ("\"hasAttachments\":true","\"hasAttachments\":false")])
        }
        if url.path == "/api/workspace/mail-identities" {
            #expect(url.query == nil && request.value(forHTTPHeaderField: "X-Inbox-Revision") == nil)
            if fault == "revoked", !requests.isEmpty { return .init(status: 401, body: Data()) }
            if fault == "changed", !requests.isEmpty { return .init(status: 200, body: Data(Self.directory.replacingOccurrences(of: "addr\"", with: "new\"").utf8)) }
            return json(Self.directory, faults: ["disabled": ("\"enabled\":1","\"enabled\":0"),
                "route": ("\"routing_state\":\"active\"","\"routing_state\":\"off\""),
                "inactive": ("\"receive_enabled\":1","\"receive_enabled\":0"),
                "foreign": ("\"owner\"","\"another\"")])
        }
        if url.path == base + "/detail", url.query == "attachmentScope=inbox-v3" {
            #expect(request.value(forHTTPHeaderField: "X-Inbox-Revision") == nil)
            if fault == "absent" { return .init(status: 200, body: Data(Self.detail.utf8)) }
            if fault == "unavailable" { return .init(status: 503, body: Data()) }
            return json(Self.optIn, faults: ["scope": ("\"active\"","\"archived\""),
                "owner": ("\"ownerUserId\":\"owner\"","\"ownerUserId\":\"other\""),
                "envelope": ("owner@","other@"), "domain": ("\"domain\"","\"wrong\""),
                "addressID": ("\"addr\"","\"other\""), "lost": ("inboxRevision","legacy"),
                "body": ("Sample body","edited"), "detailFile": ("中文.txt","new.txt"),
                "badPin": ("i3.","i2."), "detailDate": ("T00","T01")])
        }
        if url.path == base + "/detail" {
            let duplicate = Self.detail.replacingOccurrences(of: "\n", with: "").components(separatedBy: "\"attachments\":[").last!.components(separatedBy: "]").first!
            return json(Self.detail, faults: ["recipient": ("owner@","other@"), "address": ("\"addr\"","\"office\""),
                "date": ("T00","T01"), "duplicate": ("\"attachments\":[","\"attachments\":[" + duplicate + ","), "inline": ("\"inline\":false","\"inline\":true"),
                "alias": ("email%3Amail-1","mail-1"), "raw": ("attachments/attachment-1","raw"),
                "external": ("/api/","https://external.invalid/api/"), "cid": ("\"contentId\":null","\"contentId\":\"image\""),
                "noCID": ("contentId","other"), "unsafe": ("中文.txt","../bad.txt"),
                "oversize": ("\"size\":21","\"size\":262145"), "mime": ("text/plain","text/html")])
        }
        #expect(url.path == base + "/attachments/attachment-1/export/v3")
        #expect(request.value(forHTTPHeaderField: "X-Inbox-Revision") == "i3.b4b2c1686694a14e631c4f6d2f35cf5995af22e191e48c32c868070c06278909")
        #expect(request.value(forHTTPHeaderField: "Accept-Encoding") == "identity")
        if url.query == "entityKind=inbound&folder=inbox&mode=metadata" {
            requests.append("metadata")
            #expect(request.value(forHTTPHeaderField: "X-Attachment-Revision") == nil)
            #expect(request.value(forHTTPHeaderField: "X-Attachment-SHA256") == nil)
            if fault == "archive" { return .init(status: 404, body: Data()) }
            if fault == "unsupported" { return .init(status: 404, body: Data()) }
            if fault == "lateCheck" { await withCheckedContinuation { gate = $0 } }
            return json(Self.metadata, faults: ["echo": ("i3.b","i3.a"), "drift": ("c6a04","06a04"),
                "domainEcho": ("\"domain\"","\"other\""), "version": ("\"version\":3","\"version\":1"),
                "folder": ("inbox","sent"), "kind": ("inbound","message"), "id": ("mail-1","mail-2"),
                "file": ("attachment-1","attachment-2"), "hash": ("fab9","ZZZZ"), "name": ("中文","other"),
                "revision": ("v3.","v2."), "state": ("ready","other"), "type": ("text/plain","text/html"),
                "size": ("\"size\":21","\"size\":1"), "metadataCID": ("null","\"cid\"")])
        }
        requests.append("download")
        #expect(url.query == "entityKind=inbound&folder=inbox&mode=download")
        #expect(request.value(forHTTPHeaderField: "X-Attachment-Revision") == "v3.64185f0d2d9dae32e0fc4190ef24790c61a300b6853e4def06c2c18d3f1efd27")
        #expect(request.value(forHTTPHeaderField: "X-Attachment-SHA256") == "fab9d3216a99294ef82ae2521e85f4422a11d145f280b7d2d4ecc62d02240d51")
        if ["cancel","401","late","discard"].contains(fault) { await withCheckedContinuation { gate = $0 } }
        var headers = Self.headers
        if fault == "inboxPin" { headers["x-inbox-revision"] = nil }
        if fault == "digest" { headers["content-digest"] = nil }
        if fault == "pin" { headers["x-attachment-revision"] = "v2." + String(repeating: "a", count: 64) }
        return .init(status: Int(fault) ?? 200, body: Data((fault == "tamper" ? "合成 <b>text</b>✗" : "合成 <b>text</b>✓").utf8),
                     fileHeaders: headers)
    }

    private func json(_ value: String, faults: [String: (String,String)]) -> PREPasswordSession.Reply {
        if let change = faults[fault] { #expect(value.contains(change.0), "\(fault)") }
        let data = faults[fault].map { value.replacingOccurrences(of: $0.0, with: $0.1) } ?? value
        return .init(status: 200, body: Data(data.utf8))
    }

    static let page = """
    {"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","messages":[{"id":"email:mail-1","folder":"inbox",
    "source":"inbound","inboxCategory":"primary","inboxCategoryOverride":null,"fromName":"sender",
    "fromEmail":"sender@example.test","toName":"owner","toEmail":"owner@example.test","envelopeRecipient":"owner@example.test",
    "recipientAddressId":"addr","subject":"Field notes","preview":"原始邮件已写入 R2，后续可以补充正文解析与预览。","body":"",
    "sentAt":"2026-08-20T00:00:00Z","labels":["Inbound","Cloudflare"],"hasAttachments":true,"read":false,"starred":false,
    "messageId":"<notes@example.test>","inReplyTo":null,"references":null,"archivedAt":null,"searchHitFields":[],
    "entityKind":"inbound","ownerUserId":"owner","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":40,"query":"",
    "filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,"metrics":{"inboxCount":1,
    "sentCount":0,"archiveCount":0,"draftsCount":0,"trashCount":0,"unreadCount":1,"starredCount":0,"queuedCount":0,
    "delayedCount":0,"failedCount":0,"bouncedCount":0,"complainedCount":0,"staleDeliveryCount":0}}}}
    """
    static let detail = """
    {"ok":true,"data":{"detail":{"body":"Sample body","rawSize":0,"hasHtml":false,"envelopeRecipient":"owner@example.test",
    "recipientAddressId":"addr","toAddresses":[{"name":"","email":"owner@example.test"}],"ccAddresses":[],"replyTo":[],
    "date":"2026-08-20T00:00:00Z","messageId":"<notes@example.test>","inReplyTo":null,"references":null,"returnPath":null,
    "deliveredTo":null,"headers":[],"unsubscribe":null,"authenticationResults":[],"attachments":[{"id":"attachment-1",
    "filename":"中文.txt","contentType":"text/plain","size":21,"inline":false,"contentId":null,
    "downloadUrl":"/api/workspace/messages/email%3Amail-1/attachments/attachment-1"}]}}}
    """
    static let directory = """
    {"ok":true,"data":{"domains":[{"id":"domain","owner_user_id":"owner","domain_name":"example.test","enabled":1}],
    "addresses":[{"id":"addr","owner_user_id":"owner","domain_id":"domain","email":"owner@example.test","receive_enabled":1,
    "routing_state":"active","lifecycle_status":"active","deleted_at":null}]}}
    """
    static let optIn = """
    {"ok":true,"data":{"detail":{"inboxScope":{"version":3,"ownerUserId":"owner","id":"email:mail-1","entityKind":"inbound",
    "folder":"inbox","status":"active","recipientAddressId":"addr","domainId":"domain","envelopeRecipient":"owner@example.test",
    "sentAt":"2026-08-20T00:00:00Z","messageRevision":"c6a04c2dc5d92b876d4e0554e23a3a46fde937d1d4ff02a66cd5721ab2dbe4bb"},
    "body":"Sample body","rawSize":0,"hasHtml":false,"envelopeRecipient":"owner@example.test","recipientAddressId":"addr",
    "toAddresses":[{"name":"","email":"owner@example.test"}],"ccAddresses":[],"replyTo":[],"date":"2026-08-20T00:00:00Z",
    "messageId":"<notes@example.test>","inReplyTo":null,"references":null,"returnPath":null,"deliveredTo":null,"headers":[],
    "unsubscribe":null,"authenticationResults":[],"attachments":[{"id":"attachment-1",
    "inboxRevision":"i3.b4b2c1686694a14e631c4f6d2f35cf5995af22e191e48c32c868070c06278909","filename":"中文.txt",
    "contentType":"text/plain","size":21,"inline":false,"contentId":null,
    "downloadUrl":"/api/workspace/messages/email%3Amail-1/attachments/attachment-1"}]}}}
    """
    static let metadata = """
    {"ok":true,"data":{"version":3,"inboxScope":{"version":3,"ownerUserId":"owner","id":"email:mail-1","entityKind":"inbound",
    "folder":"inbox","status":"active","recipientAddressId":"addr","domainId":"domain","envelopeRecipient":"owner@example.test",
    "sentAt":"2026-08-20T00:00:00Z","messageRevision":"c6a04c2dc5d92b876d4e0554e23a3a46fde937d1d4ff02a66cd5721ab2dbe4bb"},
    "inboxRevision":"i3.b4b2c1686694a14e631c4f6d2f35cf5995af22e191e48c32c868070c06278909","ownerUserId":"owner",
    "id":"email:mail-1","entityKind":"inbound","folder":"inbox","attachmentId":"attachment-1","filename":"中文.txt",
    "contentType":"text/plain","size":21,"inline":false,"contentId":null,"disposition":"attachment","state":"ready",
    "sha256":"fab9d3216a99294ef82ae2521e85f4422a11d145f280b7d2d4ecc62d02240d51",
    "exportRevision":"v3.64185f0d2d9dae32e0fc4190ef24790c61a300b6853e4def06c2c18d3f1efd27"}}
    """
    static let headers = [
        "content-digest": "sha-256=:+rnTIWqZKU74KuJSHoX0QioR0UXygLfS1OzGLQIkDVE=:",
        "content-disposition": "attachment; filename=\"__.txt\"; filename*=UTF-8''%E4%B8%AD%E6%96%87.txt",
        "content-length": "21",
        "content-security-policy": "default-src 'none'; sandbox",
        "content-type": "application/octet-stream",
        "x-attachment-revision": "v3.64185f0d2d9dae32e0fc4190ef24790c61a300b6853e4def06c2c18d3f1efd27",
        "x-inbox-revision": "i3.b4b2c1686694a14e631c4f6d2f35cf5995af22e191e48c32c868070c06278909"
    ]
}

@MainActor private func opened(_ service: FileService) async throws -> (SelfHostedInbox, UUID) {
    let origin = try SelfHostedOrigin("https://search.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await service.exchange($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.open(messageID: "email:mail-1", in: .inbox)
    let reader = try #require(model.reader, "\(service.fault)")
    try #require(reader.body == "Sample body")
    return (model,reader.fixtureTriagePageToken)
}

@Test func compositionForwardUsesOnlyScopedFileMetadata() async throws {
    let address = try #require(IdentityCounts.catalog(Data(FileService.directory.utf8)).first { $0.kind == .address })
    let source = Composition.Source(target:.init(entityKind:"inbound",id:"email:mail-1",folder:"inbox",
        addressId:"addr",domainId:"domain"),owner:"owner",option:address,subject:"Field notes",
        date:"2026-08-20T00:00:00Z",archive:nil,messageID:"<notes@example.test>",token:UUID(),page:UUID())
    let file = Composition.File(id:"attachment-1",filename:"中文.txt",contentType:"text/plain",
        sha256:"fab9d3216a99294ef82ae2521e85f4422a11d145f280b7d2d4ecc62d02240d51",size:21)
    for fault in ["ok","absent","scope","domain","envelope","archive","disabled","echo","hash","file","type"] {
        let service = FileService(fault)
        let origin = try SelfHostedOrigin("https://search.synthetic.example")
        let session = try PREPasswordSession(origin:origin.url) { try await service.exchange($0) }
        try await session.signIn(username:"fixture",password:"synthetic-only")
        let pin = try? await session.compositionPin(source,file:file)
        #expect((pin != nil) == (fault == "ok"), "\(fault)")
        if let pin {
            #expect(pin.file == file && pin.exportRevision.hasPrefix("v3.") && pin.inboxRevision?.hasPrefix("i3.") == true)
            #expect(await service.requests == ["metadata"])
        }
        #expect(await !service.requests.contains("download"))
    }
}

private let mail = "email:mail-1"

@Test @MainActor func inboundFileRequiresTwoExplicitStepsAndOneShotConfirmation() async throws {
    let service = FileService("ok")
    let (model, token) = try await opened(service)
    #expect(await service.requests.isEmpty)
    #expect(model.canCheckInboundFile(0, rowID: mail, pageToken: token))
    #expect(!model.canCheckInboundFile(0, rowID: "mail-1", pageToken: token))
    #expect(!model.canCheckInboundFile(1, rowID: mail, pageToken: token))
    let first = try #require(await model.checkInboundFile(0, rowID: mail, pageToken: token))
    #expect(first.byteCount == 21 && first.sha256 == "fab9d3216a99294ef82ae2521e85f4422a11d145f280b7d2d4ecc62d02240d51")
    #expect(await service.requests == ["metadata"])
    let second = try #require(await model.checkInboundFile(0, rowID: mail, pageToken: token))
    #expect(await model.readInboundFile(first, index: 0, pageToken: token) == nil)
    #expect(await model.readInboundFile(second, index: 0, pageToken: token) == "合成 <b>text</b>✓")
    #expect(await model.readInboundFile(second, index: 0, pageToken: token) == nil)
    #expect(await service.requests == ["metadata","metadata","download"])
    #expect(model.reader?.page?.messages.first?.read == false)
}

@Test @MainActor func inboundFileRejectsUnboundChoicesBeforeChecking() async throws {
    for fault in ["legacy","missing","query","archived","wrongKind","none","recipient","address","date","duplicate",
                  "inline","alias","raw","external","cid","noCID","unsafe","oversize","mime","disabled","inactive","foreign","route",
                  "absent","unavailable","scope","owner","envelope","domain","addressID","lost","body","detailFile",
                  "badPin","detailDate"] {
        let service = FileService(fault)
        let (model, token) = try await opened(service)
        #expect(await model.checkInboundFile(0, rowID: mail, pageToken: token) == nil, "\(fault)")
        #expect(await service.requests.isEmpty)
    }
}

@Test @MainActor func inboundFileRejectsMetadataDriftWithoutFallback() async throws {
    for fault in ["echo","drift","domainEcho","archive","unsupported","version","folder","kind","id","file","hash","name","revision",
                  "state","type","size","metadataCID"] {
        let service = FileService(fault)
        let (model, token) = try await opened(service)
        #expect(await model.checkInboundFile(0, rowID: mail, pageToken: token) == nil, "\(fault)")
        #expect(await service.requests == ["metadata"])
    }
}

@Test @MainActor func inboundFileNeverExposesConflictedOrUnverifiedBytes() async throws {
    for fault in ["404","409","503","inboxPin","206","digest","pin","tamper"] {
        let service = FileService(fault)
        let (model, token) = try await opened(service)
        let choice = try #require(await model.checkInboundFile(0, rowID: mail, pageToken: token))
        #expect(await model.readInboundFile(choice, index: 0, pageToken: token) == nil)
        #expect(await model.readInboundFile(choice, index: 0, pageToken: token) == nil)
        #expect(await service.requests == ["metadata","download"])
    }
}

@Test @MainActor func inboundFileDeadlineAndLostVisibilityStopBeforeExport() async throws {
    let service = FileService("ok")
    let (model, token) = try await opened(service)
    let file = try #require(model.reader?.inboundFiles[0])
    let origin = try SelfHostedOrigin("https://search.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await service.exchange($0) }
    let other = SelfHostedInbox(origin: origin, session: session)
    await other.signIn(username: "fixture", password: "synthetic-only")
    await #expect(throws: PREPasswordSession.Failure.denied) {
        try await session.reviewInboundFile(file, deadline: .now)
    }
    var calls = 0
    let result = await model.checkInboundFile(0, rowID: mail, pageToken: token) {
        calls += 1
        return calls < 3
    }
    #expect(result == nil && calls == 3)
    #expect(await service.requests.isEmpty)
}

@Test @MainActor func inboundFileRechecksIdentityBeforeRequestingBytes() async throws {
    for fault in ["changed","revoked"] {
        let service = FileService(fault)
        let (model, token) = try await opened(service)
        let choice = try #require(await model.checkInboundFile(0, rowID: mail, pageToken: token))
        #expect(await model.readInboundFile(choice, index: 0, pageToken: token) == nil)
        #expect((model.reader == nil) == (fault == "revoked"))
        #expect(await service.requests == ["metadata"])
    }
}

@Test @MainActor func inboundFileRejectsReopenedAndForeignSelections() async throws {
    let service = FileService("ok")
    let (model, token) = try await opened(service)
    let choice = try #require(await model.checkInboundFile(0, rowID: mail, pageToken: token))
    let (other, otherToken) = try await opened(FileService("ok"))
    #expect(await other.readInboundFile(choice, index: 0, pageToken: otherToken) == nil)
    await model.open(messageID: mail, in: .inbox)
    let current = try #require(model.reader?.fixtureTriagePageToken)
    #expect(await model.readInboundFile(choice, index: 0, pageToken: current) == nil)
    #expect(await model.checkInboundFile(0, rowID: mail, pageToken: token) == nil)
    #expect(await service.requests == ["metadata"])
}

@Test @MainActor func inboundFileDropsLateResponsesAndRetiresUnauthorized() async throws {
    for fault in ["lateCheck","cancel","late","discard","401"] {
        let service = FileService(fault)
        let (model, token) = try await opened(service)
        let task = Task { () -> String? in
            guard let choice = await model.checkInboundFile(0, rowID: mail, pageToken: token) else { return nil }
            return await model.readInboundFile(choice, index: 0, pageToken: token)
        }
        for _ in 0..<3000 {
            if await service.waiting { break }
            await Task.yield()
        }
        try #require(await service.waiting)
        if fault.hasPrefix("late") { await model.search("changed", in: .inbox) }
        else if fault == "discard" { model.discardInboundFile() }
        else { task.cancel() }
        await service.release()
        #expect(await task.value == nil)
        #expect((model.reader == nil) == (fault == "401"))
        #expect(await service.requests.count == (fault == "lateCheck" ? 1 : 2))
    }
}
#endif
