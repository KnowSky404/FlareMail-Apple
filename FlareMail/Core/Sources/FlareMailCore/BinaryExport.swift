#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation
import CryptoKit
import Observation

private let invalidExport = PREPasswordSession.Failure.invalidResponse

/// A projection of one accepted detail. No credentials, body, URL or download authority.
public struct ExportSource: Sendable {
    let observation: UUID
    let inbound: Bool
    let owner, id, address, email, sentAt, fileID: String
    public let filename, mime: String
    public let size: Int
    let digest: String?
    var kind: String { inbound ? "inbound" : "message" }
    var folder: String { inbound ? "inbox" : "sent" }
    var maximum: Int { (inbound ? 15 : 8)*1024*1024 }

    static func token(_ value: String, limit: Int = 128) -> Bool {
        !value.isEmpty && value != "." && value != ".." && value.utf8.count <= limit &&
        value.utf8.allSatisfy { $0 < 128 } && value.wholeMatch(of:#/[A-Za-z0-9:._-]+/#) != nil
    }

    static func checksum(_ value: String) -> Bool {
        value.utf8.count == 64 && value.wholeMatch(of:#/[0-9a-f]{64}/#) != nil
    }

    static func disposition(_ filename: String, _ mime: String) -> String? {
        let parts = filename.split(separator:".",omittingEmptySubsequences:false)
        guard DraftAttachments.safeName(filename), parts.count == 2, !parts[0].hasSuffix(" "),
              parts[0].wholeMatch(of:#/[\p{L}\p{N}][\p{L}\p{N}\p{M} _()-]*/#.matchingSemantics(.unicodeScalar)) != nil,
              parts[0].lowercased().wholeMatch(of:#/con|prn|aux|nul|com[0-9]|lpt[0-9]/#) == nil,
              parts[1].utf8.allSatisfy({ $0 < 128 }),
              ["pdf":"application/pdf","jpg":"image/jpeg","jpeg":"image/jpeg","gif":"image/gif",
               "png":"image/png","webp":"image/webp"][parts[1].lowercased()] == mime else { return nil }
        let safe = CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()")
        guard let encoded = filename.addingPercentEncoding(withAllowedCharacters:safe) else { return nil }
        let ascii = String(decoding:filename.utf16.map { $0 < 127 ? UInt8($0) : 95 },as:UTF8.self)
        let value = "attachment; filename=\"\(ascii)\"; filename*=UTF-8''\(encoded)"
        return value.utf8.count <= 512 ? value : nil
    }

    var eligible: Bool {
        guard Self.token(owner), Self.token(address), Self.token(id,limit:256), Self.token(fileID,limit:256),
              !id.dropFirst(inbound ? 6 : 0).lowercased().hasPrefix("email:"),
              (!inbound || (id.hasPrefix("email:") && id.utf8.count > 6)),
              !email.isEmpty, email.utf8.allSatisfy({ $0 < 128 }), MailSummaryTimestamp.parse(sentAt) != nil,
              (0...maximum).contains(size), Self.disposition(filename,mime) != nil,
              digest.map(Self.checksum) ?? inbound else { return false }
        return true
    }

    static func inbox(_ scope: InboundFileScope, _ detail: ReadOnlyClient.InboundDetail) -> [Int:Self] {
        guard let set = detail.fileSet, set.date.utf8.elementsEqual(scope.date.utf8),
              detail.recipientAddressId == scope.address, detail.envelopeRecipient.utf8.elementsEqual(scope.recipient.utf8),
              set.attachments.count == detail.attachments.count, !detail.hasOmittedAttachments,
              Set(set.attachments.map(\.id)).count == set.attachments.count else { return [:] }
        var choices: [Int:Self] = [:]
        for (index,file) in set.attachments.enumerated() {
            let shown = detail.attachments[index]
            guard file.downloadUrl == "/api/workspace/messages/email%3A\(scope.id.dropFirst(6))/attachments/\(file.id)"
            else { return [:] }
            guard !file.inline, file.contentId == nil, shown.inline == false, shown.byteCount == file.size,
                  shown.mediaType == file.contentType, shown.filename.utf8.elementsEqual(file.filename.utf8) else { continue }
            let source = Self(observation:UUID(),inbound:true,owner:scope.owner,id:scope.id,address:scope.address,
                email:scope.recipient,sentAt:scope.date,fileID:file.id,filename:file.filename,mime:file.contentType,
                size:file.size,digest:nil)
            if source.eligible { choices[index] = source }
        }
        return choices
    }

    func domain(_ bytes: Data) throws -> String {
        var validator = Organization()
        try validator.checkDirectory(bytes)
        let directory = try VerifiedCollection.Directory(bytes)
        let matches = directory.options.filter { $0.kind == .address && $0.name.utf8.elementsEqual(email.utf8) }
        guard directory.owner.utf8.elementsEqual(owner.utf8), matches.count == 1,
              let entry = matches.first, entry.key.utf8.elementsEqual(address.utf8), Self.token(entry.domainID),
              directory.permits(entry,receiving:inbound) else { throw invalidExport }
        return entry.domainID
    }
}

struct ExportPin: Sendable {
    let source: ExportSource
    let domain, scopeRevision, revision, sha256: String
    static let metadataLimit = 16*1024

    init(_ file: ExportSource, domain: String, metadata: Data) throws {
        let root = try checkedWireObject(metadata,limit:Self.metadataLimit)
        guard file.eligible, ExportSource.token(domain), Set(root.keys) == ["ok","requestId","data"],
              let ok = root["ok"] as? NSNumber, CFGetTypeID(ok) == CFBooleanGetTypeID(), ok.boolValue,
              ExportSource.token(root["requestId"] as? String ?? ""), let data = root["data"] as? [String:Any],
              data.count == 21, let inline = data["inline"] as? NSNumber,
              CFGetTypeID(inline) == CFBooleanGetTypeID(), !inline.boolValue, data["contentId"] is NSNull,
              let version = data["version"] as? NSNumber, version.stringValue == "4",
              let count = data["size"] as? NSNumber, CFGetTypeID(count) != CFBooleanGetTypeID(),
              count.stringValue == String(file.size),
              let pin = data["exportRevision"] as? String, pin.hasPrefix("v4."),
              ExportSource.checksum(String(pin.dropFirst(3))),
              let scope = data["scopeRevision"] as? String, ExportSource.checksum(scope),
              let sum = data["sha256"] as? String, ExportSource.checksum(sum),
              file.digest == nil || file.digest == sum, file.size != 0 || sum == CreateProof.sum(Data())
        else { throw invalidExport }
        let required = ["ownerUserId":file.owner,"id":file.id,"entityKind":file.kind,"folder":file.folder,
                        "addressId":file.address,"domainId":domain,"status":"active","addressEmail":file.email,
                        "sentAt":file.sentAt,"attachmentId":file.fileID,"filename":file.filename,
                        "contentType":file.mime,"disposition":"attachment","state":"ready"]
        guard required.allSatisfy({ key,value in (data[key] as? String)?.utf8.elementsEqual(value.utf8) == true })
        else { throw invalidExport }
        source = file
        self.domain = domain
        scopeRevision = scope
        revision = pin
        sha256 = sum
    }

    func verify(_ bytes: Data, _ headers: [String:String]) throws {
        guard bytes.count == source.size, bytes.count <= source.maximum,
              headers["x-attachment-revision"] == revision, headers["content-type"] == "application/octet-stream",
              headers["content-length"] == String(source.size), headers["content-range"] == nil,
              headers["content-encoding"] == nil || headers["content-encoding"] == "identity",
              headers["content-disposition"] == ExportSource.disposition(source.filename,source.mime),
              headers["cache-control"] == "private, no-store", headers["x-content-type-options"] == "nosniff",
              headers["content-security-policy"] == "default-src 'none'; sandbox",
              CreateProof.sum(bytes) == sha256,
              headers["content-digest"] == "sha-256=:\(Data(SHA256.hash(data:bytes)).base64EncodedString()):"
        else { throw invalidExport }
        if bytes.isEmpty { return }
        let valid: Bool
        switch source.mime {
        case "application/pdf": valid = bytes.starts(with:"%PDF-".utf8)
        case "image/jpeg": valid = bytes.starts(with:[255,216,255])
        case "image/png": valid = bytes.starts(with:[137,80,78,71,13,10,26,10])
        case "image/gif": valid = bytes.starts(with:"GIF87a".utf8) || bytes.starts(with:"GIF89a".utf8)
        case "image/webp": valid = bytes.starts(with:"RIFF".utf8) && bytes.dropFirst(8).starts(with:"WEBP".utf8)
        default: valid = false
        }
        guard valid else { throw invalidExport }
    }

    static func read<S: AsyncSequence>(_ stream: S, limit: Int, exact: Bool) async throws -> Data where S.Element == UInt8 {
        guard (0...15*1024*1024).contains(limit) else { throw invalidExport }
        try Task.checkCancellation()
        var data = Data(capacity:limit)
        for try await byte in stream {
            guard data.count < limit else { throw invalidExport }
            if data.count % 16384 == 0 { try Task.checkCancellation() }
            data.append(byte)
        }
        try Task.checkCancellation()
        guard !exact || data.count == limit else { throw invalidExport }
        return data
    }
}

@MainActor @Observable public final class ExportWindow: Identifiable {
    public enum Phase { case initial, checking, review, downloading, verified, staging, picking, unavailable, closed }
    public let id = UUID()
    public let source: ExportSource
    public let deadline = ContinuousClock.now.advanced(by:.seconds(300))
    public internal(set) var phase = Phase.initial
    public var sha256: String? { pin?.sha256 }
    public var pickerSource: URL? { phase == .picking ? lease?.url : nil }
    let page, scope, connection: UUID
    var pin: ExportPin?
    var bytes: Data?
    var lease: ExportLease?

    init(source: ExportSource,page: UUID,scope: UUID,connection: UUID) {
        self.source = source
        self.page = page
        self.scope = scope
        self.connection = connection
    }

    func clear(_ value: Phase) {
        lease?.discard()
        lease = nil
        pin = nil
        bytes = nil
        phase = value
    }
}
#endif
