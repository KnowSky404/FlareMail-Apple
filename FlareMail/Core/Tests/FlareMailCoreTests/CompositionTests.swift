#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import CryptoKit
import Testing
@testable import FlareMailCore

// Synthetic Worker/D1 e1ea8a6. Ordinary list metrics and unrelated blind-copy
// columns omitted. Preserve the exact request bytes for the digest vector.
private let inboxDC = #"{"ok":true,"data":{"page":{"folder":"inbox","section":"inbox","messages":[{"id":"email:mail-1","folder":"inbox","source":"inbound","inboxCategory":"primary","inboxCategoryOverride":null,"fromName":"sender","fromEmail":"sender@example.test","toName":"owner","toEmail":"owner@example.test","envelopeRecipient":"owner@example.test","recipientAddressId":"addr","subject":"Field notes","preview":"原始邮件已写入 R2，后续可以补充正文解析与预览。","body":"","sentAt":"2026-08-20T00:00:00Z","labels":["Inbound","Cloudflare"],"hasAttachments":false,"read":false,"starred":false,"messageId":"<notes@example.test>","inReplyTo":null,"references":null,"archivedAt":null,"searchHitFields":[],"entityKind":"inbound","ownerUserId":"owner","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"","filter":"all","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"labelId":null}},"requestId":"3c33b560-7763-4e99-b422-b28a355546dd"}"#
private let sentDC = #"{"ok":true,"data":{"page":{"folder":"sent","section":"sent","messages":[{"id":"sent.1","folder":"sent","source":"workspace","fromName":"Owner","fromEmail":"owner@example.test","senderAddressId":"addr","recipientAddressId":null,"replyToAddresses":[],"toName":"Reader","toEmail":"reader@example.test","subject":"Sent tickets","preview":"Test","body":"","sentAt":"2026-08-19T00:00:00Z","labels":[],"hasAttachments":false,"read":false,"starred":true,"deliveryStatus":null,"deliveryAttempts":0,"deliveryError":"","deliveredAt":null,"deliveryProvider":null,"deliveryProviderMessageId":null,"deliveryResultKind":null,"deliveryRemoteStatus":null,"deliveryResponsePreview":"","deliveryLastEvent":null,"deliveryLastEventAt":null,"deliveryIdempotencyKey":null,"deliveryAttemptStartedAt":null,"messageId":null,"inReplyTo":null,"references":null,"threadKey":null,"archivedAt":null,"searchHitFields":[],"cc":"","bcc":"","toAddresses":[{"name":"","email":"reader@example.test"}],"ccAddresses":[],"bccAddresses":[],"entityKind":"message","ownerUserId":"owner","userLabels":[{"id":"label-1","name":"Travel"}]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"","filter":"all","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"labelId":null}},"requestId":"0dcf9117-990b-4993-9dd1-353fa816d087"}"#
private let draftsDC = #"{"ok":true,"data":{"page":{"folder":"drafts","section":"drafts","messages":[{"id":"draft-1","folder":"drafts","source":"workspace","fromName":"Owner","fromEmail":"owner@example.test","senderAddressId":"addr","replyToAddresses":[],"toName":"Reader","toEmail":"reader@example.test","cc":"","toAddresses":[{"name":"Reader","email":"reader@example.test"}],"ccAddresses":[],"subject":"Draft","preview":"继续补充内容…","body":"","html":"","sentAt":"2026-08-19T00:00:00Z","labels":["Draft"],"read":true,"starred":false,"deliveryStatus":"draft","hasAttachments":false,"searchHitFields":[],"entityKind":"draft","ownerUserId":"owner","userLabels":[]}],"hasMore":false,"nextCursor":null,"limit":20,"query":"","filter":"all","category":"all","identityFilter":{"kind":"address","id":"addr"},"deliveryStatus":null,"labelId":null}},"requestId":"c4d5a345-e7d4-4ec5-a634-31b76f74616a"}"#
private let draftSelectionDC = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"draft","id":"draft-1","folder":"drafts","addressId":"addr","domainId":"domain"},"revision":"5c2744c84f93931242ce3aef413955f48c202c1d525a649c4168daafb89d7141","subject":"Draft","archivedAt":null,"from":{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true},"options":[{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true}],"to":[{"name":"Reader","email":"reader@example.test"}],"cc":[],"replyTo":[],"hasBcc":true,"body":"Sample","updatedAt":"2026-08-19T00:00:00Z","bodyRevision":null,"attachmentRevision":0,"attachments":[]},"requestId":"ce1844d9-4621-4ff2-8009-edc360ab5f66"}"#
private let inboxSelectionDC = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"inbound","id":"email:mail-1","folder":"inbox","addressId":"addr","domainId":"domain"},"revision":"3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6","subject":"Field notes","archivedAt":null,"from":{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true},"attachments":[]},"requestId":"8886dd62-d6a7-47ec-a632-acc612d38bfd"}"#
private let inboxreplyAllDC = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"inbound","id":"email:mail-1","folder":"inbox","addressId":"addr","domainId":"domain"},"revision":"3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6","mode":"replyAll","includeText":true,"localOnly":true,"draft":{"from":{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true},"to":[{"name":"","email":"sender@example.test"}],"cc":[{"name":"Copy","email":"copy@example.test"}],"subject":"Re: Field notes","body":"\n\n> Sample body","inReplyTo":"<notes@example.test>","references":"<notes@example.test>","attachments":[]}},"requestId":"bf596bfd-b38e-4204-ab5c-120de97fd261"}"#
private let singleReplyAvailabilityDC = #"{"ok":true,"requestId":"fixture","data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"inbound","id":"email:mail-1","folder":"inbox","addressId":"addr","domainId":"domain"},"revision":"3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6","mode":"reply","available":true}}"#
private let singleReplyDC = inboxreplyAllDC
    .replacingOccurrences(of:#""mode":"replyAll""#,with:#""mode":"reply""#)
    .replacingOccurrences(of:"sender@example.test",with:"answer@example.test")
    .replacingOccurrences(of:#""cc":[{"name":"Copy","email":"copy@example.test"}]"#,with:#""cc":[]"#)
private let historicalProofDC = String(repeating:"ab",count:32)
private let historicalAvailabilityDC = singleReplyAvailabilityDC.replacingOccurrences(of:#""available":true"#,with:#""verificationRequired":true"#)
private let historicalReplyDC = singleReplyDC.replacingOccurrences(of:#""localOnly":true"#,with:"\"localOnly\":true,\"historicalProof\":\"\(historicalProofDC)\"")
private let ordinaryInboxDC = inboxDC.replacingOccurrences(of:#""limit":20"#,with:#""limit":40"#)
    .replacingOccurrences(of:#""identityFilter":{"kind":"address","id":"addr"}"#,with:#""identityFilter":null"#)
    .replacingOccurrences(of:#""read":false"#,with:#""read":true"#)
private let ordinaryDetailDC = #"{"ok":true,"requestId":"fixture","data":{"detail":{"body":"Sample body","date":"2026-08-20T00:00:00Z","messageId":"<notes@example.test>","envelopeRecipient":"owner@example.test","recipientAddressId":"addr","attachments":[]}}}"#
private let inboxforwardDC = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"inbound","id":"email:mail-1","folder":"inbox","addressId":"addr","domainId":"domain"},"revision":"3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6","mode":"forward","includeText":true,"localOnly":true,"draft":{"from":{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true},"to":[],"cc":[],"subject":"Fwd: Field notes","body":"\n\n---------- Forwarded message ----------\nSample body","inReplyTo":null,"references":null,"attachments":[]}},"requestId":"ce18fe83-a65f-407c-be75-02149de7d1fe"}"#
private let sentSelectionDC = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"message","id":"sent.1","folder":"sent","addressId":"addr","domainId":"domain"},"revision":"dd84672589f27f934fd33672343f8de47542565c06c2065e68e850e1af196e77","subject":"Sent tickets","archivedAt":null,"from":{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true},"attachments":[]},"requestId":"1b576dab-1be3-490b-8bcb-8fb2d2e20317"}"#
private let sentreplyAllDC = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"message","id":"sent.1","folder":"sent","addressId":"addr","domainId":"domain"},"revision":"dd84672589f27f934fd33672343f8de47542565c06c2065e68e850e1af196e77","mode":"replyAll","includeText":true,"localOnly":true,"draft":{"from":{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true},"to":[{"name":"","email":"reader@example.test"}],"cc":[],"subject":"Re: Sent tickets","body":"\n\n> <b>One</b>","inReplyTo":null,"references":null,"attachments":[]}},"requestId":"f6f355ab-e867-4621-b211-70fefe73f4a0"}"#
private let sentforwardDC = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","target":{"entityKind":"message","id":"sent.1","folder":"sent","addressId":"addr","domainId":"domain"},"revision":"dd84672589f27f934fd33672343f8de47542565c06c2065e68e850e1af196e77","mode":"forward","includeText":true,"localOnly":true,"draft":{"from":{"name":"Owner","email":"owner@example.test","addressId":"addr","domainId":"domain","canSend":true,"canReceive":true},"to":[],"cc":[],"subject":"Fwd: Sent tickets","body":"\n\n---------- Forwarded message ----------\n<b>One</b>","inReplyTo":null,"references":null,"attachments":[]}},"requestId":"bb6bb1ba-878c-431b-9dc7-6674c779bfbd"}"#
private let patchDC = #"{"ownerUserId":"owner","target":{"entityKind":"draft","id":"draft-1","folder":"drafts","addressId":"addr","domainId":"domain"},"operationId":"1798300383.f469f365-9060-411c-aef7-c4330a5961a2","revision":"5c2744c84f93931242ce3aef413955f48c202c1d525a649c4168daafb89d7141","expectedUpdatedAt":"2026-08-19T00:00:00Z","attachmentRevision":0,"bodyRevision":null,"attachmentIds":[],"patch":{"subject":"Edited","body":"Updated","cc":[{"name":"Copy","email":"copy@example.test"}]}}"#
private let receiptDC = #"{"ok":true,"data":{"operation":{"version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts","operationId":"1798300383.f469f365-9060-411c-aef7-c4330a5961a2","requestSha256":"9561b57fd144fad6b6b4d8379bf6e51d0528011a1de1025def90d4c59a1e6e8d","id":"draft-1","updatedAt":"2026-12-26T15:53:03.142Z","bodyRevision":null,"attachmentRevision":0,"expiresAt":1798386783}},"requestId":"75a1de97-11c8-4a3c-a842-6130da101d42"}"#
private let conflictDC = #"{"ok":false,"error":{"code":"COMPOSITION_CONFLICT","message":"邮件、身份、附件或草稿版本不可用，请重新核对。"},"requestId":"464b6882-79e7-4b76-a276-f837db230ef1"}"#
private let dcDirectory = #"{"ok":true,"data":{"domains":[{"id":"domain","domain_name":"example.test","owner_user_id":"owner","enabled":1}],"addresses":[{"id":"addr","email":"owner@example.test","domain_id":"domain","owner_user_id":"owner","receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":null}]}}"#
private let dcMetrics = #"{"ok":true,"data":{"metricsScope":{"identityFilter":{"kind":"address","id":"addr"}},"metrics":{"inboxCount":1,"unreadCount":1,"draftsCount":1,"archiveCount":0,"sentCount":1,"starredCount":0,"trashCount":0}}}"#

private func bytes(_ s: String) -> Data { Data(s.utf8) }
private func selection(_ pageWire: String = draftsDC, _ wire: String = draftSelectionDC,
                       _ scope: IdentityMail.Scope = .drafts) throws -> Composition.Selection {
    var counts = IdentityCounts()
    counts.options = try IdentityCounts.catalog(bytes(dcDirectory))
    let option = try #require(counts.options.first { $0.kind == .address })
    var page = IdentityMail(scope:scope, category:.all)
    try page.receive(bytes(pageWire),option:option,directory:counts)
    guard let source = page.rows.first?.compositionSource else { throw PREPasswordSession.Failure.invalidResponse }
    return try Composition.Selection.parse(bytes(wire),source:source,directory:VerifiedCollection.Directory(bytes(dcDirectory)))
}

@Test func compositionSelectionProjectionAndScope() throws {
    let named = try selection()
    #expect(named.hasBcc == true && named.to?.first?.email == "reader@example.test")
    for original in ["", "  ", " Draft "] {
        let trimmed = original.isEmpty || original == "  " ? "未命名草稿" : "Draft"
        let draft = try selection(draftsDC.replacingOccurrences(of:"\"Draft\"",with:"\"\(trimmed)\""),
                                  draftSelectionDC.replacingOccurrences(of:"\"Draft\"",with:"\"\(original)\""))
        #expect(draft.subject == original)
    }
    let inbox = try selection(inboxDC.replacingOccurrences(of:"Field notes",with:"(no subject)"),
                              inboxSelectionDC.replacingOccurrences(of:"Field notes",with:""),.inbox)
    #expect(inbox.subject == "")
    for (old,new) in [("Draft","Other"), ("\"version\":1","\"version\":2"), ("\"hasBcc\":true","\"bcc\":[]"),
        ("\"bodyRevision\":null","\"bodyRevision\":null,\"bodyRevision\":null"), ("draft-1","other"),
        ("\"owner\"","\"foreign\""), ("\"addr\"","\"alien\""), ("\"domain\"","\"x\""),
        ("\"canSend\":true","\"canSend\":false"), ("2026-08-19","2026-08-20")] {
        #expect(throws:(any Error).self) { try selection(draftsDC,draftSelectionDC.replacingOccurrences(of:old,with:new)) }
    }
    let repeated = draftsDC.replacingOccurrences(of:"\"query\":\"\"",with:#""query":"","qu\u0065ry":"""#)
    #expect(throws:(any Error).self) { try selection(repeated) }
}

@Test func compositionIdentityRolesAndBoundedReplacements() throws {
    let draft = try selection()
    let entry = #"{"id":"second","email":"other@example.test","domain_id":"domain","owner_user_id":"owner","receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":null}"#
    let directory = dcDirectory.replacingOccurrences(of:"\"addresses\":[",with:"\"addresses\":[\(entry),")
    let identity = #"{"name":"Other","email":"other@example.test","addressId":"second","domainId":"domain","canSend":true,"canReceive":true}"#
    let choice = draftSelectionDC.replacingOccurrences(of:"\"options\":[",with:"\"options\":[\(identity),")
    let dir = try VerifiedCollection.Directory(bytes(directory))
    let option = try #require(dir.options.first { $0.key == draft.from.id })
    let source = Composition.Source(target:draft.target,owner:"owner",option:option,subject:draft.subject,
        date:try #require(draft.updatedAt),archive:nil,messageID:nil,token:UUID(),page:UUID())
    let current = try Composition.Selection.parse(bytes(choice),source:source,directory:dir)
    var edit = Composition.Edit(current)
    edit.sender = "second"
    edit.reply = "addr"
    edit.to = []
    edit.cc = []
    edit.bcc = [.init(name:"Person",email:"someone@example.test")]
    let patch = try edit.patch(current)
    #expect(Set(patch.keys) == ["senderAddressId","replyToAddressId","to","cc","bcc"])
    #expect(patch["senderAddressId"] as? String == "second")
    #expect(patch["replyToAddressId"] as? String == "addr")
    edit.cc = (0..<50).map { .init(email:"p\($0)@example.test") }
    #expect(throws:(any Error).self) { try edit.patch(current) }
    #expect(throws:(any Error).self) {
        try Composition.Selection.parse(bytes(choice),source:source,directory:VerifiedCollection.Directory(bytes(dcDirectory)))
    }
}

@Test func compositionExactPatchAndReceipt() throws {
    let draft = try selection()
    let op = try #require(try checkedWireObject(bytes(patchDC))["operationId"] as? String)
    let proof = CompositionProof(bytes(patchDC),draft:draft,operation:op,changesBody:true)
    #expect(proof.confirms(bytes(receiptDC),owner:"owner",now:proof.issued))
    #expect(!proof.confirms(bytes(receiptDC),owner:"alien",now:proof.issued))
    #expect(!proof.confirms(bytes(receiptDC),owner:"owner",now:proof.expires))
    #expect(!proof.confirms(bytes(receiptDC.replacingOccurrences(of:"draft-1",with:"draft-2")),owner:"owner",now:proof.issued))
    for bad in [receiptDC.replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#),
                receiptDC.replacingOccurrences(of:#""version":1"#,with:#""version":1,"version":1"#),
                String(receiptDC.dropLast())+",}"] {
        #expect(!proof.confirms(bytes(bad),owner:"owner",now:proof.issued))
    }
    #expect(CompositionProof.rejection(bytes(conflictDC),status:409))
    #expect(!CompositionProof.rejection(bytes(conflictDC.replacingOccurrences(of:"COMPOSITION_CONFLICT",with:#"\ufeffCOMPOSITION_CONFLICT"#)),status:409))
    #expect(!CompositionProof.rejection(bytes(String(conflictDC.dropLast())+",}"),status:409))
    var edit = Composition.Edit(draft)
    #expect(throws:(any Error).self) { try edit.patch(draft) }
    edit.subject = "Edited"
    edit.body = "Updated"
    edit.cc = [.init(name:"Copy",email:"copy@example.test")]
    let review = try Composition.Review(draft,edit:edit,operation:op)
    #expect(try checkedWireObject(review.bytes) as NSDictionary == checkedWireObject(bytes(patchDC)) as NSDictionary)
    edit.reply = ""
    edit.bcc = []
    let clear = try edit.patch(draft)
    #expect(clear["replyToAddressId"] is NSNull && (clear["bcc"] as? [Any])?.isEmpty == true)
    edit.bcc = [.init(email:"reader@example.test")]
    #expect(throws:(any Error).self) { try edit.patch(draft) }
    edit.bcc = [.init(email:"copy@example.test\n")]
    #expect(throws:(any Error).self) { try edit.patch(draft) }
    edit.bcc = [.init(email:"other@example.test")]
    edit.reply = "addr"
    #expect(try edit.patch(draft)["replyToAddressId"] as? String == "addr")
    edit.sender = "foreign"
    #expect(throws:(any Error).self) { try edit.patch(draft) }
    let opaque = try selection(draftsDC,draftSelectionDC.replacingOccurrences(of:"\"cc\":[]",with:"\"cc\":null"))
    var retained = Composition.Edit(opaque)
    retained.subject = ""
    #expect(try Set(retained.patch(opaque).keys) == ["subject"])
}

@Test func compositionSourceBoundUnsentPreview() throws {
    for (source,reply,forward) in [(try selection(inboxDC,inboxSelectionDC,.inbox),inboxreplyAllDC,inboxforwardDC),
                                    (try selection(sentDC,sentSelectionDC,.sent),sentreplyAllDC,sentforwardDC)] {
        func check(_ wire: String, _ mode: Composition.Mode) throws -> Composition.Candidate {
            try Composition.Candidate.parse(bytes(wire),source:source,mode:mode,quote:true,pins:[],own:["owner@example.test"])
        }
        #expect(try !check(reply,.replyAll).to.isEmpty)
        #expect(try check(forward,.forward).to.isEmpty)
        #expect(throws:(any Error).self) { try check(reply,.forward) }
        #expect(throws:(any Error).self) { try check(reply.replacingOccurrences(of:"\"localOnly\":true",with:"\"localOnly\":false"),.replyAll) }
        #expect(throws:(any Error).self) { try Composition.Candidate.request(source,mode:.forward,quote:false,pins:[]) }
    }
    let inbound = try selection(inboxDC,inboxSelectionDC,.inbox)
    for (old,new) in [("sender@example.test","owner+alias@example.test"), ("notes@example.test","bad@@example"),
                      ("notes@example.test","other@example.test"), ("copy@example.test","sender@example.test"),
                      ("\"references\":\"<notes@example.test>\"","\"references\":\"<notes@example.test> <notes@example.test>\"")] {
        let wire = inboxreplyAllDC.replacingOccurrences(of:old,with:new)
        #expect(throws:(any Error).self) {
            try Composition.Candidate.parse(bytes(wire),source:inbound,mode:.replyAll,quote:true,pins:[],own:["owner@example.test"])
        }
    }
    let hash = String(repeating:"a",count:64)
    let file = #"{"id":"one","filename":"note.txt","size":1,"contentType":"text/plain","sha256":"\#(hash)"}"#
    let attached = try selection(inboxDC,inboxSelectionDC.replacingOccurrences(of:"\"attachments\":[]",with:"\"attachments\":[\(file)]"),.inbox)
    let pin = Composition.Pin(file:attached.attachments[0],exportRevision:"v3."+hash,inboxRevision:"i3."+hash)
    _ = try Composition.Candidate.request(attached,mode:.forward,quote:false,pins:[pin])
    let echo = file.dropLast() + #","exportRevision":"v3.\#(hash)","inboxRevision":"i3.\#(hash)"}"#
    let verified = inboxforwardDC.replacingOccurrences(of:"\"attachments\":[]",with:"\"attachments\":[\(echo)]")
    func forward(_ wire: String) throws -> Composition.Candidate {
        try Composition.Candidate.parse(bytes(wire),source:attached,mode:.forward,quote:true,pins:[pin],own:["owner@example.test"])
    }
    #expect(try forward(verified).attachments == attached.attachments)
    var directory = IdentityCounts()
    directory.options = try IdentityCounts.catalog(bytes(dcDirectory))
    let address = try #require(directory.options.first { $0.kind == .address })
    var page = IdentityMail(scope:.inbox,category:.all)
    try page.receive(bytes(inboxDC),option:address,directory:directory)
    let original = try #require(page.rows.first?.compositionSource)
    let operation = "\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString.lowercased())"
    let withFile = try forward(verified)
    #expect(throws:(any Error).self) {
        try Composition.SourceReview(source:original,selection:attached,draft:withFile,mode:.forward,
                                     quote:true,aliases:[],epoch:UUID(),operation:operation)
    }
    for (field,replacement) in [("\"one\"","\"two\""),("v3.a","v3.b"),("i3.a","i3.b"),
                                ("\"sha256\":\"a","\"sha256\":\"b")] {
        let altered = verified.replacingOccurrences(of:field,with:replacement)
        _ = try checkedWireObject(bytes(altered))
        #expect(throws:(any Error).self) { try forward(altered) }
    }
    for bad in [[pin,pin],[pin,pin,pin,pin],[Composition.Pin(file:pin.file,exportRevision:"v2."+hash,inboxRevision:nil)]] {
        #expect(throws:(any Error).self) { try Composition.Candidate.request(attached,mode:.forward,quote:false,pins:bad) }
    }
}


