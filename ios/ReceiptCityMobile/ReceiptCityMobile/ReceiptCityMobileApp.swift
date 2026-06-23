import SwiftUI

@main
struct ReceiptCityMobileApp: App {
    @StateObject private var store = ReceiptCityStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
        }
    }
}
