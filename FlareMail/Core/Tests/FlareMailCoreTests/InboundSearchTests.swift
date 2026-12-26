#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

// Frozen synthetic #71 exchange. No signing secret or actual session.
private actor InboxProofService {
    // Opaque v3 cursors captured from isolated Web #71, never a mailbox cursor.
    private static let cursors = [
        "eyJ2ZXJzaW9uIjozLCJmb2xkZXIiOiJpbmJveCIsInNlY3Rpb24iOiJpbmJveCIsInF1ZXJ5IjoiYWxlcnQiLCJmaWx0ZXIiOiJhbGwiLCJjYXRlZ29yeSI6ImFsbCIsImlkZW50aXR5RmlsdGVyIjpudWxsLCJkZWxpdmVyeVN0YXR1cyI6bnVsbCwibGFiZWxJZCI6bnVsbCwidGltZXN0YW1wIjoiMjAyNi0wOC0xNFQxMzowMDowMC4wMDBaIiwiaWQiOiJlbWFpbDpyZWNlbnQtMDgxIiwiZW50aXR5S2luZCI6ImluYm91bmQiLCJtYWMiOiJUUTlBc243d1NzM0VpUlRlQkdhTjYyZm9NWjdabjd4WnJhUmtwNXV5S0FRIn0",
        "eyJ2ZXJzaW9uIjozLCJmb2xkZXIiOiJpbmJveCIsInNlY3Rpb24iOiJpbmJveCIsInF1ZXJ5IjoiYWxlcnQiLCJmaWx0ZXIiOiJhbGwiLCJjYXRlZ29yeSI6ImFsbCIsImlkZW50aXR5RmlsdGVyIjpudWxsLCJkZWxpdmVyeVN0YXR1cyI6bnVsbCwibGFiZWxJZCI6bnVsbCwidGltZXN0YW1wIjoiMjAyNi0wOC0xNFQxMzowMDowMC4wMDBaIiwiaWQiOiJlbWFpbDpyZWNlbnQtMDQxIiwiZW50aXR5S2luZCI6ImluYm91bmQiLCJtYWMiOiJIRGVPeVZORjdxTWZ1X2I0MExzT0MydXJUWDNaMzRoZ1d3N29UYWJqdDJZIn0",
        "eyJ2ZXJzaW9uIjozLCJmb2xkZXIiOiJpbmJveCIsInNlY3Rpb24iOiJpbmJveCIsInF1ZXJ5IjoiYWxlcnQiLCJmaWx0ZXIiOiJhbGwiLCJjYXRlZ29yeSI6ImFsbCIsImlkZW50aXR5RmlsdGVyIjpudWxsLCJkZWxpdmVyeVN0YXR1cyI6bnVsbCwibGFiZWxJZCI6bnVsbCwidGltZXN0YW1wIjoiMjAyNi0wOC0xNFQxMzowMDowMC4wMDBaIiwiaWQiOiJlbWFpbDpyZWNlbnQtMDAxIiwiZW50aXR5S2luZCI6ImluYm91bmQiLCJtYWMiOiJsa0hYak85M0docEdMLVZuQlNUY1E0SFNOS3EtQTVvWHJQWDBHT20tTkFBIn0"
    ]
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
        let pageIndex = requests.filter { $0 == mailbox + "/search" }.count
        let paging = fault.hasPrefix("pages")
        let unread = fault == "unread"
        let filter = unread ? "unread" : "all"
        if url.path == mailbox, url.query != (unread ? "folder=inbox&filter=unread&q=alert" : "folder=inbox&q=alert") {
            let response = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: response.status, body: response.data)
        }
        if url.path != mailbox { requests.append(url.path) }
        typealias JSON = [String: Any]
        func object(_ source: String) throws -> JSON {
            let result = try JSONSerialization.jsonObject(with: Data(source.utf8))
            guard let fields = result as? JSON else { throw PREPasswordSession.Failure.invalidResponse }
            return fields
        }
        let signature = unread ? "sp1.1700000300.ILWAUIxAnAhFvcU53vL1DpRkVrLQ9jDucpiXAfEMy1s.8scjIPIriFFJOhfaNGZrfJMZAwn92vEyfkOJ2sjfJGQ" : "sp1.1700000300.ILWAUIxAnAhFvcU53vL1DpRkVrLQ9jDucpiXAfEMy1s.lU3gDpJdtgpuTOaK5zTSHsizzplO-ysXLK4uJlUHiIU"
        var data: JSON
        if url.path == mailbox || url.path == mailbox + "/search" {
            #expect(proof == nil)
            let legacy = url.path == mailbox
            if !legacy {
                let base = "folder=inbox&query=alert&filter=\(filter)&limit=40"
                if paging { try #require(Self.cursors.indices.contains(pageIndex)) }
                let extra = paging && pageIndex > 0 ? "&cursor=" + Self.cursors[pageIndex - 1] : ""
                #expect(url.query == base + extra)
                if pageIndex == 1 && ["pagesStale","pagesCancel","pages401"].contains(fault) {
                    await withCheckedContinuation { gate = $0 }
                    if fault == "pages401" { return .init(status: 401, body: Data()) }
                }
                if pageIndex == 1 && fault == "pages409" { return .init(status: 409, body: Data()) }
                if fault == "503" { return .init(status: 503, body: Data()) }
                if fault == "latePage" { await withCheckedContinuation { gate = $0 } }
            }
            var page = try object(legacy
                ? #"{"folder":"inbox","section":"inbox","messages":[{"id":"email:incoming-1","folder":"inbox","source":"inbound","inboxCategory":"primary","inboxCategoryOverride":null,"fromName":"Carol","fromEmail":"carol@example.test","toName":"ada","toEmail":"ada@example.test","envelopeRecipient":"ada@example.test","recipientAddressId":"addr","subject":"Inbound alert","preview":"incoming preview","body":"","sentAt":"2026-08-13T13:00:00.000Z","labels":["Inbound","Cloudflare"],"hasAttachments":false,"read":false,"starred":false,"messageId":null,"inReplyTo":null,"references":null,"threadKey":null,"archivedAt":null,"searchSnippet":"Inbound \ue000alert\ue001","searchHitFields":["all"],"entityKind":"inbound","ownerUserId":"user-1","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":40,"query":"alert","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"labelId":null,"searchTotal":1,"searchHitFields":["all"],"metrics":{"inboxCount":3,"sentCount":1,"archiveCount":0,"draftsCount":1,"trashCount":0,"unreadCount":2,"starredCount":2,"queuedCount":0,"delayedCount":0,"failedCount":0,"bouncedCount":0,"complainedCount":0,"staleDeliveryCount":0}}"#
                : #"{"version":1,"folder":"inbox","query":"alert","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"limit":40,"messages":[{"id":"email:incoming-1","entityKind":"inbound","folder":"inbox","ownerUserId":"user-1","domainId":"zone","addressId":"addr","status":"active","subject":"Inbound alert","sentAt":"2026-08-13T13:00:00.000Z","read":false,"starred":false,"deliveryStatus":null,"revision":"ILWAUIxAnAhFvcU53vL1DpRkVrLQ9jDucpiXAfEMy1s","expiresAt":1700000300,"proof":"sp1.1700000300.ILWAUIxAnAhFvcU53vL1DpRkVrLQ9jDucpiXAfEMy1s.lU3gDpJdtgpuTOaK5zTSHsizzplO-ysXLK4uJlUHiIU"}],"nextCursor":null,"hasMore":false}"#)
            let rows = try #require(page["messages"] as? [JSON])
            var row = try #require(rows.first)
            if unread {
                page["filter"] = filter
                if !legacy { row["proof"] = signature }
            }
            if legacy {
                switch fault {
                case "pagesPassed": row["sentAt"] = "2026-08-15T13:00:00.000Z"
                case "noOwner": row["ownerUserId"] = nil
                case "wrongKind": row["entityKind"] = "message"
                case "noRecipient": row["recipientAddressId"] = NSNull()
                case "archived": row["archivedAt"] = "now"
                case "wrongQuery": page["query"] = "different"
                case "filter": page["filter"] = "starred"
                case "foreignIdentity": page["identityFilter"] = ["kind":"address","id":"other"]
                case "legacy": page["section"] = nil
                default: break
                }
            } else {
                switch fault {
                case "owner": row["ownerUserId"] = "other"
                case "recipient": row["addressId"] = "other"
                case "read": row["read"] = true
                case "kind": row["entityKind"] = "message"
                case "pageStatus": row["deliveryStatus"] = "sent"
                case "category": page["category"] = "social"
                case "expiry": row["expiresAt"] = 1_700_000_000
                case "proof": row["proof"] = String(signature.dropLast())
                case "tail": page["nextCursor"] = "legacy"
                default: break
                }
            }
            if !legacy && fault == "collision" {
                var other = row
                other["entityKind"] = "message"
                page["messages"] = [row,other]
            } else { page["messages"] = [row] }
            if paging && !legacy {
                if pageIndex == 0 || fault.hasPrefix("pagesThree") || fault == "pagesCap" ||
                    ["pagesStale","pagesCancel","pages401"].contains(fault) {
                    if pageIndex < (fault == "pagesCap" ? 3 : 2) {
                        // Unselectable synthetic rows exercise ordering and cursor validation.
                        // Only the Web-issued selected proof may ever reach /body.
                        var block = (0..<40).map { offset -> JSON in
                            var item = row
                            let n = 120 - pageIndex * 40 - offset
                            item["id"] = String(format: "email:recent-%03d", n)
                            item["sentAt"] = "2026-08-14T13:00:00.000Z"
                            item["proof"] = String(signature.dropLast(3)) + String(format: "%03d", n)
                            return item
                        }
                        page["hasMore"] = true
                        page["nextCursor"] = Self.cursors[pageIndex]
                        switch fault {
                        case "pagesTail": block[39]["id"] = "email:recent-000"
                        case "pagesOrder": block.swapAt(1,2)
                        case "pagesMixed": block[2]["ownerUserId"] = "another"
                        case "pagesBroken": page["nextCursor"] = "old-cursor"
                        case "pagesThreeOverlap" where pageIndex == 1: block[0]["id"] = "email:recent-120"
                        case "pagesThreeOrder" where pageIndex == 1: block[0]["id"] = "email:recent-999"
                        case "pagesThreeLoop" where pageIndex == 1: page["nextCursor"] = Self.cursors[0]
                        default: break
                        }
                        page["messages"] = block
                    }
                } else {
                    switch fault {
                    case "pagesQuery": page["query"] = "other"
                    case "pagesScope": page["identityFilter"] = ["kind":"domain","id":"zone"]
                    case "pagesOwner": row["ownerUserId"] = "other"
                    case "pagesAddress": row["addressId"] = "other"
                    case "pagesExpired": row["expiresAt"] = 1_700_000_000
                    case "pagesKind": row["entityKind"] = "message"
                    default: break
                    }
                    page["messages"] = [row]
                }
            }
            data = ["page":page]
        } else {
            #expect(url.path == mailbox + "/search/body")
            #expect(url.query == "folder=inbox&query=alert&filter=\(filter)&id=email:incoming-1&entityKind=inbound&domainId=zone&addressId=addr")
            #expect(proof == signature)
            if fault == "409" { return .init(status: 409, body: Data()) }
            if fault == "401" || fault == "cancel" {
                await withCheckedContinuation { gate = $0 }
                if fault == "401" { return .init(status: 401, body: Data()) }
            }
            data = try object(#"{"version":1,"id":"email:incoming-1","entityKind":"inbound","domainId":"zone","addressId":"addr","folder":"inbox","ownerUserId":"user-1","status":"active","revision":"ILWAUIxAnAhFvcU53vL1DpRkVrLQ9jDucpiXAfEMy1s","expiresAt":1700000300,"body":"incoming body","bodyState":"text"}"#)
            switch fault {
            case "domain": data["domainId"] = "different"
            case "revision": data["revision"] = "stale"
            case "bodyOwner": data["ownerUserId"] = "other"
            case "bodyKind": data["entityKind"] = "message"
            case "bodyRecipient": data["addressId"] = "other"
            case "bodyID": data["id"] = "incoming-1"
            case "bodyState": data["bodyState"] = "empty"
            case "bodyExpiry": data["expiresAt"] = 1_700_000_301
            case "quarantine": data["quarantinedAt"] = "now"
            default: break
            }
        }
        return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok":true,"data":data]))
    }
}

@MainActor private func inboundSearch(_ service: InboxProofService) async throws -> SelfHostedInbox {
    let origin = try SelfHostedOrigin("https://search.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url, searchNow: { 1_700_000_000 }) { try await service.exchange($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    model.setMailboxEditsEnabled(true)
    if service.fault == "unread" { await model.changeFilter(.unread, in: .inbox) }
    await model.search("alert", in: .inbox)
    return model
}

@Test @MainActor func inboundSearchRequiresExplicitSelectionAndLeavesUnread() async throws {
    let service = InboxProofService("ok")
    let model = try await inboundSearch(service)
    let reader = try #require(model.reader)
    let token = reader.fixtureTriagePageToken
    let row = try #require(reader.page?.messages.first)
    #expect(!model.canOpenCurrentFolder && model.showsFixtureTriage)
    await model.open(messageID: row.id, in: .inbox)
    #expect(await service.requests.isEmpty)
    #expect(model.canVerifyInboundSearch(row, pageToken: token))
    let text = await model.inboundSearchText(row, pageToken: token)
    #expect(text == "incoming body")
    #expect(reader.selection == nil && reader.body == nil && reader.page?.messages.first?.read == false)
    #expect(await service.requests == ["/api/workspace/mailbox/search","/api/workspace/mailbox/search/body"])
    await model.search("alert", in: .inbox)
    #expect(await model.inboundSearchText(row, pageToken: reader.fixtureTriagePageToken) == nil)
    #expect(await service.requests.count == 2)
}

@Test @MainActor func inboundSearchCarriesTheUnreadFilterOnBothRoutes() async throws {
    let service = InboxProofService("unread")
    let model = try await inboundSearch(service)
    let reader = try #require(model.reader)
    let row = try #require(reader.page?.messages.first)
    let text = await model.inboundSearchText(row, pageToken: reader.fixtureTriagePageToken)
    #expect(text == "incoming body")
    #expect(model.filter == .unread && reader.page?.messages.first?.read == false)
    #expect(await service.requests.count == 2)
}

@Test @MainActor func inboundSearchRejectsScopeAndNeverFallsBack() async throws {
    let legacy = ["noOwner","wrongKind","noRecipient","archived","wrongQuery","filter","foreignIdentity","legacy"]
    let page = ["503","owner","recipient","read","kind","pageStatus","category","expiry","proof","tail","collision"]
    let body = ["409","domain","revision","bodyOwner","bodyKind","bodyRecipient","bodyID","bodyState","bodyExpiry","quarantine"]
    for fault in legacy + page + body {
        let service = InboxProofService(fault)
        let model = try await inboundSearch(service)
        let reader = try #require(model.reader)
        let row = try #require(reader.page?.messages.first)
        let token = reader.fixtureTriagePageToken
        for _ in 0..<2 { #expect(await model.inboundSearchText(row, pageToken: token) == nil) }
        let count = legacy.contains(fault) ? 0 : page.contains(fault) ? 1 : 2
        #expect(await service.requests.count == count)
        #expect(reader.selection == nil && reader.body == nil)
    }
}

@Test @MainActor func inboundSearchDropsLateReadsAndRetiresUnauthorized() async throws {
    for fault in ["latePage","cancel","401"] {
        let service = InboxProofService(fault)
        let model = try await inboundSearch(service)
        let reader = try #require(model.reader)
        let row = try #require(reader.page?.messages.first)
        let token = reader.fixtureTriagePageToken
        let task = Task { await model.inboundSearchText(row, pageToken: token) }
        for _ in 0..<2000 {
            if await service.waiting { break }
            await Task.yield()
        }
        try #require(await service.waiting)
        if fault == "latePage" { await model.search("alert", in: .inbox) }
        else { task.cancel() }
        await service.release()
        #expect(await task.value == nil)
        #expect((model.reader == nil) == (fault == "401"))
        #expect(await service.requests.count == (fault == "latePage" ? 1 : 2))
    }
}

@Test @MainActor func inboundSearchPagesOnlyToTheSelectedHit() async throws {
    for (fault, count) in [("pagesTwo",2),("pagesThree",3)] {
        let service = InboxProofService(fault)
        let model = try await inboundSearch(service)
        let reader = try #require(model.reader)
        let row = try #require(reader.page?.messages.first)
        #expect(await service.requests.isEmpty)
        let value = await model.inboundSearchText(row, pageToken: reader.fixtureTriagePageToken)
        #expect(value == "incoming body")
        #expect(await service.requests == Array(repeating: "/api/workspace/mailbox/search", count: count)
                 + ["/api/workspace/mailbox/search/body"])
        #expect(reader.body == nil && reader.selection == nil && reader.page?.messages.first?.read == false)
    }
}

@Test @MainActor func inboundSearchPagingStopsWithoutReadingOrRetrying() async throws {
    let first = ["pagesTail","pagesOrder","pagesMixed","pagesPassed","pagesBroken"]
    let next = ["pagesThreeOverlap","pagesThreeOrder","pagesThreeLoop","pages409","pagesQuery","pagesScope",
                "pagesOwner","pagesAddress","pagesExpired","pagesKind"]
    for fault in first + next + ["pagesCap"] {
        let service = InboxProofService(fault)
        let model = try await inboundSearch(service)
        let reader = try #require(model.reader)
        let row = try #require(reader.page?.messages.first)
        let stamp = reader.fixtureTriagePageToken
        #expect(await model.inboundSearchText(row, pageToken: stamp) == nil, "\(fault)")
        #expect(!model.canVerifyInboundSearch(row, pageToken: stamp))
        #expect(await model.inboundSearchText(row, pageToken: stamp) == nil)
        let count = first.contains(fault) ? 1 : (fault == "pagesCap" ? 3 : 2)
        #expect(await service.requests == Array(repeating: "/api/workspace/mailbox/search", count: count), "\(fault)")
    }
}

@Test @MainActor func inboundSearchPagingRechecksBeforeEveryContinuation() async throws {
    for fault in ["pagesStale","pagesCancel","pages401"] {
        let service = InboxProofService(fault)
        let model = try await inboundSearch(service)
        let reader = try #require(model.reader)
        let row = try #require(reader.page?.messages.first)
        let task = Task { await model.inboundSearchText(row, pageToken: reader.fixtureTriagePageToken) }
        for _ in 0..<5000 {
            if await service.waiting { break }
            await Task.yield()
        }
        try #require(await service.waiting)
        if fault == "pagesStale" { await model.search("alert", in: .inbox) }
        else { task.cancel() }
        await service.release()
        #expect(await task.value == nil)
        #expect(await service.requests == Array(repeating: "/api/workspace/mailbox/search", count: 2))
        #expect((model.reader == nil) == (fault == "pages401"))
    }
}
#endif
