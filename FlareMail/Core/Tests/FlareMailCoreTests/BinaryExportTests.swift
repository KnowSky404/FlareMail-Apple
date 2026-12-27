#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import CryptoKit
import Testing
@testable import FlareMailCore

private let png = Data([137,80,78,71,13,10,26,10])
private let scope = String(repeating:"f",count:64)
private let revision = "v4."+String(repeating:"a",count:64)

private func source(_ name: String = "合成.png", type: String = "image/png", size: Int = 8,
                    sent: Bool = false, digest: String? = nil, id: String? = nil) -> ExportSource {
    ExportSource(observation:UUID(),inbound:!sent,owner:"owner",id:id ?? (sent ? "mail-1" : "email:mail-1"),
                 address:"addr",email:"owner@example.test",sentAt:"2026-08-20T00:00:00Z",
                 fileID:"attachment-1",filename:name,mime:type,size:size,digest:digest)
}

private func metadata(_ file: ExportSource, _ bytes: Data, extra: [String:Any] = [:]) throws -> Data {
    var fields: [String:Any] = [
        "version":4,"ownerUserId":"owner","entityKind":file.kind,"folder":file.folder,
        "id":file.id,"addressId":"addr","domainId":"domain","status":"active","addressEmail":"owner@example.test",
        "sentAt":file.sentAt,"scopeRevision":scope,"attachmentId":"attachment-1",
        "filename":file.filename,"contentType":file.mime,"size":file.size,"sha256":CreateProof.sum(bytes),
        "inline":false,"contentId":NSNull(),"disposition":"attachment","state":"ready","exportRevision":revision]
    for (key,value) in extra { fields[key] = value }
    return try JSONSerialization.data(withJSONObject:["ok":true,"data":fields,"requestId":"test"])
}

private func headers(_ file: ExportSource, _ bytes: Data) -> [String:String] {
    ["content-type":"application/octet-stream","content-length":String(bytes.count),
     "content-digest":"sha-256=:\(Data(SHA256.hash(data:bytes)).base64EncodedString()):",
     "x-attachment-revision":revision,"cache-control":"private, no-store",
     "x-content-type-options":"nosniff","content-security-policy":"default-src 'none'; sandbox",
     "content-disposition":ExportSource.disposition(file.filename,file.mime) ?? ""]
}

@Test func binaryExportTypesAndNameBounds() throws {
    for (name,mime,bytes) in [
        ("Notes 2.PDF","application/pdf",Data("%PDF-".utf8)),("合成.png","image/png",png),
        ("image (1).jpg","image/jpeg",Data([255,216,255])),("1.jpeg","image/jpeg",Data([255,216,255])),
        ("a.gif","image/gif",Data("GIF89a".utf8)),("b.gif","image/gif",Data("GIF87a".utf8)),
        ("圖.webp","image/webp",Data("RIFF0000WEBP".utf8)),("empty.pdf","application/pdf",Data())] {
        for sent in [false,true] {
            let item = source(name,type:mime,size:bytes.count,sent:sent,digest:sent ? CreateProof.sum(bytes) : nil)
            let pin = try ExportPin(item,domain:"domain",metadata:metadata(item,bytes))
            try pin.verify(bytes,headers(item,bytes))
        }
        let item = source(name,type:mime,size:1)
        let bad = Data([0])
        let pin = try ExportPin(item,domain:"domain",metadata:metadata(item,bad))
        #expect(throws:(any Error).self) { try pin.verify(bad,headers(item,bad)) }
    }
    for name in ["","a..png","x.txt.png","../x.png",".png","x .png","a/b.png","a\\b.png","a:b.png",
                 "aux.png","PRN.png","NUL.png","con.png","com7.png","LpT0.png","x\u{202e}.png",
                 "e\u{301}.png","_x.png","x%.png","🖼.png"," x.png","x.html","x.svg","x.jpg","x.eml",
                 String(repeating:"a",count:252)+".png",String(repeating:"中",count:50)+".png"] {
        #expect(!source(name).eligible)
    }
    for type in ["IMAGE/PNG","image/png; charset=UTF-8","text/html","application/octet-stream"] {
        #expect(!source(type:type).eligible)
    }
    let mb = 1024*1024
    #expect(source(size:15*mb).eligible && !source(size:15*mb+1).eligible)
    #expect(source(size:8*mb,sent:true,digest:scope).eligible)
    #expect(!source(size:8*mb+1,sent:true,digest:scope).eligible)
    #expect(!source(sent:true).eligible)
    for id in ["email:","email:email:mail","email:EMAIL:id","mail","email:../x"] {
        #expect(!source(id:id).eligible)
    }
    #expect(!source(sent:true,digest:scope,id:"EMAIL:mail").eligible)
}

