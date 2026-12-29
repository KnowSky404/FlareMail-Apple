#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

// Pure wire inputs and synthetic server envelopes, no session or network.
private let origin = try! SelfHostedOrigin("https://lineage.invalid:9443")
private let foreignOrigin = try! SelfHostedOrigin("https://foreign.invalid")
private let owner = "synthetic-owner"
private let draftID = "12345678-1234-4abc-8def-123456789abc"
private let revision = String(repeating:"a",count:64)
private let proof = CreateProof(operation:"1700000000.12345678-1234-4abc-8def-123456789abc",hash:String(repeating:"b",count:64))
private let generation = UUID()

private func selection(id: String = draftID, owner: String = owner, revision: String = revision,
                       address: String = "address", domain: String = "domain", folder: String = "drafts",
                       entity: String = "draft", archived: String? = nil, version: Int = 1,
                       fromAddress: String? = nil, fromDomain: String? = nil) -> Composition.Selection {
    let identity = Composition.Identity(addressId:fromAddress ?? address,domainId:fromDomain ?? domain,name:"Owner",email:"owner@example.test",canSend:true,canReceive:true)
    return .init(version:version,target:.init(entityKind:entity,id:id,folder:folder,addressId:address,domainId:domain),ownerUserId:owner,
                 revision:revision,archivedAt:archived,updatedAt:"2026-12-29T00:00:00.000Z",bodyRevision:nil,attachmentRevision:0,
                 subject:"Synthetic content not sent to classifier",body:"Synthetic body not sent",options:[identity],from:identity,
                 to:[.init(name:"Recipient",email:"to@example.test")],cc:[],replyTo:[],hasBcc:true,attachments:[])
}
private func json(_ row: [String:Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject:row,options:[.sortedKeys,.withoutEscapingSlashes])
}
private func reply(_ row: [String:Any], status: Int = 200) throws -> PREPasswordSession.Reply {
    .init(status:status,body:try json(["ok":true,"requestId":"synthetic-request","data":row]))
}
private func classification(_ kind: String = "manual") -> [String:Any] {
    ["version":1,"action":"draft-lineage","ownerUserId":owner,"target":selection().target.fields,"revision":revision,"kind":kind]
}
private func recovery(_ kind: String = "manual", availability: String = "active") -> [String:Any] {
    ["version":1,"action":"draft-lineage-create","outcome":"committed","ownerUserId":owner,"id":draftID,
     "operationId":proof.operation,"requestSha256":proof.hash,"kind":kind,"draftAvailability":availability]
}

