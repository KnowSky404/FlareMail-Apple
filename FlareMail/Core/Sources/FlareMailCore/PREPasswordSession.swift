import Foundation

/// A scoped ordinary-password PRE session. The transport owns session cookies.
/// This is not integrated into the standard app or workspace data client.
#if FLAREMAIL_DRAFT_SIMULATION
#if !DEBUG || (!targetEnvironment(simulator) && !os(macOS)) || !FLAREMAIL_SELF_HOSTED || !FLAREMAIL_INTERNAL_FEATURE || FLAREMAIL_INTERNAL_OUTBOUND || FLAREMAIL_INTERNAL_FEATURE_UI_TEST || FLAREMAIL_LOOPBACK_TLS_TEST
#error("Use the dedicated Debug draft simulation profile only.")
#endif
#endif

actor PREPasswordSession {
    enum Failure: Error, Equatable {
        case invalidOrigin, unsupported, denied, rateLimited, invalidResponse, superseded
        case revocationUnconfirmed
    }

    struct Reply: Sendable {
        let status: Int
        let body: Data
        var htmlUTF8 = false
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        var fileHeaders: [String: String] = [:]
        #endif
    }

    typealias Transport = @Sendable (URLRequest) async throws -> Reply
    private let serviceOrigin: SelfHostedOrigin
    private let sessionURL: URL
    private let exchange: Transport
    private let searchNow: @Sendable () -> Int
    private var generation = UUID()
    private var closed = false
    private var signingIn = false
    private var loginMayBeInFlight = false
    private let invalidateTransport: @Sendable () -> Void
    private(set) var authenticated = false
    #if FLAREMAIL_REAL_V2
    private var realSendInFlight = false
    #endif
    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && !FLAREMAIL_DRAFT_SIMULATION
    private var failedFileRecoveryInFlight = false
    #endif

    init(
        origin: URL, invalidateTransport: @escaping @Sendable () -> Void = {},
        searchNow: @escaping @Sendable () -> Int = { Int(Date.now.timeIntervalSince1970) },
        exchange: @escaping Transport
    ) throws {
        guard var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false),
              parts.scheme == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil,
              parts.fragment == nil, ["", "/"].contains(parts.percentEncodedPath)
        else { throw Failure.invalidOrigin }
        parts.path = "/api/workspace/session"
        guard let url = parts.url else { throw Failure.invalidOrigin }
        serviceOrigin = try SelfHostedOrigin(origin.absoluteString)
        sessionURL = url
        self.exchange = exchange
        self.searchNow = searchNow
        self.invalidateTransport = invalidateTransport
    }

    #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_DRAFT_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
    enum DraftSaveFailure: Error, Equatable {
        case unsupported, unauthorized, concurrent, invalidFields, conflict, indeterminate, retired
    }

    struct DraftReceipt: Equatable, Sendable, Decodable {
        let id: String
        let sentAt: String
    }

    private struct DraftSavePayload: Encodable {
        let draftId: String?
        let expectedUpdatedAt: String?
        let attachmentRevision: Int
        let subject: String
        let body: String
    }

    private struct DraftSaveReply: Decodable {
        struct Data: Decodable {
            let message: DraftReceipt
            let bodyRevision: String?
            let attachments: [EmptyAttachment]
            let attachmentRevision: Int
        }
        struct EmptyAttachment: Decodable, Sendable {}
        struct Failure: Decodable { let code: String }
        let ok: Bool
        let data: Data?
        let error: Failure?
    }

    private var draftReceipt: DraftReceipt?
    private var draftSaving = false
    private var draftRequiresResolution = false
    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private var draftEditorID: UUID?

    func beginInternalDraftEditor() throws -> UUID {
        guard authenticated, !closed, !draftSaving else { throw DraftSaveFailure.unauthorized }
        guard !draftRequiresResolution else { throw DraftSaveFailure.indeterminate }
        let editor = UUID()
        draftReceipt = nil
        draftEditorID = editor
        return editor
    }

    func closeInternalDraftEditor(_ editor: UUID) {
        if editor == draftEditorID { draftEditorID = nil }
    }
    #endif

    private struct OwnedDraft: Decodable, Sendable {
        let message: OwnedDraftMessage
        let bodyRevision: String?
        let attachments: [DraftSaveReply.EmptyAttachment]
        let attachmentRevision: Int
    }

    struct OwnedDraftMessage: Decodable, Sendable {
        let id: String
        let sentAt: String
        let body: String
        let subject: String
    }

    func readOwnedInlineDraft(_ id: String, beginEditing: Bool = false) async throws -> OwnedDraftMessage {
        struct Envelope: Decodable { let ok: Bool; let data: OwnedDraft }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        guard !beginEditing, id == draftReceipt?.id, draftEditorID != nil else {
            throw DraftSaveFailure.retired
        }
        #else
        guard serviceOrigin.url.host == "127.0.0.1", serviceOrigin.url.port != nil
        else { throw DraftSaveFailure.unsupported }
        #endif
        guard id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil else { throw DraftSaveFailure.unsupported }
        guard authenticated, !closed else { throw DraftSaveFailure.unauthorized }
        guard !draftSaving else { throw DraftSaveFailure.concurrent }
        let stamp = generation
        let url = serviceOrigin.url.appending(path: "/api/workspace/drafts/" + id)
        guard serviceOrigin.contains(url) else { throw DraftSaveFailure.unsupported }
        let response = try await authenticatedGET(url)
        guard stamp == generation, authenticated, !closed else { throw DraftSaveFailure.retired }
        guard response.status == 200, response.data.count <= 256 * 1024,
              let decoded = try? JSONDecoder().decode(Envelope.self, from: response.data),
              decoded.ok, decoded.data.message.id == id,
              decoded.data.message.sentAt.wholeMatch(of: #/\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z/#) != nil,
              decoded.data.attachments.isEmpty, decoded.data.attachmentRevision == 0,
              decoded.data.bodyRevision == nil else { throw DraftSaveFailure.unsupported }
        if beginEditing {
            guard !draftSaving, !draftRequiresResolution, draftReceipt == nil else {
                throw DraftSaveFailure.concurrent
            }
            draftReceipt = .init(id: id, sentAt: decoded.data.message.sentAt)
        }
        return decoded.data.message
    }

    func reloadDraftExplicitly(editor: UUID? = nil) async throws -> OwnedDraftMessage {
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        guard let editor, editor == draftEditorID else { throw DraftSaveFailure.retired }
        #endif
        guard !draftSaving, let receipt = draftReceipt else { throw DraftSaveFailure.unsupported }
        let stamp = generation
        let latest = try await readOwnedInlineDraft(receipt.id)
        guard authenticated, !closed, generation == stamp, draftReceipt == receipt,
              !draftSaving, latest.sentAt >= receipt.sentAt else { throw DraftSaveFailure.retired }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        guard editor == draftEditorID else { throw DraftSaveFailure.retired }
        #endif
        draftReceipt = .init(id: latest.id, sentAt: latest.sentAt)
        draftRequiresResolution = false
        return latest
    }

    /// Explicit, disposable test-only action. The only possible host is
    /// loopback; the caller cannot select a path, owner, id, or an overwrite.
    func saveDraftExplicitly(subject: String, body: String, editor: UUID? = nil) async throws -> DraftReceipt {
        try Task.checkCancellation()
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        guard let editor, editor == draftEditorID else { throw DraftSaveFailure.retired }
        #else
        guard serviceOrigin.url.host == "127.0.0.1", serviceOrigin.url.port != nil else {
            throw DraftSaveFailure.unsupported
        }
        #endif
        guard authenticated, !closed else { throw DraftSaveFailure.unauthorized }
        guard !draftSaving else { throw DraftSaveFailure.concurrent }
        guard !draftRequiresResolution else { throw DraftSaveFailure.indeterminate }
        let subject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        // Scope this first test slice to inline plain text, not canonical
        // R2 objects, attachments, recipients, or sender changes.
        guard subject.utf8.count <= 998, body.utf8.count <= 2048,
              !subject.unicodeScalars.contains(where: { [0, 10, 13].contains($0.value) }) else {
            throw DraftSaveFailure.invalidFields
        }
        let oldReceipt = draftReceipt
        let payload = DraftSavePayload(draftId: oldReceipt?.id, expectedUpdatedAt: oldReceipt?.sentAt,
                                       attachmentRevision: 0, subject: subject, body: body)
        let url = serviceOrigin.url.appending(path: "/api/workspace/drafts")
        guard serviceOrigin.contains(url) else { throw DraftSaveFailure.unsupported }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(serviceOrigin.url.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        let stamp = generation
        draftSaving = true
        defer { draftSaving = false }
        let response: Reply
        do { response = try await exchange(request) }
        catch {
            guard stamp == generation, authenticated, !closed else { throw DraftSaveFailure.retired }
            draftRequiresResolution = true
            throw DraftSaveFailure.indeterminate
        }
        guard stamp == generation, authenticated, !closed else { throw DraftSaveFailure.retired }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        guard editor == draftEditorID else {
            draftRequiresResolution = true
            throw DraftSaveFailure.retired
        }
        #endif
        guard !Task.isCancelled else {
            draftRequiresResolution = true
            throw DraftSaveFailure.indeterminate
        }
        if response.status == 401 {
            generation = UUID()
            closed = true
            authenticated = false
            draftReceipt = nil
            invalidateTransport()
            throw DraftSaveFailure.unauthorized
        }
        if response.status == 403 { throw DraftSaveFailure.unauthorized }
        let decoded = response.body.count <= 256 * 1024
            ? try? JSONDecoder().decode(DraftSaveReply.self, from: response.body) : nil
        if response.status == 409, decoded?.ok == false,
           decoded?.error?.code == "DRAFT_CONFLICT" {
            // Never consume the advertised newer revision automatically.
            draftRequiresResolution = true
            throw DraftSaveFailure.conflict
        }
        guard response.status == 200, let decoded, decoded.ok, let data = decoded.data,
              data.bodyRevision == nil, data.attachments.isEmpty, data.attachmentRevision == 0,
              data.message.id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil,
              data.message.sentAt.wholeMatch(of: #/\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z/#) != nil,
              oldReceipt == nil || (data.message.id == oldReceipt?.id &&
                                    data.message.sentAt > (oldReceipt?.sentAt ?? "")) else {
            // A response loss or incompatible success format may have
            // committed on the server. Never retry and create duplicates.
            draftRequiresResolution = true
            throw DraftSaveFailure.indeterminate
        }
        draftReceipt = data.message
        return data.message
    }
    #endif

    private struct Snapshot: Decodable {
        let authenticated: Bool
        let authMode: String?
        let authConfigured: Bool?
    }

    private struct Envelope: Decodable {
        let ok: Bool
        let data: Snapshot
    }

    private struct Login: Encodable {
        let username: String
        let password: String
        let remember = false
    }

    private func request(_ method: String, body: Data? = nil) async throws -> Snapshot {
        var request = URLRequest(url: sessionURL)
        request.httpMethod = method
        // The existing Worker requires a same-origin Origin on API mutations.
        if method != "GET" {
            request.setValue(serviceOrigin.url.absoluteString, forHTTPHeaderField: "Origin")
        }
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let reply = try await exchange(request)
        try Task.checkCancellation()
        switch reply.status {
        case 200: break
        case 401, 403: throw Failure.denied
        case 429: throw Failure.rateLimited
        default: throw Failure.invalidResponse
        }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: reply.body),
              envelope.ok else { throw Failure.invalidResponse }
        return envelope.data
    }

    func signIn(username: String, password: String) async throws {
        try Task.checkCancellation()
        guard !closed, !signingIn, !authenticated else { throw Failure.unsupported }
        signingIn = true
        defer { signingIn = false }
        let attempt = UUID()
        generation = attempt
        authenticated = false
        let status = try await request("GET")
        guard generation == attempt else { throw Failure.superseded }
        guard status.authMode == "local", status.authConfigured == true,
              !status.authenticated else { throw Failure.unsupported }
        let payload = try JSONEncoder().encode(Login(username: username, password: password))
        loginMayBeInFlight = true
        let result = try await request("POST", body: payload)
        loginMayBeInFlight = false
        guard generation == attempt else { throw Failure.superseded }
        guard result.authenticated else { throw Failure.invalidResponse }
        let verified = try await request("GET")
        guard generation == attempt else { throw Failure.superseded }
        guard verified.authenticated, verified.authMode == "local",
              verified.authConfigured == true else { throw Failure.invalidResponse }
        authenticated = true
    }

    #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_TRIAGE_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
    func performSelectedTriage(
        _ action: ReadOnlyClient.TriageAction, selection: ReadOnlyClient.TriageSelection, expectedOrigin: URL
    ) async throws {
        struct Scope: Encodable {
            let section: String
            let threadScope = "selected"
            let category: String?
            enum CodingKeys: CodingKey { case section, threadScope, identityFilter, category }
            func encode(to encoder: Encoder) throws {
                var values = encoder.container(keyedBy: CodingKeys.self)
                try values.encode(section, forKey: .section)
                try values.encode(threadScope, forKey: .threadScope)
                try values.encodeIfPresent(category, forKey: .category)
                try values.encodeNil(forKey: .identityFilter)
            }
        }
        struct Payload: Encodable { let action: String; let ids: [String]; let scope: Scope }
        struct ReplyBody: Decodable {
            struct Data: Decodable { let result: Result }
            struct Result: Decodable { let summaries: [Summary]; let movement: [Movement] }
            struct Summary: Decodable {
                let id: String
                let source: String
                let folder: String
                let read: Bool
                let starred: Bool
                let archivedAt: String?
                let includesArchivedAt: Bool
                private enum CodingKeys: CodingKey { case id, source, folder, read, starred, archivedAt }
                init(from decoder: any Decoder) throws {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    id = try fields.decode(String.self, forKey: .id)
                    source = try fields.decode(String.self, forKey: .source)
                    folder = try fields.decode(String.self, forKey: .folder)
                    read = try fields.decode(Bool.self, forKey: .read)
                    starred = try fields.decode(Bool.self, forKey: .starred)
                    includesArchivedAt = fields.contains(.archivedAt)
                    archivedAt = try fields.decodeIfPresent(String.self, forKey: .archivedAt)
                }
            }
            struct Movement: Decodable { let id: String; let from: String; let to: String }
            let ok: Bool
            let data: Data
        }
        try Task.checkCancellation()
        #if !FLAREMAIL_INTERNAL_FEATURE || !FLAREMAIL_SELF_HOSTED
        guard serviceOrigin.url.host == "127.0.0.1", serviceOrigin.url.port != nil
        else { throw ReadOnlyClient.TriageFailure.unsupported }
        #endif
        let expectedFolder: ReadOnlyClient.Mailbox = action == .unarchive || selection.archiveFlagTarget != nil ? .archive : .inbox
        guard serviceOrigin.url == expectedOrigin, selection.folder == expectedFolder,
              action != .unarchive || selection.starred != nil else {
            throw ReadOnlyClient.TriageFailure.unsupported
        }
        guard authenticated, !closed else { throw ReadOnlyClient.TriageFailure.denied }
        let stamp = generation
        let url = serviceOrigin.url.appending(path: "/api/workspace/mailbox/mutate")
        guard serviceOrigin.contains(url) else { throw ReadOnlyClient.TriageFailure.unsupported }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(serviceOrigin.url.absoluteString, forHTTPHeaderField: "Origin")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(Payload(action: action.rawValue, ids: [selection.id],
                                                        scope: Scope(section: expectedFolder.rawValue, category: selection.category)))
        let reply: Reply
        do { reply = try await exchange(req) }
        catch { throw ReadOnlyClient.TriageFailure.unconfirmed }
        guard generation == stamp, authenticated, !closed else {
            throw ReadOnlyClient.TriageFailure.unconfirmed
        }
        if reply.status == 401 {
            generation = UUID()
            closed = true
            authenticated = false
            invalidateTransport()
            throw ReadOnlyClient.TriageFailure.denied
        }
        guard !Task.isCancelled else { throw ReadOnlyClient.TriageFailure.unconfirmed }
        if reply.status == 403 { throw ReadOnlyClient.TriageFailure.denied }
        if [400, 404, 409].contains(reply.status) { throw ReadOnlyClient.TriageFailure.rejected }
        guard reply.status == 200, reply.body.count <= 64 * 1024,
              let decoded = try? JSONDecoder().decode(ReplyBody.self, from: reply.body), decoded.ok,
              decoded.data.result.summaries.count == 1, let changed = decoded.data.result.summaries.first,
              changed.id == selection.id, changed.source == "inbound", changed.folder == "inbox"
        else { throw ReadOnlyClient.TriageFailure.unconfirmed }
        if let category = selection.category {
            // Scope echo narrows this selected action. It is not a versioned write receipt.
            guard selection.folder == .inbox,
                  let payload = try? JSONSerialization.jsonObject(with: reply.body) as? [String: Any],
                  let data = payload["data"] as? [String: Any], let result = data["result"] as? [String: Any],
                  result["skippedCount"] == nil,
                  let scope = result["scope"] as? [String: Any], scope.count == 4,
                  scope["threadScope"] as? String == "selected", scope["section"] as? String == "inbox",
                  scope["identityFilter"] is NSNull, scope["category"] as? String == category,
                  let metricsScope = result["metricsScope"] as? [String: Any], metricsScope.count == 1,
                  metricsScope["identityFilter"] is NSNull else { throw ReadOnlyClient.TriageFailure.unconfirmed }
        }
        if let target = selection.archiveFlagTarget {
            // A selected Archive edit cannot be a filtered or thread-wide write.
            guard changed.read == target.read, changed.starred == target.starred,
                  changed.archivedAt == selection.archivedAt, changed.archivedAt != nil,
                  let payload = try? JSONSerialization.jsonObject(with: reply.body) as? [String: Any],
                  let data = payload["data"] as? [String: Any], let result = data["result"] as? [String: Any],
                  result["skippedCount"] == nil,
                  let scope = result["scope"] as? [String: Any], scope.count == 3,
                  scope["threadScope"] as? String == "selected", scope["section"] as? String == "archive",
                  scope["identityFilter"] is NSNull,
                  let metricsScope = result["metricsScope"] as? [String: Any], metricsScope.count == 1,
                  metricsScope["identityFilter"] is NSNull else { throw ReadOnlyClient.TriageFailure.unconfirmed }
        }
        let consistent = switch action {
        case .read: changed.read && decoded.data.result.movement.isEmpty
        case .unread: !changed.read && decoded.data.result.movement.isEmpty
        case .star: changed.starred && decoded.data.result.movement.isEmpty
        case .unstar: !changed.starred && decoded.data.result.movement.isEmpty
        case .archive: changed.archivedAt?.isEmpty == false && decoded.data.result.movement.count == 1 &&
                       decoded.data.result.movement.first?.id == selection.id &&
                       decoded.data.result.movement.first?.from == "inbox" &&
                       decoded.data.result.movement.first?.to == "archive"
        case .unarchive: changed.includesArchivedAt && changed.archivedAt == nil &&
                         changed.read == selection.read && changed.starred == selection.starred &&
                         decoded.data.result.movement.count == 1 &&
                         decoded.data.result.movement.first?.id == selection.id &&
                         decoded.data.result.movement.first?.from == "archive" &&
                         decoded.data.result.movement.first?.to == "inbox"
        }
        guard consistent else { throw ReadOnlyClient.TriageFailure.unconfirmed }
    }
    #endif

    #if FLAREMAIL_LOOPBACK_DELIVERY_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
    enum FakeDeliveryFailure: Error { case unavailable, invalidSelection, unconfirmed }
    struct FakeDeliveryReceipt: Decodable, Equatable, Sendable {
        struct Result: Decodable, Equatable, Sendable {
            struct Message: Decodable, Equatable, Sendable {
                let id: String
                let senderAddressId: String
                let fromEmail: String
                let toEmail: String
                let inReplyTo: String?
                let references: String?
            }
            let message: Message
        }
        let ok: Bool
        let success: Bool
        let id: String
        let sentAt: String
        let messageId: String
        let data: Result
    }

    private struct FrozenFakeSubmission {
        let body: Data
        let key: String
        let recipient: String
        let thread: String?
    }
    private var fakeSubmission: FrozenFakeSubmission?
    private var fakeSendPending = false

    func submitSyntheticComposeExplicitly(
        replaySameSubmission: Bool = false, replyToOwnedFixture: Bool = false
    ) async throws -> FakeDeliveryReceipt {
        struct Attestation: Decodable { let syntheticFakeProvider: Bool }
        struct Compose: Encodable {
            let to: String
            let senderAddressId: String
            let subject: String
            let body: String
            let inReplyTo: String?
            let references: String?
        }
        struct DetailEnvelope: Decodable {
            struct Data: Decodable { let detail: Detail }
            struct Detail: Decodable {
                struct Address: Decodable { let email: String }
                let recipientAddressId: String?
                let replyTo: [Address]
                let messageId: String?
            }
            let ok: Bool
            let data: Data
        }

        try Task.checkCancellation()
        guard authenticated, !closed, !fakeSendPending,
              serviceOrigin.url.host == "127.0.0.1", serviceOrigin.url.port != nil
        else { throw FakeDeliveryFailure.unavailable }
        let stamp = generation
        fakeSendPending = true
        defer { fakeSendPending = false }
        let sender = "00000000-0000-4000-8000-000000000021"
        let submission: FrozenFakeSubmission
        if replaySameSubmission, !replyToOwnedFixture, let frozen = fakeSubmission {
            submission = frozen
        } else if !replaySameSubmission, fakeSubmission == nil {
            let fixture: Compose
            if replyToOwnedFixture {
                guard var components = URLComponents(url: serviceOrigin.url, resolvingAgainstBaseURL: false)
                else { throw FakeDeliveryFailure.unavailable }
                components.percentEncodedPath = "/api/workspace/messages/email%3Ae2e-html-inbox-message/detail"
                guard let url = components.url, serviceOrigin.contains(url) else { throw FakeDeliveryFailure.unavailable }
                let owned = try await authorizedRead(url)
                guard stamp == generation, authenticated, !closed, owned.status == 200, owned.data.count <= 256 * 1024,
                      let decoded = try? JSONDecoder().decode(DetailEnvelope.self, from: owned.data), decoded.ok,
                      decoded.data.detail.recipientAddressId == sender,
                      decoded.data.detail.replyTo.map(\.email) == ["support@flaremail.test"],
                      decoded.data.detail.messageId == "<e2e-html-inbox-message@flaremail.test>"
                else { throw FakeDeliveryFailure.unavailable }
                let messageID = "<e2e-html-inbox-message@flaremail.test>"
                fixture = .init(to: "support@flaremail.test", senderAddressId: sender,
                    subject: "Re: E2E HTML Safety", body: "Disposable synthetic reply.",
                    inReplyTo: messageID, references: messageID)
            } else {
                fixture = .init(to: "recipient@flaremail.test", senderAddressId: sender,
                    subject: "Synthetic native fake delivery", body: "Disposable plain-text fake-delivery fixture.",
                    inReplyTo: nil, references: nil)
            }
            submission = .init(body: try JSONEncoder().encode(fixture), key: UUID().uuidString.lowercased(),
                               recipient: fixture.to, thread: fixture.inReplyTo)
        } else {
            throw FakeDeliveryFailure.invalidSelection
        }

        let proof = URLRequest(url: serviceOrigin.url.appending(path: "/__native_fake_delivery/test"))
        let verified = try await exchange(proof)
        guard stamp == generation, authenticated, !closed, !Task.isCancelled,
              verified.status == 200, verified.body.count <= 1024,
              (try? JSONDecoder().decode(Attestation.self, from: verified.body))?.syntheticFakeProvider == true
        else { throw FakeDeliveryFailure.unavailable }
        let target = serviceOrigin.url.appending(path: "/api/send")
        guard serviceOrigin.contains(target) else { throw FakeDeliveryFailure.unavailable }
        var request = URLRequest(url: target)
        request.httpMethod = "POST"
        request.setValue(serviceOrigin.url.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(submission.key, forHTTPHeaderField: "Idempotency-Key")
        request.httpBody = submission.body
        // Persist only in memory before dispatch; a failure cannot generate a
        // new key. A second dispatch requires explicit identical replay.
        fakeSubmission = submission
        let result: Reply
        do { result = try await exchange(request) }
        catch { throw FakeDeliveryFailure.unconfirmed }
        guard stamp == generation, authenticated, !closed, !Task.isCancelled,
              result.status == 200, result.body.count <= 256 * 1024,
              let decoded = try? JSONDecoder().decode(FakeDeliveryReceipt.self, from: result.body),
              decoded.ok, decoded.success, decoded.id.hasPrefix("fake-"),
              decoded.messageId == decoded.data.message.id, !decoded.sentAt.isEmpty,
              decoded.data.message.fromEmail == "e2e-admin@flaremail.test",
              decoded.data.message.senderAddressId == sender,
              decoded.data.message.toEmail == submission.recipient,
              decoded.data.message.inReplyTo == submission.thread,
              decoded.data.message.references == submission.thread
        else { throw FakeDeliveryFailure.unconfirmed }
        return decoded
    }
    #endif

    #if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    private struct InternalResult<T: Decodable>: Decodable { let ok: Bool; let data: T }
    private struct InternalMailboxIdentities: Decodable {
        struct Domain: Decodable {
            let id: String
            let name: String
            let enabled: Int
            let resendStatus: String?
            let resendSendingStatus: String?
            enum CodingKeys: String, CodingKey {
                case id, enabled
                case name = "domain_name", resendStatus = "resend_status", resendSendingStatus = "resend_sending_status"
            }
        }
        let domains: [Domain]
        let addresses: [InternalOutboundSender]
    }

    private struct InternalSendPayload: Encodable {
        let senderAddressId: String
        let to: String
        let cc, bcc: String?
        let subject: String
        let body: String
        let inReplyTo: String?
        let references: String?
    }

    private struct InternalSendReceipt: Decodable {
        struct Data: Decodable { let message: Message }
        struct Message: Decodable {
            struct Address: Decodable {
                let email, name: String
            }
            let id: String
            let senderAddressId: String
            let fromEmail: String
            let toEmail: String
            let source, folder, cc, bcc: String
            let toAddresses, ccAddresses, bccAddresses: [Address]
            let deliveryResultKind, deliveryProviderMessageId, deliveryIdempotencyKey: String

            func matches(_ review: InternalOutboundReview, providerID: String, key: String) -> Bool {
                let prefix = "flaremail:send:"
                let suffix = ":" + key
                guard folder == "sent", source == "workspace", deliveryResultKind == "accepted",
                      deliveryProviderMessageId == providerID,
                      deliveryIdempotencyKey.hasPrefix(prefix), deliveryIdempotencyKey.hasSuffix(suffix),
                      deliveryIdempotencyKey.utf8.count > prefix.utf8.count + suffix.utf8.count,
                      toEmail == review.recipients.to.first, cc == review.cc, bcc == review.bcc,
                      (toAddresses + ccAddresses + bccAddresses).allSatisfy({ $0.name.isEmpty })
                else { return false }
                return toAddresses.map(\.email) == review.recipients.to &&
                    ccAddresses.map(\.email) == review.recipients.cc &&
                    bccAddresses.map(\.email) == review.recipients.bcc
            }

            let subject: String
            let body: String
            let inReplyTo: String?
            let references: String?
        }
        let ok: Bool
        let success: Bool
        let id: String
        let messageId: String
        let data: Data
    }

    private struct InternalFrozenReview {
        let value: InternalOutboundReview
        let sender: InternalOutboundSender
        let reply: InternalOutboundReply?
        let bytes: Data
        let key: String
        let stamp: UUID
    }

    private var internalOutboundReview: InternalFrozenReview?
    private var internalOutboundInFlight = false
    private var internalOutboundUncertain = false
    #if DEBUG
    private var internalOutboundTestLedger: InternalOutboundLedger?

    func useOutboundLedgerForTests(_ ledger: InternalOutboundLedger) {
        precondition(!authenticated && !internalOutboundInFlight)
        internalOutboundTestLedger = ledger
    }
    #endif

    private func outboundLedger() throws -> InternalOutboundLedger {
        #if DEBUG
        if let ledger = internalOutboundTestLedger { return ledger }
        #endif
        return try .appOwned()
    }

    func internalSenders() async throws -> [InternalOutboundSender] {
        guard authenticated, !closed else { throw Failure.denied }
        let url = serviceOrigin.url.appending(path: "/api/workspace/mail-identities")
        let response = try await authenticatedGET(url)
        guard response.status == 200, response.data.count <= 512 * 1024,
              let decoded = try? JSONDecoder().decode(InternalResult<InternalMailboxIdentities>.self, from: response.data),
              decoded.ok else { throw Failure.invalidResponse }
        let identities = decoded.data
        guard Set(identities.addresses.map(\.id)).count == identities.addresses.count,
              Set(identities.domains.map(\.id)).count == identities.domains.count else { throw Failure.invalidResponse }
        return identities.addresses.filter { address in
            guard address.id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil,
                  address.sendEnabled == 1, address.lifecycle == "active", address.signature.isEmpty,
                  let domain = identities.domains.first(where: { $0.id == address.domainID }),
                  domain.enabled == 1, domain.resendStatus == "verified", domain.resendSendingStatus == "enabled"
            else { return false }
            return InternalOutboundRules.mailbox(address.email) == "\(address.localPart)@\(domain.name)".lowercased()
        }.sorted { $0.email < $1.email }
    }

    func ownedReplyPlan(selection: ReadOnlyClient.OutboundReplySelection) async throws -> InternalOutboundReply {
        struct DetailEnvelope: Decodable { let detail: Detail }
        struct Detail: Decodable {
            struct Address: Decodable { let email: String }
            let recipientAddressId: String?
            let envelopeRecipient: String
            let replyTo: [Address]
            let messageId: String?
            let inReplyTo: String?
            let references: String?
        }
        guard selection.origin == serviceOrigin.url,
              selection.id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil
        else { throw Failure.invalidOrigin }
        guard var url = URLComponents(url: serviceOrigin.url, resolvingAgainstBaseURL: false)
        else { throw Failure.invalidOrigin }
        url.percentEncodedPath = "/api/workspace/messages/" + selection.id.replacingOccurrences(of: ":", with: "%3A") + "/detail"
        guard let path = url.url else { throw Failure.invalidOrigin }
        let reply = try await authorizedRead(path)
        guard reply.status == 200, reply.data.count <= 512 * 1024,
              let data = try? JSONDecoder().decode(InternalResult<DetailEnvelope>.self, from: reply.data),
              data.ok else { throw Failure.invalidResponse }
        let detail = data.data.detail
        guard detail.replyTo.count <= 1, let sender = detail.recipientAddressId,
              let envelope = InternalOutboundRules.mailbox(detail.envelopeRecipient),
              let messageID = detail.messageId.flatMap(InternalOutboundRules.messageID),
              let references = InternalOutboundRules.replyReferences(raw: detail.references,
                    previous: detail.inReplyTo, current: messageID),
              let recipient = InternalOutboundRules.mailbox(detail.replyTo.first?.email ?? selection.from),
              let subject = InternalOutboundRules.subject(selection.subject.lowercased().hasPrefix("re:")
                    ? selection.subject : "Re: " + selection.subject),
              (try await internalSenders()).contains(where: { $0.id == sender &&
                        InternalOutboundRules.mailbox($0.email) == envelope })
        else { throw Failure.unsupported }
        return .init(recipient: recipient, subject: subject, senderID: sender, messageID: messageID,
                     references: references, sourceID: selection.id, fromFallback: selection.from)
    }

    func prepareInternalSend(
        sender: InternalOutboundSender, to: String, cc: String = "", bcc: String = "",
        subject: String, body: String,
        reply: InternalOutboundReply?
    ) async throws -> InternalOutboundReview {
        guard authenticated, !closed, !internalOutboundInFlight, !internalOutboundUncertain,
              let recipients = InternalRecipients(to: to, cc: cc, bcc: bcc),
              let subject = InternalOutboundRules.subject(subject),
              !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              body.utf8.count <= 2048,
              !body.unicodeScalars.contains(where: { $0.value == 0 }),
              reply == nil || (reply?.senderID == sender.id && reply?.subject == subject &&
                               recipients.to.count == 1 && recipients.to.first == reply?.recipient &&
                               recipients.cc.isEmpty && recipients.bcc.isEmpty)
        else { throw Failure.unsupported }
        let stamp = generation
        let previouslyPending: Bool
        do { previouslyPending = try outboundLedger().isPending(origin: serviceOrigin.url) }
        catch { throw InternalOutboundReviewFailure.pendingReconciliation }
        guard !previouslyPending else { throw InternalOutboundReviewFailure.pendingReconciliation }
        guard try await internalSenders().contains(sender), generation == stamp, authenticated,
              !closed, !internalOutboundInFlight, !internalOutboundUncertain else { throw Failure.superseded }
        let exactText = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let plan = InternalOutboundReview(origin: serviceOrigin.url, from: sender.email, recipients: recipients,
                                          subject: subject, body: exactText, token: UUID())
        let payload = InternalSendPayload(senderAddressId: sender.id, to: plan.to,
                                          cc: plan.cc.isEmpty ? nil : plan.cc, bcc: plan.bcc.isEmpty ? nil : plan.bcc,
                                          subject: subject, body: exactText,
                                          inReplyTo: reply?.messageID, references: reply?.references)
        internalOutboundReview = .init(value: plan, sender: sender, reply: reply, bytes: try JSONEncoder().encode(payload),
                                       key: UUID().uuidString.lowercased(), stamp: stamp)
        return plan
    }

    func abandonInternalSend(_ review: InternalOutboundReview) {
        if internalOutboundReview?.value == review { internalOutboundReview = nil }
    }

    func confirmInternalSend(_ review: InternalOutboundReview) async -> InternalOutboundOutcome {
        guard authenticated, !closed else { return .retired }
        guard !internalOutboundInFlight, !internalOutboundUncertain, !Task.isCancelled,
              let frozen = internalOutboundReview, frozen.value == review,
              frozen.stamp == generation, frozen.value.origin == serviceOrigin.url else { return .rejected }
        internalOutboundInFlight = true
        defer { internalOutboundInFlight = false }
        do {
            guard try await internalSenders().contains(frozen.sender) else { return .rejected }
            if let prior = frozen.reply {
                let checked = try await ownedReplyPlan(selection: .initForRevalidation(
                    origin: serviceOrigin.url, id: prior.sourceID, from: prior.fromFallback, subject: prior.subject))
                guard checked == prior else { return .rejected }
            }
        } catch { return authenticated ? .rejected : .retired }
        guard generation == frozen.stamp, authenticated, !closed,
              internalOutboundReview?.value == review, !Task.isCancelled else { return .retired }
        let url = serviceOrigin.url.appending(path: "/api/send")
        guard serviceOrigin.contains(url) else { return .rejected }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(serviceOrigin.url.absoluteString, forHTTPHeaderField: "Origin")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(frozen.key, forHTTPHeaderField: "Idempotency-Key")
        req.httpBody = frozen.bytes
        // Exclusive write-ahead marker must be durable before dispatch.
        // Neither relaunch nor a new cookie jar can silently discard it.
        let ledger: InternalOutboundLedger
        let ticket: InternalOutboundLedger.Ticket
        do {
            ledger = try outboundLedger()
            ticket = try ledger.reserve(origin: serviceOrigin.url)
        } catch {
            internalOutboundReview = nil
            internalOutboundUncertain = true
            return .uncertain
        }
        internalOutboundReview = nil
        internalOutboundUncertain = true
        let result: Reply
        do { result = try await exchange(req) }
        catch { return authenticated ? .uncertain : .retired }
        guard authenticated, !closed, generation == frozen.stamp else { return .retired }
        if result.status == 401 {
            generation = UUID()
            closed = true
            authenticated = false
            invalidateTransport()
            return .retired
        }
        guard !Task.isCancelled, result.status == 200, result.body.count <= 256 * 1024,
              let receipt = try? JSONDecoder().decode(InternalSendReceipt.self, from: result.body),
              receipt.ok, receipt.success, !receipt.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !receipt.messageId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              receipt.data.message.matches(review, providerID: receipt.id, key: frozen.key),
              receipt.messageId == receipt.data.message.id, receipt.data.message.senderAddressId == frozen.sender.id,
              receipt.data.message.fromEmail == review.from,
              receipt.data.message.subject.utf8.elementsEqual(review.subject.utf8),
              receipt.data.message.body.utf8.elementsEqual(review.body.utf8),
              receipt.data.message.inReplyTo == frozen.reply?.messageID,
              receipt.data.message.references == frozen.reply?.references else { return .uncertain }
        do { try ledger.confirmAccepted(ticket) }
        catch {
            // The matching receipt already proves server acceptance. Storage
            // cleanup cannot turn acknowledged delivery submission into ambiguity.
            return .acceptedWithCleanupWarning
        }
        internalOutboundUncertain = false
        return .accepted
    }
    #endif

    // This dedicated optional aggregate read cannot accept an arbitrary URL,
    // identity filter, query, method, or caller-provided credentials.
    func ownerWideNavigationMetrics() async throws -> MailboxNavigationMetrics {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw ReadOnlyClient.Failure.authorizationRequired }
        let url = serviceOrigin.url.appending(path: "/api/workspace/mailbox/metrics")
        guard serviceOrigin.contains(url) else { throw ReadOnlyClient.Failure.authorizationDenied }
        let response = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        return try MailboxNavigationMetrics.parseOwnerWide(status: response.status, body: response.data)
    }

    func authorizedRead(_ url: URL) async throws -> ReadOnlyClient.Response {
        guard authenticated, !closed, serviceOrigin.contains(url),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              Self.supportsRead(parts)
        else { throw ReadOnlyClient.Failure.authorizationDenied }
        return try await authenticatedGET(url)
    }

    #if !FLAREMAIL_SELF_HOSTED || DEBUG
    // Used only by ReadOnlyClient after opening a workspace row that came
    // from this client's verified Sent page; not a general-purpose GET.
    func authorizedSentRead(_ url: URL) async throws -> ReadOnlyClient.Response {
        guard authenticated, !closed, serviceOrigin.contains(url),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.query == nil,
              parts.percentEncodedPath.wholeMatch(
                  of: #/\/api\/workspace\/messages\/[A-Za-z0-9_-]{1,128}\/body/#
              ) != nil else { throw ReadOnlyClient.Failure.authorizationDenied }
        return try await authenticatedGET(url)
    }

    #endif

    private func authenticatedGET(
        _ url: URL, retireUnauthorizedEvenIfCancelled: Bool = false
    ) async throws -> ReadOnlyClient.Response {
        let current = generation
        let result = try await exchange(URLRequest(url: url))
        if !retireUnauthorizedEvenIfCancelled { try Task.checkCancellation() }
        guard generation == current, authenticated, !closed
        else { throw ReadOnlyClient.Failure.authorizationRequired }
        if result.status == 401 {
            generation = UUID()
            closed = true
            authenticated = false
            invalidateTransport()
        }
        try Task.checkCancellation()
        return .init(status: result.status, data: result.body)
    }

    private static func supportsRead(_ parts: URLComponents) -> Bool {
        let path = parts.percentEncodedPath
        if path == "/api/workspace/mailbox" {
            var names = Set<String>()
            var folder: String?
            var filter = "all"
            var allowed = ["folder", "cursor", "q", "filter"]
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            allowed.append(contentsOf: ["status", "category"])
            #endif
            for item in parts.queryItems ?? [] {
                guard allowed.contains(item.name),
                      names.insert(item.name).inserted, let value = item.value
                else { return false }
                if item.name == "folder" { folder = value }
                if item.name == "filter" { filter = value }
            }
            guard let folder, let mailbox = ReadOnlyClient.Mailbox(rawValue: folder),
                  let scope = ReadOnlyClient.MailboxFilter(rawValue: filter) else { return false }
            #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
            guard scope.sentStatus == nil else { return false }
            if names.contains("category") {
                guard mailbox == .inbox, !names.contains("status"), scope.isSupported(in: mailbox),
                      let value = parts.queryItems?.first(where: { $0.name == "category" })?.value,
                      let category = IdentityMail.Category(rawValue: value), category != .all else { return false }
                let cursor = parts.queryItems?.first(where: { $0.name == "cursor" })?.value
                return cursor.map(ReadOnlyClient.validScopedCursor) ?? true
            }
            if names.contains("status") {
                guard mailbox == .sent, !names.contains("filter"),
                      let value = parts.queryItems?.first(where: { $0.name == "status" })?.value,
                      SentMetadata.Status(rawValue: value) != nil else { return false }
                let cursor = parts.queryItems?.first(where: { $0.name == "cursor" })?.value
                return cursor.map(ReadOnlyClient.validScopedCursor) ?? true
            }
            #endif
            return scope.isSupported(in: mailbox)
        }
        guard parts.query == nil else { return false }
        return path.wholeMatch(of: #/\/api\/workspace\/messages\/email%3[Aa][A-Za-z0-9_-]{1,128}\/detail/#) != nil
    }

    func signOut() async throws {
        guard !closed else { return }
        closed = true
        defer { invalidateTransport() }
        generation = UUID()
        authenticated = false
        #if (FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED) || (FLAREMAIL_LOOPBACK_DRAFT_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED)
        draftReceipt = nil
        #endif
        #if FLAREMAIL_LOOPBACK_DELIVERY_TEST && DEBUG && !FLAREMAIL_SELF_HOSTED
        fakeSubmission = nil
        #endif
        #if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        internalOutboundReview = nil
        #endif
        // A DELETE dispatched while a login is unresolved may overtake the
        // POST on the server. Local access is already retired; report that
        // remote revocation cannot be inferred, even if DELETE returns 200.
        let mayOvertakeLogin = loginMayBeInFlight
        do {
            let result = try await request("DELETE")
            guard !result.authenticated, !mayOvertakeLogin else { throw Failure.revocationUnconfirmed }
        } catch {
            throw Failure.revocationUnconfirmed
        }
    }
}

#if (FLAREMAIL_PRE_SESSION && DEBUG) || FLAREMAIL_SELF_HOSTED || (FLAREMAIL_LOOPBACK_TLS_TEST && DEBUG)
/// Allocated only upon explicit sign-in for the exact reviewed origin.
/// No browser cookies, redirects, or non-HTTPS transport.
extension PREPasswordSession {
    static func isolated(origin: URL, allowedOrigin: URL) throws -> PREPasswordSession {
        try makeSession(origin: origin, allowedOrigin: allowedOrigin, delegate: NoRedirects())
    }

#if FLAREMAIL_LOOPBACK_TLS_TEST && DEBUG
    static func loopbackFixture(origin: URL, delegate: NoRedirects) throws -> PREPasswordSession {
        guard let host = origin.host, ["localhost", "127.0.0.1"].contains(host), origin.port != nil else { throw Failure.invalidOrigin }
        return try makeSession(origin: origin, allowedOrigin: origin, delegate: delegate)
    }
#endif

    private static func makeSession(
        origin: URL, allowedOrigin: URL, delegate: NoRedirects
    ) throws -> PREPasswordSession {
        guard origin == allowedOrigin else { throw Failure.invalidOrigin }
        let accepted = try SelfHostedOrigin(origin.absoluteString)
        #if FLAREMAIL_DRAFT_SIMULATION
        guard delegate is SimulationTrust, SimulationTrust.permits(origin) else { throw Failure.invalidOrigin }
        #endif
        let config = URLSessionConfiguration.ephemeral
        #if FLAREMAIL_DRAFT_SIMULATION
        config.connectionProxyDictionary = [:]
        #endif
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        do {
            return try PREPasswordSession(origin: origin, invalidateTransport: {
                session.invalidateAndCancel()
            }) { request in
                guard let url = request.url, accepted.contains(url) else { throw Failure.invalidOrigin }
                // This path is never delegated to the generic, unbounded
                // fallback, even if percent-encoded or the flag is absent.
                let path = URLComponents(url:url,resolvingAgainstBaseURL:false)?.percentEncodedPath ?? ""
                let v2 = "/api/workspace/composition/v2"
                if path == v2 || path.hasPrefix(v2 + "/") || url.path == v2 || url.path.hasPrefix(v2 + "/") {
                    #if FLAREMAIL_REAL_V2 && !FLAREMAIL_INTERNAL_FEATURE_UI_TEST
                    let limit: Int
                    if DraftLineageSessionTransport.handlesPath(path) {
                        _ = try DraftLineageSessionTransport.inspect(request,origin:accepted)
                        limit = DraftLineageSessionTransport.limit
                    } else {
                        limit = try RealSendTransport.inspect(request,origin:accepted).kind.limit
                    }
                    let (stream,response) = try await session.bytes(for:request)
                    defer { stream.task.cancel() }
                    guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalidResponse }
                    guard http.statusCode == 200 else { return Reply(status:http.statusCode,body:Data()) }
                    try RealSendTransport.validateSuccess(http,request:request,limit:limit)
                    var data = Data()
                    for try await byte in stream {
                        try Task.checkCancellation()
                        guard data.count < limit else { throw Failure.invalidResponse }
                        data.append(byte)
                    }
                    return Reply(status:200,body:data)
                    #else
                    // A synthetic UI profile must inject its fixture exchange;
                    // even a mistakenly invoked real session cannot send v2.
                    throw Failure.denied
                    #endif
                }
                #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
                #if FLAREMAIL_DRAFT_SIMULATION
                guard SimulationTrust.allows(request) else { throw Failure.denied }
                let simulation = url.path == "/api/workspace/composition/v1/send" ||
                    url.path == "/api/workspace/composition/v1/send/preflight"
                #else
                let simulation = false
                #endif
                // Reserve the exact recovery namespace and the typed recovery
                // receipt GET. Existing binary file requests and ordinary
                // file receipt GETs still use their unchanged branch below.
                if path == FailedDraftFileRecovery.ModeProbe.path || url.path == FailedDraftFileRecovery.ModeProbe.path {
                    #if !FLAREMAIL_DRAFT_SIMULATION && !FLAREMAIL_INTERNAL_FEATURE_UI_TEST
                    try FailedDraftFileRecovery.ModeProbe.inspect(request,origin:accepted)
                    // Explicitly use the existing no-redirect, default trust delegate
                    // for AsyncBytes tasks, as well as the ephemeral session.
                    let (stream,response) = try await session.bytes(for:request,delegate:delegate)
                    defer { stream.task.cancel() }
                    guard let http = response as? HTTPURLResponse,http.url == request.url else { throw Failure.invalidResponse }
                    guard http.statusCode == 200 else { return Reply(status:http.statusCode,body:Data()) }
                    try FailedDraftFileRecovery.Transport.validateSuccess(http,request:request)
                    var data = Data()
                    for try await byte in stream {
                        try Task.checkCancellation()
                        guard data.count < FailedDraftFileRecovery.Transport.responseLimit else { throw Failure.invalidResponse }
                        data.append(byte)
                    }
                    return Reply(status:200,body:data)
                    #else
                    throw Failure.denied
                    #endif
                }
                if FailedDraftFileRecovery.Transport.handles(request) {
                    #if !FLAREMAIL_DRAFT_SIMULATION && !FLAREMAIL_INTERNAL_FEATURE_UI_TEST
                    _ = try FailedDraftFileRecovery.Transport.inspect(request,origin:accepted)
                    let (stream,response) = try await session.bytes(for:request)
                    defer { stream.task.cancel() }
                    guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalidResponse }
                    guard http.statusCode == 200 else { return Reply(status:http.statusCode,body:Data()) }
                    try FailedDraftFileRecovery.Transport.validateSuccess(http,request:request)
                    var data = Data()
                    for try await byte in stream {
                        try Task.checkCancellation()
                        guard data.count < FailedDraftFileRecovery.Transport.responseLimit else { throw Failure.invalidResponse }
                        data.append(byte)
                    }
                    return Reply(status:200,body:data)
                    #else
                    // A synthetic fixture may exercise the typed injected
                    // exchange only, never this actual recovery transport.
                    throw Failure.denied
                    #endif
                }
                #if !FLAREMAIL_DRAFT_SIMULATION
                if FailedDraftFileRecovery.ActiveDetailTransport.handles(request) {
                    try FailedDraftFileRecovery.ActiveDetailTransport.inspect(request,origin:accepted)
                    // Explicitly use the existing no-redirect, default trust delegate
                    // for AsyncBytes tasks, as well as the ephemeral session.
                    let (stream,response) = try await session.bytes(for:request,delegate:delegate)
                    defer { stream.task.cancel() }
                    guard let http = response as? HTTPURLResponse,http.url == request.url else { throw Failure.invalidResponse }
                    guard http.statusCode == 200 else { return Reply(status:http.statusCode,body:Data()) }
                    try FailedDraftFileRecovery.ActiveDetailTransport.validateSuccess(http,request:request)
                    let limit = FailedDraftFileRecovery.ActiveDetailTransport.limit
                    var data = Data()
                    for try await byte in stream {
                        try Task.checkCancellation()
                        guard data.count < limit else { throw Failure.invalidResponse }
                        data.append(byte)
                    }
                    return Reply(status:200,body:data)
                }
                #endif
                // The original synthetic editor cannot provide a creation receipt.
                if url.path == "/api/workspace/drafts", request.httpMethod == "POST" { throw Failure.denied }
                let scopedSentBody = url.query == "entityKind=message&folder=sent" &&
                    url.path.wholeMatch(of:#/\/api\/workspace\/messages\/[A-Za-z0-9_-]{1,128}\/body/#) != nil
                if simulation || scopedSentBody || url.path == "/api/workspace/composition/v1/attachments" ||
                    url.path == "/api/workspace/composition/v1/attachments/copy/selection" ||
                    url.path == "/api/workspace/composition/v1/attachments/copy" ||
                    url.path == "/api/workspace/composition/v1/create" ||
                    url.path == "/api/workspace/composition/v1/create/senders" ||
                    url.path == "/api/workspace/mailbox/search" || url.path == "/api/workspace/mailbox/search/body" ||
                    url.query == "attachmentScope=inbox-v3" || url.path == "/api/workspace/mail-identities" ||
                    url.path == "/api/workspace/composition/v1" || url.path == "/api/workspace/composition/v1/selection" ||
                    url.path == "/api/workspace/composition/v1/preview" ||
                    url.path == "/api/workspace/composition/v1/reply/availability" ||
                    url.path == "/api/workspace/organization/v1" || url.path == "/api/workspace/organization/v1/selection" ||
                    url.path == "/api/workspace/trash/restore/v1" ||
                    url.path == "/api/workspace/collections/v1" || url.path == "/api/workspace/collections/v1/detail" {
                    let maximum: Int
                    switch url.path {
                    #if FLAREMAIL_DRAFT_SIMULATION
                    case "/api/workspace/composition/v1/send/preflight": maximum = 3 * 1024 * 1024
                    case "/api/workspace/composition/v1/send": maximum = 16 * 1024
                    #endif
                    case "/api/workspace/composition/v1/attachments", "/api/workspace/composition/v1/attachments/copy/selection",
                         "/api/workspace/composition/v1/attachments/copy": maximum = 16 * 1024
                    case "/api/workspace/composition/v1/reply/availability": maximum = 8192
                    case "/api/workspace/composition/v1/selection", "/api/workspace/composition/v1/preview":
                        maximum = 8 * 1024 * 1024
                    case "/api/workspace/collections/v1/detail": maximum = 7 * 1024 * 1024
                    case "/api/workspace/collections/v1": maximum = 768 * 1024
                    default: maximum = url.path.hasSuffix("/body") ? 2 * 1024 * 1024 : 512 * 1024
                    }
                    #if !FLAREMAIL_DRAFT_SIMULATION
                    let scopedDelegate: NoRedirects? = path == FailedDraftFileRecovery.ConflictTransport.path ? delegate : nil
                    let (stream,response) = try await session.bytes(for:request,delegate:scopedDelegate)
                    #else
                    let (stream,response) = try await session.bytes(for:request)
                    #endif
                    defer { stream.task.cancel() }
                    guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalidResponse }
                    let conflict = (url.path == "/api/workspace/composition/v1" || url.path == "/api/workspace/trash/restore/v1" ||
                                    url.path == "/api/workspace/organization/v1") && http.statusCode == 409
                    let rejected = url.path == "/api/workspace/composition/v1" &&
                        request.httpMethod == "PATCH" && http.statusCode == 400
                    #if !FLAREMAIL_DRAFT_SIMULATION
                    let recoveryConflict = FailedDraftFileRecovery.ConflictTransport.permits(request,response:http,origin:accepted)
                    let responseLimit = recoveryConflict ? FailedDraftFileRecovery.ConflictTransport.limit : maximum
                    #else
                    let recoveryConflict = false, responseLimit = maximum
                    #endif
                    guard http.statusCode == 200 || conflict || rejected || recoveryConflict else { return Reply(status: http.statusCode, body: Data()) }
                    guard http.mimeType == "application/json", http.expectedContentLength <= responseLimit,
                          http.value(forHTTPHeaderField: "Content-Range") == nil else { throw Failure.invalidResponse }
                    var data = Data()
                    for try await byte in stream {
                        try Task.checkCancellation()
                        guard data.count < responseLimit else { throw Failure.invalidResponse }
                        data.append(byte)
                    }
                    #if !FLAREMAIL_DRAFT_SIMULATION
                    if recoveryConflict { data = FailedDraftFileRecovery.ConflictTransport.checkedBody(data) }
                    #endif
                    return Reply(status: http.statusCode, body: data)
                }
                if url.path.hasSuffix("/inline/v1") {
                    let image = request.value(forHTTPHeaderField: "X-Inline-Slot") != nil
                    let (stream, response) = try await session.bytes(for: request)
                    defer { stream.task.cancel() }
                    guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalidResponse }
                    guard http.statusCode == 200 else { return Reply(status: http.statusCode, body: Data()) }
                    var headers = [String: String]()
                    for key in ["cache-control", "content-type", "content-length", "content-digest", "etag",
                                "content-security-policy", "cross-origin-resource-policy", "referrer-policy",
                                "x-content-type-options", "content-encoding", "content-range", "x-inline-revision",
                                "x-inline-index", "x-inline-width", "x-inline-height"] {
                        headers[key] = http.value(forHTTPHeaderField: key)
                    }
                    let limit = try InlineReading.responseLimit(headers, image: image)
                    guard http.expectedContentLength <= limit else { throw Failure.invalidResponse }
                    return try await Reply(status: 200, body: ExportPin.read(stream, limit: limit,
                        exact: headers["content-length"] != nil), fileHeaders: headers)
                }
                if url.path == "/api/workspace/composition/v1/attachments/export" {
                    guard request.httpMethod == "POST", url.query == nil, request.httpBody != nil,
                          request.value(forHTTPHeaderField:"Range") == nil else { throw Failure.invalidResponse }
                    let (stream,response) = try await session.bytes(for:request)
                    defer { stream.task.cancel() }
                    guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalidResponse }
                    guard http.statusCode == 200 else { return Reply(status:http.statusCode,body:Data()) }
                    var headers = [String:String]()
                    for key in DraftFileExport.responseHeaders { headers[key] = http.value(forHTTPHeaderField:key) }
                    let length = try DraftFileExport.length(headers)
                    guard http.expectedContentLength == Int64(length) else { throw Failure.invalidResponse }
                    return try await Reply(status:200,body:ExportPin.read(stream,limit:length,exact:true),fileHeaders:headers)
                }
                if url.path.hasSuffix("/export/v4") {
                    let pin = request.value(forHTTPHeaderField:"X-Attachment-Revision")
                    let inbound = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?
                        .contains(URLQueryItem(name:"entityKind",value:"inbound")) == true
                    let cap = pin == nil ? ExportPin.metadataLimit : (inbound ? 15 : 8)*1024*1024
                    let (stream,response) = try await session.bytes(for:request)
                    defer { stream.task.cancel() }
                    guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalidResponse }
                    guard http.statusCode == 200 else { return Reply(status:http.statusCode,body:Data()) }
                    var headers = [String:String]()
                    for key in ["content-type","content-length","content-disposition","content-digest","cache-control",
                                "x-content-type-options","content-security-policy","x-attachment-revision",
                                "content-encoding","content-range"] {
                        headers[key] = http.value(forHTTPHeaderField:key)
                    }
                    guard headers["content-range"] == nil, http.expectedContentLength <= cap,
                          headers["content-encoding"] == nil || headers["content-encoding"] == "identity"
                    else { throw Failure.invalidResponse }
                    var limit = cap
                    if let pin {
                        guard headers["x-attachment-revision"] == pin, headers["content-type"] == "application/octet-stream",
                              let length = headers["content-length"], let n = Int(length), String(n) == length,
                              (0...cap).contains(n) else { throw Failure.invalidResponse }
                        limit = n
                    } else if http.mimeType != "application/json" { throw Failure.invalidResponse }
                    return try await Reply(status:200,body:ExportPin.read(stream,limit:limit,exact:pin != nil),fileHeaders:headers)
                }
                if url.path.hasSuffix("/export") || url.path.hasSuffix("/export/v3") {
                    let binary = request.value(forHTTPHeaderField: "X-Attachment-Revision") != nil
                    let bound = binary ? SentFileSelection.maximum : SentFileSelection.metadataLimit
                    let (stream, response) = try await session.bytes(for: request)
                    defer { stream.task.cancel() }
                    guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalidResponse }
                    guard http.statusCode == 200 else { return Reply(status: http.statusCode, body: Data()) }
                    var headers: [String: String] = [:]
                    for key in ["content-type", "content-length", "content-disposition", "content-digest",
                                "x-inbox-revision", "x-attachment-revision", "content-encoding", "content-range"] {
                        headers[key] = http.value(forHTTPHeaderField: key)
                    }
                    guard http.expectedContentLength <= bound, headers["content-range"] == nil else {
                        throw Failure.invalidResponse
                    }
                    var limit = bound
                    if binary {
                        guard let length = headers["content-length"], let n = Int(length), (0...bound).contains(n),
                              String(n) == length, headers["content-type"] == "application/octet-stream",
                              headers["content-encoding"] == nil || headers["content-encoding"] == "identity",
                              headers["x-attachment-revision"] == request.value(forHTTPHeaderField: "X-Attachment-Revision")
                        else { throw Failure.invalidResponse }
                        limit = n
                    } else if http.mimeType?.lowercased() != "application/json" {
                        throw Failure.invalidResponse
                    }
                    let data = try await SentFileSelection.boundedBytes(stream, exactLength: binary ? limit : nil)
                    return Reply(status: 200, body: data, fileHeaders: headers)
                }
                if request.value(forHTTPHeaderField: "Accept") == "text/html" {
                    let (bytes, response) = try await session.bytes(for: request)
                    defer { bytes.task.cancel() }
                    guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalidResponse }
                    guard http.statusCode == 200 else { return Reply(status: http.statusCode, body: Data()) }
                    guard http.mimeType?.lowercased() == "text/html", http.textEncodingName?.lowercased() == "utf-8",
                          http.expectedContentLength <= InboundFormatting.byteLimit else { throw Failure.invalidResponse }
                    var data = Data()
                    for try await byte in bytes {
                        guard data.count < InboundFormatting.byteLimit else { throw Failure.invalidResponse }
                        data.append(byte)
                    }
                    return Reply(status: 200, body: data, htmlUTF8: true)
                }
                #endif
                let (data, reply) = try await session.data(for: request)
                guard let http = reply as? HTTPURLResponse, http.url == request.url else {
                    throw Failure.invalidResponse
                }
                return Reply(status: http.statusCode, body: data)
            }
        } catch {
            session.invalidateAndCancel()
            throw error
        }
    }
}