@Test func binaryExportStrictPinsHeadersAndStream() async throws {
    let item = source()
    let wire = try metadata(item,png)
    let pin = try ExportPin(item,domain:"domain",metadata:wire)
    let wrong: [String:Any] = ["version":3,"ownerUserId":"else","entityKind":"message","folder":"sent","id":"mail-1",
        "addressId":"changed","domainId":"else","addressEmail":"owner+alias@example.test","sentAt":"other",
        "scopeRevision":"legacy","attachmentId":"other","filename":"合成.PNG","contentType":"image/gif","size":true,
        "inline":0,"contentId":"cid","disposition":"inline","state":"deleted","status":"archived",
        "sha256":"?","exportRevision":"v3."+scope,"downloadUrl":"invalid"]
    for (key,value) in wrong {
        let bad = try metadata(item,png,extra:[key:value])
        #expect(throws:(any Error).self) { try ExportPin(item,domain:"domain",metadata:bad) }
    }
    let duplicate = Data("{\"ok\":true,".utf8)+wire.dropFirst()
    #expect(throws:(any Error).self) { try ExportPin(item,domain:"domain",metadata:duplicate) }
    #expect(throws:(any Error).self) { try ExportPin(item,domain:"domain",metadata:Data(count:16385)) }
    let sent = source(sent:true,digest:scope)
    #expect(throws:(any Error).self) { try ExportPin(sent,domain:"domain",metadata:metadata(sent,png)) }
    let expected = headers(item,png)
    for key in Array(expected.keys)+["content-range","content-encoding"] {
        var bad = expected
        bad[key] = "wrong"
        let copy = bad
        #expect(throws:(any Error).self) { try pin.verify(png,copy) }
    }
    let changed = Data(repeating:0,count:8)
    #expect(throws:(any Error).self) { try pin.verify(changed,headers(item,changed)) }
    func stream(_ size: Int) -> AsyncStream<UInt8> {
        AsyncStream { continuation in
            for _ in 0..<size { continuation.yield(1) }
            continuation.finish()
        }
    }
    #expect(try await ExportPin.read(stream(8),limit:8,exact:true).count == 8)
    for count in [7,9] {
        await #expect(throws:(any Error).self) { try await ExportPin.read(stream(count),limit:8,exact:true) }
    }
    await #expect(throws:(any Error).self) {
        try await ExportPin.read(stream(0),limit:15*1024*1024+1,exact:false)
    }
}

