import Foundation
import Observation
#if canImport(Security)
import Security
#endif

/// Device-local metadata; it is not an authenticated identity or a session.
/// The immutable tuple binds credentials even if a saved identifier is reused.
public struct InstanceProfile: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let origin: String
    public let username: String
    public private(set) var nickname: String

    public enum Failure: Error { case invalidProfile }

    public init(id: UUID = UUID(), origin: SelfHostedOrigin, username: String, nickname: String = "") throws {
        guard Self.validUsername(username), Self.validNickname(nickname) else { throw Failure.invalidProfile }
        self.id = id
        self.origin = origin.url.absoluteString
        self.username = username
        self.nickname = nickname
    }

    public var reviewedOrigin: SelfHostedOrigin? { try? SelfHostedOrigin(origin) }
    public var displayName: String { nickname.isEmpty ? (reviewedOrigin?.url.host ?? origin) : nickname }

    public static func validUsername(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && validText(value, max: 512)
    }

    public static func validNickname(_ value: String) -> Bool { validText(value, max: 160) }

    private static func validText(_ value: String, max: Int) -> Bool {
        value.utf8.count <= max && value.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return false
            default: return true
            }
        }
    }

    fileprivate var isValid: Bool {
        reviewedOrigin?.url.absoluteString == origin && Self.validUsername(username) && Self.validNickname(nickname)
    }

    fileprivate func matches(origin: SelfHostedOrigin, username: String) -> Bool {
        self.origin == origin.url.absoluteString && self.username.utf8.elementsEqual(username.utf8)
    }

    fileprivate mutating func rename(_ value: String) throws {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.validNickname(clean) else { throw Failure.invalidProfile }
        nickname = clean
    }

    /// The tuple is unambiguous because the canonical URL and UUID contain no
    /// vertical bar. Base64 preserves the exact username bytes, not a folded identity.
    public var credentialAccount: String {
        id.uuidString + "|" + origin + "|" + Data(username.utf8).base64EncodedString()
    }
}

public struct InstanceDirectory: Codable, Equatable, Sendable {
    public enum Failure: Error { case invalidDirectory, missingProfile, full, staleCredentialIntent }
    public private(set) var profiles: [InstanceProfile] = []
    public static let limit = 64
    public init() {}

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 128 * 1024 else { throw Failure.invalidDirectory }
        let directory = try JSONDecoder().decode(Self.self, from: data)
        guard directory.profiles.count <= limit else { throw Failure.invalidDirectory }
        var identifiers = Set<UUID>()
        var identities = Set<Data>()
        for profile in directory.profiles {
            let identity = Data((profile.origin + "|" + Data(profile.username.utf8).base64EncodedString()).utf8)
            guard profile.isValid, identifiers.insert(profile.id).inserted, identities.insert(identity).inserted
            else { throw Failure.invalidDirectory }
        }
        return directory
    }

    /// Must only be called once the server has actually authenticated the user.
    @discardableResult public mutating func remember(origin: SelfHostedOrigin, username: String) throws -> InstanceProfile {
        if let profile = profiles.first(where: { $0.matches(origin: origin, username: username) }) { return profile }
        guard profiles.count < Self.limit else { throw Failure.full }
        let profile = try InstanceProfile(origin: origin, username: username)
        profiles.append(profile)
        return profile
    }

    public mutating func rename(_ id: UUID, to nickname: String) throws {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { throw Failure.missingProfile }
        try profiles[index].rename(nickname)
    }

    public mutating func remove(_ id: UUID) throws {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { throw Failure.missingProfile }
        profiles.remove(at: index)
    }
}

@MainActor public protocol InstancePasswordVault {
    func password(for profile: InstanceProfile) throws -> String?
    func store(_ password: String, for profile: InstanceProfile) throws
    func forget(_ profile: InstanceProfile) throws
}

#if canImport(Security)
/// No shared web credentials, sync, or access groups. The password is only
/// accessible while unlocked on this device; it is never part of the directory.
@MainActor public struct DeviceInstancePasswordVault: InstancePasswordVault {
    public struct Failure: Error { public let status: OSStatus }
    private let service: String
    public init(service: String = "com.knowsky404.flaremail.instance-password.v1") {
        self.service = service
    }

