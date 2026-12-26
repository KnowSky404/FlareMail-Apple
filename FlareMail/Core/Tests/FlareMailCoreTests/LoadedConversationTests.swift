#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

private let root = #"""
{"id":"email:a","folder":"inbox","source":"inbound","fromName":"Desk","fromEmail":"desk@example.test",
"recipientAddressId":"desk","envelopeRecipient":"me@example.test","toEmail":"me@example.test",
"subject":"Update","body":"","preview":"","sentAt":"2026-04-01T00:00:00Z","read":false,"archivedAt":null,
"messageId":"<Root@example.test>","threadKey":"rfc:root@example.test"}
"""#
private let reply = root.replacingOccurrences(of: "email:a", with: "email:b")
    .replacingOccurrences(of: "<Root@example.test>", with: #"<b@example.test>","references":"<root@example.test>"#)
private let unrelated = root.replacingOccurrences(of: "email:a", with: "email:c")
    .replacingOccurrences(of: "Root@", with: "other@").replacingOccurrences(of: "root@", with: "other@")

private func response(_ rows: [String], folder: String = "inbox", filter: String = "all",
                      cursor: String? = nil) -> ReadOnlyClient.Response {
    let json = """
    {"ok":true,"data":{"page":{"folder":"\(folder)","limit":40,"query":"","filter":"\(filter)",
    "category":"all","identityFilter":null,"deliveryStatus":null,"messages":[\(rows.joined(separator: ","))],
    "nextCursor":\(cursor.map { "\"\($0)\"" } ?? "null"),"hasMore":\(cursor != nil)}}}
    """
    return .init(status: 200, data: Data(json.utf8))
}

@MainActor private func reader(_ get: @escaping ReadOnlyClient.AuthorizedGET) throws -> OfflineReadPresentation {
    let origin = URL(string: "https://mail.example.test")!
    return OfflineReadPresentation(client: try ReadOnlyClient(
        origin: origin, ownerID: "synthetic", session: .authorized(
            origin: origin, ownerID: "synthetic", capabilities: [.mailbox], expiresAt: .distantFuture
        ), authorizedGET: get))
}

@MainActor @Test func loadedConversationFollowsPagesAndVisibleReadState() async throws {
    actor Requests {
        var queries: [String] = []
        func get(_ url: URL) -> ReadOnlyClient.Response {
            queries.append(url.query ?? "")
            return queries.count == 1 ? response([reply, unrelated], filter: "unread", cursor: "next")
                : response([root], filter: "unread")
        }
    }
    let requests = Requests()
    let model = try reader { await requests.get($0) }
    await model.load(.inbox, filter: .unread)
    #expect(model.loadedConversations.isEmpty)
    let load = model.latestMailboxLoadID
    await model.loadMore()
    #expect(model.latestMailboxLoadID == load)
    #expect(model.loadedConversations.map { $0.rows.map(\.id) } == [["email:b", "email:a"], ["email:c"]])
    #expect(model.loadedConversations.first?.unread == 2)
    #expect(model.page?.messages.map(\.id) == ["email:b", "email:c", "email:a"])
    #expect(model.selection == nil && model.body == nil)
    model.applyConfirmedRead(rowID: "email:a", pageToken: model.fixtureTriagePageToken)
    #expect(model.loadedConversations.isEmpty)
    #expect(await requests.queries == ["folder=inbox&filter=unread", "folder=inbox&filter=unread&cursor=next"])
}

@MainActor @Test func loadedConversationArchiveScopeAndExpiry() async throws {
    let rows = [root, reply.replacingOccurrences(of: "references", with: "inReplyTo")
        .replacingOccurrences(of: "false", with: "true")].map {
        $0.replacingOccurrences(of: "null", with: "\"2026-04-01T01:00:00Z\"")
    }
    let model = try reader { url in
        if url.query == "folder=inbox" { return .init(status: 401, data: Data()) }
        return response(rows, folder: "archive")
    }
    await model.load(.archive)
    #expect(model.loadedConversations.first?.unread == 1)
    let load = model.latestMailboxLoadID
    await model.load(.archive, query: "is:trash")
    #expect(model.latestMailboxLoadID != load && model.loadedConversations.isEmpty)
    await model.load(.archive)
    #expect(model.loadedConversations.count == 1)
    await model.load(.inbox)
    #expect(model.loadedConversations.isEmpty && model.page == nil)
}

@MainActor @Test func loadedConversationCannotInferLinksFromSubjectOrAmbiguousScope() async throws {
    for (before, after) in [
        ("desk@", "other@"), ("\"desk\"", "\"other\""), ("\"desk\"", "null"),
        ("me@", "other@"), ("\"envelopeRecipient\":\"me@", "\"envelopeRecipient\":\"other@"),
        ("<b@", "<root@"), ("rfc:", "subject:"), ("<root@", "<another@"),
        ("<root@", "<invalid> <root@"), ("references", "missing"), ("threadKey", "ignored"),
        ("\"rfc:root@example.test\"", "123"), ("inbound", "workspace"),
        ("\"archivedAt\":null", "\"archivedAt\":\"2026-04-01T01:00:00Z\"")
    ] {
        let changed = reply.replacingOccurrences(of: before, with: after)
        let model = try reader { _ in response([root, changed]) }
        await model.load(.inbox)
        #expect(model.page?.messages.count == 2)
        #expect(model.loadedConversations.isEmpty, "Unexpected grouping for \(before)")
    }
    let duplicate = reply.replacingOccurrences(of: "email:b", with: "email:d")
    let model = try reader { _ in response([root, reply, duplicate]) }
    await model.load(.inbox)
    #expect(model.loadedConversations.isEmpty)
    let mismatch = try reader { _ in response([root, reply]) }
    await mismatch.load(.inbox, filter: .unread)
    #expect(mismatch.loadedConversations.isEmpty)
    await mismatch.load(.inbox)
    #expect(mismatch.loadedConversations.count == 1)
    await mismatch.signOut()
    #expect(mismatch.loadedConversations.isEmpty)
}
#endif