@Test func binaryExportLeaseIsolationAndCleanup() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appending(path:UUID().uuidString)
    try manager.createDirectory(at:root,withIntermediateDirectories:false)
    defer { try? manager.removeItem(at:root) }
    let item = source()
    let pin = try ExportPin(item,domain:"domain",metadata:metadata(item,png))
    #expect(throws:(any Error).self) { try ExportLease(pin,bytes:Data(),temporary:root) }
    #expect(try manager.contentsOfDirectory(atPath:root.path).isEmpty)
    let one = try ExportLease(pin,bytes:png,temporary:root)
    let two = try ExportLease(pin,bytes:png,temporary:root)
    #expect(one.url != two.url)
    let folder = one.url.deletingLastPathComponent()
    let parent = folder.deletingLastPathComponent()
    #expect(try parent.resourceValues(forKeys:[.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    #expect(try manager.attributesOfItem(atPath:folder.path)[.posixPermissions] as? Int == 0o700)
    #expect(try manager.attributesOfItem(atPath:one.url.path)[.posixPermissions] as? Int == 0o600)
    let unrelated = parent.appending(path:"unrelated")
    try png.write(to:unrelated)
    let link = parent.appending(path:UUID().uuidString)
    try manager.createSymbolicLink(at:link,withDestinationURL:folder)
    let orphan = parent.appending(path:UUID().uuidString)
    try manager.createDirectory(at:orphan,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    let stale = orphan.appending(path:"orphan.png")
    try png.write(to:stale)
    try manager.setAttributes([.posixPermissions:0o600],ofItemAtPath:stale.path)
    ExportLease.cleanInterrupted(in:root)
    #expect(!manager.fileExists(atPath:stale.path))
    #expect(try Data(contentsOf:one.url) == png)
    #expect(try Data(contentsOf:unrelated) == png)
    one.discard()
    one.discard()
    #expect(!manager.fileExists(atPath:folder.path))
    #expect(try Data(contentsOf:two.url) == png)
    two.discard()
    #expect(!manager.fileExists(atPath:two.url.path))
}

private actor BinaryService {
    let base: FileService
    var scenario: String
    var checks = 0
    var downloads = 0
    var suspended: CheckedContinuation<Void,Never>?
    init(_ name: String) {
        scenario = name
        base = FileService(name)
    }
    func resume() { suspended?.resume(); suspended = nil }

    func exchange(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        if url.path != "/api/workspace/session" {
            #expect(request.httpMethod == "GET" && request.httpBody == nil)
        }
        if url.path.hasSuffix("/mail-identities") {
            let reply = try await base.exchange(request)
            let richer = String(decoding:reply.body,as:UTF8.self)
                .replacingOccurrences(of:"\"receive_enabled\":",with:"\"send_enabled\":1,\"receive_enabled\":")
            return .init(status:reply.status,body:Data(richer.utf8))
        }
        if url.path.hasSuffix("/detail") {
            #expect(url.query == nil)
            let reply = try await base.exchange(request)
            let content = String(decoding:reply.body,as:UTF8.self)
                .replacingOccurrences(of:"中文.txt",with:"合成.png")
                .replacingOccurrences(of:"text/plain",with:"image/png")
                .replacingOccurrences(of:"\"size\":21",with:"\"size\":8")
            let wire = scenario == "ambiguous" ? content.replacingOccurrences(of:"\"inline\":false",
                with:"\"inline\":false,\"inline\":false") : content
            return .init(status:reply.status,body:Data(wire.utf8))
        }
        guard url.path.hasSuffix("/export/v4") else { return try await base.exchange(request) }
        let pin = request.value(forHTTPHeaderField:"X-Attachment-Revision")
        let sum = request.value(forHTTPHeaderField:"X-Attachment-SHA256")
        let mode = pin == nil ? "metadata" : "download"
        let path = "https://search.synthetic.example/api/workspace/messages/email%3Amail-1/attachments/attachment-1/export/v4"
        #expect(url.absoluteString == path+"?entityKind=inbound&folder=inbox&ownerUserId=owner&addressId=addr&domainId=domain&mode="+mode)
        #expect(request.value(forHTTPHeaderField:"Cache-Control") == "no-store")
        #expect(request.value(forHTTPHeaderField:"Accept-Encoding") == "identity")
        for header in ["Range","If-Range","If-Match","X-Inbox-Revision","X-Search-Proof","X-Composition-Operation-Id"] {
            #expect(request.value(forHTTPHeaderField:header) == nil)
        }
        if let pin {
            downloads += 1
            #expect(pin == revision && sum == CreateProof.sum(png))
            if scenario == "late" || scenario == "cancel" {
                await withCheckedContinuation { suspended = $0 }
            }
            let body = scenario == "tamper" ? Data(count:8) : png
            return .init(status:scenario == "401" ? 401 : 200,body:body,fileHeaders:headers(source(),png))
        }
        checks += 1
        #expect(sum == nil)
        var changed = [String:String]()
        if scenario == "changed" && checks == 2 { changed["exportRevision"] = "v4."+scope }
        if scenario == "foreign" { changed["ownerUserId"] = "else" }
        return try .init(status:scenario == "legacy-v4" ? 503 : 200,body:metadata(source(),png,extra:changed))
    }
}