// This delegate has no mutable state. The test-only subclass adds an
// immutable certificate without overriding the redirect policy.
class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    final func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
extension PREPasswordSession {
    enum DraftRead: Sendable {
        case list(cursor: String?, search: ActiveDraft.Search)
        case active(id: String)
    }

    private func textURL(_ id: String) throws -> URL {
        try Task.checkCancellation()
        guard authenticated, !closed, id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil else { throw Failure.denied }
        let url = serviceOrigin.url.appending(path: "/api/workspace/drafts/" + id + "/text")
            .appending(queryItems: [.init(name: "entityKind", value: "draft"), .init(name: "folder", value: "drafts")])
        guard serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        return url
    }

    func readDraftTextVersion(_ id: String) async throws -> Data {
        let result = try await authenticatedGET(textURL(id), retireUnauthorizedEvenIfCancelled: true)
        guard result.status == 200, result.data.count <= 512 * 1024 else { throw Failure.invalidResponse }
        return result.data
    }

    func draftTextOperation(_ proof: DraftTextProof, submission: Data?) async throws -> DraftTextStatus {
        var request = URLRequest(url: try textURL(proof.version.id))
        guard !proof.expired else { return .expired }
        if let submission {
            request.httpMethod = "PATCH"
            request.setValue(serviceOrigin.url.absoluteString, forHTTPHeaderField: "Origin")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = submission
        } else {
            request.setValue(proof.operation, forHTTPHeaderField: "X-Draft-Operation-Id")
            request.setValue(proof.digest, forHTTPHeaderField: "X-Draft-Request-SHA256")
        }
        let stamp = generation
        let reply = try await exchange(request)
        guard generation == stamp, authenticated, !closed else { throw Failure.denied }
        if reply.status == 401 {
            generation = UUID()
            closed = true
            authenticated = false
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        return proof.result(reply, lookup: submission == nil)
    }

    func readServerDrafts(_ operation: DraftRead) async throws -> Data {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        let url: URL
        switch operation {
        case .list(let cursor, let search):
            var items = [URLQueryItem(name: "folder", value: "drafts"), URLQueryItem(name: "limit", value: "20")]
            if !search.query.isEmpty { items.append(.init(name: "q", value: search.query)) }
            if search.starredOnly { items.append(.init(name: "filter", value: search.filter)) }
            if let cursor {
                guard cursor.wholeMatch(of: #/[a-zA-Z0-9_-]{1,2048}/#) != nil else { throw Failure.invalidResponse }
                items.append(.init(name: "cursor", value: cursor))
            }
            var parts = URLComponents(url: serviceOrigin.url.appending(path: "/api/workspace/mailbox"),
                                      resolvingAgainstBaseURL: false)
            parts?.queryItems = items
            guard let encoded = parts?.percentEncodedQuery else { throw Failure.invalidResponse }
            parts?.percentEncodedQuery = encoded.replacingOccurrences(of: "+", with: "%2B")
            guard let scoped = parts?.url else { throw Failure.invalidResponse }
            url = scoped
        case .active(let id):
            guard id.wholeMatch(of: #/[a-zA-Z0-9_-]{1,128}/#) != nil else { throw Failure.invalidResponse }
            // P0-4 returns the v1 receipt on this active alias. Earlier servers
            // ignore the new kind/folder parameters and could include Trash.
            url = serviceOrigin.url.appending(path: "/api/workspace/drafts/" + id)
                .appending(queryItems: [.init(name: "active", value: "1")])
        }
        guard serviceOrigin.contains(url) else { throw Failure.denied }
        let result = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard result.status == 200, result.data.count <= 512 * 1024 else { throw Failure.invalidResponse }
        return result.data
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
extension PREPasswordSession {
    func protectionPage(_ kind: MailProtection.ListKind,
                        move: (direction: MailProtection.Direction, cursor: String)?) async throws -> Data {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        let path = kind == .blocked ? "blocked-senders" : "quarantine"
        var url = serviceOrigin.url.appending(path: "/api/workspace/\(path)")
        if let move {
            guard kind == .quarantine, MailProtection.validCursor(move.cursor) else { throw Failure.invalidResponse }
            url = url.appending(queryItems: [.init(name: "cursor", value: move.cursor),
                                             .init(name: "direction", value: move.direction.rawValue)])
        }
        guard serviceOrigin.contains(url) else { throw Failure.denied }
        let response = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard response.status == 200, response.data.count <= 512 * 1024 else { throw Failure.invalidResponse }
        return response.data
    }

    enum IssueReceipt { case accepted, changed }

    func changeIssue(_ review: DeliveryNotices.Review) async throws -> IssueReceipt {
        struct Request: Encodable {
            struct Incident: Encodable { let id, version: Int }
            let action: String
            let incident: Incident
        }
        try Task.checkCancellation()
        guard authenticated, !closed, review.row.state == .open || review.row.state == .acknowledged
        else { throw Failure.denied }
        let stamp = generation
        let url = serviceOrigin.url.appending(path: "/api/workspace/attention")
        guard serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(serviceOrigin.url.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Request(
            action: review.reopening ? "reopen" : "acknowledge",
            incident: .init(id: review.row.id, version: review.row.version)))
        let reply = try await exchange(request)
        guard stamp == generation, authenticated, !closed else { throw Failure.superseded }
        if reply.status == 401 {
            generation = UUID()
            authenticated = false
            closed = true
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        if reply.status == 404 || reply.status == 409 { return .changed }
        guard reply.status == 200, reply.body.count <= 16 * 1024 else { throw Failure.invalidResponse }
        try DeliveryNotices.validateReceipt(reply.body, for: review)
        return .accepted
    }

    func deliveryNotices(view: DeliveryNotices.View, kind: DeliveryNotices.Kind?, cursor: String?) async throws -> Data {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        var items = [URLQueryItem(name: "view", value: view.rawValue), URLQueryItem(name: "limit", value: "20")]
        if let kind { items.append(.init(name: "kind", value: kind.rawValue)) }
        if let cursor {
            guard cursor.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil else { throw Failure.invalidResponse }
            items.append(.init(name: "cursor", value: cursor))
        }
        let url = serviceOrigin.url.appending(path: "/api/workspace/attention").appending(queryItems: items)
        guard serviceOrigin.contains(url) else { throw Failure.denied }
        let response = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard response.status == 200, response.data.count <= 128 * 1024 else { throw Failure.invalidResponse }
        return response.data
    }

    func organizationDirectory() async throws -> Data { try await savedIdentityData() }

    enum CompositionRoute: Sendable {
        #if FLAREMAIL_DRAFT_SIMULATION
        case simulationPreview(SimulationCommand), simulationConfirm(SimulationReview), simulationLookup(SimulationProof)
        #endif
        case selection(Data), preview(Data), replyAvailability(Data), historicalReplyAvailability(Data), historicalReplyPreview(Data), save(Composition.Review), lookup(CompositionProof)
        case fileChange(DraftAttachments.Review), fileLookup(FileProof)
        case createSenders, create(DraftCreation.Review), createLookup(CreateProof), createSource(Composition.SourceReview)
    }

    func compose(_ route: CompositionRoute) async throws -> Reply {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        let base = serviceOrigin.url.appending(path: "/api/workspace/composition/v1")
        var request = URLRequest(url: base, cachePolicy: .reloadIgnoringLocalCacheData)
        switch route {
        #if FLAREMAIL_DRAFT_SIMULATION
        case .simulationPreview(let command):
            request.url = base.appending(path:"send/preflight")
            request.httpMethod = "POST"
            request.httpBody = command.preflight
        case .simulationConfirm(let review):
            guard review.proof.valid, review.bytes.count <= 32768,
                  CreateProof.sum(review.bytes) == review.proof.hash else { throw Failure.invalidResponse }
            request.url = base.appending(path:"send")
            request.httpMethod = "POST"
            request.httpBody = review.bytes
        case .simulationLookup(let proof):
            guard proof.valid, var parts = URLComponents(url:base.appending(path:"send"),resolvingAgainstBaseURL:false)
            else { throw Failure.invalidResponse }
            let id = proof.draftID.replacingOccurrences(of:":",with:"%3A")
            parts.percentEncodedQuery = "entityKind=draft&folder=drafts&id=\(id)"
            request.url = parts.url
            request.setValue(proof.operation,forHTTPHeaderField:"X-Composition-Operation-Id")
            request.setValue(proof.hash,forHTTPHeaderField:"X-Composition-Request-SHA256")
        #endif
        case .fileChange(let review):
            guard review.proof.current, (5...8_404_996).contains(review.frame.count),
                  CreateProof.sum(review.frame) == review.proof.hash else { throw Failure.invalidResponse }
            request.url = base.appending(path:"attachments")
            request.httpMethod = "POST"
            request.httpBody = review.frame
        case .fileLookup(let proof):
            guard proof.current, var parts = URLComponents(url:base.appending(path:"attachments"),
                                                           resolvingAgainstBaseURL:false)
            else { throw Failure.invalidResponse }
            let id = proof.draftID.replacingOccurrences(of:":",with:"%3A")
            parts.percentEncodedQuery = "entityKind=draft&folder=drafts&id=\(id)"
            request.url = parts.url
            request.setValue(proof.operation,forHTTPHeaderField:"X-Composition-Operation-Id")
            request.setValue(proof.hash,forHTTPHeaderField:"X-Composition-Request-SHA256")
        case .createSenders:
            request.url = base.appending(path:"create/senders")
        case .create(let review):
            guard review.proof.current, CreateProof.sum(review.bytes) == review.proof.hash else { throw Failure.invalidResponse }
            request.url = base.appending(path:"create")
            request.httpMethod = "POST"
            request.httpBody = review.bytes
        case .createSource(let review):
            guard review.proof.current, review.bytes.count <= 8192,
                  CreateProof.sum(review.bytes) == review.proof.hash else { throw Failure.invalidResponse }
            request.url = base.appending(path:"create/from-source")
            request.httpMethod = "POST"
            request.httpBody = review.bytes
        case .createLookup(let proof):
            guard proof.current else { throw Failure.invalidResponse }
            request.url = base.appending(path:"create")
            request.setValue(proof.operation,forHTTPHeaderField:"X-Composition-Operation-Id")
            request.setValue(proof.hash,forHTTPHeaderField:"X-Composition-Request-SHA256")
        case .selection(let data), .preview(let data), .replyAvailability(let data), .historicalReplyAvailability(let data), .historicalReplyPreview(let data):
            guard !data.isEmpty, data.count <= 8192 else { throw Failure.invalidResponse }
            switch route {
            case .selection: request.url = base.appending(path:"selection")
            case .preview: request.url = base.appending(path:"preview")
            case .replyAvailability: request.url = base.appending(path:"reply/availability")
            case .historicalReplyAvailability: request.url = base.appending(path:"reply/historical/availability")
            case .historicalReplyPreview: request.url = base.appending(path:"reply/historical/preview")
            default: throw Failure.invalidResponse
            }
            request.httpMethod = "POST"
            request.httpBody = data
        case .save(let review):
            guard review.proof.valid, review.bytes.count <= 2*1024*1024 else { throw Failure.invalidResponse }
            request.httpMethod = "PATCH"
            request.httpBody = review.bytes
        case .lookup(let proof):
            guard proof.valid, var parts = URLComponents(url:base,resolvingAgainstBaseURL:false)
            else { throw Failure.invalidResponse }
            let id = proof.draftID.replacingOccurrences(of:":",with:"%3A")
            parts.percentEncodedQuery = "entityKind=draft&folder=drafts&id=\(id)"
            request.url = parts.url
            request.setValue(proof.operation,forHTTPHeaderField:"X-Composition-Operation-Id")
            request.setValue(proof.hash,forHTTPHeaderField:"X-Composition-Request-SHA256")
        }
        if request.httpBody != nil {
            request.setValue(serviceOrigin.url.absoluteString, forHTTPHeaderField:"Origin")
            if case .fileChange = route {
                request.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
            } else { request.setValue("application/json",forHTTPHeaderField:"Content-Type") }
        }
        guard let url = request.url, serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        let stamp = generation
        let response = try await exchange(request)
        guard stamp == generation, authenticated, !closed else { throw Failure.denied }
        if response.status == 401 {
            generation = UUID()
            authenticated = false
            closed = true
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        return response
    }

    #if FLAREMAIL_REAL_V2
    // Dedicated dormant v2 session API. No caller can route an arbitrary
    // POST or hand a recovered receipt proof to a submission method.
    func realSendSessionEpoch() throws -> UUID {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        return generation
    }

    private func verifyRealSendContext(owner: String, epoch: UUID) throws {
        try Task.checkCancellation()
        guard RealSendWire.identifier(owner), authenticated, !closed, generation == epoch else { throw Failure.superseded }
    }

    private func exchangeRealSend(_ request: URLRequest, kind: RealSendTransport.Kind, owner: String,
                                  epoch: UUID, proof: RealSendProof? = nil) async throws -> Reply {
        try verifyRealSendContext(owner:owner,epoch:epoch)
        let scope = try RealSendTransport.inspect(request,origin:serviceOrigin)
        guard scope.kind == kind else { throw Failure.denied }
        switch kind {
        case .capability: break
        case .preflight:
            guard scope.owner == owner else { throw Failure.denied }
        case .confirmation, .lookup:
            guard let proof, scope.matches(proof,origin:serviceOrigin,owner:owner) else { throw Failure.denied }
        }
        return try await exchangePrivateV2(request,limit:kind.limit,owner:owner,epoch:epoch)
    }

    // All callers pin the exact typed operation before this shared context
    // fence. Exactly one app-level exchange, no alternate route or retry.
    private func exchangePrivateV2(_ request: URLRequest, limit: Int, owner: String, epoch: UUID) async throws -> Reply {
        try verifyRealSendContext(owner:owner,epoch:epoch)
        let response = try await exchange(request)
        guard generation == epoch, authenticated, !closed else { throw Failure.superseded }
        // Retire a current 401 even if the initiating task was cancelled
        // during exchange; cancellation does not make a response authoritative.
        if response.status == 401 {
            generation = UUID()
            closed = true
            authenticated = false
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        guard (100...599).contains(response.status) else { throw Failure.invalidResponse }
        guard response.status == 200 else { return Reply(status:response.status,body:Data()) }
        guard response.body.count <= limit else { throw Failure.invalidResponse }
        return response
    }

    /// Explicit read-only classification of the exact current typed active
    /// selection. The caller must also check its current editor/window grant
    /// after awaiting; a returned lineage is never authority to dispatch.
    func readDraftLineage(_ query: DraftLineageQuery, currentSelection: Composition.Selection, owner: String) async throws -> DraftLineageEvidence {
        let stamp = generation
        guard !realSendInFlight, query.matches(origin:serviceOrigin,owner:owner,generation:stamp,selection:currentSelection) else { throw Failure.denied }
        try verifyRealSendContext(owner:owner,epoch:stamp)
        let request = try query.request()
        guard try DraftLineageSessionTransport.inspect(request,origin:serviceOrigin) ==
            .classification(owner:owner,target:currentSelection.target,revision:currentSelection.revision) else { throw Failure.denied }
        let reply = try await exchangePrivateV2(request,limit:DraftLineageSessionTransport.limit,owner:owner,epoch:stamp)
        guard !realSendInFlight else { throw Failure.superseded }
        return try query.checked(reply,currentOrigin:serviceOrigin,currentOwner:owner,currentGeneration:generation,currentSelection:currentSelection)
    }

    /// Read the exact original typed-create operation, even after V1 receipt
    /// expiry. No mutation, alternate lookup, new operation or retry; a
    /// matching active result still requires a fresh typed draft selection.
    func readDraftCreationRecovery(_ query: DraftCreationRecoveryQuery, currentProof: CreateProof, owner: String) async throws -> DraftCreationRecoveryEvidence {
        let stamp = generation
        guard !realSendInFlight, query.matches(origin:serviceOrigin,owner:owner,generation:stamp,proof:currentProof) else { throw Failure.denied }
        try verifyRealSendContext(owner:owner,epoch:stamp)
        let request = try query.request()
        guard try DraftLineageSessionTransport.inspect(request,origin:serviceOrigin) == .recovery(currentProof) else { throw Failure.denied }
        let reply = try await exchangePrivateV2(request,limit:DraftLineageSessionTransport.limit,owner:owner,epoch:stamp)
        guard !realSendInFlight else { throw Failure.superseded }
        return try query.checked(reply,currentOrigin:serviceOrigin,currentOwner:owner,currentGeneration:generation,currentProof:currentProof)
    }

    func realSendCapability(_ probe: RealSendCapability.Probe, owner: String) async throws -> RealSendCapability {
        guard !realSendInFlight, probe.origin == serviceOrigin, RealSendWire.exact(probe.owner,owner) else { throw Failure.denied }
        try verifyRealSendContext(owner:owner,epoch:probe.generation)
        let response = try await exchangeRealSend(probe.request(),kind:.capability,owner:owner,epoch:probe.generation)
        return try probe.checked(response,currentGeneration:generation)
    }

    func realSendPreflight(_ command: RealSendCommand, owner: String) async throws -> RealSendReview {
        let stamp = generation
        guard !realSendInFlight, command.matchesContext(origin:serviceOrigin,owner:owner,generation:stamp) else { throw Failure.denied }
        let response = try await exchangeRealSend(command.request(),kind:.preflight,owner:owner,epoch:stamp)
        guard response.status == 200 else {
            if response.status == 429 { throw Failure.rateLimited }
            if response.status == 404 || response.status == 503 { throw Failure.unsupported }
            throw Failure.denied
        }
        return try command.review(response.body)
    }

    func realSendConfirm(_ handoff: RealSendHandoff, currentSelection: Composition.Selection,
                         generation expected: UUID, bcc: [Composition.Person], owner: String,
                         isCurrent: @escaping @MainActor @Sendable () -> Bool) async throws -> Reply {
        guard !realSendInFlight, !failedFileRecoveryInFlight else { await handoff.discard(); throw Failure.denied }
        realSendInFlight = true
        defer { realSendInFlight = false }
        do {
            try verifyRealSendContext(owner:owner,epoch:expected)
            let proof = handoff.proof
            guard proof.valid, proof.owner == owner, proof.scope == RealSendWire.scope(serviceOrigin,owner),
                  await isCurrent() else { throw Failure.denied }
            try verifyRealSendContext(owner:owner,epoch:expected)
        } catch {
            // The reservation survives even when a stale/cancelled handoff
            // never starts. The in-memory confirmation must not be reused.
            await handoff.discard()
            throw error
        }
        let request = try await handoff.take(currentSelection:currentSelection,generation:expected,bcc:bcc)
        // The coordinator locks editing and supplies the actual current
        // editor/window/Owner selection here. Recheck after the MainActor
        // hop; the request has already been burned if that context changed.
        guard await isCurrent() else { throw Failure.superseded }
        try verifyRealSendContext(owner:owner,epoch:expected)
        return try await exchangeRealSend(request,kind:.confirmation,owner:owner,epoch:expected,proof:handoff.proof)
    }

    func realSendLookup(_ proof: RealSendProof, owner: String, generation expected: UUID) async throws -> Reply {
        try verifyRealSendContext(owner:owner,epoch:expected)
        guard proof.valid, proof.owner == owner, proof.scope == RealSendWire.scope(serviceOrigin,owner) else { throw Failure.denied }
        // New authenticated generation after relaunch is permitted for the
        // same Owner+origin; the stored original digest is the only query pin.
        return try await exchangeRealSend(proof.lookupRequest(origin:serviceOrigin),kind:.lookup,owner:owner,epoch:expected,proof:proof)
    }
    #endif

    #if !FLAREMAIL_DRAFT_SIMULATION
    /// The actual password-session auth epoch is distinct from the controller
    /// generation, edit grant, row and page in the typed recovery Scope.
    func failedFileRecoverySessionEpoch() throws -> UUID {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        return generation
    }

    func failedFileRecoverySchema(owner: String,sessionEpoch: UUID) async throws -> Int {
        try Task.checkCancellation()
        guard authenticated,!closed,generation == sessionEpoch,RealSendWire.identifier(owner) else { throw Failure.denied }
        let request = FailedDraftFileRecovery.ModeProbe.request(serviceOrigin)
        try FailedDraftFileRecovery.ModeProbe.inspect(request,origin:serviceOrigin)
        let reply = try await exchange(request)
        guard authenticated,!closed,generation == sessionEpoch else { throw Failure.superseded }
        if reply.status == 401 {
            generation = UUID(); authenticated = false; closed = true; invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        return try FailedDraftFileRecovery.ModeProbe.parse(reply,owner:owner)
    }

    private var failedRecoveryBlocked: Bool {
        #if FLAREMAIL_REAL_V2
        failedFileRecoveryInFlight || realSendInFlight
        #else
        failedFileRecoveryInFlight
        #endif
    }
    private func verifyFailedRecovery(_ current: FailedDraftFileRecovery.Scope, epoch: UUID) throws {
        try Task.checkCancellation()
        guard authenticated, !closed, generation == epoch, current.origin == serviceOrigin,
              RealSendWire.identifier(current.owner), (53...56).contains(current.schemaVersion) else { throw Failure.superseded }
    }
    private func exchangeFailedRecovery(_ request: URLRequest, kind: FailedDraftFileRecovery.Transport.Kind,
                                        current: FailedDraftFileRecovery.Scope, epoch: UUID, proof: FailedDraftFileRecovery.Proof? = nil,
                                        isCurrent: @escaping @MainActor @Sendable () -> Bool) async throws -> Reply {
        try verifyFailedRecovery(current,epoch:epoch)
        let pin = try FailedDraftFileRecovery.Transport.inspect(request,origin:serviceOrigin)
        guard pin.kind == kind, pin.matches(current,proof:proof), await isCurrent() else { throw Failure.denied }
        try verifyFailedRecovery(current,epoch:epoch)
        // Exactly one business read or one explicitly reserved abandon. No
        // retry, alternate route or generic binary operation is attempted.
        let response = try await exchange(request)
        guard generation == epoch, authenticated, !closed else { throw Failure.superseded }
        if response.status == 401 {
            generation = UUID(); authenticated = false; closed = true
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        guard await isCurrent() else { throw Failure.superseded }
        try verifyFailedRecovery(current,epoch:epoch)
        guard (100...599).contains(response.status) else { throw Failure.invalidResponse }
        guard response.status == 200 else { return Reply(status:response.status,body:Data()) }
        guard response.body.count <= FailedDraftFileRecovery.Transport.responseLimit else { throw Failure.invalidResponse }
        return response
    }

    func readFailedDraftFileSelection(_ query: FailedDraftFileRecovery.SelectionQuery, current: FailedDraftFileRecovery.Scope,
                                      sessionEpoch: UUID, isCurrent: @escaping @MainActor @Sendable () -> Bool) async throws -> FailedDraftFileRecovery.Selection {
        guard !failedRecoveryBlocked, query.scope == current else { throw Failure.denied }
        let response = try await exchangeFailedRecovery(query.request(),kind:.selection,current:current,epoch:sessionEpoch,isCurrent:isCurrent)
        guard !failedRecoveryBlocked else { throw Failure.superseded }
        let evidence = try await query.checked(response,current:current)
        guard !failedRecoveryBlocked, await isCurrent() else { throw Failure.superseded }
        try verifyFailedRecovery(current,epoch:sessionEpoch)
        return evidence
    }

    /// The only abandon entry consumes the volatile handoff, not a URL or
    /// persisted proof. The exact durable reservation must still be present
    /// before taking and immediately before exchange. Unknown outcomes leave
    /// that reservation intact; only explicit GET correlation is possible.
    func abandonFailedDraftFile(_ confirmation: FailedDraftFileRecovery.Confirmation, current: FailedDraftFileRecovery.Scope,
                                sessionEpoch: UUID, store: FailedDraftFileRecovery.Store,
                                isCurrent: @escaping @MainActor @Sendable () -> Bool) async throws -> FailedDraftFileRecovery.Receipt {
        guard !failedRecoveryBlocked else { await confirmation.discard(); throw Failure.denied }
        failedFileRecoveryInFlight = true
        defer { failedFileRecoveryInFlight = false }
        let query = confirmation.receipt, proof = query.proof
        let pendingCurrent: @MainActor @Sendable () -> Bool = { isCurrent() && store.matches(current) && (try? store.pending()) == proof }
        let request: URLRequest
        do {
            try verifyFailedRecovery(current,epoch:sessionEpoch)
            guard query.scope == current, proof.matches(current), await pendingCurrent() else { throw Failure.denied }
            try verifyFailedRecovery(current,epoch:sessionEpoch)
            request = try await confirmation.take(current:current,store:store)
        } catch {
            await confirmation.discard()
            throw error
        }
        let response = try await exchangeFailedRecovery(request,kind:.abandon,current:current,epoch:sessionEpoch,proof:proof,isCurrent:pendingCurrent)
        return try query.checked(response,current:current)
    }

    func lookupFailedDraftFileReceipt(_ query: FailedDraftFileRecovery.ReceiptQuery, current: FailedDraftFileRecovery.Scope,
                                      sessionEpoch: UUID, store: FailedDraftFileRecovery.Store,
                                      isCurrent: @escaping @MainActor @Sendable () -> Bool) async throws -> FailedDraftFileRecovery.Receipt {
        guard !failedRecoveryBlocked, query.scope == current, query.proof.matches(current) else { throw Failure.denied }
        let proof = query.proof
        let pendingCurrent: @MainActor @Sendable () -> Bool = { isCurrent() && store.matches(current) && (try? store.pending()) == proof }
        let response = try await exchangeFailedRecovery(query.request(),kind:.receipt,current:current,epoch:sessionEpoch,proof:proof,isCurrent:pendingCurrent)
        guard !failedRecoveryBlocked else { throw Failure.superseded }
        return try query.checked(response,current:current)
    }

    /// Receipt readback is a metadata-only selection, never a ready draft or
    /// permission to upload, resend or physically delete an object. The
    /// coordinator keeps the exact ledger until this readback succeeds.
    func readbackFailedDraftFile(_ receipt: FailedDraftFileRecovery.Receipt, current: FailedDraftFileRecovery.Scope,
                                 sessionEpoch: UUID, store: FailedDraftFileRecovery.Store,
                                 isCurrent: @escaping @MainActor @Sendable () -> Bool) async throws -> FailedDraftFileRecovery.Result {
        guard !failedRecoveryBlocked, receipt.proof.matches(current) else { throw Failure.denied }
        let proof = receipt.proof
        let pendingCurrent: @MainActor @Sendable () -> Bool = { isCurrent() && store.matches(current) && (try? store.pending()) == proof }
        let response = try await exchangeFailedRecovery(receipt.readbackRequest(current:current),kind:.selection,current:current,epoch:sessionEpoch,isCurrent:pendingCurrent)
        guard !failedRecoveryBlocked else { throw Failure.superseded }
        return try receipt.checkedReadback(response,current:current)
    }
    #endif

    /// Authenticated, exact v1 draft transfer. A 401 retires the session
    /// even if its originating task was cancelled while awaiting the response.
    func draftTransfer(_ command: DraftTransferRequest, expectedOrigin: SelfHostedOrigin) async throws -> Reply {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        guard expectedOrigin.url == serviceOrigin.url else { throw Failure.invalidOrigin }
        let request = try command.request(origin:serviceOrigin)
        let stamp = generation
        let response = try await exchange(request)
        guard stamp == generation, authenticated, !closed else { throw Failure.denied }
        if response.status == 401 {
            generation = UUID()
            authenticated = false
            closed = true
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        if case .export(let plan) = command {
            if response.status == 200 { _ = try plan.verify(response) }
        } else {
            guard response.body.count <= 16*1024 else { throw Failure.invalidResponse }
        }
        return response
    }

    /// The caller must retain the live original row/editor and edit scope
    /// across this bounded read, then strictly reselect before publishing
    /// candidates. The reader contains only a current fixed source target.
    func readForwardOriginalFiles(_ reader: ForwardOriginalReader,expectedOrigin: SelfHostedOrigin) async throws -> [OriginalFileChoice] {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        guard expectedOrigin.url == serviceOrigin.url else { throw Failure.invalidOrigin }
        let url = try reader.url(origin:serviceOrigin)
        let response = try await authenticatedGET(url,retireUnauthorizedEvenIfCancelled:true)
        guard response.status == 200, authenticated, !closed else { throw Failure.invalidResponse }
        try Task.checkCancellation()
        return try reader.choices(response.data)
    }

    // Only after explicit file selection. The v3 opt-in detail supplies the
    // Inbox pin. No file request here ever uses download mode.
    func compositionPin(_ source: Composition.Source, file: Composition.File) async throws -> Composition.Pin {
        try Task.checkCancellation()
        let t = source.target
        guard authenticated, !closed, t.valid, file.canReference else { throw Failure.invalidResponse }
        let pin: TextFilePin
        var inbox: String?
        if t.entityKind == "inbound" {
            guard t.id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil, source.archive == nil
            else { throw Failure.invalidResponse }
            let url = serviceOrigin.url.appending(path:"/api/workspace/messages/\(t.id)/detail")
                .appending(queryItems:[.init(name:"attachmentScope",value:"inbox-v3")])
            guard serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
            let deadline = ContinuousClock.now.advanced(by:.seconds(60))
            let detail = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled:true)
            guard detail.status == 200 else { throw Failure.invalidResponse }
            let target = try InboundFileScope.composition(source,file:file,data:detail.data)
            let review = try InboundFileReview(target,data:detail.data,session:generation,deadline:deadline)
            guard review.scope.domainId.utf8.elementsEqual(t.domainId.utf8), try await currentRecipient(review)
            else { throw Failure.invalidResponse }
            inbox = review.inboxRevision
            let metadata = try await inboundFileGET(review,pin:nil)
            _ = try checkedWireObject(metadata.body)
            pin = try TextFilePin(owner:source.owner,id:t.id,scope:.inbox(review),fileID:file.id,
                                   filename:file.filename,size:file.size,metadata:metadata.body)
        } else {
            guard t.folder == "sent", t.id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil
            else { throw Failure.invalidResponse }
            let url = serviceOrigin.url.appending(path:"/api/workspace/messages/\(t.id)/attachments/\(file.id)/export")
                .appending(queryItems:[.init(name:"entityKind",value:"message"),.init(name:"folder",value:"sent"),
                                       .init(name:"mode",value:"metadata")])
            guard serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
            var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
            request.setValue("identity", forHTTPHeaderField:"Accept-Encoding")
            request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
            let metadata = try await checkedFileReply(request)
            _ = try checkedWireObject(metadata.body)
            pin = try TextFilePin(owner:source.owner,id:t.id,scope:.sent,fileID:file.id,
                                   filename:file.filename,size:file.size,metadata:metadata.body)
        }
        guard pin.sha256 == file.sha256 else { throw Failure.invalidResponse }
        return .init(file:file,exportRevision:pin.revision,inboxRevision:inbox)
    }


    func checkFilingSession() throws {
        guard authenticated, !closed, !draftSaving, !draftRequiresResolution, draftEditorID == nil
        else { throw Failure.denied }
        #if FLAREMAIL_INTERNAL_OUTBOUND
        guard !internalOutboundInFlight, !internalOutboundUncertain, internalOutboundReview == nil,
              try !outboundLedger().isPending(origin: serviceOrigin.url) else { throw Failure.denied }
        #endif
    }

    enum OrganizationRoute: Sendable {
        case catalog, selection(Data), commit(Data), lookup(OrganizationProof)
    }

    func organize(_ route: OrganizationRoute) async throws -> Reply {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        let base = serviceOrigin.url.appending(path: "/api/workspace/organization/v1")
        var request = URLRequest(url: base, cachePolicy: .reloadIgnoringLocalCacheData)
        switch route {
        case .catalog: break
        case .selection(let data), .commit(let data):
            guard !data.isEmpty, data.count <= 32768 else { throw Failure.invalidResponse }
            if case .selection = route { request.url = base.appending(path: "selection") }
            request.httpMethod = "POST"
            request.setValue(serviceOrigin.url.absoluteString, forHTTPHeaderField: "Origin")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = data
        case .lookup(let proof):
            guard proof.valid else { throw Failure.invalidResponse }
            request.setValue(proof.operation, forHTTPHeaderField: "X-Organization-Operation-Id")
            request.setValue(proof.digest, forHTTPHeaderField: "X-Organization-Request-SHA256")
        }
        guard let url = request.url, serviceOrigin.contains(url), url.query == nil else { throw Failure.invalidOrigin }
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let stamp = generation
        let reply = try await exchange(request)
        guard generation == stamp, authenticated, !closed else { throw Failure.denied }
        if reply.status == 401 {
            generation = UUID()
            closed = true
            authenticated = false
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        return reply
    }

    enum RestoreRoute: Sendable {
        case list(String?)
        case detail(TrashRestoreItem)
        case commit(TrashRestoreItem, RestoreProof)
        case lookup(RestoreProof)
    }

    func restoreExchange(_ route: RestoreRoute) async throws -> Reply {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        let base = serviceOrigin.url.appending(path: "/api/workspace/trash/restore/v1")
        func target(_ kind: String, _ id: String) throws -> URL {
            guard ["draft", "message", "inbound"].contains(kind),
                  id.wholeMatch(of: #/[A-Za-z0-9:_-]{1,256}/#) != nil,
                  var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw Failure.invalidResponse }
            let encoded = id.replacingOccurrences(of: ":", with: "%3A")
            parts.percentEncodedQuery = "folder=trash&entityKind=\(kind)&id=\(encoded)"
            guard let url = parts.url else { throw Failure.invalidResponse }
            return url
        }
        var request: URLRequest
        switch route {
        case .list(let cursor):
            var items = [URLQueryItem(name: "limit", value: "20")]
            if let cursor {
                guard cursor.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil else { throw Failure.invalidResponse }
                items.append(.init(name: "cursor", value: cursor))
            }
            request = URLRequest(url: base.appending(queryItems: items))
        case .detail(let row):
            request = URLRequest(url: try target(row.entityKind, row.id))
            request.setValue(row.revision, forHTTPHeaderField: "X-Trash-Revision")
        case .commit(let row, let proof):
            guard try RestoreProof(row, operation: proof.operation) == proof,
                  proof.expires > Int(Date().timeIntervalSince1970) else { throw Failure.invalidResponse }
            request = URLRequest(url: try target(row.entityKind, row.id))
            request.httpMethod = "POST"
            request.setValue(serviceOrigin.url.absoluteString, forHTTPHeaderField: "Origin")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["operationId": proof.operation,
                "ownerUserId": row.ownerUserId, "revision": row.revision])
        case .lookup(let proof):
            guard proof.valid else { throw Failure.invalidResponse }
            request = URLRequest(url: try target(proof.kind, proof.id))
            request.setValue(proof.operation, forHTTPHeaderField: "X-Trash-Operation-Id")
            request.setValue(proof.digest, forHTTPHeaderField: "X-Trash-Request-SHA256")
        }
        guard let url = request.url, serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let stamp = generation
        let reply = try await exchange(request)
        guard generation == stamp, authenticated, !closed else { throw Failure.denied }
        if reply.status == 401 {
            generation = UUID()
            closed = true
            authenticated = false
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        guard reply.body.count <= 512 * 1024 else { throw Failure.invalidResponse }
        return reply
    }

    func trashPage(cursor: String?) async throws -> TrashSummary.Page {
        struct Envelope: Decodable { let ok: Bool; let data: TrashSummary.Page }
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        var items = [URLQueryItem(name: "limit", value: "20")]
        if let cursor {
            guard cursor.wholeMatch(of: #/[a-zA-Z0-9_-]{1,4096}/#) != nil else { throw Failure.invalidResponse }
            items.append(.init(name: "cursor", value: cursor))
        }
        let url = serviceOrigin.url.appending(path: "/api/workspace/trash").appending(queryItems: items)
        guard serviceOrigin.contains(url) else { throw Failure.denied }
        let response = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard response.status == 200, response.data.count <= 512 * 1024 else { throw Failure.invalidResponse }
        let envelope = try JSONDecoder().decode(Envelope.self, from: response.data)
        guard envelope.ok else { throw Failure.invalidResponse }
        return envelope.data
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
extension PREPasswordSession {
    // Deliberately outside the ordinary JSON read allowlist.
    func safeInboundText(id: String) async throws -> AttributedString {
        try Task.checkCancellation()
        guard authenticated, !closed, id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
              var parts = URLComponents(url: serviceOrigin.url, resolvingAgainstBaseURL: false)
        else { throw Failure.denied }
        parts.percentEncodedPath = "/api/workspace/messages/email%3A\(id.dropFirst(6))/html"
        parts.queryItems = [.init(name: "mode", value: "safe")]
        guard let url = parts.url, serviceOrigin.contains(url) else { throw Failure.denied }
        var request = URLRequest(url: url)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let current = generation
        let reply = try await exchange(request)
        guard generation == current, authenticated, !closed else { throw Failure.superseded }
        if reply.status == 401 {
            generation = UUID()
            authenticated = false
            closed = true
            invalidateTransport()
        }
        try Task.checkCancellation()
        guard reply.status == 200, reply.htmlUTF8 else { throw Failure.invalidResponse }
        return try InboundFormatting.project(reply.body)
    }

    func readCollectionText(_ target: MailCollection.Target) async throws -> String {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        switch target {
        case .draft(let draft, let senderID):
            let data = try await readServerDrafts(.active(id: draft.id))
            return try draft.text(data, expectedSenderID: senderID)
        case .inbound(let id, _, _, _, _):
            guard id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
                  var parts = URLComponents(url: serviceOrigin.url, resolvingAgainstBaseURL: false)
            else { throw Failure.invalidResponse }
            parts.percentEncodedPath = "/api/workspace/messages/email%3A\(id.dropFirst(6))/detail"
            guard let url = parts.url, serviceOrigin.contains(url), Self.supportsRead(parts)
            else { throw Failure.denied }
            let reply = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
            guard reply.status == 200, reply.data.count <= 512 * 1024 else { throw Failure.invalidResponse }
            return try MailCollection.verifiedInboundText(reply.data, target: target)
        }
    }

    func readCollection(_ section: MailCollection.Section, label: MailCollection.Label?, cursor: String?,
                        query: String = "", filter: MailCollection.Filter = .all) async throws -> Data {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        let url: URL
        guard MailboxFieldSearch.query.reviewedQuery(query) == query, section != .starred || filter != .starred
        else { throw Failure.invalidResponse }
        if section == .labels && label == nil {
            guard cursor == nil, query.isEmpty, filter == .all else { throw Failure.invalidResponse }
            url = serviceOrigin.url.appending(path: "/api/workspace/labels")
        } else {
            var items = [URLQueryItem(name: "folder", value: section == .starred ? "starred" : "label"),
                         URLQueryItem(name: "limit", value: "20")]
            if let label {
                guard section == .labels, label.valid else { throw Failure.invalidResponse }
                items.append(.init(name: "label", value: label.id))
            }
            if !query.isEmpty { items.append(.init(name: "q", value: query)) }
            if filter != .all { items.append(.init(name: "filter", value: filter.rawValue)) }
            if let cursor {
                guard cursor.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil else { throw Failure.invalidResponse }
                items.append(.init(name: "cursor", value: cursor))
            }
            var parts = URLComponents(url: serviceOrigin.url.appending(path: "/api/workspace/mailbox"),
                                      resolvingAgainstBaseURL: false)
            parts?.queryItems = items
            let encoded = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            parts?.percentEncodedQuery = encoded
            guard let scoped = parts?.url, encoded != nil else { throw Failure.invalidResponse }
            url = scoped
        }
        guard serviceOrigin.contains(url) else { throw Failure.denied }
        let reply = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard reply.status == 200, reply.data.count <= 512 * 1024 else { throw Failure.invalidResponse }
        return reply.data
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
extension PREPasswordSession {
    func typedSentTimeline(_ target: SentDetailTarget, status: SentMetadata.Status?) async throws -> SentDeliveryTimeline {
        try Task.checkCancellation()
        guard authenticated, !closed, target.id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil
        else { throw Failure.denied }
        let url = serviceOrigin.url.appending(path: "/api/workspace/messages/\(target.id)/delivery")
            .appending(queryItems: [.init(name: "entityKind", value: "message"), .init(name: "folder", value: "sent")])
        guard serviceOrigin.contains(url) else { throw Failure.denied }
        let result = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard result.status == 200 else { throw Failure.invalidResponse }
        return try SentDeliveryTimeline(result.data, target: target, status: status)
    }

    func inlineGET(_ target: InlineTarget, slot: InlineManifest.Slot?) async throws -> Reply {
        try Task.checkCancellation()
        guard authenticated, !closed, target.valid,
              var parts = URLComponents(url: serviceOrigin.url, resolvingAgainstBaseURL: false)
        else { throw Failure.denied }
        parts.percentEncodedPath = "/api/workspace/messages/email%3A\(target.id.dropFirst(6))/inline/v1"
        parts.queryItems = [.init(name: "ownerUserId", value: target.owner), .init(name: "entityKind", value: "inbound"),
                            .init(name: "folder", value: target.folder), .init(name: "addressId", value: target.address),
                            .init(name: "domainId", value: target.domain), .init(name: "mode", value: slot == nil ? "document" : "image")]
        guard let url = parts.url, serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "GET"
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue(target.recipient, forHTTPHeaderField: "X-Inline-Recipient")
        request.setValue(slot?.slotId, forHTTPHeaderField: "X-Inline-Slot")
        let reply = try await checkedFileReply(request)
        let limit = try InlineReading.responseLimit(reply.fileHeaders, image: slot != nil)
        guard reply.body.count <= limit, reply.fileHeaders["content-length"] == nil || reply.body.count == limit
        else { throw Failure.invalidResponse }
        return reply
    }

    func binaryFile(_ source: ExportSource, domain: String, pin: ExportPin?) async throws -> Reply {
        try Task.checkCancellation()
        guard authenticated, !closed, source.eligible, ExportSource.token(domain),
              var parts = URLComponents(url:serviceOrigin.url,resolvingAgainstBaseURL:false)
        else { throw Failure.denied }
        let mail = source.id.replacingOccurrences(of:":",with:"%3A")
        let file = source.fileID.replacingOccurrences(of:":",with:"%3A")
        parts.percentEncodedPath = "/api/workspace/messages/\(mail)/attachments/\(file)/export/v4"
        parts.queryItems = [.init(name:"entityKind",value:source.kind),.init(name:"folder",value:source.folder),
                            .init(name:"ownerUserId",value:source.owner),.init(name:"addressId",value:source.address),
                            .init(name:"domainId",value:domain),.init(name:"mode",value:pin == nil ? "metadata" : "download")]
        guard let url = parts.url, serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
        request.httpMethod = "GET"
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        request.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        if let pin {
            guard pin.source.observation == source.observation, pin.source.fileID == source.fileID,
                  pin.domain == domain else { throw Failure.invalidResponse }
            request.setValue(pin.revision,forHTTPHeaderField:"X-Attachment-Revision")
            request.setValue(pin.sha256,forHTTPHeaderField:"X-Attachment-SHA256")
        }
        let stamp = generation
        let response = try await exchange(request)
        guard generation == stamp, authenticated, !closed else { throw Failure.denied }
        if response.status == 401 {
            generation = UUID()
            authenticated = false
            closed = true
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        guard response.status == 200 else { throw Failure.invalidResponse }
        if let pin { try pin.verify(response.body,response.fileHeaders) }
        return response
    }

    private func sentFileGET(_ target: SentDetailTarget, file: SentAttachmentSummary,
                             selection: SentFileSelection?) async throws -> Reply {
        try Task.checkCancellation()
        guard authenticated, !closed, !target.isSearch, file.supportsTextDownload,
              target.id.wholeMatch(of: #/[a-zA-Z0-9_-]{1,128}/#) != nil else { throw Failure.denied }
        let path = "/api/workspace/messages/\(target.id)/attachments/\(file.id)/export"
        let url = serviceOrigin.url.appending(path: path).appending(queryItems: [
            .init(name: "entityKind", value: "message"), .init(name: "folder", value: "sent"),
            .init(name: "mode", value: selection == nil ? "metadata" : "download")
        ])
        guard serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let selection {
            request.setValue(selection.pin.revision, forHTTPHeaderField: "X-Attachment-Revision")
            request.setValue(file.sha256, forHTTPHeaderField: "X-Attachment-SHA256")
        }
        return try await checkedFileReply(request)
    }

    private func checkedFileReply(_ request: URLRequest) async throws -> Reply {
        let stamp = generation
        let response = try await exchange(request)
        guard stamp == generation, authenticated, !closed else { throw Failure.denied }
        if response.status == 401 {
            generation = UUID()
            closed = true
            authenticated = false
            invalidateTransport()
        }
        try Task.checkCancellation()
        guard response.status == 200 else { throw Failure.invalidResponse }
        return response
    }

    func checkSentFile(_ target: SentDetailTarget, file: SentAttachmentSummary) async throws -> SentFileSelection {
        let result = try await sentFileGET(target, file: file, selection: nil)
        return try SentFileSelection(target, file, metadata: result.body)
    }

    func downloadSentText(_ selection: SentFileSelection) async throws -> String? {
        let result = try await sentFileGET(selection.target, file: selection.file, selection: selection)
        return selection.verifiedText(result.body, headers: result.fileHeaders)
    }

    func reviewInboundFile(_ target: InboundFileTarget, deadline: ContinuousClock.Instant) async throws -> InboundFileReview {
        try Task.checkCancellation()
        let url = serviceOrigin.url.appending(path: "/api/workspace/messages/\(target.id)/detail")
            .appending(queryItems: [.init(name: "attachmentScope", value: "inbox-v3")])
        guard authenticated, !closed, serviceOrigin.contains(url), .now < deadline else { throw Failure.denied }
        let result = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard result.status == 200, .now < deadline else { throw Failure.invalidResponse }
        return try InboundFileReview(target, data: result.data, session: generation, deadline: deadline)
    }

    private func current(_ review: InboundFileReview) -> Bool {
        authenticated && !closed && !Task.isCancelled && generation == review.session && .now < review.deadline
    }

    func currentRecipient(_ review: InboundFileReview) async throws -> Bool {
        guard current(review) else { return false }
        let data = try await savedIdentityData()
        guard current(review) else { return false }
        return try review.matchesDirectory(data)
    }

    private func inboundFileGET(_ review: InboundFileReview, pin: TextFilePin?) async throws -> Reply {
        guard current(review) else { throw Failure.denied }
        let target = review.target
        let path = "/api/workspace/messages/\(target.id)/attachments/\(target.file.id)/export/v3"
        let url = serviceOrigin.url.appending(path: path).appending(queryItems: [
            .init(name: "entityKind", value: "inbound"), .init(name: "folder", value: "inbox"),
            .init(name: "mode", value: pin == nil ? "metadata" : "download")
        ])
        guard serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue(review.inboxRevision, forHTTPHeaderField: "X-Inbox-Revision")
        if let pin {
            request.setValue(pin.revision, forHTTPHeaderField: "X-Attachment-Revision")
            request.setValue(pin.sha256, forHTTPHeaderField: "X-Attachment-SHA256")
        }
        let result = try await checkedFileReply(request)
        guard current(review) else { throw Failure.denied }
        return result
    }

    func checkInboundFile(_ review: InboundFileReview) async throws -> TextFilePin {
        let result = try await inboundFileGET(review, pin: nil)
        let file = review.target.file
        return try TextFilePin(owner: review.scope.ownerUserId, id: review.scope.id, scope: .inbox(review),
                               fileID: file.id, filename: file.filename, size: file.size, metadata: result.body)
    }

    func downloadInboundText(_ choice: InboundFileSelection) async throws -> String? {
        let reply = try await inboundFileGET(choice.review, pin: choice.pin)
        guard reply.fileHeaders["x-inbox-revision"] == choice.review.inboxRevision else { return nil }
        return choice.pin.verifiedText(reply.body, headers: reply.fileHeaders)
    }

    private func searchGET(_ scope: ActiveSearchScope, selection: ActiveSearchScope.Selection? = nil,
                           cursor: String? = nil) async throws -> Data {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        let url = try scope.url(serviceOrigin.url, selection: selection, cursor: cursor)
        guard serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let selection {
            guard generation == selection.session, selection.valid(at: searchNow()) else { throw Failure.invalidResponse }
            request.setValue(selection.proof, forHTTPHeaderField: "X-Search-Proof")
        }
        let stamp = generation
        let response = try await exchange(request)
        guard generation == stamp, authenticated, !closed else { throw Failure.denied }
        if response.status == 401 {
            generation = UUID()
            closed = true
            authenticated = false
            invalidateTransport()
        }
        try Task.checkCancellation()
        guard response.status == 200 else { throw Failure.invalidResponse }
        return response.body
    }

    func collectionDirectory() async throws -> VerifiedCollection.Directory {
        try await VerifiedCollection.Directory(savedIdentityData())
    }

    func verifiedCollectionGET(_ page: VerifiedCollection, selection: VerifiedCollection.Item?) async throws -> Data {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        let path = "/api/workspace/collections/v1" + (selection == nil ? "" : "/detail")
        var fields = [("collection", page.source.key)]
        if let label = page.source.label {
            guard label.valid else { throw Failure.invalidResponse }
            fields.append(("label", label.id))
        }
        if let identity = page.identity { fields.append(("identity", identity.id)) }
        if let selection {
            guard page.rows.contains(where: { $0.id == selection.id }), selection.deadline > .now,
                  selection.wire.expiresAt > Int(Date().timeIntervalSince1970) else { throw Failure.invalidResponse }
            let row = selection.wire
            fields += [("entityKind", row.entityKind), ("id", row.id), ("folder", row.folder),
                       ("addressId", row.addressId), ("domainId", row.domainId)]
        } else {
            fields.append(("limit", "20"))
            if let cursor = page.cursor { fields.append(("cursor", cursor)) }
        }
        guard var parts = URLComponents(url: serviceOrigin.url.appending(path: path), resolvingAgainstBaseURL: false)
        else { throw Failure.invalidOrigin }
        parts.queryItems = fields.map { URLQueryItem(name: $0.0, value: $0.1) }
        let encoded = parts.percentEncodedQuery?.replacingOccurrences(of: ":", with: "%3A")
        parts.percentEncodedQuery = encoded
        guard let url = parts.url, serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let selection { request.setValue(selection.proof, forHTTPHeaderField: "X-Collection-Proof") }
        let stamp = generation
        let reply = try await exchange(request)
        guard stamp == generation, authenticated, !closed else { throw Failure.denied }
        if reply.status == 401 {
            generation = UUID()
            authenticated = false
            closed = true
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        guard reply.status == 200 else { throw Failure.invalidResponse }
        return reply.body
    }

    func selectActiveSearch(
        _ scope: ActiveSearchScope, isCurrent: @MainActor @Sendable () -> Bool
    ) async throws -> ActiveSearchScope.Selection {
        var walk = ActiveSearchScope.Walk(session: generation)
        for _ in 0..<3 {
            guard await isCurrent(), generation == walk.session, walk.valid(at: searchNow())
            else { throw Failure.denied }
            let started = ContinuousClock.now
            let data = try await searchGET(scope, cursor: walk.cursor)
            if let selection = try scope.select(data, walk: &walk, now: searchNow(), started: started) {
                return selection
            }
        }
        throw Failure.invalidResponse
    }

    func readActiveSearch(_ selection: ActiveSearchScope.Selection) async throws -> String {
        let data = try await searchGET(selection.scope, selection: selection)
        let value = try selection.verify(data, now: searchNow())
        guard selection.valid(at: searchNow()) else { throw Failure.invalidResponse }
        return value
    }

    func typedSentContent(_ target: SentDetailTarget) async throws -> SentMessageContent {
        try Task.checkCancellation()
        guard authenticated, !closed, !target.isSearch, target.id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil
        else { throw Failure.denied }
        let url = serviceOrigin.url.appending(path: "/api/workspace/messages/\(target.id)/body")
            .appending(queryItems: [.init(name: "entityKind", value: "message"), .init(name: "folder", value: "sent")])
        guard serviceOrigin.contains(url) else { throw Failure.denied }
        let result = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard result.status == 200 else { throw Failure.invalidResponse }
        return try target.verify(result.data)
    }

    func sentMetadata(for row: ReadOnlyClient.Summary) async throws -> SentMetadata {
        try Task.checkCancellation()
        guard authenticated, !closed, SentMetadata.eligible(row) else { throw Failure.denied }
        let url = serviceOrigin.url.appending(path: "/api/workspace/messages/\(row.id)")
        guard serviceOrigin.contains(url) else { throw Failure.denied }
        let result = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard result.status == 200 else { throw Failure.invalidResponse }
        return try SentMetadata(result.data, row: row)
    }

    func ownerAIOverview() async throws -> AIOverview? {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        let url = serviceOrigin.url.appending(path: "/api/workspace/ai/settings/providers")
        guard serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        let reply = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        if reply.status == 403 { return nil }
        guard reply.status == 200, reply.data.count <= 128 * 1024 else { throw Failure.invalidResponse }
        return try AIOverview.parse(reply.data)
    }

    /// A forbidden response clears the Owner view without claiming that the entire session expired.
    func ownerAudit(after cursor: MCPAudit.Cursor?) async throws -> MCPAudit? {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        var url = serviceOrigin.url.appending(path: "/api/workspace/integrations/mcp")
        if let cursor {
            url.append(queryItems: [.init(name: "time", value: String(cursor.time)),
                                    .init(name: "id", value: cursor.id)])
        }
        guard serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        let reply = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        if reply.status == 403 { return nil }
        guard reply.status == 200, reply.data.count <= 512 * 1024 else { throw Failure.invalidResponse }
        return try MCPAudit.parse(reply.data, after: cursor)
    }

    func matchesDraftSender(_ preview: LocalDraftStage.Preview, source: LocalDraftStage,
                            fresh: LocalDraftStage) async throws -> Bool {
        let catalog = try await savedIdentityData()
        try Task.checkCancellation()
        return try preview.checkedReplacement(source: source, fresh: fresh, catalog: catalog) != nil
    }

    private func savedIdentityData() async throws -> Data {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        let url = serviceOrigin.url.appending(path: "/api/workspace/mail-identities")
        let reply = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard reply.status == 200, reply.data.count <= 512 * 1024 else { throw Failure.invalidResponse }
        return reply.data
    }

    func countIdentities() async throws -> [IdentityCounts.Option] {
        try await IdentityCounts.catalog(savedIdentityData())
    }

    func savedSender(_ address: RoutingStatus.Address, in list: RoutingStatus) async throws -> RoutingStatus.Sender {
        let data = try await savedIdentityData()
        try Task.checkCancellation()
        return try list.sender(address, from: data)
    }

    func savedRoutingStatus() async throws -> RoutingStatus {
        try await RoutingStatus.parse(savedIdentityData())
    }

    func scopedMetrics(for option: IdentityCounts.Option) async throws -> IdentityCounts.Totals {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        let url = serviceOrigin.url.appending(path: "/api/workspace/mailbox/metrics")
            .appending(queryItems: [.init(name: "identity", value: option.id)])
        guard serviceOrigin.contains(url) else { throw Failure.denied }
        let reply = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard reply.status == 200, reply.data.count <= MailboxNavigationMetrics.maximumResponseBytes
        else { throw Failure.invalidResponse }
        return try IdentityCounts.parse(reply.data, for: option)
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
extension PREPasswordSession {
    func identityMail(for option: IdentityCounts.Option, scope: IdentityMail.Scope,
                      category: IdentityMail.Category, query: String, cursor: String?,
                      label: MailCollection.Label?, subset: MailCollection.Filter) async throws -> Data {
        try Task.checkCancellation()
        guard authenticated, !closed else { throw Failure.denied }
        var items = [URLQueryItem(name: "folder", value: scope.folder),
                     URLQueryItem(name: "identity", value: option.id),
                     URLQueryItem(name: "limit", value: "20")]
        if scope == .label {
            guard option.supportsSearch, let label, label.valid else { throw Failure.invalidResponse }
            items.append(.init(name: "label", value: label.id))
            if subset != .all { items.append(.init(name: "filter", value: subset.rawValue)) }
        } else {
            guard label == nil, subset == .all else { throw Failure.invalidResponse }
            if scope == .unread { items.append(.init(name: "filter", value: scope.filter)) }
        }
        if category != .all {
            guard scope.folder == "inbox" else { throw Failure.invalidResponse }
            items.append(.init(name: "category", value: category.rawValue))
        }
        if !query.isEmpty {
            guard option.supportsSearch, query.utf16.count <= 200 else { throw Failure.invalidResponse }
            items.append(.init(name: "q", value: query))
        }
        if let cursor {
            guard cursor.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil else { throw Failure.invalidResponse }
            items.append(.init(name: "cursor", value: cursor))
        }
        var parts = URLComponents(url: serviceOrigin.url.appending(path: "/api/workspace/mailbox"),
                                  resolvingAgainstBaseURL: false)
        parts?.queryItems = items
        guard let encoded = parts?.percentEncodedQuery else { throw Failure.invalidResponse }
        parts?.percentEncodedQuery = encoded.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts?.url, serviceOrigin.contains(url) else { throw Failure.denied }
        let reply = try await authenticatedGET(url, retireUnauthorizedEvenIfCancelled: true)
        guard reply.status == 200, reply.data.count <= 512 * 1024 else { throw Failure.invalidResponse }
        return reply.data
    }
}
#endif

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
extension PREPasswordSession {
    /// nil means a recognized pre-insert rejection. Other failures may have committed.
    func createOwnerLabel(_ review: SelfHostedInbox.NewLabelReview, origin: URL) async throws -> MailCollection.Label? {
        struct Receipt: Decodable {
            struct Payload: Decodable { let label: MailCollection.Label }
            let ok: Bool
            let data: Payload
        }
        struct Rejection: Decodable {
            struct Detail: Decodable { let code: String }
            let ok: Bool
            let error: Detail
        }
        try Task.checkCancellation()
        guard authenticated, !closed, origin == serviceOrigin.url,
              MailCollection.Label.proposedName(review.name)?.utf8.elementsEqual(review.name.utf8) == true
        else { throw Failure.denied }
        let stamp = generation
        let url = origin.appending(path: "/api/workspace/labels")
        guard serviceOrigin.contains(url), url.query == nil else { throw Failure.invalidOrigin }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["name": review.name])
        let reply = try await exchange(request)
        guard generation == stamp, authenticated, !closed else { throw Failure.superseded }
        if reply.status == 401 {
            generation = UUID()
            authenticated = false
            closed = true
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        guard reply.body.count <= 64 * 1024 else { throw Failure.invalidResponse }
        // MAIL_LABEL_EXISTS can also follow a missing post-insert read. Keep that result uncertain.
        if let result = try? JSONDecoder().decode(Rejection.self, from: reply.body), !result.ok,
           (reply.status == 409 && result.error.code == "MAIL_LABEL_LIMIT") ||
           (reply.status == 400 && result.error.code == "INVALID_LABEL_NAME") { return nil }
        guard reply.status == 201, let receipt = try? JSONDecoder().decode(Receipt.self, from: reply.body),
              receipt.ok, UUID(uuidString: receipt.data.label.id) != nil,
              receipt.data.label.name.utf8.elementsEqual(review.name.utf8),
              MailCollection.Label.validSet([receipt.data.label]) else { throw Failure.invalidResponse }
        return receipt.data.label
    }

    func changeInboundLabel(_ choice: SelfHostedInbox.LabelChoice, rowID: String, origin: URL) async throws {
        struct Receipt: Decodable {
            struct Payload: Decodable { let labels: [MailCollection.Label] }
            let ok: Bool
            let data: Payload
        }
        try Task.checkCancellation()
        guard authenticated, !closed, origin == serviceOrigin.url,
              rowID.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
              MailCollection.Label.validSet([choice.label]) else { throw Failure.denied }
        let stamp = generation
        let url = origin.appending(path: "/api/workspace/labels/\(choice.label.id)/messages")
        guard serviceOrigin.contains(url) else { throw Failure.invalidOrigin }
        var request = URLRequest(url: url)
        request.httpMethod = choice.adding ? "PUT" : "DELETE"
        request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["kind": "inbound", "id": String(rowID.dropFirst(6))])
        let reply = try await exchange(request)
        guard generation == stamp, authenticated, !closed else { throw Failure.superseded }
        if reply.status == 401 {
            generation = UUID()
            authenticated = false
            closed = true
            invalidateTransport()
            throw Failure.denied
        }
        try Task.checkCancellation()
        guard reply.status == 200, reply.body.count <= 64 * 1024,
              let receipt = try? JSONDecoder().decode(Receipt.self, from: reply.body), receipt.ok,
              MailCollection.Label.matches(receipt.data.labels, expected: choice.expected)
        else { throw Failure.invalidResponse }
    }
}
#endif

#if FLAREMAIL_DRAFT_SIMULATION
extension PREPasswordSession {
    static func simulation(origin: URL, leaf: Data) throws -> PREPasswordSession {
        guard SimulationTrust.permits(origin), leaf.count <= 8192,
              let certificate = SecCertificateCreateWithData(nil,leaf as CFData)
        else { throw Failure.invalidOrigin }
        return try makeSession(origin:origin,allowedOrigin:origin,delegate:SimulationTrust(certificate))
    }
}
#endif
