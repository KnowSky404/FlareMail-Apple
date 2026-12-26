#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation

/// One in-memory, revision-pinned choice. The session rechecks access on both GETs.
public struct SentFileSelection: Sendable {
    static let maximum = 256 * 1024
    static let metadataLimit = 16 * 1024
    let token = UUID()
    let target: SentDetailTarget
    let file: SentAttachmentSummary
    let revision: String

    private struct Envelope: Decodable {
        struct Metadata: Decodable {
            let ownerUserId, id, attachmentId, entityKind, folder, state: String
            let filename, contentType, disposition, sha256, exportRevision: String
            let version, size: Int
            let inline: Bool
        }
        let ok: Bool
        let data: Metadata
    }

    init(_ target: SentDetailTarget, _ file: SentAttachmentSummary, metadata: Data) throws {
        guard !target.isSearch, file.supportsTextDownload, metadata.count <= Self.metadataLimit,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: metadata), envelope.ok,
              let root = try? JSONSerialization.jsonObject(with: metadata) as? [String: Any], root["error"] == nil,
              let fields = root["data"] as? [String: Any], fields["contentId"] is NSNull,
              Set(fields.keys) == ["ownerUserId","id","attachmentId","entityKind","folder","state","filename",
                                   "contentType","disposition","sha256","exportRevision","version","size","inline","contentId"]
        else { throw PREPasswordSession.Failure.invalidResponse }
        let item = envelope.data
        guard item.version == 2, item.ownerUserId.utf8.elementsEqual(target.owner.utf8),
              item.id == target.id, item.entityKind == "message", item.folder == "sent", item.state == "ready",
              item.attachmentId == file.id, !item.inline, item.disposition == "attachment",
              item.filename.utf8.elementsEqual(file.filename.utf8), item.contentType == file.mediaType,
              item.size == file.byteCount, item.sha256 == file.sha256,
              item.exportRevision.wholeMatch(of: #/v2\.[a-f0-9]{64}/#) != nil
        else { throw PREPasswordSession.Failure.invalidResponse }
        self.target = target
        self.file = file
        revision = item.exportRevision
    }

    private var disposition: String? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()")
        guard let encoded = file.filename.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        // The Web ASCII fallback replaces each non-ASCII UTF-16 code unit.
        let ascii = String(decoding: file.filename.utf16.map { (32...126).contains($0) ? UInt8($0) : 95 }, as: UTF8.self)
        return "attachment; filename=\"\(ascii)\"; filename*=UTF-8''\(encoded)"
    }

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

    func verifiedText(_ bytes: Data, headers: [String: String]) -> String? {
        guard headers["x-attachment-revision"] == revision, let disposition,
              headers["content-disposition"] == disposition, headers["content-range"] == nil,
              headers["content-encoding"] == nil || headers["content-encoding"] == "identity",
              let mime = headers["content-type"], let count = headers["content-length"],
              let digest = headers["content-digest"],
              file.matchesContent(bytes, mediaType: mime, length: count, digest: digest),
              let text = String(data: bytes, encoding: .utf8),
              !text.unicodeScalars.contains(where: {
                  $0.properties.isBidiControl || ($0.properties.generalCategory == .control &&
                      $0 != "\t" && $0 != "\r" && $0 != "\n")
              }) else { return nil }
        return text
    }
}
#endif
