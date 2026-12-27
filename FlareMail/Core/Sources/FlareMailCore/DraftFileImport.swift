#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import CryptoKit
import Darwin
import UniformTypeIdentifiers

enum DraftFileImport {
    private static let limit = 8*1024*1024
    private static let invalid = PREPasswordSession.Failure.invalidResponse

    static func selected(_ url: URL) async throws -> DraftAttachments.Change {
        let work = Task.detached(priority:.userInitiated) {
            guard url.isFileURL, url.startAccessingSecurityScopedResource() else { throw invalid }
            defer { url.stopAccessingSecurityScopedResource() }
            let name = url.lastPathComponent
            guard DraftAttachments.safeName(name), !url.hasDirectoryPath,
                  try url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false
            else { throw invalid }
            var result: Result<Data,Error>?
            var error: NSError?
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt:url,options:.withoutChanges,error:&error) { coordinated in
                result = Result {
                    guard coordinated.lastPathComponent.utf8.elementsEqual(name.utf8) else { throw invalid }
                    return try snapshot(coordinated)
                }
            }
            guard error == nil, let result else { throw invalid }
            try Task.checkCancellation()
            let type = UTType(filenameExtension:url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            return DraftAttachments.Change.add(name,type,try result.get())
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: { work.cancel() }
    }

    // The scoped provider remains read-only. Unlink the private, empty scratch
    // file before copying so a cancellation or process exit cannot strand bytes.
    static func snapshot(_ url: URL, temporary: URL = FileManager.default.temporaryDirectory,
                         afterRead: () throws -> Void = {}) throws -> Data {
        try Task.checkCancellation()
        guard url.isFileURL else { throw invalid }
        let fd = open(url.path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw invalid }
        let source = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? source.close() }
        var before = stat()
        guard fstat(fd,&before) == 0, before.st_mode & S_IFMT == S_IFREG,
              before.st_size >= 0, before.st_size <= limit else { throw invalid }
        let manager = FileManager.default
        var root = temporary.appending(path:UUID().uuidString,directoryHint:.isDirectory)
        try manager.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { _ = rmdir(root.path) }
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        guard try root.resourceValues(forKeys:[.isExcludedFromBackupKey]).isExcludedFromBackup == true else { throw invalid }
        let file = root.appending(path:"snapshot")
        let out = open(file.path,O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,0o600)
        guard out >= 0 else { throw invalid }
        let snapshot = FileHandle(fileDescriptor:out,closeOnDealloc:true)
        defer { try? snapshot.close() }
        do {
            #if os(iOS)
            try manager.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:file.path)
            let attrs = try manager.attributesOfItem(atPath:file.path)
            let protection = attrs[.protectionKey] as? FileProtectionType
            #if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && DEBUG && targetEnvironment(simulator)
            guard protection == .complete || (attrs[.protectionKey] == nil &&
                ProcessInfo.processInfo.arguments.contains("--fixture-composition")) else { throw invalid }
            #else
            guard protection == .complete else { throw invalid }
            #endif
            #endif
            guard unlink(file.path) == 0 else { throw invalid }
        } catch {
            _ = unlink(file.path)
            throw error
        }
        var hash = SHA256()
        var total = 0
        while true {
            try Task.checkCancellation()
            guard let part = try source.read(upToCount:min(limit-total+1,64*1024)), !part.isEmpty else { break }
            total += part.count
            guard total <= before.st_size, total <= limit else { throw invalid }
            hash.update(data:part)
            try snapshot.write(contentsOf:part)
        }
        try afterRead()
        var after = stat(), final = stat()
        guard total == before.st_size, fstat(fd,&after) == 0, lstat(url.path,&final) == 0,
              [after,final].allSatisfy({ info in
                  info.st_ino == before.st_ino && info.st_dev == before.st_dev && info.st_size == before.st_size &&
                  info.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec && info.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec &&
                  info.st_ctimespec.tv_sec == before.st_ctimespec.tv_sec && info.st_ctimespec.tv_nsec == before.st_ctimespec.tv_nsec
              }) else { throw invalid }
        try Task.checkCancellation()
        try snapshot.seek(toOffset:0)
        let bytes = try snapshot.read(upToCount:limit+1) ?? Data()
        guard bytes.count == total, SHA256.hash(data:bytes) == hash.finalize() else { throw invalid }
        return bytes
    }
}
#endif