    private func query(_ profile: InstanceProfile) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: profile.credentialAccount,
         kSecAttrSynchronizable as String: false]
    }

    public func password(for profile: InstanceProfile) throws -> String? {
        var request = query(profile)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var data: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &data)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = data as? Data,
              let result = String(data: bytes, encoding: .utf8), !result.isEmpty else {
            throw Failure(status: status == errSecSuccess ? errSecDecode : status)
        }
        return result
    }

    public func store(_ password: String, for profile: InstanceProfile) throws {
        guard !password.isEmpty else { throw Failure(status: errSecParam) }
        let request = query(profile)
        let values: [String: Any] = [
            kSecValueData as String: Data(password.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(request as CFDictionary, values as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw Failure(status: status) }
        var item = request
        values.forEach { item[$0.key] = $0.value }
        let inserted = SecItemAdd(item as CFDictionary, nil)
        guard inserted == errSecSuccess else { throw Failure(status: inserted) }
    }

    public func forget(_ profile: InstanceProfile) throws {
        let status = SecItemDelete(query(profile) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
#endif

/// Serializes all windows' directory mutations on the main actor. The
/// secret lookup is never done during loading or card rendering.
@MainActor @Observable public final class InstanceDirectoryStore {
    public static let storageKey = "flaremail.instances.v1"
    public private(set) var directory = InstanceDirectory()
    public private(set) var unavailable = false
    private var credentialRevisions: [UUID: UUID] = [:]
    private let defaults: UserDefaults
    private let vault: any InstancePasswordVault

    public init(defaults: UserDefaults, vault: any InstancePasswordVault) {
        self.defaults = defaults
        self.vault = vault
        if let value = defaults.object(forKey: Self.storageKey) {
            do {
                guard let data = value as? Data else { throw InstanceDirectory.Failure.invalidDirectory }
                directory = try InstanceDirectory.decode(data)
            } catch { unavailable = true }
        }
    }

    public func profile(_ id: UUID) -> InstanceProfile? {
        directory.profiles.first { $0.id == id }
    }

    /// An in-memory epoch shared by all scenes. A captured epoch is never
    /// sufficient to resurrect a forgotten/replaced credential.
    public func credentialRevision(for id: UUID) -> UUID? {
        credentialRevisions[id]
    }

    public func password(for profile: InstanceProfile) throws -> String? {
        guard !unavailable, self.profile(profile.id)?.credentialAccount == profile.credentialAccount else {
            throw InstanceDirectory.Failure.missingProfile
        }
        return try vault.password(for: profile)
    }

    @discardableResult public func remember(origin: SelfHostedOrigin, username: String,
                                            expectedID: UUID?, password: String?, forgetPassword: Bool = false,
                                            expectedCredentialRevision: UUID? = nil) throws -> InstanceProfile {
        guard !unavailable else { throw InstanceDirectory.Failure.invalidDirectory }
        // A deleted card must not be re-created by a late login completion.
        if let expectedID {
            guard let existing = profile(expectedID), existing.matches(origin: origin, username: username) else {
                throw InstanceDirectory.Failure.missingProfile
            }
        }
        let existing = directory.profiles.first { $0.matches(origin: origin, username: username) }
        if password != nil || forgetPassword {
            // Two concurrent "add" forms cannot overwrite one another's
            // credential, and explicit revocation wins over late completion.
            if let existing {
                guard existing.id == expectedID,
                      credentialRevision(for: existing.id) == expectedCredentialRevision else {
                    throw InstanceDirectory.Failure.staleCredentialIntent
                }
            }
        }
        var next = directory
        let profile = try next.remember(origin: origin, username: username)
        try persist(next)
        // An unavailable vault never prevents the valid card from surviving.
        if let password {
            try vault.store(password, for: profile)
            credentialRevisions[profile.id] = UUID()
        } else if forgetPassword {
            try vault.forget(profile)
            credentialRevisions[profile.id] = UUID()
        }
        return profile
    }

    public func rename(_ id: UUID, to nickname: String) throws {
        var next = directory
        try next.rename(id, to: nickname)
        try persist(next)
    }

    public func forget(_ id: UUID) throws {
        guard !unavailable, let profile = profile(id) else { throw InstanceDirectory.Failure.missingProfile }
        try vault.forget(profile)
        credentialRevisions[id] = UUID()
    }

    public func remove(_ id: UUID) throws {
        var next = directory
        try next.remove(id)
        // On a deletion failure, retain the card so its secret is never orphaned.
        try forget(id)
        try persist(next)
        credentialRevisions[id] = nil
    }

    private func persist(_ next: InstanceDirectory) throws {
        guard !unavailable else { throw InstanceDirectory.Failure.invalidDirectory }
        let data = try JSONEncoder().encode(next)
        _ = try InstanceDirectory.decode(data)
        defaults.set(data, forKey: Self.storageKey)
        directory = next
    }
}
