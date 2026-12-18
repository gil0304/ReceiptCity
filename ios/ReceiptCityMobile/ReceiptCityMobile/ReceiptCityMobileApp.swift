import SwiftUI

@main
struct ReceiptCityMobileApp: App {
    @StateObject private var store = ReceiptCityStore()
    @StateObject private var premium = PremiumStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(premium)
                .tint(Color(red: 0.18, green: 0.50, blue: 0.45))
        }
        .onChange(of: scenePhase) { _, phase in
            // Pick up receipts added on other devices while the app was in the background.
            if phase == .active { store.reload() }
        }
    }
}
