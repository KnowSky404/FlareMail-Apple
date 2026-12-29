#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import CryptoKit
import Foundation
import Observation

private let invalidTransfer = PREPasswordSession.Failure.invalidResponse
private typealias FileObject = [String:Any]
private func exactFile(_ left: String, _ right: String) -> Bool { left.utf8.elementsEqual(right.utf8) }
private func transferJSON(_ fields: FileObject) throws -> Data {
    let data = try JSONSerialization.data(withJSONObject:fields,options:[.sortedKeys,.withoutEscapingSlashes])
    guard data.count <= 16 * 1024 else { throw invalidTransfer }
    return data
}

extension Composition.File {
    var transferFields: [String:Any] {
        ["id":id,"filename":filename,"contentType":contentType,"size":size,"sha256":sha256]
    }

    var validTransferPin: Bool {
        valid && ExportSource.token(id,limit:256) && DraftAttachments.safeName(filename) && DraftAttachments.mime(contentType)
    }

    func exactlyMatches(_ other: Composition.File) -> Bool {
        exactFile(id,other.id) && exactFile(filename,other.filename) && exactFile(contentType,other.contentType) &&
            size == other.size && exactFile(sha256,other.sha256)
    }
}

/// The reviewed ordered pins and current draft generation. Never accepts a
/// filename, file URL or arbitrary message ID in place of a selected pin.
struct DraftFileSnapshot: Sendable {
    let target: Organization.Target
    let owner, revision, updatedAt: String
    let bodyRevision: String?
    let attachmentRevision: Int
    let sender: Composition.Identity
    let files: [Composition.File]
    private let encoded: Data

    init(_ draft: Composition.Selection) throws {
        guard draft.version == 1, DraftAttachments.supported(draft),
              ExportSource.token(draft.ownerUserId), ExportSource.checksum(draft.revision),
              let updated = draft.updatedAt, MailSummaryTimestamp.parse(updated) != nil,
              draft.bodyRevision.map({ ExportSource.token($0) }) ?? true,
              let counter = draft.attachmentRevision, draft.from.canSend,
              exactFile(draft.from.addressId,draft.target.addressId), exactFile(draft.from.domainId,draft.target.domainId),
              draft.attachments.allSatisfy(\.validTransferPin) else { throw invalidTransfer }
        target = draft.target
        owner = draft.ownerUserId
        revision = draft.revision
        updatedAt = updated
        bodyRevision = draft.bodyRevision
        attachmentRevision = counter
        sender = draft.from
        files = draft.attachments
        encoded = try transferJSON(Self.wire(owner:owner,target:target,revision:revision,updated:updatedAt,
                                             body:bodyRevision,counter:attachmentRevision,files:files))
    }

    private static func wire(owner: String,target: Organization.Target,revision: String,updated: String,
                             body: String?,counter: Int,files: [Composition.File]) -> FileObject {
        ["ownerUserId":owner,"target":target.fields,"revision":revision,"expectedUpdatedAt":updated,
         "bodyRevision":body as Any? ?? NSNull(),"attachmentRevision":counter,"attachments":files.map(\.transferFields)]
    }

    fileprivate var fields: FileObject {
        Self.wire(owner:owner,target:target,revision:revision,updated:updatedAt,body:bodyRevision,
                  counter:attachmentRevision,files:files)
    }

    /// Preserve raw response strings. The older generic composition adapter
    /// may reserialize values; attachment pins must never normalize an owner,
    /// filename or attachment ID before comparison.
    func requireRefresh(_ body: Data,source: Composition.Source,directory: VerifiedCollection.Directory) throws {
        let selected = try Composition.Selection.parse(body,source:source,directory:directory,strictReply:true)
        guard matches(try Self(selected)) else { throw invalidTransfer }
    }

    func matches(_ current: DraftFileSnapshot) -> Bool {
        encoded == current.encoded && sender == current.sender && exactFile(sender.name,current.sender.name) &&
            exactFile(sender.email,current.sender.email)
    }
}

/// Fixed relative routes only. The existing authenticated session owns cookies,
/// rejects redirects and rechecks generation. No credentials or arbitrary URL.
enum DraftTransferRequest: Sendable {
    case export(DraftFileExport)
    case selectCopy(OriginalFileChoice)
    case copy(ForwardFileCopyReview)