@Test func draftLineageQueryIsExactReadOnlyDescriptor() throws {
    let q = try DraftLineageQuery(origin:origin,owner:owner,generation:generation,selection:selection())
    let r = try q.request(), url = try #require(r.url)
    #expect(url.absoluteString == "https://lineage.invalid:9443/api/workspace/composition/v2/draft-lineage")
    #expect(r.httpMethod == "POST" && r.cachePolicy == .reloadIgnoringLocalCacheData)
    let headers = (r.allHTTPHeaderFields ?? [:]).map { $0.key.lowercased() }
    #expect(Set(headers) == ["accept","cache-control","content-type","origin"])
    #expect(r.value(forHTTPHeaderField:"Origin") == origin.url.absoluteString)
    #expect(r.value(forHTTPHeaderField:"Accept") == "application/json")
    #expect(r.value(forHTTPHeaderField:"Content-Type") == "application/json")
    #expect(r.value(forHTTPHeaderField:"Cache-Control") == "no-store")
    let body = try strictWireObject(#require(r.httpBody),limit:8192)
    #expect(Set(body.keys) == ["ownerUserId","target","revision"])
    #expect(body["ownerUserId"] as? String == owner && body["revision"] as? String == revision)
    #expect(body["target"] as? [String:String] == selection().target.fields)
    #expect(URLComponents(url:url,resolvingAgainstBaseURL:false)?.query == nil)
    for bad in [selection(owner:"foreign-owner"),selection(revision:"abc"),selection(address:"invalid address"),selection(domain:"other@invalid"),
                selection(id:"email:forbidden"),selection(folder:"inbox"),selection(entity:"message"),selection(archived:"old"),
                selection(version:2),selection(fromAddress:"different-address"),selection(fromDomain:"different-domain")] {
        #expect(throws:(any Error).self) { try DraftLineageQuery(origin:origin,owner:owner,generation:generation,selection:bad) }
    }
}

@Test func draftLineageClassificationRequiresCurrentExactSelectionAndEligibleKind() throws {
    let q = try DraftLineageQuery(origin:origin,owner:owner,generation:generation,selection:selection())
    for kind in [DraftLineageKind.manual,.reply,.replyAll,.forward,.unknown] {
        let value = try q.checked(reply(classification(kind.rawValue)),currentOrigin:origin,currentOwner:owner,currentGeneration:generation,currentSelection:selection())
        #expect(value.kind == kind)
        let expected = kind == .manual || kind == .reply || kind == .forward
        #expect(value.allowsRealReview(origin:origin,owner:owner,generation:generation,selection:selection()) == expected)
        #expect(!value.allowsRealReview(origin:foreignOrigin,owner:owner,generation:generation,selection:selection()))
        #expect(!value.allowsRealReview(origin:origin,owner:"other",generation:generation,selection:selection()))
        #expect(!value.allowsRealReview(origin:origin,owner:owner,generation:UUID(),selection:selection()))
        #expect(!value.allowsRealReview(origin:origin,owner:owner,generation:generation,selection:selection(revision:String(repeating:"c",count:64))))
        #expect(!value.allowsRealReview(origin:origin,owner:owner,generation:generation,selection:selection(id:"other")))
        #expect(!value.allowsRealReview(origin:origin,owner:owner,generation:generation,selection:selection(address:"other")))
        #expect(!value.allowsRealReview(origin:origin,owner:owner,generation:generation,selection:selection(domain:"other")))
    }
    let response = try reply(classification())
    #expect(throws:(any Error).self) { try q.checked(response,currentOrigin:foreignOrigin,currentOwner:owner,currentGeneration:generation,currentSelection:selection()) }
    #expect(throws:(any Error).self) { try q.checked(response,currentOrigin:origin,currentOwner:"foreign",currentGeneration:generation,currentSelection:selection()) }
    #expect(throws:(any Error).self) { try q.checked(response,currentOrigin:origin,currentOwner:owner,currentGeneration:UUID(),currentSelection:selection()) }
    #expect(throws:(any Error).self) { try q.checked(response,currentOrigin:origin,currentOwner:owner,currentGeneration:generation,currentSelection:selection(revision:String(repeating:"d",count:64))) }
}

@Test func draftLineageRejectsMalformedOrDifferentServerEvidence() throws {
    let q = try DraftLineageQuery(origin:origin,owner:owner,generation:generation,selection:selection())
    func check(_ r: PREPasswordSession.Reply) throws -> DraftLineageEvidence {
        try q.checked(r,currentOrigin:origin,currentOwner:owner,currentGeneration:generation,currentSelection:selection())
    }
    var variants: [[String:Any]] = []
    for key in classification().keys { var row = classification(); row[key] = nil; variants.append(row) }
    for (key,value) in [("kind","future-kind" as Any),("kind",NSNull()),("kind","Manual"),("revision",String(repeating:"c",count:64)),("revision",revision.uppercased()),
                        ("version",true),("version",2),("version","1"),("action","create"),("ownerUserId","foreign"),("simulation",false),
                        ("source",["id":"private-source"]),("bcc",[] as [String])] {
        var row = classification(); row[key] = value; variants.append(row)
    }
    for key in selection().target.fields.keys {
        var fields = selection().target.fields; fields[key] = "other"
        var row = classification(); row["target"] = fields; variants.append(row)
        fields = selection().target.fields; fields[key] = nil; row["target"] = fields; variants.append(row)
    }
    var extra = selection().target.fields; extra["secret"] = "ignored"
    var row = classification(); row["target"] = extra; variants.append(row)
    for variant in variants { #expect(throws:(any Error).self) { try check(reply(variant)) } }
    for status in [201,400,401,404,409,429,503] { #expect(throws:(any Error).self) { try check(reply(classification(),status:status)) } }
    let valid = try reply(classification()).body
    let duplicate = String(decoding:valid,as:UTF8.self).replacingOccurrences(of:#""kind":"manual""#,with:#""kind":"forward","kind":"manual""#)
    let duplicateTarget = String(decoding:valid,as:UTF8.self).replacingOccurrences(of:#""addressId":"address""#,with:#""addressId":"other","addressId":"address""#)
    for invalid in [Data([0xef,0xbb,0xbf])+valid,Data(duplicate.utf8),Data(duplicateTarget.utf8),Data(repeating:32,count:8193),Data("{}".utf8),
                    try json(["ok":1,"requestId":"synthetic","data":classification()]),try json(["ok":true,"requestId":"synthetic","data":classification(),"extra":true])] {
        #expect(throws:(any Error).self) { try check(.init(status:200,body:invalid)) }
    }
}

@Test func draftLineageDurableRecoveryAcceptsOriginalExpiredProofWithoutCreateAuthority() throws {
    #expect(proof.valid && !proof.current)
    let q = try DraftCreationRecoveryQuery(origin:origin,owner:owner,generation:generation,proof:proof)
    let r = try q.request()
    #expect(r.url?.absoluteString == "https://lineage.invalid:9443/api/workspace/composition/v2/create/operation")
    #expect(r.httpMethod == "GET" && r.httpBody == nil && r.httpBodyStream == nil)
    #expect(r.cachePolicy == .reloadIgnoringLocalCacheData)
    #expect(Set((r.allHTTPHeaderFields ?? [:]).keys.map{$0.lowercased()}) == ["accept","cache-control","x-composition-operation-id","x-composition-request-sha256"])
    #expect(r.value(forHTTPHeaderField:"X-Composition-Operation-Id") == proof.operation)
    #expect(r.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == proof.hash)
    for kind in [DraftLineageKind.manual,.reply,.replyAll,.forward] {
        for state in [DraftCreationRecoveryEvidence.Availability.active,.notActive] {
            let evidence = try q.checked(reply(recovery(kind.rawValue,availability:state.rawValue)),currentOrigin:origin,currentOwner:owner,currentGeneration:generation,currentProof:proof)
            #expect(evidence.kind == kind && evidence.availability == state && evidence.id == draftID)
            #expect(evidence.activeDraftID(origin:origin,owner:owner,generation:generation,proof:proof) == (state == .active ? draftID : nil))
            #expect(evidence.activeDraftID(origin:foreignOrigin,owner:owner,generation:generation,proof:proof) == nil)
            #expect(evidence.activeDraftID(origin:origin,owner:"other",generation:generation,proof:proof) == nil)
            #expect(evidence.activeDraftID(origin:origin,owner:owner,generation:UUID(),proof:proof) == nil)
            #expect(evidence.activeDraftID(origin:origin,owner:owner,generation:generation,proof:.init(operation:proof.operation,hash:revision)) == nil)
        }
    }
}

@Test func draftLineageDurableRecoveryRejectsUnknownAndScopeDrift() throws {
    let q = try DraftCreationRecoveryQuery(origin:origin,owner:owner,generation:generation,proof:proof)
    func check(_ r: PREPasswordSession.Reply) throws -> DraftCreationRecoveryEvidence {
        try q.checked(r,currentOrigin:origin,currentOwner:owner,currentGeneration:generation,currentProof:proof)
    }
    var variants: [[String:Any]] = []
    for key in recovery().keys { var row = recovery(); row[key] = nil; variants.append(row) }
    for (key,value) in [("kind","unknown" as Any),("kind","future"),("id","email:invalid"),("id",draftID.uppercased()),("id","12345678-1234-3abc-8def-123456789abc"),
                        ("draftAvailability","deleted"),("draftAvailability",true),("ownerUserId","other"),("outcome","pending"),
                        ("operationId","1700000001.12345678-1234-4abc-8def-123456789abc"),("requestSha256",revision),
                        ("version",true),("version","1"),("action","create"),("expiresAt",1700086400),("revision",revision),("bcc",["hidden@example.test"])] {
        var row = recovery(); row[key] = value; variants.append(row)
    }
    for variant in variants { #expect(throws:(any Error).self) { try check(reply(variant)) } }
    for status in [201,400,401,404,409,429,503] { #expect(throws:(any Error).self) { try check(reply(recovery(),status:status)) } }
    let valid = try reply(recovery()).body
    let duplicate = String(decoding:valid,as:UTF8.self).replacingOccurrences(of:#""kind":"manual""#,with:#""kind":"reply","kind":"manual""#)
    for invalid in [Data([0xef,0xbb,0xbf])+valid,Data(duplicate.utf8),Data(repeating:32,count:8193)] {
        #expect(throws:(any Error).self) { try check(.init(status:200,body:invalid)) }
    }
    let response = try reply(recovery())
    #expect(throws:(any Error).self) { try q.checked(response,currentOrigin:foreignOrigin,currentOwner:owner,currentGeneration:generation,currentProof:proof) }
    #expect(throws:(any Error).self) { try q.checked(response,currentOrigin:origin,currentOwner:"foreign",currentGeneration:generation,currentProof:proof) }
    #expect(throws:(any Error).self) { try q.checked(response,currentOrigin:origin,currentOwner:owner,currentGeneration:UUID(),currentProof:proof) }
    #expect(throws:(any Error).self) { try q.checked(response,currentOrigin:origin,currentOwner:owner,currentGeneration:generation,currentProof:.init(operation:proof.operation,hash:revision)) }
    for invalid in [CreateProof(operation:"old-operation",hash:proof.hash),.init(operation:proof.operation,hash:proof.hash.uppercased()),
                    .init(operation:"9999999999.12345678-1234-4abc-8def-123456789abc",hash:proof.hash)] {
        #expect(throws:(any Error).self) { try DraftCreationRecoveryQuery(origin:origin,owner:owner,generation:generation,proof:invalid) }
    }
}
#endif
