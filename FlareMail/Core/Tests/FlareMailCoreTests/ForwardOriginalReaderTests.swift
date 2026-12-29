#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private let sourceOrigin = try! SelfHostedOrigin("https://forward-files.synthetic.example")
private let revision = String(repeating:"a",count:64)
private let selectedDigest = String(repeating:"b",count:64)
private let imageDigest = String(repeating:"c",count:64)
private let sentAt = "2026-08-20T00:00:00Z"
private let subject = "Source message"
private let messageID = "<source@example.test>"
private let recipient = "owner@example.test"
private let directoryBytes = Data(#"{"ok":true,"data":{"domains":[{"id":"domain","domain_name":"example.test","owner_user_id":"owner","enabled":1}],"addresses":[{"id":"addr","domain_id":"domain","owner_user_id":"owner","email":"owner@example.test","receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":null}]}}"#.utf8)

private func wire(_ value: [String:Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys,.withoutEscapingSlashes])
}
private func envelope(_ data: [String:Any]) throws -> Data {
    try wire(["ok":true,"requestId":"synthetic","data":data])
}

private struct OriginalReaderFixture {
    let row: IdentityMail.Row
    let source: Composition.Source
    let previous: Composition.Selection
    let selectionReply: Data

    init(sent: Bool = false, archive: Bool = false, includeTextPin: Bool = true) throws {
        let id = sent ? "sent-1" : "email:mail-1"
        let folder = sent ? "sent" : "inbox"
        var item: [String:Any] = [
            "id":id,"folder":folder,"source":sent ? "workspace" : "inbound","entityKind":sent ? "message" : "inbound",
            "ownerUserId":"owner","subject":subject,"body":"","sentAt":sentAt,"read":false,"starred":false,
            "fromEmail":sent ? recipient : "sender@example.test","toEmail":sent ? "reader@example.test" : recipient,
            "messageId":messageID,"archivedAt":archive ? sentAt as Any : NSNull(),"hasAttachments":true,"userLabels":[],
            "deliveryStatus":NSNull()
        ]
        if sent { item["senderAddressId"] = "addr" }
        else { item["recipientAddressId"] = "addr"; item["envelopeRecipient"] = recipient; item["inboxCategory"] = "primary" }
        let pageData: [String:Any] = [
            "folder":folder,"section":folder,"messages":[item],"hasMore":false,"nextCursor":NSNull(),"limit":20,
            "query":"","filter":"all","category":"all","identityFilter":["kind":"address","id":"addr"],
            "deliveryStatus":NSNull(),"labelId":NSNull()
        ]
        var counts = IdentityCounts()
        counts.options = try IdentityCounts.catalog(directoryBytes)
        let option = try #require(counts.options.first(where: { $0.kind == .address }))
        var page = IdentityMail(scope:sent ? .sent : archive ? .archive : .inbox,category:.all)
        var actual = pageData
        if archive { actual["section"] = "archive"; actual["folder"] = "archive" }
        try page.receive(envelope(["page":actual]),option:option,directory:counts)
        row = try #require(page.rows.first)
        source = try #require(row.compositionSource)
        let files: [[String:Any]] = includeTextPin ? [
            ["id":"text-1","filename":"notes.txt","contentType":"text/plain","size":20,"sha256":selectedDigest]
        ] : []
        selectionReply = try envelope([
            "version":1,"ownerUserId":"owner","target":source.target.fields,"revision":revision,
            "archivedAt":source.archive as Any? ?? NSNull(),"subject":source.subject,
            "from":["name":"Owner","email":recipient,"addressId":"addr","domainId":"domain","canSend":true,"canReceive":true],
            "attachments":files
        ])
        previous = try Composition.Selection.parse(selectionReply,source:source,
            directory:VerifiedCollection.Directory(directoryBytes),strictReply:true)
    }

    func reader(row overrideRow: IdentityMail.Row? = nil,source overrideSource: Composition.Source? = nil,
                selection: Data? = nil,directory: Data = directoryBytes) throws -> ForwardOriginalReader {
        try .init(row:overrideRow ?? row,source:overrideSource ?? source,preserved:previous,
                  selectionReply:selection ?? selectionReply,directoryReply:directory)
    }
}