    var path: String {
        switch self {
        case .export: "/api/workspace/composition/v1/attachments/export"
        case .selectCopy: "/api/workspace/composition/v1/attachments/copy/selection"
        case .copy: "/api/workspace/composition/v1/attachments/copy"
        }
    }
    var body: Data {
        switch self {
        case .export(let plan): plan.body
        case .selectCopy(let choice): choice.selectionBody
        case .copy(let review): review.body
        }
    }
    func request(origin: SelfHostedOrigin) throws -> URLRequest {
        let url = origin.url.appending(path:path)
        guard origin.contains(url), url.path == path, url.query == nil,
              !body.isEmpty, body.count <= 16*1024 else { throw invalidTransfer }
        if case .copy(let review) = self {
            guard review.proof.current, CreateProof.sum(body) == review.proof.hash else { throw invalidTransfer }
        }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue(origin.url.absoluteString,forHTTPHeaderField:"Origin")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        request.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        request.httpBody = body
        return request
    }
}

struct DraftFileExport: Sendable {
    static let responseHeaders = ["content-type","content-length","content-disposition","content-digest","cache-control",
        "x-content-type-options","content-security-policy","referrer-policy","x-attachment-id","x-attachment-revision",
        "content-encoding","content-range"]
    let draft: DraftFileSnapshot
    let file: Composition.File
    let body: Data

    init(_ draft: DraftFileSnapshot, fileID: String) throws {
        guard let pin = draft.files.first(where:{ exactFile($0.id,fileID) }) else { throw invalidTransfer }
        self.draft = draft
        file = pin
        var command = draft.fields
        command["attachmentId"] = pin.id
        body = try transferJSON(command)
    }

    /// Exact RFC8187 filename* and ASCII fallback emitted by draft export.
    /// ASCII fallback substitutes each non-ASCII Unicode scalar once, not
    /// each UTF-16 code unit (including astral characters). Do not decode a
    /// server-provided filename into a local path.
    static func disposition(_ name: String) -> String? {
        guard DraftAttachments.safeName(name) else { return nil }
        let ascii = name.unicodeScalars.map { (32...126).contains($0.value) ? String($0) : "_" }.joined()
        let attr = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~".utf8)
        let encoded = name.utf8.map { attr.contains($0) ? String(UnicodeScalar($0)) : String(format:"%%%02X",$0) }.joined()
        return "attachment; filename=\"\(ascii)\"; filename*=UTF-8''\(encoded)"
    }

    static func length(_ headers: [String:String], maximum: Int = 8*1024*1024) throws -> Int {
        guard headers["content-type"] == "application/octet-stream", headers["content-range"] == nil,
              headers["content-encoding"] == nil || headers["content-encoding"] == "identity",
              let value = headers["content-length"], let size = Int(value), String(size) == value,
              (0...maximum).contains(size) else { throw invalidTransfer }
        return size
    }

    func verify(_ reply: PREPasswordSession.Reply) throws -> VerifiedDraftDownload {
        let headers = reply.fileHeaders
        guard reply.status == 200, try Self.length(headers) == file.size,
              headers["x-attachment-id"] == file.id, headers["x-attachment-revision"] == "d1."+draft.revision,
              headers["content-disposition"] == Self.disposition(file.filename),
              headers["cache-control"] == "private, no-store", headers["x-content-type-options"] == "nosniff",
              headers["content-security-policy"] == "default-src 'none'; sandbox", headers["referrer-policy"] == "no-referrer",
              SentAttachmentSummary.matchesContent(reply.body,mediaType:"application/octet-stream",length:String(file.size),
                  digest:headers["content-digest"] ?? "",byteCount:file.size,sha256:file.sha256) else { throw invalidTransfer }
        return VerifiedDraftDownload(file:file,bytes:reply.body)
    }
}

/// A successful byte-integrity check is not a promise that a file is safe
/// to interpret. Only the following conservative native preview candidates
/// are exposed. Other verified files stay Save-to-Files-only; no WebView.
public struct VerifiedDraftDownload: Sendable {
    public enum Preview: Sendable, Equatable { case text(String), pdf, image, fileOnly }
    public let filename, contentType: String
    public let size: Int
    public let sha256: String
    public let preview: Preview
    let bytes: Data

