#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

private let invalidOriginal = PREPasswordSession.Failure.invalidResponse
private func exactOriginal(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }

/// A read-only, short-lived input made from the original *current* identity
/// row and a fresh strict selection/directory response. The caller still
/// owns the active editor, generation and grant across every suspension.
/// Contains neither file bytes nor an arbitrary download URL.
struct ForwardOriginalReader: Sendable {
    enum Kind: Sendable { case inbox, sent }
    let source: Composition.Source
    let selection: Composition.Selection
    let kind: Kind
    let deadline: ContinuousClock.Instant

    init(row: IdentityMail.Row,source: Composition.Source,preserved: Composition.Selection,
         selectionReply: Data,directoryReply: Data,now: ContinuousClock.Instant = .now) throws {
        guard let original = row.compositionSource, row.proofScope == nil,
              source.readerBinding == nil, original.readerBinding == nil,
              row.token == source.token, row.pageStamp == source.page,
              original.token == source.token, original.page == source.page,
              original.target == source.target, exactOriginal(original.owner,source.owner),
              original.option == source.option, exactOriginal(original.option.name,source.option.name),
              exactOriginal(original.subject,source.subject), exactOriginal(row.subject,source.subject),
              exactOriginal(original.date,source.date), MailSummaryTimestamp.parse(source.date) == row.date,
              source.archive == nil, original.archive == nil, original.messageID == source.messageID,
              source.target.valid, source.option.kind == .address,
              let owner = source.option.owner, exactOriginal(owner,source.owner),
              exactOriginal(source.option.key,source.target.addressId), exactOriginal(source.option.domainID,source.target.domainId)
        else { throw invalidOriginal }
        switch (source.target.entityKind,source.target.folder) {
        case ("inbound","inbox"):
            guard source.target.id.wholeMatch(of:#/email:[A-Za-z0-9_-]{1,128}/#) != nil,
                  exactOriginal(row.id,"inbound:"+source.target.id),
                  let target = row.target, case .inbound(let id,let date,let messageID,let recipient,let address) = target,
                  let sourceMessageID = source.messageID, !sourceMessageID.isEmpty,
                  exactOriginal(source.target.id,id), exactOriginal(source.date,date),
                  exactOriginal(sourceMessageID,messageID), exactOriginal(source.option.name,recipient),
                  let address, exactOriginal(source.target.addressId,address)
            else { throw invalidOriginal }
            kind = .inbox
        case ("message","sent"):
            guard source.target.id.wholeMatch(of:#/[A-Za-z0-9_-]{1,128}/#) != nil,
                  exactOriginal(row.id,"workspace:"+source.target.id), row.target == nil else { throw invalidOriginal }
            kind = .sent
        default: throw invalidOriginal
        }
        self.source = source
        selection = try Self.current(source,previous:preserved,selectionReply:selectionReply,directoryReply:directoryReply)
        deadline = now.advanced(by:.seconds(60))
    }

    private static func current(_ source: Composition.Source,previous: Composition.Selection,
                                selectionReply: Data,directoryReply: Data) throws -> Composition.Selection {
        _ = try strictWireObject(directoryReply,limit:128*1024)
        var validator = Organization()
        try validator.checkDirectory(directoryReply)
        let directory = try VerifiedCollection.Directory(directoryReply)
        guard exactOriginal(directory.owner,source.owner), directory.permits(source.option,receiving:false),
              source.target.folder != "inbox" || directory.permits(source.option,receiving:true)
        else { throw invalidOriginal }
        let result = try Composition.Selection.parse(selectionReply,source:source,directory:directory,strictReply:true)
        guard result.supportsFiles, !result.isDraft, result.archivedAt == nil, result == previous,
              exactOriginal(result.subject,previous.subject), exactOriginal(result.ownerUserId,previous.ownerUserId),
              exactOriginal(result.from.name,previous.from.name), exactOriginal(result.from.email,previous.from.email),
              result.attachments.count == previous.attachments.count,
              zip(result.attachments,previous.attachments).allSatisfy({ $0.0.exactlyMatches($0.1) })
        else { throw invalidOriginal }
        return result
    }

    /// Use again after the reader response and before exposing candidates.
    /// A changed original must be reopened, not silently substituted.
    func requireCurrent(selectionReply: Data,directoryReply: Data,now: ContinuousClock.Instant = .now) throws {
        guard now < deadline else { throw invalidOriginal }
        _ = try Self.current(source,previous:selection,selectionReply:selectionReply,directoryReply:directoryReply)
    }

    func url(origin: SelfHostedOrigin,now: ContinuousClock.Instant = .now) throws -> URL {
        guard now < deadline, var parts = URLComponents(url:origin.url,resolvingAgainstBaseURL:false)
        else { throw invalidOriginal }
        switch kind {
        case .inbox:
            parts.percentEncodedPath = "/api/workspace/messages/email%3A\(source.target.id.dropFirst(6))/detail"
            parts.percentEncodedQuery = "attachmentScope=inbox-v3"
        case .sent:
            parts.percentEncodedPath = "/api/workspace/messages/\(source.target.id)/body"
            parts.percentEncodedQuery = "entityKind=message&folder=sent"
        }
        guard let url = parts.url, origin.contains(url), parts.fragment == nil else { throw invalidOriginal }
        return url
    }

    /// Names/sizes only. This does not supply a copy pin and must never
    /// issue an export/download or copy. Explicit selection obtains fc1.
    func choices(_ bytes: Data,now: ContinuousClock.Instant = .now) throws -> [OriginalFileChoice] {
        guard now < deadline else { throw invalidOriginal }
        switch kind {
        case .inbox:
            let evidence = try ForwardInboxEvidence.verify(bytes,source:source)
            // A preserved composition text pin cannot silently disappear or
            // disagree with the complete scoped reader. Binary files need
            // not be present in that smaller composition projection.
            guard selection.attachments.allSatisfy({ pin in
                evidence.files.contains { row in
                    let file = row.metadata
                    return exactOriginal(pin.id,file.id) && exactOriginal(pin.filename,file.filename) &&
                        exactOriginal(pin.contentType,file.contentType) && pin.size == file.size &&
                        !file.inline && file.contentId == nil && row.inboxRevision != nil
                }
            }) else { throw invalidOriginal }
            let observation = UUID()
            return evidence.files.indices.compactMap {
                OriginalFileChoice.scopedInbox(evidence,index:$0,selection:selection,source:source,observation:observation)
            }
        case .sent:
            let target = SentDetailTarget(owner:source.owner,id:source.target.id)
            let raw = try strictWireObject(bytes,limit:2*1024*1024)
            guard Set(raw.keys) == ["ok","requestId","data"], ExportSource.token(raw["requestId"] as? String ?? ""),
                  let data = raw["data"] as? [String:Any], let files = data["attachments"] as? [[String:Any]]
            else { throw invalidOriginal }
            let content = try target.verify(bytes)
            guard content.exportProjection, let attachments = content.attachments, attachments.count == files.count,
                  selection.attachments.allSatisfy({ pin in
                      attachments.contains { file in
                          exactOriginal(pin.id,file.id) && exactOriginal(pin.filename,file.filename) &&
                              exactOriginal(pin.contentType,file.mediaType) && pin.size == file.byteCount &&
                              exactOriginal(pin.sha256,file.sha256) && !file.inline && file.noContentID
                      }
                  })
            else { throw invalidOriginal }
            // The body response's links are presentation hints, never used
            // as request targets. Reject a contradictory link if present.
            for (raw,file) in zip(files,attachments) {
                if let supplied = raw["downloadUrl"] {
                    guard let path = supplied as? String,
                          exactOriginal(path,"/api/workspace/messages/\(target.id)/attachments/\(file.id)")
                    else { throw invalidOriginal }
                }
            }
            return attachments.indices.compactMap {
                OriginalFileChoice.sent(target,content:content,index:$0,selection:selection,source:source)
            }
        }
    }
}

/// The Inbox-v3 response attests an active managed parent. Its i3 pin
/// applies only to small text files, not other eligible copy candidates.
/// The typed metadata remains separate from #109's full fc1 source proof.
struct ForwardInboxEvidence: Sendable {
    struct File: Decodable, Sendable {
        let metadata: InboundFileScope.Detail.File
        let inboxRevision: String?
        private enum Field: String,CodingKey { case inboxRevision }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy:Field.self)
            guard fields.contains(.inboxRevision) else { throw invalidOriginal }
            inboxRevision = try fields.decodeIfPresent(String.self,forKey:.inboxRevision)
            metadata = try InboundFileScope.Detail.File(from:decoder,allowingInboxRevision:true)
            // Backend Inbox-v3 only emits i3 for ready ordinary small text.
            // A binary attachment may legitimately have a null value.
            if let pin = inboxRevision {
                guard pin.wholeMatch(of:#/i3\.[a-f0-9]{64}/#) != nil,
                      metadata.contentType == "text/plain", metadata.filename.lowercased().hasSuffix(".txt"),
                      (0...256*1024).contains(metadata.size), !metadata.inline, metadata.contentId == nil
                else { throw invalidOriginal }
            }
        }
    }

    let scope: InboundFileReview.Scope
    let messageID: String
    let files: [File]

    private struct Envelope: Decodable {
        struct Payload: Decodable {
            struct Detail: Decodable {
                let inboxScope: InboundFileReview.Scope
                let date, messageId, envelopeRecipient, recipientAddressId: String
                let attachments: [File]
            }
            let detail: Detail
        }
        let ok: Bool
        let requestId: String
        let data: Payload
    }

    static func verify(_ bytes: Data,source: Composition.Source) throws -> Self {
        let raw = try strictWireObject(bytes,limit:512*1024)
        let envelope = try JSONDecoder().decode(Envelope.self,from:bytes)
        guard Set(raw.keys) == ["ok","requestId","data"], envelope.ok, ExportSource.token(envelope.requestId),
              let data = raw["data"] as? [String:Any], Set(data.keys) == ["detail"],
              let detail = data["detail"] as? [String:Any],
              InboundFileReview.Scope.exact(detail["inboxScope"])
        else { throw invalidOriginal }
        let value = envelope.data.detail, scope = value.inboxScope
        guard source.target.valid, source.target.entityKind == "inbound", source.target.folder == "inbox",
              source.target.id.wholeMatch(of:#/email:[A-Za-z0-9_-]{1,128}/#) != nil,
              source.archive == nil, source.option.kind == .address,
              scope.version == 3, scope.entityKind == "inbound", scope.folder == "inbox", scope.status == "active",
              exactOriginal(scope.ownerUserId,source.owner), exactOriginal(scope.id,source.target.id),
              exactOriginal(scope.recipientAddressId,source.target.addressId), exactOriginal(scope.domainId,source.target.domainId),
              exactOriginal(scope.envelopeRecipient,source.option.name), exactOriginal(scope.sentAt,source.date),
              exactOriginal(value.date,source.date), exactOriginal(value.recipientAddressId,source.target.addressId),
              exactOriginal(value.envelopeRecipient,source.option.name), let messageID = source.messageID,
              exactOriginal(value.messageId,messageID), ExportSource.checksum(scope.messageRevision),
              value.attachments.count <= 32, Set(value.attachments.map { $0.metadata.id }).count == value.attachments.count,
              value.attachments.allSatisfy({ file in
                  file.metadata.size >= 0 && exactOriginal(file.metadata.downloadUrl,
                      "/api/workspace/messages/email%3A\(scope.id.dropFirst(6))/attachments/\(file.metadata.id)")
              })
        else { throw invalidOriginal }
        return Self(scope:scope,messageID:messageID,files:value.attachments)
    }

    private init(scope: InboundFileReview.Scope,messageID: String,files: [File]) {
        self.scope = scope
        self.messageID = messageID
        self.files = files
    }
}
#endif
