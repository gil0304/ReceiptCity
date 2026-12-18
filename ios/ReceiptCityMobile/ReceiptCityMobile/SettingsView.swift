import StoreKit
import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var store: ReceiptCityStore
    @EnvironmentObject private var premium: PremiumStore
    @Environment(\.dismiss) private var dismiss
    @State private var isShowingPaywall = false
    @State private var isManagingSubscription = false
    @State private var isConfirmingClear = false
    @State private var exportFile: ExportFile?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if premium.isActive {
                        Label("Premium", systemImage: "checkmark.seal.fill")
                        Button("サブスクリプションを管理") { isManagingSubscription = true }
                    } else {
                        Button { isShowingPaywall = true } label: {
                            Label("Premium", systemImage: "sparkles")
                                .font(.headline)
                        }
                    }
                }

                Section {
                    HStack {
                        Label("iCloud同期", systemImage: "icloud")
                        Spacer()
                        Text(store.isSyncingWithICloud ? "オン" : "オフ")
                            .foregroundStyle(.secondary)
                    }
                    Button { exportCSV() } label: {
                        Label("CSV書き出し", systemImage: "square.and.arrow.up")
                    }
                    .disabled(store.receipts.isEmpty)
                    Button("すべてのデータを削除", role: .destructive) { isConfirmingClear = true }
                        .disabled(store.receipts.isEmpty)
                }

                Section {
                    Button("購入を復元") { restore() }
                    Link("利用規約", destination: AppLinks.terms)
                    NavigationLink("プライバシーポリシー") { PrivacyPolicyView() }
                } footer: {
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $isShowingPaywall) { PaywallView() }
        .sheet(item: $exportFile) { file in
            ActivityView(items: [file.url])
                .presentationDetents([.medium, .large])
        }
        .manageSubscriptionsSheet(isPresented: $isManagingSubscription)
        .confirmationDialog("すべてのレシートを削除しますか？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("削除", role: .destructive) { store.clear() }
        } message: {
            Text(store.isSyncingWithICloud ? "iCloudで同期しているすべての端末から削除されます。" : "")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func exportCSV() {
        do {
            exportFile = ExportFile(url: try store.exportCSV())
        } catch {
            message = "書き出せませんでした"
        }
    }

    private func restore() {
        Task {
            try? await AppStore.sync()
            await premium.refresh()
            message = premium.isActive ? "復元しました" : "購入履歴がありません"
        }
    }
}

private struct ExportFile: Identifiable {
    let id = UUID()
    var url: URL
}

struct OnboardingView: View {
    var onStart: () -> Void

    var body: some View {
        VStack(spacing: 36) {
            Spacer()
            Image(systemName: "building.2.crop.circle.fill")
                .font(.system(size: 88))
                .foregroundStyle(.tint)
            Text("Receipt City")
                .font(.largeTitle.bold())
            VStack(alignment: .leading, spacing: 22) {
                Label("レシートを撮る", systemImage: "camera.fill")
                Label("支出が街になる", systemImage: "building.2.fill")
                Label("月ごとに振り返る", systemImage: "chart.pie.fill")
            }
            .font(.title3.weight(.semibold))
            Spacer()
            Button(action: onStart) {
                Text("はじめる")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
        .padding(28)
    }
}

struct PrivacyPolicyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                policy("収集する情報", "開発者が個人情報を収集することはありません。レシートの画像と内容は、お使いの端末と、ご本人のiCloud（非公開領域）にのみ保存されます。")
                policy("読み取り処理", "文字認識とAI読み取りは、すべて端末内で処理されます。外部のAIサービスには送信しません。")
                policy("天気", "「現在地の天気」をオンにした場合に限り、おおよその位置情報をAppleの天気サービスに送信します。位置情報は保存しません。")
                policy("購入", "サブスクリプションの決済はAppleが処理します。開発者が支払い情報を受け取ることはありません。")
                policy("データの削除", "設定の「すべてのデータを削除」で、端末とiCloudのデータがすべて消去されます。")
                policy("お問い合わせ", "App Storeのサポートページからご連絡ください。")
                Text("改定日：2026年11月29日")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .navigationTitle("プライバシーポリシー")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func policy(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(body).font(.callout)
        }
    }
}

/// Wraps the system share sheet.
struct ActivityView: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