    fileprivate init(file: Composition.File, bytes: Data) {
        filename = file.filename
        contentType = file.contentType
        size = file.size
        sha256 = file.sha256
        self.bytes = bytes
        if file.contentType == "text/plain", file.size <= 256*1024, SentAttachmentSummary.safeTextName(file.filename),
           !bytes.contains(0), let text = String(data:bytes,encoding:.utf8) {
            preview = .text(text)
        } else if Self.safePreviewName(file.filename,mime:file.contentType), !bytes.isEmpty {
            switch file.contentType {
            case "application/pdf" where bytes.starts(with:"%PDF-".utf8): preview = .pdf
            case "image/jpeg" where bytes.starts(with:[255,216,255]): preview = .image
            case "image/png" where bytes.starts(with:[137,80,78,71,13,10,26,10]): preview = .image
            case "image/gif" where bytes.starts(with:"GIF87a".utf8) || bytes.starts(with:"GIF89a".utf8): preview = .image
            case "image/webp" where bytes.starts(with:"RIFF".utf8) && bytes.dropFirst(8).starts(with:"WEBP".utf8): preview = .image
            default: preview = .fileOnly
            }
        } else { preview = .fileOnly }
    }

    private static func safePreviewName(_ name: String,mime: String) -> Bool {
        guard DraftAttachments.safeName(name), let suffix = name.split(separator:".",omittingEmptySubsequences:false).last,
              suffix.utf8.allSatisfy({ $0 < 128 }), name.contains(".") else { return false }
        return ["pdf":"application/pdf","jpg":"image/jpeg","jpeg":"image/jpeg","gif":"image/gif",
                "png":"image/png","webp":"image/webp"][suffix.lowercased()] == mime
    }
}

/// Typed evidence from one accepted ordinary reader. The ID is not an input
/// to the public user interface. The server pins the checksum/metadata again.
struct OriginalFileChoice: Sendable {
    let observation, sourceToken, sourcePage: UUID
    let owner, revision: String
    let target: Organization.Target
    let sender: Composition.Identity
    let id, filename, contentType: String
    let size: Int
    let sha256: String?
    let selectionBody: Data

    private init?(selection: Composition.Selection, source: Composition.Source, observation: UUID, id: String, filename: String,
                  contentType: String, size: Int, sha256: String?) {
        guard selection.version == 1, selection.target.valid, selection.supportsFiles, !selection.isDraft,
              selection.archivedAt == nil, (selection.target.folder == "inbox" && selection.target.entityKind == "inbound")
                || (selection.target.folder == "sent" && selection.target.entityKind == "message"),
              source.target == selection.target, source.archive == nil, source.option.kind == .address,
              exactFile(source.owner,selection.ownerUserId), exactFile(source.option.key,selection.from.addressId),
              exactFile(source.option.domainID,selection.from.domainId), exactFile(source.option.name,selection.from.email),
              MailSummaryTimestamp.parse(source.date) != nil,
              ExportSource.token(selection.ownerUserId), ExportSource.checksum(selection.revision),
              selection.from.canSend, selection.target.folder != "inbox" || selection.from.canReceive,
              selection.from.addressId == selection.target.addressId, selection.from.domainId == selection.target.domainId,
              ExportSource.token(id,limit:256), (0...8*1024*1024).contains(size),
              DraftAttachments.safeName(filename), DraftAttachments.mime(contentType),
              sha256.map(ExportSource.checksum) ?? true,
              Self.supported(filename:filename,contentType:contentType,size:size)
        else { return nil }
        // Small text can also be present in the typed composition selection.
        // If it is present, it must agree with the accepted reader evidence.
        if let listed = selection.attachments.first(where:{ exactFile($0.id,id) }) {
            guard exactFile(listed.filename,filename), exactFile(listed.contentType,contentType), listed.size == size,
                  sha256 == nil || listed.sha256 == sha256 else { return nil }
        }
        guard let body = try? transferJSON(["ownerUserId":selection.ownerUserId,"target":selection.target.fields,
                                            "revision":selection.revision,"attachmentId":id]) else { return nil }
        self.observation = observation
        sourceToken = source.token
        sourcePage = source.page
        owner = selection.ownerUserId
        revision = selection.revision
        target = selection.target
        sender = selection.from
        self.id = id
        self.filename = filename
        self.contentType = contentType
        self.size = size
        self.sha256 = sha256 ?? selection.attachments.first(where:{ exactFile($0.id,id) })?.sha256
        selectionBody = body
    }

    private static func supported(filename: String,contentType: String,size: Int) -> Bool {
        (contentType == "text/plain" && size <= 256*1024 && SentAttachmentSummary.safeTextName(filename)) ||
            ExportSource.disposition(filename,contentType) != nil
    }

