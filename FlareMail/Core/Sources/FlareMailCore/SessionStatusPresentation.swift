/// A pure projection of the existing connection and reader state for
/// presentation only. A reader can retire before its model clears the
/// reference: the old model's ready status must not imply authentication.
public enum SessionStatusPresentation: Equatable {
    case signingOut
    case signedIn
    case ended
    case reported(SelfHostedInbox.Status)

    public static func resolve(signingOut: Bool, status: SelfHostedInbox.Status,
                               readerState: OfflineReadPresentation.State?) -> Self {
        if signingOut { return .signingOut }
        if case .signedOut? = readerState { return .ended }
        if status == .ready {
            return readerState == nil ? .ended : .signedIn
        }
        return .reported(status)
    }
}
