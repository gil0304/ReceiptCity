import SwiftUI
import UIKit
import VisionKit

struct ContentView: View {
    @EnvironmentObject private var store: ReceiptCityStore
    @EnvironmentObject private var premium: PremiumStore
    @StateObject private var lookStore = CityLookStore()
    @StateObject private var liveSky = LiveSkyStore()
    @AppStorage("hasOnboarded") private var hasOnboarded = false

    @State private var pickerSource: UIImagePickerController.SourceType?
    @State private var isShowingScanner = false
    @State private var draft: ReceiptDraft?
    @State private var isReading = false
    @State private var alertTitle = ""
    @State private var errorMessage: String?
    @State private var cameraResetToken = 0
    @State private var isShowingRecords = false
    @State private var isShowingSettings = false
    @State private var isShowingPaywall = false
    @State private var isShowingUpgradeCard = false
    @State private var opensPaywallAfterCard = false
    @State private var shareImage: ShareItem?
    @State private var snapshotter = CitySnapshotter()
    @State private var isShowingCustomize = false
    @State private var isShowingMovie = false
    @State private var sceneRefresh = 0

    private var look: CityLook {
        #if DEBUG
        if let demo = ScreenshotDemo.look { return demo }
        #endif
        return lookStore.effective(isPremium: premium.isActive)
    }

    /// The live sky is a Premium feature (or being tried in the customize sheet).
    private var environment: CityEnvironment {
        #if DEBUG
        if let demo = ScreenshotDemo.environment { return demo }
        #endif
        return premium.isActive || lookStore.preview != nil ? liveSky.environment(for: look) : .standard
    }

    var body: some View {
        ZStack {
            CitySceneView(
                city: store.city,
                selectedCategory: store.selectedBuilding?.category,
                cameraResetToken: cameraResetToken,
                environment: environment,
                look: look,
                refreshToken: sceneRefresh,
                snapshotter: snapshotter,
                onSelect: { category in
                    store.selectedBuilding = store.city.buildings.first(where: { $0.category == category })
                }
            )
            .ignoresSafeArea()

            VStack(spacing: 10) {
                topBar
                Spacer()
                if let selected = store.selectedBuilding {
                    BuildingChip(building: selected) { store.selectedBuilding = nil }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if store.monthReceipts.isEmpty {
                    Text("レシートを撮ると街が育ちます")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect(in: .capsule)
                }
                actionBar
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .animation(.snappy, value: store.selectedBuilding)
        }
        .background(Color(red: 0.82, green: 0.93, blue: 0.94).ignoresSafeArea())
        .sheet(item: Binding(
            get: { pickerSource.map(PickerRoute.init(sourceType:)) },
            set: { pickerSource = $0?.sourceType }
        )) { route in
            ImagePicker(
                sourceType: route.sourceType,
                onImage: { image in
                    pickerSource = nil
                    readReceipt([image])
                },
                onCancel: { pickerSource = nil }
            )
            .ignoresSafeArea()
        }
        .sheet(isPresented: $isShowingScanner) {
            DocumentScanner(
                onImages: { images in
                    isShowingScanner = false
                    readReceipt(images)
                },
                onCancel: { isShowingScanner = false },
                onError: { error in
                    isShowingScanner = false
                    showAlert("読み取りエラー", error.localizedDescription)
                }
            )
            .ignoresSafeArea()
        }
        .sheet(item: $draft) { draft in
            ReceiptConfirmationSheet(draft: draft, onCancel: { self.draft = nil }) { confirmed in
                switch store.save(confirmed) {
                case .saved:
                    self.draft = nil
                    if !premium.isActive, UpgradePrompt.registerReceipt() {
                        suggestPremium()
                    }
                case .duplicated:
                    self.draft = nil
                    showAlert("登録済み", "同じレシートがすでにあります。")
                }
            }
        }
        .sheet(isPresented: $isShowingRecords) { RecordsView() }
        .sheet(isPresented: $isShowingSettings) { SettingsView() }
        .sheet(isPresented: $isShowingCustomize) {
            CityCustomizeView(initial: look)
                .environmentObject(lookStore)
                .environmentObject(liveSky)
        }
        .fullScreenCover(isPresented: $isShowingMovie, onDismiss: { sceneRefresh += 1 }) {
            CityMovieView(receipts: store.receipts, look: look)
        }
        .task(id: liveSky.now) {
            if look.liveTime, look.liveWeather, premium.isActive || lookStore.preview != nil {
                await liveSky.refreshWeather()
            }
        }
        .sheet(isPresented: $isShowingPaywall) { PaywallView() }
        #if DEBUG
        .task { openScreenshotScreen() }
        #endif
        .sheet(isPresented: $isShowingUpgradeCard, onDismiss: {
            if opensPaywallAfterCard {
                opensPaywallAfterCard = false
                isShowingPaywall = true
            }
        }) {
            UpgradeCard(
                onOpen: {
                    opensPaywallAfterCard = true
                    isShowingUpgradeCard = false
                },
                onLater: { isShowingUpgradeCard = false }
            )
        }
        .sheet(item: $shareImage) { item in
            ActivityView(items: [item.image])
                .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: Binding(get: { !hasOnboarded }, set: { hasOnboarded = !$0 })) {
            OnboardingView { hasOnboarded = true }
        }
        .alert(alertTitle, isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .overlay {
            if isReading {
                ZStack {
                    Color.black.opacity(0.28).ignoresSafeArea()
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .padding(28)
                        .glassEffect(in: .rect(cornerRadius: 22))
                        .accessibilityLabel("読み取り中")
                }
            }
        }
    }

    #if DEBUG
    private func openScreenshotScreen() {
        switch ScreenshotDemo.screen {
        case "records": isShowingRecords = true
        case "customize": isShowingCustomize = true
        case "paywall": isShowingPaywall = true
        case "confirm": draft = ScreenshotDemo.draft
        default: break
        }
    }
    #endif

    // MARK: - Top bar

    private var topBar: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    monthSwitcher
                    Spacer()
                    CircleButton(symbol: "square.and.arrow.up", label: "街を共有") { shareCity() }
                    CircleButton(symbol: "list.bullet", label: "記録") { isShowingRecords = true }
                    CircleButton(symbol: "gearshape", label: "設定") { isShowingSettings = true }
                }
                HStack(spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(yen(store.city.totalAmount))
                            .font(.title3.bold().monospacedDigit())
                        Text("Lv \(store.city.level)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(in: .capsule)
                    .accessibilityElement(children: .combine)
                    Spacer()
                    CircleButton(symbol: "film", label: "街のムービー") { isShowingMovie = true }
                    CircleButton(symbol: "paintpalette", label: "街のカスタマイズ") { isShowingCustomize = true }
                    CircleButton(symbol: "scope", label: "視点を戻す") { cameraResetToken += 1 }
                }
            }
        }
    }