    static func inbox(_ scope: InboundFileScope, detail: ReadOnlyClient.InboundDetail, index: Int,
                      selection: Composition.Selection, source: Composition.Source, observation: UUID) -> Self? {
        guard detail.exportProjection, !detail.hasOmittedAttachments, let set = detail.fileSet,
              selection.target.entityKind == "inbound", selection.target.folder == "inbox",
              exactFile(selection.ownerUserId,scope.owner), exactFile(selection.target.id,scope.id),
              exactFile(selection.from.addressId,scope.address), exactFile(selection.from.email,scope.recipient),
              detail.recipientAddressId == scope.address, exactFile(detail.envelopeRecipient,scope.recipient),
              exactFile(set.date,scope.date), exactFile(source.date,scope.date), set.attachments.count == detail.attachments.count,
              Set(set.attachments.map(\.id)).count == set.attachments.count, set.attachments.indices.contains(index)
        else { return nil }
        let file = set.attachments[index], shown = detail.attachments[index]
        guard !file.inline, file.contentId == nil, shown.inline == false, shown.byteCount == file.size,
              shown.mediaType == file.contentType, exactFile(shown.filename,file.filename),
              exactFile(file.downloadUrl,"/api/workspace/messages/email%3A\(scope.id.dropFirst(6))/attachments/\(file.id)")
        else { return nil }
        return Self(selection:selection,source:source,observation:observation,id:file.id,filename:file.filename,
                    contentType:file.contentType,size:file.size,sha256:nil)
    }

    /// Inbox-v3 verifies the active parent and the managed recipient scope.
    /// A nil i3 pin is legitimate for binary files; the explicit fc1 copy
    /// selection will re-check ready state and the full immutable object.
    static func scopedInbox(_ evidence: ForwardInboxEvidence,index: Int,
                            selection: Composition.Selection,source: Composition.Source,observation: UUID) -> Self? {
        let scope = evidence.scope
        guard selection.target.entityKind == "inbound", selection.target.folder == "inbox",
              exactFile(selection.ownerUserId,scope.ownerUserId), exactFile(selection.target.id,scope.id),
              exactFile(selection.from.addressId,scope.recipientAddressId), exactFile(selection.from.domainId,scope.domainId),
              exactFile(selection.from.email,scope.envelopeRecipient), exactFile(source.date,scope.sentAt),
              let messageID = source.messageID, exactFile(messageID,evidence.messageID),
              evidence.files.indices.contains(index) else { return nil }
        let observed = evidence.files[index]
        let file = observed.metadata
        guard !file.inline, file.contentId == nil, file.contentType != "text/plain" || observed.inboxRevision != nil,
              exactFile(file.downloadUrl,"/api/workspace/messages/email%3A\(scope.id.dropFirst(6))/attachments/\(file.id)")
        else { return nil }
        return Self(selection:selection,source:source,observation:observation,id:file.id,filename:file.filename,
                    contentType:file.contentType,size:file.size,sha256:nil)
    }

    /// A subsequent independently verified read gets a new observation ID.
    /// Match every actual file/source pin, not the observation nonce. The
    /// originally selected choice remains bound to its own review and fc1.
    func sameCurrentFile(_ observed: OriginalFileChoice) -> Bool {
        sourceToken == observed.sourceToken && sourcePage == observed.sourcePage &&
            target == observed.target && owner == observed.owner && revision == observed.revision &&
            sender == observed.sender && exactFile(sender.name,observed.sender.name) &&
            exactFile(sender.email,observed.sender.email) && exactFile(id,observed.id) &&
            exactFile(filename,observed.filename) && exactFile(contentType,observed.contentType) &&
            size == observed.size && sha256 == observed.sha256 && selectionBody == observed.selectionBody
    }

    static func sent(_ target: SentDetailTarget, content: SentMessageContent, index: Int,
                     selection: Composition.Selection, source: Composition.Source) -> Self? {
        guard !target.isSearch, content.exportProjection, selection.target.entityKind == "message", selection.target.folder == "sent",
              exactFile(selection.target.id,target.id), exactFile(selection.ownerUserId,target.owner),
              let files = content.attachments, files.indices.contains(index), !files[index].inline, files[index].noContentID
        else { return nil }
        let file = files[index]
        return Self(selection:selection,source:source,observation:content.observation,id:file.id,filename:file.filename,
                    contentType:file.mediaType,size:file.byteCount,sha256:file.sha256)
    }