@Test func singleReplyCapabilityIsExactAndCandidateCannotWidenRecipients() throws {
    let inbound = try selection(inboxDC,inboxSelectionDC,.inbox)
    let proof = try Composition.ReplyAvailability.parse(bytes(singleReplyAvailabilityDC),selection:inbound)
    #expect(proof.matches(inbound))
    let request = try checkedWireObject(Composition.ReplyAvailability.request(inbound))
    #expect(Set(request.keys) == ["ownerUserId","target","revision"])
    #expect(request["revision"] as? String == inbound.revision)
    #expect(request["ownerUserId"] as? String == "owner")
    for (old,new) in [
        (#""available":true"#,#""available":false"#),
        (#""available":true"#,#""available":1"#),
        (#""available":true"#,#""available":true,"available":true"#),
        (#""available":true"#,#""available":true,"recipient":"person@example.test""#),
        (#""mode":"reply""#,#""mode":"replyAll""#),
        (#""version":1"#,#""version":2"#),
        (#""ownerUserId":"owner""#,#""ownerUserId":"other""#),
        ("email:mail-1","email:mail-2"),("3fa385c1","bbbbbbbb"),
        (#""addressId":"addr""#,#""addressId":"other""#),
        (#""domainId":"domain""#,#""domainId":"other""#),
        (#""folder":"inbox""#,#""folder":"sent""#),
        (#""entityKind":"inbound""#,#""entityKind":"message""#)] {
        let bad = singleReplyAvailabilityDC.replacingOccurrences(of:old,with:new)
        #expect(throws:(any Error).self) {
            try Composition.ReplyAvailability.parse(bytes(bad),selection:inbound)
        }
    }
    #expect(throws:(any Error).self) {
        try Composition.ReplyAvailability.parse(bytes(singleReplyAvailabilityDC + String(repeating:" ",count:8192)),selection:inbound)
    }
    // Foundation JSONSerialization silently strips leading U+FEFF inside
    // values and accepts trailing commas. Test the raw escaped and literal
    // cases rather than constructing/re-encoding a normalized dictionary.
    for marker in [#"\ufeff"#,"\u{feff}"] {
        for (key,value) in [("ownerUserId","owner"),("id","email:mail-1"),("addressId","addr"),
                            ("domainId","domain"),("revision","3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6"),
                            ("mode","reply"),("requestId","fixture")] {
            let bad = singleReplyAvailabilityDC.replacingOccurrences(of:"\"\(key)\":\"\(value)\"",
                                                                     with:"\"\(key)\":\"\(marker)\(value)\"")
            #expect(throws:(any Error).self) { try Composition.ReplyAvailability.parse(bytes(bad),selection:inbound) }
        }
        let keyBOM = singleReplyAvailabilityDC.replacingOccurrences(of:#""ownerUserId":"owner""#,with:"\"\(marker)ownerUserId\":\"owner\"")
        #expect(throws:(any Error).self) { try Composition.ReplyAvailability.parse(bytes(keyBOM),selection:inbound) }
        let candidateBOM = singleReplyDC.replacingOccurrences(of:"answer@example.test",with:marker+"answer@example.test")
        let ownerBOM = singleReplyDC.replacingOccurrences(of:#""ownerUserId":"owner""#,with:"\"ownerUserId\":\"\(marker)owner\"")
        let targetBOM = singleReplyDC.replacingOccurrences(of:"email:mail-1",with:marker+"email:mail-1")
        let modeBOM = singleReplyDC.replacingOccurrences(of:#""mode":"reply""#,with:"\"mode\":\"\(marker)reply\"")
        let revBOM = singleReplyDC.replacingOccurrences(of:"3fa385c1",with:marker+"3fa385c1")
        let candidateKeyBOM = singleReplyDC.replacingOccurrences(of:#""ownerUserId":"owner""#,with:"\"\(marker)ownerUserId\":\"owner\"")
        for bad in [candidateBOM,ownerBOM,targetBOM,modeBOM,revBOM,candidateKeyBOM] {
            #expect(throws:(any Error).self) {
                try Composition.Candidate.parse(bytes(bad),source:inbound,mode:.reply,quote:true,pins:[],own:["owner@example.test"])
            }
        }
        let selectionBOM = inboxSelectionDC.replacingOccurrences(of:#""ownerUserId":"owner""#,with:"\"ownerUserId\":\"\(marker)owner\"")
        var counts = IdentityCounts()
        counts.options = try IdentityCounts.catalog(bytes(dcDirectory))
        let address = try #require(counts.options.first { $0.kind == .address })
        var page = IdentityMail(scope:.inbox,category:.all)
        try page.receive(bytes(inboxDC),option:address,directory:counts)
        let source = try #require(page.rows.first?.compositionSource)
        #expect(throws:(any Error).self) {
            try Composition.Selection.parse(bytes(selectionBOM),source:source,directory:VerifiedCollection.Directory(bytes(dcDirectory)),strictReply:true)
        }
    }
    for bad in [String(singleReplyAvailabilityDC.dropLast()) + ",}", "\u{feff}" + singleReplyAvailabilityDC,
                singleReplyAvailabilityDC.replacingOccurrences(of:#""version":1"#,with:#""version":1,"version":1"#),
                singleReplyAvailabilityDC.replacingOccurrences(of:#""available":true"#,with:#""available":true,"avail\u0061ble":true"#)] {
        #expect(throws:(any Error).self) { try Composition.ReplyAvailability.parse(bytes(bad),selection:inbound) }
    }
    for bad in [String(singleReplyDC.dropLast()) + ",}", "\u{feff}" + singleReplyDC,
                singleReplyDC.replacingOccurrences(of:#""to":[{"name":"","email":"answer@example.test"}]"#,
                                                  with:#""to":[{"name":"","email":"answer@example.test",}]"#),
                singleReplyDC.replacingOccurrences(of:#""mode":"reply""#,with:#""mode":"reply","m\u006fde":"reply""#),
                singleReplyDC.replacingOccurrences(of:#""cc":[]"#,with:#""cc":[],"bcc":[]"#)] {
        #expect(throws:(any Error).self) {
            try Composition.Candidate.parse(bytes(bad),source:inbound,mode:.reply,quote:true,pins:[],own:["owner@example.test"])
        }
    }
    // An interior U+FEFF in the verified quote is content, not an echo
    // identifier. Preserve it rather than silently remove or reject it.
    let interior = singleReplyDC.replacingOccurrences(of:"Sample body",with:#"Sam\ufeffple body"#)
    let exactBody = try Composition.Candidate.parse(bytes(interior),source:inbound,mode:.reply,
                                                    quote:true,pins:[],own:["owner@example.test"])
    #expect(exactBody.body.utf8.elementsEqual("\n\n> Sam\u{feff}ple body".utf8))
    let sent = try selection(sentDC,sentSelectionDC,.sent)
    #expect(!proof.matches(sent))
    #expect(throws:(any Error).self) { try Composition.ReplyAvailability.request(sent) }
    #expect(throws:(any Error).self) { try Composition.Candidate.request(sent,mode:.reply,quote:true,pins:[]) }
    let draft = try selection()
    #expect(throws:(any Error).self) { try Composition.ReplyAvailability.request(draft) }
    let candidate = try Composition.Candidate.parse(bytes(singleReplyDC),source:inbound,mode:.reply,
                                                    quote:true,pins:[],own:["owner@example.test"])
    #expect(candidate.to.map(\.email) == ["answer@example.test"])
    #expect(candidate.cc.isEmpty && candidate.attachments.isEmpty)
    #expect(candidate.inReplyTo == "<notes@example.test>")
    #expect(candidate.body == "\n\n> Sample body")
    let composed = try checkedWireObject(Composition.Candidate.request(inbound,mode:.reply,quote:false,pins:[]))
    #expect(composed["mode"] as? String == "reply")
    #expect((composed["attachments"] as? [Any])?.isEmpty == true)
    for (old,new) in [
        (#""mode":"reply""#,#""mode":"replyAll""#),
        (#""to":[{"name":"","email":"answer@example.test"}]"#,#""to":[]"#),
        (#""to":[{"name":"","email":"answer@example.test"}]"#,#""to":[{"name":"","email":"answer@example.test"},{"name":"","email":"second@example.test"}]"#),
        (#""cc":[]"#,#""cc":[{"name":"","email":"copy@example.test"}]"#),
        ("answer@example.test","owner+alias@example.test"),
        ("Re: Field notes","Fwd: Field notes"),
        ("<notes@example.test>","<other@example.test>")] {
        #expect(throws:(any Error).self) {
            try Composition.Candidate.parse(bytes(singleReplyDC.replacingOccurrences(of:old,with:new)),source:inbound,
                                            mode:.reply,quote:true,pins:[],own:["owner@example.test"])
        }
    }
}

private actor DCServer {
    let host: String
    init(host: String = "composition.synthetic.example") { self.host = host }

    var signedIn = false
    // A relaunched ephemeral client has no cookie. Preserve server receipts.
    func newClient() { signedIn = false }
    var mode = "success"
    var posts = 0
    var previews = 0
    var checks = 0
    var receipt: String?
    var hold: CheckedContinuation<Void, Never>?
    func set(_ value: String) { mode = value }
    func release() { hold?.resume(); hold = nil }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        let method = request.httpMethod
        #expect(url.host == host)
        func result(_ body: String, _ status: Int = 200) -> PREPasswordSession.Reply {
            .init(status: status, body: bytes(body))
        }
        if url.path == "/api/workspace/session" {
            if method == "POST" { signedIn = true }
            if method == "DELETE" { signedIn = false }
            return result(#"{"ok":true,"data":{"authenticated":\#(signedIn),"authMode":"local","authConfigured":true}}"#)
        }
        if url.path == "/api/workspace/mail-identities" {
            #expect(method == "GET")
            return result(dcDirectory)
        }
        if url.path == "/api/workspace/mailbox", url.query?.contains("identity=address") == true {
            #expect(method == "GET")
            return result(draftsDC)
        }
        if url.path == "/api/workspace/mailbox/metrics", url.query != nil { return result(dcMetrics) }
        let path = "/api/workspace/composition/v1"
        if !url.path.hasPrefix(path) {
            #expect(method == "GET")
            let demo = try BundledReadDemo.response(for: url, paginated: true)
            return .init(status: demo.status, body: demo.data)
        }
        #expect(request.value(forHTTPHeaderField:"Cache-Control") == "no-store")
        let rejection = #"{"ok":false,"error":{"code":"COMPOSITION_INVALID","message":"草稿字段或选择参数无效。"},"requestId":"fixture"}"#
        if method == "GET" {
            checks += 1
            #expect(url.query == "entityKind=draft&folder=drafts&id=draft-1")
            let value = try #require(receipt)
            for key in ["X-Composition-Operation-Id","X-Composition-Request-SHA256"] {
                let header = try #require(request.value(forHTTPHeaderField:key))
                #expect(value.contains(header))
            }
            if mode == "missing" { return result("",404) }
            if mode == "expired" { return result("",410) }
            if mode == "badlookup" { return result(rejection,400) }
            return result(value)
        }
        #expect(request.value(forHTTPHeaderField:"Origin") == "https://" + host)
        let data = try #require(request.httpBody)
        let fields = try checkedWireObject(data)
        if url.path == path + "/selection" {
            #expect(method == "POST" && Set(fields.keys) == ["ownerUserId","target"])
            previews += 1
            if mode == "legacy" { return result("",503) }
            if mode == "stale" && previews > 1 {
                return result(draftSelectionDC.replacingOccurrences(of:"5c2744c8",with:"00000000"))
            }
            return result(draftSelectionDC)
        }
        #expect(method == "PATCH" && url.path == path && url.query == nil)
        posts += 1
        let patch = try #require(fields["patch"] as? [String:Any])
        #expect(Set(patch.keys) == ["to"])
        let op = try #require(fields["operationId"] as? String)
        let proof = CompositionProof(data,draft:try selection(),operation:op,changesBody:false)
        let value = receiptDC.replacingOccurrences(of:"1798300383.f469f365-9060-411c-aef7-c4330a5961a2",with:op)
            .replacingOccurrences(of:"1798386783",with:String(proof.expires))
            .replacingOccurrences(of:"9561b57fd144fad6b6b4d8379bf6e51d0528011a1de1025def90d4c59a1e6e8d",with:proof.hash)
        receipt = value
        switch mode {
        case "invalid": return result(rejection,400)
        case "malformed": return result(rejection.replacingOccurrences(of:"\"ok\":false",with:"\"ok\":false,\"ok\":false"),400)
        case "conflict": return result(conflictDC,409)
        case "loss": throw URLError(.timedOut)
        case "late": await withCheckedContinuation { hold = $0 }
        case "401": return result("",401)
        default: break
        }
        return result(value)
    }
}

@Test @MainActor func compositionConsentRacesAndHistoricalReceipt() async throws {
    for mode in ["success","legacy","stale","invalid","conflict","malformed","loss","late","401","expired"] {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = DCServer()
        await server.set(mode == "expired" ? "loss" : mode)
        let origin = try SelfHostedOrigin("https://composition.synthetic.example")
        func open() async throws -> SelfHostedInbox {
            await server.newClient()
            let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
            let model = SelfHostedInbox(origin:origin,session:session)
            model.compositionRoot = root
            await model.signIn(username:"fixture",password:"synthetic-only")
            #expect(!model.mailboxEditsEnabled)
            return model
        }
        let model = try await open()
        await model.showCountIdentities()
        let address = try #require(model.identityCounts.options.first { $0.kind == .address })
        await model.showCounts(for:address)
        await model.showIdentityMail(.drafts)
        let row = try #require(model.identityCounts.mail?.rows.first)
        await model.openComposition(row)
        #expect(await server.previews == 0)
        model.setMailboxEditsEnabled(true)
        await model.openComposition(row)
        if mode == "legacy" {
            #expect(model.composition.state == .unavailable)
            #expect(await server.posts == 0)
            continue
        }
        let draft = try #require(model.composition.selection)
        var edit = Composition.Edit(draft)
        edit.to = [.init(email:"hidden@example.test")]
        #expect(model.reviewComposition(edit,stamp:model.composition.stamp))
        let old = try #require(model.composition.review?.id)
        model.cancelCompositionReview()
        #expect(model.reviewComposition(edit,stamp:model.composition.stamp))
        await model.confirmComposition(old)
        #expect(await server.posts == 0)
        let id = try #require(model.composition.review?.id)
        let save = Task { await model.confirmComposition(id) }
        if mode == "late" {
            for _ in 0..<500 {
                if await server.hold != nil { break }
                try await Task.sleep(for:.milliseconds(4))
            }
            try #require(await server.hold != nil)
            model.setMailboxEditsEnabled(false)
            await server.release()
        }
        await save.value
        await model.confirmComposition(id)
        #expect(await server.posts == (mode == "stale" ? 0 : 1))
        let ledger = try OperationLedger<CompositionProof>(origin:origin.url,owner:"owner",root:root)
        switch mode {
        case "success": #expect(model.composition.state == .confirmed)
        case "stale": #expect(model.composition.state == .unavailable)
        case "conflict": #expect(model.composition.state == .changed)
        case "invalid": #expect(model.composition.state == .editing && model.composition.rejected)
        default:
            #expect(try ledger.load() != nil)
            if mode == "late" || mode == "401" { #expect(model.composition.state == .idle) }
            else { #expect(model.composition.state == .unknown) }
            let next = try await open()
            for response in ["missing","badlookup",mode == "expired" ? "expired" : "success"] {
                await server.set(response)
                await next.lookupComposition()
                #expect(next.composition.pendingID == "draft-1")
                if response == "success" { #expect(next.composition.state == .confirmed) }
                else {
                    #expect(next.composition.state == (response == "expired" ? .expired : .unknown))
                    #expect(try ledger.load() != nil)
                }
            }
            #expect(await server.posts == 1)
            #expect(await server.checks == 3)
        }
        #expect(try (ledger.load() != nil) == (mode == "expired"))
    }
}

private let newSenders = #"{"ok":true,"data":{"version":1,"ownerUserId":"owner","senders":[{"addressId":"addr","domainId":"domain","name":"Owner","email":"owner@example.test","revision":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]},"requestId":"fixture"}"#

private actor NewServer {
    let base: DCServer
    init(host: String = "composition.synthetic.example") { base = DCServer(host:host) }

    var posts = 0, lookups = 0
    var mode = "ok"
    var result = ""
    var hold: CheckedContinuation<Void,Never>?
    func resume() { hold?.resume(); hold = nil }
    func set(_ name: String) { mode = name }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        let path = "/api/workspace/composition/v1/create"
        if url.path == "/api/workspace/composition/v1/selection" {
            let input = try checkedWireObject(try #require(request.httpBody))
            let target = try #require(input["target"] as? [String:String])
            let wire = try checkedWireObject(bytes(result))
            let data = try #require(wire["data"] as? [String:Any])
            let operation = try #require(data["operation"] as? [String:Any])
            let date = try #require(operation["updatedAt"] as? String)
            #expect(target["addressId"] == "addr" && target["domainId"] == "domain")
            #expect(target["id"] == "c9f134cd-1329-4166-8819-1ca5a0b90560")
            let selected = draftSelectionDC.replacingOccurrences(of:"draft-1",with:target["id"] ?? "")
                .replacingOccurrences(of:"2026-08-19T00:00:00Z",with:date)
                .replacingOccurrences(of:"Draft",with:mode == "changed" ? "Changed" : "Sample title")
            return .init(status:200,body:bytes(selected))
        }
        guard url.path.hasPrefix(path) else { return try await base.reply(request) }
        #expect(url.query == nil)
        #expect(url.host == base.host)
        #expect(request.value(forHTTPHeaderField:"Cache-Control") == "no-store")
        if url.path == path + "/senders" {
            #expect(request.httpMethod == "GET")
            if mode == "legacy" { return .init(status:503,body:Data()) }
            let value = mode == "stale" ? newSenders.replacingOccurrences(of:"aaaa",with:"bbbb") : newSenders
            return .init(status:200,body:bytes(value))
        }
        #expect(url.path == path)
        if request.httpMethod == "POST" {
            posts += 1
            #expect(request.value(forHTTPHeaderField:"Origin") == "https://" + base.host)
            #expect(request.value(forHTTPHeaderField:"Content-Type") == "application/json")
            #expect(request.value(forHTTPHeaderField:"X-Composition-Operation-Id") == nil)
            let body = try #require(request.httpBody)
            let row = try checkedWireObject(body)
            #expect(Set(row.keys) == ["ownerUserId","operationId","from","to","cc","bcc","subject","body"])
            let id = try #require(row["operationId"] as? String)
            let sum = SHA256.hash(data:body).map { String(format:"%02x",$0) }.joined()
            let issued = try #require(Int(id.prefix(10)))
            let format = ISO8601DateFormatter()
            format.formatOptions.insert(.withFractionalSeconds)
            let now = format.string(from:Date())
            result = #"{"ok":true,"requestId":"fixture","data":{"operation":{"version":1,"ownerUserId":"owner","action":"create","outcome":"committed","entityKind":"draft","folder":"drafts","operationId":"\#(id)","requestSha256":"\#(sum)","id":"c9f134cd-1329-4166-8819-1ca5a0b90560","updatedAt":"\#(now)","attachmentRevision":0,"bodyRevision":null,"expiresAt":\#(issued+86400)}}}"#
            if mode == "loss" { throw URLError(.timedOut) }
            if mode == "late" { await withCheckedContinuation { hold = $0 } }
        } else {
            lookups += 1
            #expect(request.httpMethod == "GET")
            #expect(request.httpBody == nil)
            for header in ["X-Composition-Operation-Id","X-Composition-Request-SHA256"] {
                let value = try #require(request.value(forHTTPHeaderField:header))
                #expect(result.contains(value))
            }
        }
        if let status = Int(mode) { return .init(status:status,body:Data()) }
        let bad = ["duplicate":(#""version":1"#,#""version":1,"version":1"#),
                   "owner":(#""owner""#,#""foreign""#),"digest":(#""requestSha256":""#,#""requestSha256":"a"#),
                   "wrong":("drafts","sent"),"extra":(#""bodyRevision":null"#,#""bodyRevision":null,"bcc":[] "#),
                   "id":("c9f134cd","bad"),"revision":(#""attachmentRevision":0"#,#""attachmentRevision":1"#)]
        if let change = bad[mode] {
            return .init(status:200,body:bytes(result.replacingOccurrences(of:change.0,with:change.1)))
        }
        return .init(status:200,body:bytes(result))
    }
}

@Test func newDraftExactBytesAndLimits() throws {
    let directory = try VerifiedCollection.Directory(bytes(dcDirectory))
    var state = DraftCreation()
    state.owner = "owner"
    state.senders = try DraftCreation.choices(bytes(newSenders),directory:directory)
    var form = DraftCreation.Fields()
    #expect(throws: (any Error).self) { try state.freeze(form) }
    form.senderID = "addr"
    let empty = try checkedWireObject(state.freeze(form).bytes)
    #expect(empty["body"] as? String == "")
    #expect((empty["to"] as? [String])?.count == 0)
    form.subject = "  A  "
    form.body = "  合成\n  "
    form.bcc = [.init(email:"HIDDEN@example.test")]
    let snapshot = try state.freeze(form)
    let row = try checkedWireObject(snapshot.bytes)
    #expect(row["subject"] as? String == form.subject)
    #expect(row["body"] as? String == form.body)
    #expect(snapshot.fields.bcc.first?.email == "hidden@example.test")
    form.to = [.init(email:"hidden@example.test")]
    #expect(throws: (any Error).self) { try state.freeze(form) }
    form.to = (0..<50).map { .init(email:"a\($0)@example.test") }
    #expect(throws: (any Error).self) { try state.freeze(form) }
    form.to = []
    form.body = String(repeating:"a",count:1_048_577)
    #expect(throws: (any Error).self) { try state.freeze(form) }
    for bad in [newSenders.replacingOccurrences(of:"domain\"",with:"other\""),
                newSenders.replacingOccurrences(of:"addr\"",with:"other\""),
                newSenders.replacingOccurrences(of:"\"version\":1",with:"\"version\":1,\"version\":1")] {
        #expect(throws: (any Error).self) { try DraftCreation.choices(bytes(bad),directory:directory) }
    }
    for bad in [String(newSenders.dropLast())+",}",
                newSenders.replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#),
                newSenders.replacingOccurrences(of:#""addressId":"addr""#,with:#""addressId":"\ufeffaddr""#),
                newSenders.replacingOccurrences(of:#""name":"Owner""#,with:#""name":"\ufeffOwner""#),
                newSenders.replacingOccurrences(of:#""email":"owner@example.test""#,with:#""email":"\ufeffowner@example.test""#)] {
        #expect(throws:(any Error).self) { try DraftCreation.choices(bytes(bad),directory:directory) }
    }
}

@Test @MainActor func newDraftReceiptLifecycle() async throws {
    for mode in ["ok","loss","late","stale","legacy","401","409","503","duplicate"] {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let server = NewServer()
        let origin = try SelfHostedOrigin("https://composition.synthetic.example")
        let ledger = try OperationLedger<CreateProof>(origin:origin.url,owner:"owner",root:root)
        func start() async throws -> SelfHostedInbox {
            await server.base.newClient()
            let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
            let model = SelfHostedInbox(origin:origin,session:session)
            model.compositionRoot = root
            await model.signIn(username:"fixture",password:"synthetic-only")
            await model.openCreation()
            #expect(model.creation.phase == .idle)
            model.setMailboxEditsEnabled(true)
            await model.openCreation()
            return model
        }
        if mode == "legacy" { await server.set(mode) }
        let model = try await start()
        if mode == "legacy" {
            #expect(model.creation.phase == .unavailable)
            #expect(await server.posts == 0)
            continue
        }
        var fields = DraftCreation.Fields()
        fields.senderID = "addr"
        fields.bcc = [.init(email:"invisible@example.test")]
        fields.subject = "Sample title"
        fields.body = "private fixture"
        #expect(model.reviewCreation(fields))
        let window = model.creation.windowID
        let frozen = try #require(model.creation.review)
        fields.body = "later edit"
        #expect(frozen.fields.body == "private fixture")
        let other = try await start()
        #expect(other.reviewCreation(fields))
        let stale = try #require(other.creation.review)
        await server.set(mode)
        if mode == "late" {
            let task = Task { await model.confirmCreation(frozen.id) }
            for _ in 0..<200 where await server.hold == nil { try await Task.sleep(for:.milliseconds(5)) }
            #expect(await server.hold != nil)
            model.setMailboxEditsEnabled(false)
            await server.resume()
            await task.value
            #expect(model.creation.phase == .idle)
        } else {
            await model.confirmCreation(frozen.id)
        }
        await model.confirmCreation(frozen.id)
        await other.confirmCreation(stale.id)
        if mode == "stale" {
            #expect(await server.posts == 0)
            #expect(try ledger.load() == nil)
            continue
        }
        #expect(await server.posts == 1)
        if mode == "ok" {
            await model.checkCreatedVersion()
            #expect(model.creation.currentVersion == true)
            await server.set("changed")
            await model.checkCreatedVersion()
            #expect(model.creation.currentVersion == false)
            model.suspendCreation()
            #expect(model.creation.phase == .committed)
            #expect(try ledger.load() == nil)
            continue
        }
        #expect(other.creation.phase == .blocked)
        await other.lookupCreation()
        #expect(await server.lookups == 0)
        #expect(other.creation.receiptID == nil)
        await other.openCreation()
        #expect(other.creation.phase == .unknown)
        model.closeCreation(windowID:window)
        #expect(model.creation.review == nil)
        #expect(model.creation.originalSubject.isEmpty)
        #expect(model.creation.windowID != window)
        let proof = try #require(try ledger.load())
        #expect(proof == frozen.proof)
        let marker = try checkedWireObject(JSONEncoder().encode(proof))
        #expect(Set(marker.keys) == ["operation","hash"])
        let foreign = try OperationLedger<CreateProof>(origin:origin.url,owner:"other",root:root)
        #expect(try foreign.load() == nil)
        let restarted = try await start()
        #expect(restarted.creation.phase == .unknown)
        #expect(!restarted.reviewCreation(fields))
        #expect(await server.lookups == 0)
        for error in ["404","409","410","503","duplicate","owner","digest","wrong","extra","id","revision"] {
            await server.set(error)
            await restarted.lookupCreation()
            #expect(restarted.creation.phase == .unknown)
            #expect(try ledger.load() == proof)
        }
        await server.set("ok")
        await restarted.lookupCreation()
        #expect(restarted.creation.phase == .priorCommitted)
        await other.lookupCreation()
        #expect(other.creation.phase == .blocked)
        await other.openCreation()
        #expect(other.creation.phase == .editing)
        #expect(other.reviewCreation(fields))
        #expect(other.creation.review?.fields.body == "later edit")
        let prior = other.creation.windowID
        other.closeCreation(windowID:prior)
        #expect(other.creation.review == nil)
        await other.openCreation()
        #expect(other.reviewCreation(fields))
        other.closeCreation(windowID:prior)
        #expect(other.creation.review?.fields.body == "later edit")
        #expect(try ledger.load() == nil)
        #expect(await server.posts == 1)
    }
}

@Test func sourceDraftFramingVector() throws {
    let from = Composition.Identity(addressId:"a",domainId:"d",name:"阿/达",email:"a@example.test",
                                    canSend:true,canReceive:true)
    let target = Organization.Target(entityKind:"inbound",id:"email:m",folder:"inbox",addressId:"a",domainId:"d")
    let draft = Composition.Candidate(from:from,to:[.init(name:"🙂",email:"t@example.test")],cc:[],
        subject:"Re: e\u{301}",body:"\n\n> A/B\r\n> 中文",inReplyTo:nil,references:nil,attachments:[])
    let data = Composition.SourceReview.framed(owner:"u",target:target,revision:String(repeating:"0",count:64),
                                              mode:.replyAll,quote:true,draft:draft)
    #expect(data.count == 242)
    var frameCount = 0, rest = data[...]
    while !rest.isEmpty {
        let end = try #require(rest.firstIndex(of:58))
        let width = String(decoding:rest[..<end],as:UTF8.self)
        let count = try #require(width == "-" ? 0 : Int(width))
        rest = rest[(end+1)...]
        try #require(rest.count >= count)
        rest = rest.dropFirst(count)
        frameCount += 1
    }
    #expect(frameCount == 25)
    #expect(CreateProof.sum(data) == "81b83151e2f536d2e6487560b2f9ea101a89527fdf36902444a84ee55ad95433")
    // Same vector independently verified against the new Web contract:
    // only the mode literal changes from replyAll to reply.
    let single = Composition.SourceReview.framed(owner:"u",target:target,revision:String(repeating:"0",count:64),
                                                mode:.reply,quote:true,draft:draft)
    #expect(single.count == 239)
    #expect(CreateProof.sum(single) == "80240150208c89b3e7b26868cbedee7409c99c54fb3adbe00495a13bdac72f95")
    var historical = draft
    historical.historicalProof = historicalProofDC
    let history = Composition.SourceReview.framed(owner:"u",target:target,revision:String(repeating:"0",count:64),
                                                mode:.reply,quote:true,draft:historical)
    #expect(CreateProof.sum(history) == "e2e6b2aeba0f39743492639d4d3a0b95659e54df44b049a8001c622fcbe47268")

}

@Test @MainActor func swipeCompositionRequiresCurrentVerifiedIdentityAndNoEditor() async throws {
    let server = SourceServer()
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let origin = try SelfHostedOrigin("https://source.synthetic.example")
    let session = try PREPasswordSession(origin: origin.url) { try await server.reply($0) }
    let model = SelfHostedInbox(origin: origin, session: session)
    model.compositionRoot = root
    await model.signIn(username: "fixture", password: "synthetic-only")
    await model.showCountIdentities()
    let address = try #require(model.identityCounts.options.first { $0.kind == .address })
    await model.showCounts(for: address)
    await model.showIdentityMail(.inbox)
    let page = try #require(model.identityCounts.mail)
    let source = try #require(page.rows.first)
    #expect(source.canCompose && !source.isDraft)
    #expect(!model.canStartSwipeComposition(source))
    model.setMailboxEditsEnabled(true)
    #expect(model.canStartSwipeComposition(source))
    #expect(await server.selections == 0)
    let firstGrant = model.mailboxSwipeConsentToken
    await model.openComposition(source, swipeConsent: firstGrant)
    #expect(model.composition.state == .source)
    #expect(!model.canStartSwipeComposition(source))
    #expect(await server.selections == 1)
    model.closeComposition(windowID: model.composition.windowID)
    #expect(model.canStartSwipeComposition(source))
    await model.reviseIdentityMail(page, .reload)
    let newSource = try #require(model.identityCounts.mail?.rows.first)
    #expect(!model.canStartSwipeComposition(source))
    #expect(model.canStartSwipeComposition(newSource))
    let oldGrant = model.mailboxSwipeConsentToken
    model.setMailboxEditsEnabled(false)
    #expect(!model.canStartSwipeComposition(newSource))
    await model.openComposition(newSource, swipeConsent: oldGrant)
    model.setMailboxEditsEnabled(true)
    #expect(model.canStartSwipeComposition(newSource))
    await model.openComposition(newSource, swipeConsent: oldGrant)
    #expect(model.composition.state == .idle)
    #expect(await server.selections == 1)
    #expect(await server.posts == 0)
}

private actor SourceServer {
    // Separate independent tests by origin. Both routes within this test must
    // share the same origin, Owner and cross-window creation epoch.
    let regular: NewServer
    init(host: String = "source.synthetic.example") { regular = NewServer(host:host) }
    var mode = ""
    var posts = 0, checks = 0, previews = 0, selections = 0, availabilityChecks = 0
    var historicalChecks = 0, historicalPreviews = 0
    var readerCase: String?
    func useReader(_ value: String) { readerCase = value }
    var capability = "404"
    func setCapability(_ value: String) { capability = value }
    var receipt: String?
    var hold: CheckedContinuation<Void,Never>?
    func resume() { hold?.resume(); hold = nil }
    func set(_ name: String) { mode = name }
    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        let path = "/api/workspace/composition/v1"
        func ok(_ wire: String) -> PREPasswordSession.Reply { .init(status:200,body:bytes(wire)) }
        if url.path == "/api/workspace/mailbox", url.query?.contains("identity=address") == true {
            #expect(request.httpMethod == "GET")
            return ok(mode == "historyNoParent" ? inboxDC.replacingOccurrences(of:#""messageId":"<notes@example.test>""#,with:#""messageId":null"#) : inboxDC)
        }
        if let readerCase {
            if url.path == "/api/workspace/mailbox", url.query?.contains("identity=address") != true,
               url.query?.contains("folder=inbox") == true {
                var wire = ordinaryInboxDC
                if readerCase == "legacy" { wire = wire.replacingOccurrences(of:#", "ownerUserId":"owner""#,with:"") }
                if readerCase == "legacy" { wire = wire.replacingOccurrences(of:#""ownerUserId":"owner","#,with:"") }
                if readerCase == "badSummaryBOM" { wire = wire.replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#) }
                if readerCase == "badSummaryComma" { wire = String(wire.dropLast()) + ",}" }
                return ok(wire)
            }
            if url.path == "/api/workspace/messages/email:mail-1/detail" {
                var detail = ordinaryDetailDC
                if readerCase == "wrongRecipient" { detail = detail.replacingOccurrences(of:"owner@example.test",with:"other@example.test") }
                if readerCase == "wrongMessageID" { detail = detail.replacingOccurrences(of:"notes@example.test",with:"different@example.test") }
                if readerCase == "wrongDate" { detail = detail.replacingOccurrences(of:"2026-08-20",with:"2026-08-21") }
                if readerCase == "badDetailBOM" { detail = detail.replacingOccurrences(of:#""recipientAddressId":"addr""#,with:#""recipientAddressId":"\ufeffaddr""#) }
                return ok(detail)
            }
        }
        if url.path == "/api/workspace/mail-identities", mode == "aliases" {
            return ok(dcDirectory.replacingOccurrences(of:#""addresses":["#,with:
                #""addresses":[{"id":"copy","email":"copy@example.test","domain_id":"domain","owner_user_id":"owner","receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":null},"#))
        }
        if url.path == path + "/create", let receipt {
            checks += 1
            #expect(request.httpMethod == "GET" && url.query == nil && request.httpBody == nil)
            for header in ["X-Composition-Operation-Id","X-Composition-Request-SHA256"] {
                let value = try #require(request.value(forHTTPHeaderField:header))
                #expect(receipt.contains(value))
            }
            if let status = Int(mode) { return .init(status:status,body:Data()) }
            return ok(receipt)
        }
        if !["/selection","/preview","/create/from-source","/reply/availability","/reply/historical/availability","/reply/historical/preview"].contains(where:{ url.path == path + $0 }) {
            return try await regular.reply(request)
        }
        #expect(request.httpMethod == "POST" && url.host == regular.base.host && url.query == nil)
        #expect(request.value(forHTTPHeaderField:"Origin") == "https://" + regular.base.host)
        #expect(request.value(forHTTPHeaderField:"Cache-Control") == "no-store")
        #expect(request.value(forHTTPHeaderField:"X-Composition-Operation-Id") == nil)
        #expect(request.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == nil)
        let data = try #require(request.httpBody)
        let fields = try checkedWireObject(data)
        let target = try #require(fields["target"] as? [String:String])
        if target["entityKind"] == "draft" {
            #expect(url.path == path + "/selection" && target["id"] == "c9f134cd-1329-4166-8819-1ca5a0b90560")
            let operation = try #require((checkedWireObject(bytes(receipt ?? ""))["data"] as? [String:Any])?["operation"] as? [String:Any])
            let date = try #require(operation["updatedAt"] as? String)
            return ok(draftSelectionDC.replacingOccurrences(of:"draft-1",with:target["id"]!)
                .replacingOccurrences(of:"2026-08-19T00:00:00Z",with:date)
                .replacingOccurrences(of:"Draft",with:mode == "changed" ? "Other" : "Re: Field notes"))
        }
        #expect(target == ["entityKind":"inbound","id":"email:mail-1","addressId":"addr","domainId":"domain","folder":"inbox"])
        #expect(fields["ownerUserId"] as? String == "owner")
        if url.path == path + "/selection" {
            selections += 1
            if mode == "stale" { return ok(inboxSelectionDC.replacingOccurrences(of:"3fa385c1",with:"aaaaaaaa")) }
            if mode == "badSelectionRaw" { return ok(inboxSelectionDC.replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#)) }
            if mode == "archive" { return ok(inboxSelectionDC.replacingOccurrences(of:#""archivedAt":null"#,with:#""archivedAt":"2026-09-01T00:00:00Z""#)) }
            return ok(inboxSelectionDC)
        }
        if url.path == path + "/reply/availability" {
            availabilityChecks += 1
            #expect(Set(fields.keys) == ["ownerUserId","target","revision"])
            #expect(fields["revision"] as? String == "3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6")
            #expect(request.value(forHTTPHeaderField:"Content-Type") == "application/json")
            if capability.hasPrefix("history") { return .init(status:409,body:bytes(conflictDC)) }
            if let code = Int(capability) { return .init(status:code,body:Data()) }
            if capability == "invalid" { return ok(singleReplyAvailabilityDC.replacingOccurrences(of:"3fa385c1",with:"aaaaaaaa")) }
            if capability == "escapedBOM" { return ok(singleReplyAvailabilityDC.replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#)) }
            if capability == "late" { await withCheckedContinuation { hold = $0 } }
            return ok(singleReplyAvailabilityDC)
        }
        if url.path == path + "/reply/historical/availability" {
            historicalChecks += 1
            #expect(Set(fields.keys) == ["ownerUserId","target","revision"])
            guard capability.hasPrefix("history") && capability != "historyDenied" else { return .init(status:409,body:bytes(conflictDC)) }
            return ok(capability == "historyBad" ? historicalAvailabilityDC.replacingOccurrences(of:#""verificationRequired":true"#,with:#""verificationRequired":1"#) : historicalAvailabilityDC)
        }
        let forward = fields["mode"] as? String == "forward"
        let single = fields["mode"] as? String == "reply"
        let include = try #require(fields["includeText"] as? Bool)
        #expect(single || include)
        #expect((fields["attachments"] as? [String])?.isEmpty == true)
        if url.path == path + "/preview" || url.path == path + "/reply/historical/preview" {
            let historical = url.path.hasSuffix("/historical/preview")
            if historical { historicalPreviews += 1; #expect(single) } else { previews += 1 }
            if single {
                var wire = historical ? historicalReplyDC : singleReplyDC
                if historical && mode == "historyNoParent" {
                    wire = wire.replacingOccurrences(of:#""inReplyTo":"<notes@example.test>","references":"<notes@example.test>""#,with:#""inReplyTo":null,"references":null"#)
                }
                if historical && mode == "changedProof" { wire = wire.replacingOccurrences(of:historicalProofDC,with:String(repeating:"cd",count:32)) }
                if historical && mode == "badProof" { wire = wire.replacingOccurrences(of:historicalProofDC,with:historicalProofDC.uppercased()) }
                if mode == "singleRecipientBOM" { wire = wire.replacingOccurrences(of:"answer@example.test",with:#"\ufeffanswer@example.test"#) }
                if mode == "singleRecipientChanged" { wire = wire.replacingOccurrences(of:"answer@example.test",with:"wrong@example.test") }
                if mode == "singleWithCopy" { wire = wire.replacingOccurrences(of:#""cc":[]"#,with:#""cc":[{"name":"","email":"copy@example.test"}]"#) }
                if !include { wire = wire.replacingOccurrences(of:#""includeText":true"#,with:#""includeText":false"#)
                    .replacingOccurrences(of:#""body":"\n\n> Sample body""#,with:#""body":"""#) }
                return ok(wire)
            }
            if mode == "changed" { return ok(inboxreplyAllDC.replacingOccurrences(of:"Sample body",with:"Different body")) }
            return ok(forward ? inboxforwardDC : inboxreplyAllDC)
        }
        posts += 1
        #expect(data.count <= 8192 && !data.starts(with:[0xef,0xbb,0xbf]))
        let isHistorical = fields["historicalProof"] != nil
        let allowed: Set<String> = ["ownerUserId","operationId","target","revision","mode","includeText","candidateDigest","attachments"]
        #expect(Set(fields.keys) == (isHistorical ? allowed.union(["historicalProof"]) : allowed))
        let id = try #require(fields["operationId"] as? String)
        let issued = try #require(Int(id.prefix(10)))
        let sum = CreateProof.sum(data)
        #expect(fields["candidateDigest"] as? String != sum)
        if single {
            // Independent Python UTF-8 length-framing vectors, not a digest of
            // the client model or request. The mode is literally "reply".
            if isHistorical {
                #expect(fields["historicalProof"] as? String == historicalProofDC)
                if mode == "historyNoParent" {
                    // Independent 26-frame Python SHA256 with both thread fields null.
                    #expect(fields["candidateDigest"] as? String == (include
                        ? "5e0868a71a77a418fb84da1820d24cf035c40e5f1c1fcb1d5604c7b9b56aa1a0" : "dc6c0ef7ba731998e6e967d217ca1ac458cd06e03033e3e064fc9f9421a765cd"))
                } else {
                    #expect(fields["candidateDigest"] as? String == (include
                        ? "444aac007afc3fc7fcbcd1a231fd059dcf36d6efb005465bccfaa2d91ce0043b" : "0b4be25608959d99d63e4c31a831b38b47e82c54dbe16423beb3b642ec449d8b"))
                }
            } else {
                #expect(fields["candidateDigest"] as? String == (include
                    ? "53d3c4aba77849416901661b722630bab642611875a6de715a7a1716fcc8c3db" : "01ea853dc47174171affaa511959fb2b40497f6bbd2a9364509a81ed3fff1a0f"))
            }
        }
        let format = ISO8601DateFormatter()
        format.formatOptions.insert(.withFractionalSeconds)
        let now = format.string(from:Date())
        let wire = #"{"ok":true,"requestId":"fixture","data":{"operation":{"version":1,"ownerUserId":"owner","action":"create","outcome":"committed","entityKind":"draft","folder":"drafts","operationId":"\#(id)","requestSha256":"\#(sum)","id":"c9f134cd-1329-4166-8819-1ca5a0b90560","updatedAt":"\#(now)","attachmentRevision":0,"bodyRevision":null,"expiresAt":\#(issued+86400)}}}"#
        receipt = wire
        if mode == "loss" { throw URLError(.timedOut) }
        if mode == "receiptBOM" { return ok(wire.replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#)) }
        if mode == "late" { await withCheckedContinuation { hold = $0 } }
        if mode == "wrong" { return ok(wire.replacingOccurrences(of:sum,with:String(repeating:"0",count:64))) }
        if let status = Int(mode) { return .init(status:status,body:Data()) }
        return ok(wire)
    }
}


@Test @MainActor func singleReplyCapabilityAndDraftClosureFailClosed() async throws {
    for mode in ["success","withoutQuote","readOnly","404","409","503","401","invalid","escapedBOM","invalidSource","lostCapabilityBeforePreview",
                 "lostCapabilityBeforeSave","staleBeforeSave","copyInPreview","BOMInPreview","changedRecipientBeforeSave","revokeDuringCheck","expiredConsent","loss","receiptBOM"] {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let server = SourceServer(host:"single-reply.synthetic.example")
        await server.setCapability(["404","409","503","401","invalid","escapedBOM"].contains(mode) ? mode : "ok")
        if mode == "invalidSource" { await server.set("badSelectionRaw") }
        let origin = try SelfHostedOrigin("https://single-reply.synthetic.example")
        let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin:origin,session:session)
        model.compositionRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only")
        if mode != "readOnly" { model.setMailboxEditsEnabled(true) }
        await model.showCountIdentities()
        let option = try #require(model.identityCounts.options.first { $0.kind == .address })
        await model.showCounts(for:option)
        await model.showIdentityMail(.inbox)
        let row = try #require(model.identityCounts.mail?.rows.first)
        await model.openComposition(row)
        let stamp = model.composition.stamp
        let ledger = try OperationLedger<CreateProof>(origin:origin.url,owner:"owner",root:root)
        #expect(await server.posts == 0)
        if mode == "401" {
            #expect(model.composition.state == .idle)
            #expect(!model.mailboxEditsEnabled)
            #expect(await server.availabilityChecks == 1)
            continue
        }
        #expect(model.composition.state == .source)
        if ["404","409","503","invalid","escapedBOM","readOnly","invalidSource"].contains(mode) {
            #expect(!model.canPrepareSingleReply(stamp:stamp))
            await model.previewComposition(.reply,quote:true,files:[],stamp:stamp)
            #expect(await server.previews == 0)
            #expect(await server.posts == 0)
            #expect(await server.availabilityChecks == (["readOnly","invalidSource"].contains(mode) ? 0 : 1))
            // Optional capability failure cannot break the old independent modes.
            await model.previewComposition(.replyAll,quote:true,files:[],stamp:stamp)
            #expect(model.composition.state == .candidate)
            #expect(model.composition.candidate?.cc.map(\.email) == ["copy@example.test"])
            #expect(try ledger.load() == nil)
            continue
        }
        #expect(model.canPrepareSingleReply(stamp:stamp))
        if mode == "expiredConsent" {
            model.setMailboxEditsEnabled(false)
            model.setMailboxEditsEnabled(true)
            await model.previewComposition(.reply,quote:true,files:[],stamp:stamp)
            #expect(await server.previews == 0)
            #expect(await server.posts == 0)
            #expect(model.composition.state == .idle)
            continue
        }
        if mode == "lostCapabilityBeforePreview" { await server.setCapability("409") }
        if mode == "copyInPreview" { await server.set("singleWithCopy") }
        if mode == "BOMInPreview" { await server.set("singleRecipientBOM") }
        if mode == "revokeDuringCheck" {
            await server.setCapability("late")
            let task = Task { await model.previewComposition(.reply,quote:true,files:[],stamp:stamp) }
            for _ in 0..<200 where await server.hold == nil { try await Task.sleep(for:.milliseconds(5)) }
            try #require(await server.hold != nil)
            model.setMailboxEditsEnabled(false)
            await server.resume()
            await task.value
            #expect(model.composition.state == .idle)
            #expect(await server.previews == 0)
            #expect(await server.posts == 0)
            continue
        }
        await model.previewComposition(.reply,quote:mode != "withoutQuote",files:[],stamp:stamp)
        if ["lostCapabilityBeforePreview","copyInPreview","BOMInPreview"].contains(mode) {
            #expect(model.composition.state == .unavailable)
            #expect(model.composition.sourceReviewID == nil)
            #expect(await server.posts == 0)
            #expect(try ledger.load() == nil)
            continue
        }
        #expect(model.composition.state == .candidate)
        #expect(model.composition.candidate?.to.map(\.email) == ["answer@example.test"])
        #expect(model.composition.candidate?.cc.isEmpty == true)
        #expect(model.composition.candidate?.body == (mode == "withoutQuote" ? "" : "\n\n> Sample body"))
        #expect(await server.posts == 0)
        let review = try #require(model.composition.sourceReviewID)
        if mode == "lostCapabilityBeforeSave" { await server.setCapability("503") }
        if mode == "staleBeforeSave" { await server.set("stale") }
        if mode == "changedRecipientBeforeSave" { await server.set("singleRecipientChanged") }
        if ["loss","receiptBOM"].contains(mode) { await server.set(mode) }
        await model.confirmSourceDraft(review)
        await model.confirmSourceDraft(review)
        if ["lostCapabilityBeforeSave","staleBeforeSave","changedRecipientBeforeSave"].contains(mode) {
            #expect(await server.posts == 0)
            #expect(try ledger.load() == nil)
        } else {
            #expect(await server.posts == 1)
            #expect(await server.availabilityChecks == 3)
            #expect(await server.previews == 2)
            if ["loss","receiptBOM"].contains(mode) {
                #expect(model.creation.phase == .unknown)
                #expect(try ledger.load() != nil)
                await server.set("")
                await model.lookupCreation()
                #expect(model.creation.phase == .committed)
                #expect(await server.posts == 1)
                #expect(try ledger.load() == nil)
            } else {
                #expect(model.creation.phase == .committed)
                #expect(try ledger.load() == nil)
            }
        }
    }
}

@Test func historicalReplyStrictWireAndDigest() throws {
    let inbound = try selection(inboxDC,inboxSelectionDC,.inbox)
    #expect(Composition.ReplyAvailability.mayCheckHistorical(bytes(conflictDC)))
    for invalid in ["{}",String(conflictDC.dropLast())+",}",conflictDC.replacingOccurrences(of:"COMPOSITION_CONFLICT",with:"COMPOSITION_INVALID"),
                    conflictDC.replacingOccurrences(of:"COMPOSITION_CONFLICT",with:#"\ufeffCOMPOSITION_CONFLICT"#)] {
        #expect(!Composition.ReplyAvailability.mayCheckHistorical(bytes(invalid)))
    }
    #expect(try Composition.ReplyAvailability.parse(bytes(historicalAvailabilityDC),selection:inbound,historical:true).historical)
    for bad in [singleReplyAvailabilityDC,historicalAvailabilityDC.replacingOccurrences(of:"true}}",with:"1}}"),
                historicalAvailabilityDC.replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#),
                String(historicalAvailabilityDC.dropLast())+",}"] {
        #expect(throws:(any Error).self) { try Composition.ReplyAvailability.parse(bytes(bad),selection:inbound,historical:true) }
    }
    let parsed = try Composition.Candidate.parse(bytes(historicalReplyDC),source:inbound,mode:.reply,quote:true,pins:[],own:["owner@example.test"],historical:true)
    #expect(parsed.historicalProof == historicalProofDC)
    #expect(parsed.to.map(\.email) == ["answer@example.test"] && parsed.cc.isEmpty)
    #expect(throws:(any Error).self) { try Composition.Candidate.parse(bytes(historicalReplyDC),source:inbound,mode:.reply,quote:true,pins:[],own:[]) }
    for invalid in [singleReplyDC,historicalReplyDC.replacingOccurrences(of:historicalProofDC,with:historicalProofDC.uppercased()),
                    historicalReplyDC.replacingOccurrences(of:historicalProofDC,with:#"\ufeff"#+historicalProofDC),
                    historicalReplyDC.replacingOccurrences(of:"answer@example.test",with:"owner@example.test"),String(historicalReplyDC.dropLast())+",}"] {
        #expect(throws:(any Error).self) { try Composition.Candidate.parse(bytes(invalid),source:inbound,mode:.reply,quote:true,pins:[],own:["owner@example.test"],historical:true) }
    }
}

@Test @MainActor func ordinaryReaderSingleReplyAndHistoricalScope() async throws {
    for scenario in ["normal","history","historyDenied","historyBad","badProof","changedProof","manual","legacy","badSummaryBOM","badSummaryComma","wrongRecipient","wrongMessageID","wrongDate","badDetailBOM","readOnly","revoke","changedPage"] {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let host = "reader-reply.synthetic.example"
        let server = SourceServer(host:host)
        await server.useReader(scenario)
        await server.setCapability(scenario.hasPrefix("history") ? scenario : (["badProof","changedProof"].contains(scenario) ? "history" : scenario == "manual" ? "404" : "ok"))
        let origin = try SelfHostedOrigin("https://"+host)
        let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin:origin,session:session)
        model.compositionRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only")
        if scenario != "readOnly" { model.setMailboxEditsEnabled(true) }
        await model.open(messageID:"email:mail-1",in:.inbox)
        let page = try #require(model.reader?.fixtureTriagePageToken), grant = model.mailboxSwipeConsentToken
        #expect(await server.previews == 0); #expect(await server.historicalPreviews == 0); #expect(await server.posts == 0)
        let eligible = !["legacy","badSummaryBOM","badSummaryComma","wrongRecipient","wrongMessageID","wrongDate","badDetailBOM","readOnly"].contains(scenario)
        #expect(model.canStartReaderReply(rowID:"email:mail-1",page:page,grant:grant) == eligible)
        let window = model.composition.windowID
        await model.openReaderReply(rowID:"email:mail-1",page:page,grant:grant,windowID:window)
        if !eligible { #expect(await server.selections == 0); #expect(await server.posts == 0); continue }
        #expect(await server.previews == 0); #expect(await server.historicalPreviews == 0); #expect(await server.posts == 0)
        if ["historyDenied","historyBad","manual"].contains(scenario) {
            #expect(model.composition.state == .unavailable)
            #expect(await server.posts == 0)
            continue
        }
        #expect(model.composition.state == .source)
        let stamp = model.composition.stamp
        await model.previewComposition(.replyAll,quote:true,files:[],stamp:stamp)
        #expect(await server.previews == 0); #expect(await server.historicalPreviews == 0)
        if scenario == "badProof" { await server.set("badProof") }
        if scenario == "revoke" { model.setMailboxEditsEnabled(false); model.setMailboxEditsEnabled(true) }
        if scenario == "changedPage" { await model.open(messageID:"email:mail-1",in:.inbox) }
        await model.previewComposition(.reply,quote:true,files:[],stamp:stamp)
        if ["revoke","changedPage","badProof"].contains(scenario) {
            #expect(model.composition.sourceReviewID == nil && model.creation.phase == .idle)
            #expect(await server.posts == 0)
            continue
        }
        #expect(model.composition.state == .candidate)
        #expect(model.composition.candidate?.to.map(\.email) == ["answer@example.test"])
        #expect(await server.posts == 0)
        let review = try #require(model.composition.sourceReviewID)
        if scenario == "changedProof" { await server.set("changedProof") }
        await model.confirmSourceDraft(review)
        if scenario == "changedProof" { #expect(await server.posts == 0) }
        else {
            #expect(model.creation.phase == .committed)
            #expect(await server.posts == 1)
        }
        if scenario == "history" || scenario == "changedProof" {
            #expect(await server.availabilityChecks == 1); #expect(await server.historicalChecks == 3); #expect(await server.historicalPreviews == 2); #expect(await server.previews == 0)
        } else { #expect(await server.historicalChecks == 0); #expect(await server.historicalPreviews == 0) }
    }
}

// Independent synthetic readback after a one-shot creation. The initial
// values are captured from the accepted new request or the fixture server's
// own source preview, then independently echoed in a typed draft selection.
private actor UnifiedServer {
    let upstream: SourceServer
    let host: String
    init(host: String = "unified-compose.synthetic.example") { self.host = host; upstream = SourceServer(host:host) }
    let path = "/api/workspace/composition/v1"
    var initial: Data?
    var receipt: Data?
    var patchReceipt: Data?
    var draftRevision = "5c2744c84f93931242ce3aef413955f48c202c1d525a649c4168daafb89d7141"
    var createCount = 0, selectedCount = 0, patchCount = 0, patchLookups = 0
    var mutation = ""
    var hold: CheckedContinuation<Void,Never>?
    func set(_ value: String) { mutation = value }
    func release() { hold?.resume(); hold = nil }
    func configureSource(_ historical: Bool = false) async { await upstream.setCapability(historical ? "history" : "ok") }
    func newLoss(_ enabled: Bool) async { await upstream.regular.set(enabled ? "loss" : "ok") }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == host)
        func wire(_ value: [String:Any]) throws -> PREPasswordSession.Reply {
            .init(status:200,body:try JSONSerialization.data(withJSONObject:value))
        }
        func saved() throws -> [String:Any] {
            let root = try checkedWireObject(try #require(patchReceipt ?? receipt))
            return try #require((root["data"] as? [String:Any])?["operation"] as? [String:Any])
        }
        if url.path == path + "/selection", let body = request.httpBody,
           let target = try checkedWireObject(body)["target"] as? [String:String], target["entityKind"] == "draft" {
            selectedCount += 1
            let initialValues = try checkedWireObject(try #require(initial))
            let created = try saved()
            #expect(target["id"] as? String == created["id"] as? String)
            #expect(target["addressId"] == "addr" && target["domainId"] == "domain")
            var root = try checkedWireObject(bytes(draftSelectionDC))
            var draft = try #require(root["data"] as? [String:Any])
            draft["target"] = target
            draft["revision"] = draftRevision
            draft["updatedAt"] = created["updatedAt"]
            draft["bodyRevision"] = created["bodyRevision"]
            for key in ["subject","body","to","cc"] { draft[key] = initialValues[key] }
            draft["hasBcc"] = !(initialValues["bcc"] as? [Any] ?? []).isEmpty
            switch mutation {
            case "bodyChanged": draft["body"] = "Changed"
            case "badReadback" where patchCount > 0: draft["body"] = "Unexpected after save"
            case "badReadbackRevision" where patchCount > 0: draft["revision"] = "5c2744c84f93931242ce3aef413955f48c202c1d525a649c4168daafb89d7141"
            case "normalizedBody": draft["body"] = "Original é"
            case "toChanged": draft["to"] = [["name":"","email":"wrong@example.test"]]
            case "ccChanged": draft["cc"] = [["name":"","email":"wrong@example.test"]]
            case "bccChanged": draft["hasBcc"] = !(draft["hasBcc"] as? Bool ?? false)
            case "subjectChanged": draft["subject"] = "Changed"
            case "ownerBOM": draft["ownerUserId"] = "\u{feff}owner"
            case "dateChanged": draft["updatedAt"] = "2026-01-01T00:00:00Z"
            case "attachmentChanged": draft["attachmentRevision"] = 1
            case "senderChanged":
                var from = try #require(draft["from"] as? [String:Any]);from["name"] = "Changed";draft["from"] = from
            case "unavailable": return .init(status:503,body:Data())
            case "holdSelection": await withCheckedContinuation { hold = $0 }
            default: break
            }
            root["data"] = draft
            let response = try wire(root)
            if mutation == "trailingComma" { return .init(status:200,body:Data(response.body.dropLast())+bytes(",}")) }
            if mutation == "ownerBOM" {
                // Do not allow Foundation's JSONSerialization to erase the
                // marker before it reaches the client under test.
                return .init(status:200,body:bytes(String(decoding:response.body,as:UTF8.self).replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#)))
            }
            return response
        }
        if url.path == path, request.httpMethod == "PATCH" {
            patchCount += 1
            let body = try #require(request.httpBody), values = try checkedWireObject(body)
            let target = try #require(values["target"] as? [String:String]), created = try saved()
            #expect(target["id"] as? String == created["id"] as? String)
            #expect(values["expectedUpdatedAt"] as? String == created["updatedAt"] as? String)
            let patch = try #require(values["patch"] as? [String:Any])
            #expect(patch["subject"] as? String == (patchCount == 1 ? "Updated subject" : "Second subject"))
            #expect(patch["body"] as? String == (patchCount == 1 ? "Updated body" : "Second body"))
            #expect(values["revision"] as? String == draftRevision)
            #expect(patch["bcc"] == nil) // stored blind copies remain opaque
            #expect(patch["to"] != nil && patch["cc"] != nil)
            let op = try #require(values["operationId"] as? String), issued = try #require(Int(op.prefix(10)))
            let format = ISO8601DateFormatter();format.formatOptions.insert(.withFractionalSeconds)
            let priorText = try #require(created["updatedAt"] as? String)
            let prior = try #require(MailSummaryTimestamp.parse(priorText))
            let updated = format.string(from:prior.addingTimeInterval(1))
            let response = try wire(["ok":true,"requestId":"fixture","data":["operation":[
                "version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts",
                "id":target["id"]!,"operationId":op,"requestSha256":CreateProof.sum(body),"updatedAt":updated,
                "bodyRevision":"body-next-\(patchCount)","attachmentRevision":0,"expiresAt":issued+86400]]])
            patchReceipt = response.body
            var snapshot = try checkedWireObject(try #require(initial))
            for key in ["subject","body","to","cc","bcc"] where patch[key] != nil { snapshot[key] = patch[key] }
            initial = try JSONSerialization.data(withJSONObject:snapshot)
            draftRevision = CreateProof.sum(body)
            if mutation == "badPatchReceipt" {
                return .init(status:200,body:bytes(String(decoding:response.body,as:UTF8.self).replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#)))
            }
            return response
        }
        if url.path == path, request.httpMethod == "GET", let patchReceipt {
            patchLookups += 1
            return .init(status:200,body:patchReceipt)
        }
        if url.path == path + "/create", request.httpMethod == "POST" {
            initial = request.httpBody
            createCount += 1
        } else if url.path == path + "/create/from-source", request.httpMethod == "POST" {
            createCount += 1
        }
        let response = try await upstream.reply(request)
        if [path + "/preview",path + "/reply/historical/preview"].contains(url.path),response.status == 200 {
            let raw = try checkedWireObject(response.body)
            let candidate = try #require((raw["data"] as? [String:Any])?["draft"] as? [String:Any])
            initial = try JSONSerialization.data(withJSONObject:candidate)
        }
        if [path + "/create",path + "/create/from-source"].contains(url.path),response.status == 200 { receipt = response.body }
        return response
    }
}

@Test func adoptedReadbackUsesExplicitManagedSenderAndReplyAddress() throws {
    let address = #"{"id":"second","email":"second@example.test","domain_id":"domain","owner_user_id":"owner","receive_enabled":1,"routing_state":"active","send_enabled":1,"lifecycle_status":"active","deleted_at":null}"#
    let directory = dcDirectory.replacingOccurrences(of:#""addresses":["#,with:"\"addresses\":[\(address),")
    let dir = try VerifiedCollection.Directory(bytes(directory))
    let second = #"{"addressId":"second","domainId":"domain","name":"Second","email":"second@example.test","canSend":true,"canReceive":true}"#
    let initialWire = draftSelectionDC.replacingOccurrences(of:#""options":["#,with:"\"options\":[\(second),")
    let initialTarget = Organization.Target(entityKind:"draft",id:"draft-1",folder:"drafts",addressId:"addr",domainId:"domain")
    let initialOption = try #require(dir.options.first { $0.kind == .address && $0.key == "addr" })
    let initialSource = Composition.Source(target:initialTarget,owner:"owner",option:initialOption,
        subject:"Draft",date:"2026-08-19T00:00:00Z",archive:nil,messageID:nil,token:UUID(),page:UUID())
    let previous = try Composition.Selection.parse(bytes(initialWire),source:initialSource,directory:dir,strictReply:true)
    var edit = Composition.Edit(previous)
    edit.sender = "second"; edit.reply = "addr";edit.subject = "Changed";edit.body = "Changed text"
    // Never infer stored blind addresses; keep the presence bit unchanged.
    #expect(edit.bcc == nil && previous.hasBcc == true)
    let target = Organization.Target(entityKind:"draft",id:"draft-1",folder:"drafts",addressId:"second",domainId:"domain")
    let option = try #require(dir.options.first { $0.kind == .address && $0.key == "second" })
    var root = try checkedWireObject(bytes(initialWire))
    var data = try #require(root["data"] as? [String:Any])
    data["target"] = target.fields;data["from"] = try checkedWireObject(bytes(second))
    data["subject"] = edit.subject;data["body"] = edit.body
    data["replyTo"] = [["name":"Owner","email":"owner@example.test"]]
    data["updatedAt"] = "2026-08-19T00:01:00Z";data["revision"] = String(repeating:"b",count:64)
    data["bodyRevision"] = "body-next"
    func parse(_ fields: [String:Any], title: String, date: String) throws -> Composition.Selection {
        root["data"] = fields
        let source = Composition.Source(target:target,owner:"owner",option:option,subject:title,date:date,
                                         archive:nil,messageID:nil,token:UUID(),page:UUID())
        return try Composition.Selection.parse(JSONSerialization.data(withJSONObject:root),source:source,directory:dir,strictReply:true)
    }
    let saved = try parse(data,title:"Changed",date:"2026-08-19T00:01:00Z")
    #expect(edit.matchesSaved(saved,previous:previous))
    var wrong = data;wrong["replyTo"] = [["name":"Wrong","email":"owner@example.test"]]
    #expect(!(try edit.matchesSaved(parse(wrong,title:"Changed",date:"2026-08-19T00:01:00Z"),previous:previous)))
    wrong = data;wrong["hasBcc"] = false
    #expect(!(try edit.matchesSaved(parse(wrong,title:"Changed",date:"2026-08-19T00:01:00Z"),previous:previous)))
    var clear = Composition.Edit(saved);clear.reply = "";clear.subject = "Again"
    var next = data;next["subject"] = "Again";next["replyTo"] = [] as [[String:String]]
    next["updatedAt"] = "2026-08-19T00:02:00Z";next["revision"] = String(repeating:"c",count:64)
    let cleared = try parse(next,title:"Again",date:"2026-08-19T00:02:00Z")
    #expect(clear.matchesSaved(cleared,previous:saved))
    next["replyTo"] = [["name":"Owner","email":"owner@example.test"]]
    #expect(!(try clear.matchesSaved(parse(next,title:"Again",date:"2026-08-19T00:02:00Z"),previous:saved)))
}


@Test @MainActor func unifiedCreatedDraftAdoptionAndExplicitEdit() async throws {
    for scenario in ["new","reply","historical","replyAll","forward","forwardRevoke","forwardBackground","lossThenLookup","bodyChanged","toChanged","ccChanged","bccChanged","subjectChanged","ownerBOM","dateChanged","attachmentChanged","senderChanged","unavailable","trailingComma","offOn","background","holdSelection","badPatchReceipt","normalizedBeforeSave","badReadback","badReadbackRevision"] {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let server = UnifiedServer()
        let origin = try SelfHostedOrigin("https://unified-compose.synthetic.example")
        let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin:origin,session:session);model.compositionRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only")
        model.setMailboxEditsEnabled(true)
        let editorID = model.composition.windowID
        if ["reply","historical","replyAll","forward","forwardRevoke","forwardBackground"].contains(scenario) {
            await server.configureSource(scenario == "historical")
            await model.showCountIdentities()
            let option = try #require(model.identityCounts.options.first { $0.kind == .address })
            await model.showCounts(for:option);await model.showIdentityMail(.inbox)
            let row = try #require(model.identityCounts.mail?.rows.first)
            await model.openComposition(row)
            let mode: Composition.Mode = scenario.hasPrefix("forward") ? .forward : scenario == "replyAll" ? .replyAll : .reply
            await model.previewComposition(mode,quote:true,files:[],stamp:model.composition.stamp)
            let id = try #require(model.composition.sourceReviewID)
            await model.confirmSourceDraft(id)
        } else {
            await model.openCreation()
            var draft = DraftCreation.Fields();draft.senderID = "addr";draft.subject = "Sample title";draft.body = scenario == "normalizedBeforeSave" ? "Original e\u{301}" : "Original body"
            draft.to = [.init(name:"Visible",email:"visible@example.test")];draft.cc = [.init(email:"copy@example.test")]
            draft.bcc = [.init(email:"blind@example.test")]
            try #require(model.reviewCreation(draft))
            if scenario == "lossThenLookup" { await server.newLoss(true) }
            await model.confirmCreation(try #require(model.creation.review?.id))
            if scenario == "lossThenLookup" {
                #expect(model.creation.phase == .unknown)
                #expect(!(await model.adoptCreatedDraft(creationWindowID:model.creation.windowID,editorWindowID:editorID)))
                #expect(await server.selectedCount == 0)
                await server.newLoss(false)
                await model.lookupCreation()
            }
        }
        #expect(model.creation.phase == .committed)
        let creationID = model.creation.windowID
        #expect(await server.createCount == 1)
        #expect(await server.patchCount == 0)
        if scenario == "offOn" { model.setMailboxEditsEnabled(false);model.setMailboxEditsEnabled(true) }
        if scenario == "background" { model.suspendCreation() }
        await server.set(scenario == "badPatchReceipt" ? "" : scenario)
        let adopted: Bool
        if scenario == "holdSelection" {
            let task = Task { await model.adoptCreatedDraft(creationWindowID:creationID,editorWindowID:editorID) }
            for _ in 0..<200 where await server.hold == nil { try await Task.sleep(for:.milliseconds(5)) }
            try #require(await server.hold != nil)
            model.setMailboxEditsEnabled(false);model.setMailboxEditsEnabled(true)
            await server.release();adopted = await task.value
        } else { adopted = await model.adoptCreatedDraft(creationWindowID:creationID,editorWindowID:editorID) }
        let allowed = ["new","reply","historical","replyAll","forward","forwardRevoke","forwardBackground","lossThenLookup","badPatchReceipt","normalizedBeforeSave","badReadback","badReadbackRevision"].contains(scenario)
        #expect(adopted == allowed)
        #expect(await server.patchCount == 0)
        if !allowed {
            #expect(!model.composition.isAdoptedDraft)
            #expect(model.composition.adoptedForwardOrigin == nil)
            #expect(await server.createCount == 1)
            continue
        }
        #expect(model.composition.isAdoptedDraft && model.composition.state == .editing)
        let selected = try #require(model.composition.selection)
        #expect(selected.reference == "c9f134cd-1329-4166-8819-1ca5a0b90560")
        if scenario.hasPrefix("forward") {
            let seam = try #require(model.composition.adoptedForwardOrigin)
            #expect(seam.source.target.id == "email:mail-1" && seam.selection.revision == "3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6")
            #expect(seam.destinationID == selected.reference && seam.window == editorID)
        } else { #expect(model.composition.adoptedForwardOrigin == nil) }
        if scenario == "forwardRevoke" { model.setMailboxEditsEnabled(false) }
        if scenario == "forwardBackground" { model.suspendCreation() }
        if ["forwardRevoke","forwardBackground"].contains(scenario) {
            #expect(model.composition.adoptedForwardOrigin == nil && !model.composition.isAdoptedDraft)
            #expect(await server.patchCount == 0);continue
        }
        #expect(model.creation.phase == .idle && model.creation.windowID != creationID)
        #expect(!(await model.adoptCreatedDraft(creationWindowID:creationID,editorWindowID:editorID)))
        #expect(await server.createCount == 1)
        var edit = Composition.Edit(selected)
        #expect(!edit.hasChanges(from:selected))
        edit.subject = "Updated subject";edit.body = "Updated body"
        edit.to = [.init(email:"edited@example.test")];edit.cc = []
        #expect(edit.hasChanges(from:selected));#expect(edit.bcc == nil)
        try #require(model.reviewComposition(edit,stamp:model.composition.stamp))
        #expect(await server.patchCount == 0)
        if scenario == "badPatchReceipt" { await server.set("badPatchReceipt") }
        if scenario == "normalizedBeforeSave" { await server.set("normalizedBody") }
        if ["badReadback","badReadbackRevision"].contains(scenario) { await server.set(scenario) }
        let review = try #require(model.composition.review?.id)
        await model.confirmComposition(review)
        if scenario == "normalizedBeforeSave" {
            #expect(await server.patchCount == 0);#expect(model.composition.state == .unavailable);continue
        }
        #expect(await server.patchCount == 1)
        if scenario == "badPatchReceipt" {
            #expect(model.composition.state == .unknown)
            await server.set("");await model.lookupComposition()
            #expect(await server.patchLookups == 1)
            #expect(model.composition.state == .confirmed && model.composition.selection == nil)
        } else if ["badReadback","badReadbackRevision"].contains(scenario) {
            #expect(model.composition.state == .confirmed && model.composition.selection == nil)
            #expect(model.composition.adoptedSaveCount == 0)
        } else {
            #expect(model.composition.state == .editing && model.composition.adoptedSaveCount == 1)
            let current = try #require(model.composition.selection)
            #expect(current.revision != selected.revision && current.subject == "Updated subject" && current.body == "Updated body")
            var next = Composition.Edit(current)
            #expect(!next.hasChanges(from:current))
            next.subject = "Second subject";next.body = "Second body"
            next.to = [.init(email:"second@example.test")];next.cc = []
            try #require(model.reviewComposition(next,stamp:model.composition.stamp))
            #expect(await server.patchCount == 1)
            await model.confirmComposition(try #require(model.composition.review?.id))
            #expect(await server.patchCount == 2)
            #expect(model.composition.state == .editing && model.composition.adoptedSaveCount == 2)
            #expect(model.composition.selection?.subject == "Second subject" && model.composition.selection?.body == "Second body")
            #expect(model.composition.selection?.revision != current.revision)
        }
        #expect(await server.createCount == 1)
        model.closeComposition(windowID:editorID)
        #expect(model.composition.adoptedForwardOrigin == nil)
    }
}

@Test @MainActor func priorReceiptCannotBecomeUnifiedEditor() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    let server = UnifiedServer(host:"unified-prior.synthetic.example"), origin = try SelfHostedOrigin("https://unified-prior.synthetic.example")
    func start() async throws -> SelfHostedInbox {
        // A distinct native window has no cookie; the fixture keeps receipts.
        await server.upstream.regular.base.newClient()
        let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin:origin,session:session);model.compositionRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only")
        model.setMailboxEditsEnabled(true);await model.openCreation();return model
    }
    let original = try await start()
    var draft = DraftCreation.Fields();draft.senderID = "addr";draft.subject = "Sample title";draft.body = "Original body"
    try #require(original.reviewCreation(draft))
    await server.newLoss(true);await original.confirmCreation(try #require(original.creation.review?.id))
    #expect(original.creation.phase == .unknown)
    let other = try await start();#expect(other.creation.phase == .unknown)
    await server.newLoss(false);await other.lookupCreation()
    #expect(other.creation.phase == .priorCommitted)
    #expect(!(await other.adoptCreatedDraft(creationWindowID:other.creation.windowID,editorWindowID:other.composition.windowID)))
    #expect(await server.selectedCount == 0);#expect(await server.createCount == 1);#expect(await server.patchCount == 0)
}

@Test @MainActor func sourceDraftExplicitConfirmationAndSharedLedger() async throws {
    for mode in ["reply","forward","disabled","local","revoke","stale","archive","aliases","changed",
                 "loss","late","401","wrong","409","503","ordinary"] {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let server = SourceServer()
        let origin = try SelfHostedOrigin("https://source.synthetic.example")
        func start() async throws -> SelfHostedInbox {
            await server.regular.base.newClient()
            let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
            let model = SelfHostedInbox(origin:origin,session:session)
            model.compositionRoot = root
            await model.signIn(username:"fixture",password:"synthetic-only")
            if mode != "disabled" { model.setMailboxEditsEnabled(true) }
            return model
        }
        func preview(_ model: SelfHostedInbox) async throws {
            await model.showCountIdentities()
            let option = try #require(model.identityCounts.options.first { $0.kind == .address })
            await model.showCounts(for:option)
            await model.showIdentityMail(.inbox)
            let row = try #require(model.identityCounts.mail?.rows.first)
            await model.openComposition(row)
            await model.previewComposition(mode == "forward" ? .forward : .replyAll,quote:true,files:[],stamp:model.composition.stamp)
            try #require(model.composition.state == .candidate)
        }
        let model = try await start()
        try await preview(model)
        #expect(await server.posts == 0)
        if mode == "disabled" {
            #expect(model.composition.sourceReviewID == nil)
            continue
        }
        let window = model.composition.windowID
        let id = try #require(model.composition.sourceReviewID)
        let ledger = try OperationLedger<CreateProof>(origin:origin.url,owner:"owner",root:root)
        let frozen = try #require(model.composition.sourceReview)
        let other = try await start()
        await other.openCreation()
        var fields = DraftCreation.Fields()
        fields.senderID = "addr"
        try #require(other.reviewCreation(fields))
        let ordinary = try #require(other.creation.review?.id)
        if mode == "ordinary" {
            await server.regular.set("loss")
            await other.confirmCreation(ordinary)
            await model.confirmSourceDraft(id)
            #expect(await server.posts == 0)
            #expect(await server.regular.posts == 1)
            #expect(model.creation.phase == .blocked)
            #expect(try ledger.load() != nil)
            continue
        }
        if mode == "revoke" { model.setMailboxEditsEnabled(false) }
        if mode == "local" { model.useLocalCandidate(stamp:model.composition.stamp) }
        await server.set(mode)
        let task = Task { await model.confirmSourceDraft(id) }
        if mode == "late" {
            for _ in 0..<200 where await server.hold == nil { try await Task.sleep(for:.milliseconds(5)) }
            try #require(await server.hold != nil)
            model.closeComposition(windowID:window)
            await server.resume()
        }
        await task.value
        await model.confirmSourceDraft(id)
        if ["stale","revoke","local","archive","aliases","changed"].contains(mode) {
            #expect(await server.posts == 0)
            #expect(try ledger.load() == nil)
            continue
        }
        #expect(await server.posts == 1)
        #expect(await server.previews == 2)
        if mode == "reply" || mode == "forward" {
            #expect(model.creation.phase == .committed)
            if mode == "reply" {
                await model.checkCreatedVersion()
                #expect(model.creation.currentVersion == true)
                await server.set("changed")
                await model.checkCreatedVersion()
                #expect(model.creation.currentVersion == false)
            }
        } else {
            if mode == "401" || mode == "late" {
                #expect(model.composition.candidate == nil && model.creation.receiptID == nil)
            } else { #expect(model.creation.phase == .unknown) }
            #expect(try ledger.load() == frozen.proof)
            let next = try await start()
            await next.openCreation()
            #expect(next.creation.phase == .unknown)
            for code in ["404","409","410","503"] {
                await server.set(code)
                await next.lookupCreation()
                #expect(try ledger.load() == frozen.proof)
            }
            await server.set("ok")
            await next.lookupCreation()
            #expect(next.creation.phase == .priorCommitted)
            #expect(await server.checks == 5)
        }
        #expect(try ledger.load() == nil)
        await other.confirmCreation(ordinary)
        #expect(await server.regular.posts == 0)
        #expect(await server.posts == 1)
        model.closeComposition(windowID:window)
        #expect(model.creation.originalSubject.isEmpty)
    }
}

private let filePayload = Data([0,255,0,10])
private func fileReview(_ change: DraftAttachments.Change, sizes: [Int] = []) throws -> DraftAttachments.Review {
    let pins = sizes.enumerated().map { index,size -> [String:Any] in
        ["id":"file-\(index)","filename":"same.txt","size":size,"contentType":"text/plain","sha256":String(repeating:"a",count:64)]
    }
    let list = String(decoding:try JSONSerialization.data(withJSONObject:pins),as:UTF8.self)
    let wire = draftSelectionDC.replacingOccurrences(of:"\"attachments\":[]",with:"\"attachments\":\(list)")
    return try .init(selection(draftsDC,wire),change:change,key:String(repeating:"a",count:64),
                     operation:"\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString.lowercased())")
}

private func fileFrame(_ frame: Data) throws -> ([String:Any],Data) {
    let n = frame.prefix(4).reduce(0) { $0*256 + Int($1) }
    try #require((1...16384).contains(n) && frame.count >= n+4)
    return (try checkedWireObject(Data(frame[4..<(4+n)]),limit:16384),Data(frame.dropFirst(4+n)))
}

@Test func draftFileBoundedFrozenBytesAndPins() throws {
    let mb = 1024*1024
    for count in [0,8*mb] {
        let raw = Data(repeating:0xff,count:count)
        let review = try fileReview(.add("报告🙂.txt","application/octet-stream",raw),sizes:[4*mb])
        let (metadata,tail) = try fileFrame(review.frame)
        #expect(tail == raw)
        #expect(review.proof.hash == CreateProof.sum(review.frame))
        #expect(review.sha256 == CreateProof.sum(raw))
        #expect(metadata["bodyRevision"] is NSNull)
        #expect(metadata.count == 9)
        #expect(review.frame.count <= 8_404_996)
        let marker = String(decoding:try JSONEncoder().encode(review.proof),as:UTF8.self)
        #expect(!marker.contains("报告") && !marker.contains("same.txt") && !marker.contains("Sample"))
    }
    let blank = DraftAttachments.Change.add("a","x/y",Data())
    _ = try fileReview(blank,sizes:Array(repeating:1,count:9))
    #expect(throws:(any Error).self) { try fileReview(blank,sizes:Array(repeating:1,count:10)) }
    #expect(throws:(any Error).self) { try fileReview(.add("a","x/y",filePayload),sizes:[8*mb,4*mb]) }
    #expect(throws:(any Error).self) { try fileReview(.add("a","x/y",Data(count:8*mb+1))) }
    for name in [".a","_x","_́a","x/1","a\\b","e\u{301}","a\u{2028}","a\u{feff}","a:","a\u{00ad}b","x "," a",
                 String(repeating:"中",count:86),"","🙂\u{0000}","Ａ"] {
        #expect(!DraftAttachments.safeName(name))
    }
    #expect(DraftAttachments.safeName(String(repeating:"中",count:85)))
    #expect(DraftAttachments.mime("application/vnd.example+zip"))
    for type in ["X/y","x/y; charset=utf8","a/","/a","x/y/z","é/y","x/"+String(repeating:"x",count:126)] {
        #expect(!DraftAttachments.mime(type))
    }
    for change in [DraftAttachments.Change.rename("file-1","new.txt"),.remove("file-1")] {
        let review = try fileReview(change,sizes:[2,1])
        let (metadata,tail) = try fileFrame(review.frame)
        let pins = try #require(metadata["attachments"] as? [[String:Any]])
        #expect(pins.compactMap { $0["id"] as? String } == ["file-0","file-1"])
        #expect((metadata["change"] as? [String:String])?["attachmentId"] == "file-1")
        #expect(tail.isEmpty)
    }
    #expect(throws:(any Error).self) { try fileReview(.rename("file-0","same.txt"),sizes:[1]) }
    #expect(throws:(any Error).self) { try fileReview(.remove("missing"),sizes:[1]) }
}

@Test func draftFileSnapshotRejectsProviderChanges() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path:UUID().uuidString)
    let scratch = root.appending(path:"scratch")
    try fm.createDirectory(at:scratch,withIntermediateDirectories:true)
    defer { try? fm.removeItem(at:root) }
    let source = root.appending(path:"fixture.bin"), link = root.appending(path:"link")
    try filePayload.write(to:source)
    try fm.createSymbolicLink(at:link,withDestinationURL:source)
    #expect(try DraftFileImport.snapshot(source,temporary:scratch) == filePayload)
    for url in [root,link] {
        #expect(throws:(any Error).self) { try DraftFileImport.snapshot(url,temporary:scratch) }
    }
    #expect(throws:(any Error).self) {
        try DraftFileImport.snapshot(source,temporary:scratch) { try Data(count:4).write(to:source,options:.atomic) }
    }
    try Data().write(to:source)
    #expect(try DraftFileImport.snapshot(source,temporary:scratch).isEmpty)
    try Data(count:8*1024*1024+1).write(to:source)
    #expect(throws:(any Error).self) { try DraftFileImport.snapshot(source,temporary:scratch) }
    #expect(try fm.contentsOfDirectory(atPath:scratch.path).isEmpty)
    #expect(fm.fileExists(atPath:source.path))
}

@Test func draftFileStrictHistoricalReceipt() throws {
    let proof = try fileReview(.remove("file-0"),sizes:[1]).proof
    let date = ISO8601DateFormatter()
    date.formatOptions.insert(.withFractionalSeconds)
    let row: [String:Any] = ["version":1,"ownerUserId":"owner","outcome":"committed","entityKind":"draft",
        "folder":"drafts","id":"draft-1","operationId":proof.operation,"requestSha256":proof.hash,
        "action":"remove","attachmentId":"file-0","updatedAt":date.string(from:Date()),
        "bodyRevision":NSNull(),"attachmentRevision":1,"expiresAt":proof.issued+86400]
    func wire(_ fields: [String:Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject:["ok":true,"data":["operation":fields],"requestId":"file"])
    }
    _ = try proof.confirm(wire(row),owner:"owner")
    let invalid: [String:Any] = ["version":2,"ownerUserId":"other","outcome":"pending","entityKind":"message",
        "folder":"sent","id":"draft-2","operationId":"new","requestSha256":String(repeating:"0",count:64),
        "action":"rename","attachmentId":"file-1","updatedAt":proof.previous,"bodyRevision":"hidden",
        "attachmentRevision":2,"expiresAt":proof.issued+86401,"secret":"unexpected"]
    for (key,value) in invalid {
        var copy = row
        copy[key] = value
        let data = try wire(copy)
        #expect(throws:(any Error).self) { try proof.confirm(data,owner:"owner") }
    }
    let stored = try JSONEncoder().encode(proof)
    #expect(try FileProof.decodeStored(stored) == proof)
    let corrupt = bytes("{\"counter\":0,") + stored.dropFirst()
    #expect(throws:(any Error).self) { try FileProof.decodeStored(corrupt) }
    let expiry = FileProof(scope:proof.scope,operation:"\(proof.issued-86401).\(UUID().uuidString.lowercased())",
        hash:proof.hash,draftID:proof.draftID,action:proof.action,attachmentID:proof.attachmentID,
        previous:proof.previous,body:proof.body,counter:proof.counter)
    #expect(expiry.valid && !expiry.current)
    #expect(throws:(any Error).self) { try expiry.confirm(wire(row),owner:"owner") }
}

private actor FileServer {
    let base = DCServer(host:"files.synthetic.example")
    var posts = 0
    var lookups = 0
    var mode = ""
    var receipt: Data?
    var paused: CheckedContinuation<Void,Never>?
    func set(_ name: String) { mode = name }
    func resume() { paused?.resume(); paused = nil }
    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        if (mode == "selection" && url.path == "/api/workspace/composition/v1/selection") ||
            (mode == "directory" && url.path == "/api/workspace/mail-identities") {
            mode = ""
            await withCheckedContinuation { paused = $0 }
        }
        guard url.path == "/api/workspace/composition/v1/attachments" else { return try await base.reply(request) }
        #expect(url.host == base.host)
        #expect(request.value(forHTTPHeaderField:"Cache-Control") == "no-store")
        let op = request.value(forHTTPHeaderField:"X-Composition-Operation-Id")
        let hash = request.value(forHTTPHeaderField:"X-Composition-Request-SHA256")
        if request.httpMethod == "GET" {
            lookups += 1
            #expect(url.query == "entityKind=draft&folder=drafts&id=draft-1")
            #expect(request.httpBody == nil)
            let data = try #require(receipt)
            let wire = String(decoding:data,as:UTF8.self)
            let operation = try #require(op), digest = try #require(hash)
            #expect(wire.contains(operation) && wire.contains(digest))
            if let status = Int(mode) { return .init(status:status,body:data) }
            if mode == "duplicate" { return .init(status:200,body:bytes("{\"ok\":true,"+wire.dropFirst())) }
            return .init(status:200,body:data)
        }
        posts += 1
        #expect(request.httpMethod == "POST" && url.query == nil)
        #expect(op == nil && hash == nil)
        #expect(request.value(forHTTPHeaderField:"Origin") == "https://files.synthetic.example")
        #expect(request.value(forHTTPHeaderField:"Content-Type") == "application/octet-stream")
        #expect(request.value(forHTTPHeaderField:"Content-Encoding") == nil)
        let raw = try #require(request.httpBody)
        let (meta,tail) = try fileFrame(raw)
        #expect(tail == filePayload)
        let change = try #require(meta["change"] as? [String:Any])
        #expect(change["sha256"] as? String == CreateProof.sum(tail))
        let operation = try #require(meta["operationId"] as? String)
        let date = ISO8601DateFormatter()
        date.formatOptions.insert(.withFractionalSeconds)
        let response: [String:Any] = ["version":1,"ownerUserId":"owner","outcome":"committed","entityKind":"draft",
            "folder":"drafts","id":"draft-1","operationId":operation,"requestSha256":CreateProof.sum(raw),
            "action":"add","attachmentId":"c9f134cd-1329-4166-8819-1ca5a0b90560","updatedAt":date.string(from:Date()),
            "bodyRevision":NSNull(),"attachmentRevision":1,"expiresAt":try #require(Int(operation.prefix(10)))+86400]
        let data = try JSONSerialization.data(withJSONObject:["ok":true,"data":["operation":response],"requestId":"test"])
        receipt = data
        if mode == "late" || mode == "revoke" { await withCheckedContinuation { paused = $0 } }
        if mode == "lost" { throw URLError(.networkConnectionLost) }
        return .init(status:Int(mode) ?? 200,body:data)
    }
}

@Test @MainActor func draftFileOneShotReceiptRecoveryAndWindowScope() async throws {
    for mode in ["success","stale","lost","late","revoke","409","401"] {
        let server = FileServer()
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let origin = try SelfHostedOrigin("https://files.synthetic.example")
        let ledger = try OperationLedger<FileProof>(origin:origin.url,owner:"owner",root:root)
        func start() async throws -> SelfHostedInbox {
            await server.base.newClient()
            let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
            let model = SelfHostedInbox(origin:origin,session:session)
            model.compositionRoot = root
            model.organizationRoot = root
            await model.signIn(username:"fixture",password:"synthetic-only")
            await model.showCountIdentities()
            let address = try #require(model.identityCounts.options.first { $0.kind == .address })
            await model.showCounts(for:address)
            await model.showIdentityMail(.drafts)
            let row = try #require(model.identityCounts.mail?.rows.first)
            await model.openDraftFiles(row,window:model.draftFiles.id)
            #expect(model.draftFiles.phase == .idle)
            model.setMailboxEditsEnabled(true)
            return model
        }
        func stage(_ model: SelfHostedInbox) async throws -> DraftAttachments.Review {
            let id = model.draftFiles.id
            await model.openDraftFiles(try #require(model.identityCounts.mail?.rows.first),window:id)
            let change = DraftAttachments.Change.add("private.bin","application/octet-stream",filePayload)
            model.prepareFileReview(change,window:id)
            let old = try #require(model.draftFiles.review?.id)
            model.cancelDraftFileReview(window:id)
            #expect(model.draftFiles.review == nil)
            model.prepareFileReview(change,window:id)
            let review = try #require(model.draftFiles.review)
            await model.confirmDraftFile(old,window:id)
            await model.confirmDraftFile(review.id,window:UUID())
            #expect(await server.posts == 0)
            return review
        }
        let model = try await start()
        let review = try await stage(model)
        let second = try await start()
        let other = try await stage(second)
        if mode == "stale" { await server.base.set("stale") }
        await server.set(mode)
        let id = model.draftFiles.id
        let task = Task { await model.confirmDraftFile(review.id,window:id) }
        if mode == "late" || mode == "revoke" {
            for _ in 0..<500 {
                if await server.paused != nil { break }
                try await Task.sleep(for:.milliseconds(4))
            }
            try #require(await server.paused != nil)
            if mode == "late" { model.closeDraftFiles(id) }
            else { model.setMailboxEditsEnabled(false) }
            await server.resume()
        }
        await task.value
        await model.confirmDraftFile(review.id,window:id)
        await second.confirmDraftFile(other.id,window:second.draftFiles.id)
        if mode == "stale" {
            #expect(await server.posts == 0)
            #expect(try ledger.load() == nil)
            continue
        }
        #expect(await server.posts == 1)
        #expect(second.draftFiles.phase == .blocked)
        if mode == "success" {
            #expect(model.draftFiles.phase == .confirmed)
            #expect(try ledger.load() == nil)
            continue
        }
        if ["late","401","revoke"].contains(mode) {
            #expect(model.draftFiles.phase == .idle && model.draftFiles.source == nil)
        } else { #expect(model.draftFiles.phase == .unknown) }
        let pending = try #require(try ledger.load())
        #expect(pending == review.proof)
        let next = try await start()
        let row = try #require(next.identityCounts.mail?.rows.first)
        await next.openComposition(row)
        if let selection = next.composition.selection {
            var edit = Composition.Edit(selection)
            edit.to = [.init(email:"other@example.test")]
            #expect(!next.reviewComposition(edit,stamp:next.composition.stamp))
        }
        for answer in ["404","409","410","503","duplicate","ok"] {
            await server.set(answer)
            await next.lookupDraftFileReceipt(window:next.draftFiles.id)
            if answer != "ok" {
                #expect(next.draftFiles.phase == .unknown)
                #expect(try ledger.load() == pending)
            }
        }
        #expect(next.draftFiles.phase == .confirmed && !next.draftFiles.mayReselect)
        #expect(try ledger.load() == nil)
        #expect(await server.posts == 1)
    }
}

@Test @MainActor func draftFileAuthorizationCycleInvalidatesPriorWindow() async throws {
    for point in ["review","selection","directory","late"] {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        let scratch = root.appending(path:"scratch")
        let fm = FileManager.default
        try fm.createDirectory(at:scratch,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:root) }
        let provider = root.appending(path:"synthetic.bin")
        try filePayload.write(to:provider)
        let origin = try SelfHostedOrigin("https://files.synthetic.example")
        let server = FileServer()
        let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin:origin,session:session)
        model.compositionRoot = root
        model.organizationRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only")
        model.setMailboxEditsEnabled(true)
        await model.showCountIdentities()
        let address = try #require(model.identityCounts.options.first { $0.kind == .address })
        await model.showCounts(for:address)
        await model.showIdentityMail(.drafts)
        let row = try #require(model.identityCounts.mail?.rows.first)
        let ledger = try OperationLedger<FileProof>(origin:origin.url,owner:"owner",root:root)
        let opening = model.draftFiles.id
        await model.openDraftFiles(row,window:opening)
        model.prepareFileReview(.add("synthetic.bin","application/octet-stream",
                                     try DraftFileImport.snapshot(provider,temporary:scratch)),window:opening)
        let id = try #require(model.draftFiles.review?.id)
        let proof = try #require(model.draftFiles.review?.proof)
        #expect(try fm.contentsOfDirectory(atPath:scratch.path).isEmpty)
        await server.set(point)
        var task: Task<Void,Never>?
        if point != "review" {
            task = Task { await model.confirmDraftFile(id,window:opening) }
            for _ in 0..<500 {
                if await server.paused != nil { break }
                try await Task.sleep(for:.milliseconds(4))
            }
            try #require(await server.paused != nil)
        }
        let sent = point == "late"
        #expect(try ledger.load() == (sent ? proof : nil))
        model.setMailboxEditsEnabled(false)
        #expect(!model.mailboxEditsEnabled && model.draftFiles.id != opening)
        #expect(model.draftFiles.phase == .idle && model.draftFiles.review == nil)
        #expect(model.draftFiles.source == nil && model.draftFiles.draft == nil)
        #expect(model.draftFiles.subject == nil && model.draftFiles.files.isEmpty)
        model.setMailboxEditsEnabled(true)
        let fresh = model.draftFiles.id
        #expect(model.mailboxEditsEnabled && fresh != opening)
        await server.resume()
        await task?.value
        await model.confirmDraftFile(id,window:opening)
        await model.confirmDraftFile(id,window:fresh)
        model.closeDraftFiles(opening)
        #expect(model.draftFiles.id == fresh && model.draftFiles.phase == .idle)
        #expect(model.draftFiles.review == nil && model.draftFiles.receipt == nil)
        #expect(try ledger.load() == (sent ? proof : nil))
        #expect(await server.posts == (sent ? 1 : 0))
        #expect(await server.lookups == 0)
        if sent {
            await model.lookupDraftFileReceipt(window:fresh)
            #expect(model.draftFiles.phase == .confirmed && !model.draftFiles.mayReselect)
            #expect(await server.lookups == 1)
            #expect(await server.posts == 1)
            #expect(try ledger.load() == nil)
        }
        #expect(try fm.contentsOfDirectory(atPath:scratch.path).isEmpty)
        #expect(try Data(contentsOf:provider) == filePayload)
    }
}

/// Actual adopted-editor integration drives the authenticated actor using a
/// local synthetic server only. No source file bytes or fallback routes.
private actor ForwardCopyModelServer {
    let base: UnifiedServer
    let path = "/api/workspace/composition/v1"
    let pin: [String:Any] = ["id":"original-image","filename":"diagram.png","contentType":"image/png","size":128,
                            "sha256":String(repeating:"b",count:64)]
    let copiedID = "d9f134cd-1329-4166-8819-1ca5a0b90560"
    let sent: Bool
    let sourceRevision: String
    var reads = 0, pins = 0, copies = 0, lookups = 0, sentCreates = 0
    var mutation = ""
    var draft: Data?
    var receipt: Data?
    var copyCommand: Data?
    var waiting: CheckedContinuation<Void,Never>?
    init(host: String, sent: Bool = false) {
        base = UnifiedServer(host:host)
        self.sent = sent
        sourceRevision = sent ? "dd84672589f27f934fd33672343f8de47542565c06c2065e68e850e1af196e77" :
            "3fa385c1edab3066cce4cc92679b1c66beefdb8b1d1e59cce1030e848a614dc6"
    }
    func set(_ value: String) { mutation = value }
    func resume() { waiting?.resume();waiting = nil }
    private func ok(_ value: [String:Any]) throws -> PREPasswordSession.Reply {
        .init(status:200,body:try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys,.withoutEscapingSlashes]))
    }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == base.host)
        let source: [String:String] = ["entityKind":sent ? "message" : "inbound","id":sent ? "sent-1" : "email:mail-1",
            "folder":sent ? "sent" : "inbox","addressId":"addr","domainId":"domain"]
        if url.path == "/api/workspace/mailbox",url.query?.contains("identity=address") == true {
            let wire = sent ? sentDC.replacingOccurrences(of:"sent.1",with:"sent-1") : inboxDC
            return .init(status:200,body:bytes(wire.replacingOccurrences(of:#""hasAttachments":false"#,with:#""hasAttachments":true"#)))
        }
        if sent, url.path == "/api/workspace/messages/sent-1/body" {
            #expect(request.httpMethod == "GET")
            #expect(url.query == "entityKind=message&folder=sent")
            #expect(request.httpBody == nil)
            reads += 1
            var file = pin
            file["inline"] = false;file["contentId"] = NSNull();file["state"] = "ready";file["disposition"] = "attachment"
            file["downloadUrl"] = "/api/workspace/messages/sent-1/attachments/original-image"
            return try ok(["ok":true,"requestId":"fixture","data":["id":"sent-1","ownerUserId":"owner",
                "entityKind":"message","folder":"sent","body":"Synthetic sent body","bodyState":"text","attachments":[file]]])
        }
        if sent, url.path == path + "/reply/availability" { return .init(status:404,body:Data()) }
        if sent, [path+"/preview",path+"/create/from-source"].contains(url.path) {
            let body = try #require(request.httpBody), input = try strictWireObject(body)
            #expect(request.httpMethod == "POST")
            #expect(input["ownerUserId"] as? String == "owner")
            #expect(input["target"] as? [String:String] == source)
            #expect(input["revision"] as? String == sourceRevision)
            #expect(input["mode"] as? String == "forward")
            #expect(input["includeText"] as? Bool == true)
            #expect((input["attachments"] as? [Any])?.isEmpty == true)
            let preview = bytes(sentforwardDC.replacingOccurrences(of:"sent.1",with:"sent-1"))
            if url.path == path + "/preview" {
                return .init(status:200,body:preview)
            }
            sentCreates += 1
            #expect(sentCreates == 1)
            // Independent UTF-8 length-framing vector with the exact typed Sent ID.
            #expect(input["candidateDigest"] as? String == "3ebedc9973ac4bfa5134185a822da904a93bedb7879b6de1841248a34be12cf8")
            let op = try #require(input["operationId"] as? String), issued = try #require(Int(op.prefix(10)))
            let format = ISO8601DateFormatter();format.formatOptions.insert(.withFractionalSeconds)
            let updated = format.string(from:Date()), id = "c9f134cd-1329-4166-8819-1ca5a0b90560"
            let previewValues = try checkedWireObject(preview)
            let candidate = try #require((previewValues["data"] as? [String:Any])?["draft"] as? [String:Any])
            var current = try checkedWireObject(bytes(draftSelectionDC)), fields = try #require(current["data"] as? [String:Any])
            fields["target"] = ["entityKind":"draft","id":id,"folder":"drafts","addressId":"addr","domainId":"domain"]
            fields["updatedAt"] = updated;fields["bodyRevision"] = NSNull();fields["attachmentRevision"] = 0
            fields["hasBcc"] = false
            for key in ["subject","body","to","cc"] { fields[key] = candidate[key] }
            current["data"] = fields
            draft = try ok(current).body
            return try ok(["ok":true,"requestId":"fixture","data":["operation":["version":1,"action":"create",
                "outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts","id":id,
                "operationId":op,"requestSha256":CreateProof.sum(body),"updatedAt":updated,"bodyRevision":NSNull(),
                "attachmentRevision":0,"expiresAt":issued+86400]]])
        }
        if url.path == "/api/workspace/messages/email:mail-1/detail" {
            #expect(request.httpMethod == "GET")
            #expect(url.query == "attachmentScope=inbox-v3")
            #expect(request.httpBody == nil)
            reads += 1
            if mutation == "heldReader" { await withCheckedContinuation { waiting = $0 } }
            let scope: [String:Any] = ["version":3,"ownerUserId":"owner","id":"email:mail-1","entityKind":"inbound",
                "folder":"inbox","status":"active","recipientAddressId":"addr","domainId":"domain",
                "envelopeRecipient":"owner@example.test","sentAt":"2026-08-20T00:00:00Z","messageRevision":String(repeating:"a",count:64)]
            var image: [String:Any] = pin
            image.removeValue(forKey:"sha256")
            image["inline"] = false;image["contentId"] = NSNull();image["inboxRevision"] = NSNull()
            image["downloadUrl"] = "/api/workspace/messages/email%3Amail-1/attachments/original-image"
            if mutation == "readerDrift" { image["filename"] = "other.png" }
            return try ok(["ok":true,"requestId":"fixture","data":["detail":[
                "inboxScope":scope,"date":"2026-08-20T00:00:00Z","messageId":"<notes@example.test>",
                "envelopeRecipient":"owner@example.test","recipientAddressId":"addr","attachments":[image]
            ]]])
        }
        if url.path == path + "/selection",let bytes = request.httpBody,
           let values = try checkedWireObject(bytes)["target"] as? [String:String] {
            if values == source, mutation == "sourceDrift" {
                return .init(status:200,body:Data(inboxSelectionDC.replacingOccurrences(of:sourceRevision,with:String(repeating:"c",count:64)).utf8))
            }
            if values == source, sent {
                return .init(status:200,body:Data(sentSelectionDC.replacingOccurrences(of:"sent.1",with:"sent-1").utf8))
            }
            if values["entityKind"] == "draft" {
                if let draft, receipt != nil || sent {
                    var root = try checkedWireObject(draft), data = try #require(root["data"] as? [String:Any])
                    if mutation == "badReadback" { data["body"] = "Changed after copy" }
                    if mutation == "badFileReadback" {
                        var files = try #require(data["attachments"] as? [[String:Any]])
                        files[0]["sha256"] = String(repeating:"f",count:64);data["attachments"] = files
                    }
                    root["data"] = data
                    return try ok(root)
                }
                let response = try await base.reply(request)
                draft = response.body
                if mutation == "draftDrift" {
                    var root = try checkedWireObject(response.body),data = try #require(root["data"] as? [String:Any])
                    data["body"] = "Other unsaved body";root["data"] = data
                    return try ok(root)
                }
                return response
            }
        }
        if url.path == path + "/attachments/copy/selection" {
            pins += 1
            #expect(request.httpMethod == "POST")
            #expect(url.query == nil)
            let wire = try #require(request.httpBody), data = try strictWireObject(wire)
            #expect(Set(data.keys) == ["ownerUserId","target","revision","attachmentId"])
            #expect(data["ownerUserId"] as? String == "owner")
            #expect(data["target"] as? [String:String] == source)
            #expect(data["revision"] as? String == sourceRevision)
            #expect(data["attachmentId"] as? String == "original-image")
            let rev = "fc1." + String(repeating:mutation == "pinDrift" ? "d" : "c",count:64)
            if mutation == "heldPin" { await withCheckedContinuation { waiting = $0 } }
            return try ok(["ok":true,"requestId":"fixture","data":["version":1,"ownerUserId":"owner",
                "target":source,"revision":sourceRevision,"attachment":pin,"copyRevision":rev]])
        }
        if url.path == path + "/attachments/copy" {
            copies += 1
            #expect(request.httpMethod == "POST")
            #expect(url.query == nil)
            #expect(copies == 1)
            let wire = try #require(request.httpBody), data = try strictWireObject(wire)
            #expect(Set(data.keys) == ["ownerUserId","target","revision","expectedUpdatedAt","bodyRevision",
                "attachmentRevision","attachments","source","operationId","confirm"])
            var root = try checkedWireObject(try #require(draft)), current = try #require(root["data"] as? [String:Any])
            #expect(data["ownerUserId"] as? String == "owner")
            #expect(data["target"] as? [String:String] == current["target"] as? [String:String])
            #expect(data["revision"] as? String == current["revision"] as? String)
            #expect(data["expectedUpdatedAt"] as? String == current["updatedAt"] as? String)
            #expect(data["bodyRevision"] as? NSObject == current["bodyRevision"] as? NSObject)
            #expect(data["attachmentRevision"] as? Int == current["attachmentRevision"] as? Int)
            #expect(data["attachments"] as? NSArray == current["attachments"] as? NSArray)
            #expect(data["confirm"] as? Bool == true)
            let sourceBody = try #require(data["source"] as? [String:Any])
            #expect(Set(sourceBody.keys) == ["target","revision","attachment","copyRevision"])
            #expect(sourceBody["target"] as? [String:String] == source)
            #expect(sourceBody["revision"] as? String == sourceRevision)
            let sameSourcePin = sourceBody["attachment"] as? NSDictionary == pin as NSDictionary
            #expect(sameSourcePin)
            #expect(sourceBody["copyRevision"] as? String == "fc1." + String(repeating:"c",count:64))
            let op = try #require(data["operationId"] as? String), issued = try #require(Int(op.prefix(10)))
            let target = try #require(data["target"] as? [String:String])
            let dateText = try #require(current["updatedAt"] as? String)
            let date = try #require(MailSummaryTimestamp.parse(dateText))
            let format = ISO8601DateFormatter();format.formatOptions.insert(.withFractionalSeconds)
            let updated = format.string(from:date.addingTimeInterval(1))
            var added = pin;added["id"] = copiedID
            var files = try #require(current["attachments"] as? [[String:Any]])
            files.append(added)
            let counter = try #require(current["attachmentRevision"] as? Int) + 1
            current["attachmentRevision"] = counter;current["attachments"] = files
            current["revision"] = CreateProof.sum(wire);current["updatedAt"] = updated
            root["data"] = current
            draft = try ok(root).body
            let confirmed = try ok(["ok":true,"requestId":"fixture","data":["operation":[
                "version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts",
                "id":target["id"]!,"operationId":op,"requestSha256":CreateProof.sum(wire),"updatedAt":updated,
                "bodyRevision":data["bodyRevision"]!,"attachmentRevision":counter,"expiresAt":issued+86400,
                "action":"add","attachmentId":copiedID
            ]]])
            receipt = confirmed.body;copyCommand = wire
            if mutation == "lost" { return .init(status:503,body:Data()) }
            if mutation == "badReceipt" {
                return .init(status:200,body:bytes(String(decoding:confirmed.body,as:UTF8.self)
                    .replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#)))
            }
            return confirmed
        }
        if url.path == path + "/attachments",request.httpMethod == "GET" {
            lookups += 1
            #expect(request.httpBody == nil)
            #expect(url.query == "entityKind=draft&folder=drafts&id=c9f134cd-1329-4166-8819-1ca5a0b90560")
            let body = try #require(copyCommand),fields = try strictWireObject(body)
            #expect(request.value(forHTTPHeaderField:"X-Composition-Operation-Id") == fields["operationId"] as? String)
            #expect(request.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == CreateProof.sum(body))
            return .init(status:200,body:try #require(receipt))
        }
        #expect(!url.path.contains("/attachments/"))
        #expect(url.path != path + "/send" && !url.path.contains("/send/"))
        return try await base.reply(request)
    }
}

@Test @MainActor func adoptedForwardCopyRequiresExplicitFreshChoiceAndOneShotReceipt() async throws {
    for scenario in ["success","cancel","readerDrift","sourceDrift","pinDrift","draftDrift","lost","badReceipt",
                     "badReadback","badFileReadback","heldPin","heldReader","foreignPending","revoke"] {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let host = "copy-\(scenario.lowercased())-\(UUID().uuidString.lowercased()).synthetic.example"
        let server = ForwardCopyModelServer(host:host), origin = try SelfHostedOrigin("https://"+host)
        let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin:origin,session:session);model.compositionRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only")
        model.setMailboxEditsEnabled(true)
        await server.base.configureSource()
        await model.showCountIdentities()
        let option = try #require(model.identityCounts.options.first { $0.kind == .address })
        await model.showCounts(for:option);await model.showIdentityMail(.inbox)
        await model.openComposition(try #require(model.identityCounts.mail?.rows.first))
        await model.previewComposition(.forward,quote:true,files:[],stamp:model.composition.stamp)
        await model.confirmSourceDraft(try #require(model.composition.sourceReviewID))
        let window = model.composition.windowID
        try #require(await model.adoptCreatedDraft(creationWindowID:model.creation.windowID,editorWindowID:window))
        let draft = try #require(model.composition.selection), clean = Composition.Edit(draft)
        #expect(model.composition.hasForwardOrigin)
        #expect(model.composition.forwardCopy.phase == .idle)
        #expect(draft.attachments.isEmpty)
        #expect(await server.copies == 0)
        var dirty = clean;dirty.subject = "Unsaved local changes"
        await model.loadForwardOriginalFiles(window:window,edit:dirty)
        #expect(model.composition.forwardCopy.phase == .idle)
        #expect(await server.reads == 0)
        if scenario == "heldReader" {
            await server.set("heldReader")
            let task = Task { await model.loadForwardOriginalFiles(window:window,edit:clean) }
            for _ in 0..<200 where await server.waiting == nil { try await Task.sleep(for:.milliseconds(5)) }
            try #require(await server.waiting != nil)
            model.cancelForwardCopy(window:window)
            await server.resume();await task.value
            #expect(model.composition.forwardCopy.phase == .idle)
            #expect(await server.pins == 0)
            #expect(await server.copies == 0)
            continue
        }
        await model.loadForwardOriginalFiles(window:window,edit:clean)
        try #require(model.composition.forwardCopy.phase == .choices)
        #expect(await server.pins == 0)
        #expect(await server.copies == 0)
        #expect(!model.reviewComposition(dirty,stamp:model.composition.stamp))
        let row = try #require(model.composition.forwardCopy.rows.first)
        #expect(row.filename == "diagram.png")
        #expect(row.size == 128)
        await model.chooseForwardOriginalFile(UUID(),window:window,edit:clean)
        #expect(await server.pins == 0)
        await model.chooseForwardOriginalFile(row.id,window:window,edit:dirty)
        #expect(await server.pins == 0)
        if scenario == "heldPin" {
            await server.set("heldPin")
            let task = Task { await model.chooseForwardOriginalFile(row.id,window:window,edit:clean) }
            for _ in 0..<200 where await server.waiting == nil { try await Task.sleep(for:.milliseconds(5)) }
            try #require(await server.waiting != nil)
            model.setMailboxEditsEnabled(false)
            await server.resume();await task.value
            #expect(!model.composition.hasForwardOrigin)
            #expect(await server.copies == 0)
            continue
        }
        await model.chooseForwardOriginalFile(row.id,window:window,edit:clean)
        try #require(model.composition.forwardCopy.phase == .review)
        let review = try #require(model.composition.forwardCopy.review)
        #expect(await server.pins == 1)
        #expect(await server.copies == 0)
        await model.confirmForwardCopy(review.id,window:window,edit:dirty)
        #expect(model.composition.forwardCopy.phase == .review)
        #expect(await server.copies == 0)
        if scenario == "cancel" {
            model.cancelForwardCopy(window:window)
            #expect(model.composition.forwardCopy.phase == .idle)
            #expect(!model.composition.forwardCopy.blocksEditing)
            #expect(model.reviewComposition(dirty,stamp:model.composition.stamp))
            #expect(await server.copies == 0);continue
        }
        if scenario == "revoke" {
            model.setMailboxEditsEnabled(false);model.setMailboxEditsEnabled(true)
            await model.confirmForwardCopy(review.id,window:window,edit:clean)
            #expect(await server.copies == 0)
            #expect(!model.composition.hasForwardOrigin)
            continue
        }
        let ledger = try OperationLedger<FileProof>(origin:origin.url,owner:"owner",root:root)
        if scenario == "foreignPending" { try ledger.reserve(review.proof) }
        await server.set(scenario)
        await model.confirmForwardCopy(review.id,window:window,edit:clean)
        if ["readerDrift","sourceDrift","pinDrift","draftDrift","foreignPending"].contains(scenario) {
            #expect(await server.copies == 0)
            #expect(model.composition.forwardCopy.phase == .unavailable)
            #expect((try ledger.load() != nil) == (scenario == "foreignPending"))
            continue
        }
        #expect(await server.copies == 1)
        if ["lost","badReceipt"].contains(scenario) {
            #expect(model.composition.forwardCopy.phase == .unknown)
            #expect(model.composition.forwardCopy.blocksEditing)
            #expect(try ledger.load() == review.proof)
            let marker = try JSONEncoder().encode(review.proof)
            #expect(!String(decoding:marker,as:UTF8.self).contains("diagram.png"))
            #expect(!model.reviewComposition(dirty,stamp:model.composition.stamp))
            await model.confirmForwardCopy(review.id,window:window,edit:clean)
            #expect(await server.copies == 1)
            await server.set("");await model.lookupForwardCopy(window:window)
            #expect(await server.lookups == 1)
        }
        #expect(try ledger.load() == nil)
        if ["badReadback","badFileReadback"].contains(scenario) {
            #expect(model.composition.state == .confirmed)
            #expect(model.composition.selection == nil)
            #expect(await server.copies == 1)
            #expect(await server.lookups == 0)
            continue
        }
        #expect(model.composition.state == .editing)
        #expect(model.composition.windowID == window)
        #expect(model.composition.forwardCopy.phase == .idle)
        #expect(model.composition.forwardCopy.didCopy)
        let fresh = try #require(model.composition.selection)
        #expect(fresh.reference == draft.reference)
        #expect(fresh.revision != draft.revision)
        #expect(fresh.body == draft.body)
        #expect(fresh.to == draft.to)
        #expect(fresh.attachments.count == 1)
        #expect(fresh.attachments.first?.filename == "diagram.png")
        #expect(!clean.hasChanges(from:fresh))
        #expect(model.reviewComposition(dirty,stamp:model.composition.stamp))
        #expect(await server.copies == 1)
        #expect(await server.base.patchCount == 0)
    }
}

@Test @MainActor func adoptedSentForwardCopiesOnlyExplicitVerifiedFile() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    let host = "sent-copy-\(UUID().uuidString.lowercased()).synthetic.example"
    let server = ForwardCopyModelServer(host:host,sent:true), origin = try SelfHostedOrigin("https://"+host)
    let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
    let model = SelfHostedInbox(origin:origin,session:session);model.compositionRoot = root
    await model.signIn(username:"fixture",password:"synthetic-only")
    model.setMailboxEditsEnabled(true)
    await model.showCountIdentities()
    let option = try #require(model.identityCounts.options.first { $0.kind == .address })
    await model.showCounts(for:option);await model.showIdentityMail(.sent)
    let sourceRow = try #require(model.identityCounts.mail?.rows.first)
    #expect(sourceRow.compositionSource?.target.folder == "sent")
    await model.openComposition(sourceRow)
    await model.previewComposition(.forward,quote:true,files:[],stamp:model.composition.stamp)
    await model.confirmSourceDraft(try #require(model.composition.sourceReviewID))
    let window = model.composition.windowID
    try #require(await model.adoptCreatedDraft(creationWindowID:model.creation.windowID,editorWindowID:window))
    let previous = try #require(model.composition.selection), edit = Composition.Edit(previous)
    #expect(previous.subject == "Fwd: Sent tickets")
    #expect(model.composition.adoptedForwardOrigin?.source.target.id == "sent-1")
    #expect(previous.attachments.isEmpty)
    #expect(await server.reads == 0)
    #expect(await server.copies == 0)
    await model.loadForwardOriginalFiles(window:window,edit:edit)
    let row = try #require(model.composition.forwardCopy.rows.first)
    #expect(row.filename == "diagram.png")
    #expect(await server.pins == 0)
    await model.chooseForwardOriginalFile(row.id,window:window,edit:edit)
    let review = try #require(model.composition.forwardCopy.review)
    #expect(review.original.choice.target.folder == "sent")
    #expect(review.original.choice.target.id == "sent-1")
    #expect(review.original.choice.sha256 == review.original.attachment.sha256)
    #expect(await server.copies == 0)
    await model.confirmForwardCopy(review.id,window:window,edit:edit)
    let current = try #require(model.composition.selection)
    #expect(model.composition.state == .editing)
    #expect(model.composition.windowID == window)
    #expect(model.composition.forwardCopy.didCopy)
    #expect(current.attachments.first?.filename == "diagram.png")
    #expect(current.reference == previous.reference)
    #expect(!edit.hasChanges(from:current))
    #expect(await server.sentCreates == 1)
    #expect(await server.reads == 3)
    #expect(await server.pins == 2)
    #expect(await server.copies == 1)
    #expect(await server.lookups == 0)
}

/// Synthetic current adopted draft with the existing binary file mutation
/// protocol and receipt GET. Actual mail/provider paths are never allowed.
private actor AdoptedLocalFilesServer {
    let base: UnifiedServer
    private let path = "/api/workspace/composition/v1"
    private let id = "fd912079-fa8c-4877-ba65-342ad97a7c28"
    private let payload = Data("Synthetic selected text.".utf8)
    private var draft: Data?
    private var fileName: String?
    private var fileReceipt: Data?
    private var fileOperation: String?
    private var fileHash: String?
    var posts = 0, lookups = 0, exports = 0, textSaves = 0, capabilityReads = 0, lineageReads = 0
    var mutation = ""
    var hold: CheckedContinuation<Void,Never>?
    init(host: String) { base = UnifiedServer(host:host) }
    func set(_ value: String) { mutation = value }
    func release() { hold?.resume();hold = nil }
    private var pins: [[String:Any]] {
        fileName.map { [["id":id,"filename":$0,"contentType":"text/plain","size":payload.count,"sha256":CreateProof.sum(payload)]] } ?? []
    }
    private func wire(_ object: [String:Any]) throws -> PREPasswordSession.Reply {
        .init(status:200,body:try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys,.withoutEscapingSlashes]))
    }
    private func version() throws -> ([String:Any],[String:Any]) {
        let envelope = try strictWireObject(try #require(draft))
        return (envelope,try #require(envelope["data"] as? [String:Any]))
    }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        #expect(url.host == base.host)
        if url.path == path + "/selection",let body = request.httpBody,
           let target = try strictWireObject(body)["target"] as? [String:String],target["entityKind"] == "draft" {
            if posts != 0 || textSaves != 0 {
                var (root,current) = try version()
                if mutation == "badReadback" { current["body"] = "Unexpected change" }
                if mutation == "badPin" {
                    var wrong = pins;wrong[0]["sha256"] = String(repeating:"f",count:64)
                    current["attachments"] = wrong
                }
                root["data"] = current
                return try wire(root)
            }
            let response = try await base.reply(request)
            draft = response.body
            if mutation == "staleBeforeConfirm" {
                var (root,current) = try version();current["body"] = "Unexpected change";root["data"] = current
                return try wire(root)
            }
            if mutation == "heldSelection" { await withCheckedContinuation { hold = $0 } }
            return response
        }
        if url.path == path + "/attachments",request.httpMethod == "POST" {
            posts += 1
            #expect(url.query == nil)
            #expect(request.value(forHTTPHeaderField:"Content-Type") == "application/octet-stream")
            let frame = try #require(request.httpBody)
            try #require(frame.count >= 4)
            let n = frame.prefix(4).reduce(0) { $0*256+Int($1) }
            try #require(n > 0 && frame.count >= n+4)
            let fields = try strictWireObject(frame.subdata(in:4..<(4+n)))
            let bytes = Data(frame.dropFirst(4+n))
            var (root,current) = try version()
            #expect(Set(fields.keys) == ["ownerUserId","target","operationId","revision","expectedUpdatedAt",
                                         "bodyRevision","attachmentRevision","attachments","change"])
            #expect(fields["target"] as? [String:String] == current["target"] as? [String:String])
            #expect(fields["ownerUserId"] as? String == "owner")
            #expect(fields["revision"] as? String == current["revision"] as? String)
            #expect(fields["expectedUpdatedAt"] as? String == current["updatedAt"] as? String)
            #expect(fields["bodyRevision"] as? NSObject == current["bodyRevision"] as? NSObject)
            #expect(fields["attachmentRevision"] as? Int == current["attachmentRevision"] as? Int)
            let samePins = fields["attachments"] as? NSArray == pins as NSArray
            #expect(samePins)
            let change = try #require(fields["change"] as? [String:Any]),action = try #require(change["action"] as? String)
            switch action {
            case "add":
                #expect(fileName == nil)
                #expect(Set(change.keys) == ["action","filename","contentType","size","sha256"])
                #expect(change["filename"] as? String == "picked.txt")
                #expect(change["contentType"] as? String == "text/plain")
                #expect(change["size"] as? Int == payload.count)
                #expect(bytes == payload)
                #expect(change["sha256"] as? String == CreateProof.sum(payload))
                fileName = "picked.txt"
            case "rename":
                #expect(fileName == "picked.txt")
                #expect(Set(change.keys) == ["action","attachmentId","filename"])
                #expect(change["attachmentId"] as? String == id)
                #expect(change["filename"] as? String == "renamed.txt")
                #expect(bytes.isEmpty);fileName = "renamed.txt"
            case "remove":
                #expect(fileName == "renamed.txt")
                #expect(Set(change.keys) == ["action","attachmentId"])
                #expect(change["attachmentId"] as? String == id)
                #expect(bytes.isEmpty);fileName = nil
            default: Issue.record("Unexpected attachment action");return .init(status:400,body:Data())
            }
            let op = try #require(fields["operationId"] as? String),issued = try #require(Int(op.prefix(10)))
            let prior = try #require(current["updatedAt"] as? String),date = try #require(MailSummaryTimestamp.parse(prior))
            let format = ISO8601DateFormatter();format.formatOptions.insert(.withFractionalSeconds)
            let updated = format.string(from:date.addingTimeInterval(1)),counter = try #require(current["attachmentRevision"] as? Int)+1
            let digest = CreateProof.sum(frame)
            current["revision"] = digest;current["updatedAt"] = updated;current["attachmentRevision"] = counter
            current["attachments"] = pins;root["data"] = current
            draft = try wire(root).body
            let target = try #require(current["target"] as? [String:String])
            let receipt = try wire(["ok":true,"requestId":"fixture","data":["operation":[
                "version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts",
                "id":target["id"]!,"operationId":op,"requestSha256":digest,"updatedAt":updated,
                "bodyRevision":current["bodyRevision"]!,"attachmentRevision":counter,"expiresAt":issued+86400,
                "action":action,"attachmentId":id
            ]]])
            fileReceipt = receipt.body;fileOperation = op;fileHash = digest
            if mutation == "lost" || mutation == "closeUnknown" { return .init(status:503,body:Data()) }
            if mutation == "badReceipt" {
                return .init(status:200,body:Data(String(decoding:receipt.body,as:UTF8.self)
                    .replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#).utf8))
            }
            if mutation == "heldReceipt" { await withCheckedContinuation { hold = $0 } }
            return receipt
        }
        if url.path == path + "/attachments",request.httpMethod == "GET" {
            lookups += 1
            #expect(url.query == "entityKind=draft&folder=drafts&id=c9f134cd-1329-4166-8819-1ca5a0b90560")
            #expect(request.httpBody == nil)
            #expect(request.value(forHTTPHeaderField:"X-Composition-Operation-Id") == fileOperation)
            #expect(request.value(forHTTPHeaderField:"X-Composition-Request-SHA256") == fileHash)
            return .init(status:200,body:try #require(fileReceipt))
        }
        if url.path == path + "/attachments/export" {
            exports += 1
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField:"Range") == nil)
            let requestBody = try #require(request.httpBody)
            let fields = try strictWireObject(requestBody),(_,current) = try version()
            #expect(Set(fields.keys) == ["ownerUserId","target","revision","expectedUpdatedAt","bodyRevision","attachmentRevision","attachments","attachmentId"])
            #expect(fields["ownerUserId"] as? String == "owner")
            #expect(fields["target"] as? [String:String] == current["target"] as? [String:String])
            #expect(fields["revision"] as? String == current["revision"] as? String)
            #expect(fields["expectedUpdatedAt"] as? String == current["updatedAt"] as? String)
            #expect(fields["bodyRevision"] as? NSObject == current["bodyRevision"] as? NSObject)
            #expect(fields["attachmentRevision"] as? Int == current["attachmentRevision"] as? Int)
            let samePins = fields["attachments"] as? NSArray == pins as NSArray
            #expect(samePins)
            #expect(fields["attachmentId"] as? String == id)
            let name = try #require(fileName),disposition = try #require(DraftFileExport.disposition(name))
            return .init(status:200,body:payload,fileHeaders:[
                "content-type":"application/octet-stream","content-length":String(payload.count),
                "content-disposition":disposition,"content-digest":"sha-256=:\(Data(SHA256.hash(data:payload)).base64EncodedString()):",
                "x-attachment-id":id,"x-attachment-revision":"d1."+(try #require(current["revision"] as? String)),
                "cache-control":"private, no-store","x-content-type-options":"nosniff",
                "content-security-policy":"default-src 'none'; sandbox","referrer-policy":"no-referrer"
            ])
        }
        if url.path == path,request.httpMethod == "PATCH",posts > 0 {
            textSaves += 1
            let frame = try #require(request.httpBody),fields = try strictWireObject(frame)
            var (root,current) = try version()
            #expect(fields["revision"] as? String == current["revision"] as? String)
            #expect(fields["expectedUpdatedAt"] as? String == current["updatedAt"] as? String)
            #expect(fields["attachmentRevision"] as? Int == current["attachmentRevision"] as? Int)
            #expect(fields["attachmentIds"] as? [String] == pins.compactMap { $0["id"] as? String })
            let patch = try #require(fields["patch"] as? [String:Any])
            #expect(Set(patch.keys) == ["subject"])
            current["subject"] = patch["subject"]
            let op = try #require(fields["operationId"] as? String),issued = try #require(Int(op.prefix(10)))
            let prior = try #require(current["updatedAt"] as? String),date = try #require(MailSummaryTimestamp.parse(prior))
            let format = ISO8601DateFormatter();format.formatOptions.insert(.withFractionalSeconds)
            let updated = format.string(from:date.addingTimeInterval(1)),digest = CreateProof.sum(frame)
            current["revision"] = digest;current["updatedAt"] = updated;root["data"] = current
            draft = try wire(root).body
            let target = try #require(current["target"] as? [String:String])
            return try wire(["ok":true,"requestId":"fixture","data":["operation":[
                "version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"draft","folder":"drafts",
                "id":target["id"]!,"operationId":op,"requestSha256":digest,"updatedAt":updated,
                "bodyRevision":current["bodyRevision"]!,"attachmentRevision":current["attachmentRevision"]!,
                "expiresAt":issued+86400
            ]]])
        }
        #if FLAREMAIL_REAL_V2
        if url.path == "/api/workspace/composition/v2/draft-lineage" {
            lineageReads += 1
            let scope = try DraftLineageSessionTransport.inspect(request,origin:try SelfHostedOrigin("https://"+base.host))
            guard case .classification(let owner,let target,let revision) = scope else { throw PREPasswordSession.Failure.invalidResponse }
            let (_,current) = try version()
            #expect(owner == "owner" && current["revision"] as? String == revision && current["target"] as? [String:String] == target.fields)
            return try wire(["ok":true,"requestId":"fixture","data":["version":1,"action":"draft-lineage","ownerUserId":owner,
                "target":target.fields,"revision":revision,"kind":"manual"]])
        }
        #endif
        if url.path == "/api/workspace/composition/v2/send/preflight",request.httpMethod == "GET" {
            capabilityReads += 1
            #expect(request.httpBody == nil)
            return try wire(["ok":true,"requestId":"fixture","data":["version":2,"action":"real-send","simulation":false,"available":true]])
        }
        if url.path.contains("/send/") || url.path.hasSuffix("/send") {
            Issue.record("Attachment management cannot submit a send request")
            return .init(status:404,body:Data())
        }
        #expect(!url.path.contains("/attachments/"))
        return try await base.reply(request)
    }
}

@Test @MainActor func adoptedLocalFilesSameEditorAndOneShotRecovery() async throws {
    for scenario in ["new","reply","forward","lost","badReceipt","badReadback","badPin","closeUnknown",
                     "heldReceipt","heldSelection","staleBeforeConfirm","revoke","cancel"] {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let host = "local-file-\(UUID().uuidString.lowercased()).synthetic.example"
        let server = AdoptedLocalFilesServer(host:host),origin = try SelfHostedOrigin("https://"+host)
        let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin:origin,session:session);model.compositionRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only")
        model.setMailboxEditsEnabled(true)
        let editor = model.composition.windowID
        if ["reply","forward"].contains(scenario) {
            await server.base.configureSource()
            await model.showCountIdentities()
            await model.showCounts(for:try #require(model.identityCounts.options.first { $0.kind == .address }))
            await model.showIdentityMail(.inbox)
            await model.openComposition(try #require(model.identityCounts.mail?.rows.first))
            await model.previewComposition(scenario == "reply" ? .reply : .forward,quote:true,files:[],stamp:model.composition.stamp)
            await model.confirmSourceDraft(try #require(model.composition.sourceReviewID))
        } else {
            await model.openCreation()
            var new = DraftCreation.Fields();new.senderID = "addr";new.subject = "Sample title";new.body = "Original body"
            new.to = [.init(email:"reader@example.test")]
            try #require(model.reviewCreation(new));await model.confirmCreation(try #require(model.creation.review?.id))
        }
        try #require(await model.adoptCreatedDraft(creationWindowID:model.creation.windowID,editorWindowID:editor))
        let initial = try #require(model.composition.selection), clean = Composition.Edit(initial)
        var dirty = clean;dirty.subject += " unsaved"
        #expect(model.beginAdoptedDraftFiles(editor:editor,edit:dirty) == nil)
        #expect(!model.adoptedDraftFilesActive)
        let window = try #require(model.beginAdoptedDraftFiles(editor:editor,edit:clean))
        #expect(model.adoptedDraftFilesActive)
        #expect(model.beginAdoptedDraftFiles(editor:editor,edit:clean) == nil)
        #expect(!model.reviewComposition(dirty,stamp:model.composition.stamp))
        #if FLAREMAIL_REAL_V2
        await model.probeRealSend(window:editor)
        #expect(model.realSend.phase == .idle)
        #expect(await server.capabilityReads == 0);#expect(await server.lineageReads == 0)
        #endif
        if scenario == "forward" {
            await model.loadForwardOriginalFiles(window:editor,edit:clean)
            #expect(model.composition.forwardCopy.phase == .idle)
            // A denied source-copy attempt leaves the active file sheet untouched.
        }
        if scenario == "heldSelection" {
            await server.set("heldSelection")
            let open = Task { await model.loadAdoptedDraftFiles(window:window) }
            for _ in 0..<200 where await server.hold == nil { try await Task.sleep(for:.milliseconds(5)) }
            try #require(await server.hold != nil)
            model.closeDraftFiles(window)
            await server.release();await open.value
            #expect(!model.adoptedDraftFilesActive)
            #expect(model.composition.state == .editing)
            #expect(await server.posts == 0)
            continue
        }
        await model.loadAdoptedDraftFiles(window:window)
        try #require(model.draftFiles.phase == .ready)
        #expect(model.draftFiles.files.isEmpty)
        let file = root.appending(path:"picked.txt")
        try Data("Synthetic selected text.".utf8).write(to:file)
        // Real scope handling stays in the existing picker; inject only an
        // app-owned synthetic file snapshot into the same review action.
        model.prepareFileReview(.add("picked.txt","text/plain",try DraftFileImport.snapshot(file)),window:window)
        let review = try #require(model.draftFiles.review)
        #expect(await server.posts == 0)
        if scenario == "cancel" {
            model.cancelDraftFileReview(window:window);model.closeDraftFiles(window)
            #expect(model.composition.state == .editing)
            #expect(model.reviewComposition(dirty,stamp:model.composition.stamp))
            #expect(await server.posts == 0)
            continue
        }
        if scenario == "revoke" {
            model.setMailboxEditsEnabled(false)
            await model.confirmDraftFile(review.id,window:window)
            #expect(await server.posts == 0)
            #expect(!model.adoptedDraftFilesActive)
            continue
        }
        await server.set(scenario)
        let ledger = try OperationLedger<FileProof>(origin:origin.url,owner:"owner",root:root)
        if scenario == "heldReceipt" {
            let writing = Task { await model.confirmDraftFile(review.id,window:window) }
            for _ in 0..<200 where await server.hold == nil { try await Task.sleep(for:.milliseconds(5)) }
            try #require(await server.hold != nil)
            model.closeDraftFiles(window)
            #expect(model.composition.attachmentRecoveryRequired)
            #expect(model.composition.selection == nil)
            await server.release();await writing.value
            #expect(try ledger.load() == review.proof)
            await model.lookupDraftFileReceipt(window:model.draftFiles.id)
            #expect(await server.lookups == 1)
            #expect(try ledger.load() == nil)
            #expect(model.composition.selection == nil)
            continue
        }
        await model.confirmDraftFile(review.id,window:window)
        if scenario == "staleBeforeConfirm" {
            #expect(model.draftFiles.phase == .blocked)
            #expect(await server.posts == 0)
            #expect(try ledger.load() == nil)
            continue
        }
        #expect(await server.posts == 1)
        if ["lost","badReceipt","closeUnknown"].contains(scenario) {
            #expect(model.draftFiles.phase == .unknown)
            #expect(try ledger.load() == review.proof)
            #expect(model.adoptedDraftFilesActive)
            #expect(!model.reviewComposition(dirty,stamp:model.composition.stamp))
            await model.confirmDraftFile(review.id,window:window)
            #expect(await server.posts == 1)
            if scenario == "closeUnknown" {
                model.closeDraftFiles(window)
                #expect(model.composition.attachmentRecoveryRequired)
                #expect(model.composition.state == .unavailable)
                #expect(model.composition.selection == nil)
                await server.set("");await model.lookupDraftFileReceipt(window:model.draftFiles.id)
                #expect(await server.lookups == 1)
                #expect(try ledger.load() == nil)
                #expect(model.composition.selection == nil)
                continue
            }
            await server.set("");await model.lookupDraftFileReceipt(window:window)
            #expect(await server.lookups == 1)
        }
        #expect(try ledger.load() == nil)
        if ["badReadback","badPin"].contains(scenario) {
            #expect(model.composition.state == .confirmed)
            #expect(model.composition.selection == nil)
            #expect(model.draftFiles.phase == .confirmed)
            #expect(!model.draftFiles.mayReselect)
            continue
        }
        try #require(model.draftFiles.phase == .ready)
        #expect(model.draftFiles.adoptedDidChange)
        #expect(model.composition.windowID == editor)
        let added = try #require(model.composition.selection),picked = try #require(added.attachments.first)
        #expect(added.reference == initial.reference)
        #expect(added.body == initial.body)
        #expect(added.to == initial.to)
        #expect(picked.filename == "picked.txt")
        #expect(!clean.hasChanges(from:added))
        await model.previewDraftFile(picked.id,window:window)
        #expect(model.draftFilePresentation == .text("Synthetic selected text."))
        await model.prepareDraftFileCopy(window:window)
        let staged = try #require(model.draftFileCopyURL(window:window))
        #expect(try Data(contentsOf:staged) == Data("Synthetic selected text.".utf8))
        model.dismissDraftPreview(window:window)
        #expect(!FileManager.default.fileExists(atPath:staged.path))
        #expect(await server.exports == 1)
        model.renameDraftFile(picked.id,to:"renamed.txt",window:window)
        await model.confirmDraftFile(try #require(model.draftFiles.review?.id),window:window)
        #expect(model.draftFiles.phase == .ready)
        #expect(model.composition.selection?.attachments.first?.filename == "renamed.txt")
        let priorStamp = model.composition.stamp
        model.closeDraftFiles(window)
        #expect(!model.adoptedDraftFilesActive)
        #expect(model.composition.state == .editing)
        #expect(model.composition.stamp != priorStamp)
        #if FLAREMAIL_REAL_V2
        if scenario == "new" {
            await model.probeRealSend(window:editor)
            #expect(model.realSend.offersSend)
            #expect(model.realSend.requirement == nil)
            #expect(await server.capabilityReads == 1);#expect(await server.lineageReads == 1)
        }
        #endif
        #expect(model.reviewComposition(dirty,stamp:model.composition.stamp))
        await model.confirmComposition(try #require(model.composition.review?.id))
        #expect(model.composition.state == .editing)
        #expect(await server.textSaves == 1)
        let changed = try #require(model.composition.selection)
        #expect(changed.subject == dirty.subject)
        #expect(changed.attachments.first?.filename == "renamed.txt")
        let reopened = try #require(model.beginAdoptedDraftFiles(editor:editor,edit:.init(changed)))
        await model.loadAdoptedDraftFiles(window:reopened)
        model.removeDraftFile(picked.id,window:reopened)
        await model.confirmDraftFile(try #require(model.draftFiles.review?.id),window:reopened)
        #expect(model.draftFiles.phase == .ready)
        #expect(model.composition.selection?.attachments.isEmpty == true)
        #expect(model.composition.selection?.subject == dirty.subject)
        model.closeDraftFiles(reopened)
        #expect(model.composition.state == .editing)
        #expect(model.composition.windowID == editor)
        #expect(await server.posts == 3)
        #if FLAREMAIL_REAL_V2
        if scenario == "new" {
            await model.probeRealSend(window:editor)
            #expect(model.realSend.offersSend)
            #expect(model.realSend.requirement == nil)
            #expect(await server.capabilityReads == 2);#expect(await server.lineageReads == 2)
        } else {
            #expect(await server.capabilityReads == 0);#expect(await server.lineageReads == 0)
        }
        #else
        #expect(await server.capabilityReads == 0);#expect(await server.lineageReads == 0)
        #endif
        #expect(try ledger.load() == nil)
    }
}

#if FLAREMAIL_REAL_V2
private actor ComposerRealServer {
    let upstream: UnifiedServer
    let reopened: DCServer
    let origin: SelfHostedOrigin
    init(host: String = "real-v2-composer.synthetic.example") {
        upstream = UnifiedServer(host:host);reopened = DCServer(host:host)
        origin = try! SelfHostedOrigin("https://" + host)
    }
    var scenario = ""
    var counts = [0,0,0,0]
    var selectionReads = 0
    var lineageReads = 0
    var lastSelection: Data?
    var proof: RealSendProof?
    var previewHash: String?
    var operation: String?
    private var hold: CheckedContinuation<Void,Never>?
    func isHolding() -> Bool { hold != nil }
    func release() { hold?.resume();hold = nil }
    func set(_ name: String) { scenario = name }
    func tally() -> [Int] { counts }
    func selectionCount() -> Int { selectionReads }
    func lineageCount() -> Int { lineageReads }
    func setOriginalProof(_ value: RealSendProof) { proof = value }
    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        func envelope(_ values: [String:Any]) throws -> PREPasswordSession.Reply {
            .init(status:200,body:try JSONSerialization.data(withJSONObject:["ok":true,"data":values,"requestId":"fixture"]))
        }
        if request.url?.path == "/api/workspace/composition/v2/draft-lineage" {
            lineageReads += 1
            let query = try DraftLineageSessionTransport.inspect(request,origin:origin)
            guard case .classification(let owner,let target,let revision) = query else { throw PREPasswordSession.Failure.invalidResponse }
            let raw = try strictWireObject(try #require(lastSelection))
            let selected = try #require(raw["data"] as? [String:Any])
            #expect(owner == "owner" && selected["target"] as? [String:String] == target.fields && selected["revision"] as? String == revision)
            let kind: String
            switch scenario {
            case "forward","reopenedForward": kind = "forward"
            case "reply","replyNoParent","replyThreadChanged","reopenedReply","lineageKindMismatch": kind = "reply"
            case "replyAll","reopenedReplyAll": kind = "replyAll"
            case "reopenedUnknown","lineageUnknown": kind = "unknown"
            case "lineageChangesBeforeReview" where lineageReads > 1: kind = "unknown"
            case "lineageChangesBeforeConfirm" where lineageReads > 2: kind = "forward"
            default: kind = "manual"
            }
            let echoedOwner = scenario == "lineageMalformed" ? "foreign" : owner
            if ["lineageMissing","reopenedPending"].contains(scenario) { return .init(status:404,body:Data()) }
            if scenario == "revokeDuringLineage" && lineageReads == 2 { await withCheckedContinuation { hold = $0 } }
            return try envelope(["version":1,"action":"draft-lineage","ownerUserId":echoedOwner,
                                 "target":target.fields,"revision":revision,"kind":kind])
        }
        guard request.url?.path.hasPrefix(RealSendWire.path) == true else {
            let response = scenario.hasPrefix("reopened") ? try await reopened.reply(request) : try await upstream.reply(request)
            if request.url?.path == "/api/workspace/composition/v1/selection" {
                selectionReads += 1;lastSelection = response.body
            }
            return response
        }
        let checked = try RealSendTransport.inspect(request,origin:origin)
        func accepted(_ proof: RealSendProof) throws -> PREPasswordSession.Reply {
            let time = "2026-12-29T00:00:00.000Z"
            return try envelope(["operation":["version":2,"action":"real-send","simulation":false,
                "ownerUserId":"owner","entityKind":"draft","folder":"drafts","id":proof.draftID,
                "operationId":proof.operation,"requestSha256":proof.hash,"previewSha256":proof.previewHash,
                "outcome":"accepted","reservedAt":time,"claimedAt":time,"draftConsumed":true,
                "handoffObserved":true,"observedAt":time,"messageId":proof.draftID,"reason":NSNull(),
                "remoteStatus":202,"providerMessageId":"12345678-1234-4abc-8def-123456789abc","retryAllowed":false]])
        }
        switch checked.kind {
        case .capability:
            counts[0] += 1
            if ["unavailable","reopenedPending"].contains(scenario) { return .init(status:503,body:Data()) }
            if scenario == "malformed" { return try envelope(["version":2,"action":"real-send","simulation":false,"available":1]) }
            return try envelope(["version":2,"action":"real-send","simulation":false,"available":true])
        case .preflight:
            counts[1] += 1
            let raw = try strictWireObject(try #require(request.httpBody))
            let target = try #require(raw["target"] as? [String:String])
            let id = try #require(target["id"]), op = try #require(raw["operationId"] as? String)
            let revision = try #require(raw["revision"] as? String)
            let stored: [String:Any]
            if scenario.hasPrefix("reopened") {
                let data = try strictWireObject(try #require(lastSelection))
                var value = try #require(data["data"] as? [String:Any])
                value["bcc"] = [["name":"","email":"blind@example.test"]]
                stored = value
            } else { stored = try strictWireObject(try #require(await upstream.initial)) }
            let bcc = stored["bcc"] as? [[String:String]] ?? []
            guard raw["bcc"] as? [[String:String]] == bcc else { return .init(status:409,body:Data()) }
            let to = try #require(stored["to"] as? [[String:String]]), cc = try #require(stored["cc"] as? [[String:String]])
            #expect(raw["to"] as? [[String:String]] == to)
            #expect(raw["cc"] as? [[String:String]] == cc)
            let subject = try #require(stored["subject"] as? String), body = try #require(stored["body"] as? String)
            let identity = String(repeating:"b",count:64), payload = String(repeating:"c",count:64), objects = String(repeating:"d",count:64)
            let message = "<\(op)@example.test>", text = body.trimmingCharacters(in:.whitespacesAndNewlines) + "\n\nSynthetic signature"
            let parent = ["manualThread","replyThreadChanged"].contains(scenario) ? "<wrong@example.test>" : stored["inReplyTo"] as? String
            let refs = ["manualThread","replyThreadChanged"].contains(scenario) ? parent : stored["references"] as? String
            var frames: [String?] = ["flaremail-confirmed-real-v2","owner",op,"draft",id,"drafts","addr","domain",revision,identity,"Owner","owner@example.test"]
            for role in [to,cc,bcc,[]] { frames += [String(role.count)] + role.flatMap { [$0["name"],$0["email"]] } }
            frames += [subject,text,message,parent,refs,"0",payload,objects]
            var framed = Data()
            for value in frames {
                if let value { framed.append(Data("\(value.utf8.count):".utf8));framed.append(Data(value.utf8)) }
                else { framed.append(Data("-:".utf8)) }
            }
            let digest = SHA256.hash(data:framed).map { String(format:"%02x",$0) }.joined()
            previewHash = digest;operation = op
            if scenario == "revokeDuringPreflight" { await withCheckedContinuation { hold = $0 } }
            return try envelope(["preview":["version":2,"simulation":false,"ownerUserId":"owner","entityKind":"draft","id":id,"folder":"drafts","addressId":"addr","domainId":"domain","revision":revision,"identityRevision":identity,"operationId":op,
                "from":["name":"Owner","email":"owner@example.test"],"to":to,"cc":cc,"bccCount":bcc.count,"replyTo":[],"subject":subject,"text":text,"messageId":message,"inReplyTo":parent as Any? ?? NSNull(),"references":refs as Any? ?? NSNull(),"attachments":[],"payloadSha256":payload,"objectPinsSha256":objects,"previewSha256":digest]])
        case .confirmation:
            counts[2] += 1
            let raw = try strictWireObject(try #require(request.httpBody))
            let confirmed = raw["confirm"] as? Bool, preview = raw["previewSha256"] as? String, operationEcho = raw["operationId"] as? String
            #expect(confirmed == true && preview == previewHash && operationEcho == operation)
            let expected = RealSendProof(scope:RealSendWire.scope(origin,"owner"),operation:try #require(checked.operation),hash:try #require(checked.requestSHA),draftID:try #require(checked.draftID),previewHash:try #require(checked.previewSHA),owner:"owner",addressID:"addr",domainID:"domain")
            #expect(checked.matches(expected,origin:origin,owner:"owner"));proof = expected
            if scenario == "revokeAfterReserve" { await withCheckedContinuation { hold = $0 } }
            if scenario == "lost" { throw URLError(.networkConnectionLost) }
            if scenario == "wrongReceipt" { return try envelope(["operation":["version":2]]) }
            return try accepted(expected)
        case .lookup:
            counts[3] += 1
            let expected = try #require(proof)
            #expect(checked.matches(expected,origin:origin,owner:"owner"))
            if scenario == "terminalLookupUnavailable" { return .init(status:503,body:Data()) }
            return try accepted(expected)
        }
    }
}

@Test @MainActor func realSendComposerAdoptedReviewAndRecovery() async throws {
    for scenario in ["success","unavailable","malformed","dirty","bccWrong","cancel","stale","revoke","lost","wrongReceipt","manualThread","ownerChangedBeforeReview","revokeDuringPreflight","revokeAfterReserve",
                     "lineageUnknown","lineageMissing","lineageMalformed","lineageKindMismatch",
                     "lineageChangesBeforeReview","lineageChangesBeforeConfirm","revokeDuringLineage"] {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let server = ComposerRealServer(), origin = server.origin
        let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin:origin,session:session);model.compositionRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only")
        model.setMailboxEditsEnabled(true)
        let editor = model.composition.windowID
        await model.openCreation()
        var fields = DraftCreation.Fields();fields.senderID = "addr";fields.subject = "Sample title";fields.body = "Original body"
        fields.to = [.init(name:"Visible",email:"visible@example.test")];fields.cc = [.init(email:"copy@example.test")];fields.bcc = [.init(email:"blind@example.test")]
        try #require(model.reviewCreation(fields));await model.confirmCreation(try #require(model.creation.review?.id))
        try #require(await model.adoptCreatedDraft(creationWindowID:model.creation.windowID,editorWindowID:editor))
        let draft = try #require(model.composition.selection), store = try RealSendStore(origin:origin,owner:"owner",root:root)
        await server.set(scenario);await model.probeRealSend(window:editor)
        if ["unavailable","malformed"].contains(scenario) {
            #expect(model.realSend.phase == .unavailable);#expect(await server.tally() == [1,0,0,0])
            #expect(await server.lineageCount() == 0);continue
        }
        if ["lineageUnknown","lineageMissing","lineageMalformed","lineageKindMismatch"].contains(scenario) {
            #expect(model.realSend.phase == .unavailable);#expect(await server.tally() == [1,0,0,0])
            #expect(await server.lineageCount() == 1);#expect(try store.pending() == nil);continue
        }
        try #require(model.realSend.offersSend);#expect(await server.lineageCount() == 1)
        var edit = Composition.Edit(draft)
        if scenario == "dirty" { edit.subject = "Unsaved title" }
        let bcc = [Composition.Person(email:scenario == "bccWrong" ? "wrong@example.test" : "blind@example.test")]
        if scenario == "ownerChangedBeforeReview" { await server.upstream.set("ownerBOM") }
        if ["revokeDuringPreflight","revokeDuringLineage"].contains(scenario) {
            let frozenEdit = edit
            let preparing = Task { await model.prepareRealSend(window:editor,edit:frozenEdit,bcc:bcc) }
            for _ in 0..<200 where !(await server.isHolding()) { try await Task.sleep(for:.milliseconds(5)) }
            try #require(await server.isHolding())
            model.setMailboxEditsEnabled(false);model.setMailboxEditsEnabled(true)
            await server.release();await preparing.value
            #expect(model.realSend.preview == nil && model.realSend.phase == .idle)
            #expect(await server.tally() == [1,scenario == "revokeDuringLineage" ? 0 : 1,0,0])
            #expect(await server.lineageCount() == 2);#expect(try store.pending() == nil);continue
        }
        await model.prepareRealSend(window:editor,edit:edit,bcc:bcc)
        if scenario == "ownerChangedBeforeReview" {
            #expect(model.realSend.preview == nil && model.realSend.inputRejected)
            #expect(await server.tally() == [1,0,0,0]);continue
        }
        if scenario == "dirty" { #expect(await server.tally() == [1,0,0,0]);#expect(await server.lineageCount() == 1);continue }
        if scenario == "lineageChangesBeforeReview" {
            #expect(model.realSend.phase == .unavailable && model.realSend.preview == nil)
            #expect(await server.tally() == [1,0,0,0]);#expect(await server.lineageCount() == 2);#expect(try store.pending() == nil);continue
        }
        if ["bccWrong","manualThread"].contains(scenario) {
            #expect(model.realSend.phase == .ready && model.realSend.inputRejected && model.realSend.preview == nil)
            #expect(await server.tally() == [1,1,0,0]);#expect(try store.pending() == nil);continue
        }
        let review = try #require(model.realSend.preview)
        #expect(review.bcc == bcc && review.to == fields.to && review.cc == fields.cc)
        #expect(review.text == "Original body\n\nSynthetic signature")
        #expect(await server.tally() == [1,1,0,0]);#expect(try store.pending() == nil)
        if scenario == "cancel" {
            model.cancelRealSendReview(window:editor);await model.confirmRealSend(window:editor,reviewID:review.id)
            #expect(model.realSend.phase == .ready && model.realSend.preview == nil)
            #expect(await server.tally() == [1,1,0,0]);continue
        }
        if scenario == "stale" { await server.upstream.set("bodyChanged") }
        if scenario == "revoke" { model.setMailboxEditsEnabled(false);model.setMailboxEditsEnabled(true) }
        if scenario == "revokeAfterReserve" {
            let sending = Task { await model.confirmRealSend(window:editor,reviewID:review.id) }
            for _ in 0..<200 where !(await server.isHolding()) { try await Task.sleep(for:.milliseconds(5)) }
            try #require(await server.isHolding())
            #expect(try store.pending() != nil)
            model.setMailboxEditsEnabled(false);model.setMailboxEditsEnabled(true)
            await server.release();await sending.value
            #expect(model.realSend.phase == .idle && model.realSend.preview == nil)
            #expect(try store.pending() != nil)
            await model.lookupRealSendReceipt();#expect(model.realSendReceiptStatus == .submitted)
            #expect(await server.tally() == [1,1,1,1]);#expect(try store.pending() == nil);continue
        }
        await model.confirmRealSend(window:editor,reviewID:review.id)
        if ["stale","revoke","lineageChangesBeforeConfirm"].contains(scenario) {
            #expect(await server.tally() == [1,1,0,0]);#expect(try store.pending() == nil)
            if scenario == "lineageChangesBeforeConfirm" { #expect(model.realSend.phase == .blocked && model.realSend.preview == nil);#expect(await server.lineageCount() == 3) }
            continue
        }
        #expect(await server.tally() == [1,1,1,0]);#expect(await server.lineageCount() == 3)
        #expect(!model.noPendingRealSendForDraft("owner",draft.reference))
        #expect(model.noPendingRealSendForDraft("owner","unrelated-draft"))
        await model.confirmRealSend(window:editor,reviewID:review.id)
        #expect(await server.tally() == [1,1,1,0])
        if ["lost","wrongReceipt"].contains(scenario) {
            #expect(model.realSend.phase == .unknown && model.realSend.preview == nil)
            #expect(try store.pending() != nil)
            model.closeComposition(windowID:editor)
            await model.lookupRealSendReceipt()
            #expect(model.realSendReceiptStatus == .submitted)
            #expect(await server.tally() == [1,1,1,1])
        } else {
            #expect(model.realSend.phase == .submitted)
            await server.set("terminalLookupUnavailable")
            await model.lookupRealSendReceipt(window:editor)
            #expect(model.realSend.phase == .submitted && model.realSend.receiptCheckFailed)
            #expect(await server.tally() == [1,1,1,1])
        }
        #expect(try store.pending() == nil)
        #expect(try store.completedProof(draftID:draft.reference) != nil)
    }
}
@Test @MainActor func realSendComposerAuthoritativeLineageIncludesForwardAndReopened() async throws {
    for scenario in ["forward","replyAll","reply","replyNoParent","replyThreadChanged","reopened","reopenedForward","reopenedReply","reopenedUnknown","reopenedReplyAll","reopenedPending"] {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let server = ComposerRealServer(host:"real-v2-lineage.synthetic.example"), origin = server.origin
        // Separate origin isolates owner-scoped epoch tests from other suites.
        await server.set(scenario)
        let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin:origin,session:session);model.compositionRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only");model.setMailboxEditsEnabled(true)
        let editor = model.composition.windowID
        await server.upstream.configureSource(scenario == "replyNoParent")
        if scenario == "replyNoParent" { await server.upstream.upstream.set("historyNoParent") }
        await model.showCountIdentities()
        let option = try #require(model.identityCounts.options.first { $0.kind == .address })
        await model.showCounts(for:option);await model.showIdentityMail(scenario.hasPrefix("reopened") ? .drafts : .inbox)
        let row = try #require(model.identityCounts.mail?.rows.first);await model.openComposition(row)
        if !scenario.hasPrefix("reopened") {
            let mode: Composition.Mode = scenario == "forward" ? .forward : scenario == "replyAll" ? .replyAll : .reply
            await model.previewComposition(mode,quote:true,files:[],stamp:model.composition.stamp)
            let id = try #require(model.composition.sourceReviewID);await model.confirmSourceDraft(id)
            try #require(await model.adoptCreatedDraft(creationWindowID:model.creation.windowID,editorWindowID:editor))
        }
        if scenario == "forward" {
            let initial = try #require(model.composition.selection)
            var edit = Composition.Edit(initial)
            edit.subject = "Updated subject";edit.body = "Updated body"
            edit.to = [.init(email:"forward@example.test")];edit.cc = []
            try #require(model.reviewComposition(edit,stamp:model.composition.stamp))
            await model.confirmComposition(try #require(model.composition.review?.id))
            try #require(model.composition.state == .editing)
        }
        let draft = try #require(model.composition.selection)
        if scenario == "replyNoParent" {
            #expect(model.composition.source?.createdBinding?.sendLineage == .unthreadedReply)
        }
        let before = await server.selectionCount()
        if scenario == "reopenedPending" {
            let proof = RealSendProof(scope:RealSendWire.scope(origin,"owner"),operation:"real-v1.12345678-1234-4abc-8def-123456789abc",
                hash:String(repeating:"a",count:64),draftID:draft.reference,previewHash:String(repeating:"b",count:64),owner:"owner",addressID:"addr",domainID:"domain")
            try OperationLedger<RealSendProof>(origin:origin.url,owner:"owner",root:root).reserve(proof)
            await server.setOriginalProof(proof)
        }
        await model.probeRealSend(window:editor)
        if ["replyAll","reopenedUnknown","reopenedReplyAll"].contains(scenario) {
            #expect(model.realSend.phase == .unavailable);#expect(await server.tally() == [1,0,0,0])
            #expect(await server.selectionCount() == before + 1);#expect(await server.lineageCount() == 1)
            continue
        }
        if scenario == "reopenedPending" {
            #expect(model.realSend.phase == .unknown && !model.realSend.offersSend)
            #expect(await server.selectionCount() == before + 1)
            #expect(await server.tally() == [0,0,0,0]);#expect(await server.lineageCount() == 0)
            await model.lookupRealSendReceipt(window:editor)
            #expect(model.realSend.phase == .submitted);#expect(await server.tally() == [0,0,0,1]);continue
        }
        try #require(model.realSend.offersSend)
        let bcc = scenario.hasPrefix("reopened") ? [Composition.Person(email:"blind@example.test")] : []
        await model.prepareRealSend(window:editor,edit:.init(draft),bcc:bcc)
        if scenario == "replyThreadChanged" {
            #expect(model.realSend.inputRejected && model.realSend.preview == nil)
            #expect(await server.tally() == [1,1,0,0]);continue
        }
        let review = try #require(model.realSend.preview)
        let expected = scenario == "forward" ? "forward@example.test" : scenario.hasPrefix("reopened") ? "reader@example.test" : "answer@example.test"
        #expect(review.to.first?.email == expected && review.bcc == bcc)
        await model.confirmRealSend(window:editor,reviewID:review.id)
        #expect(model.realSend.phase == .submitted);#expect(await server.tally() == [1,1,1,0])
        #expect(await server.lineageCount() == 3)
    }
    // Even a source preview with no thread must never be classified manual.
    var noParent = try selection(inboxDC,inboxSelectionDC,.inbox)
    noParent.parent = nil
    let noThread = Composition.Candidate(from:noParent.from,to:[.init(email:"reader@example.test")],cc:[],
        subject:"Re: Field notes",body:"verified text",inReplyTo:nil,references:nil,attachments:[])
    #expect(RealSendComposer.Lineage.verified(manual:false,mode:.reply,source:noParent,candidate:noThread) == .unthreadedReply)
    #expect(RealSendComposer.Lineage.verified(manual:false,mode:.forward,source:noParent,candidate:noThread) == .forward)
    #expect(RealSendComposer.Lineage.verified(manual:false,mode:.replyAll,source:noParent,candidate:noThread) == .replyAll)
    #expect(RealSendComposer.Lineage.unthreadedReply.kind == .reply)
    #expect(RealSendComposer.Lineage.verified(manual:true,mode:.reply,source:nil,candidate:nil) == nil)
    #expect(RealSendComposer.Lineage.manual.matches(parent:nil,references:nil))
    #expect(!RealSendComposer.Lineage.manual.matches(parent:"<x@example.test>",references:"<x@example.test>"))
}

private actor DurableCreationServer {
    let origin: SelfHostedOrigin
    let upstream: SourceServer
    private var committed: (proof:CreateProof,kind:DraftLineageKind)?
    private var hold: CheckedContinuation<Void,Never>?
    private var scenario = "active"
    var posts = 0, originalReads = 0, durableReads = 0, selections = 0
    init(host: String) {
        origin = try! SelfHostedOrigin("https://"+host)
        upstream = SourceServer(host:host)
    }
    func set(_ value: String) { scenario = value }
    func seed(_ proof: CreateProof, kind: DraftLineageKind) { committed = (proof,kind) }
    func isHolding() -> Bool { hold != nil }
    func release() { hold?.resume();hold = nil }
    func tally() -> [Int] { [posts,originalReads,durableReads,selections] }

    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        if url.path == "/api/workspace/composition/v2/create/operation" {
            durableReads += 1
            let scope = try DraftLineageSessionTransport.inspect(request,origin:origin)
            guard case .recovery(let proof) = scope,
                  let record = committed, record.proof == proof else { return .init(status:404,body:Data()) }
            if ["404","503","401"].contains(scenario) { return .init(status:Int(scenario)!,body:Data()) }
            if ["cancel","revoke","replacement","closed"].contains(scenario) { await withCheckedContinuation { hold = $0 } }
            var data: [String:Any] = ["version":1,"action":"draft-lineage-create","outcome":"committed",
                "ownerUserId":"owner","id":"c9f134cd-1329-4166-8819-1ca5a0b90560","operationId":proof.operation,
                "requestSha256":proof.hash,"kind":record.kind.rawValue,
                "draftAvailability":scenario == "notActive" ? "not-active" : "active"]
            switch scenario {
            case "wrongOwner": data["ownerUserId"] = "foreign"
            case "wrongOperation": data["operationId"] = String(proof.issued)+".12345678-1234-4abc-8def-123456789abc"
            case "wrongDigest": data["requestSha256"] = String(repeating:"f",count:64)
            case "wrongID": data["id"] = "draft-1"
            case "unknownKind": data["kind"] = "unknown"
            case "wrongKind": data["kind"] = "forward"
            case "wrongAvailability": data["draftAvailability"] = "sent"
            case "extra": data["body"] = "not allowed"
            default: break
            }
            var body = try JSONSerialization.data(withJSONObject:["ok":true,"requestId":"fixture","data":data])
            if scenario == "ownerBOM" {
                body = bytes(String(decoding:body,as:UTF8.self).replacingOccurrences(of:#""ownerUserId":"owner""#,with:#""ownerUserId":"\ufeffowner""#))
            }
            return .init(status:200,body:body)
        }
        if url.path == "/api/workspace/composition/v2/send" || url.path.hasPrefix("/api/workspace/composition/v2/send/") ||
           url.path == "/api/workspace/composition/v2/draft-lineage" {
            Issue.record("Creation correlation cannot authorize a send, lineage probe or draft adoption")
            return .init(status:409,body:Data())
        }
        if url.path == "/api/workspace/composition/v1/selection" { selections += 1 }
        let manual = url.path == "/api/workspace/composition/v1/create"
        let source = url.path == "/api/workspace/composition/v1/create/from-source"
        if (manual || source), request.httpMethod == "POST" {
            posts += 1
            let body = try #require(request.httpBody), fields = try strictWireObject(body)
            let operation = try #require(fields["operationId"] as? String)
            let proof = CreateProof(operation:operation,hash:CreateProof.sum(body))
            let kind = manual ? DraftLineageKind.manual : try #require((fields["mode"] as? String).flatMap(DraftLineageKind.init(rawValue:)))
            if manual { await upstream.regular.set("loss") } else { await upstream.set("loss") }
            do {
                let response = try await upstream.reply(request)
                Issue.record("Synthetic create should lose its response after commit")
                return response
            } catch {
                let receipt = source ? (await upstream.receipt ?? "") : await upstream.regular.result
                // The durable fixture records only an actually committed
                // synthetic create, not merely a client reservation.
                _ = try proof.committed(bytes(receipt),owner:"owner")
                committed = (proof,kind)
                throw error
            }
        }
        if manual, request.httpMethod == "GET" {
            originalReads += 1
            await upstream.regular.set(scenario == "legacySuccess" ? "ok" : "404")
        }
        return try await upstream.reply(request)
    }
}

@Test @MainActor func durableCreationExplicitRecoveryDoesNotAdoptOrRepeat() async throws {
    for scenario in ["active","notActive","expired","legacySuccess","legacyThenDurable","sourceForward",
                     "404","503","401","wrongOwner","ownerBOM","wrongOperation","wrongDigest","wrongID",
                     "unknownKind","wrongKind","wrongAvailability","extra","cancel","revoke","replacement","closed"] {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let server = DurableCreationServer(host:"durable-create-"+UUID().uuidString.lowercased()+".synthetic.example")
        let origin = server.origin
        let ledger = try OperationLedger<CreateProof>(origin:origin.url,owner:"owner",root:root)
        let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin:origin,session:session); model.compositionRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only")
        model.setMailboxEditsEnabled(true)
        if scenario == "expired" {
            let issued = Int(Date().timeIntervalSince1970)-172800
            let older = CreateProof(operation:String(issued)+".12345678-1234-4abc-8def-123456789abc",hash:String(repeating:"e",count:64))
            #expect(!older.current)
            try ledger.reserve(older);await server.seed(older,kind:.replyAll)
            await model.openCreation()
        } else if scenario == "sourceForward" {
            await model.showCountIdentities()
            await model.showCounts(for:try #require(model.identityCounts.options.first { $0.kind == .address }))
            await model.showIdentityMail(.inbox)
            await model.openComposition(try #require(model.identityCounts.mail?.rows.first))
            await model.previewComposition(.forward,quote:true,files:[],stamp:model.composition.stamp)
            await model.confirmSourceDraft(try #require(model.composition.sourceReviewID))
        } else {
            await model.openCreation()
            var input = DraftCreation.Fields();input.senderID = "addr";input.subject = "Sample title";input.body = "Original body"
            input.to = [.init(email:"reader@example.test")];input.bcc = [.init(email:"blind@example.test")]
            try #require(model.reviewCreation(input))
            await model.confirmCreation(try #require(model.creation.review?.id))
        }
        try #require(model.creation.phase == .unknown)
        let proof = try #require(try ledger.load()), window = model.creation.windowID, editor = model.composition.windowID
        let before = await server.tally()
        #expect(before[0] == (scenario == "expired" ? 0 : 1) && before[1] == 0 && before[2] == 0)
        #expect(model.creation.pendingProof == proof)
        if !["expired","sourceForward"].contains(scenario) {
            var input = DraftCreation.Fields();input.senderID = "addr";input.subject = "Sample title";input.body = "Original body"
            input.to = [.init(email:"reader@example.test")];input.bcc = [.init(email:"blind@example.test")]
            #expect(model.creation.matchesOwnPendingInput(input))
            var changed = input;changed.bcc = [.init(email:"different@example.test")]
            #expect(!model.creation.matchesOwnPendingInput(changed) && !input.matchesExactly(changed))
            changed = input;changed.cc = [.init(email:"different@example.test")]
            #expect(!model.creation.matchesOwnPendingInput(changed))
            changed = input;changed.body = "New local unsaved body"
            #expect(!model.creation.matchesOwnPendingInput(changed))
        }
        if scenario == "expired" { await model.lookupCreation();#expect(await server.tally() == before) }
        if ["legacySuccess","legacyThenDurable"].contains(scenario) {
            await server.set(scenario)
            await model.lookupCreation()
            if scenario == "legacySuccess" {
                #expect(model.creation.phase == .committed && model.creation.durableRecord == nil)
                #expect(try ledger.load() == nil)
                #expect(await server.tally() == [before[0],1,0,before[3]])
                continue
            }
            #expect(model.creation.phase == .unknown && model.creation.durableRecord == nil)
            #expect(try ledger.load() == proof);#expect(await server.tally() == [before[0],1,0,before[3]])
        }
        await server.set(scenario)
        if ["cancel","revoke","replacement","closed"].contains(scenario) {
            let checking = Task { await model.lookupDurableCreation() }
            for _ in 0..<200 where !(await server.isHolding()) { try await Task.sleep(for:.milliseconds(5)) }
            try #require(await server.isHolding())
            var replacement: CreateProof?
            if scenario == "cancel" { checking.cancel() }
            if scenario == "revoke" { model.setMailboxEditsEnabled(false);model.setMailboxEditsEnabled(true) }
            if scenario == "closed" { model.closeCreation(windowID:window) }
            if scenario == "replacement" {
                try ledger.finish(proof)
                let next = CreateProof(operation:String(Int(Date().timeIntervalSince1970))+".12345678-1234-4abc-8def-123456789abc",hash:String(repeating:"d",count:64))
                try ledger.reserve(next);replacement = next
            }
            await server.release();_ = await checking.value
            #expect(try ledger.load() == (replacement ?? proof))
            #expect(await server.tally() == [before[0],0,1,before[3]])
            #expect(model.creation.receiptID == nil)
            if scenario == "cancel" { #expect(model.creation.phase == .unknown) }
            if scenario == "replacement" { #expect(model.creation.phase == .blocked) }
            if scenario == "closed" || scenario == "revoke" { #expect(model.creation.windowID != window) }
            continue
        }
        await model.lookupDurableCreation()
        let expectedReadCount = scenario == "legacyThenDurable" ? 1 : 0
        #expect(await server.tally() == [before[0],expectedReadCount,1,before[3]])
        if ["active","notActive","expired","legacyThenDurable","sourceForward"].contains(scenario) {
            #expect(model.creation.phase == .priorCommitted)
            #expect(model.creation.durableRecord == (scenario == "notActive" ? .notActive : .active))
            #expect(model.creation.receiptID == "c9f134cd-1329-4166-8819-1ca5a0b90560")
            #expect(model.creation.initialSnapshot == nil && model.creation.original == nil && model.creation.savedBody == nil)
            #expect(model.creation.originalSubject.isEmpty && !model.creation.reservedHere && model.creation.pendingProof == nil)
            #expect(try ledger.load() == nil)
            #expect(!(await model.adoptCreatedDraft(creationWindowID:window,editorWindowID:editor)))
            #expect(!model.composition.isAdoptedDraft && model.composition.selection == nil && model.realSend.phase == .idle)
            if scenario == "sourceForward" { #expect(model.composition.candidate == nil && model.composition.source == nil) }
            await model.lookupDurableCreation()
            #expect(await server.tally() == [before[0],expectedReadCount,1,before[3]])
        } else {
            #expect(try ledger.load() == proof && model.creation.receiptID == nil)
            if scenario == "401" { #expect(model.status != .ready) }
            else { #expect(model.creation.phase == .unknown && model.creation.durableRecord == .unavailable) }
        }
    }
}

@Test @MainActor func durablePriorWindowNeverOwnsLocalUnsavedInput() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    let server = DurableCreationServer(host:"durable-prior-"+UUID().uuidString.lowercased()+".synthetic.example"), origin = server.origin
    let ledger = try OperationLedger<CreateProof>(origin:origin.url,owner:"owner",root:root)
    func session() async throws -> SelfHostedInbox {
        await server.upstream.regular.base.newClient()
        let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
        let model = SelfHostedInbox(origin:origin,session:session);model.compositionRoot = root
        await model.signIn(username:"fixture",password:"synthetic-only");model.setMailboxEditsEnabled(true)
        await model.openCreation();return model
    }
    let a = try await session(), b = try await session()
    try #require(a.creation.phase == .editing);try #require(b.creation.phase == .editing)
    var input = DraftCreation.Fields();input.senderID = "addr";input.subject = "A unsaved subject"
    input.body = "A unsaved body";input.to = [.init(name:"A To",email:"a@example.test")]
    input.cc = [.init(name:"A Cc",email:"cc@example.test")];input.bcc = [.init(name:"A Bcc",email:"bcc@example.test")]
    let unchanged = input
    let aReady = a.reviewCreation(input);try #require(aReady)
    let aReview = try #require(a.creation.review)
    var other = input;other.subject = "B committed subject";other.body = "B committed body"
    let bReady = b.reviewCreation(other);try #require(bReady)
    let bReview = try #require(b.creation.review)
    await b.confirmCreation(bReview.id)
    try #require(b.creation.phase == .unknown)
    let proof = try #require(try ledger.load())
    #expect(proof == bReview.proof && proof != aReview.proof)
    await a.confirmCreation(aReview.id)
    #expect(a.creation.phase == .blocked && !a.creation.reservedHere)
    #expect(await server.tally() == [1,0,0,0])
    await a.openCreation()
    #expect(a.creation.phase == .unknown && a.creation.pendingProof == proof)
    #expect(!a.creation.matchesOwnPendingInput(input))
    // Even coincidentally identical local fields cannot make a foreign
    // reservation own this editor's view input.
    #expect(!a.creation.matchesOwnPendingInput(other))
    #expect(await a.lookupDurableCreation())
    #expect(a.creation.phase == .priorCommitted && a.creation.durableRecord == .active)
    #expect(input.matchesExactly(unchanged) && !a.creation.reservedHere)
    #expect(try ledger.load() == nil && a.creation.pendingProof == nil)
    #expect(!(await a.adoptCreatedDraft(creationWindowID:a.creation.windowID,editorWindowID:a.composition.windowID)))
    // Explicit new review only; no duplicate POST and no prior adoption.
    await a.openCreation()
    #expect(a.creation.phase == .editing && a.reviewCreation(input))
    let reviewed = try #require(a.creation.review)
    #expect(reviewed.fields.matchesExactly(unchanged))
    #expect(reviewed.proof != proof);#expect(await server.tally() == [1,0,1,0])
    await b.lookupDurableCreation()
    #expect(b.creation.phase == .blocked && b.creation.receiptID == nil)
    #expect(await server.tally() == [1,0,1,0])
}
#endif

#if !FLAREMAIL_DRAFT_SIMULATION
private actor FailedRecoveryComposerServer {
    let base: DCServer
    let origin: SelfHostedOrigin
    var mode: String
    var schema = 56
    var date = "2026-08-19T00:00:00Z"
    var counter = 7
    var ids = ["failed-one","failed-two"]
    var receipt: [String:Any]?
    var posts = 0, reads = 0, lookups = 0, detailReads = 0, modeReads = 0, unsafe = 0
    var held: CheckedContinuation<Void,Never>?
    init(host: String,mode: String) throws {
        base = DCServer(host:host);origin = try SelfHostedOrigin("https://"+host);self.mode = mode
        if ["single","clearBadReady","lost"].contains(mode) { ids = ["failed-one"] }
    }
    func set(_ mode: String) { self.mode = mode }
    func changeSchema() { schema = 55 }
    func release() { held?.resume(); held = nil }
    func tally() -> [Int] { [posts,reads,lookups,detailReads,modeReads,unsafe] }
    private func json(_ raw: [String:Any], status: Int = 200) throws -> PREPasswordSession.Reply {
        .init(status:status,body:try JSONSerialization.data(withJSONObject:raw,options:[.sortedKeys,.withoutEscapingSlashes]))
    }
    private func envelope(_ raw: [String:Any]) throws -> PREPasswordSession.Reply { try json(["ok":true,"requestId":"fixture","data":raw]) }
    private func object(_ wire: String) throws -> [String:Any] { try checkedWireObject(bytes(wire)) }
    private var target: Organization.Target { .init(entityKind:"draft",id:"draft-1",folder:"drafts",addressId:"addr",domainId:"domain") }
    private func summary(_ id: String) -> [String:Any] { ["id":id,"filename":id+".txt","contentType":"text/plain","size":12] }
    private func detailFile(_ id: String,state: String) -> [String:Any] {
        summary(id).merging(["inline":false,"contentId":NSNull(),"disposition":"attachment","state":state,
                            "sha256":state == "ready" ? String(repeating:"a",count:64) as Any : NSNull()]) { _,b in b }
    }
    private func recoveryMetadata() -> [String:Any] {
        let status = mode == "uploading" ? "uploading" : ids.isEmpty ? "clear" : "failed"
        return ["version":1,"ownerUserId":"owner","target":target.fields,"schemaVersion":schema,
                "revision":"fr1."+String(repeating:mode == "changedRevision" ? "f" : ["a","b","c"][min(2,counter-7)],count:64),
                "updatedAt":date,"bodyRevision":NSNull(),"attachmentRevision":counter,"readyCount":1,
                "failed":status == "uploading" ? [] : ids.map(summary),"status":status]
    }
    func reply(_ request: URLRequest) async throws -> PREPasswordSession.Reply {
        let url = try #require(request.url)
        let method = request.httpMethod
        if url.path == "/api/workspace/mailbox",url.query?.contains("identity=address") == true {
            return .init(status:200,body:bytes(draftsDC.replacingOccurrences(of:"2026-08-19T00:00:00Z",with:date)))
        }
        if url.path == "/api/workspace/send-mode" {
            modeReads += 1
            if mode == "authExpired" { return .init(status:401,body:Data()) }
            try FailedDraftFileRecovery.ModeProbe.inspect(request,origin:origin)
            return try envelope(["version":1,"ownerUserId":mode == "foreignMode" ? "other" : "owner",
                                 "schemaVersion":mode == "oldSchema" ? 52 : schema,"mode":"real-v2"])
        }
        if url.path == "/api/workspace/drafts/draft-1",url.query == "active=1",method == "GET" {
            detailReads += 1
            let data = try #require(try object(draftsDC)["data"] as? [String:Any])
            let page = try #require(data["page"] as? [String:Any])
            var m = try #require((page["messages"] as? [[String:Any]])?.first)
            m["sentAt"] = date;m["body"] = "Sample";m["bccAddresses"] = [["name":"Blind","email":"blind@example.test"]]
            m["hasAttachments"] = true
            if mode == "wrongOwner" { m["ownerUserId"] = "other" }
            if mode == "wrongSender" { m["senderAddressId"] = "alien" }
            if mode == "wrongRow" { m["id"] = "draft-2" }
            if mode == "badRole" { m["bccAddresses"] = [["name":"Blind","email":"not-an-email"]] }
            if mode == "staleDetail" { m["sentAt"] = "2026-08-18T00:00:00Z" }
            let files = [detailFile("ready-one",state:"ready")] + (mode == "readyOnly" ? [] : ids.enumerated().map {
                detailFile($0.element,state:mode == "uploading" && $0.offset == 0 ? "uploading" : "failed")
            })
            let receipt = ["version":1,"ownerUserId":"owner","entityKind":"draft","folder":"drafts","id":"draft-1","status":"active",
                           "updatedAt":date,"bodyRevision":NSNull(),"attachmentRevision":counter] as [String:Any]
            return try envelope(["message":m,"html":"","bodyRevision":NSNull(),"attachmentRevision":counter,
                                 "attachments":files,"receipt":receipt])
        }
        if url.path == "/api/workspace/composition/v1/selection" {
            if mode == "wrongConflict" { return .init(status:409,body:bytes(conflictDC.replacingOccurrences(of:"COMPOSITION_CONFLICT",with:"PERMISSION_REQUIRED"))) }
            if mode == "malformed" { return .init(status:200,body:bytes("{}")) }
            if ids.isEmpty && mode != "clearBadReady" {
                var root = try object(draftSelectionDC),d = try #require(root["data"] as? [String:Any])
                d["updatedAt"] = date;d["attachmentRevision"] = counter
                d["attachments"] = [summary("ready-one").merging(["sha256":String(repeating:"a",count:64)]){_,b in b}]
                root["data"] = d;return try json(root)
            }
            return .init(status:409,body:bytes(conflictDC))
        }
        if FailedDraftFileRecovery.Transport.handles(request) {
            let pin = try FailedDraftFileRecovery.Transport.inspect(request,origin:origin)
            switch pin.kind {
            case .selection:
                reads += 1
                var data = recoveryMetadata()
                if mode == "mismatchMetadata" { data["readyCount"] = 0 }
                if mode == "foreignSelection" { data["ownerUserId"] = "alien" }
                return try envelope(data)
            case .abandon:
                posts += 1
                let id = try #require(pin.attachmentID),operation = try #require(pin.operation),hash = try #require(pin.hash)
                #expect(pin.schemaVersion == schema && pin.owner == "owner" && pin.target == target)
                #expect(pin.updatedAt == date && pin.attachmentRevision == counter && ids.contains(id))
                ids.removeAll { $0 == id };counter += 1
                let f = ISO8601DateFormatter();f.formatOptions.insert(.withFractionalSeconds)
                let last = MailSummaryTimestamp.parse(date)!
                date = f.string(from:max(Date(),last.addingTimeInterval(1)))
                let op: [String:Any] = ["version":1,"outcome":"committed","ownerUserId":"owner","entityKind":"draft",
                    "folder":"drafts","id":"draft-1","operationId":operation,"requestSha256":hash,"action":"remove",
                    "attachmentId":id,"updatedAt":date,"bodyRevision":NSNull(),"attachmentRevision":counter,
                    "expiresAt":Int(operation.prefix(10))!+86400]
                receipt = op
                if mode == "held" { await withCheckedContinuation { held = $0 } }
                if mode == "lost" { throw URLError(.networkConnectionLost) }
                return try envelope(["operation":op])
            case .receipt:
                lookups += 1
                let op = try #require(receipt)
                #expect(pin.operation == op["operationId"] as? String && pin.hash == op["requestSha256"] as? String)
                return try envelope(["operation":op])
            }
        }
        if method != "GET" && url.path != "/api/workspace/session" {
            unsafe += 1; return .init(status:403,body:Data())
        }
        return try await base.reply(request)
    }
}

@Test @MainActor func failedRecoveryComposerPositiveEvidenceAndExplicitOneShot() async throws {
    for scenario in ["multiple","single","cancel","lost","held","changedRevision","changedSchema","staleGrant","staleRow","authExpired",
                     "uploading","wrongOwner","wrongSender","wrongRow","badRole","staleDetail","readyOnly","oldSchema",
                     "foreignMode","foreignSelection","mismatchMetadata","wrongConflict","malformed","clearBadReady"] {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let server = try FailedRecoveryComposerServer(host:"failed-composer-"+UUID().uuidString.lowercased()+".synthetic.example",mode:scenario)
        let origin = server.origin
        let store = try FailedDraftFileRecovery.Store(origin:origin,owner:"owner",root:root)
        func open() async throws -> SelfHostedInbox {
            await server.base.newClient()
            let session = try PREPasswordSession(origin:origin.url) { try await server.reply($0) }
            let model = SelfHostedInbox(origin:origin,session:session);model.compositionRoot = root
            await model.signIn(username:"fixture",password:"synthetic-only")
            try #require(model.status == .ready,"sign-in scenario \(scenario)")
            model.setMailboxEditsEnabled(true)
            await model.showCountIdentities()
            await model.showCounts(for:try #require(model.identityCounts.options.first { $0.kind == .address },"scenario \(scenario)"))
            await model.showIdentityMail(.drafts)
            await model.openComposition(try #require(model.identityCounts.mail?.rows.first))
            return model
        }
        if ["changedRevision","changedSchema","authExpired"].contains(scenario) { await server.set("multiple") }
        let model = try await open(), window = model.composition.windowID
        #expect(model.composition.state == .unavailable)
        #expect(model.composition.selection == nil)
        if ["wrongOwner","wrongSender","wrongRow","badRole","staleDetail","readyOnly","oldSchema","foreignMode",
            "foreignSelection","mismatchMetadata","wrongConflict","malformed"].contains(scenario) {
            #expect(model.failedRecovery.phase == .idle, "scenario \(scenario)")
            let counts = await server.tally()
            #expect(counts[0] == 0 && counts[2] == 0 && counts[5] == 0)
            if ["wrongConflict","malformed"].contains(scenario) { #expect(counts[4] == 0 && counts[3] == 0 && counts[1] == 0) }
            if ["wrongOwner","wrongSender","wrongRow","badRole","staleDetail","readyOnly"].contains(scenario) { #expect(counts[1] == 0) }
            #expect(try store.pending() == nil)
            continue
        }
        if scenario == "uploading" {
            #expect(model.failedRecovery.phase == .uploading && model.failedRecovery.items.isEmpty)
            model.selectFailedRecoveryFile("failed-one",window:window)
            await model.confirmFailedRecovery(window:window)
            #expect(await server.tally()[0] == 0)
            #expect(try store.pending() == nil)
            continue
        }
        try #require(model.failedRecovery.phase == .choose,"scenario \(scenario)")
        #expect(model.failedRecovery.items.count == (["single","clearBadReady","lost"].contains(scenario) ? 1 : 2))
        model.selectFailedRecoveryFile("ready-one",window:window)
        #expect(model.failedRecovery.phase == .choose)
        model.selectFailedRecoveryFile("failed-one",window:window)
        try #require(model.failedRecovery.phase == .review)
        #expect(await server.tally()[0] == 0)
        #expect(try store.pending() == nil)
        switch scenario {
        case "cancel":
            model.cancelFailedRecoveryReview(window:window)
            await model.confirmFailedRecovery(window:window)
            #expect(model.failedRecovery.phase == .cancelled)
        case "changedRevision":
            await server.set("changedRevision")
            await model.confirmFailedRecovery(window:window)
            #expect(model.failedRecovery.phase == .blocked)
        case "changedSchema":
            await server.changeSchema()
            await model.confirmFailedRecovery(window:window)
            #expect(model.failedRecovery.phase == .blocked)
        case "staleGrant":
            model.setMailboxEditsEnabled(false)
            await model.confirmFailedRecovery(window:window)
        case "staleRow":
            await model.showIdentityMail(.drafts)
            await model.confirmFailedRecovery(window:window)
        case "authExpired":
            await server.set("authExpired")
            await model.confirmFailedRecovery(window:window)
            #expect(model.status != .ready)
        case "held":
            let operation = Task { await model.confirmFailedRecovery(window:window) }
            for _ in 0..<250 {
                if await server.held != nil { break }
                try await Task.sleep(for:.milliseconds(4))
            }
            try #require(await server.held != nil)
            let proof = try #require(try store.pending())
            model.closeComposition(windowID:window)
            await server.release()
            await operation.value
            #expect(try store.pending() == proof)
            let next = try await open()
            #expect(next.failedRecovery.phase == .unknown && next.composition.selection == nil)
            await next.lookupFailedRecovery(window:next.composition.windowID)
            #expect(next.failedRecovery.phase == .finished && next.failedRecovery.remainingCount == 1)
            #expect(try store.pending() == nil)
            let counts = await server.tally()
            #expect(counts[0] == 1 && counts[2] == 1)
            continue
        default:
            await model.confirmFailedRecovery(window:window)
        }
        if ["cancel","changedRevision","changedSchema","staleGrant","staleRow","authExpired"].contains(scenario) {
            #expect(await server.tally()[0] == 0)
            #expect(try store.pending() == nil)
            continue
        }
        #expect(await server.tally()[0] == 1)
        if scenario == "lost" {
            let proof = try #require(try store.pending())
            #expect(model.failedRecovery.phase == .unknown)
            model.closeComposition(windowID:window)
            let next = try await open()
            #expect(next.failedRecovery.phase == .unknown && next.composition.selection == nil)
            #expect(try store.pending() == proof)
            // The server now reports a ready draft, but a locally ambiguous
            // logical removal blocks both editor and other mutation paths.
            await next.openCreation()
            #expect(next.creation.phase == .blocked)
            let files = next.draftFiles.id
            await next.openDraftFiles(try #require(next.identityCounts.mail?.rows.first),window:files)
            #expect(next.draftFiles.phase == .blocked)
            next.closeDraftFiles(files)
            #if FLAREMAIL_REAL_V2
            await next.probeRealSend(window:next.composition.windowID)
            #expect(next.realSend.phase == .idle)
            #endif
            await next.confirmFailedRecovery(window:next.composition.windowID)
            #expect(await server.tally()[0] == 1)
            await next.lookupFailedRecovery(window:next.composition.windowID)
            #expect(next.failedRecovery.phase == .finished && next.failedRecovery.remainingCount == 0)
            #expect(await server.tally()[2] == 1)
        } else {
            #expect(model.failedRecovery.phase == .finished)
            #expect(model.failedRecovery.remainingCount == (["single","clearBadReady"].contains(scenario) ? 0 : 1))
            #expect(model.composition.selection == nil && model.composition.state == .unavailable)
            await model.confirmFailedRecovery(window:window)
            #expect(await server.tally()[0] == 1)
            model.closeComposition(windowID:window)
            let next = try await open()
            if scenario == "multiple" {
                #expect(next.failedRecovery.phase == .choose && next.failedRecovery.items.map(\.id) == ["failed-two"])
                next.selectFailedRecoveryFile("failed-two",window:next.composition.windowID)
                await next.confirmFailedRecovery(window:next.composition.windowID)
                #expect(next.failedRecovery.phase == .finished && next.failedRecovery.remainingCount == 0)
                #expect(await server.tally()[0] == 2)
            } else if scenario == "clearBadReady" {
                #expect(next.composition.state == .unavailable && next.composition.selection == nil && next.failedRecovery.phase == .idle)
            } else {
                #expect(next.composition.state == .editing && next.composition.selection != nil)
            }
        }
        let counts = await server.tally()
        #expect(try store.pending() == nil && counts[5] == 0)
    }
}
#endif
#endif
