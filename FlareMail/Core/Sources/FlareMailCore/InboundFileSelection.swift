#if FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE
import Foundation

/// Session-local evidence from an unsearched Inbox page and its accepted detail.
struct InboundFileScope: Sendable {
    let owner, id, address, recipient, date: String

    private init(source: Composition.Source) {
        owner = source.owner
        id = source.target.id
        address = source.target.addressId
        recipient = source.option.name
        date = source.date
    }

    static func composition(_ source: Composition.Source, file: Composition.File, data: Data) throws -> InboundFileTarget {
        let root = try checkedWireObject(data)
        guard let payload = root["data"] as? [String:Any], var row = payload["detail"] as? [String:Any],
              var files = row["attachments"] as? [[String:Any]], files.count <= 10 else {
            throw PREPasswordSession.Failure.invalidResponse
        }
        for i in files.indices { files[i].removeValue(forKey:"inboxRevision") }
        row["attachments"] = files
        let detail = try JSONDecoder().decode(Detail.self,from:JSONSerialization.data(withJSONObject:row))
        guard Set(detail.attachments.map(\.id)).count == files.count,
              let index = detail.attachments.firstIndex(where: { $0.id.utf8.elementsEqual(file.id.utf8) })
        else { throw PREPasswordSession.Failure.invalidResponse }
        let entry = detail.attachments[index]
        guard entry.contentId == nil, !entry.inline, entry.size == file.size, entry.contentType == file.contentType,
              entry.filename.utf8.elementsEqual(file.filename.utf8),
              entry.downloadUrl == "/api/workspace/messages/email%3A\(source.target.id.dropFirst(6))/attachments/\(file.id)"
        else { throw PREPasswordSession.Failure.invalidResponse }
        return .init(scope:.init(source:source),detail:detail,index:index)
    }

