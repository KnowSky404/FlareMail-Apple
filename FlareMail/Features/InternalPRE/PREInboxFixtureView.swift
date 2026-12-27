#if DEBUG && targetEnvironment(simulator) && (FLAREMAIL_INTERNAL_FIXTURE || FLAREMAIL_SELF_HOSTED_UI_TEST)
import SwiftUI

/// Only dedicated simulator screens use this table. Shared views take static, unformatted keys.
func fixtureLabel(_ key: String.LocalizationValue) -> LocalizedStringKey {
    LocalizedStringKey(String(localized: key, table: "FixtureUI"))
}
#endif

#if FLAREMAIL_INTERNAL_FIXTURE
import FlareMailCore

struct PREInboxFixtureView: View {
    @State private var fixture = PREInboxFixture()
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(fixtureLabel("Synthetic mailbox. No real account or network is used."))
                }
                if let reader = fixture.reader {
                    Section("Inbox") {
                        ForEach(Array((reader.page?.messages ?? []).enumerated()), id: \.element.id) { index, row in
                            Button(row.subject) { Task { await reader.open(row: index) } }
                                .accessibilityIdentifier("fixture-message")
                        }
                        if let body = reader.body { Text(verbatim: body) }
                    }
                } else {
                    Section(fixtureLabel("Sign in to the fixture")) {
                        Text(fixtureLabel("Use fixture / synthetic-only. Do not enter a real account."))
                        TextField("Username", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $password)
                        Button("Sign in") {
                            let name = username
                            let secret = password
                            password = ""
                            Task { await fixture.login(username: name, password: secret) }
                        }
                        .disabled(username.isEmpty || password.isEmpty || fixture.status == .connecting)
                        if fixture.status == .connecting { ProgressView() }
                        if fixture.status == .denied { Text(fixtureLabel("The synthetic account did not match.")) }
                        if fixture.status == .failed { Text(fixtureLabel("Could not open the synthetic inbox. Try again.")) }
                    }
                }
                if fixture.status == .inbox || fixture.status == .connecting {
                    Button("Sign out") {
                        username = ""
                        password = ""
                        Task { await fixture.logout() }
                    }
                }
            }
            .navigationTitle(fixtureLabel("Internal PRE Fixture"))
        }
    }
}
#endif
