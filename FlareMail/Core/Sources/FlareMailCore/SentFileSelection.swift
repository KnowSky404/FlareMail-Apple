#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation

/// One in-memory, revision-pinned choice. The session rechecks access on both GETs.
public struct SentFileSelection: Sendable {
    static let maximum = 256 * 1024
    static let metadataLimit = 16 * 1024
    let token = UUID()
    let target: SentDetailTarget
    let file: SentAttachmentSummary
    static func boundedBytes<S: AsyncSequence>(_ stream: S, exactLength: Int?) async throws -> Data
        where S.Element == UInt8 {
        let limit = exactLength ?? metadataLimit
        guard (0...maximum).contains(limit) else { throw PREPasswordSession.Failure.invalidResponse }
        try Task.checkCancellation()
        var data = Data(capacity: limit)
        for try await byte in stream {
            try Task.checkCancellation()
            guard data.count < limit else { throw PREPasswordSession.Failure.invalidResponse }
            data.append(byte)
        }
        guard exactLength == nil || data.count == limit else { throw PREPasswordSession.Failure.invalidResponse }
        return data
    }

    let pin: TextFilePin

    init(_ target: SentDetailTarget, _ file: SentAttachmentSummary, metadata: Data) throws {
        guard !target.isSearch, file.supportsTextDownload else { throw PREPasswordSession.Failure.denied }
        self.target = target
        self.file = file
        pin = try TextFilePin(owner: target.owner, id: target.id, scope: .sent, fileID: file.id,
                              filename: file.filename, size: file.byteCount, metadata: metadata)
        guard pin.sha256 == file.sha256 else { throw PREPasswordSession.Failure.invalidResponse }
    }

    func verifiedText(_ bytes: Data, headers: [String: String]) -> String? {
        pin.verifiedText(bytes, headers: headers)
    }
}

struct TextFilePin: Sendable {
    enum Scope {
        case sent, inbox(InboundFileReview)
        var review: InboundFileReview? {
            if case .inbox(let review) = self { return review }
            return nil
        }
        var kind: String { review == nil ? "message" : "inbound" }
        var folder: String { review == nil ? "sent" : "inbox" }
    }
    let revision, sha256, filename: String
    let size: Int

    private struct Envelope: Decodable {
        struct Metadata: Decodable {
            let ownerUserId, id, attachmentId, entityKind, folder, state: String
            let filename, contentType, disposition, sha256, exportRevision: String
            let version, size: Int
            let inboxScope: InboundFileReview.Scope?
            let inboxRevision: String?
            let inline: Bool
        }
        let ok: Bool
        let data: Metadata
    }

    init(owner: String, id: String, scope: Scope, fileID: String, filename: String, size: Int, metadata: Data) throws {
        guard metadata.count <= SentFileSelection.metadataLimit,
              (0...SentFileSelection.maximum).contains(size), SentAttachmentSummary.safeTextName(filename),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: metadata), envelope.ok,
              let root = try? JSONSerialization.jsonObject(with: metadata) as? [String: Any], root["error"] == nil,
              let fields = root["data"] as? [String: Any], fields["contentId"] is NSNull,
              Set(fields.keys) == Set(["ownerUserId","id","attachmentId","entityKind","folder","state","filename",
                                   "contentType","disposition","sha256","exportRevision","version","size","inline","contentId"])
                    .union(scope.review == nil ? [] : ["inboxScope","inboxRevision"])
        else { throw PREPasswordSession.Failure.invalidResponse }
        let item = envelope.data
        if let review = scope.review {
            guard item.version == 3, InboundFileReview.Scope.exact(fields["inboxScope"]),
                  item.inboxScope == review.scope, item.inboxRevision == review.inboxRevision,
                  item.exportRevision.wholeMatch(of: #/v3\.[a-f0-9]{64}/#) != nil
            else { throw PREPasswordSession.Failure.invalidResponse }
        } else {
            guard item.version == 2, item.exportRevision.wholeMatch(of: #/v2\.[a-f0-9]{64}/#) != nil
            else { throw PREPasswordSession.Failure.invalidResponse }
        }
        guard item.ownerUserId.utf8.elementsEqual(owner.utf8),
              item.id == id, item.entityKind == scope.kind, item.folder == scope.folder, item.state == "ready",
              item.attachmentId == fileID, !item.inline, item.disposition == "attachment",
              item.filename.utf8.elementsEqual(filename.utf8), item.contentType == "text/plain",
              item.size == size, item.sha256.wholeMatch(of: #/[a-f0-9]{64}/#) != nil
        else { throw PREPasswordSession.Failure.invalidResponse }
        self.filename = filename
        self.size = size
        sha256 = item.sha256
        revision = item.exportRevision
    }

    private var disposition: String? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()")
        guard let encoded = filename.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        // The Web ASCII fallback replaces each non-ASCII UTF-16 code unit.
        let ascii = String(decoding: filename.utf16.map { (32...126).contains($0) ? UInt8($0) : 95 }, as: UTF8.self)
        return "attachment; filename=\"\(ascii)\"; filename*=UTF-8''\(encoded)"
    }

    func verifiedText(_ bytes: Data, headers: [String: String]) -> String? {
        guard headers["x-attachment-revision"] == revision, let disposition,
              headers["content-disposition"] == disposition, headers["content-range"] == nil,
              headers["content-encoding"] == nil || headers["content-encoding"] == "identity",
              let mime = headers["content-type"], let count = headers["content-length"],
              let digest = headers["content-digest"],
              SentAttachmentSummary.matchesContent(bytes, mediaType: mime, length: count,
                                                   digest: digest, byteCount: size, sha256: sha256),
              let text = String(data: bytes, encoding: .utf8),
              !text.unicodeScalars.contains(where: {
                  $0.properties.isBidiControl || ($0.properties.generalCategory == .control &&
                      $0 != "\t" && $0 != "\r" && $0 != "\n")
              }) else { return nil }
        return text
    }
}
#endif