@Test @MainActor func binaryExportConsentAndLifecycle() async throws {
    for mode in ["ok","legacy","archived","cid","noCID","alias","external","ambiguous","disabled","foreign","legacy-v4",
                 "reopen","changed","tamper","cancel","late","401","revoke","logout"] {
        let service = BinaryService(mode)
        let origin = try SelfHostedOrigin("https://search.synthetic.example")
        let session = try PREPasswordSession(origin:origin.url) { try await service.exchange($0) }
        let model = SelfHostedInbox(origin:origin,session:session)
        await model.signIn(username:"fixture",password:"synthetic-only")
        let id = "email:mail-1"
        await model.open(messageID:id,in:.inbox)
        let reader = try #require(model.reader)
        let page = reader.fixtureTriagePageToken
        #expect(!model.mailboxEditsEnabled)
        #expect(!model.canCheckInboundFile(0,rowID:id,pageToken:page))
        let file = model.inboxExport(0,rowID:id,pageToken:page)
        if ["legacy","archived","cid","noCID","alias","external","ambiguous"].contains(mode) {
            #expect(file == nil)
            #expect(await service.checks == 0)
            continue
        }
        let selected = try #require(file)
        let window = try #require(model.beginExport(selected,page:page))
        #expect(model.beginExport(selected,page:page) == nil)
        #expect(await service.checks == 0)
        await model.checkExport(window)
        await model.checkExport(window)
        #expect(await service.downloads == 0)
        #expect(window.pickerSource == nil && window.bytes == nil)
        if ["disabled","foreign","legacy-v4"].contains(mode) {
            #expect(window.phase == .unavailable)
            await model.confirmDownload(window)
            #expect(await service.downloads == 0)
            continue
        }
        try #require(window.phase == .review, "Scenario \(mode)")
        #expect(await service.checks == 1)
        if mode == "reopen" {
            await model.open(messageID:id,in:.inbox)
            await model.confirmDownload(window)
            #expect(window.phase == .closed && window.pin == nil)
            #expect(model.beginExport(selected,page:page) == nil)
            #expect(await service.downloads == 0)
            continue
        }
        let task = Task { await model.confirmDownload(window) }
        if mode == "cancel" || mode == "late" {
            for _ in 0..<500 {
                if await service.suspended != nil { break }
                try await Task.sleep(for:.milliseconds(4))
            }
            try #require(await service.suspended != nil)
            if mode == "cancel" { task.cancel() }
            else {
                model.endExport(window)
                let next = try #require(model.beginExport(selected,page:page))
                model.endExport(window)
                #expect(model.binaryExport === next)
            }
            await service.resume()
        }
        await task.value
        await model.confirmDownload(window)
        #expect(await service.downloads == 1)
        #expect(window.pickerSource == nil)
        if ["cancel","late","401","tamper"].contains(mode) {
            #expect(window.phase == .closed || window.phase == .unavailable)
            #expect(window.pin == nil && window.bytes == nil)
            if mode == "401" { #expect(model.reader == nil) }
            continue
        }
        try #require(window.phase == .verified)
        await model.prepareFilesCopy(window)
        #expect(await service.checks == 2)
        #expect(await service.downloads == 1)
        if mode == "changed" {
            #expect(window.phase == .unavailable && window.pickerSource == nil && window.bytes == nil)
            continue
        }
        let url = try #require(window.pickerSource)
        #expect(try Data(contentsOf:url) == png)
        if mode == "revoke" {
            model.setMailboxEditsEnabled(true)
            model.setMailboxEditsEnabled(false)
        } else if mode == "logout" { await model.signOut() }
        else { model.endExport(window) }
        #expect(!FileManager.default.fileExists(atPath:url.path))
        #expect(window.phase == .closed && window.bytes == nil && window.pickerSource == nil)
    }
}
#endif
