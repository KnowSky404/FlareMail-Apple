#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Ephemeral per-editor state. Neither source content nor a recoverable
/// mutation payload is written to disk. The ordinary FileProof ledger
/// survives only the uncertain write boundary.
public struct ForwardCopyFlow: Sendable {
    public enum Phase: Sendable { case idle, loading, choices, review, submitting, unknown, unavailable }
    public struct Row: Identifiable, Sendable {
        public let id = UUID()
        public let filename, contentType: String
        public let size: Int
        let choice: OriginalFileChoice

        init(_ choice: OriginalFileChoice) {
            filename = choice.filename
            contentType = choice.contentType
            size = choice.size
            self.choice = choice
        }
    }

    let stamp = UUID()
    var epoch: UUID?
    public internal(set) var phase: Phase = .idle
    public internal(set) var rows: [Row] = []
    var review: ForwardFileCopyReview?
    public internal(set) var didCopy = false
    var chosen: Row?

    public var selected: Row? { chosen }
    public var reviewID: UUID? { review?.id }
    public var blocksEditing: Bool {
        switch phase {
        case .idle, .unavailable: false
        case .loading, .choices, .review, .submitting, .unknown: true
        }
    }
}

extension Composition.Selection {
    /// A copied attachment changes only file pins, their counter, and the
    /// draft revision/timestamp. All existing message content, address
    /// choices and recipient presence/values must remain byte-exact.
    func matchesCopiedFile(_ current: Self, receipt: FileProof.Receipt,
                           reviewed: ForwardFileCopyReview) -> Bool {
        func exact(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
        func strings(_ a: String?, _ b: String?) -> Bool {
            a.map { Array($0.utf8) } == b.map { Array($0.utf8) }
        }
        func people(_ a: [Composition.Person]?, _ b: [Composition.Person]?) -> Bool {
            if a == nil || b == nil { return a == nil && b == nil }
            guard let a, let b, a.count == b.count else { return false }
            return zip(a,b).allSatisfy { exact($0.0.name,$0.1.name) && exact($0.0.email,$0.1.email) }
        }
        func identity(_ a: Composition.Identity, _ b: Composition.Identity) -> Bool {
            a == b && exact(a.name,b.name) && exact(a.email,b.email)
        }
        let added = reviewed.original.attachment
        guard (try? DraftFileSnapshot(self).matches(reviewed.destination)) == true,
              isDraft, current.isDraft, current.version == version,
              target == current.target, exact(ownerUserId,current.ownerUserId),
              archivedAt == nil, current.archivedAt == nil,
              current.revision != revision, current.updatedAt == receipt.updatedAt,
              strings(current.bodyRevision,bodyRevision), strings(current.bodyRevision,receipt.bodyRevision),
              current.attachmentRevision == receipt.attachmentRevision,
              exact(subject,current.subject), strings(body,current.body),
              identity(from,current.from), hasBcc == current.hasBcc, strings(parent,current.parent),
              people(to,current.to), people(cc,current.cc), people(replyTo,current.replyTo),
              let options, let other = current.options, options.count == other.count,
              zip(options,other).allSatisfy({ identity($0.0,$0.1) }),
              DraftAttachments.supported(current), current.attachments.count == attachments.count + 1,
              !attachments.contains(where:{ $0.id == receipt.attachmentId }),
              let copied = current.attachments.first(where:{ exact($0.id,receipt.attachmentId) }),
              exact(copied.filename,added.filename), exact(copied.contentType,added.contentType),
              copied.size == added.size, exact(copied.sha256,added.sha256)
        else { return false }
        let remaining = current.attachments.filter { !exact($0.id,receipt.attachmentId) }
        return zip(attachments,remaining).allSatisfy { $0.0.exactlyMatches($0.1) }
    }
}
#endif
