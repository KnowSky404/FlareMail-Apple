#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation
import Darwin
import os

/// Owns one temporary source for the Files copy picker. Never touches a destination.
final class ExportLease: Sendable {
    let url: URL
    private let directory: URL
    private let descriptor: OSAllocatedUnfairLock<Int32>
    private let inode: ino_t
    private static let invalid = PREPasswordSession.Failure.invalidResponse

    private static func root(_ temporary: URL) throws -> URL {
        var root = temporary.appending(path:"FlareMail-Export-v4",directoryHint:.isDirectory)
        let result = mkdir(root.path,0o700)
        guard result == 0 || errno == EEXIST else { throw invalid }
        var info = stat()
        guard lstat(root.path,&info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == geteuid(), info.st_mode & 0o777 == 0o700 else { throw invalid }
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        guard try root.resourceValues(forKeys:[.isExcludedFromBackupKey]).isExcludedFromBackup == true
        else { throw invalid }
        return root
    }

    // Only UUID directories in this app's private namespace. An open window
    // holds the directory lock. Never descend into nested directories or links.
    static func cleanInterrupted(in temporary: URL) {
        guard let root = try? root(temporary),
              let names = try? FileManager.default.contentsOfDirectory(atPath:root.path) else { return }
        for name in names where UUID(uuidString:name)?.uuidString == name {
            let dir = root.appending(path:name,directoryHint:.isDirectory)
            let fd = open(dir.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            var info = stat()
            guard flock(fd,LOCK_EX | LOCK_NB) == 0, fstat(fd,&info) == 0,
                  info.st_uid == geteuid(), info.st_mode & 0o777 == 0o700,
                  let entries = try? FileManager.default.contentsOfDirectory(atPath:dir.path), entries.count <= 1
            else { continue }
            if let entry = entries.first {
                var item = stat()
                guard fstatat(fd,entry,&item,AT_SYMLINK_NOFOLLOW) == 0, item.st_mode & S_IFMT == S_IFREG,
                      item.st_uid == geteuid(), item.st_nlink == 1, item.st_mode & 0o777 == 0o600 else { continue }
                _ = unlinkat(fd,entry,0)
            }
            _ = rmdir(dir.path)
        }
    }

    convenience init(_ pin: ExportPin, bytes: Data, temporary: URL = FileManager.default.temporaryDirectory) throws {
        guard pin.source.eligible else { throw Self.invalid }
        try self.init(name:pin.source.filename,size:pin.source.size,digest:pin.sha256,bytes:bytes,temporary:temporary)
    }

    convenience init(_ content: VerifiedDraftDownload, temporary: URL = FileManager.default.temporaryDirectory) throws {
        try self.init(name:content.filename,size:content.size,digest:content.sha256,bytes:content.bytes,temporary:temporary)
    }

    private init(name: String, size: Int, digest: String, bytes: Data, temporary: URL) throws {
        guard DraftAttachments.safeName(name), (0...15*1024*1024).contains(size), bytes.count == size,
              CreateProof.sum(bytes) == digest else { throw Self.invalid }
        try Task.checkCancellation()
        let dir = try Self.root(temporary).appending(path:UUID().uuidString,directoryHint:.isDirectory)
        guard mkdir(dir.path,0o700) == 0 else { throw Self.invalid }
        let fd = open(dir.path,O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0, flock(fd,LOCK_EX | LOCK_NB) == 0 else {
            if fd >= 0 { close(fd) }
            _ = rmdir(dir.path)
            throw Self.invalid
        }
        let file = dir.appending(path:name,directoryHint:.notDirectory)
        let out = openat(fd,name,O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,0o600)
        guard out >= 0 else { close(fd); _ = rmdir(dir.path); throw Self.invalid }
        let writer = FileHandle(fileDescriptor:out,closeOnDealloc:true)
        defer { try? writer.close() }
        do {
            var info = stat()
            guard fstat(out,&info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                  info.st_mode & 0o777 == 0o600 else { throw Self.invalid }
            #if os(iOS)
            let fm = FileManager.default
            try fm.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:file.path)
            let attrs = try fm.attributesOfItem(atPath:file.path)
            let level = attrs[.protectionKey] as? FileProtectionType
            #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && DEBUG && targetEnvironment(simulator)
            guard level == .complete || (attrs[.protectionKey] == nil &&
                (ProcessInfo.processInfo.arguments.contains("--fixture-binary-export") ||
                 ProcessInfo.processInfo.arguments.contains("--fixture-draft-files") ||
                 (ProcessInfo.processInfo.arguments.contains("--fixture-unified-compose") &&
                  ProcessInfo.processInfo.arguments.contains("--fixture-adopted-draft-files")))) else { throw Self.invalid }
            #else
            guard level == .complete else { throw Self.invalid }
            #endif
            #endif
            try writer.write(contentsOf:bytes)
            try writer.synchronize()
            try Task.checkCancellation()
            try writer.seek(toOffset:0)
            let check = try writer.read(upToCount:bytes.count+1) ?? Data()
            var final = stat()
            guard check.count == bytes.count, CreateProof.sum(check) == digest,
                  fstatat(fd,name,&final,AT_SYMLINK_NOFOLLOW) == 0,
                  final.st_ino == info.st_ino, final.st_dev == info.st_dev, final.st_size == bytes.count,
                  final.st_mode & S_IFMT == S_IFREG, final.st_nlink == 1 else { throw Self.invalid }
            url = file
            directory = dir
            descriptor = OSAllocatedUnfairLock(initialState:fd)
            inode = info.st_ino
        } catch {
            _ = unlinkat(fd,name,0)
            _ = rmdir(dir.path)
            close(fd)
            throw error
        }
    }

    static func stage(_ pin: ExportPin, bytes: Data) async throws -> ExportLease {
        let task = Task.detached(priority:.userInitiated) { try ExportLease(pin,bytes:bytes) }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
    }

    static func stage(_ content: VerifiedDraftDownload,temporary: URL = FileManager.default.temporaryDirectory) async throws -> ExportLease {
        let task = Task.detached(priority:.userInitiated) { try ExportLease(content,temporary:temporary) }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
    }

    func discard() {
        descriptor.withLock { handle in
            guard handle >= 0 else { return }
            var file = stat()
            if fstatat(handle,url.lastPathComponent,&file,AT_SYMLINK_NOFOLLOW) == 0,
               file.st_ino == inode, file.st_mode & S_IFMT == S_IFREG {
                _ = unlinkat(handle,url.lastPathComponent,0)
            }
            _ = rmdir(directory.path)
            close(handle)
            handle = -1
        }
    }
    deinit { discard() }
}
#endif
