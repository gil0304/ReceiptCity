import SwiftUI
import UIKit
import VisionKit

struct ContentView: View {
    @EnvironmentObject private var store: ReceiptCityStore
    @State private var pickerSource: UIImagePickerController.SourceType?
    @State private var isShowingScanner = false
    @State private var draft: ReceiptDraft?
    @State private var isReading = false
    @State private var alertTitle = "読み取りエラー"
    @State private var errorMessage: String?
    @State private var cameraZoom: CGFloat = 1.0

    var body: some View {
        ZStack(alignment: .bottom) {
            CitySceneView(
                city: store.city,
                selectedCategory: store.selectedBuilding?.category,
                cameraZoom: cameraZoom,
                onSelect: { category in
                    store.selectedBuilding = store.city.buildings.first(where: { $0.category == category })
                }
            )
            .ignoresSafeArea()

            VStack(spacing: 12) {
                topStatus
                Spacer()
                bottomPanel
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 18)

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    zoomControls
                }
                .padding(.trailing, 16)
                .padding(.bottom, 230)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.82, green: 0.93, blue: 0.94).ignoresSafeArea())
        .sheet(item: Binding(
            get: { pickerSource.map(PickerRoute.init(sourceType:)) },
            set: { pickerSource = $0?.sourceType }
        )) { route in
            ImagePicker(
                sourceType: route.sourceType,
                onImage: { image in
                    pickerSource = nil
                    readReceipt(image)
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
                    alertTitle = "読み取りエラー"
                    errorMessage = error.localizedDescription
                }
            )
            .ignoresSafeArea()
        }
        .sheet(item: $draft) { draft in
            ReceiptConfirmationSheet(
                draft: draft,
                onCancel: { self.draft = nil },
                onSave: { confirmed in
                    switch store.save(confirmed) {
                    case .saved:
                        self.draft = nil
                    case .duplicated:
                        self.draft = nil
                        alertTitle = "登録済み"
                        errorMessage = "同じレシートがすでに街に反映されています。"
                    }
                }
            )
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
                    VStack(spacing: 14) {
                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                        Text("レシートを解析しています")
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
        }
    }

    private var topStatus: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    store.moveMonth(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .background(.regularMaterial, in: Circle())

                Text(monthTitle(store.displayMonth))
                    .font(.subheadline.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())

                Button {
                    store.moveMonth(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .background(.regularMaterial, in: Circle())
            }

            HStack(spacing: 10) {
                StatusPill(title: "街Lv", value: "\(store.city.level)")
                StatusPill(title: "月合計", value: yen(store.city.totalAmount))
                StatusPill(title: "住民", value: "\(store.city.population)人")
            }
        }
    }

    private var bottomPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(store.city.cityType)
                    .font(.title2.bold())
                Text(store.city.residentComment)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let selected = store.selectedBuilding {
                BuildingSummary(building: selected)
            }

            HStack(spacing: 12) {
                Button {
                    if VNDocumentCameraViewController.isSupported {
                        isShowingScanner = true
                    } else {
                        pickerSource = .camera
                    }
                } label: {
                    Label("撮影", systemImage: "camera.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryMobileButtonStyle())

                Button {
                    pickerSource = .photoLibrary
                } label: {
                    Label("写真", systemImage: "photo.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryMobileButtonStyle())

                Button {
                    draft = ReceiptExtractionService.manualDraft()
                } label: {
                    Label("手入力", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryMobileButtonStyle())
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 24, y: 12)
    }

    private var zoomControls: some View {
        VStack(spacing: 10) {
            Button {
                changeZoom(by: 0.16)
            } label: {
                Image(systemName: "plus.magnifyingglass")
                    .font(.title3.weight(.semibold))
                    .frame(width: 46, height: 46)
            }

            Button {
                cameraZoom = 1.0
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.title3.weight(.semibold))
                    .frame(width: 46, height: 46)
            }

            Button {
                changeZoom(by: -0.16)
            } label: {
                Image(systemName: "minus.magnifyingglass")
                    .font(.title3.weight(.semibold))
                    .frame(width: 46, height: 46)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(red: 0.12, green: 0.18, blue: 0.16))
        .padding(8)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.10), radius: 14, y: 7)
    }

    private func readReceipt(_ image: UIImage) {
        readReceipt([image])
    }

    private func changeZoom(by delta: CGFloat) {
        cameraZoom = min(1.6, max(0.65, cameraZoom + delta))
    }

    private func readReceipt(_ images: [UIImage]) {
        guard let firstImage = images.first else { return }
        isReading = true
        Task {
            do {
                let text = try await OCRService.recognizeText(in: images)
                let parsed = await ReceiptExtractionService.extract(from: text, image: firstImage)
                await MainActor.run {
                    draft = parsed
                    isReading = false
                }
            } catch {
                await MainActor.run {
                    alertTitle = "読み取りエラー"
                    errorMessage = error.localizedDescription
                    isReading = false
                }
            }
        }
    }
}

private struct PickerRoute: Identifiable {
    let id = UUID()
    var sourceType: UIImagePickerController.SourceType
}

private struct StatusPill: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct BuildingSummary: View {
    var building: BuildingModel

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(building.category.color)
                .frame(width: 38, height: 38)
                .overlay(Text(building.category.shortName).font(.caption.bold()).foregroundStyle(.white))
            VStack(alignment: .leading, spacing: 2) {
                Text(building.name)
                    .font(.headline)
                Text("\(building.category.areaName) / Lv.\(building.level) / \(building.relatedCount)回")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(yen(building.relatedAmount))
                .font(.subheadline.bold())
        }
        .padding(12)
        .background(Color.white.opacity(0.56), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct ReceiptConfirmationSheet: View {
    @State private var editable: ReceiptDraft
    var onCancel: () -> Void
    var onSave: (ReceiptDraft) -> Void

    init(draft: ReceiptDraft, onCancel: @escaping () -> Void, onSave: @escaping (ReceiptDraft) -> Void) {
        _editable = State(initialValue: draft)
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                if let image = editable.image {
                    Section {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }

                Section("読み取り内容") {
                    DatePicker("購入日時", selection: $editable.purchasedAt)
                    TextField("店名", text: $editable.storeName)
                    TextField("合計金額", value: $editable.totalAmount, format: .number)
                        .keyboardType(.numberPad)
                    Picker("カテゴリ", selection: $editable.category) {
                        ForEach(ExpenseCategory.allCases) { category in
                            Text(category.name).tag(category)
                        }
                    }
                    TextField("メモ", text: $editable.memo, axis: .vertical)
                }

                Section("街への反映") {
                    HStack {
                        Circle()
                            .fill(editable.category.color)
                            .frame(width: 34, height: 34)
                            .overlay(Text(editable.category.shortName).font(.caption.bold()).foregroundStyle(.white))
                        VStack(alignment: .leading) {
                            Text(editable.category.areaName)
                                .font(.headline)
                            Text(impactText(for: editable))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(editable.rawOCRText.isEmpty ? "手入力" : "確認")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("破棄", role: .cancel, action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("街に反映") {
                        onSave(editable)
                    }
                    .fontWeight(.bold)
                    .disabled(editable.totalAmount <= 0)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func impactText(for draft: ReceiptDraft) -> String {
        if draft.totalAmount >= 10_001 { return "ランドマーク候補として街に残ります。" }
        if draft.totalAmount >= 5_001 { return "大型施設として区画が発展します。" }
        if draft.totalAmount >= 1_501 { return "中型施設が増えます。" }
        if draft.totalAmount >= 501 { return "小型店舗が増えます。" }
        return "小さな看板やベンチが増えます。"
    }
}

private struct PrimaryMobileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline.bold())
            .foregroundStyle(.white)
            .padding(.vertical, 15)
            .background(Color(red: 0.18, green: 0.50, blue: 0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

private struct SecondaryMobileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline.bold())
            .foregroundStyle(Color(red: 0.13, green: 0.20, blue: 0.17))
            .padding(.vertical, 15)
            .background(Color.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.72 : 1)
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
    formatter.dateFormat = "yyyy年M月の街"
    return formatter.string(from: date)
}
