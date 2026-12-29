#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import CryptoKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import FlareMailCore

private let origin = try! SelfHostedOrigin("https://draft-files.synthetic.example")
private let fileBytes = Data("%PDF-hello".utf8)
private let file = Composition.File(id:"file-one",filename:"资料🙂 (1).pdf",contentType:"application/pdf",sha256:CreateProof.sum(fileBytes),size:fileBytes.count)
private let pin = String(repeating:"a",count:64)
private let directoryJSON = #"{"ok":true,"data":{"domains":[{"id":"domain","domain_name":"example.test","owner_user_id":"owner","enabled":1}],"addresses":[{"id":"addr","email":"owner@example.test","domain_id":"domain","owner_user_id":"owner","receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":null}]}}"#
private func json(_ value: [String:Any]) throws -> Data { try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys,.withoutEscapingSlashes]) }
private func selectionWire(files: [Composition.File] = [file],folder: String = "drafts",id: String = "draft-1",revision: String = pin,counter: Int = 4) throws
    -> (Data,Composition.Source,VerifiedCollection.Directory) {
    let target = Organization.Target(entityKind:folder == "drafts" ? "draft" : folder == "sent" ? "message" : "inbound",id:id,folder:folder,addressId:"addr",domainId:"domain")
    let dir = try VerifiedCollection.Directory(Data(directoryJSON.utf8))
    let option = try #require(dir.options.first { $0.kind == .address })
    let source = Composition.Source(target:target,owner:"owner",option:option,subject:"Draft",date:"2026-08-19T00:00:00Z",archive:nil,messageID:nil,token:UUID(),page:UUID())
    let sender: [String:Any] = ["name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true]
    var row: [String:Any] = ["version":1,"ownerUserId":"owner","target":target.fields,"revision":revision,"archivedAt":NSNull(),"subject":"Draft","from":sender,"attachments":files.map(\.transferFields)]
    if folder == "drafts" {
        row["updatedAt"] = source.date; row["bodyRevision"] = NSNull(); row["attachmentRevision"] = counter
        row["to"] = [[String:String]](); row["cc"] = [[String:String]](); row["replyTo"] = [[String:String]](); row["hasBcc"] = false
        row["options"] = [sender]; row["body"] = "Synthetic draft"
    }
    return (try json(["ok":true,"requestId":"fixture","data":row]),source,dir)
}

private func selection(files: [Composition.File] = [file],folder: String = "drafts",id: String = "draft-1",revision: String = pin,counter: Int = 4) throws -> Composition.Selection {
    let (wire,source,directory) = try selectionWire(files:files,folder:folder,id:id,revision:revision,counter:counter)
    return try Composition.Selection.parse(wire,source:source,directory:directory,strictReply:true)
}

private func binaryHeaders(file: Composition.File = file,revision: String = pin,data: Data = fileBytes) -> [String:String] {
    ["content-type":"application/octet-stream","content-length":String(file.size),
     "content-disposition":DraftFileExport.disposition(file.filename) ?? "",
     "content-digest":"sha-256=:\(Data(SHA256.hash(data:data)).base64EncodedString()):",
     "cache-control":"private, no-store","x-content-type-options":"nosniff",
     "content-security-policy":"default-src 'none'; sandbox","referrer-policy":"no-referrer",
     "x-attachment-id":file.id,"x-attachment-revision":"d1."+revision]
}
private func originalChoice(file: Composition.File = file) throws -> OriginalFileChoice {
    let target = SentDetailTarget(owner:"owner",id:"sent-1")
    var pin = file.transferFields
    pin["inline"] = false; pin["contentId"] = NSNull(); pin["state"] = "ready"; pin["disposition"] = "attachment"
    let wire: [String:Any] = ["ok":true,"data":["id":"sent-1","ownerUserId":"owner","entityKind":"message","folder":"sent","body":"Synthetic","bodyState":"text","attachments":[pin],"deletedAt":NSNull(),"quarantinedAt":NSNull()]]
    let current = try selection(files:[],folder:"sent",id:"sent-1")
    let accepted = try target.verify(json(wire))
    let dir = try VerifiedCollection.Directory(Data(directoryJSON.utf8))
    let option = try #require(dir.options.first { $0.kind == .address })
    let source = Composition.Source(target:current.target,owner:current.ownerUserId,option:option,subject:current.subject,
        date:"2026-08-19T00:00:00Z",archive:nil,messageID:nil,token:UUID(),page:UUID())
    return try #require(OriginalFileChoice.sent(target,content:accepted,index:0,selection:current,source:source))
}
private func originalReply(_ choice: OriginalFileChoice,file: Composition.File = file, changes: [String:Any] = [:]) throws -> PREPasswordSession.Reply {
    var fields: [String:Any] = ["version":1,"ownerUserId":choice.owner,"target":choice.target.fields,"revision":choice.revision,
        "attachment":file.transferFields,"copyRevision":"fc1."+String(repeating:"b",count:64)]
    for (key,value) in changes { fields[key] = value }
    return .init(status:200,body:try json(["ok":true,"requestId":"fixture","data":fields]))
}
private func committed(_ proof: FileProof, changes: [String:Any] = [:]) throws -> Data {
    let formatter = ISO8601DateFormatter(); formatter.formatOptions.insert(.withFractionalSeconds)
    var row: [String:Any] = ["version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts",
        "id":proof.draftID,"operationId":proof.operation,"requestSha256":proof.hash,"action":"add","attachmentId":"12345678-1234-4abc-8def-123456789abc",
        "updatedAt":formatter.string(from:Date()),"bodyRevision":NSNull(),"attachmentRevision":proof.counter+1,"expiresAt":proof.issued+86400]
    for (key,value) in changes { row[key] = value }
    return try json(["ok":true,"data":["operation":row],"requestId":"fixture"])
}

@Test func draftFileTransferWireAndDisposition() throws {
    let draft = try DraftFileSnapshot(selection())
    let plan = try DraftFileExport(draft,fileID:file.id)
    let request = try DraftTransferRequest.export(plan).request(origin:origin)
    #expect(request.url?.absoluteString == "https://draft-files.synthetic.example/api/workspace/composition/v1/attachments/export")
    #expect(request.httpMethod == "POST" && request.httpBody == plan.body)
    #expect(request.value(forHTTPHeaderField:"Origin") == origin.url.absoluteString)
    #expect(request.value(forHTTPHeaderField:"Content-Type") == "application/json")
    #expect(request.value(forHTTPHeaderField:"Cache-Control") == "no-store")
    #expect(request.value(forHTTPHeaderField:"Accept-Encoding") == "identity")
    for name in ["Range","If-Match","X-Composition-Operation-Id","X-Attachment-Revision","X-Attachment-SHA256"] {
        #expect(request.value(forHTTPHeaderField:name) == nil)
    }
    let wire = try strictWireObject(plan.body)
    #expect(Set(wire.keys) == ["ownerUserId","target","revision","expectedUpdatedAt","bodyRevision","attachmentRevision","attachments","attachmentId"])
    #expect(wire["bodyRevision"] is NSNull && wire["attachmentRevision"] as? Int == 4)
    #expect(try #require((wire["attachments"] as? [[String:Any]])?.first)["filename"] as? String == file.filename)
    #expect(wire["attachmentId"] as? String == file.id)
    #expect(DraftFileExport.disposition(file.filename) == "attachment; filename=\"___ (1).pdf\"; filename*=UTF-8''%E8%B5%84%E6%96%99%F0%9F%99%82%20%281%29.pdf")
    #expect(DraftFileExport.disposition("a!'()~.txt") == "attachment; filename=\"a!'()~.txt\"; filename*=UTF-8''a!%27%28%29~.txt")
    #expect(DraftFileExport.disposition(String(repeating:"中",count:85))?.hasSuffix(String(repeating:"%E4%B8%AD",count:85)) == true)
    for name in ["../x.txt","x\\y.txt","a\"b.txt","a\r\nb.txt","a\u{FEFF}.txt",".hidden","_hidden","x/../../foo"] {
        #expect(DraftFileExport.disposition(name) == nil)
    }
    #expect(throws:(any Error).self) { try DraftFileExport(draft,fileID:"other") }
    let newer = try DraftFileSnapshot(selection(revision:String(repeating:"c",count:64)))
    #expect(!draft.matches(newer))
    let second = Composition.File(id:"two",filename:"x.txt",contentType:"text/plain",sha256:pin,size:1)
    let ordered = try DraftFileSnapshot(selection(files:[file,second]))
    let swapped = try DraftFileSnapshot(selection(files:[second,file]))
    #expect(!ordered.matches(swapped))
}

@Test func draftFileTransferBinaryExactIntegrityAndPreviewPolicy() throws {
    let draft = try DraftFileSnapshot(selection())
    let plan = try DraftFileExport(draft,fileID:file.id)
    #expect(try plan.verify(.init(status:200,body:fileBytes,fileHeaders:binaryHeaders())).preview == .pdf)
    let expected = binaryHeaders()
    for key in expected.keys {
        var headers = expected; headers[key] = nil
        let bad = headers
        #expect(throws:(any Error).self) { try plan.verify(.init(status:200,body:fileBytes,fileHeaders:bad)) }
        headers = expected; headers[key] = "wrong"
        let changed = headers
        #expect(throws:(any Error).self) { try plan.verify(.init(status:200,body:fileBytes,fileHeaders:changed)) }
    }
    for (header,value) in [("content-range","bytes 0-9/20"),("content-encoding","gzip"),("content-length","010"),("content-disposition","attachment; filename=\"other\""),("x-attachment-revision","d1."+String(repeating:"c",count:64))] {
        var bad = expected; bad[header] = value; let copy = bad
        #expect(throws:(any Error).self) { try plan.verify(.init(status:200,body:fileBytes,fileHeaders:copy)) }
    }
    var identity = expected; identity["content-encoding"] = "identity"
    #expect(try plan.verify(.init(status:200,body:fileBytes,fileHeaders:identity)).size == file.size)
    for status in [401,404,409,503,206,302] {
        #expect(throws:(any Error).self) { try plan.verify(.init(status:status,body:fileBytes,fileHeaders:expected)) }
    }
    #expect(throws:(any Error).self) { try plan.verify(.init(status:200,body:Data(repeating:0,count:file.size),fileHeaders:expected)) }
    #expect(throws:(any Error).self) { try plan.verify(.init(status:200,body:fileBytes+Data([1]),fileHeaders:expected)) }
    let text = Data("中文\n".utf8)
    let png = Data([137,80,78,71,13,10,26,10])
    for (name,mime,bytes,preview) in [
        ("note.txt","text/plain",text,VerifiedDraftDownload.Preview.text("中文\n")),
        ("a.txt","text/plain",Data([0]),.fileOnly),("a.txt","text/plain",Data([0xff]),.fileOnly),
        ("a.txt","text/plain",Data(repeating:65,count:256*1024+1),.fileOnly),
        ("a.txt","text/plain",Data(),.text("")),("a.png","image/png",png,.image),
        ("a.jpeg","image/jpeg",Data([255,216,255]),.image), ("a.webp","image/webp",Data("RIFF0000WEBP".utf8),.image),
        ("a.gif","image/gif",Data("GIF89a".utf8),.image), ("a.pdf","application/pdf",Data(),.fileOnly),
        ("a.pdf","application/pdf",Data("<html>".utf8),.fileOnly),("a.html","text/html",Data("<script>".utf8),.fileOnly),
        ("a.svg","image/svg+xml",Data("<svg>".utf8),.fileOnly),("a.exe","application/octet-stream",Data([1]),.fileOnly)
    ] {
        let item = Composition.File(id:"selected",filename:name,contentType:mime,sha256:CreateProof.sum(bytes),size:bytes.count)
        let fresh = try DraftFileExport(DraftFileSnapshot(selection(files:[item])),fileID:item.id)
        let reply = PREPasswordSession.Reply(status:200,body:bytes,fileHeaders:binaryHeaders(file:item,data:bytes))
        #expect(try fresh.verify(reply).preview == preview)
    }
}

@Test func draftFileTransferCopyStrictSourceAndReceipt() throws {
    // V4 filename policy is stricter than draft export (no emoji or brackets).
    let image = Composition.File(id:"attachment-1",filename:"合成.pdf",contentType:"application/pdf",sha256:file.sha256,size:file.size)
    let choice = try originalChoice(file:image)
    let request = try DraftTransferRequest.selectCopy(choice).request(origin:origin)
    #expect(request.url?.path == "/api/workspace/composition/v1/attachments/copy/selection")
    #expect(try Set(strictWireObject(choice.selectionBody).keys) == ["ownerUserId","target","revision","attachmentId"])
    let original = try OriginalFilePin(choice,reply:originalReply(choice,file:image))
    let now = Int(Date().timeIntervalSince1970)
    let key = String(repeating:"9",count:64)
    let operation = "\(now).12345678-1234-4abc-8def-123456789abc"
    let draft = try DraftFileSnapshot(selection())
    let review = try ForwardFileCopyReview(original,destination:draft,scope:key,operation:operation)
    let copyRequest = try DraftTransferRequest.copy(review).request(origin:origin)
    #expect(copyRequest.url?.path == "/api/workspace/composition/v1/attachments/copy")
    #expect(copyRequest.httpBody == review.body && review.body.first == 123)
    #expect(review.proof.hash == CreateProof.sum(review.body))
    #expect(review.proof.copySource?.count == 64 && review.proof.action == .add && review.proof.attachmentID == "")
    let body = try strictWireObject(review.body)
    #expect(Set(body.keys) == ["ownerUserId","target","revision","expectedUpdatedAt","bodyRevision","attachmentRevision","attachments","source","operationId","confirm"])
    let source = try #require(body["source"] as? [String:Any])
    #expect(Set(source.keys) == ["target","revision","attachment","copyRevision"])
    #expect(body["confirm"] as? Bool == true && body["operationId"] as? String == operation)
    #expect(review.matches(original,destination:draft))
    let changed = try OriginalFilePin(choice,reply:originalReply(choice,file:image,changes:["copyRevision":"fc1."+pin]))
    #expect(!review.matches(changed,destination:draft))
    let changedDraft = try DraftFileSnapshot(selection(counter:5))
    #expect(!review.matches(original,destination:changedDraft))
    for (field,value) in ["version":2,"ownerUserId":"another","target":["id":"other"],"revision":"a","copyRevision":"fc0."+pin,"url":"https://external.invalid"] as [String:Any] {
        #expect(throws:(any Error).self) { try OriginalFilePin(choice,reply:originalReply(choice,file:image,changes:[field:value])) }
    }
    for value in ["another","\u{FEFF}owner"] {
        let malformed = try originalReply(choice,file:image,changes:["ownerUserId":value])
        #expect(throws:(any Error).self) { try OriginalFilePin(choice,reply:malformed) }
    }
    let duplicate = Data("{\"ok\":true,".utf8)+(try originalReply(choice,file:image).body.dropFirst())
    #expect(throws:(any Error).self) { try OriginalFilePin(choice,reply:.init(status:200,body:duplicate)) }
    let trailing = Data((try originalReply(choice,file:image).body.dropLast()))+Data(",}".utf8)
    #expect(throws:(any Error).self) { try OriginalFilePin(choice,reply:.init(status:200,body:trailing)) }
    let wrong = Composition.File(id:image.id,filename:image.filename,contentType:image.contentType,sha256:pin,size:image.size)
    #expect(throws:(any Error).self) { try OriginalFilePin(choice,reply:originalReply(choice,file:wrong)) }
    let receipt = try review.proof.confirm(committed(review.proof),owner:"owner")
    #expect(receipt.attachmentRevision == 5 && receipt.action == "add")
    let persisted = try JSONEncoder().encode(review.proof)
    #expect(try FileProof.decodeStored(persisted) == review.proof)
    #expect(!String(decoding:persisted,as:UTF8.self).contains(image.filename))
    for (key,value) in ["ownerUserId":"\u{FEFF}owner","id":"other","action":"remove","requestSha256":"0","operationId":"other","attachmentRevision":6,"attachmentId":"malformed"] as [String:Any] {
        #expect(throws:(any Error).self) { try review.proof.confirm(committed(review.proof,changes:[key:value]),owner:"owner") }
    }
    // Old marker format remains readable; body/source are not persisted.
    let legacy = FileProof(scope:key,operation:operation,hash:pin,draftID:"draft-1",action:.add,attachmentID:"",previous:"2026-08-19T00:00:00Z",body:"",counter:4)
    #expect(try FileProof.decodeStored(JSONEncoder().encode(legacy)) == legacy)
    #expect(try strictWireObject(JSONEncoder().encode(legacy))["copySource"] == nil)
    #expect(legacy.hash != review.proof.hash)
    let over = try DraftFileSnapshot(selection(files:(0..<10).map { Composition.File(id:"file-\($0)",filename:"a.txt",contentType:"text/plain",sha256:pin,size:1) }))
    #expect(throws:(any Error).self) { try ForwardFileCopyReview(original,destination:over,scope:key,operation:operation) }
}

@Test func adoptedCopyReadbackKeepsOrderedExistingPinsAndExactContent() throws {
    let existing = Composition.File(id:"old-text",filename:"existing.txt",contentType:"text/plain",sha256:pin,size:2)
    let originalFile = Composition.File(id:"source-file",filename:"合成.pdf",contentType:"application/pdf",sha256:file.sha256,size:file.size)
    let choice = try originalChoice(file:originalFile)
    let original = try OriginalFilePin(choice,reply:originalReply(choice,file:originalFile))
    let previous = try selection(files:[file,existing])
    let operation = "\(Int(Date().timeIntervalSince1970)).12345678-1234-4abc-8def-123456789abc"
    let review = try ForwardFileCopyReview(original,destination:DraftFileSnapshot(previous),
                                           scope:String(repeating:"9",count:64),operation:operation)
    let receipt = try review.proof.confirm(committed(review.proof),owner:"owner")
    let copied = Composition.File(id:receipt.attachmentId,filename:originalFile.filename,
                                  contentType:originalFile.contentType,sha256:originalFile.sha256,size:originalFile.size)
    func fresh(_ files: [Composition.File], changed: [String:Any] = [:]) throws -> Composition.Selection {
        let (wire,source,dir) = try selectionWire(files:files,revision:String(repeating:"b",count:64),counter:receipt.attachmentRevision)
        var root = try strictWireObject(wire), draft = try #require(root["data"] as? [String:Any])
        draft["updatedAt"] = receipt.updatedAt
        for (key,value) in changed { draft[key] = value }
        root["data"] = draft
        let updated = Composition.Source(target:source.target,owner:source.owner,option:source.option,
            subject:(draft["subject"] as? String) ?? source.subject,date:receipt.updatedAt,
            archive:nil,messageID:nil,token:source.token,page:source.page)
        return try Composition.Selection.parse(json(root),source:updated,directory:dir,strictReply:true)
    }
    let accepted = try fresh([file,existing,copied])
    #expect(previous.matchesCopiedFile(accepted,receipt:receipt,reviewed:review))
    let altered = Composition.File(id:copied.id,filename:copied.filename,contentType:copied.contentType,sha256:pin,size:copied.size)
    let renamed = Composition.File(id:existing.id,filename:"renamed.txt",contentType:existing.contentType,sha256:existing.sha256,size:existing.size)
    for files in [[existing,file,copied],[file,renamed,copied],[file,existing,altered],[file,copied],[file,existing]] {
        #expect(!(try previous.matchesCopiedFile(fresh(files),receipt:receipt,reviewed:review)))
    }
    for (key,value) in ["subject":"Other","body":"Different","to":[["name":"Reader","email":"reader@example.test"]],
                        "hasBcc":true,"bodyRevision":"other","attachmentRevision":receipt.attachmentRevision+1] as [String:Any] {
        #expect(!(try previous.matchesCopiedFile(fresh([file,existing,copied],changed:[key:value]),receipt:receipt,reviewed:review)))
    }
}

@Test func localAttachmentReadbackBindsActualReviewAndExactContent() throws {
    let first = Composition.File(id:"first",filename:"first.txt",contentType:"text/plain",sha256:pin,size:2)
    let second = Composition.File(id:"second",filename:"second.txt",contentType:"text/plain",sha256:file.sha256,size:5)
    let oldFiles = [first,second,file]
    let originalBody = "Stored e\u{301}"
    let originalPeople = [["name":"Reader e\u{301}","email":"reader@example.test"]]
    func draft(_ files: [Composition.File], date: String = "2026-08-19T00:00:00Z",
               revision: String = pin, counter: Int = 4, changes: [String:Any] = [:]) throws -> Composition.Selection {
        let (wire,source,dir) = try selectionWire(files:files,revision:revision,counter:counter)
        var root = try strictWireObject(wire), fields = try #require(root["data"] as? [String:Any])
        fields["updatedAt"] = date;fields["body"] = originalBody;fields["to"] = originalPeople
        for (key,value) in changes { fields[key] = value }
        root["data"] = fields
        let updated = Composition.Source(target:source.target,owner:source.owner,option:source.option,
            subject:fields["subject"] as? String ?? source.subject,date:date,
            archive:nil,messageID:nil,token:source.token,page:source.page)
        return try Composition.Selection.parse(json(root),source:updated,directory:dir,strictReply:true)
    }
    let previous = try draft(oldFiles)
    let payload = Data("Synthetic selected file bytes".utf8)
    let key = String(repeating:"9",count:64)
    for change in [DraftAttachments.Change.add("picked.txt","text/plain",payload),
                   .rename(second.id,"updated.txt"), .remove(second.id)] {
        let operation = "\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString.lowercased())"
        let review = try DraftAttachments.Review(previous,change:change,key:key,operation:operation)
        let expectation = try DraftAttachmentReadback(review,draft:previous)
        #expect(expectation.proof == review.proof)
        // A different ordered set or version cannot adopt this reviewed frame.
        #expect(throws:(any Error).self) { try DraftAttachmentReadback(review,draft:draft([second,first,file])) }
        #expect(throws:(any Error).self) { try DraftAttachmentReadback(review,draft:draft(oldFiles,counter:5)) }
        #expect(throws:(any Error).self) { try DraftAttachmentReadback(review,draft:draft(oldFiles,revision:String(repeating:"e",count:64))) }
        let rawReceipt = try committed(review.proof,changes:[
            "action":review.action.rawValue,
            "attachmentId":review.action == .add ? "12345678-1234-4abc-8def-123456789abc" : second.id
        ])
        let receipt = try review.proof.confirm(rawReceipt,owner:"owner")
        var expected = oldFiles
        switch review.action {
        case .add:
            expected.append(.init(id:receipt.attachmentId,filename:"picked.txt",contentType:"text/plain",
                                  sha256:CreateProof.sum(payload),size:payload.count))
        case .rename:
            expected[1] = .init(id:second.id,filename:"updated.txt",contentType:second.contentType,
                                sha256:second.sha256,size:second.size)
        case .remove:
            expected.remove(at:1)
        }
        func fresh(_ files: [Composition.File], changes: [String:Any] = [:]) throws -> Composition.Selection {
            try draft(files,date:receipt.updatedAt,revision:String(repeating:"b",count:64),
                      counter:receipt.attachmentRevision,changes:changes)
        }
        let accepted = try fresh(expected)
        #expect(expectation.accepts(previous:previous,current:accepted,receipt:receipt))
        var changedPin = expected
        changedPin[0] = .init(id:first.id,filename:"uncorrelated.txt",contentType:first.contentType,
                              sha256:first.sha256,size:first.size)
        #expect(!(try expectation.accepts(previous:previous,current:fresh(changedPin),receipt:receipt)))
        var reordered = expected
        reordered.swapAt(0,review.action == .remove ? 1 : 2)
        #expect(!(try expectation.accepts(previous:previous,current:fresh(reordered),receipt:receipt)))
        #expect(!(try expectation.accepts(previous:previous,current:fresh(Array(expected.dropLast())),receipt:receipt)))
        if review.action == .add {
            var wrong = expected
            wrong[wrong.count-1] = .init(id:receipt.attachmentId,filename:"picked.txt",contentType:"text/plain",sha256:pin,size:payload.count)
            #expect(!(try expectation.accepts(previous:previous,current:fresh(wrong),receipt:receipt)))
        } else if review.action == .rename {
            var wrong = expected
            wrong[1] = second
            #expect(!(try expectation.accepts(previous:previous,current:fresh(wrong),receipt:receipt)))
            wrong[1] = .init(id:second.id,filename:"updated.txt",contentType:"text/plain",sha256:pin,size:second.size)
            #expect(!(try expectation.accepts(previous:previous,current:fresh(wrong),receipt:receipt)))
        } else {
            #expect(!(try expectation.accepts(previous:previous,current:fresh(oldFiles),receipt:receipt)))
        }
        // Even canonically equivalent Unicode and a nil/empty recipient
        // projection are different current draft content.
        for changes in [
            ["body":"Stored é"], ["subject":"Other"], ["to":[["name":"Reader é","email":"reader@example.test"]]],
            ["cc":NSNull()], ["replyTo":[["name":"","email":"other@example.test"]]], ["hasBcc":true],
            ["bodyRevision":"different"], ["attachmentRevision":receipt.attachmentRevision+1]
        ] as [[String:Any]] {
            #expect(!(try expectation.accepts(previous:previous,current:fresh(expected,changes:changes),receipt:receipt)))
        }
        let substituted = try draft(oldFiles,changes:["body":"Changed baseline"])
        let substitutedCurrent = try fresh(expected,changes:["body":"Changed baseline"])
        #expect(!expectation.accepts(previous:substituted,current:substitutedCurrent,receipt:receipt))
        // A typed but unverified receipt cannot be substituted into the
        // accepted current selection, even when its file counter matches.
        let root = try strictWireObject(rawReceipt)
        let originalReceipt = try #require((root["data"] as? [String:Any])?["operation"] as? [String:Any])
        for (field,value) in ["ownerUserId":"other","id":"other","action":"different","outcome":"unknown",
                              "operationId":"different","requestSha256":pin,"attachmentRevision":receipt.attachmentRevision+1,
                              "expiresAt":receipt.expiresAt-1] as [String:Any] {
            var changed = originalReceipt;changed[field] = value
            let foreign = try JSONDecoder().decode(FileProof.Receipt.self,from:json(changed))
            #expect(!expectation.accepts(previous:previous,current:accepted,receipt:foreign))
        }
    }
}

@Test @MainActor func draftFileTransferWindowDoesNotPublishAfterRevocation() async throws {
    let plan = try DraftFileExport(DraftFileSnapshot(selection()),fileID:file.id)
    var current = true
    var count = 0
    let blocked = DraftDownloadWindow(plan:plan,origin:origin)
    await blocked.download(perform:{ _,_ in count += 1; return .init(status:200,body:fileBytes,fileHeaders:binaryHeaders()) },current:{ false })
    #expect(count == 0 && blocked.phase == .unavailable)
    let late = DraftDownloadWindow(plan:plan,origin:origin)
    await late.download(perform:{ _,_ in
        count += 1; current = false
        return .init(status:200,body:fileBytes,fileHeaders:binaryHeaders())
    },current:{ current })
    #expect(late.phase == .unavailable && late.preview(current:{true}) == nil && late.fileURL(current:{true}) == nil)
    current = true
    let accepted = DraftDownloadWindow(plan:plan,origin:origin)
    await accepted.download(perform:{ _,_ in count += 1; return .init(status:200,body:fileBytes,fileHeaders:binaryHeaders()) },current:{ current })
    #expect(accepted.preview(current:{current}) == .pdf)
    #expect(accepted.preview(current:{false}) == nil)
    accepted.close()
    #expect(accepted.preview(current:{true}) == nil)
    await accepted.download(perform:{ _,_ in count += 1; return .init(status:200,body:fileBytes,fileHeaders:binaryHeaders()) },current:{true})
    #expect(count == 2 && accepted.phase == .closed)
}

@Test @MainActor func draftFileTransferRejectsMalformedFreshSelectionBeforeAndAfterBytes() async throws {
    let (valid,source,directory) = try selectionWire()
    let plan = try DraftFileExport(DraftFileSnapshot(selection()),fileID:file.id)
    try plan.draft.requireRefresh(valid,source:source,directory:directory)
    let original = String(decoding:valid,as:UTF8.self)
    let variants = [
        original.replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\uFEFFowner""#),
        original.replacingOccurrences(of:#""ownerUserId":"owner""#,with:"\"ownerUserId\":\"\u{FEFF}owner\""),
        original.replacingOccurrences(of:#""id":"file-one""#,with:#""id":"\uFEFFfile-one""#),
        original.replacingOccurrences(of:#""id":"file-one""#,with:"\"id\":\"\u{FEFF}file-one\""),
        original.replacingOccurrences(of:#""filename":"资料🙂 (1).pdf""#,with:#""filename":"\uFEFF资料🙂 (1).pdf""#),
        original.replacingOccurrences(of:#""filename":"资料🙂 (1).pdf""#,with:"\"filename\":\"\u{FEFF}资料🙂 (1).pdf\""),
        "{\"ok\":true,"+original.dropFirst(),String(original.dropLast())+",}"
    ]
    for value in variants {
        let wire = Data(value.utf8)
        #expect(wire != valid)
        #expect(throws:(any Error).self) { try plan.draft.requireRefresh(wire,source:source,directory:directory) }
        for before in [true,false] {
            var fetches = 0
            let window = DraftDownloadWindow(plan:plan,origin:origin)
            await window.download(perform:{ _,_ in
                try plan.draft.requireRefresh(before ? wire : valid,source:source,directory:directory)
                fetches += 1
                let response = PREPasswordSession.Reply(status:200,body:fileBytes,fileHeaders:binaryHeaders())
                try plan.draft.requireRefresh(before ? valid : wire,source:source,directory:directory)
                return response
            },current:{true})
            #expect(fetches == (before ? 0 : 1))
            #expect(window.phase == .unavailable && window.preview(current:{true}) == nil)
            await window.stage(current:{true})
            #expect(window.fileURL(current:{true}) == nil)
        }
    }
}

@Test func draftFileTransferInboundReaderTypedSource() async throws {
    let origin = try SelfHostedOrigin("https://reader.synthetic.example")
    let page = Data(FileService.page.utf8)
    let detail = Data(FileService.detail.utf8)
    let client = try ReadOnlyClient(origin:origin.url,ownerID:"owner",session:.authorized(origin:origin.url,ownerID:"owner",
        capabilities:[.mailbox,.inboundDetail],expiresAt:.distantFuture),authorizedGET:{ url in
            .init(status:200,data:url.path.hasSuffix("/detail") ? detail : page)
        })
    let loaded = try await client.mailbox(.inbox)
    let row = try #require(loaded.messages.first)
    let scope = try #require(row.inboundFileScope)
    let accepted = try await client.inboundDetail(for:row)
    let inbound = try selection(files:[],folder:"inbox",id:row.id)
    let dir = try VerifiedCollection.Directory(Data(directoryJSON.utf8))
    let option = try #require(dir.options.first(where: { $0.kind == .address }))
    let source = Composition.Source(target:inbound.target,owner:inbound.ownerUserId,option:option,subject:inbound.subject,
        date:row.sentAt,archive:nil,messageID:nil,token:UUID(),page:UUID())
    let choice = try #require(OriginalFileChoice.inbox(scope,detail:accepted,index:0,selection:inbound,source:source,observation:UUID()))
    #expect(choice.id == "attachment-1" && choice.filename == "中文.txt" && choice.size == 21)
    #expect(choice.stillMatches(inbound,source:source))
    let wrong = Composition.Source(target:source.target,owner:source.owner,option:source.option,subject:source.subject,
        date:source.date,archive:source.archive,messageID:source.messageID,token:UUID(),page:source.page)
    #expect(!choice.stillMatches(inbound,source:wrong))
    #expect(OriginalFileChoice.inbox(scope,detail:accepted,index:1,selection:inbound,source:source,observation:UUID()) == nil)
    for change in [("\"contentId\":null","\"contentId\":\"cid\""),("\"inline\":false","\"inline\":true"),
                   ("/api/workspace","https://else.invalid/api/workspace"),("中文.txt","not-a.txt.exe")] {
        let changed = Data(FileService.detail.replacingOccurrences(of:change.0,with:change.1).utf8)
        let hostile = try ReadOnlyClient(origin:origin.url,ownerID:"owner",session:.authorized(origin:origin.url,ownerID:"owner",
            capabilities:[.mailbox,.inboundDetail],expiresAt:.distantFuture),authorizedGET:{url in
                .init(status:200,data:url.path.hasSuffix("/detail") ? changed : page)
            })
        let hostilePage = try await hostile.mailbox(.inbox)
        let hostileRow = try #require(hostilePage.messages.first)
        let hostileScope = try #require(hostileRow.inboundFileScope)
        if let hostileDetail = try? await hostile.inboundDetail(for:hostileRow) {
            #expect(OriginalFileChoice.inbox(hostileScope,detail:hostileDetail,index:0,selection:inbound,source:source,observation:UUID()) == nil)
        }
    }
}

@Test func draftFileTransferRasterOnlyBoundedInertPreview() async throws {
    let context = try #require(CGContext(data:nil,width:2,height:3,bitsPerComponent:8,bytesPerRow:8,
        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(gray:0.5,alpha:1); context.fill(CGRect(x:0,y:0,width:2,height:3))
    let image = try #require(context.makeImage())
    let png = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(png,UTType.png.identifier as CFString,1,nil))
    CGImageDestinationAddImage(destination,image,nil)
    try #require(CGImageDestinationFinalize(destination))
    let pdfData = NSMutableData()
    let consumer = try #require(CGDataConsumer(data:pdfData))
    var mediaBox = CGRect(x:0,y:0,width:200,height:300)
    let pdf = try #require(CGContext(consumer:consumer,mediaBox:&mediaBox,nil))
    pdf.beginPDFPage(nil); pdf.setFillColor(gray:0.5,alpha:1); pdf.fill(mediaBox); pdf.endPDFPage(); pdf.closePDF()
    for (name,type,data) in [("local.png","image/png",png as Data),("local.pdf","application/pdf",pdfData as Data)] {
        let file = Composition.File(id:"selected",filename:name,contentType:type,sha256:CreateProof.sum(data),size:data.count)
        let plan = try DraftFileExport(DraftFileSnapshot(selection(files:[file])),fileID:file.id)
        let verified = try plan.verify(.init(status:200,body:data,fileHeaders:binaryHeaders(file:file,data:data)))
        let rendered = try #require(try await DraftFileRasterPreview.render(verified), "Raster: \(name)")
        #expect(rendered.starts(with:[137,80,78,71,13,10,26,10]) && rendered.count <= 5*1024*1024)
        let thumbnail = try #require(CGImageSourceCreateWithData(rendered as CFData,nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(thumbnail,0,nil) as? [CFString:Any])
        #expect((props[kCGImagePropertyPixelWidth] as? Int ?? .max) <= 1024)
        #expect((props[kCGImagePropertyPixelHeight] as? Int ?? .max) <= 1024)
        #expect(CGImageSourceGetCount(thumbnail) == 1)
    }
    let invalid = Data([137,80,78,71,13,10,26,10])
    let bad = Composition.File(id:"bad",filename:"bad.png",contentType:"image/png",sha256:CreateProof.sum(invalid),size:invalid.count)
    let plan = try DraftFileExport(DraftFileSnapshot(selection(files:[bad])),fileID:bad.id)
    let verified = try plan.verify(.init(status:200,body:invalid,fileHeaders:binaryHeaders(file:bad,data:invalid)))
    #expect(try await DraftFileRasterPreview.render(verified) == nil)
}

@Test func draftFileTransferProtectedLeaseOnlyOwnFile() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appending(path:UUID().uuidString)
    try manager.createDirectory(at:root,withIntermediateDirectories:false)
    defer { try? manager.removeItem(at:root) }
    let plan = try DraftFileExport(DraftFileSnapshot(selection()),fileID:file.id)
    let verified = try plan.verify(.init(status:200,body:fileBytes,fileHeaders:binaryHeaders()))
    let one = try ExportLease(verified,temporary:root)
    let two = try ExportLease(verified,temporary:root)
    #expect(one.url != two.url && one.url.lastPathComponent == file.filename)
    #expect(try Data(contentsOf:one.url) == fileBytes)
    #expect(try manager.attributesOfItem(atPath:one.url.path)[.posixPermissions] as? Int == 0o600)
    one.discard()
    #expect(!manager.fileExists(atPath:one.url.path) && manager.fileExists(atPath:two.url.path))
    two.discard()
    #expect(!manager.fileExists(atPath:two.url.path))
}


@Test @MainActor func draftFileTransferCrossWindowRevocationRemovesOnlyOwnedLease() async throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appending(path:UUID().uuidString)
    try manager.createDirectory(at:root,withIntermediateDirectories:false)
    defer { try? manager.removeItem(at:root) }
    let plan = try DraftFileExport(DraftFileSnapshot(selection()),fileID:file.id)
    let registry = DraftDownloadRegistry()
    var invalidations = 0
    let first = DraftDownloadWindow(plan:plan,origin:origin)
    let separate = DraftDownloadWindow(plan:plan,origin:origin)
    for (key,window) in [("owner-a",first),("owner-b",separate)] {
        registry.register(key,window:window) { invalidations += 1 }
        await window.download(perform:{ _,_ in .init(status:200,body:fileBytes,fileHeaders:binaryHeaders()) },current:{true})
        await window.stage(current:{true},temporary:root)
        #expect(window.phase == .picking)
    }
    let firstCandidate = first.fileURL(current:{true})
    let firstURL = try #require(firstCandidate)
    let separateCandidate = separate.fileURL(current:{true})
    let separateURL = try #require(separateCandidate)
    let next = DraftDownloadWindow(plan:plan,origin:origin)
    registry.register("owner-a",window:next) { invalidations += 1 }
    #expect(invalidations == 1 && first.phase == .closed && first.fileURL(current:{true}) == nil)
    #expect(!manager.fileExists(atPath:firstURL.path) && manager.fileExists(atPath:separateURL.path))
    await next.download(perform:{ _,_ in .init(status:200,body:fileBytes,fileHeaders:binaryHeaders()) },current:{true})
    await next.stage(current:{true},temporary:root)
    let nextCandidate = next.fileURL(current:{true})
    let nextURL = try #require(nextCandidate)
    registry.invalidate("owner-a")
    #expect(invalidations == 2 && next.phase == .closed && next.fileURL(current:{true}) == nil)
    #expect(!manager.fileExists(atPath:nextURL.path) && manager.fileExists(atPath:separateURL.path))
    registry.retire("owner-b",window:separate)
    separate.close()
    #expect(!manager.fileExists(atPath:separateURL.path))
}

private actor DraftTransferSessionFixture {
    var signedIn = false
    var status = 200
    var requests: [URLRequest] = []
    func setStatus(_ value: Int) { status = value }
    func exchange(_ request: URLRequest) -> PREPasswordSession.Reply {
        if request.url?.path == "/api/workspace/session" {
            if request.httpMethod == "POST" {
                signedIn = true
                return .init(status:200,body:Data(#"{"ok":true,"data":{"authenticated":true}}"#.utf8))
            }
            return .init(status:200,body:Data((signedIn ?
                #"{"ok":true,"data":{"authenticated":true,"authMode":"local","authConfigured":true}}"# :
                #"{"ok":true,"data":{"authenticated":false,"authMode":"local","authConfigured":true}}"#).utf8))
        }
        requests.append(request)
        if status != 200 { return .init(status:status,body:Data()) }
        return .init(status:200,body:fileBytes,fileHeaders:binaryHeaders())
    }
}

@Test func draftFileTransferAuthenticatedTransportRetiresAndNeverChangesOrigin() async throws {
    let server = DraftTransferSessionFixture()
    let session = try PREPasswordSession(origin:origin.url,exchange:{ await server.exchange($0) })
    let plan = try DraftFileExport(DraftFileSnapshot(selection()),fileID:file.id)
    let command = DraftTransferRequest.export(plan)
    await #expect(throws:PREPasswordSession.Failure.denied) {
        try await session.draftTransfer(command,expectedOrigin:origin)
    }
    try await session.signIn(username:"synthetic",password:"synthetic")
    let otherOrigin = try SelfHostedOrigin("https://different.synthetic.example")
    await #expect(throws:PREPasswordSession.Failure.invalidOrigin) {
        try await session.draftTransfer(command,expectedOrigin:otherOrigin)
    }
    #expect(await server.requests.isEmpty)
    #expect(try await session.draftTransfer(command,expectedOrigin:origin).body == fileBytes)
    let requests = await server.requests
    #expect(requests.count == 1 && requests.first?.httpBody == plan.body)
    #expect(requests.first?.url == origin.url.appending(path:command.path))
    await server.setStatus(409)
    #expect(try await session.draftTransfer(command,expectedOrigin:origin).status == 409)
    await server.setStatus(401)
    await #expect(throws:PREPasswordSession.Failure.denied) {
        try await session.draftTransfer(command,expectedOrigin:origin)
    }
    #expect(await !session.authenticated)
    await #expect(throws:PREPasswordSession.Failure.denied) {
        try await session.draftTransfer(command,expectedOrigin:origin)
    }
    #expect(await server.requests.count == 3)
}
#endif