    func stillMatches(_ current: Composition.Selection, source: Composition.Source) -> Bool {
        source.token == sourceToken && source.page == sourcePage && source.target == target && source.archive == nil &&
            exactFile(source.owner,owner) && current.version == 1 && current.archivedAt == nil && current.target == target &&
            exactFile(current.ownerUserId,owner) && exactFile(current.revision,revision) && current.from == sender &&
            exactFile(current.from.name,sender.name) && exactFile(current.from.email,sender.email)
    }
}

struct OriginalFilePin: Sendable {
    let choice: OriginalFileChoice
    let attachment: Composition.File
    let copyRevision: String

    init(_ choice: OriginalFileChoice, reply: PREPasswordSession.Reply) throws {
        struct Envelope: Decodable {
            struct Payload: Decodable {
                let version: Int
                let ownerUserId, revision, copyRevision: String
                let target: Organization.Target
                let attachment: Composition.File
            }
            let ok: Bool
            let requestId: String
            let data: Payload
        }
        guard reply.status == 200 else { throw invalidTransfer }
        let root = try strictWireObject(reply.body,limit:16*1024)
        guard Set(root.keys) == ["ok","requestId","data"], let data = root["data"] as? FileObject,
              Set(data.keys) == ["version","ownerUserId","target","revision","attachment","copyRevision"],
              let target = data["target"] as? [String:String], target == choice.target.fields,
              let file = data["attachment"] as? FileObject, Set(file.keys) == ["id","filename","contentType","size","sha256"]
        else { throw invalidTransfer }
        let result = try JSONDecoder().decode(Envelope.self,from:reply.body)
        let value = result.data
        let expected = value.attachment
        guard result.ok, ExportSource.token(result.requestId), value.version == 1,
              exactFile(value.ownerUserId,choice.owner), value.target == choice.target,
              exactFile(value.revision,choice.revision), expected.validTransferPin,
              exactFile(expected.id,choice.id), exactFile(expected.filename,choice.filename),
              exactFile(expected.contentType,choice.contentType), expected.size == choice.size,
              choice.sha256 == nil || expected.sha256 == choice.sha256,
              value.copyRevision.wholeMatch(of:#/fc1\.[a-f0-9]{64}/#) != nil
        else { throw invalidTransfer }
        self.choice = choice
        attachment = expected
        copyRevision = value.copyRevision
    }

    var sourceFields: [String:Any] {
        ["target":choice.target.fields,"revision":choice.revision,"attachment":attachment.transferFields,"copyRevision":copyRevision]
    }
    func sameEvidence(_ fresh: OriginalFilePin) -> Bool {
        choice.observation == fresh.choice.observation && choice.sourceToken == fresh.choice.sourceToken &&
            choice.sourcePage == fresh.choice.sourcePage && choice.selectionBody == fresh.choice.selectionBody &&
            attachment.exactlyMatches(fresh.attachment) && exactFile(copyRevision,fresh.copyRevision)
    }
}

/// Review every pin and the destination before submitting once. Reuses the
/// ordinary file operation ledger; this body is exact UTF-8 JSON, not the
/// binary upload frame. No original attachment bytes pass through the client.
struct ForwardFileCopyReview: Sendable {
    let id = UUID()
    let original: OriginalFilePin
    let destination: DraftFileSnapshot
    let body: Data
    let proof: FileProof

    init(_ source: OriginalFilePin, destination: DraftFileSnapshot, scope: String, operation: String) throws {
        let choice = source.choice
        guard exactFile(choice.owner,destination.owner), exactFile(choice.target.addressId,destination.target.addressId),
              exactFile(choice.target.domainId,destination.target.domainId), exactFile(choice.sender.email,destination.sender.email),
              destination.files.count < 10,
              destination.files.reduce(source.attachment.size,{ $0 + $1.size }) <= 12*1024*1024 else { throw invalidTransfer }
        original = source
        self.destination = destination
        var command = destination.fields
        command["source"] = source.sourceFields
        command["operationId"] = operation
        command["confirm"] = true
        body = try transferJSON(command)
        // Persist only a digest of the reviewed source (no filename, body,
        // attachment contents, storage key or recoverable POST payload).
        let sourceHash = CreateProof.sum(try transferJSON(source.sourceFields))
        proof = FileProof(scope:scope,operation:operation,hash:CreateProof.sum(body),draftID:destination.target.id,
                          action:.add,attachmentID:"",previous:destination.updatedAt,body:destination.bodyRevision ?? "",
                          counter:destination.attachmentRevision,copySource:sourceHash)
        guard proof.current else { throw invalidTransfer }
    }

