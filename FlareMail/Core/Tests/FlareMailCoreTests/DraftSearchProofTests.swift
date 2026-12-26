#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

// Frozen synthetic #71 exchange. No signing secret or actual session.
private actor DraftProofService {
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
        let proof = request.value(forHTTPHeaderField: "X-Search-Proof")
        let mailbox = "/api/workspace/mailbox"
        if url.path == mailbox, url.query?.hasPrefix("folder=inbox") == true {
            let response = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: response.status, body: response.data)
        }
        requests.append(url.path)
        let starred = fault != "all"
        let filter = starred ? "starred" : "all"
        let signature = starred ? "sp1.1700000300.FuWqlKGoQ7wwMLCCwyBKVOg8A7uXAZ_G3PG36KdhZ9o.OfKgTxggPde_dmB9sQADF3Iwq-NbpWRavAIls4AuGXg" : "sp1.1700000300.FuWqlKGoQ7wwMLCCwyBKVOg8A7uXAZ_G3PG36KdhZ9o._9eUmrVAk-ojkyDDv6cSZctb65OP6piNCMh0EHCYm9I"
        let scope = "folder=drafts&query=subject:%22Library%22&filter=\(filter)"
        typealias JSON = [String: Any]
        func object(_ json: String) throws -> JSON {
            try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? JSON)
        }
        var data: JSON
        if url.path == mailbox || url.path == mailbox + "/search" {
            #expect(proof == nil)
            let summary = url.path == mailbox
            if summary {
                #expect(url.query == "folder=drafts&limit=20&q=subject:%22Library%22" + (starred ? "&filter=starred" : ""))
            } else {
                #expect(url.query == scope + "&limit=40")
                if fault == "503" { return .init(status: 503, body: Data()) }
                if fault == "latePage" { await withCheckedContinuation { gate = $0 } }
            }
            var page = try object(summary
                ? #"{"folder":"drafts","section":"drafts","messages":[{"id":"draft-1","folder":"drafts","source":"workspace","fromName":"Ada","fromEmail":"ada@example.test","senderAddressId":"addr","replyToAddresses":[],"toName":"d","toEmail":"d@example.test","cc":"","bcc":"blind@example.invalid","toAddresses":[{"name":"","email":"d@example.test"}],"ccAddresses":[],"bccAddresses":[{"name":"","email":"blind@example.invalid"}],"subject":"Library request","preview":"继续补充内容…","body":"","html":"","sentAt":"2026-08-13T10:00:00.000Z","labels":["Draft"],"read":true,"starred":true,"deliveryStatus":"draft","hasAttachments":false,"searchSnippet":"Library request","searchHitFields":["subject"],"entityKind":"draft","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"subject:\"Library\"","filter":"starred","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["subject"]}"#
                : #"{"version":1,"folder":"drafts","query":"subject:\"Library\"","filter":"starred","category":"all","identityFilter":null,"deliveryStatus":null,"limit":40,"messages":[{"id":"draft-1","entityKind":"draft","folder":"drafts","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Library request","sentAt":"2026-08-13T10:00:00.000Z","read":true,"starred":true,"deliveryStatus":"draft","revision":"FuWqlKGoQ7wwMLCCwyBKVOg8A7uXAZ_G3PG36KdhZ9o","expiresAt":1700000300,"proof":"sp1.1700000300.FuWqlKGoQ7wwMLCCwyBKVOg8A7uXAZ_G3PG36KdhZ9o.OfKgTxggPde_dmB9sQADF3Iwq-NbpWRavAIls4AuGXg"}],"nextCursor":null,"hasMore":false}"#)
            page["filter"] = filter
            let rows = try #require(page["messages"] as? [JSON])
            var row = try #require(rows.first)
            if summary {
                switch fault {
                case "noSender": row["senderAddressId"] = NSNull()
                case "noRead": row["read"] = nil
                case "legacy":
                    page["section"] = nil
                    row["entityKind"] = nil
                    row["ownerUserId"] = nil
                default: break
                }
            } else {
                row["proof"] = signature
                switch fault {
                case "sender": row["addressId"] = "other"
                case "owner": row["ownerUserId"] = "other"
                case "kind": row["entityKind"] = "message"
                case "delivery": row["deliveryStatus"] = "sent"
                case "deleted": row["status"] = "deleted"
                case "star": row["starred"] = false
                case "read": row["read"] = false
                case "subject": row["subject"] = "other"
                case "expired": row["expiresAt"] = 1_700_000_000
                case "bcc": row["bcc"] = "blind@example.invalid"
                case "query": page["query"] = "Library"
                case "identity": page["identityFilter"] = ["kind":"domain","id":"zone"]
                default: break
                }
            }
            page["messages"] = [row]
            data = ["page":page]
        } else {
            #expect(url.path == mailbox + "/search/body")
            #expect(url.query == scope + "&id=draft-1&entityKind=draft&domainId=zone&addressId=addr")
            #expect(proof == signature)
            if fault == "409" { return .init(status: 409, body: Data()) }
            if ["lateBody","cancel","401"].contains(fault) {
                await withCheckedContinuation { gate = $0 }
                if fault == "401" { return .init(status: 401, body: Data()) }
            }
            data = try object(#"{"version":1,"id":"draft-1","entityKind":"draft","domainId":"zone","addressId":"addr","folder":"drafts","ownerUserId":"user-1","status":"active","revision":"FuWqlKGoQ7wwMLCCwyBKVOg8A7uXAZ_G3PG36KdhZ9o","expiresAt":1700000300,"body":"<b>Reserve the book</b>","bodyState":"text"}"#)
            switch fault {
            case "domain": data["domainId"] = "other"
            case "bodySender": data["addressId"] = "other"
            case "bodyOwner": data["ownerUserId"] = "other"
            case "revision": data["revision"] = String(repeating: "A", count: 43)
            case "bodyExpiry": data["expiresAt"] = 1_700_000_299
            case "bodyKind": data["entityKind"] = "message"
            case "bodyID": data["id"] = "draft-2"
            case "files": data["attachments"] = []
            default: break
            }
        }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok":true,"data":data]))
    }
}

