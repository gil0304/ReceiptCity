import CoreLocation
import Foundation
import SwiftUI
import WeatherKit

/// Premium customization of everything except the city hall and the spending districts' buildings.
struct CityLook: Codable, Equatable {
    enum Trees: String, Codable, CaseIterable, Identifiable {
        case broadleaf, sakura, ginkgo, conifer
        var id: Self { self }
        var title: String {
            switch self {
            case .broadleaf: "広葉樹"
            case .sakura: "桜"
            case .ginkgo: "イチョウ"
            case .conifer: "針葉樹"
            }
        }
    }

    enum Paving: String, Codable, CaseIterable, Identifiable {
        case tile, brick, cobble, granite
        var id: Self { self }
        var title: String {
            switch self {
            case .tile: "タイル"
            case .brick: "レンガ"
            case .cobble: "石畳"
            case .granite: "御影石"
            }
        }
    }

    enum Skyline: String, Codable, CaseIterable, Identifiable {
        case modern, brick, white, chic
        var id: Self { self }
        var title: String {
            switch self {
            case .modern: "モダン"
            case .brick: "レンガ"
            case .white: "白壁"
            case .chic: "シック"
            }
        }
    }

    enum Train: String, Codable, CaseIterable, Identifiable {
        case green, blue, red, yellow
        var id: Self { self }
        var title: String {
            switch self {
            case .green: "緑"
            case .blue: "青"
            case .red: "赤"
            case .yellow: "黄"
            }
        }
        var rgb: RGB {
            switch self {
            case .green: RGB(0.2, 0.55, 0.32)
            case .blue: RGB(0.16, 0.38, 0.72)
            case .red: RGB(0.76, 0.2, 0.18)
            case .yellow: RGB(0.93, 0.72, 0.12)
            }
        }
    }

    var trees: Trees = .broadleaf
    var paving: Paving = .tile
    var skyline: Skyline = .modern
    var train: Train = .green
    /// Follow the real clock and season.
    var liveTime = true
    /// Follow the weather at the user's location.
    var liveWeather = false

    static let standard = CityLook()
}

/// Holds the saved look and an unsaved preview, so free users can try options before buying.
@MainActor
final class CityLookStore: ObservableObject {
    @Published private(set) var saved: CityLook
    @Published var preview: CityLook?

    private let key = "cityLook"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let look = try? JSONDecoder().decode(CityLook.self, from: data) {
            saved = look
        } else {
            saved = .standard
        }
    }

    /// The look to draw: Premium users get their customization; others the standard look unless previewing.
    func effective(isPremium: Bool) -> CityLook {
        preview ?? (isPremium ? saved : .standard)
    }

    func save(_ look: CityLook) {
        saved = look
        preview = nil
        if let data = try? JSONEncoder().encode(look) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// Supplies the current time (ticking each minute) and, when enabled, the weather at the user's location.
@MainActor
final class LiveSkyStore: ObservableObject {
    @Published private(set) var now = Date()
    @Published private(set) var weather: CityWeather?
    @Published private(set) var southernHemisphere = false
    @Published private(set) var attribution: WeatherAttribution?
    @Published private(set) var locationDenied = false

    private var clock: Timer?
    private var lastFetch: Date?
    private let locator = OneShotLocation()

    init() {
        clock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.now = Date() }
        }
    }

    func environment(for look: CityLook) -> CityEnvironment {
        guard look.liveTime else { return .standard }
        return .live(at: now, weather: look.liveWeather ? weather : nil, southernHemisphere: southernHemisphere)
    }

    /// Fetches the weather at most every 30 minutes.
    func refreshWeather(force: Bool = false) async {
        now = Date()
        if !force, let lastFetch, now.timeIntervalSince(lastFetch) < 30 * 60 { return }
        guard let location = await locator.request() else {
            locationDenied = locator.isDenied
            return
        }
        locationDenied = false
        southernHemisphere = location.coordinate.latitude < 0
        do {
            let current = try await WeatherService.shared.weather(for: location, including: .current)
            weather = Self.map(current.condition)
            lastFetch = now
            if attribution == nil {
                attribution = try? await WeatherService.shared.attribution
            }
        } catch {
            // Keep the last known weather; the sky still follows the clock.
        }
    }

    private static func map(_ condition: WeatherCondition) -> CityWeather {
        let name = condition.rawValue.lowercased()
        if ["snow", "flurr", "sleet", "blizzard", "wintry", "frigid"].contains(where: name.contains) { return .snow }
        if ["rain", "drizzle", "thunder", "storm", "shower", "hurricane", "hail"].contains(where: name.contains) { return .rain }
        if ["fog", "haze", "smok", "dust"].contains(where: name.contains) { return .fog }
        if name.contains("cloudy"), !name.contains("partly") { return .cloudy }
        return .clear
    }
}

/// Asks for one coarse location fix, requesting permission the first time.
@MainActor
final class OneShotLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?

    var isDenied: Bool {
        [.denied, .restricted].contains(manager.authorizationStatus)
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
    }

    func request() async -> CLLocation? {
        if continuation != nil { return nil }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            advance(manager.authorizationStatus)
        }
    }

    private func advance(_ status: CLAuthorizationStatus) {
        guard continuation != nil else { return }
        switch status {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: finish(nil)
        }
    }

    private func finish(_ location: CLLocation?) {
        continuation?.resume(returning: location)
        continuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in self.advance(status) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        Task { @MainActor in
            self.finish(CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
