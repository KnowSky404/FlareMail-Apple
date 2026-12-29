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
    /// Preserve the exact original-copy check through the generic
    /// metadata-only adopted attachment readback verifier.
    func matchesCopiedFile(_ current: Self, receipt: FileProof.Receipt,
                           reviewed: ForwardFileCopyReview) -> Bool {
        guard let expectation = try? DraftAttachmentReadback(copy:reviewed,draft:self) else { return false }
        return expectation.accepts(previous:self,current:current,receipt:receipt)
    }
}
#endif
