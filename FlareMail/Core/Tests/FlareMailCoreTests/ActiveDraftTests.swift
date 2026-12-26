#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import CryptoKit
import Testing
@testable import FlareMailCore

private actor DraftServer {
    private var signedIn = false
    var requests: [String] = []
    let mode: String
    init(_ mode: String) { self.mode = mode }

    private var release: CheckedContinuation<Void, Never>?
    func resumeDetail() { release?.resume(); release = nil }
    var pending: Bool { release != nil }

    private(set) var patches: [Data] = []
    private(set) var lookups = 0

    private func textRoute(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let method = request.httpMethod
        #expect(request.url?.query == "entityKind=draft&folder=drafts")
        if method == "GET", request.value(forHTTPHeaderField: "X-Draft-Operation-Id") == nil {
            #expect(request.httpBody == nil)
            if mode.hasSuffix("-old") { return .init(status: 503, body: Data()) }
            let owner = mode.hasSuffix("-foreign") ? "other" : "owner"
            let text = mode.hasSuffix("-different") ? "later" : "first"
            let edit = mode.hasSuffix("-invalid") ? "abc" : String(repeating: "b", count: 64)
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"subject":"Alpha","body":"\(text)","editRevision":"\(edit)","receipt":{
            "version":1,"entityKind":"draft","folder":"drafts","id":"draft-a","ownerUserId":"\(owner)",
            "status":"active","updatedAt":"2026-01-01T00:00:00.000Z","bodyRevision":null,"attachmentRevision":1}}}
            """.utf8))
        }
        if method == "PATCH" {
            #expect(request.value(forHTTPHeaderField: "Origin") == "https://draft.synthetic.example")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            patches.append(try #require(request.httpBody))
            if mode.hasSuffix("-late") || mode.hasSuffix("-401") {
                await withCheckedContinuation { release = $0 }
                if mode.hasSuffix("-401") { return .init(status: 401, body: Data()) }
            }
            if mode.hasSuffix("-conflict") {
                return .init(status: 409, body: Data(#"{"ok":false,"error":{"code":"DRAFT_TEXT_CONFLICT"}}"#.utf8))
            }
            if mode.contains("-lost") { throw URLError(.timedOut) }
        } else {
            #expect(method == "GET" && request.httpBody == nil)
            lookups += 1
        }
        let bytes = try #require(patches.first)
        let obj = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let operation = try #require(obj["operationId"] as? String)
        let issued = try #require(Int(operation.prefix(10)))
        if method == "GET" {
            #expect(request.value(forHTTPHeaderField: "X-Draft-Operation-Id") == operation)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            #expect(request.value(forHTTPHeaderField: "X-Draft-Request-SHA256") == digest)
            if mode.hasSuffix("-expired") { return .init(status: 410, body: Data()) }
            if mode.hasSuffix("-missing") { return .init(status: 404, body: Data()) }
        }
        let id = mode.hasSuffix("-wrong") ? "other" : "draft-a"
        let kind = mode.hasSuffix("-kind") ? "sent" : "draft"
        let rev = mode.hasSuffix("-revision") ? 2 : 1
        return .init(status: 200, body: Data("""
        {"ok":true,"data":{"operation":{"version":1,"outcome":"committed","operationId":"\(operation)",
        "entityKind":"\(kind)","folder":"drafts","id":"\(id)","ownerUserId":"owner","updatedAt":"2026-01-02T00:00:00.000Z",
        "bodyRevision":null,"attachmentRevision":\(rev),"expiresAt":\(issued + 86400)}}}
        """.utf8))
    }

    func serve(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == "draft.synthetic.example")
        let method = request.httpMethod ?? "GET"
        if url.path == "/api/workspace/session" {
            if method == "POST" { signedIn = true }
            if method == "DELETE" { signedIn = false }
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"authenticated":\(signedIn),"authMode":"local","authConfigured":true}}
            """.utf8))
        }
        if url.path == "/api/workspace/drafts/draft-a/text" { return try await textRoute(request) }
        #expect(method == "GET" && request.httpBody == nil)
        let route = url.path + "?" + (url.query ?? "")
        let row = #"{"id":"draft-a","source":"workspace","folder":"drafts","deliveryStatus":"draft","sentAt":"2026-01-01T00:00:00.000Z","subject":"Alpha","bcc":"hidden@example.invalid"}"#
        let checking = mode.hasPrefix("version-review")
        if checking, url.path == "/api/workspace/mail-identities" {
            #expect(url.query == nil)
            requests.append(route)
            if mode == "version-review-expire" { return .init(status: 401, body: Data()) }
            let owner = mode == "version-review-foreign" ? "other" : "owner"
            let name = mode == "version-review-renamed" ? "Changed" : "Library"
            let state = mode == "version-review-deleted" ? "deleted" : "active"
            return .init(status: 200, body: Data("""
            {"ok":true,"data":{"domains":[{"id":"d","owner_user_id":"owner","domain_name":"example.invalid"}],
            "addresses":[{"id":"sender","domain_id":"d","owner_user_id":"\(owner)","local_part":"library",
            "email":"library@example.invalid","display_name":"\(name)","lifecycle_status":"\(state)"}]}}
            """.utf8))
        }
        if mode.hasPrefix("version-"), url.path == "/api/workspace/mailbox",
           url.query?.hasPrefix("folder=drafts") == true {
            requests.append(route)
            let owner = mode == "version-foreignList" ? "other" : "owner"
            let kind = mode == "version-wrongKind" ? "message" : "draft"
            let star = route.hasSuffix("filter=starred")
            let page = """
            {"ok":true,"data":{"page":{"section":"drafts","folder":"drafts","query":"","filter":"\(star ? "starred" : "all")",
            "category":"all","limit":20,"identityFilter":null,"deliveryStatus":null,"labelId":null,"nextCursor":null,
            "hasMore":false,"messages":[\(row.dropLast()),"entityKind":"\(kind)","ownerUserId":"\(owner)","body":"","starred":true}]}}}
            """
            return .init(status: 200, body: Data(page.utf8))
        }
        if mode.hasPrefix("version-"), url.path == "/api/workspace/drafts/draft-a" {
            #expect(url.query == "active=1")
            let later = requests.contains(route)
            requests.append(route)
            if mode == "version-review-late", requests.count == 3 {
                await withCheckedContinuation { release = $0 }
            }
            if later && ["version-late", "version-401"].contains(mode) {
                await withCheckedContinuation { release = $0 }
            }
            if later, let code = Int(mode.dropFirst(8)) { return .init(status: code, body: Data()) }
            if later && mode == "version-review-conflict" { return .init(status: 409, body: Data()) }
            let different = later && mode != "version-same" && (!checking || mode == "version-review-new")
            let time = different && mode != "version-sameTime" ? "2026-01-01T00:00:00.001Z" : "2026-01-01T00:00:00.000Z"
            let body: Any = different && mode != "version-sameTime" ? "object-2" as Any : NSNull()
            let counter = different && mode != "version-sameTime" ? 2 : 1
            var receipt: [String: Any] = ["version": 1, "entityKind": "draft", "folder": "drafts", "id": "draft-a",
                "ownerUserId": "owner", "status": "active", "updatedAt": time, "bodyRevision": body, "attachmentRevision": counter]
            var message: [String: Any] = ["id": "draft-a", "folder": "drafts", "source": "workspace", "deliveryStatus": "draft",
                "subject": different ? "Beta" : "Alpha", "sentAt": time, "body": different ? "second" : "first", "starred": true]
            if mode == "version-stage" || checking {
                message.merge(["senderAddressId": NSNull(), "fromName": "", "fromEmail": "", "html": "",
                               "hasAttachments": false, "replyToAddresses": [], "toEmail": "", "cc": "", "bcc": "",
                               "toAddresses": [], "ccAddresses": [], "bccAddresses": []]) { _, new in new }
            }
            if checking && mode != "version-review-none" {
                message["senderAddressId"] = "sender"
                message["fromName"] = "Library"
                message["fromEmail"] = "library@example.invalid"
                if later && mode == "version-review-missing" { message["replyToAddresses"] = nil }
                if later && mode == "version-review-drift" { message["fromName"] = "Changed" }
            }
            if mode == "version-deleted" { message["deletedAt"] = time }
            if mode == "version-ambiguous" { message["ownerUserId"] = "other" }
            switch mode {
            case "version-wrongID": receipt["id"] = "b"
            case "version-body": receipt["bodyRevision"] = "other"
            case "version-noBody": receipt["bodyRevision"] = nil
            case "version-count": receipt["attachmentRevision"] = 9
            case "version-wrongTime": receipt["updatedAt"] = "2025-01-01T00:00:00.000Z"
            case "version-downgrade" where later: receipt["version"] = 0
            case "version-owner" where later: receipt["ownerUserId"] = "foreign"
            case "version-status": receipt["status"] = "trashed"
            case "version-folder": receipt["folder"] = "inbox"
            case "version-kind": receipt["entityKind"] = "message"
            default: break
            }
            var data: [String: Any] = ["message": message, "receipt": receipt, "bodyRevision": body, "attachmentRevision": counter]
            if mode == "version-stage" || checking { data["html"] = ""; data["attachments"] = [] }
            if mode == "version-missing" && later { data["receipt"] = nil }
            if mode == "version-mirror" { data["bodyRevision"] = nil }
            if mode == "version-invalid" { data["receipt"] = NSNull() }
            if mode == "version-overflow" {
                receipt["attachmentRevision"] = 9_007_199_254_740_992
                data["attachmentRevision"] = receipt["attachmentRevision"]
                data["receipt"] = receipt
            }
            return .init(status: 200, body: try JSONSerialization.data(withJSONObject: ["ok": true, "data": data]))
        }
        var data: String
        switch route {
        case "/api/workspace/mailbox?folder=drafts&limit=20&q=subject:%22A%2BB%20%26%20%E6%97%85%E8%A1%8C%22&filter=starred",
             "/api/workspace/mailbox?folder=drafts&limit=20&q=subject:%22A%2BB%20%26%20%E6%97%85%E8%A1%8C%22&filter=starred&cursor=abc_-",
             "/api/workspace/mailbox?folder=drafts&limit=20&filter=starred":
            if mode == "lateSearch" || mode == "late401" {
                await withCheckedContinuation { release = $0 }
            }
            if mode == "rejectedSearch" || mode == "late401" {
                requests.append(route)
                return .init(status: mode == "late401" ? 401 : 500, body: Data())
            }
            let next = route.hasSuffix("abc_-")
            let marked = String(row.dropLast()) + #","starred":true}"#
            let item = next ? marked.replacingOccurrences(of: "draft-a", with: "draft-b") : marked
            let query = route.contains("&q=") ? #"subject:\"A+B & 旅行\""# : ""
            data = """
            {"page":{"folder":"drafts","limit":20,"query":"\(query)","filter":"starred","category":"all",
            "identityFilter":null,"deliveryStatus":null,"messages":[\(item)],"hasMore":\(!next),
            "nextCursor":\(next ? "null" : #""abc_-""#)}}
            """
            if mode == "changedQuery" { data = data.replacingOccurrences(of: "A+B", with: "A B") }
            if mode == "widerFilter" { data = data.replacingOccurrences(of: #""filter":"starred""#, with: #""filter":"all""#) }
            if mode == "wrongStar" { data = data.replacingOccurrences(of: #""starred":true"#, with: #""starred":false"#) }
            if mode == "label" { data = data.replacingOccurrences(of: #""identityFilter":null"#, with: #""identityFilter":null,"labelId":"wrong""#) }
        case "/api/workspace/mailbox?folder=drafts&limit=20", "/api/workspace/mailbox?folder=drafts&limit=20&cursor=abc_-":
            let next = route.hasSuffix("abc_-")
            let item = next && mode != "duplicate" ? row.replacingOccurrences(of: "draft-a", with: "draft-b") : row
            let more = mode != "empty" && (!next || mode == "cycle")
            data = """
            {"page":{"folder":"drafts","limit":20,"query":"","filter":"all","category":"all","identityFilter":null,"deliveryStatus":null,"messages":[\(mode == "empty" ? "" : item)],"hasMore":\(more),"nextCursor":\(more ? #""abc_-""# : "null")}}
            """
            if mode == "scoped" { data = data.replacingOccurrences(of: #""identityFilter":null"#, with: #""identityFilter":{}"#) }
            if mode == "wrong" { data = data.replacingOccurrences(of: "drafts", with: "sent") }
            if mode == "unsafe" { data = data.replacingOccurrences(of: "draft-a", with: "../other") }
        case "/api/workspace/drafts/draft-a?active=1":
            if ["delayed", "delayedRecipients", "delayedExpiry"].contains(mode) {
                await withCheckedContinuation { release = $0 }
            }
            if mode == "delayedExpiry" { return .init(status: 401, body: Data()) }
            if mode == "expired" || mode == "deleted" {
                requests.append(route)
                return .init(status: mode == "expired" ? 401 : 404, body: Data())
            }
            let detail = row.dropLast() + #","body":"<b>literal</b>"}"#
            data = """
            {"message":\(detail),"html":"never","attachments":[{"downloadUrl":"https://blocked.invalid"}],"bodyRevision":"opaque","attachmentRevision":2}
            """
            if ["recipients", "delayedRecipients", "lostStar", "searchRecipients", "staleRecipients", "conflict"].contains(mode) {
                let group = #""toEmail":"main@example.invalid","toAddresses":[{"email":"main@example.invalid","name":""}],"cc":"Team <copy@example.invalid>","ccAddresses":[{"email":"copy@example.invalid","name":"Team"}],"bccAddresses":[{"email":"hidden@example.invalid","name":""}]"#
                data = data.replacingOccurrences(of: #""body":"#, with: group + #","body":"#)
                if mode == "staleRecipients" { data = data.replacingOccurrences(of: "Alpha", with: "Other") }
                if mode == "conflict" { data = data.replacingOccurrences(of: #""bcc":"hidden"#, with: #""bcc":"unexpected"#) }
            }
            if mode == "search" || mode == "searchRecipients" { data = data.replacingOccurrences(of: #""body":"#, with: #""starred":true,"body":"#) }
            if mode == "mismatch" { data = data.replacingOccurrences(of: "draft-a", with: "draft-b") }
            if mode == "oversized" { data = data.replacingOccurrences(of: "literal", with: String(repeating: "a", count: 262145)) }
            if mode == "changed" { data = data.replacingOccurrences(of: "2026", with: "2025") }
        default:
            let response = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: response.status, body: response.data)
        }
        requests.append(route)
        return .init(status: 200, body: Data("{\"ok\":true,\"data\":\(data)}".utf8))
    }
}

@Test @MainActor func activeDraftBrowserIsExplicitAndScoped() async throws {
    let (model, server) = try await draftBrowser("")
    #expect(await server.requests.isEmpty)
    await model.openServerDraft(id: "draft-a")
    #expect(await server.requests.isEmpty)
    await model.loadServerDrafts()
    #expect(model.serverDrafts.map(\.id) == ["draft-a"])
    await model.loadServerDrafts(more: true)
    #expect(model.serverDrafts.map(\.id) == ["draft-a", "draft-b"])
    #expect(!model.hasMoreDrafts)
    await model.openServerDraft(id: "draft-a")
    #expect(model.serverDraftText == "<b>literal</b>")
    #expect(!model.mailboxEditsEnabled)
    model.clearServerDrafts()
    #expect(model.serverDraftText == nil && model.serverDrafts.isEmpty)
    #expect(await server.requests.count == 3)
}

@MainActor private func draftBrowser(_ mode: String) async throws -> (SelfHostedInbox, DraftServer) {
    let server = DraftServer(mode)
    let origin = try SelfHostedOrigin("https://draft.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await server.serve($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    await model.signIn(username: "fixture", password: "synthetic-only")
    try #require(model.status == .ready)
    return (model, server)
}

@MainActor private func localReview(_ mode: String) async throws -> (SelfHostedInbox, DraftServer, LocalDraftStage) {
    let (model, server) = try await draftBrowser("version-review" + mode)
    await model.loadServerDrafts()
    await model.openServerDraft(id: "draft-a")
    var draft = try #require(model.localDraftStage)
    draft.subject = "My edit"
    return (model, server, draft)
}

@Test @MainActor func textSaveNeedsConsentAndOneTypedFrozenOperation() async throws {
    let (model, server, source) = try await localReview("-text")
    var edit = source
    edit.body = "Changed 旅行"
    let preview = try #require(edit.preview)
    #expect(await model.prepareTextSave(preview) == nil)
    model.setMailboxEditsEnabled(true)
    let cancelled = try #require(await model.prepareTextSave(preview))
    model.cancelTextReview()
    await model.confirmTextSave(cancelled)
    let revoked = try #require(await model.prepareTextSave(preview))
    model.setMailboxEditsEnabled(false)
    model.setMailboxEditsEnabled(true)
    await model.confirmTextSave(revoked)
    #expect(await server.patches.isEmpty)
    let review = try #require(await model.prepareTextSave(preview))
    edit.subject = "Typing later"
    await model.confirmTextSave(review)
    await model.confirmTextSave(review)
    #expect(model.textSaveStatus == .committed && edit.subject == "Typing later")
    let writes = await server.patches
    #expect(writes.count == 1)
    let first = try #require(writes.first)
    let payload = try #require(JSONSerialization.jsonObject(with: first) as? [String: Any])
    #expect(Set(payload.keys) == ["operationId","ownerUserId","bodyRevision","attachmentRevision",
                                   "editRevision","expectedUpdatedAt","subject","body"])
    #expect(payload["subject"] as? String == "My edit" && payload["body"] as? String == "Changed 旅行")
    #expect(payload["ownerUserId"] as? String == "owner" && payload["bodyRevision"] is NSNull)
    #expect(payload["expectedUpdatedAt"] as? String == "2026-01-01T00:00:00.000Z")
    #expect(payload["attachmentRevision"] as? Int == 1 && payload["editRevision"] as? String == String(repeating: "b", count: 64))
    #expect(await model.prepareTextSave(preview) == nil)
}

@Test @MainActor func textSaveRejectsUnsupportedOrStaleSnapshots() async throws {
    for mode in ["-old", "-different", "-invalid", "-foreign"] {
        let (model, server, edit) = try await localReview("-text" + mode)
        model.setMailboxEditsEnabled(true)
        let preview = try #require(edit.preview)
        #expect(await model.prepareTextSave(preview) == nil)
        #expect(await server.patches.isEmpty)
        #expect(model.serverDraftText == "first" && edit.isDirty)
    }
    let (model, server, edit) = try await localReview("-text")
    model.setMailboxEditsEnabled(true)
    let preview = try #require(edit.preview)
    let review = try #require(await model.prepareTextSave(preview))
    model.closeServerDraft()
    await model.openServerDraft(id: "draft-a")
    await model.confirmTextSave(review)
    #expect(await server.patches.isEmpty)
}

@Test @MainActor func textSaveOnlyReconcilesByFrozenDigest() async throws {
    for mode in ["-lost", "-lost-expired", "-lost-missing", "-lost-wrong", "-wrong", "-kind", "-revision", "-conflict"] {
        let (model, server, edit) = try await localReview("-text" + mode)
        model.setMailboxEditsEnabled(true)
        let preview = try #require(edit.preview)
        let review = try #require(await model.prepareTextSave(preview))
        await model.confirmTextSave(review)
        #expect(model.textSaveStatus == (mode == "-conflict" ? .conflict : .unknown))
        #expect(await model.prepareTextSave(preview) == nil)
        if mode.hasPrefix("-lost") {
            model.closeServerDraft()
            await model.openServerDraft(id: "draft-a")
            #expect(model.textSaveStatus == .unknown)
            await model.lookupTextSave()
            #expect(model.textSaveStatus == (mode == "-lost" ? .committed : mode == "-lost-expired" ? .expired : .unknown))
            #expect(await server.lookups == 1)
        }
        #expect(await server.patches.count == 1)
    }
}

@Test @MainActor func textSaveHandlesRaceAndLateRetirement() async throws {
    for mode in ["-late", "-401"] {
        let (model, server, edit) = try await localReview("-text" + mode)
        model.setMailboxEditsEnabled(true)
        let preview = try #require(edit.preview)
        let review = try #require(await model.prepareTextSave(preview))
        let sending = Task { await model.confirmTextSave(review) }
        for _ in 0..<1000 {
            if await server.pending { break }
            await Task.yield()
        }
        try #require(await server.pending)
        await model.confirmTextSave(review)
        #expect(await model.prepareTextSave(preview) == nil)
        model.setMailboxEditsEnabled(false)
        sending.cancel()
        await server.resumeDetail()
        await sending.value
        #expect(await server.patches.count == 1)
        if mode == "-401" { #expect(model.reader == nil) }
        else { #expect(model.textSaveStatus == .unknown) }
    }
}

@Test @MainActor func draftChangeCheckUsesOnlyExplicitReadsAndNeverSaves() async throws {
    for (mode, expected) in [("", LocalDraftStage.Check.match), ("-none", .noSender),
                             ("-renamed", .senderMismatch), ("-deleted", .senderMismatch),
                             ("-foreign", .senderMismatch), ("-expire", .unverified),
                             ("-conflict", .unverified), ("-missing", .unverified), ("-drift", .unverified)] {
        let (model, server, draft) = try await localReview(mode)
        let preview = try #require(draft.preview)
        #expect(!model.mailboxEditsEnabled && model.localDraftStage?.id == draft.id)
        let result = await model.checkDraftChanges(preview)
        if mode == "-expire" {
            #expect(result == nil && model.reader == nil && model.localDraftStage == nil)
        } else {
            #expect(result == expected)
            #expect(model.localDraftStage?.id == draft.id && model.serverDraftText == "first")
        }
        let lookup = !["-none", "-missing", "-conflict", "-drift"].contains(mode)
        let routes = await server.requests
        #expect(routes.count == (lookup ? 4 : 3))
        #expect(routes.last == (lookup ? "/api/workspace/mail-identities?" : "/api/workspace/drafts/draft-a?active=1"))
        #expect(preview.subject == "My edit")
    }
}

@Test @MainActor func draftChangeCheckDistinguishesThreeWayTextWithoutReplacingEdits() async throws {
    let (model, server, draft) = try await localReview("-new")
    var editing = draft
    let preview = try #require(editing.preview)
    editing.body = "More typing"
    #expect(await model.checkDraftChanges(preview) == .changed(subject: .diverged, body: .serverOnly))
    editing.subject = "Beta"
    editing.body = "second"
    let matching = try #require(editing.preview)
    #expect(await model.checkDraftChanges(matching) == .changed(subject: .sameEdit, body: .sameEdit))
    #expect(model.selectedServerDraft?.subject == "Alpha" && model.serverDraftText == "first")
    #expect(preview.body == "first" && preview.subject == "My edit")
    #expect(await server.requests.count == 4)
}

@Test @MainActor func draftChangeCheckFencesLaterEditorsRevocationCancellationAndReopen() async throws {
    for action in ["supersede", "revoke", "cancel", "reopen"] {
        let (model, server, draft) = try await localReview("-late")
        model.setMailboxEditsEnabled(true)
        let old = try #require(draft.preview)
        let check = Task { await model.checkDraftChanges(old) }
        for _ in 0..<10000 {
            if await server.pending { break }
            await Task.yield()
        }
        try #require(await server.pending)
        var second = draft
        second.body = "Later typing"
        if action == "supersede" {
            let current = try #require(second.preview)
            #expect(await model.checkDraftChanges(current) == .match)
        } else if action == "revoke" {
            model.setMailboxEditsEnabled(false)
            model.setMailboxEditsEnabled(true)
        } else if action == "cancel" {
            check.cancel()
        } else {
            model.closeServerDraft()
            await model.openServerDraft(id: "draft-a")
            #expect(model.localDraftStage?.id != draft.id)
            #expect(await model.checkDraftChanges(old) == nil)
        }
        await server.resumeDetail()
        #expect(await check.value == nil)
        #expect(second.body == "Later typing" && model.serverDraftText == "first")
        #expect(await server.requests.count == (action == "supersede" ? 5 : action == "reopen" ? 4 : 3))
    }
}

@Test @MainActor func localDraftIsBoundToOneOpeningWithoutExtraRequests() async throws {
    let (model, server) = try await draftBrowser("version-stage")
    await model.loadServerDrafts()
    #expect(model.localDraftStage == nil)
    await model.openServerDraft(id: "draft-a")
    let token = try #require(model.draftCheckToken)
    var stage = try #require(model.localDraftStage)
    stage.subject = "Changed"
    let preview = try #require(stage.preview)
    #expect(model.selectedServerDraft?.subject == "Alpha")
    #expect(model.localDraftStage?.id == stage.id)
    #expect(await server.requests.count == 2)
    await model.checkDraftVersion(token: token)
    #expect(model.localDraftStage == nil)
    model.switchDraftVersion(token: token)
    let next = try #require(model.localDraftStage)
    #expect(next.id != stage.id && preview.subject == "Changed" && next.subject == "Beta")
    model.closeServerDraft()
    #expect(model.localDraftStage == nil)
    #expect(await server.requests.count == 3)
}

@Test @MainActor func draftVersionComparisonKeepsTheOriginalAndSwitchesLocally() async throws {
    for mode in ["same", "new"] {
        let (model, server) = try await draftBrowser("version-" + mode)
        await model.loadServerDrafts()
        await model.openServerDraft(id: "draft-a")
        let token = try #require(model.draftCheckToken)
        #expect(model.serverDraftText == "first" && model.draftComparison == .opened)
        #expect(await server.requests.count == 2)
        await model.checkDraftVersion(token: token)
        #expect(model.serverDraftText == "first")
        #expect(model.draftComparison == (mode == "same" ? .unchanged : .available))
        if mode == "new" {
            model.switchDraftVersion(token: token)
            #expect(model.serverDraftText == "second" && model.selectedServerDraft?.subject == "Beta")
            #expect(model.draftComparison == .newer)
            model.switchDraftVersion(token: token)
            #expect(model.serverDraftText == "first" && model.selectedServerDraft?.subject == "Alpha")
        }
        model.closeServerDraft()
        await model.checkDraftVersion(token: token)
        #expect(model.draftCheckToken == nil && model.serverDraftText == nil)
        #expect(await server.requests.count == 3)
    }
}

@Test @MainActor func draftVersionsRejectForeignInconsistentAndObsoleteEvidence() async throws {
    for fault in ["foreignList", "wrongKind", "wrongID", "body", "noBody", "mirror", "count", "wrongTime",
                  "status", "folder", "kind", "deleted", "ambiguous", "overflow", "invalid"] {
        let (model, _) = try await draftBrowser("version-" + fault)
        await model.loadServerDrafts()
        await model.openServerDraft(id: "draft-a")
        #expect(model.serverDraftFailure && model.serverDraftText == nil, "Accepted \(fault)")
    }
    for fault in ["sameTime", "downgrade", "owner", "missing", "404", "409", "503"] {
        let (model, server) = try await draftBrowser("version-" + fault)
        await model.loadServerDrafts()
        await model.openServerDraft(id: "draft-a")
        let token = try #require(model.draftCheckToken)
        await model.checkDraftVersion(token: token)
        #expect(model.serverDraftFailure && model.selectedServerDraft == nil && model.draftCheckToken == nil)
        #expect(await server.requests.count == 3)
    }
}

@Test @MainActor func draftVersionsDoNotBroadenSearchOrLegacyReads() async throws {
    for mode in ["", "version-new"] {
        let (model, server) = try await draftBrowser(mode)
        if mode.isEmpty { await model.loadServerDrafts() }
        else { await model.searchServerDrafts(MailboxSearchForm(), starredOnly: true) }
        await model.openServerDraft(id: "draft-a")
        #expect(model.serverDraftText != nil && model.draftCheckToken == nil)
        await model.checkDraftVersion(token: UUID())
        #expect(await server.requests.count == 2)
    }
}

@Test @MainActor func draftVersionCheckRetiresLateReadsAndExpiredSessions() async throws {
    for mode in ["version-late", "version-401"] {
        let (model, server) = try await draftBrowser(mode)
        await model.loadServerDrafts()
        await model.openServerDraft(id: "draft-a")
        let token = try #require(model.draftCheckToken)
        let task = Task { await model.checkDraftVersion(token: token) }
        for _ in 0..<2000 {
            if await server.pending { break }
            await Task.yield()
        }
        try #require(await server.pending)
        await model.checkDraftVersion(token: token)
        model.closeServerDraft()
        task.cancel()
        await server.resumeDetail()
        await task.value
        #expect(await server.requests.count == 3)
        #expect(model.serverDraftText == nil && !model.serverDraftLoading)
        #expect((model.reader == nil) == (mode == "version-401"))
    }
}

@Test @MainActor func activeDraftReaderRejectsUnprovenContent() async throws {
    for mode in ["empty", "wrong", "unsafe", "scoped", "duplicate", "cycle", "mismatch", "changed", "oversized", "deleted", "expired"] {
        let (model, _) = try await draftBrowser(mode)
        await model.loadServerDrafts()
        if mode == "duplicate" || mode == "cycle" { await model.loadServerDrafts(more: true) }
        else { await model.openServerDraft(id: "draft-a") }
        #expect(model.serverDraftText == nil)
        if mode == "expired" { #expect(model.reader == nil && model.serverDrafts.isEmpty) }
        else { #expect(model.serverDraftFailure == (mode != "empty")) }
    }
}

@Test @MainActor func activeDraftDismissalRejectsLateDetail() async throws {
    let (model, server) = try await draftBrowser("delayed")
    await model.loadServerDrafts()
    let read = Task { await model.openServerDraft(id: "draft-a") }
    for _ in 0..<1000 {
        if await server.pending { break }
        await Task.yield()
    }
    try #require(await server.pending)
    model.clearServerDrafts()
    await server.resumeDetail()
    await read.value
    #expect(model.serverDraftText == nil && model.serverDrafts.isEmpty)
    #expect(model.selectedServerDraft == nil && !model.serverDraftLoading)
}
private func draftCriteria() -> MailboxSearchForm {
    var criteria = MailboxSearchForm()
    criteria.subject = " A+B & 旅行 "
    return criteria
}

@Test @MainActor func draftSearchRetainsScopeThroughPagingReadingAndRefresh() async throws {
    let (model, server) = try await draftBrowser("search")
    await model.searchServerDrafts(draftCriteria(), starredOnly: true)
    #expect(model.draftSearch.query == #"subject:"A+B & 旅行""#)
    #expect(model.draftSearch.starredOnly && model.hasMoreDrafts)
    await model.loadServerDrafts(more: true)
    #expect(model.serverDrafts.map(\.id) == ["draft-a", "draft-b"])
    await model.openServerDraft(id: "draft-a")
    #expect(model.serverDraftText == nil)
    model.selectDraftHit(try #require(model.serverDrafts.first))
    let hit = try #require(model.draftHit)
    #expect(!model.canVerifyDraftHit(hit))
    await model.verifyDraftHit(hit)
    #expect(model.draftHitText == nil && model.serverDraftRecipients == nil)
    #expect(await server.requests.count == 2)
    model.closeServerDraft()
    #expect(model.serverDrafts.count == 2 && !model.hasMoreDrafts)
    await model.loadServerDrafts()
    #expect(model.hasMoreDrafts && model.serverDrafts.count == 1)
    await model.searchServerDrafts(MailboxSearchForm(), starredOnly: true)
    #expect(model.draftSearch.starredOnly && model.draftSearch.query.isEmpty)
    await model.openServerDraft(id: "draft-a")
    #expect(model.serverDraftText == "<b>literal</b>")
    model.closeServerDraft()
    await model.resetServerDraftSearch()
    #expect(!model.draftSearch.applied && !model.serverDraftFailure)
    let requests = await server.requests
    #expect(requests.count == 6)
    #expect(requests.first == requests.dropFirst(2).first)
    #expect(requests.last == "/api/workspace/mailbox?folder=drafts&limit=20")
    #expect(model.folder == .inbox && !model.mailboxEditsEnabled && model.activeSearch.isEmpty)
}

@Test @MainActor func draftSearchRejectsUnprovenScopesAndInvalidInput() async throws {
    for mode in ["changedQuery", "widerFilter", "wrongStar", "label", "rejectedSearch", "missingDetailStar"] {
        let (model, server) = try await draftBrowser(mode)
        await model.searchServerDrafts(mode == "missingDetailStar" ? MailboxSearchForm() : draftCriteria(), starredOnly: true)
        if mode == "missingDetailStar" { await model.openServerDraft(id: "draft-a") }
        else { #expect(model.serverDrafts.isEmpty) }
        #expect(model.serverDraftFailure && model.draftSearch.applied && model.serverDraftText == nil)
        #expect(await server.requests.count == (mode == "missingDetailStar" ? 2 : 1))
    }
    let (model, server) = try await draftBrowser("")
    var criteria = MailboxSearchForm()
    criteria.subject = #"Library" is:trash"#
    #expect(ActiveDraft.Search(criteria, starredOnly: false)?.query == #"subject:"Library\" is:trash""#)
    criteria.subject = String(repeating: "旅", count: 200)
    await model.searchServerDrafts(criteria, starredOnly: true)
    #expect(await server.requests.isEmpty)
}

@Test @MainActor func draftSearchDropsLateResponsesButRetiresExpiredSession() async throws {
    for mode in ["lateSearch", "late401"] {
        let (model, server) = try await draftBrowser(mode)
        let read = Task { await model.searchServerDrafts(draftCriteria(), starredOnly: true) }
        for _ in 0..<2000 {
            if await server.pending { break }
            await Task.yield()
        }
        try #require(await server.pending)
        model.clearServerDrafts()
        if mode == "late401" { read.cancel() }
        await server.resumeDetail()
        await read.value
        #expect(!model.draftSearch.applied && !model.serverDraftLoading && model.serverDrafts.isEmpty)
        #expect((model.reader == nil) == (mode == "late401"))
    }
}

@Test @MainActor func draftRecipientsUseOnlyTheSelectedDetailAndClearOnExit() async throws {
    let (model, server) = try await draftBrowser("recipients")
    await model.loadServerDrafts()
    #expect(model.serverDraftRecipients == nil)
    #expect(!String(reflecting: model.serverDrafts).contains("hidden@example.invalid"))
    await model.openServerDraft(id: "draft-a")
    let value = try #require(model.serverDraftRecipients)
    #expect(value.to == ["main@example.invalid"])
    #expect(value.cc == ["copy@example.invalid"])
    #expect(value.bcc == ["hidden@example.invalid"])
    #expect(await server.requests == ["/api/workspace/mailbox?folder=drafts&limit=20",
                                       "/api/workspace/drafts/draft-a?active=1"])
    #expect(!model.mailboxEditsEnabled)
    model.closeServerDraft()
    #expect(model.serverDraftRecipients == nil && model.serverDraftText == nil)
    await model.openServerDraft(id: "draft-a")
    #expect(model.serverDraftRecipients?.id != value.id && model.serverDraftRecipients != nil)
    await model.signOut()
    #expect(model.serverDraftRecipients == nil && model.selectedServerDraft == nil)
}

@Test @MainActor func draftRecipientsRespectStarOnlyAndLegacyText() async throws {
    for mode in ["", "conflict", "staleRecipients", "lostStar", "searchRecipients"] {
        let (model, _) = try await draftBrowser(mode)
        if mode == "lostStar" || mode == "searchRecipients" {
            await model.searchServerDrafts(MailboxSearchForm(), starredOnly: true)
        } else {
            await model.loadServerDrafts()
        }
        await model.openServerDraft(id: "draft-a")
        #expect((model.serverDraftRecipients != nil) == (mode == "searchRecipients"))
        if mode == "staleRecipients" || mode == "lostStar" {
            #expect(model.serverDraftText == nil && model.serverDraftFailure)
        } else {
            #expect(model.serverDraftText == "<b>literal</b>" && !model.serverDraftFailure)
        }
    }
}

@Test @MainActor func draftRecipientsRejectLateResponsesAndRetireDelayedExpiry() async throws {
    for mode in ["delayedRecipients", "delayedExpiry"] {
        let (model, server) = try await draftBrowser(mode)
        await model.loadServerDrafts()
        let read = Task { await model.openServerDraft(id: "draft-a") }
        for _ in 0..<2000 {
            if await server.pending { break }
            await Task.yield()
        }
        try #require(await server.pending)
        model.clearServerDrafts()
        if mode == "delayedExpiry" { read.cancel() }
        await server.resumeDetail()
        await read.value
        #expect(model.serverDraftText == nil && model.serverDraftRecipients == nil)
        #expect(model.selectedServerDraft == nil && !model.serverDraftLoading)
        #expect((model.reader == nil) == (mode == "delayedExpiry"))
    }
}

@Test func draftRecipientsRequireCompleteConsistentGroups() throws {
    let first = ["name": "", "email": "a@example.invalid"]
    let copy = ["name": "Team, East", "email": "b@example.invalid"]
    let blind = ["name": "测试", "email": "c@example.invalid"]
    let base: [String: Any] = ["toEmail": first["email"]!, "toAddresses": [first],
        "cc": #""Team, East" <b@example.invalid>"#, "ccAddresses": [copy],
        "bcc": "测试 <c@example.invalid>", "bccAddresses": [blind]]
    func decode(_ fields: [String: Any]) throws -> DraftRecipients? {
        try? JSONDecoder().decode(DraftRecipients.self, from: JSONSerialization.data(withJSONObject: fields))
    }
    let good = try #require(try decode(base))
    #expect(good.to == ["a@example.invalid"] && good.bcc == ["c@example.invalid"])
    #expect(!String(reflecting: good).contains("Team, East"))
    for key in base.keys {
        var missing = base
        missing[key] = nil
        #expect(try decode(missing) == nil)
    }
    var empty: [String: Any] = ["toEmail": "", "cc": "", "bcc": "", "toAddresses": [], "ccAddresses": [], "bccAddresses": []]
    let blank = try #require(try decode(empty))
    #expect(blank.to.isEmpty && blank.cc.isEmpty && blank.bcc.isEmpty)
    empty["bcc"] = base["bcc"]
    empty["bccAddresses"] = [blind]
    #expect(try decode(empty)?.bcc == ["c@example.invalid"])
    for change: [String: Any] in [
        ["toEmail": "hidden@example.invalid"], ["cc": ""], ["bcc": ""], ["bccAddresses": []],
        ["bcc": "a@example.invalid", "bccAddresses": [first]], ["ccAddresses": [first, copy]],
        ["ccAddresses": "b@example.invalid"], ["toAddresses": [first, first]], ["bccAddresses": [NSNull()]]
    ] {
        #expect(try decode(base.merging(change) { _, new in new }) == nil)
    }
    for bad in ["a\n@example.invalid", "a\u{202E}@example.invalid", "bad", "a..b@example.invalid", "a@example..invalid"] {
        var row = base
        row["toEmail"] = bad
        row["toAddresses"] = [["name": "", "email": bad]]
        #expect(try decode(row) == nil)
    }
    for count in [50, 51] {
        var rows = empty
        rows["bccAddresses"] = (0..<count).map { ["name": "", "email": "n\($0)@example.invalid"] }
        rows["bcc"] = (0..<count).map { "n\($0)@example.invalid" }.joined(separator: ", ")
        #expect(try decode(rows)?.bcc.count == (count == 50 ? 50 : nil))
    }
}
#endif
