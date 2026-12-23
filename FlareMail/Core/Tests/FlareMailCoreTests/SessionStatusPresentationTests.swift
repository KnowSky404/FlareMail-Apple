import FlareMailCore
import Testing

@Test func sessionPresentationDoesNotTreatRetiredReaderAsSignedIn() {
    func project(_ status: SelfHostedInbox.Status, _ reader: OfflineReadPresentation.State?,
                 signingOut: Bool = false) -> SessionStatusPresentation {
        .resolve(signingOut: signingOut, status: status, readerState: reader)
    }

    #expect(project(.ready, .ready) == .signedIn)
    #expect(project(.ready, .loading) == .signedIn)
    #expect(project(.ready, .idle) == .signedIn)
    #expect(project(.ready, .failed(.unexpectedStatus(500))) == .signedIn)
    #expect(project(.ready, .signedOut) == .ended)
    #expect(project(.ready, nil) == .ended)
    #expect(project(.disconnected, .signedOut) == .ended)
    #expect(project(.ready, .ready, signingOut: true) == .signingOut)
    #expect(project(.disconnected, nil, signingOut: true) == .signingOut)
    #expect(project(.connecting, nil) == .reported(.connecting))
    #expect(project(.disconnected, nil) == .reported(.disconnected))
    #expect(project(.wrongCredentials, nil) == .reported(.wrongCredentials))
    #expect(project(.unsupported, nil) == .reported(.unsupported))
    #expect(project(.rateLimited, nil) == .reported(.rateLimited))
    #expect(project(.unavailable, nil) == .reported(.unavailable))
    #expect(project(.localLogoutRemoteUnconfirmed, nil) == .reported(.localLogoutRemoteUnconfirmed))
}
