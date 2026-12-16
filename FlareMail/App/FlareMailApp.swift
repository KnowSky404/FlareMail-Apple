import FlareMailCore
import SwiftUI

@main
struct FlareMailApp: App {
    var body: some Scene {
        WindowGroup {
            InboxView(inbox: .demo)
        }
    }
}