    func matches(_ fresh: OriginalFilePin, destination current: DraftFileSnapshot) -> Bool {
        guard original.sameEvidence(fresh), destination.matches(current), proof.current,
              (0...300).contains(Int(Date().timeIntervalSince1970)-proof.issued),
              let rebuilt = try? Self(fresh,destination:current,scope:proof.scope,operation:proof.operation)
        else { return false }
        return body == rebuilt.body && proof == rebuilt.proof
    }
}

/// One active private export window per scoped Owner. An independent editor
/// in another local window can synchronously revoke it when reserving a file
/// mutation; no polling or persistent copy of lease material is required.
@MainActor final class DraftDownloadRegistry {
    private struct Entry {
        weak var window: DraftDownloadWindow?
        let invalidated: @MainActor () -> Void
    }
    private var owners: [String:Entry] = [:]

    func register(_ owner: String,window: DraftDownloadWindow,invalidated: @escaping @MainActor () -> Void) {
        owners = owners.filter { $0.value.window != nil }
        if owners[owner]?.window !== window { invalidate(owner) }
        owners[owner] = Entry(window:window,invalidated:invalidated)
    }
    func retire(_ owner: String,window: DraftDownloadWindow) {
        if owners[owner]?.window === window { owners.removeValue(forKey:owner) }
    }
    func invalidate(_ owner: String) {
        let previous = owners.removeValue(forKey:owner)
        previous?.window?.close()
        previous?.invalidated()
    }
}

/// Monotonic local scope around an explicit file action. The host supplies a
/// live check of Owner, instance, edit grant, source/draft selection and page
/// generation at every boundary, including when exposing verified bytes.
@MainActor @Observable final class DraftDownloadWindow {
    enum Phase { case initial, loading, verified, staging, picking, unavailable, closed }
    let id = UUID()
    let plan: DraftFileExport
    let origin: SelfHostedOrigin
    let deadline = ContinuousClock.now.advanced(by:.seconds(300))
    var expired: Bool { .now >= deadline }
    private(set) var phase = Phase.initial
    private var content: VerifiedDraftDownload?
    private var lease: ExportLease?

    init(plan: DraftFileExport, origin: SelfHostedOrigin) { self.plan = plan; self.origin = origin }

    private func require(_ current: @MainActor () -> Bool) throws {
        guard phase != .closed, phase != .unavailable, .now < deadline, current(), !Task.isCancelled else {
            throw CancellationError()
        }
    }

    func download(perform: @MainActor (DraftTransferRequest,SelfHostedOrigin) async throws -> PREPasswordSession.Reply,
                  current: @MainActor () -> Bool) async {
        guard phase == .initial else { return }
        do {
            try require(current)
            phase = .loading
            let result = try await perform(.export(plan),origin)
            try require(current)
            content = try plan.verify(result)
            phase = .verified
        } catch { clear(phase == .closed ? .closed : .unavailable) }
    }

    func preview(current: @MainActor () -> Bool) -> VerifiedDraftDownload.Preview? {
        guard phase == .verified else { return nil }
        guard (try? require(current)) != nil, let content else { close(); return nil }
        return content.preview
    }

    // The caller deliberately requests an inert first frame/page after byte
    // verification. Re-check scope across the detached render before publishing.
    func rasterPreview(current: @MainActor () -> Bool) async -> Data? {
        guard phase == .verified, let content else { return nil }
        do {
            try require(current)
            let image = try await DraftFileRasterPreview.render(content)
            try require(current)
            guard phase == .verified else { return nil }
            return image
        } catch { if phase != .closed { clear(.unavailable) }; return nil }
    }

    // A separate user tap triggers staging; never implicitly open unknown file types.
    func stage(current: @MainActor () -> Bool,temporary: URL = FileManager.default.temporaryDirectory) async {
        guard phase == .verified else { return }
        do {
            try require(current)
            guard let content else { throw invalidTransfer }
            phase = .staging
            let created = try await ExportLease.stage(content,temporary:temporary)
            do { try require(current) }
            catch { created.discard(); throw error }
            lease = created
            phase = .picking
        } catch { clear(phase == .closed ? .closed : .unavailable) }
    }

    func fileURL(current: @MainActor () -> Bool) -> URL? {
        guard phase == .picking else { return nil }
        guard (try? require(current)) != nil else { close(); return nil }
        return lease?.url
    }

    func close() { clear(.closed) }
    private func clear(_ value: Phase) { lease?.discard(); lease = nil; content = nil; phase = value }
}
#endif
