import StoreKit
import SwiftUI

/// Product identifiers must match the subscriptions created in App Store Connect
/// (and `ReceiptCity.storekit` for local testing).
enum PremiumProduct {
    static let monthly = "com.receiptcity.mobile.premium.monthly"
    static let yearly = "com.receiptcity.mobile.premium.yearly"
    static let all = [yearly, monthly]
}

enum AppLinks {
    /// Apple's standard EULA, used as the subscription terms of use.
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
}

/// What the Premium subscription unlocks: a richer city.
enum PremiumFeature: CaseIterable, Identifiable {
    case movie
    case customize
    case liveSky

    var id: Self { self }

    var title: String {
        switch self {
        case .movie: "ムービー保存"
        case .customize: "街のカスタマイズ"
        case .liveSky: "リアルな時間と天気"
        }
    }

    var symbol: String {
        switch self {
        case .movie: "film"
        case .customize: "paintpalette"
        case .liveSky: "cloud.sun"
        }
    }
}

/// Tracks whether the user has an active Premium subscription.
@MainActor
final class PremiumStore: ObservableObject {
    @Published private(set) var isActive = false

    private var updates: Task<Void, Never>?

    init() {
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                }
                await self?.refresh()
            }
        }
        Task { await refresh() }
        UpgradePrompt.recordFirstLaunch()
    }

    deinit {
        updates?.cancel()
    }

    func refresh() async {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debugPremium") {
            isActive = true
            return
        }
        #endif
        var active = false
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  PremiumProduct.all.contains(transaction.productID),
                  transaction.revocationDate == nil
            else { continue }
            if let expiration = transaction.expirationDate, expiration < Date() { continue }
            active = true
        }
        isActive = active
    }

}

/// Decides when to suggest Premium to free users: every `interval` new receipts,
/// but not during the first `graceDays` days after the first launch.
enum UpgradePrompt {
    static let interval = 10
    static let graceDays = 3

    private static let countKey = "upgradePrompt.receiptCount"
    private static let firstLaunchKey = "upgradePrompt.firstLaunch"

    static func recordFirstLaunch(now: Date = Date()) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: firstLaunchKey) == nil {
            defaults.set(now, forKey: firstLaunchKey)
        }
    }

    /// Counts a newly added receipt and returns true when the prompt should be shown.
    static func registerReceipt(now: Date = Date()) -> Bool {
        let defaults = UserDefaults.standard
        let count = defaults.integer(forKey: countKey) + 1
        defaults.set(count, forKey: countKey)
        let firstLaunch = defaults.object(forKey: firstLaunchKey) as? Date ?? now
        return shouldPrompt(count: count, firstLaunch: firstLaunch, now: now)
    }

    static func shouldPrompt(count: Int, firstLaunch: Date, now: Date) -> Bool {
        let graceEnd = Calendar.current.date(byAdding: .day, value: graceDays, to: firstLaunch) ?? firstLaunch
        return count % interval == 0 && now >= graceEnd
    }
}

/// A small card that suggests Premium; "Premiumを見る" opens the full paywall.
struct UpgradeCard: View {
    var onOpen: () -> Void
    var onLater: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "building.2.crop.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("Premium")
                .font(.title2.bold())
            HStack(alignment: .top, spacing: 18) {
                ForEach(PremiumFeature.allCases) { feature in
                    VStack(spacing: 6) {
                        Image(systemName: feature.symbol)
                            .font(.title3)
                            .foregroundStyle(.tint)
                            .frame(height: 26)
                        Text(feature.title)
                            .font(.caption2.weight(.semibold))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            VStack(spacing: 4) {
                Button(action: onOpen) {
                    Text("Premiumを見る")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                Button("あとで", action: onLater)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .presentationDetents([.height(360)])
        .presentationDragIndicator(.visible)
    }
}

struct PaywallView: View {
    @EnvironmentObject private var premium: PremiumStore
    @Environment(\.dismiss) private var dismiss
    @State private var isShowingPrivacy = false

    var body: some View {
        SubscriptionStoreView(productIDs: PremiumProduct.all) {
            VStack(spacing: 22) {
                Image(systemName: "building.2.crop.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                Text("Premium")
                    .font(.largeTitle.bold())
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(PremiumFeature.allCases) { feature in
                        Label(feature.title, systemImage: feature.symbol)
                            .font(.headline)
                    }
                }
            }
            .padding(.top, 32)
            .padding(.horizontal, 24)
        }
        .subscriptionStoreControlStyle(.prominentPicker)
        .storeButton(.visible, for: .restorePurchases, .policies)
        .storeButton(.visible, for: .cancellation)
        .subscriptionStorePolicyDestination(url: AppLinks.terms, for: .termsOfService)
        .subscriptionStorePolicyDestination(for: .privacyPolicy) {
            PrivacyPolicyView()
        }
        .onInAppPurchaseCompletion { _, _ in
            await premium.refresh()
            if premium.isActive { dismiss() }
        }
        .tint(Color(red: 0.18, green: 0.50, blue: 0.45))
    }
}
