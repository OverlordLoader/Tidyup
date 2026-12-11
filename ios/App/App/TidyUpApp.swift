import SwiftUI

@main
struct TidyUpApp: App {
    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            // UI tests use an isolated simulator; never contact ad services.
            _ = StoreManager.shared
            StoreManager.shared.grantStarterStockIfNeeded()
            return
        }
        #endif
        // Google Mobile Ads (test IDs in DEBUG; real IDs are TODOs for release).
        // Safe to call before the UI appears; no-ops gracefully offline.
        AdsManager.shared.configure()
        // Warms the StoreKit product cache and current entitlements.
        _ = StoreManager.shared
        // Free starter booster stock, once (Package C).
        StoreManager.shared.grantStarterStockIfNeeded()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
