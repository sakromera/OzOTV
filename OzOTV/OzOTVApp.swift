import SwiftUI

@main struct OzOTVApp: App {
    @State private var pendingDeepLink: TopShelfPlayPayload?

    var body: some Scene {
        WindowGroup {
            ContentView(pendingDeepLink: $pendingDeepLink)
                .onOpenURL { url in
                    if let payload = TopShelfPlayPayload.decode(from: url) {
                        pendingDeepLink = payload
                    }
                }
        }
    }
}