    init?(_ page: InboxSearchPage, row: ReadOnlyClient.Summary, index: Int) {
        guard page.query.isEmpty, page.messages.indices.contains(index),
              row.source == .inbound, row.folder == .inbox, row.archivedAt == nil,
              row.id.wholeMatch(of: #/email:[A-Za-z0-9_-]{1,128}/#) != nil,
              MailSummaryTimestamp.parse(row.sentAt) != nil else { return nil }
        let item = page.messages[index]
        guard item.entityKind == "inbound", item.hasAttachments == true,
              page.category == "all" || item.inboxCategory == page.category,
              page.filter != "starred" || row.starred == true, page.filter != "unread" || !row.read,
              let address = item.recipientAddressId, address.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil,
              let recipient = item.envelopeRecipient, recipient.utf8.elementsEqual(row.toEmail.utf8),
              InboundRecipientMetadata.reviewedAddress(recipient) == recipient,
              recipient.wholeMatch(of: #/[^@,;]+@[^@,;]+/#) != nil else { return nil }
        owner = item.ownerUserId
        id = row.id
        self.address = address
        self.recipient = recipient
        date = row.sentAt
    }

    struct Detail: Decodable, Sendable {
        struct File: Decodable, Sendable, Equatable {
            let id, filename, contentType, downloadUrl: String
            let size: Int
            let inline: Bool
            let contentId: String?

            private enum Field: String, CodingKey {
                case id, filename, contentType, downloadUrl, size, inline, contentId
            }

            init(from decoder: Decoder) throws {
                try self.init(from:decoder,allowingInboxRevision:false)
            }

            // Only a separately validated Inbox-v3 reader is allowed to
            // decode the extra revision field. Legacy readers stay strict.
            init(from decoder: Decoder,allowingInboxRevision: Bool) throws {
                let keys = try decoder.container(keyedBy: SentAttachmentSummary.Key.self)
                guard keys.allKeys.allSatisfy({
                    Field(rawValue:$0.stringValue) != nil || (allowingInboxRevision && $0.stringValue == "inboxRevision")
                }), !allowingInboxRevision || keys.allKeys.count == 8
                else { throw PREPasswordSession.Failure.invalidResponse }
                let fields = try decoder.container(keyedBy: Field.self)
                id = try fields.decode(String.self, forKey: .id)
                filename = try fields.decode(String.self, forKey: .filename)
                contentType = try fields.decode(String.self, forKey: .contentType)
                downloadUrl = try fields.decode(String.self, forKey: .downloadUrl)
                size = try fields.decode(Int.self, forKey: .size)
                inline = try fields.decode(Bool.self, forKey: .inline)
                contentId = try fields.decodeIfPresent(String.self, forKey: .contentId)
                guard fields.contains(.contentId), id.wholeMatch(of: #/[A-Za-z0-9_-]{1,128}/#) != nil
                else { throw PREPasswordSession.Failure.invalidResponse }
            }
        }
        let date, body: String
        let messageId: String?
        let attachments: [File]
    }

    func targets(_ detail: ReadOnlyClient.InboundDetail) -> [Int: InboundFileTarget] {
        guard detail.recipientAddressId == address, detail.envelopeRecipient.utf8.elementsEqual(recipient.utf8),
              let set = detail.fileSet, set.date.utf8.elementsEqual(date.utf8),
              set.attachments.count == detail.attachments.count,
              Set(set.attachments.map(\.id)).count == set.attachments.count else { return [:] }
        var result: [Int: InboundFileTarget] = [:]
        for (index, file) in set.attachments.enumerated() {
            // Compare the relative path only. The transport always constructs its own typed export URL.
            guard file.downloadUrl == "/api/workspace/messages/email%3A\(id.dropFirst(6))/attachments/\(file.id)"
            else { return [:] }
            let shown = detail.attachments[index]
            guard !file.inline, file.contentId == nil, file.contentType == "text/plain",
                  (0...SentFileSelection.maximum).contains(file.size), file.size == shown.byteCount,
                  file.filename.utf8.elementsEqual(shown.filename.utf8),
                  SentAttachmentSummary.safeTextName(file.filename) else { continue }
            result[index] = InboundFileTarget(scope: self, detail: set, index: index)
        }
        return result
    }
}

struct InboundFileTarget: Sendable {
    let observation = UUID()
    let scope: InboundFileScope
    let detail: InboundFileScope.Detail
    let index: Int
    var id: String { scope.id }
    var file: InboundFileScope.Detail.File { detail.attachments[index] }
}

/// The ordinary detail never supplies a pin. Bind a fresh opt-in response to the
/// displayed message and the complete ordered file list before requesting metadata.
struct InboundFileReview: Sendable {
    struct Scope: Decodable, Sendable, Equatable {
        let version: Int
        let ownerUserId, id, entityKind, folder, status, recipientAddressId: String
        let domainId, envelopeRecipient, sentAt, messageRevision: String

        static func exact(_ value: Any?) -> Bool {
            guard let object = value as? [String: Any] else { return false }
            return Set(object.keys) == ["version","ownerUserId","id","entityKind","folder","status",
                                       "recipientAddressId","domainId","envelopeRecipient","sentAt","messageRevision"]
        }
    }
    private struct Envelope: Decodable {
        struct Payload: Decodable {
            struct Detail: Decodable {
                let inboxScope: Scope
                let envelopeRecipient, recipientAddressId: String
            }
            let detail: Detail
        }
        let ok: Bool
        let data: Payload
    }

    let target: InboundFileTarget
    let scope: Scope
    let inboxRevision: String
    let session: UUID
    let deadline: ContinuousClock.Instant

    init(_ target: InboundFileTarget, data: Data, session: UUID, deadline: ContinuousClock.Instant) throws {
        let decoder = JSONDecoder()
        let original = target.scope
        guard data.count <= 512 * 1024,
              let response = try? decoder.decode(Envelope.self, from: data), response.ok,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["error"] == nil, let payload = root["data"] as? [String: Any],
              var object = payload["detail"] as? [String: Any], Scope.exact(object["inboxScope"]),
              var files = object["attachments"] as? [[String: Any]],
              files.count == target.detail.attachments.count, files.indices.contains(target.index),
              let pin = files[target.index]["inboxRevision"] as? String,
              pin.wholeMatch(of: #/i3\.[a-f0-9]{64}/#) != nil
        else { throw PREPasswordSession.Failure.invalidResponse }
        let detail = response.data.detail
        let scope = detail.inboxScope
        guard scope.version == 3, scope.ownerUserId == original.owner, scope.id == original.id,
              scope.folder == "inbox", scope.status == "active", scope.entityKind == "inbound",
              scope.recipientAddressId == original.address, detail.recipientAddressId == original.address,
              scope.envelopeRecipient.utf8.elementsEqual(original.recipient.utf8),
              detail.envelopeRecipient.utf8.elementsEqual(original.recipient.utf8),
              scope.sentAt == original.date, scope.domainId.wholeMatch(of: #/[A-Za-z0-9:._-]{1,128}/#) != nil,
              scope.messageRevision.wholeMatch(of: #/[a-f0-9]{64}/#) != nil
        else { throw PREPasswordSession.Failure.invalidResponse }
        for index in files.indices {
            guard let value = files[index].removeValue(forKey: "inboxRevision"),
                  value is NSNull || (value as? String)?.wholeMatch(of: #/i3\.[a-f0-9]{64}/#) != nil
            else { throw PREPasswordSession.Failure.invalidResponse }
        }
        object["attachments"] = files
        let fresh = try decoder.decode(InboundFileScope.Detail.self, from: JSONSerialization.data(withJSONObject: object))
        guard fresh.date == original.date, fresh.body.utf8.elementsEqual(target.detail.body.utf8),
              fresh.messageId == target.detail.messageId, fresh.attachments == target.detail.attachments,
              zip(fresh.attachments, target.detail.attachments).allSatisfy({ $0.filename.utf8.elementsEqual($1.filename.utf8) })
        else { throw PREPasswordSession.Failure.invalidResponse }
        self.target = target
        self.scope = scope
        inboxRevision = pin
        self.session = session
        self.deadline = deadline
    }

    func matchesDirectory(_ data: Data) throws -> Bool {
        let options = try IdentityCounts.catalog(data)
        guard options.contains(where: {
            $0.kind == .address && $0.key == scope.recipientAddressId && $0.owner == scope.ownerUserId &&
            $0.domainID == scope.domainId && $0.name.utf8.elementsEqual(scope.envelopeRecipient.utf8)
        }) else { return false }
        struct Directory: Decodable {
            struct Records: Decodable {
                struct Domain: Decodable { let id: String; let enabled: Int }
                struct Address: Decodable {
                    let id, lifecycle_status, routing_state: String
                    let receive_enabled: Int
                    let deleted_at: String?
                }
                let domains: [Domain]
                let addresses: [Address]
            }
            let data: Records
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["error"] == nil else { return false }
        let rows = try JSONDecoder().decode(Directory.self, from: data).data
        return rows.domains.contains { $0.id == scope.domainId && $0.enabled == 1 } &&
            rows.addresses.contains { $0.id == scope.recipientAddressId && $0.receive_enabled == 1 &&
                $0.lifecycle_status == "active" && ["active", "imported"].contains($0.routing_state) && $0.deleted_at == nil }
    }
}

public struct InboundFileSelection: Sendable {
    let token = UUID()
    let review: InboundFileReview
    var file: InboundFileTarget { review.target }
    let pin: TextFilePin
    public var deadline: ContinuousClock.Instant { review.deadline }
    public var sha256: String { pin.sha256 }
    public var byteCount: Int { pin.size }
}
#endif
