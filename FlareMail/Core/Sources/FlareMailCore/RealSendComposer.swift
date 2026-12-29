#if FLAREMAIL_REAL_V2 && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

/// Volatile, privacy-sensitive presentation only. The durable store retains
/// opaque receipt pins; neither reviewed body nor explicit Bcc survives closing.
public struct RealSendComposer: Sendable {
    public enum Phase: Equatable, Sendable {
        case idle, unavailable, checking, ready, preparing, review, sending,
             unknown, submitted, rejected, stopped, blocked, noReceipt
    }
    public struct Preview: Sendable, Identifiable {
        public let id: UUID
        public let from: Composition.Person
        public let to, cc, bcc, replyTo: [Composition.Person]
        public let subject, text: String
        public let attachments: [Composition.File]
        init(_ review: RealSendReview) {
            id = review.id; from = review.from; to = review.to; cc = review.cc
            bcc = review.bcc; replyTo = review.replyTo; subject = review.subject
            text = review.text; attachments = review.attachments
        }
    }
    public enum Requirement: Equatable, Sendable { case recipients, subject, body, attachments, blindRecipients, locked }
    public internal(set) var phase: Phase = .idle
    public internal(set) var preview: Preview?
    public internal(set) var requirement: Requirement?
    public internal(set) var inputRejected = false
    public internal(set) var checkingReceipt = false
    public internal(set) var receiptCheckFailed = false
    public var blocksEditor: Bool {
        [.preparing,.review,.sending,.unknown,.submitted,.rejected,.stopped].contains(phase)
    }
    public var offersSend: Bool { phase == .ready }
    public var canCheckReceipt: Bool { [.unknown,.submitted,.rejected,.stopped].contains(phase) }

    /// A still-active adopted window supplies additional consistency pins,
    /// never authority. The durable server classification is required for
    /// every new review, including these drafts and ordinary reopened ones.
    enum Lineage: Sendable, Equatable {
        case manual
        case reply(parent: String, references: String)
        case unthreadedReply
        case forward
        case replyAll

        var kind: DraftLineageKind {
            switch self {
            case .manual: .manual
            case .reply, .unthreadedReply: .reply
            case .forward: .forward
            case .replyAll: .replyAll
            }
        }
        static func verified(manual: Bool, mode: Composition.Mode?, source: Composition.Selection?,
                             candidate: Composition.Candidate?) -> Self? {
            if manual { return mode == nil && source == nil && candidate == nil ? .manual : nil }
            guard let mode, let source, let candidate, !source.isDraft else { return nil }
            switch mode {
            case .forward:
                return candidate.inReplyTo == nil && candidate.references == nil ? .forward : nil
            case .replyAll:
                return .replyAll // explicitly held, irrespective of thread
            case .reply:
                if source.parent == nil, candidate.inReplyTo == nil, candidate.references == nil {
                    return .unthreadedReply
                }
                guard let parent = source.parent, let expected = candidate.inReplyTo,
                      let references = candidate.references, RealSendWire.exact(parent,expected),
                      (try? RealSendWire.thread(parent,multiple:false)) == parent,
                      (try? RealSendWire.thread(references,multiple:true)) == references,
                      references.components(separatedBy:" ").last.map({ RealSendWire.exact($0,parent) }) == true
                else { return nil }
                return .reply(parent:parent,references:references)
            }
        }
        func matches(parent: String?, references: String?) -> Bool {
            switch self {
            case .manual,.forward,.unthreadedReply: return parent == nil && references == nil
            case .reply(let exactParent,let exactReferences):
                return RealSendWire.same(parent,exactParent) && RealSendWire.same(references,exactReferences)
            case .replyAll: return false
            }
        }
    }

    /// A classifier never supplies thread contents. Manual and forward must
    /// be unthreaded; a server-owned reply may have a canonical parent or be
    /// legitimately unthreaded. RealSendWire already validates the entire
    /// RFC tuple and frozen review digest before this consistency check.
    static func threadMatches(_ kind: DraftLineageKind, adopted: Lineage?, review: RealSendReview) -> Bool {
        if let adopted, adopted.kind != kind || !adopted.matches(parent:review.inReplyTo,references:review.references) {
            return false
        }
        switch kind {
        case .manual,.forward: return review.inReplyTo == nil && review.references == nil
        case .reply: return (review.inReplyTo == nil) == (review.references == nil)
        case .replyAll,.unknown: return false
        }
    }

    struct Scope: Sendable {
        let window, stamp, connection, grant, epoch: UUID
        let source: Composition.Source
        let selection: Composition.Selection
    }
    var scope: Scope?
    var capability: RealSendCapability?
    var lineage: DraftLineageEvidence?
    var review: RealSendReview?
    var proof: RealSendProof?
    var operation = UUID()
    mutating func clearReview() {
        preview = nil; review = nil; inputRejected = false
    }
}
#endif
