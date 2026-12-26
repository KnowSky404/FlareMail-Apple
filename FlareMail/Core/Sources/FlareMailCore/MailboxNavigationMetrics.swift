import Foundation

#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
/// All active Sent messages across identities. Stale submissions are already included in queued.
public struct DeliveryStatistics: Decodable, Equatable, Sendable {
    private let sentCount: Int
    public let queuedCount, delayedCount, failedCount, bouncedCount, complainedCount, staleDeliveryCount: Int

    fileprivate var valid: Bool {
        let groups = [queuedCount, delayedCount, failedCount, bouncedCount, complainedCount]
        guard (groups + [sentCount, staleDeliveryCount]).allSatisfy({ (0...9_007_199_254_740_991).contains($0) })
        else { return false }
        return staleDeliveryCount <= queuedCount && groups.reduce(0, +) <= sentCount
    }
}
#endif

/// Typed, offline decoder for the pinned FlareMail Owner-wide navigation
/// metrics contract. This does not grant transport access to the endpoint.
/// Callers must independently bind a successful result to the active
/// authenticated connection, request generation and selected identity.
struct MailboxNavigationMetrics: Equatable, Sendable {
    let inboxCount: Int
    let unreadCount: Int
    let draftsCount: Int
    #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
    var delivery: DeliveryStatistics?
    #endif

    enum Failure: Error, Equatable {
        case authenticationRequired
        case accessDenied
        case unsupported
        case unexpectedStatus(Int)
        case invalidResponse
        case wrongIdentityScope
    }

    static let maximumResponseBytes = 64 * 1024
    private static let maximumSafeCount: Int64 = 9_007_199_254_740_991

    private struct Envelope: Decodable {
        let ok: Bool
        let data: Payload
    }

    private struct Payload: Decodable {
        let metrics: Counts
        let metricsScope: Scope
    }

    private struct Counts: Decodable {
        let inboxCount: Int64
        let unreadCount: Int64
        let draftsCount: Int64

        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        let delivery: DeliveryStatistics?
        private enum Keys: CodingKey { case inboxCount, unreadCount, draftsCount }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Keys.self)
            inboxCount = try values.decode(Int64.self, forKey: .inboxCount)
            unreadCount = try values.decode(Int64.self, forKey: .unreadCount)
            draftsCount = try values.decode(Int64.self, forKey: .draftsCount)
            // Optional diagnostics must never invalidate otherwise usable navigation counts.
            let candidate = try? DeliveryStatistics(from: decoder)
            delivery = candidate?.valid == true ? candidate : nil
        }
        #endif
    }

    private struct Scope: Decodable {
        let ownerWide: Bool
        enum CodingKeys: CodingKey { case identityFilter }
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            // Missing is not equivalent to an explicitly asserted null.
            guard values.contains(.identityFilter) else {
                throw Failure.invalidResponse
            }
            ownerWide = try values.decodeNil(forKey: .identityFilter)
        }
    }

    static func parseOwnerWide(status: Int, body: Data) throws -> Self {
        switch status {
        case 200: break
        case 401: throw Failure.authenticationRequired
        case 403: throw Failure.accessDenied
        case 404, 405: throw Failure.unsupported
        default: throw Failure.unexpectedStatus(status)
        }
        guard !body.isEmpty, body.count <= maximumResponseBytes else {
            throw Failure.invalidResponse
        }
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: body)
        } catch {
            throw Failure.invalidResponse
        }
        guard envelope.ok else { throw Failure.invalidResponse }
        guard envelope.data.metricsScope.ownerWide else { throw Failure.wrongIdentityScope }
        let counts = envelope.data.metrics
        guard [counts.inboxCount, counts.unreadCount, counts.draftsCount]
            .allSatisfy({ $0 >= 0 && $0 <= maximumSafeCount }),
              counts.unreadCount <= counts.inboxCount,
              let inbox = Int(exactly: counts.inboxCount),
              let unread = Int(exactly: counts.unreadCount),
              let drafts = Int(exactly: counts.draftsCount)
        else { throw Failure.invalidResponse }
        #if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
        return Self(inboxCount: inbox, unreadCount: unread, draftsCount: drafts, delivery: counts.delivery)
        #else
        return Self(inboxCount: inbox, unreadCount: unread, draftsCount: drafts)
        #endif
    }
}
