#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private typealias Recovery = FailedDraftFileRecovery
private typealias Object = [String:Any]
private let origin = try! SelfHostedOrigin("https://failed-file-recovery.invalid:9443")
private let foreign = try! SelfHostedOrigin("https://foreign-recovery.invalid")
private let owner = "synthetic-owner"
private let draft = "draft-1:current"
private let address = "address", domain = "domain"
private let previous = "2026-12-28T23:59:59.000Z"
private let revision = "fr1."+String(repeating:"a",count:64)
private let nextRevision = "fr1."+String(repeating:"b",count:64)
private let row = UUID(), page = UUID(), generation = UUID(), grant = UUID()
private let fixtureBodyID = "body-revision-1"

private func json(_ value: Object) throws -> Data {
    try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys,.withoutEscapingSlashes])
}
private func directory(user: String = owner, enabled: Bool = true, active: Bool = true, canSend: Bool = true) throws -> Data {
    try json(["ok":true,"requestId":"synthetic","data":[
        "domains":[["id":domain,"domain_name":"example.test","owner_user_id":user,"enabled":enabled ? 1 : 0]],
        "addresses":[["id":address,"email":"owner@example.test","domain_id":domain,"owner_user_id":user,
                      "receive_enabled":1,"routing_state":"active","send_enabled":canSend ? 1 : 0,
                      "lifecycle_status":active ? "active" : "retiring","deleted_at":NSNull()]]
    ]])
}
private func source(id: String = draft, user: String = owner, folder: String = "drafts", kind: String = "draft",
                    selectedAddress: String = address, selectedDomain: String = domain, archived: String? = nil,
                    at: String = previous, rowToken: UUID = row, pageToken: UUID = page) -> Composition.Source {
    .init(target:.init(entityKind:kind,id:id,folder:folder,addressId:selectedAddress,domainId:selectedDomain),owner:user,
          option:.init(kind:.address,name:"owner@example.test",key:selectedAddress,owner:user,domainID:selectedDomain),
          subject:"Never send synthetic subject",date:at,archive:archived,messageID:nil,token:rowToken,page:pageToken)
}
private func scoped(service: SelfHostedOrigin = origin, schema: Int = 56, connection: UUID = generation, editGrant: UUID = grant,
                    selected: Composition.Source = source(), rawDirectory: Data? = nil) throws -> Recovery.Scope {
    try .init(origin:service,schemaVersion:schema,generation:connection,grant:editGrant,
              source:selected,directoryBytes:rawDirectory ?? directory())
}
private func file(_ id: String, name: String = "报告.txt", mime: String = "text/plain", size: Int = 18) -> Object {
    ["id":id,"filename":name,"contentType":mime,"size":size]
}
private func failedData(scope: Recovery.Scope, rev: String = revision, time: String = previous,
                        body: Any = fixtureBodyID, counter: Int = 3, ready: Int = 1,
                        rows: [Object] = [file("failed-1"),file("failed-2",name:"second.png",mime:"image/png",size:100),
                                          file("failed-3",name:"third.pdf",mime:"application/pdf",size:200)],
                        status: String = "failed") -> Object {
    ["version":1,"ownerUserId":scope.owner,"target":scope.target.fields,"schemaVersion":scope.schemaVersion,"revision":rev,
     "updatedAt":time,"bodyRevision":body,"attachmentRevision":counter,"readyCount":ready,"failed":rows,"status":status]
}
private func reply(_ data: Object,status: Int = 200) throws -> PREPasswordSession.Reply {
    .init(status:status,body:try json(["ok":true,"requestId":"synthetic-request","data":data]))
}
private func nowText() -> String {
    let format = ISO8601DateFormatter();format.formatOptions.insert(.withFractionalSeconds)
    return format.string(from:Date())
}
private func receipt(_ proof: Recovery.Proof,time: String) -> Object {
    ["version":1,"outcome":"committed","ownerUserId":proof.owner,"entityKind":"draft","folder":"drafts","id":proof.draftID,
     "operationId":proof.operation,"requestSha256":proof.hash,"action":"remove","attachmentId":proof.attachmentID,
     "updatedAt":time,"bodyRevision":proof.bodyRevision.isEmpty ? NSNull() : proof.bodyRevision as Any,
     "attachmentRevision":proof.counter+1,"expiresAt":Int(proof.operation.prefix(10))!+86400]
}
@MainActor private func rejected(_ body: () throws -> Void, sourceLocation: SourceLocation = #_sourceLocation) {
    do { try body();Issue.record("Expected fail-closed recovery evidence",sourceLocation:sourceLocation) }
    catch {}
}

