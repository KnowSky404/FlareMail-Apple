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
    public var blocksEditor: Bool {
        [.preparing,.review,.sending,.unknown,.submitted,.rejected,.stopped].contains(phase)
    }
    public var offersSend: Bool { phase == .ready }
    public var canCheckReceipt: Bool { [.unknown,.submitted,.rejected,.stopped].contains(phase) }

    struct Scope: Sendable {
        let window, stamp, connection, grant, epoch: UUID
        let source: Composition.Source
        let selection: Composition.Selection
    }
    var scope: Scope?
    var capability: RealSendCapability?
    var review: RealSendReview?
    var proof: RealSendProof?
    var operation = UUID()
    mutating func clearReview() {
        preview = nil; review = nil; inputRejected = false
    }
}
#endif
