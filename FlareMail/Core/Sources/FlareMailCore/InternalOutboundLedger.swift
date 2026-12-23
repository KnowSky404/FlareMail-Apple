#if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import CryptoKit
import Darwin
import Foundation

/// No account, credential, subject, body, recipient, or provider receipt is
/// written here. The per-origin key is intentionally conservative: native
/// session responses do not identify a stable Owner, and the server is
/// single-Owner. A leftover marker is never cleared by login or launch.
struct InternalOutboundLedger: Sendable {
    enum LedgerError: Error { case storageUnavailable, pending }
    struct Ticket: Sendable {
        fileprivate let url: URL
        fileprivate let nonce: String
    }
    let directory: URL
    private let afterAcceptedUnlink: @Sendable () throws -> Void

    init(directory: URL, afterAcceptedUnlink: @escaping @Sendable () throws -> Void = {}) {
        self.directory = directory
        self.afterAcceptedUnlink = afterAcceptedUnlink
    }

    static func appOwned() throws -> Self {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return .init(directory: support.appending(path: "FlareMailOutboundWriteAhead-v1", directoryHint: .isDirectory))
    }

    private func createDirectory() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        var url = directory
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try url.setResourceValues(resources)
        #if os(iOS)
        try manager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                  ofItemAtPath: directory.path)
        #endif
    }

    fileprivate func marker(for origin: URL) -> URL {
        let digest = SHA256.hash(data: Data(origin.absoluteString.utf8))
        let name = digest.map { String(format: "%02x", Int($0)) }.joined()
        return directory.appending(path: name, directoryHint: .notDirectory)
    }

    func isPending(origin: URL) throws -> Bool {
        try createDirectory()
        let fd = open(marker(for: origin).path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd >= 0 { close(fd); return true }
        if errno == ENOENT { return false }
        throw LedgerError.storageUnavailable
    }

    func reserve(origin: URL) throws -> Ticket {
        try createDirectory()
        let path = marker(for: origin)
        let text = UUID().uuidString.lowercased()
        let fd = open(path.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if fd < 0 {
            if errno == EEXIST { throw LedgerError.pending }
            throw LedgerError.storageUnavailable
        }
        defer { close(fd) }
        let nonce = Data(text.utf8)
        let n = nonce.withUnsafeBytes { bytes in write(fd, bytes.baseAddress, bytes.count) }
        // If durability cannot be established, do not send. Leave any
        // existing marker in place rather than accidentally allowing replay.
        guard n == nonce.count, fsync(fd) == 0 else { throw LedgerError.storageUnavailable }
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                              ofItemAtPath: path.path)
        #endif
        guard fsync(fd) == 0 else { throw LedgerError.storageUnavailable }
        try syncDirectory()
        return .init(url: path, nonce: text)
    }

    func confirmAccepted(_ ticket: Ticket) throws {
        let fd = open(ticket.url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw LedgerError.storageUnavailable }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw LedgerError.storageUnavailable }
        defer { _ = flock(fd, LOCK_UN) }
        var info = stat()
        var current = stat()
        guard fstat(fd, &info) == 0, lstat(ticket.url.path, &current) == 0,
              info.st_ino == current.st_ino, info.st_dev == current.st_dev
        else { throw LedgerError.storageUnavailable }
        var buffer = [UInt8](repeating: 0, count: 64)
        let count = buffer.withUnsafeMutableBytes { bytes in read(fd, bytes.baseAddress, bytes.count) }
        guard count == ticket.nonce.utf8.count,
              String(decoding: buffer.prefix(count), as: UTF8.self) == ticket.nonce,
              unlink(ticket.url.path) == 0 else { throw LedgerError.storageUnavailable }
        try afterAcceptedUnlink()
        try syncDirectory()
    }

    private func syncDirectory() throws {
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw LedgerError.storageUnavailable }
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw LedgerError.storageUnavailable }
    }
}

#if FLAREMAIL_OUTBOUND_STORAGE_UI_TEST && DEBUG && targetEnvironment(simulator)
public enum OutboundStorageProbe {
    public static func run(identifier: String, verify: Bool) -> String {
        guard let nonce = UUID(uuidString: identifier) else { return "Invalid probe argument" }
        do {
            let ledger = try InternalOutboundLedger.appOwned()
            let origin = try SelfHostedOrigin("https://probe-\(nonce.uuidString.lowercased()).invalid").url
            if !verify {
                do { _ = try ledger.reserve(origin: origin) }
                catch { return "Could not reserve marker: \(error)" }
            }
            guard try ledger.isPending(origin: origin) else { return "Missing pending marker" }
            let manager = FileManager.default
            let marker = ledger.marker(for: origin)
            let markerAttrs = try manager.attributesOfItem(atPath: marker.path)
            let directoryAttrs = try manager.attributesOfItem(atPath: ledger.directory.path)
            let protection = FileProtectionType.completeUntilFirstUserAuthentication
            let markerProtection = markerAttrs[.protectionKey] as? FileProtectionType
            let directoryProtection = directoryAttrs[.protectionKey] as? FileProtectionType
            // Simulator may not report Data Protection metadata. A successful
            // setAttributes call is not evidence of hardware-backed encryption.
            guard markerProtection == nil || markerProtection == protection,
                  directoryProtection == nil || directoryProtection == protection
            else { return "Unexpected file protection" }
            guard try ledger.directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
            else { return "Backup exclusion unavailable" }
            do { _ = try ledger.reserve(origin: origin); return "Duplicate marker permitted" }
            catch InternalOutboundLedger.LedgerError.pending { return "Storage probe passed" }
            catch { return "Marker recheck failed" }
        } catch { return "Storage probe failed: \(error)" }
    }
}
#endif
#endif
