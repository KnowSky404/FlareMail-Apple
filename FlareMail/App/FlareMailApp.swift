import FlareMailCore
import SwiftUI

#if FLAREMAIL_INTERNAL_OUTBOUND && (!FLAREMAIL_INTERNAL_FEATURE || !FLAREMAIL_SELF_HOSTED)
#error("The outbound candidate requires the genuine internal feature profile.")
#endif
#if FLAREMAIL_INTERNAL_OUTBOUND && FLAREMAIL_INTERNAL_FEATURE_UI_TEST
#error("Outbound and the draft-expiry fixture cannot be mixed.")
#endif

#if FLAREMAIL_INTERNAL_FEATURE_UI_TEST && !DEBUG
#error("The internal editor expiry fixture is Debug-only.")
#endif

#if FLAREMAIL_INTERNAL_FEATURE && !FLAREMAIL_SELF_HOSTED
#error("An internal feature candidate requires the genuine self-hosted transport.")
#endif
#if FLAREMAIL_INTERNAL_FEATURE && (FLAREMAIL_LOOPBACK_TRIAGE_TEST || FLAREMAIL_LOOPBACK_DRAFT_TEST || FLAREMAIL_LOOPBACK_DELIVERY_TEST)
#error("Local experiment flags must not be combined with the internal feature candidate.")
#endif

#if FLAREMAIL_SELF_HOSTED && (FLAREMAIL_SELF_HOSTED_UI_TEST || FLAREMAIL_INTERNAL_FIXTURE || FLAREMAIL_PRE_SESSION || FLAREMAIL_LOOPBACK_TLS_TEST)
#error("The real read-only candidate and fixture or PRE configurations must not be mixed.")
#endif

#if FLAREMAIL_OUTBOUND_STORAGE_UI_TEST && (!DEBUG || !FLAREMAIL_INTERNAL_OUTBOUND || !targetEnvironment(simulator))
#error("The outbound storage probe is Debug-only and simulator-only.")
#endif

@main
struct FlareMailApp: App {
    var body: some Scene {
        WindowGroup {
            Group {
#if FLAREMAIL_SELF_HOSTED || FLAREMAIL_SELF_HOSTED_UI_TEST
            #if FLAREMAIL_OUTBOUND_STORAGE_UI_TEST
            let args = ProcessInfo.processInfo.arguments
            let probeID = args.first(where: { UUID(uuidString: $0) != nil }) ?? ""
            Text(verbatim: OutboundStorageProbe.run(identifier: probeID, verify: args.contains("--verify-storage-probe")))
            #else
            SelfHostedInboxView()
            #endif
#elseif FLAREMAIL_INTERNAL_FIXTURE
            PREInboxFixtureView()
#else
            InboxView()
#endif
            }
            .tint(FlareMailDesign.action)
        }
    }
}
