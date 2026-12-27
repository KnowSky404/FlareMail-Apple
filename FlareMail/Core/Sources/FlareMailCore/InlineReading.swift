#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

struct InlineSource: Sendable, Equatable {
    let owner, id, folder, address, recipient, sentAt: String
    let archivedAt: String?

    func resolve(_ data: Data) throws -> InlineTarget {
        var validator = Organization()
        try validator.checkDirectory(data)
        let directory = try VerifiedCollection.Directory(data)
        let matches = directory.options.filter { $0.kind == .address && $0.name.utf8.elementsEqual(recipient.utf8) }
        guard ExportSource.token(owner), ExportSource.token(address), recipient.utf8.count <= 254,
              recipient.utf8.allSatisfy({ (33...126).contains($0) }),
              directory.owner.utf8.elementsEqual(owner.utf8), matches.count == 1,
              let identity = matches.first, identity.key.utf8.elementsEqual(address.utf8),
              ExportSource.token(identity.domainID), directory.permits(identity, receiving: true)
        else { throw PREPasswordSession.Failure.denied }
        return InlineTarget(owner: owner, id: id, folder: folder, address: address, domain: identity.domainID,
                            recipient: recipient, sentAt: sentAt, archivedAt: archivedAt)
    }
}

/// The view owns this short-lived projection. No web URL or capability is exposed to it.
public struct InlineReading: Sendable, Identifiable {
    public let id = UUID()
    public let text: AttributedString
    public var formats: [String] { manifest.slots.map { $0.contentType == "image/png" ? "PNG" : "JPEG" } }
    let manifest: InlineManifest
    let source: InlineSource
    let page, connection, scope: UUID
    let deadline: ContinuousClock.Instant

    public var current: Bool {
        .now < deadline && Date().timeIntervalSince1970 < Double(manifest.expiresAt)
    }

    static func responseLimit(_ headers: [String: String], image: Bool) throws -> Int {
        let invalid = PREPasswordSession.Failure.invalidResponse
        guard headers["cache-control"] == "private, no-store",
              headers["content-security-policy"] == "default-src 'none'; sandbox",
              headers["cross-origin-resource-policy"] == "same-origin",
              headers["referrer-policy"] == "no-referrer", headers["x-content-type-options"] == "nosniff",
              headers["content-encoding"] == nil || headers["content-encoding"] == "identity",
              headers["content-range"] == nil, let type = headers["content-type"],
              image ? ["image/png", "image/jpeg"].contains(type) :
                ["application/json", "application/json; charset=utf-8"].contains(type.lowercased())
        else { throw invalid }
        let limit = image ? 2 * 1024 * 1024 : 512 * 1024
        guard let length = headers["content-length"] else {
            guard !image else { throw invalid }
            return limit
        }
        guard let n = Int(length), String(n) == length, (1...limit).contains(n) else { throw invalid }
        return n
    }
}

extension PREPasswordSession {
    func inlineReading(_ source: InlineSource, target: InlineTarget, page: UUID,
                       connection: UUID, scope: UUID) async throws -> InlineReading {
        let start = ContinuousClock.now
        let response = try await inlineGET(target, slot: nil)
        let now = Int(Date().timeIntervalSince1970)
        let manifest = try InlineManifest(response.body, target: target, now: now)
        let text = try InboundFormatting.projectInline(manifest)
        return InlineReading(text: text, manifest: manifest, source: source, page: page,
                             connection: connection, scope: scope,
                             deadline: start.advanced(by: .seconds(manifest.expiresAt - now)))
    }

    func inlineRaster(_ reading: InlineReading, index: Int) async throws -> InlineRaster {
        let manifest = reading.manifest
        guard manifest.slots.indices.contains(index), reading.current else { throw Failure.denied }
        let slot = manifest.slots[index]
        let reply = try await inlineGET(manifest.target, slot: slot)
        guard reading.current else { throw Failure.denied }
        let size = try manifest.verify(reply.body, headers: reply.fileHeaders, index: index)
        return try InlineRaster.decode(reply.body, type: slot.contentType, width: size.width, height: size.height)
    }
}
#endif
