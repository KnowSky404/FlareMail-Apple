#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation

private let invalidReadback = PREPasswordSession.Failure.invalidResponse
private func exactReadback(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
private func exactOptional(_ a: String?, _ b: String?) -> Bool {
    a.map { Array($0.utf8) } == b.map { Array($0.utf8) }
}

/// A local-only metadata expectation for one reviewed file mutation. It
/// retains the ordered draft pins, proof, expected metadata and a digest
/// of exact non-file content, never the upload frame, source bytes, message
/// body or recipient values. Callers still enforce the current editor,
/// generation, grant and ledger before revealing any new selection.
struct DraftAttachmentReadback: Sendable {
    private struct Metadata: Sendable {
        let filename, contentType, sha256: String
        let size: Int

        init(_ file: Composition.File) {
            self.init(filename:file.filename,contentType:file.contentType,sha256:file.sha256,size:file.size)
        }
        init(filename: String,contentType: String,sha256: String,size: Int) {
            self.filename = filename
            self.contentType = contentType
            self.sha256 = sha256
            self.size = size
        }
        var valid: Bool {
            DraftAttachments.safeName(filename) && DraftAttachments.mime(contentType) &&
                ExportSource.checksum(sha256) && (0...8*1024*1024).contains(size)
        }
        func matches(_ file: Composition.File) -> Bool {
            exactReadback(filename,file.filename) && exactReadback(contentType,file.contentType) &&
                exactReadback(sha256,file.sha256) && size == file.size
        }
    }

    private enum Expected: Sendable {
        case add(Metadata)
        case rename(String,Metadata)
        case remove(String)
    }

    let proof: FileProof
    private let before: DraftFileSnapshot
    private let contentDigest: String
    private let expected: Expected

    private init(draft: Composition.Selection,before: DraftFileSnapshot,proof: FileProof,expected: Expected) throws {
        self.before = before
        guard let digest = Self.digest(draft), proof.current,
              exactReadback(proof.draftID,before.target.id), exactReadback(proof.previous,before.updatedAt),
              exactReadback(proof.body,before.bodyRevision ?? ""), proof.counter == before.attachmentRevision
        else { throw invalidReadback }
        switch expected {
        case .add(let metadata):
            guard proof.action == .add, proof.attachmentID.isEmpty, metadata.valid,
                  before.files.count < 10, before.files.reduce(metadata.size,{ $0+$1.size }) <= 12*1024*1024
            else { throw invalidReadback }
        case .rename(let id,let metadata):
            guard proof.action == .rename, exactReadback(proof.attachmentID,id), metadata.valid,
                  let old = before.files.first(where:{ exactReadback($0.id,id) }),
                  !exactReadback(old.filename,metadata.filename), exactReadback(old.contentType,metadata.contentType),
                  old.size == metadata.size, exactReadback(old.sha256,metadata.sha256)
            else { throw invalidReadback }
        case .remove(let id):
            guard proof.action == .remove, exactReadback(proof.attachmentID,id),
                  before.files.contains(where:{ exactReadback($0.id,id) }) else { throw invalidReadback }
        }
        self.proof = proof
        self.expected = expected
        contentDigest = digest
    }

    /// Bind the existing binary add/rename/remove review to the exact
    /// destination before any reservation. Validate its wire and digest but
    /// do not retain the uploaded bytes after this initializer.
    init(_ review: DraftAttachments.Review, draft: Composition.Selection) throws {
        let snapshot = try DraftFileSnapshot(draft)
        let metadata = Metadata(filename:review.filename,contentType:review.contentType,
                                sha256:review.sha256,size:review.size)
        guard review.proof.copySource == nil, metadata.valid, review.action == review.proof.action,
              review.frame.count >= 4, review.frame.count <= 8_404_996,
              exactReadback(CreateProof.sum(review.frame),review.proof.hash)
        else { throw invalidReadback }
        let length = review.frame.prefix(4).reduce(0) { $0*256+Int($1) }
        guard (1...16*1024).contains(length), review.frame.count >= length+4 else { throw invalidReadback }

        let expected: Expected
        var change: [String:Any] = ["action":review.action.rawValue]
        switch review.action {
        case .add:
            guard review.original == nil, review.frame.count == length+4+metadata.size,
                  exactReadback(CreateProof.sum(Data(review.frame.dropFirst(length+4))),metadata.sha256)
            else { throw invalidReadback }
            change["filename"] = metadata.filename
            change["contentType"] = metadata.contentType
            change["size"] = metadata.size
            change["sha256"] = metadata.sha256
            expected = .add(metadata)
        case .rename,.remove:
            guard review.frame.count == length+4, let old = review.original,
                  snapshot.files.contains(where:{ $0.exactlyMatches(old) }),
                  exactReadback(old.id,review.proof.attachmentID), exactReadback(old.contentType,metadata.contentType),
                  old.size == metadata.size, exactReadback(old.sha256,metadata.sha256)
            else { throw invalidReadback }
            change["attachmentId"] = old.id
            if review.action == .rename {
                change["filename"] = metadata.filename
                expected = .rename(old.id,metadata)
            } else {
                guard metadata.matches(old) else { throw invalidReadback }
                expected = .remove(old.id)
            }
        }
        var fields = snapshot.fields
        fields["operationId"] = review.proof.operation
        fields["change"] = change
        let wire = try JSONSerialization.data(withJSONObject:fields,options:[.sortedKeys,.withoutEscapingSlashes])
        guard wire.count == length, wire == review.frame.subdata(in:4..<(4+length))
        else { throw invalidReadback }
        try self.init(draft:draft,before:snapshot,proof:review.proof,expected:expected)
    }

    /// The original-forward copy shares the same destination readback rules.
    /// Only the typed source pin metadata is required; no source payload.
    init(copy review: ForwardFileCopyReview, draft: Composition.Selection) throws {
        let snapshot = try DraftFileSnapshot(draft)
        guard review.proof.copySource != nil, review.original.attachment.validTransferPin,
              exactReadback(CreateProof.sum(review.body),review.proof.hash),
              review.destination.matches(snapshot)
        else { throw invalidReadback }
        try self.init(draft:draft,before:snapshot,proof:review.proof,expected:.add(Metadata(review.original.attachment)))
    }

    /// The input receipt must already have passed the strict existing
    /// FileProof.confirm and the selection the strict current parser. Check
    /// the typed receipt against this expectation again so it cannot be
    /// substituted across operations. No ledger mutation happens here.
    func accepts(previous: Composition.Selection,current: Composition.Selection,receipt: FileProof.Receipt) -> Bool {
        guard let prior = try? DraftFileSnapshot(previous), before.matches(prior),
              let newer = try? DraftFileSnapshot(current),
              Self.digest(previous) == contentDigest, Self.digest(current) == contentDigest,
              proof.current, receipt.version == 1, receipt.outcome == "committed",
              receipt.entityKind == "draft", receipt.folder == "drafts",
              exactReadback(receipt.ownerUserId,before.owner), exactReadback(receipt.id,before.target.id),
              exactReadback(receipt.operationId,proof.operation), exactReadback(receipt.requestSha256,proof.hash),
              receipt.action == proof.action.rawValue, receipt.expiresAt == proof.issued+86400,
              receipt.attachmentRevision == before.attachmentRevision+1,
              exactOptional(receipt.bodyRevision,before.bodyRevision),
              newer.target == before.target, exactReadback(newer.owner,before.owner),
              newer.revision != before.revision, exactReadback(newer.updatedAt,receipt.updatedAt),
              newer.attachmentRevision == receipt.attachmentRevision,
              exactOptional(newer.bodyRevision,before.bodyRevision),
              let oldDate = MailSummaryTimestamp.parse(before.updatedAt),
              let newDate = MailSummaryTimestamp.parse(receipt.updatedAt), newDate > oldDate,
              newDate.timeIntervalSince1970 >= Double(proof.issued-60),
              newDate.timeIntervalSince1970 < Double(receipt.expiresAt),
              newDate.timeIntervalSince1970 <= Date().timeIntervalSince1970+60
        else { return false }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions.insert(.withFractionalSeconds)
        guard formatter.string(from:newDate) == receipt.updatedAt else { return false }
        let files = newer.files
        func sameOrder(_ a: [Composition.File], _ b: [Composition.File]) -> Bool {
            a.count == b.count && zip(a,b).allSatisfy { $0.0.exactlyMatches($0.1) }
        }
        switch expected {
        case .add(let metadata):
            guard receipt.attachmentId.wholeMatch(of:#/[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}/#) != nil,
                  files.count == before.files.count+1,
                  !before.files.contains(where:{ exactReadback($0.id,receipt.attachmentId) }),
                  let added = files.first(where:{ exactReadback($0.id,receipt.attachmentId) }), metadata.matches(added)
            else { return false }
            return sameOrder(before.files,files.filter { !exactReadback($0.id,receipt.attachmentId) })
        case .rename(let id,let metadata):
            guard exactReadback(receipt.attachmentId,id), files.count == before.files.count else { return false }
            return zip(before.files,files).allSatisfy { old,new in
                exactReadback(old.id,id) ? exactReadback(new.id,id) && metadata.matches(new) : old.exactlyMatches(new)
            }
        case .remove(let id):
            guard exactReadback(receipt.attachmentId,id), !files.contains(where:{ exactReadback($0.id,id) })
            else { return false }
            return sameOrder(before.files.filter { !exactReadback($0.id,id) },files)
        }
    }

    /// Length-frame exact UTF-8 including nil/empty distinctions and array
    /// order. SHA-256 is an ephemeral content comparison, not authorization;
    /// the current typed source/destination and operation receipt remain
    /// mandatory. No raw body or address strings are retained by this type.
    private static func digest(_ draft: Composition.Selection) -> String? {
        guard draft.isDraft, draft.archivedAt == nil, draft.version == 1,
              let body = draft.body, let options = draft.options, let bcc = draft.hasBcc else { return nil }
        var data = Data()
        func append(_ text: String?) {
            guard let text else { data.append(contentsOf:"-:".utf8);return }
            data.append(contentsOf:String(text.utf8.count).utf8)
            data.append(58)
            data.append(contentsOf:text.utf8)
        }
        func identity(_ value: Composition.Identity) {
            for field in [value.addressId,value.domainId,value.name,value.email,value.canSend ? "1" : "0",value.canReceive ? "1" : "0"] {
                append(field)
            }
        }
        func people(_ group: [Composition.Person]?) {
            guard let group else { append(nil);return }
            append(String(group.count))
            for value in group { append(value.name);append(value.email) }
        }
        append("flaremail-file-readback-content-v1")
        for value in [String(draft.version),draft.ownerUserId,draft.target.entityKind,draft.target.id,
                      draft.target.folder,draft.target.addressId,draft.target.domainId,draft.subject,body] { append(value) }
        append(draft.archivedAt);append(draft.bodyRevision);append(draft.parent)
        identity(draft.from)
        append(String(options.count));for value in options { identity(value) }
        people(draft.to);people(draft.cc);people(draft.replyTo);append(bcc ? "1" : "0")
        return CreateProof.sum(data)
    }
}
#endif
