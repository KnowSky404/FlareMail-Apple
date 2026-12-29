import Foundation
import Testing
@testable import FlareMailCore

@MainActor private final class TestVault: InstancePasswordVault {
    var values: [String: String] = [:]
    var reads = 0
    var failDelete = false
    func password(for profile: InstanceProfile) throws -> String? {
        reads += 1
        return values[profile.credentialAccount]
    }
    func store(_ password: String, for profile: InstanceProfile) throws { values[profile.credentialAccount] = password }
    func forget(_ profile: InstanceProfile) throws {
        if failDelete { throw InstanceDirectory.Failure.invalidDirectory }
        values[profile.credentialAccount] = nil
    }
}

@Test @MainActor func instanceDirectoryIsolatesSecretsAndPreservesCardsAcrossRelaunch() throws {
    let name = "instance-test-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let vault = TestVault()
    let first = try SelfHostedOrigin("HTTPS://MAIL.EXAMPLE:443/")
    let second = try SelfHostedOrigin("https://mail.example:8443")
    let store = InstanceDirectoryStore(defaults: defaults, vault: vault)
    let a = try store.remember(origin: first, username: "Owner", expectedID: nil, password: "a-private-secret")
    let duplicate = try store.remember(origin: try SelfHostedOrigin("https://mail.example"), username: "Owner", expectedID: nil, password: nil)
    #expect(a.id == duplicate.id)
    let b = try store.remember(origin: second, username: "Owner", expectedID: nil, password: "b-private-secret")
    let c = try store.remember(origin: first, username: "other", expectedID: nil, password: nil)
    #expect(Set([a.id,b.id,c.id]).count == 3)
    #expect(vault.reads == 0)
    let data = try #require(defaults.data(forKey: InstanceDirectoryStore.storageKey))
    let json = try #require(String(data: data, encoding: .utf8))
    #expect(!json.contains("private-secret"))
    let restarted = InstanceDirectoryStore(defaults: defaults, vault: vault)
    #expect(vault.reads == 0)
    #expect(restarted.directory.profiles.count == 3)
    #expect(try restarted.password(for: a) == "a-private-secret")
    #expect(try restarted.password(for: b) == "b-private-secret")
    #expect(try restarted.password(for: c) == nil)
    let forged = try InstanceProfile(id: a.id, origin: second, username: a.username)
    #expect(throws: InstanceDirectory.Failure.missingProfile) { try restarted.password(for: forged) }
    try restarted.rename(a.id, to: "Personal")
    #expect(restarted.profile(a.id)?.displayName == "Personal")
    try restarted.forget(a.id)
    #expect(try restarted.password(for: a) == nil)
    #expect(try restarted.password(for: b) == "b-private-secret")
    vault.failDelete = true
    #expect(throws: InstanceDirectory.Failure.invalidDirectory) { try restarted.remove(b.id) }
    #expect(restarted.profile(b.id) != nil)
    vault.failDelete = false
    try restarted.remove(b.id)
    #expect(restarted.profile(b.id) == nil && vault.values[b.credentialAccount] == nil)
    #expect(throws: InstanceDirectory.Failure.missingProfile) {
        try restarted.remember(origin: second, username: "Owner", expectedID: b.id, password: "stale")
    }
}

@Test @MainActor func invalidSavedInstanceDirectoryFailsClosedWithoutOverwriting() throws {
    let name = "instance-test-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let vault = TestVault()
    let corrupt = Data("{not a directory}".utf8)
    defaults.set(corrupt, forKey: InstanceDirectoryStore.storageKey)
    let store = InstanceDirectoryStore(defaults: defaults, vault: vault)
    #expect(store.unavailable && store.directory.profiles.isEmpty)
    #expect(throws: InstanceDirectory.Failure.invalidDirectory) {
        try store.remember(origin: try SelfHostedOrigin("https://one.example"), username: "owner", expectedID: nil, password: "secret")
    }
    #expect(defaults.data(forKey: InstanceDirectoryStore.storageKey) == corrupt)
    #expect(vault.values.isEmpty && vault.reads == 0)
}

@Test func instanceDirectoryRejectsUnsafeOrDuplicateStoredIdentities() throws {
    let id = UUID().uuidString
    let bad = """
        {"profiles":[{"id":"\(id)","origin":"https://a.example/path","username":"owner","nickname":""}]}
        """
    #expect(throws: InstanceDirectory.Failure.invalidDirectory) { try InstanceDirectory.decode(Data(bad.utf8)) }
    let duplicate = """
        {"profiles":[{"id":"\(id)","origin":"https://a.example","username":"owner","nickname":""},
        {"id":"\(UUID().uuidString)","origin":"https://a.example","username":"owner","nickname":"second"}]}
        """
    #expect(throws: InstanceDirectory.Failure.invalidDirectory) { try InstanceDirectory.decode(Data(duplicate.utf8)) }
    let origin = try SelfHostedOrigin("https://a.example")
    #expect(throws: InstanceProfile.Failure.invalidProfile) {
        try InstanceProfile(origin: origin, username: "owner\n")
    }
}

@Test @MainActor func credentialRevocationWinsOverOtherSceneAndInFlightLogin() throws {
    let name = "instance-test-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let vault = TestVault()
    let store = InstanceDirectoryStore(defaults: defaults, vault: vault)
    let origin = try SelfHostedOrigin("https://a.example")
    let card = try store.remember(origin: origin, username: "owner", expectedID: nil, password: "old")
    let sceneRevision = store.credentialRevision(for: card.id)
    let pendingLoginRevision = store.credentialRevision(for: card.id)
    #expect(try store.password(for: card) == "old")
    try store.forget(card.id)
    #expect(store.credentialRevision(for: card.id) != sceneRevision)
    #expect(try store.password(for: card) == nil)
    #expect(throws: InstanceDirectory.Failure.staleCredentialIntent) {
        try store.remember(origin: origin, username: "owner", expectedID: card.id,
            password: "old", expectedCredentialRevision: pendingLoginRevision)
    }
    #expect(throws: InstanceDirectory.Failure.staleCredentialIntent) {
        try store.remember(origin: origin, username: "owner", expectedID: nil,
            password: "parallel-add")
    }
    #expect(try store.password(for: card) == nil)
    let currentRevision = store.credentialRevision(for: card.id)
    _ = try store.remember(origin: origin, username: "owner", expectedID: card.id,
        password: "explicit-new", expectedCredentialRevision: currentRevision)
    #expect(try store.password(for: card) == "explicit-new")
    #expect(throws: InstanceDirectory.Failure.staleCredentialIntent) {
        try store.remember(origin: origin, username: "owner", expectedID: card.id,
            password: nil, forgetPassword: true, expectedCredentialRevision: currentRevision)
    }
    #expect(try store.password(for: card) == "explicit-new")
}
