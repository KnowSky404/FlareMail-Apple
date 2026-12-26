#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import CryptoKit
import Darwin

private let invalidRestore = PREPasswordSession.Failure.invalidResponse

private func sha(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func timestamp(_ value: String) -> Date? {
    guard [20, 24].contains(value.utf8.count), value.hasSuffix("Z") else { return nil }
    return MailSummaryTimestamp.parse(value)
}

private func validTarget(_ kind: String, _ id: String, _ folder: String, _ archive: String?) -> Bool {
    guard id.wholeMatch(of: #/[A-Za-z0-9:_-]{1,256}/#) != nil,
          archive == nil || (folder == "inbox" && archive.flatMap(timestamp) != nil) else { return false }
    if kind == "inbound" {
        return folder == "inbox" && id.hasPrefix("email:") && id.count > 6 &&
            !id.dropFirst(6).lowercased().hasPrefix("email:")
    }
    guard !id.lowercased().hasPrefix("email:") else { return false }
    return (kind == "draft" && folder == "drafts") || (kind == "message" && ["inbox", "sent"].contains(folder))
}

// Require explicit nullable fields. Never let unknown or duplicate JSON members
// silently replace the scope of a confirmation or historical receipt.
private func decodeRestore<T: Decodable>(_ bytes: Data, keys: Set<String>, member: String,
                                         fields: Set<String>) throws -> T {
    do {
        guard bytes.count <= 512 * 1024, String(data: bytes, encoding: .utf8) != nil,
              let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              Set(root.keys).isSubset(of: ["ok", "data", "requestId"]),
              let data = root["data"] as? [String: Any], Set(data.keys) == keys else { throw invalidRestore }
        let objects: [[String: Any]]
        if member == "items", let rows = data[member] as? [[String: Any]], rows.count <= 20 { objects = rows }
        else if member != "items", let row = data[member] as? [String: Any] { objects = [row] }
        else { throw invalidRestore }
        var quoted = false, escape = false, members = 0
        for byte in bytes {
            if escape { escape = false }
            else if byte == 92 && quoted { escape = true }
            else if byte == 34 { quoted.toggle() }
            else if !quoted && byte == 58 { members += 1 }
        }
        guard objects.allSatisfy({ Set($0.keys) == fields }),
              members == root.count + keys.count + fields.count * objects.count else { throw invalidRestore }
    }
    let response = try JSONDecoder().decode(RestoreEnvelope<T>.self, from: bytes)
    guard response.ok else { throw invalidRestore }
    return response.data
}

private struct RestoreEnvelope<T: Decodable>: Decodable { let ok: Bool; let data: T; let requestId: String? }

public struct TrashRestoreItem: Decodable, Sendable, Equatable {
    public let id, entityKind, email, subject, deletedAt, originalFolder: String
    let ownerUserId, addressId, domainId, folder, revision: String
    let archivedAt: String?
    public var key: String { entityKind + ":" + id }
    public var deletion: Date? { timestamp(deletedAt) }
    private static let fields: Set<String> = ["id", "entityKind", "ownerUserId", "addressId", "domainId",
        "email", "subject", "deletedAt", "folder", "archivedAt", "originalFolder", "revision"]

    struct Page: Decodable { let version: Int; let items: [TrashRestoreItem]; let nextCursor: String? }
    private struct Detail: Decodable { let version: Int; let item: TrashRestoreItem }

    func matches(_ options: [IdentityCounts.Option]) -> Bool {
        options.contains {
            $0.kind == .address && $0.owner == ownerUserId && $0.key == addressId &&
                $0.domainID == domainId && $0.name == email
        }
    }

    static func page(_ data: Data, _ options: [IdentityCounts.Option]) throws -> Page {
        let page: Page = try decodeRestore(data, keys: ["version", "items", "nextCursor"], member: "items", fields: fields)
        guard page.version == 1, page.nextCursor.map({
            !$0.isEmpty && !page.items.isEmpty && $0.wholeMatch(of: #/[A-Za-z0-9_-]{1,4096}/#) != nil
        }) ?? true else { throw invalidRestore }
        for row in page.items {
            guard validTarget(row.entityKind, row.id, row.folder, row.archivedAt),
                  row.originalFolder == (row.archivedAt == nil ? row.folder : "archive"),
                  row.deletion != nil, row.matches(options),
                  row.subject.unicodeScalars.count <= 1024,
                  !row.subject.unicodeScalars.contains(where: {
                      $0.properties.isBidiControl || $0.properties.generalCategory == .control
                  }),
                  row.revision.wholeMatch(of: #/[a-f0-9]{64}/#) != nil else { throw invalidRestore }
        }
        return page
    }

    func checkDetail(_ data: Data) throws {
        let detail: Detail = try decodeRestore(data, keys: ["version", "item"], member: "item", fields: Self.fields)
        guard detail.version == 1, detail.item == self, detail.item.subject.utf8.elementsEqual(subject.utf8)
        else { throw invalidRestore }
    }
}

struct RestoreProof: Codable, Sendable, Equatable {
    let kind, id, operation, digest, folder: String
    let archivedAt: String?
    private var issued: Int { Int(operation.prefix(10)) ?? 0 }
    var expires: Int { issued + 86400 }
    var valid: Bool {
        validTarget(kind, id, folder, archivedAt) && digest.wholeMatch(of: #/[a-f0-9]{64}/#) != nil &&
        operation.wholeMatch(of: #/[0-9]{10}\.[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}/#) != nil
    }

    init(_ row: TrashRestoreItem, operation: String) throws {
        self.operation = operation
        kind = row.entityKind
        id = row.id
        folder = row.folder
        archivedAt = row.archivedAt
        digest = sha(try JSONSerialization.data(withJSONObject:
            ["trash-restore-v1", operation, row.ownerUserId, kind, id, row.revision], options: [.withoutEscapingSlashes]))
        guard valid else { throw invalidRestore }
    }

    private struct Result: Decodable {
        struct Receipt: Decodable {
            let version, expiresAt: Int
            let outcome, operationId, ownerUserId, entityKind, id, requestSha256, folder, restoredAt: String
            let archivedAt: String?
        }
        let operation: Receipt
    }

    func confirms(_ data: Data, owner: String, now: Int = Int(Date().timeIntervalSince1970)) -> Bool {
        guard valid, now >= issued - 60, now < expires,
              let result: Result = try? decodeRestore(data, keys: ["operation"], member: "operation", fields: [
                "version", "outcome", "operationId", "ownerUserId", "entityKind", "id", "requestSha256",
                "folder", "archivedAt", "restoredAt", "expiresAt"]) else { return false }
        let r = result.operation
        guard let time = timestamp(r.restoredAt)?.timeIntervalSince1970,
              time >= Double(issued - 60), time < Double(expires), time <= Double(now + 60) else { return false }
        return r.version == 1 && r.outcome == "committed" && r.operationId == operation &&
            r.ownerUserId == owner && r.entityKind == kind && r.id == id && r.requestSha256 == digest &&
            r.folder == folder && r.archivedAt == archivedAt && r.expiresAt == expires
    }
}

/// One outstanding operation per service and Owner. No authorization to
/// resubmit can be reconstructed from this record, even after relaunch.
@MainActor struct RestoreLedger {
    private let file: URL
    init(origin: URL, owner: String, root: URL?) throws {
        let manager = FileManager.default
        let base = try root ?? manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                           appropriateFor: nil, create: true)
        var directory = base.appending(path: "TrashReceipt-v1", directoryHint: .isDirectory)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
        guard try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
        else { throw invalidRestore }
        file = directory.appending(path: sha(Data((origin.absoluteString + "\n" + owner).utf8)))
    }

    func load() throws -> RestoreProof? {
        do {
            let data = try Data(contentsOf: file)
            let proof = try JSONDecoder().decode(RestoreProof.self, from: data)
            guard proof.valid else { throw invalidRestore }
            return proof
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func reserve(_ proof: RestoreProof) throws {
        var flags: Data.WritingOptions = [.withoutOverwriting]
        #if os(iOS)
        flags.insert(.completeFileProtection)
        #endif
        try JSONEncoder().encode(proof).write(to: file, options: flags)
        do {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            #if os(iOS)
            let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
            let level = attrs[.protectionKey] as? FileProtectionType
            #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && DEBUG && targetEnvironment(simulator)
            // Like the outbound storage probe, a synthetic-only simulator
            // may lack hardware Data Protection metadata. Never accept a
            // different reported level or apply this exception to app builds.
            guard level == .complete || (attrs[.protectionKey] == nil &&
                ProcessInfo.processInfo.arguments.contains("--fixture-trash-restore")) else { throw invalidRestore }
            #else
            guard level == .complete else { throw invalidRestore }
            #endif
            #endif
            try handle.synchronize()
            try syncDirectory()
            guard try load() == proof else { throw invalidRestore }
        } catch {
            // Reservation succeeded but the pre-send durability check failed.
            // No submission has been attempted. Remove only our exact record.
            try? finish(proof)
            throw error
        }
    }

    func finish(_ proof: RestoreProof) throws {
        guard try load() == proof else { throw invalidRestore }
        try FileManager.default.removeItem(at: file)
        try syncDirectory()
    }

    private func syncDirectory() throws {
        let fd = open(file.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw invalidRestore }
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw invalidRestore }
    }
}
#endif
