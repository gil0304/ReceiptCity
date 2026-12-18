import SceneKit
import UIKit
import simd

enum Season: String, Codable, CaseIterable {
    case spring
    case summer
    case autumn
    case winter

    /// Season for a date; flipped for the southern hemisphere.
    static func of(_ date: Date, southernHemisphere: Bool = false) -> Season {
        let month = Calendar.current.component(.month, from: date)
        let north: Season = switch month {
        case 3...5: .spring
        case 6...8: .summer
        case 9...11: .autumn
        default: .winter
        }
        guard southernHemisphere else { return north }
        return switch north {
        case .spring: .autumn
        case .summer: .winter
        case .autumn: .spring
        case .winter: .summer
        }
    }
}

enum CityWeather: String, Codable {
    case clear
    case cloudy
    case rain
    case snow
    case fog

    var isOvercast: Bool { self != .clear }
}

/// Time of day, season and weather the city is drawn in.
struct CityEnvironment: Equatable {
    /// Local clock time in hours, 0..<24.
    var hour: Double
    var dayOfYear: Int
    var season: Season
    var weather: CityWeather

    /// The look everyone gets: a clear spring-like afternoon with summer greens.
    static let standard = CityEnvironment(hour: 15, dayOfYear: 120, season: .summer, weather: .clear)

    static func live(at date: Date, weather: CityWeather?, southernHemisphere: Bool = false) -> CityEnvironment {
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60
        return CityEnvironment(
            hour: hour,
            dayOfYear: calendar.ordinality(of: .day, in: .year, for: date) ?? 120,
            season: Season.of(date, southernHemisphere: southernHemisphere),
            weather: weather ?? .clear
        )
    }

    /// A clear afternoon in the middle of the given month, used by the movie.
    static func month(_ date: Date) -> CityEnvironment {
        let calendar = Calendar.current
        let mid = calendar.date(bySetting: .day, value: 15, of: date) ?? date
        return CityEnvironment(
            hour: 15,
            dayOfYear: calendar.ordinality(of: .day, in: .year, for: mid) ?? 120,
            season: Season.of(date),
            weather: .clear
        )
    }

    /// Sun elevation and azimuth in degrees, roughly for mid-latitude Japan.
    var sun: (elevation: Double, azimuth: Double) {
        let yearPhase = 2 * Double.pi * Double(dayOfYear - 80) / 365
        let dayLength = 12 + 2.3 * sin(yearPhase)
        let noon = 11.75
        let sunrise = noon - dayLength / 2
        let maxElevation = 54.3 + 23.4 * sin(yearPhase)
        let progress = (hour - sunrise) / dayLength
        if progress >= 0, progress <= 1 {
            return (maxElevation * sin(Double.pi * progress), 90 + 180 * progress)
        }
        // Below the horizon: dip to about -20 degrees around midnight.
        let nightLength = 24 - dayLength
        var sinceSunset = hour - (sunrise + dayLength)
        if sinceSunset < 0 { sinceSunset += 24 }
        let nightProgress = min(1, max(0, sinceSunset / nightLength))
        return (-20 * sin(Double.pi * nightProgress), 270 + 180 * nightProgress)
    }
}

private func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
    let t = min(1, max(0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)
}

/// Applies an environment and look to a city scene by changing lights, sky and shared materials in place.
@MainActor
enum CityAtmosphere {
    static let sunName = "sun"
    static let weatherName = "weather"

    static func apply(_ environment: CityEnvironment, look: CityLook, to scene: SCNScene, camera: SCNCamera?, view: SCNView? = nil) {
        let (elevation, azimuth) = environment.sun
        let daylight = smoothstep(-4, 10, elevation)
        let golden = smoothstep(-4, 2, elevation) * (1 - smoothstep(6, 16, elevation))
        let night = 1 - smoothstep(-8, 2, elevation)
        let windows = 1 - smoothstep(-6, 6, elevation)
        let overcast = environment.weather.isOvercast

        // Sky
        var zenith = RGB(0.015, 0.025, 0.07).mix(RGB(0.36, 0.56, 0.82), Float(daylight))
        var horizon = RGB(0.07, 0.09, 0.17).mix(RGB(0.79, 0.86, 0.91), Float(daylight))
        zenith = zenith.mix(RGB(0.38, 0.46, 0.7), Float(golden * 0.5))
        horizon = horizon.mix(RGB(0.96, 0.74, 0.56), Float(golden * 0.55))
        if overcast {
            let gray = RGB(0.6, 0.63, 0.66).scaled(Float(0.12 + 0.88 * daylight))
            zenith = zenith.mix(gray.scaled(0.9), 0.75)
            horizon = horizon.mix(gray, 0.7)
        }
        let sky = skyImage(zenith: zenith, horizon: horizon, stars: overcast ? 0 : night)
        scene.background.contents = sky
        scene.lightingEnvironment.contents = sky
        scene.lightingEnvironment.intensity = CGFloat(0.2 + 0.75 * daylight + (overcast ? 0.15 * daylight : 0))
        view?.backgroundColor = horizon.ui

        // Fog: a little cooler than the horizon so sunsets do not wash the whole city orange.
        scene.fogColor = horizon.mix(zenith, 0.3).ui
        switch environment.weather {
        case .fog:
            scene.fogStartDistance = 15
            scene.fogEndDistance = 110
        case .rain:
            scene.fogStartDistance = 50
            scene.fogEndDistance = 180
        case .snow:
            scene.fogStartDistance = 40
            scene.fogEndDistance = 160
        case .clear, .cloudy:
            scene.fogStartDistance = 85
            scene.fogEndDistance = 250
        }

        // Sun by day, moon by night.
        if let light = scene.rootNode.childNode(withName: sunName, recursively: false) {
            let direction: SIMD3<Float>
            if elevation > -2 {
                let el = Float(max(elevation, 4) * .pi / 180)
                let az = Float(azimuth * .pi / 180)
                direction = SIMD3(sin(az) * cos(el), sin(el), -cos(az) * cos(el))
                let warmth = smoothstep(2, 25, elevation)
                light.light?.color = RGB(1, 0.7, 0.46).mix(RGB(1, 0.95, 0.87), Float(warmth)).ui
                light.light?.intensity = CGFloat(2500 * smoothstep(-2, 12, elevation) * (overcast ? 0.32 : 1))
            } else {
                direction = simd_normalize(SIMD3<Float>(0.3, 0.8, 0.5))
                light.light?.color = RGB(0.62, 0.7, 0.95).ui
                light.light?.intensity = CGFloat(240 * night * (overcast ? 0.4 : 1))
            }
            light.light?.shadowColor = UIColor(white: 0, alpha: overcast ? 0.4 : (elevation > -2 ? 0.72 : 0.5))
            light.simdPosition = simd_normalize(direction) * 100
            light.simdLook(at: .zero)
        }

        // Camera response: lift exposure at night and let lit windows bloom.
        if let camera {
            camera.exposureOffset = CGFloat(-0.15 + 0.45 * night)
            camera.bloomIntensity = CGFloat(0.9 * windows)
            camera.bloomThreshold = 0.75
            camera.bloomBlurRadius = 6
        }

        CityMaterials.applyLighting(windows: Float(windows), wet: environment.weather == .rain)
        CityMaterials.applySeason(environment.season, look: look, snowCover: environment.weather == .snow)
        CityMaterials.applyLook(look)
        updatePrecipitation(environment.weather, in: scene)
    }