@Test @MainActor func failedDraftRecoveryScopeAndReadOnlyExactRequest() throws {
    for schema in 53...56 {
        let scope = try scoped(schema:schema), query = Recovery.SelectionQuery(scope:scope)
        let request = try query.request(), url = try #require(request.url)
        #expect(url.absoluteString == "https://failed-file-recovery.invalid:9443/api/workspace/composition/v1/attachments/recovery/selection")
        #expect(request.httpMethod == "POST" && request.cachePolicy == .reloadIgnoringLocalCacheData)
        #expect(request.value(forHTTPHeaderField:"Origin") == origin.url.absoluteString)
        #expect(request.value(forHTTPHeaderField:"Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField:"Accept") == "application/json" && request.value(forHTTPHeaderField:"Cache-Control") == "no-store")
        let headers = Set((request.allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() })
        #expect(headers == ["accept","cache-control","content-type","origin"])
        let body = try strictWireObject(try #require(request.httpBody),limit:8192)
        #expect(Set(body.keys) == ["ownerUserId","target"])
        #expect(body["ownerUserId"] as? String == owner)
        #expect(body["target"] as? [String:String] == scope.target.fields)
        let evidence = try query.checked(reply(failedData(scope:scope)),current:scope)
        #expect(evidence.status == .failed && evidence.readyCount == 1 && evidence.failed.count == 3)
    }
    for schema in [0,42,52,57,100] { rejected { _ = try scoped(schema:schema) } }
    for bad in [source(id:"email:managed"),source(id:"."),source(id:".."),source(id:String(repeating:"a",count:129)),
                source(id:"escaped/target"),source(user:"foreign"),source(folder:"inbox",kind:"message"),
                source(selectedAddress:"other"),source(selectedDomain:"other"),source(archived:previous),source(at:"invalid")] {
        rejected { _ = try scoped(selected:bad) }
    }
    var created = source()
    created.createdBinding = .init(window:UUID(),generation:generation,grant:grant,receiptID:draft)
    rejected { _ = try scoped(selected:created) }
    let directories = [try directory(user:"other"),try directory(enabled:false),try directory(active:false),
                       try directory(canSend:false),try directory(user:"\u{FEFF}"+owner),Data([0xef,0xbb,0xbf])+(try directory()),Data("{}".utf8)]
    for bad in directories { rejected { _ = try scoped(rawDirectory:bad) } }

    let scope = try scoped(),query = Recovery.SelectionQuery(scope:scope),response = try reply(failedData(scope:scope))
    for changed in [try scoped(service:foreign),try scoped(schema:55),try scoped(connection:UUID()),try scoped(editGrant:UUID()),
                    try scoped(selected:source(rowToken:UUID())),try scoped(selected:source(pageToken:UUID())),try scoped(selected:source(at:nowText()))] {
        rejected { _ = try query.checked(response,current:changed) }
    }
}

@Test @MainActor func failedDraftRecoveryStrictMetadataAndNoUploadingChoices() throws {
    let scope = try scoped(), q = Recovery.SelectionQuery(scope:scope)
    func check(_ data: Object) throws -> Recovery.Selection { try q.checked(reply(data),current:scope) }
    for status in ["clear","uploading"] {
        let clean = try check(failedData(scope:scope,ready:2,rows:[],status:status))
        #expect(clean.status.rawValue == status && clean.failed.isEmpty)
        rejected { _ = try clean.review(attachmentID:"failed-1",current:scope) }
    }
    let zero = try check(failedData(scope:scope,ready:0,rows:[file("zero",size:0)],status:"failed"))
    #expect(zero.failed.first?.size == 0)
    var variants: [Object] = []
    let base = failedData(scope:scope)
    for key in base.keys { var d = base;d[key] = nil;variants.append(d) }
    for (key,value) in [
        ("version",true as Any),("version",2),("version","1"),("ownerUserId","foreign"),("ownerUserId","\u{FEFF}"+owner),
        ("schemaVersion",55),("schemaVersion",56.5),("revision","fr1.bad"),("revision",revision.uppercased()),("revision",String(repeating:"a",count:64)),
        ("updatedAt","2000-01-01T00:00:00Z"),("bodyRevision","email:bad"),("bodyRevision","."),("bodyRevision",false),
        ("attachmentRevision",true),("attachmentRevision",-1),("attachmentRevision",9_007_199_254_740_991),
        ("readyCount",-1),("readyCount",true),("readyCount",8),("readyCount",11),("status","uploading"),("status","clear"),
        ("status","unknown"),("status","Failed"),("body","raw private data"),("bcc","secret"),("r2Key","private")
    ] { var d = base;d[key] = value;variants.append(d) }
    for key in scope.target.fields.keys {
        var target = scope.target.fields;target[key] = "different"
        var value = base;value["target"] = target;variants.append(value)
    }
    var target = scope.target.fields;target["extra"] = "secret"
    var extraTarget = base;extraTarget["target"] = target;variants.append(extraTarget)
    for files in [
        [file("same"),file("same",name:"different.txt")], [file("email:inbound")], [file(".")], [file("..")],
        [file("bad id")],[file(String(repeating:"a",count:129))], [file("file",name:"../bad.txt")],
        [file("file",name:"_bad.txt")],[file("file",name:"bad\u{FEFF}.txt")],[file("file",name:"e\u{301}.txt")],
        [file("file",name:String(repeating:"猫",count:86))],[file("file",mime:"Text/Plain")],[file("file",mime:"text/plain; charset=UTF-8")],
        [file("file",size:-1)],[file("file",size:8*1024*1024+1)],Array(repeating:file("dup"),count:11)
    ] { variants.append(failedData(scope:scope,ready:0,rows:files,status:"failed")) }
    var extraFile = file("failed-1");extraFile["storageKey"] = "fake-storage";variants.append(failedData(scope:scope,rows:[extraFile]))
    var boolFile = file("failed-1");boolFile["size"] = true;variants.append(failedData(scope:scope,rows:[boolFile]))
    variants.append(failedData(scope:scope,ready:10,rows:[],status:"uploading"))
    variants.append(failedData(scope:scope,ready:0,rows:[],status:"failed"))
    for bad in variants { rejected { _ = try check(bad) } }
    for status in [201,400,401,403,404,409,429,503] {
        rejected { _ = try q.checked(reply(base,status:status),current:scope) }
    }
    let good = try reply(base).body, text = String(decoding:good,as:UTF8.self)
    let duplicate = text.replacingOccurrences(of:#""readyCount":1"#,with:#""readyCount":0,"readyCount":1"#)
    let trailing = text.replacingOccurrences(of:#""readyCount":1,"#,with:#""readyCount":1,,"#)
    let escapedBOM = text.replacingOccurrences(of:#""ownerUserId":"synthetic-owner""#,with:#""ownerUserId":"\ufeffsynthetic-owner""#)
    for bad in [Data([0xef,0xbb,0xbf])+good,Data(duplicate.utf8),Data(trailing.utf8),Data(escapedBOM.utf8),
                Data(repeating:32,count:16*1024+1),Data("{}".utf8)] {
        rejected { _ = try q.checked(.init(status:200,body:bad),current:scope) }
    }
}

@Test @MainActor func failedDraftRecoveryOneExplicitFreshAbandonAndOpaqueProof() throws {
    let scope = try scoped(), data = failedData(scope:scope)
    func selection(_ value: Object = data) throws -> Recovery.Selection {
        try Recovery.SelectionQuery(scope:scope).checked(reply(value),current:scope)
    }
    let picked = try selection()
    rejected { _ = try picked.review(attachmentID:"guess-not-in-list",current:scope) }
    let review = try picked.review(attachmentID:"failed-1",current:scope)
    #expect(review.selected.filename == "报告.txt")
    rejected { _ = try picked.review(attachmentID:"failed-2",current:scope) }
    var reserved: [Recovery.Proof] = []
    let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    let ledger = try Recovery.Store(origin:origin,owner:owner,root:root)
    let fresh = try selection()
    let command = try review.confirm(current:scope,fresh:fresh) { try ledger.reserve($0); reserved.append($0) }
    #expect(reserved == [review.proof] && review.proof.valid && review.proof.current)
    rejected { _ = try review.confirm(current:scope,fresh:selection()) { reserved.append($0) } }
    rejected { _ = try fresh.review(attachmentID:"failed-2",current:scope) }
    #expect(reserved.count == 1)
    let request = try command.take(current:scope,store:ledger), bytes = try #require(request.httpBody)
    rejected { _ = try command.take(current:scope,store:ledger) }
    #expect(try ledger.pending() == review.proof)
    #expect(request.url?.absoluteString == "https://failed-file-recovery.invalid:9443/api/workspace/composition/v1/attachments/recovery/abandon")
    #expect(request.httpMethod == "POST" && request.value(forHTTPHeaderField:"Content-Type") == "application/json")
    #expect(request.value(forHTTPHeaderField:"Origin") == origin.url.absoluteString)
    #expect(bytes.count <= 8192 && review.proof.hash == CreateProof.sum(bytes))
    let fields = try strictWireObject(bytes)
    #expect(Set(fields.keys) == ["ownerUserId","target","schemaVersion","revision","expectedUpdatedAt","bodyRevision","attachmentRevision","attachmentId","operationId","confirm"])
    #expect(fields["ownerUserId"] as? String == owner && fields["target"] as? [String:String] == scope.target.fields)
    #expect(fields["schemaVersion"] as? Int == 56 && fields["revision"] as? String == revision && fields["expectedUpdatedAt"] as? String == previous)
    #expect(fields["bodyRevision"] as? String == fixtureBodyID && fields["attachmentRevision"] as? Int == 3)
    #expect(fields["attachmentId"] as? String == "failed-1" && fields["operationId"] as? String == review.proof.operation)
    #expect(RealSendWire.flag(fields["confirm"],true))
    let persisted = try JSONEncoder().encode(review.proof), text = String(decoding:persisted,as:UTF8.self)
    #expect(!text.contains("报告.txt") && !text.contains("second.png") && !text.contains("third.pdf"))
    #expect(!text.contains("owner@example.test") && !text.contains("Never send synthetic subject"))
    let stored = try Recovery.Proof.decodeStored(persisted)
    #expect(stored == review.proof)
    #expect(command.receipt.proof == stored)
    let lookup = try command.receipt.request()
    #expect(lookup.httpMethod == "GET" && lookup.httpBody == nil)
    #expect(lookup.url?.absoluteString == "https://failed-file-recovery.invalid:9443/api/workspace/composition/v1/attachments?entityKind=draft&folder=drafts&id=draft-1%3Acurrent")
    #expect(lookup.value(forHTTPHeaderField:"X-Composition-Operation-Id") == stored.operation)
    #expect(lookup.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == stored.hash)
    #expect(lookup.value(forHTTPHeaderField:"Content-Type") == nil && lookup.value(forHTTPHeaderField:"Origin") == nil)

    // Neither a selection parsed before review, nor reparsing the old query
    // after review, is a new observation even when all bytes are identical.
    let older = try selection()
    let oldSelectedReview = try selection().review(attachmentID:"failed-1",current:scope)
    rejected { _ = try oldSelectedReview.confirm(current:scope,fresh:older) { reserved.append($0) } }
    let oldQuery = Recovery.SelectionQuery(scope:scope)
    let oldQueryReview = try oldQuery.checked(reply(data),current:scope).review(attachmentID:"failed-1",current:scope)
    let reparsed = try oldQuery.checked(reply(data),current:scope)
    rejected { _ = try oldQueryReview.confirm(current:scope,fresh:reparsed) { reserved.append($0) } }
    let cancelled = try selection().review(attachmentID:"failed-1",current:scope);cancelled.cancel()
    rejected { _ = try cancelled.confirm(current:scope,fresh:selection()) { reserved.append($0) } }
    let deniedReserve = try selection().review(attachmentID:"failed-1",current:scope)
    rejected { _ = try deniedReserve.confirm(current:scope,fresh:selection()) { _ in throw PREPasswordSession.Failure.denied } }
    rejected { _ = try deniedReserve.confirm(current:scope,fresh:selection()) { reserved.append($0) } }
    for (key,value) in [("revision",nextRevision as Any),("bodyRevision",NSNull()),("attachmentRevision",4),("readyCount",2),
                       ("failed",[file("failed-1"),file("failed-3",name:"third.pdf",mime:"application/pdf",size:200),
                                  file("failed-2",name:"second.png",mime:"image/png",size:100)]),
                       ("failed",[file("failed-1",name:"different.txt"),file("failed-2"),file("failed-3")])] {
        var changed = data;changed[key] = value
        let pending = try selection().review(attachmentID:"failed-1",current:scope)
        rejected { _ = try pending.confirm(current:scope,fresh:selection(changed)) { reserved.append($0) } }
        rejected { _ = try pending.confirm(current:scope,fresh:selection()) { reserved.append($0) } }
    }
    let wrongGrant = try scoped(editGrant:UUID())
    let pending = try selection().review(attachmentID:"failed-1",current:scope)
    rejected { _ = try pending.confirm(current:wrongGrant,fresh:selection()) { reserved.append($0) } }
    let exhausted = try selection(failedData(scope:scope,counter:9_007_199_254_740_990))
    rejected { _ = try exhausted.review(attachmentID:"failed-1",current:scope) } // next version would be unreadable
    #expect(reserved.count == 1)
}

@Test @MainActor func failedDraftRecoveryReceiptStrictAndReadbackOnlyClearsMetadata() throws {
    let scope = try scoped(), query = Recovery.SelectionQuery(scope:scope), initial = try reply(failedData(scope:scope))
    let review = try query.checked(initial,current:scope).review(attachmentID:"failed-1",current:scope)
    let command = try review.confirm(current:scope,fresh:Recovery.SelectionQuery(scope:scope).checked(initial,current:scope)) { _ in }
    let proof = try Recovery.Proof.decodeStored(JSONEncoder().encode(command.receipt.proof))
    let time = nowText(), row = receipt(proof,time:time)
    // A different authentication generation may recover only the same scoped
    // original operation. A new current managed row may already show the
    // committed time; no original POST body survives in the proof.
    let renewed = try scoped(connection:UUID(),editGrant:UUID(),selected:source(at:time,rowToken:UUID(),pageToken:UUID()))
    let lookup = try Recovery.ReceiptQuery(proof:proof,scope:renewed)
    #expect(try lookup.request().httpMethod == "GET")
    let evidence = try lookup.checked(reply(["operation":row]),current:renewed)
    let readback = try evidence.readbackRequest(current:renewed)
    #expect(readback.url?.path == "/api/workspace/composition/v1/attachments/recovery/selection")
    let readBody = try strictWireObject(try #require(readback.httpBody))
    #expect(Set(readBody.keys) == ["ownerUserId","target"])
    let remaining = [file("failed-2",name:"second.png",mime:"image/png",size:100),file("failed-3",name:"third.pdf",mime:"application/pdf",size:200)]
    let after = failedData(scope:renewed,rev:nextRevision,time:time,counter:4,rows:remaining)
    let result = try evidence.checkedReadback(reply(after),current:renewed)
    #expect(result.status == .failed && result.readyCount == 1)
    #expect(result.remaining.map(\.id) == ["failed-2","failed-3"])
    rejected { _ = try evidence.readbackRequest(current:scope) }
    rejected { _ = try lookup.checked(reply(["operation":row]),current:scope) }
    for changed in [try scoped(service:foreign),try scoped(schema:55),try scoped(selected:source(id:"other-draft"))] {
        rejected { _ = try Recovery.ReceiptQuery(proof:proof,scope:changed) }
    }

    for key in row.keys {
        var bad = row;bad[key] = nil;let value = bad
        rejected { _ = try lookup.checked(reply(["operation":value]),current:renewed) }
    }
    for (key,value) in [("ownerUserId","\u{FEFF}"+owner as Any),("ownerUserId","foreign"),("id","other"),("entityKind","message"),
                        ("folder","sent"),("version",true),("outcome","unknown"),("operationId","different"),("requestSha256",String(repeating:"c",count:64)),
                        ("action","rename"),("attachmentId","failed-2"),("attachmentRevision",true),("attachmentRevision",5),
                        ("expiresAt",1),("bodyRevision",NSNull()),("updatedAt",previous),("updatedAt","invalid")] {
        var bad = row;bad[key] = value;let altered = bad
        rejected { _ = try lookup.checked(reply(["operation":altered]),current:renewed) }
    }
    rejected { _ = try lookup.checked(reply(["operation":row],status:503),current:renewed) }
    let raw = try reply(["operation":row]).body
    let escaped = String(decoding:raw,as:UTF8.self).replacingOccurrences(of:#""ownerUserId":"synthetic-owner""#,with:#""ownerUserId":"\ufeffsynthetic-owner""#)
    rejected { _ = try lookup.checked(.init(status:200,body:Data(escaped.utf8)),current:renewed) }

    for (key,value) in [("revision",revision as Any),("updatedAt",previous),("bodyRevision","different-body"),("bodyRevision",NSNull()),
                        ("attachmentRevision",3),("attachmentRevision",5),("readyCount",0),("readyCount",2),
                        ("schemaVersion",55),("ownerUserId","other"),("failed",Array(remaining.reversed())),
                        ("failed",[file("failed-2",name:"wrong-name.png",mime:"image/png",size:100),remaining[1]]),
                        ("failed",[file("failed-2",name:"second.png",mime:"application/octet-stream",size:100),remaining[1]]),
                        ("failed",[file("failed-2",name:"second.png",mime:"image/png",size:101),remaining[1]]),
                        ("failed",[file("failed-1"),remaining[1]]),("failed",[remaining[0]]),
                        ("status","uploading")] {
        var changed = after;changed[key] = value;let bad = changed
        rejected { _ = try evidence.checkedReadback(reply(bad),current:renewed) }
    }
    rejected { _ = try evidence.checkedReadback(reply(failedData(scope:renewed,rev:nextRevision,time:time,counter:4,rows:[],status:"clear")),current:renewed) }

    // Last failed file: exact null body generation and the unchanged ready
    // count are still required. The result is only clear metadata.
    let single = try reply(failedData(scope:scope,body:NSNull(),counter:0,ready:0,rows:[file("failed-1")]))
    let last = try query.checked(single,current:scope).review(attachmentID:"failed-1",current:scope)
    let lastCommand = try last.confirm(current:scope,fresh:Recovery.SelectionQuery(scope:scope).checked(single,current:scope)) { _ in }
    let lastReceipt = try lastCommand.receipt.checked(reply(["operation":receipt(last.proof,time:time)]),current:scope)
    let clear = failedData(scope:scope,rev:nextRevision,time:time,body:NSNull(),counter:1,ready:0,rows:[],status:"clear")
    let final = try lastReceipt.checkedReadback(reply(clear),current:scope)
    #expect(final.status == .clear && final.remaining.isEmpty && final.readyCount == 0)
    rejected { _ = try lastReceipt.checkedReadback(reply(failedData(scope:scope,rev:nextRevision,time:time,body:NSNull(),counter:1,ready:1,rows:[],status:"clear")),current:scope) }
}

@Test @MainActor func failedDraftRecoveryStoredProofRejectsMalformedAndExpiredLookup() throws {
    let scope = try scoped(), q = Recovery.SelectionQuery(scope:scope)
    let review = try q.checked(reply(failedData(scope:scope)),current:scope).review(attachmentID:"failed-1",current:scope)
    let encoded = try JSONEncoder().encode(review.proof), raw = try strictWireObject(encoded)
    for key in raw.keys { var bad = raw;bad[key] = nil;let value = bad;rejected { _ = try Recovery.Proof.decodeStored(json(value)) } }
    for (key,value) in [("version",true as Any),("version",2),("schemaVersion",52),("schemaVersion",57),("counter",true),("counter",-1),
                        ("revision","fr1.invalid"),("owner","\u{FEFF}"+owner),("hash","bad"),("scope","bad"),
                        ("addressID","."),("attachmentID","email:source"),("expectedMetadataSHA","bad"),("filename","forbidden-private")] {
        var bad = raw;bad[key] = value;let altered = bad
        rejected { _ = try Recovery.Proof.decodeStored(json(altered)) }
    }
    var expired = raw
    expired["operation"] = "1700000000.12345678-1234-4abc-8def-123456789abc"
    let old = try Recovery.Proof.decodeStored(json(expired))
    #expect(old.valid && !old.current)
    rejected { _ = try Recovery.ReceiptQuery(proof:old,scope:scope) }
    var differentOwnerScope = raw;differentOwnerScope["scope"] = String(repeating:"c",count:64)
    let other = try Recovery.Proof.decodeStored(json(differentOwnerScope))
    rejected { _ = try Recovery.ReceiptQuery(proof:other,scope:scope) }
}
#endif