    private var monthSwitcher: some View {
        let canGoForward = store.displayMonth < store.currentMonth

        return HStack(spacing: 2) {
            Button {
                if let previous = store.month(offsetBy: -1) { store.show(month: previous) }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.footnote.weight(.bold))
                    .frame(width: 34, height: 36)
            }
            .accessibilityLabel("前の月")

            Text(monthTitle(store.displayMonth))
                .font(.subheadline.bold().monospacedDigit())
                .lineLimit(1)
                .fixedSize()

            Button {
                if let next = store.month(offsetBy: 1) { store.show(month: next) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .frame(width: 34, height: 36)
            }
            .disabled(!canGoForward)
            .accessibilityLabel("次の月")
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    // MARK: - Actions

    private var actionBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    if VNDocumentCameraViewController.isSupported {
                        isShowingScanner = true
                    } else {
                        pickerSource = .camera
                    }
                } label: {
                    Label("撮影", systemImage: "camera.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.glassProminent)

                Button { pickerSource = .photoLibrary } label: {
                    Image(systemName: "photo.on.rectangle")
                        .font(.headline)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.glass)
                .accessibilityLabel("写真から読み取る")

                Button { draft = ReceiptExtractionService.manualDraft() } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.headline)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.glass)
                .accessibilityLabel("手入力")
            }
            .controlSize(.large)
        }
    }

    /// Shows the Premium card once the confirmation sheet has closed and the city has visibly grown.
    private func suggestPremium() {
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard draft == nil, !isReading, !premium.isActive else { return }
            isShowingUpgradeCard = true
        }
    }

    private func shareCity() {
        store.selectedBuilding = nil
        // Let the highlight disappear before taking the picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if let image = snapshotter.snapshot() {
                shareImage = ShareItem(image: image)
            }
        }
    }

    private func readReceipt(_ images: [UIImage]) {
        guard let firstImage = images.first else { return }
        isReading = true
        Task {
            do {
                let text = try await OCRService.recognizeText(in: images)
                draft = await ReceiptExtractionService.extract(from: text, image: firstImage)
            } catch {
                showAlert("読み取りエラー", error.localizedDescription)
            }
            isReading = false
        }
    }

    private func showAlert(_ title: String, _ message: String) {
        alertTitle = title
        errorMessage = message
    }
}

private struct PickerRoute: Identifiable {
    let id = UUID()
    var sourceType: UIImagePickerController.SourceType
}

private struct ShareItem: Identifiable {
    let id = UUID()
    var image: UIImage
}

struct CircleButton: View {
    var symbol: String
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 40, height: 40)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct BuildingChip: View {
    var building: BuildingModel
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            CategoryBadge(category: building.category, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(building.name)
                    .font(.headline)
                Text("\(building.category.name) · \(building.relatedCount)件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(yen(building.relatedAmount))
                .font(.headline.monospacedDigit())
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("閉じる")
        }
        .padding(12)
        .glassEffect(in: .rect(cornerRadius: 22))
    }
}

struct CategoryBadge: View {
    var category: ExpenseCategory
    var size: CGFloat = 30

    var body: some View {
        Circle()
            .fill(category.color)
            .frame(width: size, height: size)
            .overlay(
                Text(category.shortName)
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(.white)
            )
            .accessibilityHidden(true)
    }
}

func yen(_ value: Int) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.currencyCode = "JPY"
    formatter.maximumFractionDigits = 0
    return formatter.string(from: NSNumber(value: value)) ?? "¥\(value)"
}

func monthTitle(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ja_JP")
    formatter.dateFormat = "yyyy年M月"
    return formatter.string(from: date)
}
