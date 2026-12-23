#if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import FlareMailCore
import Testing

@Test func outboundFeedbackNeverTreatsReviewOrUncertaintyAsAcceptance() {
    typealias Phase = OutboundEditorPresentationPhase
    #expect(Phase.editing.feedback(hasFrozenReview: false, loadingSenders: true) == .loadingSenders)
    #expect(Phase.editing.feedback(hasFrozenReview: false, loadingSenders: false) == .none)
    #expect(Phase.reviewing.feedback(hasFrozenReview: false, loadingSenders: false) == .checking)
    #expect(Phase.reviewing.feedback(hasFrozenReview: true, loadingSenders: false) == .reviewReady)
    for frozen in [false, true] {
        for loading in [false, true] {
            #expect(Phase.submitting.feedback(hasFrozenReview: frozen, loadingSenders: loading) == .submitting)
            #expect(Phase.uncertain.feedback(hasFrozenReview: frozen, loadingSenders: loading) == .uncertain)
            #expect(Phase.retired.feedback(hasFrozenReview: frozen, loadingSenders: loading) == .retired)
            #expect(Phase.accepted.feedback(hasFrozenReview: frozen, loadingSenders: loading) == .accepted)
            #expect(Phase.acceptedWithCleanupWarning.feedback(hasFrozenReview: frozen, loadingSenders: loading) == .acceptedWithCleanupWarning)
        }
    }
}
#endif
