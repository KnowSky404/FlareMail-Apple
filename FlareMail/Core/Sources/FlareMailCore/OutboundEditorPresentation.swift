#if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
/// UI-only phase and feedback projection. It does not authorize an action,
/// create a review, submit a message, alter a receipt or access the ledger.
public enum OutboundEditorPresentationPhase: Equatable {
    case editing, reviewing, submitting, accepted, acceptedWithCleanupWarning, uncertain, retired

    public enum Feedback: Equatable {
        case none, loadingSenders, checking, reviewReady, submitting
        case accepted, acceptedWithCleanupWarning, uncertain, retired
    }

    public func feedback(hasFrozenReview: Bool, loadingSenders: Bool) -> Feedback {
        switch self {
        case .editing: loadingSenders ? .loadingSenders : .none
        case .reviewing: hasFrozenReview ? .reviewReady : .checking
        case .submitting: .submitting
        case .accepted: .accepted
        case .acceptedWithCleanupWarning: .acceptedWithCleanupWarning
        case .uncertain: .uncertain
        case .retired: .retired
        }
    }
}
#endif