private func inboxFile(_ id:String,_ name:String,_ type:String,_ size:Int,inline:Bool = false,
                       pin: Bool = false) -> [String:Any] {
    ["id":id,"filename":name,"contentType":type,"size":size,"inline":inline,
     "contentId":inline ? "inline-cid" as Any : NSNull(),
     "inboxRevision":pin ? "i3."+revision as Any : NSNull(),
     "downloadUrl":"/api/workspace/messages/email%3Amail-1/attachments/\(id)"]
}

private func inboxReaderWire(scopeOverrides: [String:Any] = [:],detailOverrides: [String:Any] = [:],
                             files alternative: [[String:Any]]? = nil) throws -> Data {
    var scope: [String:Any] = [
        "version":3,"ownerUserId":"owner","id":"email:mail-1","entityKind":"inbound","folder":"inbox","status":"active",
        "recipientAddressId":"addr","domainId":"domain","envelopeRecipient":recipient,"sentAt":sentAt,
        "messageRevision":imageDigest
    ]
    for (key,value) in scopeOverrides { scope[key] = value }
    let files = alternative ?? [
        inboxFile("text-1","notes.txt","text/plain",20,pin:true),
        inboxFile("image-1","diagram.png","image/png",128),
        inboxFile("unready-text","not-ready.txt","text/plain",12),
        inboxFile("inline-1","inline.jpg","image/jpeg",64,inline:true),
        inboxFile("html-1","page.html","text/html",64),
        inboxFile("large-1","large.pdf","application/pdf",8*1024*1024+1)
    ]
    var detail: [String:Any] = ["body":"Synthetic text not part of the result","date":sentAt,"messageId":messageID,
        "envelopeRecipient":recipient,"recipientAddressId":"addr","inboxScope":scope,"attachments":files]
    for (key,value) in detailOverrides { detail[key] = value }
    return try envelope(["detail":detail])
}

private func sentFile(_ id:String,_ name:String,_ type:String,_ size:Int,_ digest:String,inline:Bool = false) -> [String:Any] {
    ["id":id,"filename":name,"contentType":type,"size":size,"sha256":digest,"inline":inline,
     "disposition":inline ? "inline" : "attachment","state":"ready","contentId":inline ? "cid" as Any : NSNull(),
     "downloadUrl":"/api/workspace/messages/sent-1/attachments/\(id)"]
}
private func sentReaderWire(overrides: [String:Any] = [:],files alternative: [[String:Any]]? = nil) throws -> Data {
    var data: [String:Any] = ["id":"sent-1","ownerUserId":"owner","folder":"sent","entityKind":"message",
        "body":"Synthetic body","bodyState":"text","attachments":alternative ?? [
            sentFile("text-1","notes.txt","text/plain",20,selectedDigest),
            sentFile("image-1","diagram.png","image/png",128,imageDigest),
            sentFile("inline-1","inline.jpg","image/jpeg",64,imageDigest,inline:true),
            sentFile("html-1","page.html","text/html",64,imageDigest)
        ]]
    for (key,value) in overrides { data[key] = value }
    return try envelope(data)
}