    // MARK: Sky

    private static func skyImage(zenith: RGB, horizon: RGB, stars: Double) -> CGImage? {
        ProceduralTexture.drawn(width: 512, height: 256) { ctx in
            // Below the horizon matches the fog, so the far edge of the ground never shows.
            let fog = horizon.mix(zenith, 0.3)
            let colors = [zenith.cg, zenith.mix(horizon, 0.45).cg, horizon.cg, fog.cg, fog.cg]
            let locations: [CGFloat] = [0, 0.32, 0.5, 0.53, 1]
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locations) else { return }
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 256), options: [])
            guard stars > 0.05 else { return }
            var rng = SeededRandom(seed: 42)
            for _ in 0..<140 {
                let alpha = CGFloat(stars) * CGFloat(rng.range(0.3, 0.9))
                ctx.setFillColor(UIColor(white: 1, alpha: alpha).cgColor)
                let size = CGFloat(rng.range(0.6, 1.6))
                ctx.fill(CGRect(x: CGFloat(rng.range(0, 512)), y: CGFloat(rng.range(0, 105)), width: size, height: size))
            }
        }
    }

    // MARK: Rain and snow

    private static func updatePrecipitation(_ weather: CityWeather, in scene: SCNScene) {
        let node: SCNNode
        if let existing = scene.rootNode.childNode(withName: weatherName, recursively: false) {
            node = existing
        } else {
            node = SCNNode()
            node.name = weatherName
            node.simdPosition = SIMD3(0, 36, 0)
            scene.rootNode.addChildNode(node)
        }
        let wanted: SCNParticleSystem? = switch weather {
        case .rain: rain
        case .snow: snow
        default: nil
        }
        if node.particleSystems?.first === wanted { return }
        node.removeAllParticleSystems()
        if let wanted { node.addParticleSystem(wanted) }
    }

    private static let rain: SCNParticleSystem = {
        let system = SCNParticleSystem()
        system.birthRate = 2200
        system.emitterShape = SCNBox(width: 140, height: 0.1, length: 140, chamferRadius: 0)
        system.particleLifeSpan = 1.6
        system.particleVelocity = 26
        system.emittingDirection = SCNVector3(0.05, -1, 0)
        system.spreadingAngle = 2
        system.particleSize = 0.045
        system.stretchFactor = 0.04
        system.particleColor = UIColor(white: 0.88, alpha: 0.55)
        system.particleImage = particleImage(soft: false)
        system.isLightingEnabled = false
        system.blendMode = .alpha
        system.isAffectedByGravity = false
        return system
    }()

    private static let snow: SCNParticleSystem = {
        let system = SCNParticleSystem()
        system.birthRate = 420
        system.emitterShape = SCNBox(width: 140, height: 0.1, length: 140, chamferRadius: 0)
        system.particleLifeSpan = 13
        system.particleVelocity = 2.8
        system.particleVelocityVariation = 0.8
        system.emittingDirection = SCNVector3(0.15, -1, 0.05)
        system.spreadingAngle = 18
        system.particleSize = 0.08
        system.particleSizeVariation = 0.04
        system.particleColor = UIColor(white: 1, alpha: 0.92)
        system.particleImage = particleImage(soft: true)
        system.isLightingEnabled = false
        system.blendMode = .alpha
        return system
    }()

    /// Needs an alpha channel, so it is drawn with UIKit rather than the opaque texture helper.
    private static func particleImage(soft: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16), format: format).image { context in
            let colors = [UIColor.white.cgColor, UIColor(white: 1, alpha: soft ? 0 : 0.5).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
            context.cgContext.drawRadialGradient(gradient, startCenter: CGPoint(x: 8, y: 8), startRadius: 0, endCenter: CGPoint(x: 8, y: 8), endRadius: 8, options: [])
        }
    }
}
