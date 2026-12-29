#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && !FLAREMAIL_DRAFT_SIMULATION
import Foundation

/// Metadata-only presentation. No ready draft, editable text, binary
/// attachment or raw mutation request can be obtained from this state.
@MainActor public struct FailedDraftRecoveryPresentation {
    public enum Phase: Equatable { case idle, checking, choose, uploading, review, submitting, unknown, finished, cancelled, blocked }
    public struct Item: Identifiable {
        public let id, filename: String
        public let size: Int
        init(_ file: FailedDraftFileRecovery.File) {
            id = file.id; filename = file.filename; size = file.size
        }
    }
    public internal(set) var phase: Phase = .idle
    public internal(set) var items: [Item] = []
    public internal(set) var chosen: Item?
    public internal(set) var remainingCount = 0
    public internal(set) var expired = false
    var selection: FailedDraftFileRecovery.Selection?
    var review: FailedDraftFileRecovery.Review?
    var context: FailedDraftFileRecovery.Scope?
    var sessionEpoch: UUID?
}
#endif