private func malformed(_ data:Data) -> [Data] {
    let raw = String(decoding:data,as:UTF8.self)
    return [
        Data([0xef,0xbb,0xbf])+data,
        Data(("{\"ok\":true,"+raw.dropFirst()).utf8),
        Data((String(raw.dropLast())+",}").utf8),
        Data(raw.replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\uFEFFowner""#).utf8),
        Data(raw.replacingOccurrences(of:#""ownerUserId":"owner""#,with:"\"ownerUserId\":\"\u{FEFF}owner\"").utf8)
    ]
}

@Test func forwardOriginalReaderScopeAndCurrentSelection() throws {
    let fixture = try OriginalReaderFixture()
    let reader = try fixture.reader()
    try reader.requireCurrent(selectionReply:fixture.selectionReply,directoryReply:directoryBytes)
    #expect(try reader.url(origin:sourceOrigin).absoluteString ==
        "https://forward-files.synthetic.example/api/workspace/messages/email%3Amail-1/detail?attachmentScope=inbox-v3")
    let expired = reader.deadline.advanced(by:.seconds(1))
    #expect(throws:(any Error).self) { try reader.url(origin:sourceOrigin,now:expired) }
    #expect(throws:(any Error).self) { try reader.requireCurrent(selectionReply:fixture.selectionReply,directoryReply:directoryBytes,now:expired) }
    #expect(throws:(any Error).self) { try reader.choices(inboxReaderWire(),now:expired) }
    let source = fixture.source
    let stale = Composition.Source(target:source.target,owner:source.owner,option:source.option,subject:source.subject,
        date:source.date,archive:source.archive,messageID:source.messageID,token:UUID(),page:source.page)
    #expect(throws:(any Error).self) { try fixture.reader(source:stale) }
    let otherRow = try OriginalReaderFixture().row
    #expect(throws:(any Error).self) { try fixture.reader(row:otherRow) }
    let archived = try OriginalReaderFixture(archive:true)
    #expect(throws:(any Error).self) { try archived.reader() }
    let changed = String(decoding:fixture.selectionReply,as:UTF8.self).replacingOccurrences(of:revision,with:imageDigest)
    #expect(throws:(any Error).self) { try fixture.reader(selection:Data(changed.utf8)) }
    #expect(throws:(any Error).self) { try reader.requireCurrent(selectionReply:Data(changed.utf8),directoryReply:directoryBytes) }
    let revoked = String(decoding:directoryBytes,as:UTF8.self).replacingOccurrences(of:#""send_enabled":1"#,with:#""send_enabled":0"#)
    #expect(throws:(any Error).self) { try fixture.reader(directory:Data(revoked.utf8)) }
    let receiveOff = String(decoding:directoryBytes,as:UTF8.self).replacingOccurrences(of:#""receive_enabled":1"#,with:#""receive_enabled":0"#)
    #expect(throws:(any Error).self) { try fixture.reader(directory:Data(receiveOff.utf8)) }
    for data in malformed(fixture.selectionReply) {
        #expect(data != fixture.selectionReply)
        #expect(throws:(any Error).self) { try fixture.reader(selection:data) }
        #expect(throws:(any Error).self) { try reader.requireCurrent(selectionReply:data,directoryReply:directoryBytes) }
    }
}

@Test func forwardOriginalReaderInboxV3CandidatesAndExplicitFreshProof() throws {
    let fixture = try OriginalReaderFixture()
    let reader = try fixture.reader()
    let data = try inboxReaderWire()
    let files = try reader.choices(data)
    #expect(files.map(\.id) == ["text-1","image-1"])
    #expect(files[0].sha256 == selectedDigest && files[1].sha256 == nil)
    #expect(files[1].filename == "diagram.png" && files[1].contentType == "image/png")
    // Metadata choices do not yet authorize a copy. A later independent
    // source read has a new observation but must match every reviewed field.
    let fresh = try reader.choices(data)
    #expect(fresh[0].observation != files[0].observation)
    #expect(files[0].sameCurrentFile(fresh[0]) && files[1].sameCurrentFile(fresh[1]))
    let altered = try reader.choices(inboxReaderWire(files:[
        inboxFile("text-1","notes.txt","text/plain",20,pin:true),
        inboxFile("image-1","other.png","image/png",128)
    ]))
    #expect(!files[1].sameCurrentFile(try #require(altered.last)))
    #expect(throws:(any Error).self) { try reader.choices(inboxReaderWire(files:[inboxFile("image-1","diagram.png","image/png",128)])) }
    #expect(throws:(any Error).self) { try reader.choices(inboxReaderWire(files:[inboxFile("text-1","other.txt","text/plain",20,pin:true)])) }
    #expect(throws:(any Error).self) { try reader.choices(inboxReaderWire(files:[inboxFile("text-1","notes.txt","text/plain",20)])) }
    let choice = files[0]
    let reply = try envelope([
        "version":1,"ownerUserId":choice.owner,"target":choice.target.fields,"revision":choice.revision,
        "attachment":["id":choice.id,"filename":choice.filename,"contentType":choice.contentType,"size":choice.size,"sha256":imageDigest],
        "copyRevision":"fc1."+revision
    ])
    #expect(throws:(any Error).self) { try OriginalFilePin(choice,reply:.init(status:200,body:reply)) }
    let good = Data(String(decoding:reply,as:UTF8.self).replacingOccurrences(of:imageDigest,with:selectedDigest).utf8)
    #expect(try OriginalFilePin(choice,reply:.init(status:200,body:good)).attachment.sha256 == selectedDigest)
}

@Test func forwardOriginalReaderInboxV3RejectsMismatchedOrAmbiguousSource() throws {
    let reader = try OriginalReaderFixture(includeTextPin:false).reader()
    for (field,value) in ["version":4,"ownerUserId":"other","id":"email:other","entityKind":"message",
        "folder":"archive","status":"trashed","recipientAddressId":"other","domainId":"other","envelopeRecipient":"other@example.test",
        "sentAt":"2026-08-21T00:00:00Z","messageRevision":"bad"] as [String:Any] {
        #expect(throws:(any Error).self) { try reader.choices(inboxReaderWire(scopeOverrides:[field:value])) }
    }
    for (field,value) in ["messageId":"<other@example.test>","date":"2026-08-21T00:00:00Z",
        "recipientAddressId":"other","envelopeRecipient":"other@example.test","inboxScope":NSNull()] as [String:Any] {
        #expect(throws:(any Error).self) { try reader.choices(inboxReaderWire(detailOverrides:[field:value])) }
    }
    let normal = inboxFile("image-1","diagram.png","image/png",128)
    for (field,value) in ["downloadUrl":"https://else.invalid/api/workspace/messages/email%3Amail-1/attachments/image-1",
                          "id":"../image-1","size":-1,"inboxRevision":"i2."+revision,"unknown":"extra"] as [String:Any] {
        var changed = normal; changed[field] = value
        #expect(throws:(any Error).self) { try reader.choices(inboxReaderWire(files:[changed])) }
    }
    var contradictory = normal; contradictory["inboxRevision"] = "i3."+revision
    #expect(throws:(any Error).self) { try reader.choices(inboxReaderWire(files:[contradictory])) }
    var missing = normal; missing.removeValue(forKey:"inboxRevision")
    #expect(throws:(any Error).self) { try reader.choices(inboxReaderWire(files:[missing])) }
    #expect(throws:(any Error).self) { try reader.choices(inboxReaderWire(files:[normal,normal])) }
    let data = try inboxReaderWire()
    for bad in malformed(data) { #expect(throws:(any Error).self) { try reader.choices(bad) } }
    #expect(throws:(any Error).self) { try reader.choices(Data(repeating:32,count:512*1024+1)) }
}

@Test func forwardOriginalReaderSentExactTypedCandidatesOnly() throws {
    let fixture = try OriginalReaderFixture(sent:true)
    let reader = try fixture.reader()
    #expect(try reader.url(origin:sourceOrigin).absoluteString ==
        "https://forward-files.synthetic.example/api/workspace/messages/sent-1/body?entityKind=message&folder=sent")
    let data = try sentReaderWire()
    let files = try reader.choices(data)
    #expect(files.map(\.id) == ["text-1","image-1"])
    #expect(files[0].sha256 == selectedDigest && files[1].sha256 == imageDigest)
    let fresh = try reader.choices(data)
    #expect(files[1].observation != fresh[1].observation && files[1].sameCurrentFile(fresh[1]))
    #expect(throws:(any Error).self) { try reader.choices(sentReaderWire(files:[sentFile("image-1","diagram.png","image/png",128,imageDigest)])) }
    #expect(throws:(any Error).self) { try reader.choices(sentReaderWire(files:[sentFile("text-1","notes.txt","text/plain",20,imageDigest)])) }
    let noPinReader = try OriginalReaderFixture(sent:true,includeTextPin:false).reader()

    for (field,value) in ["ownerUserId":"other","id":"other","folder":"drafts","entityKind":"inbound",
                          "bodyState":"html","deletedAt":sentAt,"quarantinedAt":sentAt] as [String:Any] {
        #expect(throws:(any Error).self) { try reader.choices(sentReaderWire(overrides:[field:value])) }
    }
    let normal = sentFile("image-1","diagram.png","image/png",128,imageDigest)
    for (field,value) in ["downloadUrl":"https://else.invalid/file","state":"pending","sha256":"bad",
                          "disposition":"inline","id":"../image-1"] as [String:Any] {
        var changed = normal; changed[field] = value
        #expect(throws:(any Error).self) { try noPinReader.choices(sentReaderWire(files:[changed])) }
    }
    #expect(throws:(any Error).self) { try noPinReader.choices(sentReaderWire(files:[normal,normal])) }
    for bad in malformed(data) { #expect(throws:(any Error).self) { try reader.choices(bad) } }
    #expect(throws:(any Error).self) { try reader.choices(Data(repeating:32,count:2*1024*1024+1)) }
}

private actor ForwardReaderTransportFixture {
    private var signed = false
    private var responseStatus = 200
    let inbox, sent: Data
    var seen: [URLRequest] = []
    init() throws { inbox = try inboxReaderWire(); sent = try sentReaderWire() }
    func setStatus(_ value: Int) { responseStatus = value }
    func exchange(_ request: URLRequest) -> PREPasswordSession.Reply {
        if request.url?.path == "/api/workspace/session" {
            if request.httpMethod == "POST" { signed = true; return .init(status:200,body:Data(#"{"ok":true,"data":{"authenticated":true}}"#.utf8)) }
            return .init(status:200,body:Data((signed ?
                #"{"ok":true,"data":{"authenticated":true,"authMode":"local","authConfigured":true}}"# :
                #"{"ok":true,"data":{"authenticated":false,"authMode":"local","authConfigured":true}}"#).utf8))
        }
        seen.append(request)
        if responseStatus != 200 { return .init(status:responseStatus,body:Data()) }
        switch request.url?.absoluteString {
        case "https://forward-files.synthetic.example/api/workspace/messages/email%3Amail-1/detail?attachmentScope=inbox-v3":
            return .init(status:200,body:inbox)
        case "https://forward-files.synthetic.example/api/workspace/messages/sent-1/body?entityKind=message&folder=sent":
            return .init(status:200,body:sent)
        default: return .init(status:403,body:Data())
        }
    }
}

@Test func forwardOriginalReaderAuthenticatedFixedReadOnlyTransport() async throws {
    let server = try ForwardReaderTransportFixture()
    let session = try PREPasswordSession(origin:sourceOrigin.url,exchange:{ await server.exchange($0) })
    let inbox = try OriginalReaderFixture().reader()
    let sent = try OriginalReaderFixture(sent:true).reader()
    await #expect(throws:PREPasswordSession.Failure.denied) {
        try await session.readForwardOriginalFiles(inbox,expectedOrigin:sourceOrigin)
    }
    try await session.signIn(username:"synthetic",password:"synthetic")
    let other = try SelfHostedOrigin("https://other.synthetic.example")
    await #expect(throws:PREPasswordSession.Failure.invalidOrigin) {
        try await session.readForwardOriginalFiles(inbox,expectedOrigin:other)
    }
    #expect(await server.seen.isEmpty)
    #expect(try await session.readForwardOriginalFiles(inbox,expectedOrigin:sourceOrigin).map(\.id) == ["text-1","image-1"])
    #expect(try await session.readForwardOriginalFiles(sent,expectedOrigin:sourceOrigin).map(\.id) == ["text-1","image-1"])
    let requests = await server.seen
    #expect(requests.count == 2 && requests.allSatisfy { $0.httpMethod == "GET" && $0.httpBody == nil &&
        $0.value(forHTTPHeaderField:"Range") == nil && $0.value(forHTTPHeaderField:"X-Attachment-Revision") == nil })
    #expect(requests[0].url == (try inbox.url(origin:sourceOrigin)))
    #expect(requests[1].url == (try sent.url(origin:sourceOrigin)))
    await server.setStatus(401)
    await #expect(throws:(any Error).self) { try await session.readForwardOriginalFiles(sent,expectedOrigin:sourceOrigin) }
    #expect(await !session.authenticated)
    await #expect(throws:PREPasswordSession.Failure.denied) {
        try await session.readForwardOriginalFiles(sent,expectedOrigin:sourceOrigin)
    }
    #expect(await server.seen.count == 3)
}
#endif
