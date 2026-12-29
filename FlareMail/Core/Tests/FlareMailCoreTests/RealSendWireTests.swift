#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import CryptoKit
import Testing
@testable import FlareMailCore

// Synthetic values from the upstream schema-53 staged 35-frame vector, not
// a transport/account fixture. Raw POST digest independently computed from
// UTF-8 JSON, retaining documented order and distinct preview digest.
private let realOp = "real-v1.12345678-1234-4abc-8def-123456789abc"
private let realPreviewSHA = "49822d6c99bfc2eeda2442d915f0a63f1fa0679d0654d44a0dd203ccfa688f4b"
private let realRequestSHA = "ff668e55570abd036345b9c4f2dda696b68cfa2f4d28e4ecde7ac200b4cc2746"
private let realRequest = #"{"ownerUserId":"owner","target":{"entityKind":"draft","id":"d1","folder":"drafts","addressId":"a1","domainId":"zone"},"operationId":"real-v1.12345678-1234-4abc-8def-123456789abc","revision":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","expectedUpdatedAt":"2026-08-10T00:00:00.000Z","bodyRevision":null,"attachmentRevision":1,"attachmentIds":["f1"],"to":[{"name":"李🙂","email":"to@example.test"}],"cc":[],"bcc":[{"name":"","email":"hidden@example.test"}],"confirm":true,"previewSha256":"49822d6c99bfc2eeda2442d915f0a63f1fa0679d0654d44a0dd203ccfa688f4b"}"#
private let realPreview = #"""
{"ok":true,"requestId":"fixture","data":{"preview":{
"version":2,"simulation":false,"entityKind":"draft","folder":"drafts",
"ownerUserId":"owner","operationId":"\#(realOp)","id":"d1","addressId":"a1","domainId":"zone",
"revision":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
"identityRevision":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
"from":{"name":"Ada","email":"ada@example.test"},"to":[{"name":"李🙂","email":"to@example.test"}],
"cc":[],"replyTo":[{"name":"Team","email":"team@example.test"}],"bccCount":1,
"subject":"A/B","text":"e\u0301\r\n内容\n\n署名","messageId":"<\#(realOp)@example.test>",
"inReplyTo":null,"references":null,
"attachments":[{"id":"f1","filename":"附件.bin","contentType":"application/octet-stream","size":2,
"sha256":"06eb7d6a69ee19e5fbdf749018d3d2abfa04bcbd1365db312eb86dc7169389b8"}],
"payloadSha256":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
"objectPinsSha256":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
"previewSha256":"\#(realPreviewSHA)"}}}
"""#
private let available = #"{"ok":true,"requestId":"fixture","data":{"version":2,"action":"real-send","simulation":false,"available":true}}"#
private let realBlind = [Composition.Person(email:"hidden@example.test")]
private let realFile = Composition.File(id:"f1",filename:"附件.bin",contentType:"application/octet-stream",
    sha256:"06eb7d6a69ee19e5fbdf749018d3d2abfa04bcbd1365db312eb86dc7169389b8",size:2)
private let realOrigin = try! SelfHostedOrigin("https://synthetic-send.invalid:9443")
private let realGeneration = UUID()
private func realDraft(id: String = "d1", owner: String = "owner", body: String = " \u{feff}e\u{301}\r\n内容 \n", subject: String = " A/B ",
                       hasBcc: Bool? = true, to: [Composition.Person]? = [.init(name:"李🙂",email:"to@example.test")],
                       cc: [Composition.Person]? = [], files: [Composition.File] = [realFile],
                       revision: String = String(repeating:"a",count:64), attachmentRevision: Int = 1,
                       address: String = "a1", receiving: Bool = true, archived: String? = nil,
                       updated: String = "2026-08-10T00:00:00.000Z") -> Composition.Selection {
    let from = Composition.Identity(addressId:address,domainId:"zone",name:"Ada",email:"ada@example.test",canSend:true,canReceive:false)
    let reply = Composition.Identity(addressId:"a2",domainId:"zone",name:"Team",email:"team@example.test",canSend:false,canReceive:receiving)
    return .init(version:1,target:.init(entityKind:"draft",id:id,folder:"drafts",addressId:address,domainId:"zone"),
        ownerUserId:owner,revision:revision,archivedAt:archived,updatedAt:updated,bodyRevision:nil,attachmentRevision:attachmentRevision,
        subject:subject,body:body,options:[from,reply],from:from,to:to,cc:cc,replyTo:[.init(name:"Team",email:"team@example.test")],
        hasBcc:hasBcc,attachments:files)
}
private func realCommand(_ draft: Composition.Selection = realDraft(), bcc: [Composition.Person] = realBlind,
                         operation: String = realOp) throws -> RealSendCommand {
    try .init(selection:draft,origin:realOrigin,generation:realGeneration,capability:capability(),bcc:bcc,operation:operation)
}
private func capability(origin: SelfHostedOrigin = realOrigin, owner: String = "owner", generation: UUID = realGeneration) throws -> RealSendCapability {
    try RealSendCapability.Probe(origin:origin,owner:owner,generation:generation).checked(.init(status:200,body:Data(available.utf8)),currentGeneration:generation)
}
private func receiptJSON(_ p: RealSendProof, outcome: String = "accepted", claimed: Bool = true, handoff: Bool = true,
                         observed: Bool = true, reason: String? = nil, status: Int? = 202,
                         provider: String? = "12345678-1234-4123-8abc-123456789abc") throws -> Data {
    let t = "2026-08-10T00:00:00.001Z"
    let row: [String:Any] = ["version":2,"action":"real-send","simulation":false,"entityKind":"draft","folder":"drafts",
        "ownerUserId":p.owner,"id":p.draftID,"messageId":claimed ? p.draftID as Any : NSNull(),"operationId":p.operation,
        "requestSha256":p.hash,"previewSha256":p.previewHash,"outcome":outcome,"reservedAt":t,
        "claimedAt":claimed ? t as Any : NSNull(),"draftConsumed":claimed,"handoffObserved":handoff,
        "observedAt":observed ? "2026-08-10T00:00:00.003Z" as Any : NSNull(),"reason":reason as Any? ?? NSNull(),
        "remoteStatus":status as Any? ?? NSNull(),"providerMessageId":provider as Any? ?? NSNull(),"retryAllowed":false]
    return try JSONSerialization.data(withJSONObject:["ok":true,"requestId":"fixture","data":["operation":row]],options:[.sortedKeys])
}
private func editJSON(_ bytes: Data, member: String, _ update: (inout [String:Any])->Void) throws -> Data {
    var root = try #require(JSONSerialization.jsonObject(with:bytes) as? [String:Any])
    var data = try #require(root["data"] as? [String:Any]); var row = try #require(data[member] as? [String:Any])
    update(&row); data[member] = row; root["data"] = data
    return try JSONSerialization.data(withJSONObject:root,options:[.withoutEscapingSlashes,.sortedKeys])
}
// Independent preview vector recomputation used only to show a matching
// digest cannot make an unsafe body, recipient or thread acceptable.
private func redigest(_ row: [String:Any], blind: [Composition.Person] = realBlind) -> String {
    func role(_ name: String) -> [String?] {
        let entries = row[name] as! [[String:String]]
        return [String(entries.count)] + entries.flatMap { [$0["name"],$0["email"]] }
    }
    let from = row["from"] as! [String:String], files = row["attachments"] as! [[String:Any]]
    var fields: [String?] = ["flaremail-confirmed-real-v2",row["ownerUserId"] as? String,row["operationId"] as? String,
        "draft",row["id"] as? String,"drafts",row["addressId"] as? String,row["domainId"] as? String,
        row["revision"] as? String,row["identityRevision"] as? String,from["name"],from["email"]]
    fields += role("to") + role("cc") + [String(blind.count)] + blind.flatMap { [$0.name,$0.email] } + role("replyTo")
    fields += [row["subject"] as? String,row["text"] as? String,row["messageId"] as? String,row["inReplyTo"] as? String,row["references"] as? String,String(files.count)]
    for f in files { fields += [f["id"] as? String,f["filename"] as? String,f["contentType"] as? String,String(f["size"] as! Int),f["sha256"] as? String] }
    fields += [row["payloadSha256"] as? String,row["objectPinsSha256"] as? String]
    let data = fields.reduce(into:Data()) { buffer, field in
        let value = field.map { "\($0.utf8.count):\($0)" } ?? "-:"
        buffer.append(contentsOf:value.utf8)
    }
    return SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
}

@Test func realSendCapabilityRequiresExactScopedEnvelope() throws {
    let probe = try RealSendCapability.Probe(origin:realOrigin,owner:"owner",generation:realGeneration)
    let request = try probe.request()
    #expect(request.httpMethod == "GET" && request.httpBody == nil)
    #expect(request.url?.absoluteString == "https://synthetic-send.invalid:9443/api/workspace/composition/v2/send/preflight")
    _ = try probe.checked(.init(status:200,body:Data(available.utf8)),currentGeneration:realGeneration)
    for status in [401,403,404,409,503] {
        #expect(throws:(any Error).self) { try probe.checked(.init(status:status,body:Data(available.utf8)),currentGeneration:realGeneration) }
    }
    #expect(throws:(any Error).self) { try probe.checked(.init(status:200,body:Data(available.utf8)),currentGeneration:UUID()) }
    for (from,to) in [(#""version":2"#,#""version":true"#),(#""simulation":false"#,#""simulation":true"#),
                     (#""available":true"#,#""available":false"#),(#""available":true"#,#""available":1"#),
                     (#""available":true"#,#""available":true,"extra":false"#),("real-send","send"),
                     (#""available":true"#,#""available":false,"avail\u0061ble":true"#)] {
        let bytes = Data(available.replacingOccurrences(of:from,with:to).utf8)
        #expect(throws:(any Error).self) { try probe.checked(.init(status:200,body:bytes),currentGeneration:realGeneration) }
    }
}

@Test @MainActor func realSendGoldenRequestOneLiveHandoffAndMinimalProof() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:dir) }
    let store = try RealSendStore(origin:realOrigin,owner:"owner",root:dir), draft = realDraft()
    let command = try store.prepare(selection:draft,generation:realGeneration,capability:capability(),bcc:realBlind,operation:realOp)
    let preflight = try command.request()
    #expect(preflight.httpMethod == "POST" && preflight.httpBody == command.preflight)
    #expect(preflight.url?.path == "/api/workspace/composition/v2/send/preflight")
    #expect(preflight.value(forHTTPHeaderField:"Origin") == realOrigin.url.absoluteString)
    #expect(Set(try checkedWireObject(command.preflight).keys) == ["ownerUserId","target","operationId","revision","expectedUpdatedAt","bodyRevision","attachmentRevision","attachmentIds","to","cc","bcc"])
    let review = try command.review(Data(realPreview.utf8))
    #expect(review.proof.previewHash == realPreviewSHA && review.proof.hash == realRequestSHA)
    #expect(review.to == draft.to && review.cc == draft.cc && review.bcc == realBlind && review.attachments == [realFile])
    #expect(review.text.utf8.elementsEqual("e\u{301}\r\n内容\n\n署名".utf8))
    #expect(try store.pending() == nil) // cancelling the review creates no claim
    let handoff = try store.reserve(review,currentSelection:draft,generation:realGeneration,bcc:realBlind)
    let request = try handoff.take(currentSelection:draft,generation:realGeneration,bcc:realBlind)
    #expect(request.httpBody == Data(realRequest.utf8))
    #expect(request.httpMethod == "POST" && request.url?.path == "/api/workspace/composition/v2/send")
    #expect(request.url?.query == nil && request.value(forHTTPHeaderField:"Cookie") == nil && request.value(forHTTPHeaderField:"Idempotency-Key") == nil)
    #expect(CreateProof.sum(try #require(request.httpBody)) == realRequestSHA)
    #expect(throws:(any Error).self) { try handoff.take(currentSelection:draft,generation:realGeneration,bcc:realBlind) }
    #expect(throws:(any Error).self) { try store.reserve(review,currentSelection:draft,generation:realGeneration,bcc:realBlind) }
    let pending = try store.pending()
    let files = try FileManager.default.contentsOfDirectory(at:dir.appending(path:RealSendProof.namespace),includingPropertiesForKeys:nil)
    #expect(files.count == 1)
    let marker = try #require(files.first)
    let record = try Data(contentsOf:marker)
    #expect(try RealSendProof.decodeStored(record) == pending)
    #expect(try RealSendProof.decodeStored(record) == review.proof)
    #expect(Set(try checkedWireObject(record).keys) == ["scope","operation","hash","draftID","previewHash","owner","addressID","domainID"])
    for unsafe in ["hidden@example.test","to@example.test","A/B","署名","附件.bin","payloadSha256","providerMessageId","confirmation"] {
        #expect(!String(decoding:record,as:UTF8.self).contains(unsafe))
    }
    for extra in [#""bcc":[],"#,#""operation":"wrong","#,#""preview\u0048ash":"wrong","#] {
        #expect(throws:(any Error).self) { try RealSendProof.decodeStored(Data(("{"+extra).utf8)+record.dropFirst()) }
    }
    let fresh = try RealSendStore(origin:realOrigin,owner:"owner",root:dir)
    let recovery = try fresh.lookup()
    let lookup = try #require(recovery)
    #expect(lookup.httpMethod == "GET" && lookup.httpBody == nil)
    #expect(lookup.url?.absoluteString == "https://synthetic-send.invalid:9443/api/workspace/composition/v2/send?entityKind=draft&folder=drafts&id=d1")
    #expect(lookup.value(forHTTPHeaderField:"X-Composition-Operation-Id") == realOp)
    #expect(lookup.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == realRequestSHA)
}

@Test func realSendRejectsInvalidSelectionsAndExplicitRoles() throws {
    for draft in [realDraft(body:" "),realDraft(subject:"\r"),realDraft(hasBcc:nil),realDraft(hasBcc:false),realDraft(to:nil),realDraft(to:[]),
                  realDraft(cc:nil),realDraft(files:[realFile,realFile]),realDraft(attachmentRevision:-1),realDraft(receiving:false),
                  realDraft(archived:"2026-08-10T00:00:00Z"),realDraft(id:"email:other"),realDraft(address:"K"),
                  realDraft(subject:String(repeating:"信",count:333)),realDraft(body:String(repeating:"x",count:1_048_577))] {
        #expect(throws:(any Error).self) { try realCommand(draft) }
    }
    for bcc: [Composition.Person] in [[],[.init(email:"to@example.test")],[.init(email:"Upper@example.test")],
                                    Array(repeating:realBlind[0],count:51),[.init(name:"Fake\r\nTo:",email:"hidden@example.test")]] {
        #expect(throws:(any Error).self) { try realCommand(bcc:bcc) }
    }
    for invalid in [realOp.uppercased(),"confirmed-v1."+String(realOp.dropFirst(8)),realOp+"\n",realOp.replacingOccurrences(of:"4abc",with:"5abc")] {
        #expect(throws:(any Error).self) { try realCommand(operation:invalid) }
    }
    #expect(throws:(any Error).self) { try realCommand(bcc:[.init(email:"other@example.test")]).review(Data(realPreview.utf8)) }
}

@Test func realSendStrictPreviewAndDigestCannotOverrideExpectedFields() throws {
    let command = try realCommand()
    let raw = Data(realPreview.utf8)
    let corruptions = [(#""version":2"#,#""version":true"#),(#""version":2"#,#""version":2.0"#),
        (#""simulation":false"#,#""simulation":true"#),(#""ok":true"#,#""ok":1"#),
        (#""bccCount":1"#,#""bccCount":true"#),(#""bccCount":1"#,#""bccCount":1,"bcc":[]"#),
        (#""name":"Ada"#,#""name":"Ada","na\u006de":"Ada"#), (#""size":2"#,#""size":2,"extra":0"#),
        ("owner\"","foreign\""),("a1\"","a2\""),("zone","other"),("d1\"","d2\""),("drafts","inbox"),
        ("附件.bin","附件.txt"),("to@example.test","other@example.test"),("Team","Alias"),("bbbbbbbb","cccccccc"),
        ("cccccccc","eeeeeeee"),("dddddddd","eeeeeeee"),(realPreviewSHA,realRequestSHA),(realOp,realOp.uppercased())]
    for (from,to) in corruptions {
        let bytes = Data(realPreview.replacingOccurrences(of:from,with:to).utf8)
        #expect(bytes != raw)
        #expect(throws:(any Error).self) { try command.review(bytes) }
    }
    #expect(throws:(any Error).self) { try command.review(Data([0xef,0xbb,0xbf])+raw) }
    let marked = Data(realPreview.replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#).utf8)
    #expect(throws:(any Error).self) { try command.review(marked) }
    let trailing = Data(realPreview.replacingOccurrences(of:realPreviewSHA+"\"}}}",with:realPreviewSHA+"\",}}}").utf8)
    #expect(trailing != raw)
    #expect(throws:(any Error).self) { try command.review(trailing) }
    let edits: [(inout [String:Any])->Void] = [
        { $0["text"] = "é\r\n内容\n\n署名" }, { $0["text"] = "e\u{301}\r\n内容\n\n 署名" },
        { $0["to"] = [["name":"李🙂","email":"foreign@example.test"]] }, { $0["subject"] = "Other" },
        { $0["inReplyTo"] = "<parent@example.test>" }, { $0["references"] = "<parent@example.test>" },
        { $0["inReplyTo"] = "<parent@example.test>"; $0["references"] = "<parent@example.test> <other@example.test>" },
        { $0["inReplyTo"] = "<parent@example.test>"; $0["references"] = "<parent@example.test> <parent@example.test>" },
        { $0["inReplyTo"] = "<Mixed@example.test>"; $0["references"] = "<Mixed@example.test>" },
        { $0["inReplyTo"] = "<\(realOp)@example.test>"; $0["references"] = "<\(realOp)@example.test>" }]
    for edit in edits {
        let changed = try editJSON(raw,member:"preview") { row in edit(&row); row["previewSha256"] = redigest(row) }
        #expect(throws:(any Error).self) { try command.review(changed) }
    }
    let thread = try editJSON(raw,member:"preview") { row in
        row["inReplyTo"] = "<parent@example.test>"; row["references"] = "<earlier@example.test> <parent@example.test>"
        row["previewSha256"] = redigest(row)
    }
    let verified = try command.review(thread)
    #expect(verified.inReplyTo == "<parent@example.test>" && verified.references == "<earlier@example.test> <parent@example.test>")
    let noBlind = realDraft(hasBcc:false,cc:[.init(name:"Copy",email:"copy@example.test")])
    let visible = try editJSON(raw,member:"preview") { row in
        row["cc"] = [["name":"Copy","email":"copy@example.test"]]; row["bccCount"] = 0
        row["previewSha256"] = redigest(row,blind:[])
    }
    let visibleReview = try realCommand(noBlind,bcc:[]).review(visible)
    #expect(visibleReview.bcc.isEmpty && visibleReview.cc == noBlind.cc)
    let changedCC = try editJSON(visible,member:"preview") { row in
        row["cc"] = [["name":"Other","email":"other@example.test"]]; row["previewSha256"] = redigest(row,blind:[])
    }
    #expect(throws:(any Error).self) { try realCommand(noBlind,bcc:[]).review(changedCC) }
}

@Test func realSendReceiptsRequireExactLifecycleAndResultEvidence() throws {
    let proof = try realCommand().review(Data(realPreview.utf8)).proof
    let accepted = try proof.receipt(receiptJSON(proof))
    #expect(accepted.outcome == .accepted && accepted.draftConsumed && accepted.handoffObserved && accepted.remoteStatus == 202 && !accepted.retryAllowed)
    for status in [200,201,202] { #expect(try proof.receipt(receiptJSON(proof,status:status)).outcome == .accepted) }
    for (claimed,handoff) in [(false,false),(true,false),(true,true)] {
        let result = try proof.receipt(receiptJSON(proof,outcome:"unknown",claimed:claimed,handoff:handoff,observed:false,status:nil,provider:nil))
        #expect(result.outcome == .unknown && result.draftConsumed == claimed && result.handoffObserved == handoff && result.observedAt == nil && !result.retryAllowed)
    }
    for reason in ["already_attempted","timeout","interrupted","transport","provider_response"] {
        #expect(try proof.receipt(receiptJSON(proof,outcome:"unknown",reason:reason,status:503,provider:nil)).outcome == .unknown)
    }
    for reason in ["invalid_attachment","missing_required_field","invalid_parameter","missing_required_parameter"] {
        #expect(try proof.receipt(receiptJSON(proof,outcome:"rejected",reason:reason,status:422,provider:nil)).outcome == .rejected)
    }
    for reason in ["claim_mismatch","configuration","cancelled","already_used"] {
        #expect(try proof.receipt(receiptJSON(proof,outcome:"stopped",reason:reason,status:nil,provider:nil)).outcome == .stopped)
    }
    let invalid: [(String,Any)] = [("version",1),("simulation",true),("action","send"),("ownerUserId","alien"),("folder","sent"),
        ("id","other"),("messageId","other"),("operationId",realOp.uppercased()),("requestSha256",realPreviewSHA),("previewSha256",realRequestSHA),
        ("retryAllowed",true),("retryAllowed",0),("remoteStatus",true),("remoteStatus",204),("providerMessageId","not-uuid"),
        ("providerMessageId","12345678-1234-4123-0abc-123456789abc"),("draftConsumed",false),("handoffObserved",false),
        ("claimedAt",NSNull()),("claimedAt","2026-08-10T00:00:00.002Z"),("observedAt",NSNull()),("observedAt","2026-08-10T00:00:00.000Z"),
        ("reservedAt","2026-02-31T00:00:00.001Z"),("reservedAt","2026-08-10T00:00:00.001+00:00"),
        ("outcome","delivered"),("outcome","unknown"),("reason","provider_response"),("extra",NSNull())]
    for (key,value) in invalid {
        let changed = try editJSON(receiptJSON(proof),member:"operation") { $0[key] = value }
        #expect(throws:(any Error).self) { try proof.receipt(changed) }
    }
    for bad in [try receiptJSON(proof,outcome:"unknown",claimed:false,handoff:true,observed:false,status:nil,provider:nil),
                try receiptJSON(proof,outcome:"unknown",reason:"invented",status:nil,provider:nil),
                try receiptJSON(proof,outcome:"rejected",reason:"invalid_parameter",status:400,provider:nil),
                try receiptJSON(proof,outcome:"stopped",reason:"cancelled",status:503,provider:nil),
                try receiptJSON(proof,outcome:"unknown",observed:false,reason:"transport",status:nil,provider:nil)] {
        #expect(throws:(any Error).self) { try proof.receipt(bad) }
    }
}

@Test @MainActor func realSendStoreFreezesOnUnknownAndRetiresOnlyExactTerminalReceipt() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:dir) }
    let draft = realDraft(), store = try RealSendStore(origin:realOrigin,owner:"owner",root:dir), cap = try capability()
    let review = try store.prepare(selection:draft,generation:realGeneration,capability:cap,bcc:realBlind,operation:realOp).review(Data(realPreview.utf8))
    for stale in [realDraft(body:" \u{feff}é\r\n内容 \n"),realDraft(subject:"Updated"),realDraft(attachmentRevision:2),realDraft(id:"other"),
                  realDraft(updated:"2026-08-10T00:00:00.001Z"),realDraft(revision:String(repeating:"b",count:64))] {
        #expect(throws:(any Error).self) { try store.reserve(review,currentSelection:stale,generation:realGeneration,bcc:realBlind) }
    }
    #expect(throws:(any Error).self) { try store.reserve(review,currentSelection:draft,generation:UUID(),bcc:realBlind) }
    #expect(throws:(any Error).self) { try store.reserve(review,currentSelection:draft,generation:realGeneration,bcc:[.init(email:"other@example.test")]) }
    #expect(try store.pending() == nil)
    let otherOrigin = try SelfHostedOrigin("https://other.invalid"), other = try RealSendStore(origin:otherOrigin,owner:"owner",root:dir)
    let foreign = try RealSendStore(origin:realOrigin,owner:"foreign",root:dir)
    #expect(throws:(any Error).self) { try other.reserve(review,currentSelection:draft,generation:realGeneration,bcc:realBlind) }
    #expect(throws:(any Error).self) { try foreign.reserve(review,currentSelection:draft,generation:realGeneration,bcc:realBlind) }
    #expect(throws:(any Error).self) { try store.prepare(selection:draft,generation:UUID(),capability:cap,bcc:realBlind) }
    #expect(throws:(any Error).self) { try store.prepare(selection:draft,generation:realGeneration,capability:capability(origin:otherOrigin),bcc:realBlind) }
    let live = try store.reserve(review,currentSelection:draft,generation:realGeneration,bcc:realBlind)
    // Simulate a session change/cancellation before dispatch. Burn the live
    // request permanently; relaunch can only GET, even if nothing committed.
    #expect(throws:(any Error).self) { try live.take(currentSelection:draft,generation:UUID(),bcc:realBlind) }
    #expect(throws:(any Error).self) { try live.take(currentSelection:draft,generation:realGeneration,bcc:realBlind) }
    let fresh = try RealSendStore(origin:realOrigin,owner:"owner",root:dir), proof = review.proof
    #expect(try fresh.pending() == proof)
    #expect(try other.pending() == nil && foreign.pending() == nil)
    #expect(throws:(any Error).self) { try fresh.prepare(selection:draft,generation:realGeneration,capability:cap,bcc:realBlind) }
    #expect(throws:(any Error).self) { try fresh.prepare(selection:realDraft(id:"another"),generation:realGeneration,capability:cap,bcc:realBlind) }
    for status in [400,401,403,404,409,410,429,503] {
        #expect(try fresh.observe(proof,reply:.init(status:status,body:Data())) == .unconfirmed)
        #expect(try fresh.pending() == proof)
    }
    #expect(throws:(any Error).self) { try fresh.observe(proof,reply:.init(status:200,body:Data("{}".utf8))) }
    #expect(throws:(any Error).self) { try other.observe(proof,reply:.init(status:200,body:receiptJSON(proof))) }
    let unknown = try receiptJSON(proof,outcome:"unknown",claimed:false,handoff:false,observed:false,status:nil,provider:nil)
    #expect(try fresh.observe(proof,reply:.init(status:200,body:unknown)) == .receipt(proof.receipt(unknown)))
    #expect(try fresh.pending() == proof)
    let terminal = try receiptJSON(proof)
    #expect(try fresh.observe(proof,reply:.init(status:200,body:terminal)) == .receipt(proof.receipt(terminal)))
    #expect(try fresh.pending() == nil && fresh.lookup() == nil)
    let storedIndices = try FileManager.default.contentsOfDirectory(at:dir.appending(path:RealSendProof.namespace),includingPropertiesForKeys:nil)
    #expect(storedIndices.count == 2)
    for index in storedIndices { #expect(try RealSendProof.decodeStored(Data(contentsOf:index)) == proof) }
    let history = try fresh.lookupCompleted(draftID:draft.reference)
    let completed = try #require(history)
    #expect(completed.httpMethod == "GET" && completed.httpBody == nil)
    #expect(completed.value(forHTTPHeaderField:"X-Composition-Operation-Id") == proof.operation)
    #expect(completed.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == proof.hash)
    #expect(try fresh.lookupCompleted(draftID:"unrelated") == nil && other.lookupCompleted(draftID:draft.reference) == nil)
    #expect(try fresh.observeCompleted(draftID:draft.reference,reply:.init(status:200,body:terminal)) == .receipt(proof.receipt(terminal)))
    #expect(try fresh.observeCompleted(draftID:draft.reference,reply:.init(status:404,body:Data())) == .unconfirmed)
    #expect(throws:(any Error).self) { try fresh.observeCompleted(draftID:draft.reference,reply:.init(status:200,body:unknown)) }
    #expect(throws:(any Error).self) { try fresh.observeCompleted(draftID:"unrelated",reply:.init(status:200,body:terminal)) }
    #expect(throws:(any Error).self) { try fresh.reserve(review,currentSelection:draft,generation:realGeneration,bcc:realBlind) }
    #expect(throws:(any Error).self) { try fresh.prepare(selection:draft,generation:realGeneration,capability:cap,bcc:realBlind) }
    #expect(throws:(any Error).self) { try fresh.prepare(selection:realDraft(id:"another"),generation:realGeneration,capability:cap,bcc:realBlind,operation:realOp) }
    _ = try fresh.prepare(selection:realDraft(id:"another"),generation:realGeneration,capability:cap,bcc:realBlind)
}

@Test @MainActor func realSendLiveHandoffBurnsOnLateFieldOrBlindCopyDrift() throws {
    for index in 0..<2 {
        let dir = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let store = try RealSendStore(origin:realOrigin,owner:"owner",root:dir), draft = realDraft(), cap = try capability()
        let review = try store.prepare(selection:draft,generation:realGeneration,capability:cap,bcc:realBlind,operation:realOp).review(Data(realPreview.utf8))
        let live = try store.reserve(review,currentSelection:draft,generation:realGeneration,bcc:realBlind)
        let current = index == 0 ? realDraft(body:" \u{feff}é\r\n内容 \n") : draft
        let blind = index == 1 ? [Composition.Person(email:"other@example.test")] : realBlind
        #expect(throws:(any Error).self) { try live.take(currentSelection:current,generation:realGeneration,bcc:blind) }
        #expect(throws:(any Error).self) { try live.take(currentSelection:draft,generation:realGeneration,bcc:realBlind) }
        #expect(try store.pending() == review.proof)
    }
    // Swift equality canonically equates K and ASCII K; protocol IDs do not.
    #expect(!RealSendWire.matches(realDraft(id:"K"),realDraft(id:"K")))
}

@Test @MainActor func realSendCorruptedOrCopiedReservationCannotBeClearedOrRetried() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:dir) }
    let store = try RealSendStore(origin:realOrigin,owner:"owner",root:dir), draft = realDraft(), cap = try capability()
    let review = try store.prepare(selection:draft,generation:realGeneration,capability:cap,bcc:realBlind,operation:realOp).review(Data(realPreview.utf8))
    _ = try store.reserve(review,currentSelection:draft,generation:realGeneration,bcc:realBlind)
    let files = try FileManager.default.contentsOfDirectory(at:dir.appending(path:RealSendProof.namespace),includingPropertiesForKeys:nil)
    let marker = try #require(files.first)
    let proof = review.proof
    let copied = RealSendProof(scope:String(repeating:"f",count:64),operation:proof.operation,hash:proof.hash,draftID:proof.draftID,
                               previewHash:proof.previewHash,owner:proof.owner,addressID:proof.addressID,domainID:proof.domainID)
    for invalid in [try JSONEncoder().encode(copied),Data(#"{"operation":"torn"}"#.utf8)] {
        // Deliberate local test-only corruption; production never mutates proof files.
        try invalid.write(to:marker)
        #expect(throws:(any Error).self) { try store.pending() }
        #expect(throws:(any Error).self) { try store.lookup() }
        #expect(throws:(any Error).self) { try store.prepare(selection:draft,generation:realGeneration,capability:cap,bcc:realBlind) }
        #expect(throws:(any Error).self) { try store.reserve(review,currentSelection:draft,generation:realGeneration,bcc:realBlind) }
        #expect(try Data(contentsOf:marker) == invalid)
    }
}
#endif
