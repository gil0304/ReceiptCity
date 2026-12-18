import SwiftUI
import WeatherKit

/// Customizes the city around the districts and turns on the live sky.
/// Every change previews immediately; only Premium users keep it.
struct CityCustomizeView: View {
    @EnvironmentObject private var lookStore: CityLookStore
    @EnvironmentObject private var premium: PremiumStore
    @EnvironmentObject private var liveSky: LiveSkyStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var draft: CityLook
    @State private var isShowingPaywall = false

    init(initial: CityLook) {
        _draft = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            List {
                if !premium.isActive {
                    Section {
                        Button { isShowingPaywall = true } label: {
                            Label("Premiumで保存", systemImage: "lock.fill")
                                .font(.headline)
                        }
                    } footer: {
                        Text("お試し中です。閉じると元に戻ります。")
                    }
                }

                Section("時間と天気") {
                    Toggle("リアルタイム", isOn: $draft.liveTime)
                    Toggle("現在地の天気", isOn: $draft.liveWeather)
                        .disabled(!draft.liveTime)
                    if draft.liveWeather {
                        weatherAttribution
                    }
                }

                Section("見た目") {
                    OptionPicker(title: "街路樹", selection: $draft.trees)
                    OptionPicker(title: "舗装", selection: $draft.paving)
                    OptionPicker(title: "街並み", selection: $draft.skyline)
                    OptionPicker(title: "電車", selection: $draft.train)
                }
            }
            .navigationTitle("街")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .sheet(isPresented: $isShowingPaywall) { PaywallView() }
        .onAppear { lookStore.preview = draft }
        .onChange(of: draft) { _, look in
            lookStore.preview = look
            if look.liveWeather {
                Task { await liveSky.refreshWeather() }
            }
        }
        .onChange(of: premium.isActive) { _, isActive in
            if isActive { lookStore.save(draft) }
        }
        .onDisappear {
            if premium.isActive {
                lookStore.save(draft)
            } else {
                lookStore.preview = nil
            }
        }
    }

    @ViewBuilder
    private var weatherAttribution: some View {
        if liveSky.locationDenied {
            Text("位置情報がオフのため、天気は反映されません。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if let attribution = liveSky.attribution {
            HStack {
                AsyncImage(url: colorScheme == .dark ? attribution.combinedMarkDarkURL : attribution.combinedMarkLightURL) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Color.clear
                }
                .frame(height: 12)
                Spacer()
                Link("データソース", destination: attribution.legalPageURL)
                    .font(.footnote)
            }
        }
    }
}

/// A labeled segmented picker over an option enum.
private struct OptionPicker<Option: CaseIterable & Identifiable & Hashable>: View where Option.AllCases: RandomAccessCollection, Option: TitledOption {
    var title: String
    @Binding var selection: Option

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Picker(title, selection: $selection) {
                ForEach(Option.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.vertical, 4)
    }
}

protocol TitledOption {
    var title: String { get }
}

extension CityLook.Trees: TitledOption {}
extension CityLook.Paving: TitledOption {}
extension CityLook.Skyline: TitledOption {}
extension CityLook.Train: TitledOption {}
