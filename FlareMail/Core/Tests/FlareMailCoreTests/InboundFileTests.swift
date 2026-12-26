#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

// Synthetic v2 pins, headers and bytes from Web #70 with a text/plain fixture.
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
            return json(Self.page, faults: ["legacy": ("ownerUserId","oldOwner"), "owner": ("\"owner\"","\"other\""),
                "missing": ("recipientAddressId","missing"), "query": ("\"query\":\"\"","\"query\":\"other\""),
                "archived": ("\"archivedAt\":null","\"archivedAt\":\"now\""), "wrongKind": ("\"entityKind\":\"inbound\"","\"entityKind\":\"message\""),
                "none": ("\"hasAttachments\":true","\"hasAttachments\":false")])
        }
        if url.path == base + "/detail" {
            let duplicate = Self.detail.components(separatedBy: "\"attachments\":[").last!.components(separatedBy: "]").first!
            return json(Self.detail, faults: ["recipient": ("owner@","other@"), "address": ("desk","office"),
                "date": ("T00","T01"), "duplicate": ("[","[" + duplicate + ","), "inline": ("false","true"),
                "alias": ("email%3Amail-1","mail-1"), "raw": ("attachments/attachment-1","raw"),
                "external": ("/api/","https://external.invalid/api/"), "cid": ("null","\"image\""),
                "noCID": ("contentId","other"), "unsafe": ("中文.txt","../bad.txt"),
                "oversize": ("\"size\":11","\"size\":262145"), "mime": ("text/plain","text/html")])
        }
        #expect(url.path == base + "/attachments/attachment-1/export")
        #expect(request.value(forHTTPHeaderField: "Accept-Encoding") == "identity")
        if url.query == "entityKind=inbound&folder=inbox&mode=metadata" {
            requests.append("metadata")
            #expect(request.value(forHTTPHeaderField: "X-Attachment-Revision") == nil)
            #expect(request.value(forHTTPHeaderField: "X-Attachment-SHA256") == nil)
            if fault == "unsupported" { return .init(status: 404, body: Data()) }
            if fault == "lateCheck" { await withCheckedContinuation { gate = $0 } }
            return json(Self.metadata, faults: ["version": ("\"version\":2","\"version\":1"),
                "folder": ("inbox","sent"), "kind": ("inbound","message"), "id": ("mail-1","mail-2"),
                "file": ("attachment-1","attachment-2"), "hash": ("d67e","ZZZZ"), "name": ("中文","other"),
                "revision": ("v2.","v1."), "state": ("ready","other"), "type": ("text/plain","text/html"),
                "size": ("\"size\":11","\"size\":1"), "metadataCID": ("null","\"cid\"")])
        }
        requests.append("download")
        #expect(url.query == "entityKind=inbound&folder=inbox&mode=download")
        #expect(request.value(forHTTPHeaderField: "X-Attachment-Revision") == "v2.45d9693bf12f2801bc950dcf4996319c51d908abcd0397552913b56bc5c676a3")
        #expect(request.value(forHTTPHeaderField: "X-Attachment-SHA256") == "d67e08ade6e823c063affb00fea95adabffa75cf1a660d8fcea3223d68e8e44d")
        if ["cancel","401","late","discard"].contains(fault) { await withCheckedContinuation { gate = $0 } }
        var headers = Self.headers
        if fault == "digest" { headers["content-digest"] = nil }
        if fault == "pin" { headers["x-attachment-revision"] = "v2." + String(repeating: "a", count: 64) }
        return .init(status: Int(fault) ?? 200, body: Data((fault == "tamper" ? "first bytex" : "first bytes").utf8),
                     fileHeaders: headers)
    }

    private func json(_ value: String, faults: [String: (String,String)]) -> PREPasswordSession.Reply {
        if let change = faults[fault] { #expect(value.contains(change.0), "\(fault)") }
        let data = faults[fault].map { value.replacingOccurrences(of: $0.0, with: $0.1) } ?? value
        return .init(status: 200, body: Data(data.utf8))
    }

    static let page = """
    {"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","query":"","filter":"all",
    "identityFilter":null,"category":"all","deliveryStatus":null,"labelId":null,"limit":40,"nextCursor":null,"hasMore":false,
    "messages":[{"id":"email:mail-1","entityKind":"inbound","ownerUserId":"owner","source":"inbound","folder":"inbox",
    "fromName":"Sender","fromEmail":"sender@example.test","toEmail":"owner@example.test","subject":"Field notes",
    "envelopeRecipient":"owner@example.test","recipientAddressId":"desk","sentAt":"2026-08-20T00:00:00Z",
    "read":false,"starred":false,"hasAttachments":true,"archivedAt":null,"preview":"Inbox preview","body":""}]}}}
    """
    static let detail = """
    {"ok":true,"data":{"detail":{"body":"Field report","envelopeRecipient":"owner@example.test",
    "date":"2026-08-20T00:00:00Z","recipientAddressId":"desk","attachments":[{"id":"attachment-1","filename":"中文.txt",
    "inline":false,"contentType":"text/plain","size":11,"contentId":null,
    "downloadUrl":"/api/workspace/messages/email%3Amail-1/attachments/attachment-1"}]}}}
    """
    static let metadata = """
    {"ok":true,"data":{"version":2,"ownerUserId":"owner","id":"email:mail-1","entityKind":"inbound","folder":"inbox",
    "attachmentId":"attachment-1","filename":"中文.txt","contentType":"text/plain","size":11,"inline":false,"contentId":null,"disposition":"attachment","state":"ready",
    "sha256":"d67e08ade6e823c063affb00fea95adabffa75cf1a660d8fcea3223d68e8e44d",
    "exportRevision":"v2.45d9693bf12f2801bc950dcf4996319c51d908abcd0397552913b56bc5c676a3"}}
    """
    static let headers = [
    "content-type": "application/octet-stream",
    "content-length": "11",
    "x-attachment-revision": "v2.45d9693bf12f2801bc950dcf4996319c51d908abcd0397552913b56bc5c676a3",
    "content-disposition": "attachment; filename=\"__.txt\"; filename*=UTF-8''%E4%B8%AD%E6%96%87.txt",
    "content-digest": "sha-256=:1n4IreboI8Bjr/sA/qla2r/6dc8aZg2PzqMiPWjo5E0=:"
    ]
}