@MainActor private func draftSearch(_ service: DraftProofService) async throws -> SelfHostedInbox {
    let origin = try SelfHostedOrigin("https://search.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url, searchNow: { 1_700_000_000 }) { try await service.exchange($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    model.setMailboxEditsEnabled(true)
    var criteria = MailboxSearchForm()
    criteria.subject = "Library"
    await model.searchServerDrafts(criteria, starredOnly: service.fault != "all")
    let row = try #require(model.serverDrafts.first)
    await model.openServerDraft(id: row.id)
    #expect(model.serverDraftText == nil && model.selectedServerDraft == nil)
    model.selectDraftHit(row)
    #expect(await service.requests.count == 1)
    return model
}

@Test @MainActor func draftProofReadsOnlyOnRequestAndNeverOpensEditor() async throws {
    for mode in ["starred","all"] {
        let service = DraftProofService(mode)
        let model = try await draftSearch(service)
        let hit = try #require(model.draftHit)
        #expect(model.canVerifyDraftHit(hit) && model.draftHitText == nil)
        await model.verifyDraftHit(hit)
        #expect(model.draftHitText == "<b>Reserve the book</b>")
        #expect(model.selectedServerDraft == nil && model.serverDraftText == nil && model.serverDraftRecipients == nil)
        #expect(model.draftCheckToken == nil && model.localDraftStage == nil && model.mailboxEditsEnabled)
        await model.verifyDraftHit(hit)
        #expect(await service.requests.count == 3)
        model.closeServerDraft()
        #expect(model.draftHitText == nil && model.draftHit == nil)
        await model.loadServerDrafts()
        model.selectDraftHit(hit.row)
        #expect(model.draftHit == nil)
        model.selectDraftHit(try #require(model.serverDrafts.first))
        await model.verifyDraftHit(hit)
        #expect(await service.requests.count == 4)
        model.clearServerDrafts()
        #expect(model.draftHit == nil && model.serverDrafts.isEmpty)
    }
}

@Test @MainActor func draftProofFailsClosedWithoutRetryOrFallback() async throws {
    let summaries = ["noSender","noRead","legacy"]
    let pages = ["503","sender","owner","kind","delivery","deleted","star","read","subject","expired","bcc","query","identity"]
    let bodies = ["409","domain","bodySender","bodyOwner","revision","bodyExpiry","bodyKind","bodyID","files"]
    for fault in summaries + pages + bodies {
        let service = DraftProofService(fault)
        let model = try await draftSearch(service)
        let hit = try #require(model.draftHit)
        await model.verifyDraftHit(hit)
        #expect(model.draftHitText == nil && !model.canVerifyDraftHit(hit), "\(fault)")
        model.closeServerDraft()
        model.selectDraftHit(hit.row)
        let reopened = try #require(model.draftHit)
        #expect(!model.canVerifyDraftHit(reopened))
        await model.verifyDraftHit(reopened)
        #expect(await service.requests.count == (summaries.contains(fault) ? 1 : pages.contains(fault) ? 2 : 3), "\(fault)")
        #expect(model.serverDraftRecipients == nil && model.localDraftStage == nil && model.draftHitText == nil)
    }
}

@Test @MainActor func draftProofDropsLateResponsesAndHonorsExpiry() async throws {
    for fault in ["latePage","lateBody","cancel","401"] {
        let service = DraftProofService(fault)
        let model = try await draftSearch(service)
        let hit = try #require(model.draftHit)
        let reading = Task { await model.verifyDraftHit(hit) }
        for _ in 0..<2000 {
            if await service.waiting { break }
            await Task.yield()
        }
        try #require(await service.waiting)
        if fault == "cancel" { reading.cancel() }
        else {
            model.closeServerDraft()
            model.selectDraftHit(hit.row)
            #expect(model.draftHit?.id != hit.id)
        }
        await service.release()
        await reading.value
        #expect(model.draftHitText == nil && !model.serverDraftLoading)
        #expect((model.status == .ready) == (fault != "401"))
        if fault == "401" { #expect(model.draftHit == nil && model.serverDrafts.isEmpty) }
        #expect(await service.requests.count == (fault == "latePage" ? 2 : 3))
    }
}
#endif