@MainActor private func opened(_ service: FileService) async throws -> (SelfHostedInbox, UUID) {
    let origin = try SelfHostedOrigin("https://search.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await service.exchange($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.open(messageID: "email:mail-1", in: .inbox)
    let reader = try #require(model.reader, "\(service.fault)")
    try #require(reader.body == "Field report")
    return (model,reader.fixtureTriagePageToken)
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
    #expect(first.byteCount == 11 && first.sha256 == "d67e08ade6e823c063affb00fea95adabffa75cf1a660d8fcea3223d68e8e44d")
    #expect(await service.requests == ["metadata"])
    let second = try #require(await model.checkInboundFile(0, rowID: mail, pageToken: token))
    #expect(await model.readInboundFile(first, index: 0, pageToken: token) == nil)
    #expect(await model.readInboundFile(second, index: 0, pageToken: token) == "first bytes")
    #expect(await model.readInboundFile(second, index: 0, pageToken: token) == nil)
    #expect(await service.requests == ["metadata","metadata","download"])
    #expect(model.reader?.page?.messages.first?.read == false)
}

@Test @MainActor func inboundFileRejectsUnboundChoicesBeforeChecking() async throws {
    for fault in ["legacy","missing","query","archived","wrongKind","none","recipient","address","date","duplicate",
                  "inline","alias","raw","external","cid","noCID","unsafe","oversize","mime"] {
        let service = FileService(fault)
        let (model, token) = try await opened(service)
        #expect(await model.checkInboundFile(0, rowID: mail, pageToken: token) == nil, "\(fault)")
        #expect(await service.requests.isEmpty)
    }
}

@Test @MainActor func inboundFileRejectsMetadataDriftWithoutFallback() async throws {
    for fault in ["owner","unsupported","version","folder","kind","id","file","hash","name","revision",
                  "state","type","size","metadataCID"] {
        let service = FileService(fault)
        let (model, token) = try await opened(service)
        #expect(await model.checkInboundFile(0, rowID: mail, pageToken: token) == nil, "\(fault)")
        #expect(await service.requests == ["metadata"])
    }
}

@Test @MainActor func inboundFileNeverExposesConflictedOrUnverifiedBytes() async throws {
    for fault in ["409","206","digest","pin","tamper"] {
        let service = FileService(fault)
        let (model, token) = try await opened(service)
        let choice = try #require(await model.checkInboundFile(0, rowID: mail, pageToken: token))
        #expect(await model.readInboundFile(choice, index: 0, pageToken: token) == nil)
        #expect(await model.readInboundFile(choice, index: 0, pageToken: token) == nil)
        #expect(await service.requests == ["metadata","download"])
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
