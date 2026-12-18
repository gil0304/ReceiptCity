import SwiftUI
import SceneKit
import simd

/// Lets SwiftUI grab a still image of the 3D city for sharing.
@MainActor final class CitySnapshotter {
    fileprivate weak var view: SCNView?

    func snapshot() -> UIImage? {
        view?.snapshot()
    }
}

struct CitySceneView: UIViewRepresentable {
    var city: CityModel
    var selectedCategory: ExpenseCategory?
    /// Changing this value moves the camera back to its default position.
    var cameraResetToken: Int
    var environment: CityEnvironment = .standard
    var look: CityLook = .standard
    /// Changing this value re-applies the atmosphere (shared materials may have been changed elsewhere).
    var refreshToken: Int = 0
    var snapshotter: CitySnapshotter?
    var onSelect: (ExpenseCategory) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = CityPalette.horizon.ui
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = true
        view.defaultCameraController.maximumVerticalAngle = 65
        view.defaultCameraController.minimumVerticalAngle = 25
        view.defaultCameraController.inertiaEnabled = true
        view.isAccessibilityElement = true
        view.accessibilityLabel = "街"
        view.accessibilityHint = "ドラッグで回転、ピンチで拡大"

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        context.coordinator.attach(to: view)
        snapshotter?.view = view
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.onSelect = onSelect
        snapshotter?.view = view
        context.coordinator.apply(
            city: city,
            selectedCategory: selectedCategory,
            resetToken: cameraResetToken,
            environment: environment,
            look: look,
            refreshToken: refreshToken
        )
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    /// Keeps one long-lived scene. The static world is built once; only the district layer is rebuilt
    /// when the city data changes, and selection / camera resets are applied without touching geometry.
    @MainActor final class Coordinator: NSObject {
        weak var sceneView: SCNView?
        var onSelect: (ExpenseCategory) -> Void

        private let scene = SCNScene()
        private let cameraNode = SCNNode()
        private var cityLayer: SCNNode?
        private var districts: [ExpenseCategory: DistrictInfo] = [:]
        private var highlight: SCNNode?
        private var appliedCity: CityModel?
        private var appliedSelection: ExpenseCategory?
        private var appliedResetToken: Int?
        private var appliedEnvironment: CityEnvironment?
        private var appliedLook: CityLook?
        private var appliedRefresh: Int?

        private static let defaultOffset = SIMD3<Float>(44, 35, 48)

        init(onSelect: @escaping (ExpenseCategory) -> Void) {
            self.onSelect = onSelect
        }

        func attach(to view: SCNView) {
            sceneView = view
            CityWorld.configure(scene)

            let camera = SCNCamera()
            camera.fieldOfView = 43
            camera.zNear = 0.5
            camera.zFar = 420
            camera.wantsHDR = true
            camera.wantsExposureAdaptation = false
            camera.exposureOffset = -0.15
            camera.saturation = 1.06
            camera.contrast = 0.06
            camera.vignettingIntensity = 0.35
            camera.vignettingPower = 0.7
            cameraNode.camera = camera
            cameraNode.name = "camera"
            scene.rootNode.addChildNode(cameraNode)

            updateFrameRate()
            NotificationCenter.default.addObserver(
                self, selector: #selector(powerStateChanged),
                name: .NSProcessInfoPowerStateDidChange, object: nil
            )
        }

        /// Halves the frame rate in Low Power Mode to save battery.
        private func updateFrameRate() {
            sceneView?.preferredFramesPerSecond = ProcessInfo.processInfo.isLowPowerModeEnabled ? 30 : 60
        }

        @objc nonisolated private func powerStateChanged() {
            Task { @MainActor in self.updateFrameRate() }
        }

        func apply(city: CityModel, selectedCategory: ExpenseCategory?, resetToken: Int, environment: CityEnvironment, look: CityLook, refreshToken: Int) {
            // Conifers are different geometry, so switching to or from them rebuilds the world.
            let wantsConifers = look.trees == .conifer
            let worldRebuilt = wantsConifers != (CityMaterials.treeStyle == .conifer)
            CityMaterials.treeStyle = look.trees
            if worldRebuilt {
                CityWorld.rebuildWorld(in: scene)
            }

            let cityChanged = city != appliedCity || worldRebuilt
            if cityChanged {
                cityLayer?.removeFromParentNode()
                let layer = CityDistricts.build(city: city)
                scene.rootNode.addChildNode(layer.node)
                cityLayer = layer.node
                districts = layer.districts
                appliedCity = city
            }

            if cityChanged || selectedCategory != appliedSelection {
                highlight?.removeFromParentNode()
                highlight = nil
                if let selectedCategory, let info = districts[selectedCategory] {
                    let marker = CityDistricts.highlight(for: selectedCategory, topY: info.topY)
                    info.node.addChildNode(marker)
                    highlight = marker
                }
                appliedSelection = selectedCategory
            }

            if cityChanged || environment != appliedEnvironment || look != appliedLook || refreshToken != appliedRefresh {
                CityAtmosphere.apply(environment, look: look, to: scene, camera: cameraNode.camera, view: sceneView)
                appliedEnvironment = environment
                appliedLook = look
                appliedRefresh = refreshToken
            }

            if resetToken != appliedResetToken {
                resetCamera(animated: appliedResetToken != nil)
                appliedResetToken = resetToken
            }

            showSceneIfNeeded()
        }

        /// Shows the scene only once the camera, light and city are in place,
        /// so the first frame is never drawn from the origin.
        private func showSceneIfNeeded() {
            guard let view = sceneView, view.scene !== scene else { return }
            SCNTransaction.flush()
            view.scene = scene
            view.pointOfView = cameraNode
            view.defaultCameraController.target = SCNVector3Zero
        }

        private func resetCamera(animated: Bool) {
            guard let view = sceneView else { return }
            view.defaultCameraController.stopInertia()
            let position = Self.defaultOffset
            if view.pointOfView !== cameraNode {
                // The built-in camera controller may have swapped in its own node; take its pose first.
                if let current = view.pointOfView {
                    cameraNode.simdTransform = current.simdWorldTransform
                }
                view.pointOfView = cameraNode
            }
            let apply = {
                self.cameraNode.simdPosition = position
                // Name the up axis; the default keeps whatever roll the camera was left with.
                self.cameraNode.simdLook(at: .zero, up: SIMD3(0, 1, 0), localFront: SCNNode.simdLocalFront)
            }
            if animated {
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.45
                SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                apply()
                SCNTransaction.commit()
            } else {
                apply()
            }
            view.defaultCameraController.target = SCNVector3Zero
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = sceneView else { return }
            let location = gesture.location(in: view)
            let options: [SCNHitTestOption: Any] = [.categoryBitMask: CityLayout.staticMask]
            for result in view.hitTest(location, options: options) {
                if let category = category(from: result.node) {
                    onSelect(category)
                    return
                }
            }
        }

        private func category(from node: SCNNode?) -> ExpenseCategory? {
            var cursor = node
            while let current = cursor {
                if let name = current.name, let category = ExpenseCategory(rawValue: name) {
                    return category
                }
                cursor = current.parent
            }
            return nil
        }
    }
}

struct DistrictInfo {
    var node: SCNNode
    var topY: Float
}

// MARK: - Layout

struct Road {
    let horizontal: Bool
    let line: Float
    let from: Float
    let to: Float
    let width: Float

    func point(_ t: Float, offset: Float = 0) -> SIMD2<Float> {
        horizontal ? SIMD2(t, line + offset) : SIMD2(line + offset, t)
    }

    func crosses(_ other: Road) -> Bool {
        horizontal != other.horizontal
            && other.line >= from - 0.01 && other.line <= to + 0.01
            && line >= other.from - 0.01 && line <= other.to + 0.01
    }
}

struct Rect2 {
    var minX: Float
    var maxX: Float
    var minZ: Float
    var maxZ: Float

    init(minX: Float, maxX: Float, minZ: Float, maxZ: Float) {
        self.minX = minX
        self.maxX = maxX
        self.minZ = minZ
        self.maxZ = maxZ
    }

    init(center: SIMD2<Float>, half: Float) {
        self.init(minX: center.x - half, maxX: center.x + half, minZ: center.y - half, maxZ: center.y + half)
    }

    func expanded(_ amount: Float) -> Rect2 {
        Rect2(minX: minX - amount, maxX: maxX + amount, minZ: minZ - amount, maxZ: maxZ + amount)
    }

    func intersects(_ other: Rect2) -> Bool {
        minX < other.maxX && maxX > other.minX && minZ < other.maxZ && maxZ > other.minZ
    }

    func contains(_ p: SIMD2<Float>) -> Bool {
        p.x >= minX && p.x <= maxX && p.y >= minZ && p.y <= maxZ
    }
}

enum CityLayout {
    static let staticMask = 1
    static let dynamicMask = 2

    static let plazaTop: Float = 0.18
    static let roadTop: Float = 0.14
    static let sidewalkTop: Float = 0.12
    static let sidewalkWidth: Float = 1.0
    static let plazaSize: Float = 8
    static let bay: Float = 0.5
    static let floorHeight: Float = 0.7
    static let extent: Float = 118
    static let river: ClosedRange<Float> = -49.5 ... -42.5
    static let railX: Float = 44

    static let roads: [Road] = {
        var list: [Road] = [
            // Main avenues stop at the ring around the city hall.
            Road(horizontal: true, line: 0, from: 8.2, to: extent, width: 4.8),
            Road(horizontal: true, line: 0, from: -extent, to: -8.2, width: 4.8),
            Road(horizontal: false, line: 0, from: 8.2, to: extent, width: 4.8),
            Road(horizontal: false, line: 0, from: -extent, to: -8.2, width: 4.8),
            // Ring around the city hall plaza.
            Road(horizontal: true, line: -8.2, from: -10, to: 10, width: 3.6),
            Road(horizontal: true, line: 8.2, from: -10, to: 10, width: 3.6),
            Road(horizontal: false, line: -8.2, from: -10, to: 10, width: 3.6),
            Road(horizontal: false, line: 8.2, from: -10, to: 10, width: 3.6)
        ]
        for line: Float in [-22, 22] {
            list.append(Road(horizontal: true, line: line, from: -extent, to: extent, width: 3.4))
            list.append(Road(horizontal: false, line: line, from: -extent, to: extent, width: 3.4))
        }
        for line: Float in [-96, -62, 62, 96] {
            list.append(Road(horizontal: true, line: line, from: -extent, to: extent, width: 3.0))
            list.append(Road(horizontal: false, line: line, from: -extent, to: extent, width: 3.0))
        }
        return list
    }()

    static let slots: [ExpenseCategory: SIMD2<Float>] = [
        .food: SIMD2(7.4, 15.2),
        .cafe: SIMD2(15.2, 7.4),
        .daily: SIMD2(-7.4, 15.2),
        .transport: SIMD2(15.2, -7.4),
        .fashion: SIMD2(-15.2, 7.4),
        .beauty: SIMD2(7.4, -15.2),
        .entertainment: SIMD2(-15.2, -7.4),
        .education: SIMD2(-7.4, -15.2),
        .gift: SIMD2(11, 31),
        .housing: SIMD2(-11, 31),
        .travel: SIMD2(31, 11),
        .subscription: SIMD2(31, -11),
        .medical: SIMD2(-31, 11),
        .other: SIMD2(-31, -11)
    ]

    static let neutralSlots: [SIMD2<Float>] = [SIMD2(31, 31), SIMD2(31, -31), SIMD2(-31, -31), SIMD2(11, -31), SIMD2(-11, -31)]
    static let parkSlot = SIMD2<Float>(-31, 31)
    static let pocketParks: [SIMD2<Float>] = [SIMD2(15.4, 15.4), SIMD2(-15.4, 15.4), SIMD2(15.4, -15.4), SIMD2(-15.4, -15.4)]

    /// Roads with the river crossing cut out (bridges are built separately).
    static func spans(of road: Road) -> [(Float, Float)] {
        guard road.horizontal else { return [(road.from, road.to)] }
        return subtract((road.from, road.to), cuts: [(river.lowerBound - 0.9, river.upperBound + 0.9)])
    }

    static func subtract(_ range: (Float, Float), cuts: [(Float, Float)]) -> [(Float, Float)] {
        var result: [(Float, Float)] = [range]
        for cut in cuts {
            var next: [(Float, Float)] = []
            for part in result {
                if cut.1 <= part.0 || cut.0 >= part.1 {
                    next.append(part)
                    continue
                }
                if cut.0 > part.0 { next.append((part.0, cut.0)) }
                if cut.1 < part.1 { next.append((cut.1, part.1)) }
            }
            result = next
        }
        return result
    }

    static func footprint(of road: Road, margin: Float) -> Rect2 {
        let half = road.width / 2 + margin
        if road.horizontal {
            return Rect2(minX: road.from - margin, maxX: road.to + margin, minZ: road.line - half, maxZ: road.line + half)
        }
        return Rect2(minX: road.line - half, maxX: road.line + half, minZ: road.from - margin, maxZ: road.to + margin)
    }

    static let blockedRects: [Rect2] = {
        var rects = roads.map { footprint(of: $0, margin: sidewalkWidth + 0.25) }
        rects.append(Rect2(minX: river.lowerBound - 1.4, maxX: river.upperBound + 1.4, minZ: -200, maxZ: 200))
        rects.append(Rect2(minX: railX - 2.2, maxX: railX + 2.2, minZ: -200, maxZ: 200))
        rects.append(Rect2(center: .zero, half: 11))
        for slot in slots.values { rects.append(Rect2(center: slot, half: plazaSize / 2 + 0.3)) }
        for slot in neutralSlots { rects.append(Rect2(center: slot, half: plazaSize / 2 + 0.3)) }
        rects.append(Rect2(center: parkSlot, half: 4.8))
        for park in pocketParks { rects.append(Rect2(center: park, half: 4)) }
        return rects
    }()

    static func isFree(_ rect: Rect2) -> Bool {
        !blockedRects.contains { $0.intersects(rect) }
    }

    static func snap(_ value: Float) -> Float {
        (value / bay).rounded() * bay
    }

    /// Centerlines of one-way loops (vehicles keep to the left, as in Japan).
    static let vehicleLoops: [[SIMD2<Float>]] = [
        [SIMD2(-22, 0), SIMD2(-8.2, 0), SIMD2(-8.2, -8.2), SIMD2(8.2, -8.2), SIMD2(8.2, 0), SIMD2(22, 0), SIMD2(22, -22), SIMD2(-22, -22)],
        [SIMD2(22, 0), SIMD2(8.2, 0), SIMD2(8.2, 8.2), SIMD2(-8.2, 8.2), SIMD2(-8.2, 0), SIMD2(-22, 0), SIMD2(-22, 22), SIMD2(22, 22)],
        [SIMD2(0, -22), SIMD2(0, -8.2), SIMD2(8.2, -8.2), SIMD2(8.2, 8.2), SIMD2(0, 8.2), SIMD2(0, 22), SIMD2(22, 22), SIMD2(22, -22)],
        [SIMD2(0, 22), SIMD2(0, 8.2), SIMD2(-8.2, 8.2), SIMD2(-8.2, -8.2), SIMD2(0, -8.2), SIMD2(0, -22), SIMD2(-22, -22), SIMD2(-22, 22)],
        [SIMD2(22, 22), SIMD2(22, -22), SIMD2(-22, -22), SIMD2(-22, 22)]
    ]
}

/// Precomputed closed path; sampling is allocation-free so it is cheap to call every frame.
struct RoutePath: Sendable {
    let points: [SIMD3<Float>]
    let cumulative: [Float]
    let total: Float

    init(loop centerline: [SIMD2<Float>], laneOffset: Float, y: Float) {
        let count = centerline.count
        var offsetPoints: [SIMD3<Float>] = []
        for index in 0..<count {
            let previous = centerline[(index + count - 1) % count]
            let current = centerline[index]
            let next = centerline[(index + 1) % count]
            let leftIn = Self.left(of: current - previous)
            let leftOut = Self.left(of: next - current)
            let shift = simd_dot(leftIn, leftOut) > 0.99 ? leftIn : leftIn + leftOut
            let p = current + shift * laneOffset
            offsetPoints.append(SIMD3(p.x, y, p.y))
        }
        offsetPoints.append(offsetPoints[0])
        var sums: [Float] = [0]
        for index in 1..<offsetPoints.count {
            sums.append(sums[index - 1] + simd_distance(offsetPoints[index - 1], offsetPoints[index]))
        }
        points = offsetPoints
        cumulative = sums
        total = sums.last ?? 1
    }

    private static func left(of direction: SIMD2<Float>) -> SIMD2<Float> {
        let d = simd_normalize(direction)
        return SIMD2(d.y, -d.x)
    }

    func position(at distance: Float) -> SIMD3<Float> {
        var d = distance.truncatingRemainder(dividingBy: total)
        if d < 0 { d += total }
        var index = 0
        while index < cumulative.count - 2 && cumulative[index + 1] < d { index += 1 }
        let length = max(cumulative[index + 1] - cumulative[index], 0.0001)
        return simd_mix(points[index], points[index + 1], SIMD3(repeating: (d - cumulative[index]) / length))
    }
}

// MARK: - Look

enum CityPalette {
    static let horizon = RGB(0.79, 0.86, 0.91)
    static let zenith = RGB(0.36, 0.56, 0.82)
}

struct DistrictLook {
    var facade: FacadeStyle
    var height: Float
    var storefront: Bool
    var wallMix: Float
}

extension ExpenseCategory {
    var look: DistrictLook {
        switch self {
        case .food: DistrictLook(facade: .punched, height: 0.75, storefront: true, wallMix: 0.5)
        case .cafe: DistrictLook(facade: .punched, height: 0.6, storefront: true, wallMix: 0.45)
        case .transport: DistrictLook(facade: .glass, height: 0.95, storefront: false, wallMix: 0.4)
        case .daily: DistrictLook(facade: .apartment, height: 1.0, storefront: true, wallMix: 0.35)
        case .fashion: DistrictLook(facade: .glass, height: 1.1, storefront: true, wallMix: 0.4)
        case .entertainment: DistrictLook(facade: .solid, height: 0.85, storefront: false, wallMix: 0.55)
        case .education: DistrictLook(facade: .ribbon, height: 0.8, storefront: false, wallMix: 0.4)
        case .beauty: DistrictLook(facade: .glass, height: 0.9, storefront: true, wallMix: 0.4)
        case .medical: DistrictLook(facade: .ribbon, height: 1.0, storefront: false, wallMix: 0.15)
        case .travel: DistrictLook(facade: .punched, height: 1.4, storefront: false, wallMix: 0.4)
        case .subscription: DistrictLook(facade: .solid, height: 1.0, storefront: false, wallMix: 0.45)
        case .gift: DistrictLook(facade: .punched, height: 0.6, storefront: true, wallMix: 0.5)
        case .housing: DistrictLook(facade: .apartment, height: 1.2, storefront: false, wallMix: 0.35)
        case .other: DistrictLook(facade: .solid, height: 0.6, storefront: false, wallMix: 0.3)
        }
    }

    var stableIndex: Int {
        ExpenseCategory.allCases.firstIndex(of: self) ?? 0
    }

    var rgb: RGB { RGB(uiColor) }
}

// MARK: - Materials

@MainActor
enum CityMaterials {
    private static var cache: [String: SCNMaterial] = [:]
    private static var images: [String: CGImage] = [:]

    fileprivate static var cacheSnapshot: [String: SCNMaterial] { cache }

    static let facadeTile = SIMD2<Float>(Float(FacadePainter.columns) * CityLayout.bay, Float(FacadePainter.floors) * CityLayout.floorHeight)
    static let storefrontTile = SIMD2<Float>(Float(FacadePainter.columns) * CityLayout.bay, CityLayout.floorHeight)

    static func cached(_ key: String, _ make: () -> SCNMaterial) -> SCNMaterial {
        if let material = cache[key] { return material }
        let material = make()
        material.name = key
        cache[key] = material
        return material
    }

    fileprivate static func image(_ key: String, _ make: () -> CGImage?) -> CGImage? {
        if let image = images[key] { return image }
        let image = make()
        if let image { images[key] = image }
        return image
    }

    static func base(_ diffuse: Any?, roughness: Float, metalness: Float = 0) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = diffuse
        material.roughness.contents = NSNumber(value: roughness)
        material.metalness.contents = NSNumber(value: metalness)
        return material
    }

    static func solid(_ key: String, _ color: RGB, roughness: Float, metalness: Float = 0, emission: RGB? = nil) -> SCNMaterial {
        cached("solid.\(key)") {
            let material = base(color.ui, roughness: roughness, metalness: metalness)
            if let emission { material.emission.contents = emission.ui }
            return material
        }
    }

    static func tile(_ property: SCNMaterialProperty, _ image: CGImage?, size: SIMD2<Float>) {
        property.contents = image
        property.wrapS = .repeat
        property.wrapT = .repeat
        property.mipFilter = .linear
        property.minificationFilter = .linear
        property.magnificationFilter = .linear
        property.maxAnisotropy = 8
        property.contentsTransform = SCNMatrix4MakeScale(1 / size.x, 1 / size.y, 1)
    }

    static func textured(_ key: String, tileSize: Float, roughness: Float, metalness: Float = 0, size: Int = 128, pixel: (Float, Float, Int, Int) -> RGB) -> SCNMaterial {
        cached(key) {
            let material = base(nil, roughness: roughness, metalness: metalness)
            tile(material.diffuse, ProceduralTexture.bitmap(size: size, pixel: pixel), size: SIMD2(repeating: tileSize))
            return material
        }
    }

    // Ground

    enum GroundTone: String {
        case spring, summer, autumn, winter, snow

        init(season: Season, snow: Bool) {
            if snow { self = .snow; return }
            switch season {
            case .spring: self = .spring
            case .summer: self = .summer
            case .autumn: self = .autumn
            case .winter: self = .winter
            }
        }
    }

    static var grass: SCNMaterial {
        cached("grass") {
            let material = base(nil, roughness: 0.95)
            tile(material.diffuse, grassImage(.summer), size: SIMD2(repeating: 18))
            return material
        }
    }

    static func grassImage(_ tone: GroundTone) -> CGImage? {
        let (low, high, patchColor): (RGB, RGB, RGB) = switch tone {
        case .summer: (RGB(0.21, 0.31, 0.13), RGB(0.36, 0.44, 0.2), RGB(0.44, 0.43, 0.27))
        case .spring: (RGB(0.25, 0.37, 0.14), RGB(0.42, 0.52, 0.22), RGB(0.5, 0.5, 0.3))
        case .autumn: (RGB(0.31, 0.32, 0.15), RGB(0.46, 0.43, 0.22), RGB(0.55, 0.44, 0.25))
        case .winter: (RGB(0.36, 0.34, 0.24), RGB(0.47, 0.44, 0.31), RGB(0.52, 0.48, 0.36))
        case .snow: (RGB(0.84, 0.87, 0.9), RGB(0.95, 0.96, 0.98), RGB(0.78, 0.8, 0.84))
        }
        return image("grass.\(tone.rawValue)") {
            ProceduralTexture.bitmap(size: 256) { u, v, x, y in
                let n = ProceduralTexture.fbm(u, v, basePeriod: 4, octaves: 4, seed: 11)
                let patch = ProceduralTexture.fbm(u, v, basePeriod: 2, octaves: 2, seed: 29)
                let speck = ProceduralTexture.hash(x, y, 7) - 0.5
                var c = low.mix(high, n)
                if patch > 0.56 { c = c.mix(patchColor, min(1, (patch - 0.56) * 2.5)) }
                return c.scaled(1 + speck * 0.14)
            }
        }
    }

    static var lawn: SCNMaterial {
        cached("lawn") {
            let material = base(nil, roughness: 0.9)
            tile(material.diffuse, lawnImage(.summer), size: SIMD2(repeating: 6))
            return material
        }
    }

    static func lawnImage(_ tone: GroundTone) -> CGImage? {
        let (low, high): (RGB, RGB) = switch tone {
        case .summer: (RGB(0.25, 0.4, 0.15), RGB(0.36, 0.5, 0.2))
        case .spring: (RGB(0.3, 0.45, 0.17), RGB(0.42, 0.56, 0.24))
        case .autumn: (RGB(0.36, 0.4, 0.17), RGB(0.5, 0.5, 0.24))
        case .winter: (RGB(0.4, 0.39, 0.27), RGB(0.5, 0.48, 0.33))
        case .snow: (RGB(0.86, 0.89, 0.92), RGB(0.96, 0.97, 0.99))
        }
        return image("lawn.\(tone.rawValue)") {
            ProceduralTexture.bitmap(size: 128) { u, v, x, y in
                let n = ProceduralTexture.fbm(u, v, basePeriod: 4, octaves: 3, seed: 41)
                let speck = ProceduralTexture.hash(x, y, 9) - 0.5
                return low.mix(high, n).scaled(1 + speck * 0.12)
            }
        }
    }

    static var asphalt: SCNMaterial {
        textured("asphalt", tileSize: 6, roughness: 0.82) { u, v, x, y in
            let n = ProceduralTexture.fbm(u, v, basePeriod: 4, octaves: 3, seed: 3)
            let speck = ProceduralTexture.hash(x, y, 5)
            let base: Float = 0.15 + n * 0.06 + (speck > 0.94 ? 0.06 : 0)
            return RGB(base, base * 1.01, base * 1.05)
        }
    }

    static var sidewalk: SCNMaterial {
        cached("sidewalk") {
            let material = base(nil, roughness: 0.8)
            tile(material.diffuse, sidewalkImage(.tile), size: SIMD2(repeating: 2))
            return material
        }
    }

    static var paving: SCNMaterial {
        cached("paving") {
            let material = base(nil, roughness: 0.75)
            tile(material.diffuse, pavingImage(.tile), size: SIMD2(repeating: 2))
            return material
        }
    }

    /// Street sidewalks. Styles other than tile share their pattern with plaza paving.
    static func sidewalkImage(_ style: CityLook.Paving) -> CGImage? {
        guard style == .tile else { return pavingImage(style) }
        return image("sidewalk.tile") {
            ProceduralTexture.bitmap(size: 128) { u, v, x, y in
                let slab = ProceduralTexture.hash(x / 32, y / 32, 21) - 0.5
                let n = ProceduralTexture.fbm(u, v, basePeriod: 8, octaves: 2, seed: 13)
                let joint = x % 32 == 0 || y % 32 == 0
                let base: Float = joint ? 0.42 : 0.57 + slab * 0.05 + (n - 0.5) * 0.05
                return RGB(base, base * 0.99, base * 0.96)
            }
        }
    }

    static func pavingImage(_ style: CityLook.Paving) -> CGImage? {
        image("paving.\(style.rawValue)") {
            ProceduralTexture.bitmap(size: 128) { u, v, x, y in
                let n = ProceduralTexture.fbm(u, v, basePeriod: 8, octaves: 2, seed: 17) - 0.5
                switch style {
                case .tile:
                    let row = y / 16
                    let shifted = x + (row % 2) * 16
                    let brick = ProceduralTexture.hash(shifted / 32, row, 33) - 0.5
                    if y % 16 == 0 || shifted % 32 == 0 { return RGB(0.5, 0.48, 0.44) }
                    return RGB(0.69, 0.65, 0.58).scaled(1 + brick * 0.08 + n * 0.06)
                case .brick:
                    let row = y / 8
                    let shifted = x + (row % 2) * 8
                    let brick = ProceduralTexture.hash(shifted / 16, row, 35) - 0.5
                    if y % 8 == 0 || shifted % 16 == 0 { return RGB(0.46, 0.41, 0.37) }
                    return RGB(0.6, 0.32, 0.24).scaled(1 + brick * 0.18 + n * 0.08)
                case .cobble:
                    let row = y / 12
                    let shifted = x + Int(ProceduralTexture.hash(row, 0, 37) * 12)
                    let stone = ProceduralTexture.hash(shifted / 12, row, 39) - 0.5
                    if y % 12 == 0 || shifted % 12 == 0 { return RGB(0.28, 0.27, 0.26) }
                    return RGB(0.5, 0.49, 0.47).scaled(1 + stone * 0.3 + n * 0.1)
                case .granite:
                    let slab = ProceduralTexture.hash(x / 64, y / 64, 41) - 0.5
                    let speck = ProceduralTexture.hash(x, y, 43)
                    if x % 64 == 0 || y % 64 == 0 { return RGB(0.55, 0.54, 0.52) }
                    let tone: Float = 0.76 + slab * 0.04 + (speck > 0.9 ? -0.12 : 0) + n * 0.03
                    return RGB(tone, tone * 0.99, tone * 0.97)
                }
            }
        }
    }

    static var dirt: SCNMaterial {
        textured("dirt", tileSize: 5, roughness: 0.95) { u, v, x, y in
            let n = ProceduralTexture.fbm(u, v, basePeriod: 4, octaves: 3, seed: 51)
            let speck = ProceduralTexture.hash(x, y, 53) - 0.5
            return RGB(0.42, 0.35, 0.26).mix(RGB(0.55, 0.47, 0.35), n).scaled(1 + speck * 0.12)
        }
    }

    static var ballast: SCNMaterial {
        textured("ballast", tileSize: 2, roughness: 0.95) { _, _, x, y in
            let speck = ProceduralTexture.hash(x / 2, y / 2, 61)
            return RGB(0.38, 0.36, 0.33).scaled(0.75 + speck * 0.5)
        }
    }

    static var water: SCNMaterial {
        cached("water") {
            let material = base(RGB(0.07, 0.2, 0.24).ui, roughness: 0.06, metalness: 0)
            let normal = ProceduralTexture.bitmap(size: 128) { u, v, _, _ in
                let e: Float = 1 / 128
                let h = { (a: Float, b: Float) in ProceduralTexture.fbm(a, b, basePeriod: 6, octaves: 3, seed: 71) }
                let dx = (h(u + e, v) - h(u - e, v)) * 6
                let dy = (h(u, v + e) - h(u, v - e)) * 6
                let n = simd_normalize(SIMD3<Float>(-dx, -dy, 1))
                return RGB(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5)
            }
            tile(material.normal, normal, size: SIMD2(repeating: 7))
            material.normal.intensity = 0.5
            let drift = CABasicAnimation(keyPath: "contentsTransform")
            let scale = SCNMatrix4MakeScale(1 / 7, 1 / 7, 1)
            drift.fromValue = NSValue(scnMatrix4: scale)
            drift.toValue = NSValue(scnMatrix4: SCNMatrix4Mult(scale, SCNMatrix4MakeTranslation(1, 0, 0)))
            drift.duration = 40
            drift.repeatCount = .infinity
            material.normal.addAnimation(drift, forKey: "drift")
            return material
        }
    }

    static var concrete: SCNMaterial { solid("concrete", RGB(0.6, 0.59, 0.56), roughness: 0.85) }
    static var stone: SCNMaterial { solid("stone", RGB(0.74, 0.71, 0.65), roughness: 0.7) }
    static var marking: SCNMaterial { solid("marking", RGB(0.86, 0.86, 0.84), roughness: 0.65) }
    static var metal: SCNMaterial { solid("metal", RGB(0.3, 0.31, 0.32), roughness: 0.45, metalness: 0.7) }
    static var steel: SCNMaterial { solid("steel", RGB(0.55, 0.55, 0.56), roughness: 0.35, metalness: 0.9) }
    static var wood: SCNMaterial { solid("wood", RGB(0.42, 0.3, 0.2), roughness: 0.8) }
    static var equipment: SCNMaterial { solid("equipment", RGB(0.72, 0.72, 0.7), roughness: 0.55, metalness: 0.3) }
    static var trunk: SCNMaterial { solid("trunk", RGB(0.27, 0.2, 0.14), roughness: 0.9) }
    static var copper: SCNMaterial { solid("copper", RGB(0.33, 0.55, 0.47), roughness: 0.45, metalness: 0.55) }
    static var lampGlow: SCNMaterial { solid("lampGlow", RGB(0.95, 0.9, 0.78), roughness: 0.3, emission: RGB(0.55, 0.45, 0.28)) }
    static var fountainJet: SCNMaterial { solid("jet", RGB(0.85, 0.92, 0.96), roughness: 0.1, emission: RGB(0.2, 0.24, 0.26)) }

    static func foliage(_ variant: Int) -> SCNMaterial {
        let colors = foliageColors(trees: .broadleaf, season: .summer)
        let index = variant % colors.count
        return solid("foliage\(index)", colors[index], roughness: 0.92)
    }

    /// Tree geometry follows this while building: the conifer style turns every tree into a conifer.
    static var treeStyle: CityLook.Trees = .broadleaf

    static func foliageColors(trees: CityLook.Trees, season: Season) -> [RGB] {
        let bare = [RGB(0.34, 0.29, 0.25), RGB(0.38, 0.32, 0.27), RGB(0.31, 0.27, 0.23), RGB(0.4, 0.34, 0.28)]
        switch (trees, season) {
        case (_, .winter): return bare
        case (.sakura, .spring):
            return [RGB(0.97, 0.76, 0.83), RGB(0.94, 0.7, 0.79), RGB(0.99, 0.84, 0.88), RGB(0.92, 0.66, 0.76)]
        case (.sakura, .autumn):
            return [RGB(0.72, 0.26, 0.16), RGB(0.8, 0.38, 0.18), RGB(0.64, 0.22, 0.14), RGB(0.85, 0.5, 0.2)]
        case (.ginkgo, .spring):
            return [RGB(0.5, 0.66, 0.26), RGB(0.56, 0.7, 0.3), RGB(0.46, 0.62, 0.24), RGB(0.6, 0.72, 0.32)]
        case (.ginkgo, .summer):
            return [RGB(0.24, 0.42, 0.14), RGB(0.28, 0.46, 0.16), RGB(0.22, 0.38, 0.13), RGB(0.3, 0.48, 0.17)]
        case (.ginkgo, .autumn):
            return [RGB(0.96, 0.8, 0.18), RGB(0.93, 0.74, 0.12), RGB(0.98, 0.86, 0.3), RGB(0.9, 0.7, 0.1)]
        case (.sakura, .summer):
            return [RGB(0.15, 0.28, 0.11), RGB(0.2, 0.34, 0.13), RGB(0.26, 0.37, 0.14), RGB(0.22, 0.36, 0.13)]
        case (_, .spring):
            return [RGB(0.33, 0.5, 0.18), RGB(0.4, 0.56, 0.22), RGB(0.28, 0.44, 0.16), RGB(0.95, 0.74, 0.82)]
        case (_, .autumn):
            return [RGB(0.7, 0.34, 0.12), RGB(0.78, 0.5, 0.14), RGB(0.58, 0.22, 0.1), RGB(0.9, 0.7, 0.16)]
        case (_, .summer):
            return [RGB(0.15, 0.28, 0.11), RGB(0.2, 0.34, 0.13), RGB(0.26, 0.37, 0.14), RGB(0.66, 0.52, 0.12)]
        }
    }

    static var conifer: SCNMaterial { solid("conifer", RGB(0.09, 0.2, 0.11), roughness: 0.92) }

    // Buildings

    static func facadePaint(for category: ExpenseCategory) -> FacadePaint {
        let cat = category.rgb
        let look = category.look
        if look.facade == .glass {
            let spandrel = RGB(0.26, 0.28, 0.3).mix(cat, 0.38)
            return FacadePaint(wall: spandrel, accent: spandrel.scaled(0.85), frame: RGB(0.62, 0.64, 0.66), glassTop: RGB(0.5, 0.6, 0.68).mix(cat, 0.12), glassBottom: RGB(0.13, 0.18, 0.23).mix(cat, 0.08), sill: spandrel, curtain: RGB(0.7, 0.72, 0.72), lit: RGB(0.92, 0.84, 0.66), wallJitter: 0.04)
        }
        let wall = RGB(0.8, 0.78, 0.74).mix(cat, look.wallMix * 0.68)
        let accent = look.facade == .solid ? wall.scaled(0.86) : RGB(0.8, 0.79, 0.76)
        return FacadePaint(wall: wall, accent: accent, frame: RGB(0.3, 0.32, 0.34), glassTop: RGB(0.46, 0.55, 0.62), glassBottom: RGB(0.12, 0.15, 0.19), sill: wall.scaled(1.1), curtain: RGB(0.84, 0.8, 0.72), lit: RGB(0.95, 0.83, 0.6), wallJitter: 0.07)
    }

    static func facade(_ key: String, style: FacadeStyle, paint: FacadePaint) -> SCNMaterial {
        cached("facade.\(key)") {
            let seed = UInt64(style.rawValue * 977 + 13)
            let material = base(nil, roughness: 0.8)
            tile(material.diffuse, FacadePainter.image(style: style, paint: paint, seed: seed), size: facadeTile)
            tile(material.roughness, image("rough.\(style.rawValue)") { FacadePainter.image(style: style, paint: .roughness, seed: seed) }, size: facadeTile)
            tile(material.metalness, image("metal.\(style.rawValue)") { FacadePainter.image(style: style, paint: .metalness, seed: seed) }, size: facadeTile)
            tile(material.emission, image("night.\(style.rawValue)") { FacadePainter.nightWindows(style: style, seed: seed) }, size: facadeTile)
            material.emission.intensity = 0
            return material
        }
    }

    static func facade(for category: ExpenseCategory) -> SCNMaterial {
        facade(category.rawValue, style: category.look.facade, paint: facadePaint(for: category))
    }

    static func genericFacade(_ variant: Int) -> SCNMaterial {
        let (style, paint) = genericPaint(variant % 4, skyline: .modern)
        return facade("generic\(variant % 4)", style: style, paint: paint)
    }

    /// Paint for the filler buildings around the districts. The layout per variant never changes,
    /// so only the color texture is swapped when the skyline style changes.
    static func genericPaint(_ variant: Int, skyline: CityLook.Skyline) -> (FacadeStyle, FacadePaint) {
        let frame = RGB(0.3, 0.32, 0.34)
        let glassTop = RGB(0.46, 0.55, 0.62)
        let glassBottom = RGB(0.12, 0.15, 0.19)
        let curtain = RGB(0.84, 0.8, 0.72)
        let lit = RGB(0.95, 0.83, 0.6)
        let walls: [RGB] = switch skyline {
        case .modern: [RGB(0.74, 0.71, 0.66), RGB(0.33, 0.35, 0.38), RGB(0.86, 0.85, 0.82), RGB(0.62, 0.63, 0.65)]
        case .brick: [RGB(0.56, 0.31, 0.23), RGB(0.42, 0.27, 0.21), RGB(0.68, 0.47, 0.36), RGB(0.5, 0.33, 0.26)]
        case .white: [RGB(0.93, 0.92, 0.89), RGB(0.82, 0.84, 0.86), RGB(0.96, 0.95, 0.93), RGB(0.88, 0.88, 0.86)]
        case .chic: [RGB(0.3, 0.31, 0.33), RGB(0.2, 0.21, 0.23), RGB(0.42, 0.4, 0.38), RGB(0.26, 0.26, 0.27)]
        }
        let wall = walls[variant]
        switch variant {
        case 0:
            return (.punched, FacadePaint(wall: wall, accent: wall.scaled(0.9), frame: frame, glassTop: glassTop, glassBottom: glassBottom, sill: wall.scaled(1.1), curtain: curtain, lit: lit, wallJitter: 0.06))
        case 1:
            let mullion = skyline == .chic ? RGB(0.55, 0.45, 0.32) : RGB(0.6, 0.62, 0.64)
            return (.glass, FacadePaint(wall: wall, accent: wall.scaled(0.85), frame: mullion, glassTop: RGB(0.52, 0.62, 0.7), glassBottom: RGB(0.14, 0.19, 0.25), sill: wall, curtain: RGB(0.7, 0.72, 0.72), lit: RGB(0.92, 0.84, 0.66), wallJitter: 0.03))
        case 2:
            return (.apartment, FacadePaint(wall: wall, accent: wall.scaled(0.93), frame: frame, glassTop: glassTop, glassBottom: glassBottom, sill: wall.scaled(1.05), curtain: curtain, lit: lit, wallJitter: 0.05))
        default:
            return (.ribbon, FacadePaint(wall: wall, accent: wall.scaled(0.9), frame: frame, glassTop: glassTop, glassBottom: glassBottom, sill: wall.scaled(1.1), curtain: curtain, lit: lit, wallJitter: 0.05))
        }
    }

    static var cityHallFacade: SCNMaterial {
        let wall = RGB(0.86, 0.83, 0.76)
        return facade("cityhall", style: .punched, paint: FacadePaint(wall: wall, accent: wall.scaled(0.92), frame: RGB(0.36, 0.34, 0.3), glassTop: RGB(0.44, 0.52, 0.58), glassBottom: RGB(0.12, 0.14, 0.17), sill: wall.scaled(1.08), curtain: RGB(0.86, 0.82, 0.74), lit: RGB(0.95, 0.83, 0.6), wallJitter: 0.04))
    }

    static func roof(_ key: String, tint: RGB) -> SCNMaterial {
        textured("roof.\(key)", tileSize: 3, roughness: 0.85) { u, v, x, y in
            let n = ProceduralTexture.fbm(u, v, basePeriod: 4, octaves: 3, seed: 81)
            let speck = ProceduralTexture.hash(x, y, 83) - 0.5
            return tint.scaled(0.85 + n * 0.25 + speck * 0.06)
        }
    }

    static func roof(for category: ExpenseCategory) -> SCNMaterial {
        roof(category.rawValue, tint: RGB(0.56, 0.56, 0.54).mix(category.rgb, 0.25))
    }

    static var genericRoof: SCNMaterial { roof("generic", tint: RGB(0.5, 0.5, 0.49)) }

    static func parapet(for category: ExpenseCategory) -> SCNMaterial {
        let paint = facadePaint(for: category)
        return solid("parapet.\(category.rawValue)", paint.wall.scaled(0.95), roughness: 0.8)
    }

    static func accent(for category: ExpenseCategory) -> SCNMaterial {
        solid("accent.\(category.rawValue)", category.rgb, roughness: 0.55)
    }

    static func awning(for category: ExpenseCategory) -> SCNMaterial {
        solid("awning.\(category.rawValue)", category.rgb.scaled(0.92), roughness: 0.75)
    }

    static func storefront(for category: ExpenseCategory) -> SCNMaterial {
        cached("storefront.\(category.rawValue)") {
            let cat = category.rgb
            let albedo = StorefrontPaint(frame: RGB(0.2, 0.21, 0.23), sign: cat, lettering: RGB(0.97, 0.96, 0.92), glassTop: RGB(0.55, 0.47, 0.36), glassBottom: RGB(0.22, 0.18, 0.15))
            let glow = StorefrontPaint(frame: .gray(0), sign: cat.scaled(0.25), lettering: .gray(0.45), glassTop: RGB(0.32, 0.24, 0.13), glassBottom: RGB(0.12, 0.08, 0.04))
            let rough = StorefrontPaint(frame: .gray(0.45), sign: .gray(0.5), lettering: .gray(0.5), glassTop: .gray(0.08), glassBottom: .gray(0.12))
            let seed = UInt64(category.stableIndex * 31 + 7)
            let material = base(nil, roughness: 0.5, metalness: 0.2)
            tile(material.diffuse, FacadePainter.storefront(paint: albedo, seed: seed), size: storefrontTile)
            tile(material.emission, FacadePainter.storefront(paint: glow, seed: seed), size: storefrontTile)
            tile(material.roughness, FacadePainter.storefront(paint: rough, seed: seed), size: storefrontTile)
            return material
        }
    }

    static var screen: SCNMaterial {
        cached("screen") {
            let image = ProceduralTexture.drawn(width: 128, height: 64) { ctx in
                ProceduralTexture.gradient(ctx, rect: CGRect(x: 0, y: 0, width: 128, height: 64), top: RGB(0.95, 0.35, 0.55), bottom: RGB(0.3, 0.3, 0.9))
                ProceduralTexture.fill(ctx, RGB(1, 0.95, 0.7), CGRect(x: 14, y: 22, width: 60, height: 8))
                ProceduralTexture.fill(ctx, RGB(1, 1, 1), CGRect(x: 14, y: 36, width: 38, height: 5))
                ProceduralTexture.fill(ctx, RGB(0.2, 0.9, 0.85), CGRect(x: 88, y: 14, width: 26, height: 36))
            }
            let material = base(RGB.gray(0.05).ui, roughness: 0.2, metalness: 0.1)
            material.emission.contents = image
            return material
        }
    }

    // Vehicles & people

    static func carPaint(_ color: RGB, key: Int) -> SCNMaterial {
        solid("paint\(key)", color, roughness: 0.3, metalness: 0.35)
    }

    static var carGlass: SCNMaterial { solid("carGlass", RGB(0.06, 0.08, 0.1), roughness: 0.08, metalness: 0.6) }
    static var tire: SCNMaterial { solid("tire", .gray(0.05), roughness: 0.9) }
    static var trim: SCNMaterial { solid("trim", .gray(0.12), roughness: 0.6) }
    static var headlight: SCNMaterial { solid("headlight", .gray(0.9), roughness: 0.2, emission: RGB(0.9, 0.86, 0.75)) }
    static var taillight: SCNMaterial { solid("taillight", RGB(0.5, 0.04, 0.03), roughness: 0.3, emission: RGB(0.6, 0.04, 0.03)) }

    // Sky

    static var skyImage: CGImage? {
        image("sky") {
            ProceduralTexture.drawn(width: 512, height: 256) { ctx in
                let colors = [CityPalette.zenith.cg, RGB(0.6, 0.74, 0.88).cg, CityPalette.horizon.cg, RGB(0.6, 0.62, 0.56).cg, RGB(0.3, 0.32, 0.28).cg]
                let locations: [CGFloat] = [0, 0.32, 0.5, 0.53, 1]
                guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locations) else { return }
                ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 256), options: [])
            }
        }
    }
}

// MARK: - Live atmosphere and customization

extension CityMaterials {
    private static var originalDiffuse: [String: Any] = [:]

    private static func each(prefix: String, _ body: (String, SCNMaterial) -> Void) {
        for (key, material) in cacheSnapshot where key.hasPrefix(prefix) {
            body(key, material)
        }
    }

    /// Night lighting: lit windows, glowing shopfronts and lamps; wet roads when it rains.
    static func applyLighting(windows: Float, wet: Bool) {
        each(prefix: "facade.") { _, material in material.emission.intensity = CGFloat(windows * 1.15) }
        each(prefix: "storefront.") { _, material in material.emission.intensity = CGFloat(0.35 + windows) }
        lampGlow.emission.intensity = CGFloat(0.4 + 2.4 * windows)
        headlight.emission.intensity = CGFloat(0.6 + 1.4 * windows)
        taillight.emission.intensity = CGFloat(0.6 + 1.0 * windows)
        asphalt.roughness.contents = NSNumber(value: wet ? 0.32 : 0.82)
    }

    /// Leaves, grass and roofs for the season; a snow cover while it snows.
    static func applySeason(_ season: Season, look: CityLook, snowCover: Bool) {
        let colors = foliageColors(trees: look.trees, season: season)
        for (index, color) in colors.enumerated() {
            foliage(index).diffuse.contents = (snowCover ? color.mix(.gray(0.95), 0.45) : color).ui
        }
        conifer.diffuse.contents = (snowCover ? RGB(0.55, 0.62, 0.6) : RGB(0.09, 0.2, 0.11)).ui

        let tone = GroundTone(season: season, snow: snowCover)
        grass.diffuse.contents = grassImage(tone)
        lawn.diffuse.contents = lawnImage(tone)

        each(prefix: "roof.") { key, material in
            if originalDiffuse[key] == nil { originalDiffuse[key] = material.diffuse.contents }
            material.diffuse.contents = snowCover ? snowRoof : originalDiffuse[key]
        }
    }

    /// Paving, the skyline around the districts and the train livery.
    static func applyLook(_ look: CityLook) {
        sidewalk.diffuse.contents = sidewalkImage(look.paving)
        paving.diffuse.contents = pavingImage(look.paving)
        for variant in 0..<4 {
            let material = genericFacade(variant)
            let (style, paint) = genericPaint(variant, skyline: look.skyline)
            let seed = UInt64(style.rawValue * 977 + 13)
            material.diffuse.contents = image("generic.\(variant).\(look.skyline.rawValue)") {
                FacadePainter.image(style: style, paint: paint, seed: seed)
            }
        }
        solid("trainStripe", look.train.rgb, roughness: 0.5).diffuse.contents = look.train.rgb.ui
    }

    private static var snowRoof: CGImage? {
        image("roof.snow") {
            ProceduralTexture.bitmap(size: 128) { u, v, x, y in
                let n = ProceduralTexture.fbm(u, v, basePeriod: 4, octaves: 3, seed: 85)
                let speck = ProceduralTexture.hash(x, y, 87) - 0.5
                return RGB(0.88, 0.9, 0.93).scaled(0.95 + n * 0.08 + speck * 0.03)
            }
        }
    }
}

// MARK: - Props (trees, lamps, cars, people)

@MainActor
enum Props {
    static func tree(_ b: inout MeshBuilder, at p: SIMD3<Float>, height: Float, rng: inout SeededRandom, conifer: Bool = false) {
        let conifer = conifer || CityMaterials.treeStyle == .conifer
        b.addCylinder(base: p, bottomRadius: 0.06 * height / 1.8, topRadius: 0.04 * height / 1.8, height: height * 0.5, segments: 5, side: CityMaterials.trunk)
        if conifer {
            b.addCylinder(base: p + SIMD3(0, height * 0.22, 0), bottomRadius: height * 0.3, topRadius: 0, height: height * 0.55, segments: 7, side: CityMaterials.conifer)
            b.addCylinder(base: p + SIMD3(0, height * 0.5, 0), bottomRadius: height * 0.22, topRadius: 0, height: height * 0.5, segments: 7, side: CityMaterials.conifer)
            return
        }
        let roll = rng.next()
        let variant = roll < 0.12 ? 3 : rng.int(0, 2)
        let material = CityMaterials.foliage(variant)
        let crownY = p.y + height * 0.66
        for lobe in 0..<3 {
            let angle = Float(lobe) * 2.1 + rng.range(0, 0.6)
            let spread = height * 0.15
            let center = SIMD3<Float>(p.x + cos(angle) * spread, crownY + rng.range(-0.08, 0.12) * height, p.z + sin(angle) * spread)
            let r = height * rng.range(0.24, 0.31)
            b.addSphere(center: center, radii: SIMD3(r, r * 0.86, r), segments: 7, rings: 5, material: material)
        }
    }

    static func lamp(_ b: inout MeshBuilder, at p: SIMD3<Float>, facing direction: SIMD2<Float>) {
        b.addCylinder(base: p, bottomRadius: 0.035, topRadius: 0.028, height: 1.55, segments: 5, side: CityMaterials.metal)
        let yaw = atan2(-direction.y, direction.x)
        b.withTransform(Transform3D.translation(p) * Transform3D.rotationY(yaw)) { inner in
            inner.addBox(center: SIMD3(0.2, 1.53, 0), size: SIMD3(0.42, 0.03, 0.03), side: CityMaterials.metal)
            inner.addBox(center: SIMD3(0.38, 1.49, 0), size: SIMD3(0.2, 0.05, 0.09), side: CityMaterials.metal, bottom: true)
            inner.addBox(center: SIMD3(0.38, 1.465, 0), size: SIMD3(0.16, 0.01, 0.07), side: CityMaterials.lampGlow, bottom: true)
        }
    }

    static func bench(_ b: inout MeshBuilder, at p: SIMD3<Float>, yaw: Float) {
        b.withTransform(Transform3D.translation(p) * Transform3D.rotationY(yaw)) { inner in
            inner.addBox(center: SIMD3(0, 0.11, 0), size: SIMD3(0.5, 0.03, 0.15), side: CityMaterials.wood)
            inner.addBox(center: SIMD3(0, 0.18, -0.07), size: SIMD3(0.5, 0.1, 0.02), side: CityMaterials.wood)
            inner.addBox(center: SIMD3(-0.22, 0.05, 0), size: SIMD3(0.03, 0.1, 0.13), side: CityMaterials.metal)
            inner.addBox(center: SIMD3(0.22, 0.05, 0), size: SIMD3(0.03, 0.1, 0.13), side: CityMaterials.metal)
        }
    }

    enum CarKind {
        case sedan
        case van
    }

    static let carColors: [RGB] = [
        RGB(0.86, 0.86, 0.85), RGB(0.6, 0.61, 0.62), RGB(0.05, 0.05, 0.06), RGB(0.1, 0.16, 0.32),
        RGB(0.58, 0.07, 0.06), RGB(0.86, 0.86, 0.85), RGB(0.72, 0.66, 0.54), RGB(0.28, 0.3, 0.32)
    ]

    /// Car in local space: length along +x (front), resting on y = 0.
    static func car(_ b: inout MeshBuilder, kind: CarKind, paint: SCNMaterial) {
        let lightY: Float
        switch kind {
        case .sedan:
            b.addBox(center: SIMD3(0, 0.2, 0), size: SIMD3(1.12, 0.2, 0.5), side: paint)
            b.addBox(center: SIMD3(-0.06, 0.37, 0), size: SIMD3(0.6, 0.15, 0.44), side: CityMaterials.carGlass)
            b.addBox(center: SIMD3(-0.06, 0.455, 0), size: SIMD3(0.5, 0.03, 0.42), side: paint)
            lightY = 0.23
        case .van:
            b.addBox(center: SIMD3(0, 0.33, 0), size: SIMD3(1.12, 0.42, 0.52), side: paint)
            b.addBox(center: SIMD3(-0.04, 0.44, 0), size: SIMD3(0.92, 0.14, 0.535), side: CityMaterials.carGlass)
            b.addBox(center: SIMD3(0.545, 0.42, 0), size: SIMD3(0.04, 0.17, 0.46), side: CityMaterials.carGlass)
            lightY = 0.26
        }
        b.addBox(center: SIMD3(0, 0.12, 0), size: SIMD3(1.16, 0.07, 0.48), side: CityMaterials.trim)
        for x: Float in [-0.36, 0.36] {
            for side: Float in [-1, 1] {
                b.withTransform(Transform3D.translation(SIMD3(x, 0.1, side * 0.215)) * Transform3D.rotationX(side * .pi / 2)) { inner in
                    inner.addCylinder(base: SIMD3(0, -0.035, 0), bottomRadius: 0.1, topRadius: 0.1, height: 0.07, segments: 8, side: CityMaterials.tire, cap: CityMaterials.tire)
                }
            }
        }
        for side: Float in [-1, 1] {
            b.addBox(center: SIMD3(0.565, lightY, side * 0.16), size: SIMD3(0.02, 0.05, 0.1), side: CityMaterials.headlight)
            b.addBox(center: SIMD3(-0.565, lightY, side * 0.17), size: SIMD3(0.02, 0.05, 0.09), side: CityMaterials.taillight)
        }
    }

    private static var carCache: [String: SCNGeometry] = [:]

    static func carGeometry(kind: CarKind, colorIndex: Int) -> SCNGeometry? {
        let key = "\(kind)-\(colorIndex)"
        if let geometry = carCache[key] { return geometry }
        var b = MeshBuilder()
        car(&b, kind: kind, paint: CityMaterials.carPaint(carColors[colorIndex % carColors.count], key: colorIndex % carColors.count))
        let geometry = b.makeGeometry()
        carCache[key] = geometry
        return geometry
    }

    private static var personCache: [Int: SCNGeometry] = [:]
    static let shirtColors: [RGB] = [RGB(0.12, 0.16, 0.3), RGB(0.88, 0.87, 0.84), RGB(0.7, 0.62, 0.48), RGB(0.45, 0.46, 0.48), RGB(0.08, 0.08, 0.09), RGB(0.55, 0.16, 0.14), RGB(0.3, 0.42, 0.33), RGB(0.82, 0.7, 0.55)]

    static func personGeometry(_ index: Int) -> SCNGeometry? {
        let key = index % shirtColors.count
        if let geometry = personCache[key] { return geometry }
        var b = MeshBuilder()
        let shirt = CityMaterials.solid("shirt\(key)", shirtColors[key], roughness: 0.85)
        let pants = CityMaterials.solid("pants\(key % 3)", [RGB(0.1, 0.11, 0.16), RGB(0.18, 0.18, 0.19), RGB(0.45, 0.4, 0.32)][key % 3], roughness: 0.85)
        let skin = CityMaterials.solid("skin", RGB(0.78, 0.6, 0.47), roughness: 0.7)
        let hair = CityMaterials.solid("hair", RGB(0.06, 0.05, 0.05), roughness: 0.7)
        for x: Float in [-0.04, 0.04] {
            b.addCylinder(base: SIMD3(x, 0, 0), bottomRadius: 0.03, topRadius: 0.034, height: 0.21, segments: 5, side: pants)
        }
        b.addCylinder(base: SIMD3(0, 0.2, 0), bottomRadius: 0.072, topRadius: 0.08, height: 0.19, segments: 7, side: shirt, cap: shirt)
        b.addSphere(center: SIMD3(0, 0.44, 0), radii: SIMD3(repeating: 0.052), segments: 8, rings: 6, material: skin)
        b.addSphere(center: SIMD3(0, 0.452, -0.008), radii: SIMD3(repeating: 0.056), segments: 8, rings: 6, material: hair, upperOnly: true)
        let geometry = b.makeGeometry()
        personCache[key] = geometry
        return geometry
    }
}

// MARK: - Static world

@MainActor
enum CityWorld {
    static func configure(_ scene: SCNScene) {
        let sky = CityMaterials.skyImage
        scene.background.contents = sky
        scene.lightingEnvironment.contents = sky
        scene.lightingEnvironment.intensity = 0.95
        scene.fogColor = CityPalette.horizon.ui
        scene.fogStartDistance = 85
        scene.fogEndDistance = 250
        scene.fogDensityExponent = 1.3

        addLights(scene)
        scene.rootNode.addChildNode(makeWorld())
    }

    /// Rebuilds the static world, e.g. after the tree style changed.
    static func rebuildWorld(in scene: SCNScene) {
        scene.rootNode.childNode(withName: "world", recursively: false)?.removeFromParentNode()
        scene.rootNode.addChildNode(makeWorld())
    }

    private static func makeWorld() -> SCNNode {
        let world = SCNNode()
        world.name = "world"
        world.addChildNode(groundLayer())
        world.addChildNode(propsLayer())
        world.addChildNode(cityHall())
        world.addChildNode(outskirts())
        world.addChildNode(train())
        return world
    }

    private static func addLights(_ scene: SCNScene) {
        let sun = SCNLight()
        sun.type = .directional
        sun.intensity = 2500
        sun.color = UIColor(red: 1, green: 0.95, blue: 0.87, alpha: 1)
        sun.castsShadow = true
        sun.shadowMapSize = CGSize(width: 2048, height: 2048)
        sun.shadowSampleCount = 8
        sun.shadowRadius = 1.3
        sun.shadowColor = UIColor(white: 0, alpha: 0.72)
        sun.automaticallyAdjustsShadowProjection = true
        sun.maximumShadowDistance = 140
        sun.orthographicScale = 46
        sun.zNear = 1
        sun.zFar = 220
        let sunNode = SCNNode()
        sunNode.name = CityAtmosphere.sunName
        sunNode.light = sun
        sunNode.simdPosition = simd_normalize(SIMD3<Float>(-0.5, 0.78, 0.38)) * 100
        sunNode.simdLook(at: .zero)
        scene.rootNode.addChildNode(sunNode)
    }

    // Ground, roads, sidewalks, markings, river, rail bed.
    private static func groundLayer() -> SCNNode {
        var b = MeshBuilder()
        let grass = CityMaterials.grass
        b.addBox(center: SIMD3(0, -0.05, 0), size: SIMD3(560, 0.1, 560), side: grass, top: grass)

        let sidewalk = CityMaterials.sidewalk
        let asphalt = CityMaterials.asphalt
        for road in CityLayout.roads {
            for (a, c) in CityLayout.spans(of: road) {
                let startExt: Float = a == road.from ? CityLayout.sidewalkWidth : 0
                let endExt: Float = c == road.to ? CityLayout.sidewalkWidth : 0
                let walkA = a - startExt, walkC = c + endExt
                let across = road.width + CityLayout.sidewalkWidth * 2
                addStrip(&b, road: road, from: walkA, to: walkC, offset: 0, width: across, bottom: 0, top: CityLayout.sidewalkTop, side: CityMaterials.concrete, topMaterial: sidewalk)
                addStrip(&b, road: road, from: a, to: c, offset: 0, width: road.width, bottom: 0, top: CityLayout.roadTop, side: asphalt, topMaterial: asphalt)
                addMarkings(&b, road: road, from: a, to: c)
            }
        }
        addCrosswalks(&b)
        addRiver(&b)
        addRailBed(&b)
        addParks(&b)
        return b.makeNode(name: "ground", castsShadow: false)
    }

    private static func addStrip(_ b: inout MeshBuilder, road: Road, from a: Float, to c: Float, offset: Float, width: Float, bottom: Float, top: Float, side: SCNMaterial, topMaterial: SCNMaterial) {
        let mid = (a + c) / 2
        let length = c - a
        let center2 = road.point(mid, offset: offset)
        let size = road.horizontal ? SIMD3(length, top - bottom, width) : SIMD3(width, top - bottom, length)
        b.addBox(center: SIMD3(center2.x, (top + bottom) / 2, center2.y), size: size, side: side, top: topMaterial)
    }

    private static func addMarkings(_ b: inout MeshBuilder, road: Road, from a: Float, to c: Float) {
        var skips: [(Float, Float)] = []
        for other in CityLayout.roads where road.crosses(other) {
            let reach = other.width / 2 + 1.45
            skips.append((other.line - reach, other.line + reach))
        }
        if road.horizontal { skips.append((CityLayout.railX - 1.6, CityLayout.railX + 1.6)) }
        let free = CityLayout.subtract((a, c), cuts: skips.sorted { $0.0 < $1.0 })
        let paint = CityMaterials.marking
        let y0 = CityLayout.roadTop, y1 = CityLayout.roadTop + 0.012
        let edge = road.width / 2 - 0.22

        for (s, e) in free where e - s > 0.6 {
            addStrip(&b, road: road, from: s, to: e, offset: edge, width: 0.07, bottom: y0, top: y1, side: paint, topMaterial: paint)
            addStrip(&b, road: road, from: s, to: e, offset: -edge, width: 0.07, bottom: y0, top: y1, side: paint, topMaterial: paint)
            if road.width >= 4 {
                addStrip(&b, road: road, from: s, to: e, offset: 0, width: 0.12, bottom: y0, top: y1, side: paint, topMaterial: paint)
            }
            let dashOffsets: [Float] = road.width >= 4 ? [-road.width / 4, road.width / 4] : [0]
            var t = s + 0.4
            while t + 1.2 <= e - 0.4 {
                for offset in dashOffsets {
                    addStrip(&b, road: road, from: t, to: t + 1.2, offset: offset, width: 0.09, bottom: y0, top: y1, side: paint, topMaterial: paint)
                }
                t += 2.6
            }
        }
    }

    private static func addCrosswalks(_ b: inout MeshBuilder) {
        let paint = CityMaterials.marking
        let y0 = CityLayout.roadTop, y1 = CityLayout.roadTop + 0.012
        for h in CityLayout.roads where h.horizontal {
            for v in CityLayout.roads where !v.horizontal && h.crosses(v) {
                guard abs(v.line) < 45 && abs(h.line) < 45 else { continue }
                // Zebra across the horizontal road, east and west of the junction.
                for sign: Float in [-1, 1] {
                    let near = v.line + sign * (v.width / 2 + 0.3)
                    let far = v.line + sign * (v.width / 2 + 1.3)
                    let exists = sign > 0 ? h.to > v.line + v.width / 2 + 2 : h.from < v.line - v.width / 2 - 2
                    if exists {
                        var k = -h.width / 2 + 0.35
                        while k <= h.width / 2 - 0.3 {
                            addStrip(&b, road: h, from: min(near, far), to: max(near, far), offset: k, width: 0.26, bottom: y0, top: y1, side: paint, topMaterial: paint)
                            k += 0.5
                        }
                    }
                    let nearZ = h.line + sign * (h.width / 2 + 0.3)
                    let farZ = h.line + sign * (h.width / 2 + 1.3)
                    let existsV = sign > 0 ? v.to > h.line + h.width / 2 + 2 : v.from < h.line - h.width / 2 - 2
                    if existsV {
                        var k = -v.width / 2 + 0.35
                        while k <= v.width / 2 - 0.3 {
                            addStrip(&b, road: v, from: min(nearZ, farZ), to: max(nearZ, farZ), offset: k, width: 0.26, bottom: y0, top: y1, side: paint, topMaterial: paint)
                            k += 0.5
                        }
                    }
                }
            }
        }
    }

    private static func addRiver(_ b: inout MeshBuilder) {
        let river = CityLayout.river
        let mid = (river.lowerBound + river.upperBound) / 2
        let width = river.upperBound - river.lowerBound
        b.addBox(center: SIMD3(mid, 0.025, 0), size: SIMD3(width, 0.05, 300), side: CityMaterials.water, top: CityMaterials.water)
        for x in [river.lowerBound - 0.45, river.upperBound + 0.45] {
            b.addBox(center: SIMD3(x, 0.08, 0), size: SIMD3(0.9, 0.16, 300), side: CityMaterials.stone, top: CityMaterials.stone)
        }
    }

    private static func addRailBed(_ b: inout MeshBuilder) {
        let x = CityLayout.railX
        var cuts: [(Float, Float)] = []
        for road in CityLayout.roads where road.horizontal && road.from < x && road.to > x {
            cuts.append((road.line - road.width / 2 - 0.2, road.line + road.width / 2 + 0.2))
        }
        let spans = CityLayout.subtract((-150, 150), cuts: cuts.sorted { $0.0 < $1.0 })
        for (a, c) in spans {
            b.addBox(center: SIMD3(x, 0.11, (a + c) / 2), size: SIMD3(2.4, 0.22, c - a), side: CityMaterials.ballast, top: CityMaterials.ballast)
            var z = a + 0.3
            while z < c - 0.2 {
                b.addBox(center: SIMD3(x, 0.24, z), size: SIMD3(1.4, 0.04, 0.16), side: CityMaterials.wood)
                z += 0.6
            }
        }
        for offset: Float in [-0.36, 0.36] {
            b.addBox(center: SIMD3(x + offset, 0.29, 0), size: SIMD3(0.06, 0.06, 300), side: CityMaterials.steel)
        }
    }

    private static func addParks(_ b: inout MeshBuilder) {
        for park in CityLayout.pocketParks {
            b.addBox(center: SIMD3(park.x, 0.035, park.y), size: SIMD3(7.4, 0.07, 7.4), side: CityMaterials.concrete, top: CityMaterials.lawn)
            b.addBox(center: SIMD3(park.x, 0.075, park.y), size: SIMD3(7.4, 0.01, 0.8), side: CityMaterials.paving, top: CityMaterials.paving)
        }
        let p = CityLayout.parkSlot
        b.addBox(center: SIMD3(p.x, 0.04, p.y), size: SIMD3(8.6, 0.08, 8.6), side: CityMaterials.concrete, top: CityMaterials.lawn)
        b.addBox(center: SIMD3(p.x, 0.085, p.y + 3), size: SIMD3(8.6, 0.01, 0.7), side: CityMaterials.paving, top: CityMaterials.paving)
        b.addBox(center: SIMD3(p.x + 3, 0.085, p.y), size: SIMD3(0.7, 0.01, 8.6), side: CityMaterials.paving, top: CityMaterials.paving)
        b.withTransform(Transform3D.translation(SIMD3(p.x - 0.8, 0.08, p.y - 0.8))) { inner in
            inner.withTransform(simd_float4x4(diagonal: SIMD4(1.35, 1, 1, 1))) { pond in
                pond.addCylinder(base: .zero, bottomRadius: 2.1, topRadius: 2.1, height: 0.06, segments: 20, side: CityMaterials.stone, cap: CityMaterials.stone)
                pond.addCylinder(base: SIMD3(0, 0.0, 0), bottomRadius: 1.9, topRadius: 1.9, height: 0.07, segments: 20, side: CityMaterials.water, cap: CityMaterials.water)
            }
        }
    }

    // Trees, lamps, bridges and park furniture: everything that should cast shadows.
    private static func propsLayer() -> SCNNode {
        var b = MeshBuilder()
        var rng = SeededRandom(seed: 2024)

        // Avenue street trees and lamps.
        for road in CityLayout.roads where road.width >= 4 {
            let direction: Float = road.from > 0 ? 1 : -1
            for side: Float in [-1, 1] {
                var t: Float = 12
                var count = 0
                while t < 40 {
                    let along = t * direction
                    if abs(abs(along) - 22) > 3.4 {
                        let p = road.point(along, offset: side * (road.width / 2 + 0.55))
                        if count % 2 == 0 {
                            Props.tree(&b, at: SIMD3(p.x, CityLayout.sidewalkTop, p.y), height: rng.range(1.7, 2.1), rng: &rng)
                        } else {
                            let lampPoint = road.point(along, offset: side * (road.width / 2 + 0.2))
                            let toward = road.horizontal ? SIMD2<Float>(0, -side) : SIMD2<Float>(-side, 0)
                            Props.lamp(&b, at: SIMD3(lampPoint.x, CityLayout.sidewalkTop, lampPoint.y), facing: toward)
                        }
                    }
                    t += 1.6
                    count += 1
                }
            }
        }

        // Secondary street trees.
        for road in CityLayout.roads where road.width == 3.4 {
            for side: Float in [-1, 1] {
                var t: Float = -38
                while t <= 38 {
                    if abs(t) > 4.5 && abs(abs(t) - 22) > 3.2 {
                        let p = road.point(t, offset: side * (road.width / 2 + 0.55))
                        Props.tree(&b, at: SIMD3(p.x, CityLayout.sidewalkTop, p.y), height: rng.range(1.5, 1.9), rng: &rng)
                    }
                    t += 4
                }
            }
        }

        // Pocket parks.
        for park in CityLayout.pocketParks {
            for corner in [SIMD2<Float>(-2.2, -2.2), SIMD2(2.2, -2.1), SIMD2(-2.1, 2.3), SIMD2(2.3, 2.2), SIMD2(0.2, -2.6)] {
                Props.tree(&b, at: SIMD3(park.x + corner.x, 0.07, park.y + corner.y), height: rng.range(1.8, 2.4), rng: &rng)
            }
            Props.bench(&b, at: SIMD3(park.x - 1.2, 0.07, park.y + 0.7), yaw: 0)
            Props.bench(&b, at: SIMD3(park.x + 1.2, 0.07, park.y - 0.7), yaw: .pi)
        }

        // Central park.
        let park = CityLayout.parkSlot
        for i in 0..<14 {
            let angle = Float(i) / 14 * 2 * .pi + rng.range(-0.15, 0.15)
            let radius = rng.range(3.1, 3.9)
            let x = park.x + cos(angle) * radius, z = park.y + sin(angle) * radius
            if abs(z - (park.y + 3)) < 0.6 || abs(x - (park.x + 3)) < 0.6 { continue }
            Props.tree(&b, at: SIMD3(x, 0.08, z), height: rng.range(1.8, 2.6), rng: &rng, conifer: i % 4 == 0)
        }
        for offset: Float in [-2.5, 0, 2] {
            Props.bench(&b, at: SIMD3(park.x + offset, 0.08, park.y + 3.55), yaw: .pi)
        }

        // Scattered trees on remaining open ground near the center.
        var placed = 0
        var attempts = 0
        while placed < 70 && attempts < 600 {
            attempts += 1
            let p = SIMD2<Float>(rng.range(-39, 39), rng.range(-39, 39))
            guard CityLayout.isFree(Rect2(center: p, half: 0.7)) else { continue }
            Props.tree(&b, at: SIMD3(p.x, 0, p.y), height: rng.range(1.6, 2.5), rng: &rng, conifer: rng.chance(0.2))
            placed += 1
        }

        addBridges(&b)
        addNeutralBlocks(&b, rng: &rng)
        return b.makeNode(name: "props", castsShadow: true)
    }

    private static func addBridges(_ b: inout MeshBuilder) {
        let river = CityLayout.river
        let from = river.lowerBound - 1.1, to = river.upperBound + 1.1
        for road in CityLayout.roads where road.horizontal && road.from < from && road.to > to {
            let mid = (from + to) / 2
            let deckWidth = road.width + 0.6
            b.addBox(center: SIMD3(mid, 0.15, road.line), size: SIMD3(to - from, 0.3, deckWidth), side: CityMaterials.concrete, top: CityMaterials.asphalt)
            for side: Float in [-1, 1] {
                b.addBox(center: SIMD3(mid, 0.4, road.line + side * (deckWidth / 2 - 0.05)), size: SIMD3(to - from, 0.2, 0.1), side: CityMaterials.concrete, top: CityMaterials.concrete)
            }
        }
    }

    private static func addNeutralBlocks(_ b: inout MeshBuilder, rng: inout SeededRandom) {
        for slot in CityLayout.neutralSlots {
            b.addBox(center: SIMD3(slot.x, 0.09, slot.y), size: SIMD3(CityLayout.plazaSize, 0.18, CityLayout.plazaSize), side: CityMaterials.concrete, top: CityMaterials.sidewalk)
            let cell = (CityLayout.plazaSize - 0.6) / 2
            for i in 0..<4 {
                let cx = slot.x + (Float(i % 2) - 0.5) * cell
                let cz = slot.y + (Float(i / 2) - 0.5) * cell
                let cols = rng.int(4, 6)
                let depth = rng.int(4, 6)
                let floors = rng.int(3, 9)
                CityDistricts.genericBuilding(&b, center: SIMD2(cx, cz), cols: cols, depthCols: depth, floors: floors, base: CityLayout.plazaTop, material: CityMaterials.genericFacade(rng.int(0, 3)), rng: &rng)
            }
        }
    }

    private static func cityHall() -> SCNNode {
        var b = MeshBuilder()
        let base = CityLayout.plazaTop
        let facade = CityMaterials.cityHallFacade
        let roof = CityMaterials.genericRoof
        var rng = SeededRandom(seed: 77)

        b.addBox(center: SIMD3(0, base / 2, 0), size: SIMD3(10.6, base, 10.6), side: CityMaterials.concrete, top: CityMaterials.paving)
        for x: Float in [-3.3, 3.3] {
            b.addBox(center: SIMD3(x, base + 0.015, 3.0), size: SIMD3(2.6, 0.03, 2.6), side: CityMaterials.stone, top: CityMaterials.lawn)
            Props.tree(&b, at: SIMD3(x + (x > 0 ? 0.6 : -0.6), base + 0.03, 2.4), height: 2.0, rng: &rng)
            Props.tree(&b, at: SIMD3(x + (x > 0 ? 0.5 : -0.5), base + 0.03, 3.8), height: 1.7, rng: &rng)
        }

        // Wings and the taller central block.
        let wingHeight = 4 * CityLayout.floorHeight
        b.addBox(center: SIMD3(0, base + wingHeight / 2, -2.25), size: SIMD3(6, wingHeight, 3.5), side: facade, top: roof, vOrigin: base)
        let coreHeight = 5 * CityLayout.floorHeight
        b.addBox(center: SIMD3(0, base + coreHeight / 2, -1.9), size: SIMD3(3, coreHeight, 3.3), side: facade, top: roof, vOrigin: base)
        for z: Float in [-4.0, -0.5] {
            b.addBox(center: SIMD3(0, base + wingHeight + 0.05, z), size: SIMD3(6.04, 0.1, 0.06), side: CityMaterials.stone)
        }

        // Portico with columns and steps.
        for step in 0..<3 {
            let h = Float(step + 1) * 0.06
            b.addBox(center: SIMD3(0, base + h / 2, 0.55 - Float(step) * 0.12), size: SIMD3(3.6 - Float(step) * 0.2, h, 1.3 - Float(step) * 0.24), side: CityMaterials.stone, top: CityMaterials.stone)
        }
        let columnBase = base + 0.18
        for i in 0..<6 {
            let x = -1.25 + Float(i) * 0.5
            b.addCylinder(base: SIMD3(x, columnBase, 0.5), bottomRadius: 0.1, topRadius: 0.085, height: 1.95, segments: 10, side: CityMaterials.stone)
        }
        b.addBox(center: SIMD3(0, columnBase + 2.1, 0.2), size: SIMD3(3.2, 0.3, 1.0), side: CityMaterials.stone, top: CityMaterials.stone)
        b.withTransform(Transform3D.translation(SIMD3(0, columnBase + 2.25, 0.2))) { inner in
            for layer in 0..<4 {
                let w = 3.2 - Float(layer) * 0.75
                inner.addBox(center: SIMD3(0, 0.05 + Float(layer) * 0.09, 0), size: SIMD3(w, 0.09, 1.0), side: CityMaterials.stone, top: CityMaterials.stone)
            }
        }

        // Drum and copper dome.
        let roofY = base + coreHeight
        b.addCylinder(base: SIMD3(0, roofY, -1.9), bottomRadius: 1.05, topRadius: 1.05, height: 0.55, segments: 24, side: CityMaterials.stone)
        b.addSphere(center: SIMD3(0, roofY + 0.55, -1.9), radii: SIMD3(1.05, 1.0, 1.05), segments: 24, rings: 14, material: CityMaterials.copper, upperOnly: true)
        b.addCylinder(base: SIMD3(0, roofY + 1.5, -1.9), bottomRadius: 0.16, topRadius: 0.16, height: 0.35, segments: 10, side: CityMaterials.stone, cap: CityMaterials.copper)
        b.addSphere(center: SIMD3(0, roofY + 1.92, -1.9), radii: SIMD3(repeating: 0.09), segments: 8, rings: 6, material: CityMaterials.copper)

        // Fountain.
        b.addCylinder(base: SIMD3(0, base, 3.0), bottomRadius: 1.1, topRadius: 1.1, height: 0.22, segments: 24, side: CityMaterials.stone, cap: CityMaterials.stone)
        b.addCylinder(base: SIMD3(0, base, 3.0), bottomRadius: 0.95, topRadius: 0.95, height: 0.235, segments: 24, side: CityMaterials.water, cap: CityMaterials.water)
        b.addCylinder(base: SIMD3(0, base, 3.0), bottomRadius: 0.3, topRadius: 0.24, height: 0.45, segments: 12, side: CityMaterials.stone, cap: CityMaterials.stone)
        b.addCylinder(base: SIMD3(0, base + 0.45, 3.0), bottomRadius: 0.05, topRadius: 0.015, height: 0.55, segments: 8, side: CityMaterials.fountainJet)

        // Row of trees behind the hall.
        for i in 0..<5 {
            Props.tree(&b, at: SIMD3(-4 + Float(i) * 2, base, -4.7), height: 1.9, rng: &rng)
        }
        for x: Float in [-4.4, 4.4] {
            Props.bench(&b, at: SIMD3(x, base, 0.8), yaw: x > 0 ? -.pi / 2 : .pi / 2)
        }
        return b.makeNode(name: "cityHall", castsShadow: true)
    }

    // Low-detail city that continues into the haze around the playable area.
    private static func outskirts() -> SCNNode {
        var b = MeshBuilder()
        var rng = SeededRandom(seed: 9001)
        let step: Float = 6.5
        var gx: Float = -114
        while gx <= 114 {
            var gz: Float = -114
            while gz <= 114 {
                defer { gz += step }
                if abs(gx) < 40 && abs(gz) < 40 { continue }
                let cols = rng.int(6, 10)
                let depth = rng.int(6, 10)
                let center = SIMD2<Float>(gx + rng.range(-0.5, 0.5), gz + rng.range(-0.5, 0.5))
                let w = Float(cols) * CityLayout.bay, d = Float(depth) * CityLayout.bay
                let rect = Rect2(minX: center.x - w / 2, maxX: center.x + w / 2, minZ: center.y - d / 2, maxZ: center.y + d / 2)
                guard CityLayout.isFree(rect) else { continue }
                let distance = simd_length(center)
                if rng.chance(0.1) {
                    Props.tree(&b, at: SIMD3(center.x, 0, center.y), height: rng.range(1.8, 2.6), rng: &rng)
                    continue
                }
                var floors = distance < 70 ? rng.int(3, 11) : rng.int(2, 8)
                if rng.chance(0.06) { floors = rng.int(14, 24) }
                CityDistricts.genericBuilding(&b, center: center, cols: cols, depthCols: depth, floors: floors, base: 0, material: CityMaterials.genericFacade(rng.int(0, 3)), rng: &rng, detailed: distance < 60)
            }
            gx += step
        }
        return b.makeNode(name: "outskirts", castsShadow: true)
    }

    private static func train() -> SCNNode {
        var b = MeshBuilder()
        let body = CityMaterials.solid("trainBody", RGB(0.78, 0.79, 0.8), roughness: 0.35, metalness: 0.6)
        let stripe = CityMaterials.solid("trainStripe", RGB(0.2, 0.55, 0.32), roughness: 0.5)
        let roof = CityMaterials.solid("trainRoof", RGB(0.42, 0.43, 0.44), roughness: 0.6, metalness: 0.4)
        for car in 0..<4 {
            let z = Float(car) * 4.35
            b.addBox(center: SIMD3(0, 0.72, z), size: SIMD3(0.95, 0.8, 4.2), side: body, top: roof)
            b.addBox(center: SIMD3(0, 0.82, z), size: SIMD3(0.965, 0.22, 3.7), side: CityMaterials.carGlass)
            b.addBox(center: SIMD3(0, 0.57, z), size: SIMD3(0.965, 0.07, 4.2), side: stripe)
            b.addBox(center: SIMD3(0, 1.14, z), size: SIMD3(0.5, 0.06, 1.2), side: CityMaterials.equipment)
        }
        let node = b.makeNode(name: "train", castsShadow: true)
        node.categoryBitMask = CityLayout.dynamicMask
        node.simdPosition = SIMD3(CityLayout.railX, 0, -160)
        node.runAction(.repeatForever(.sequence([
            .move(to: SCNVector3(CityLayout.railX, 0, 150), duration: 26),
            .wait(duration: 8),
            .move(to: SCNVector3(CityLayout.railX, 0, -160), duration: 26),
            .wait(duration: 8)
        ])))
        return node
    }
}

// MARK: - Districts (rebuilt when the receipt data changes)

@MainActor
enum CityDistricts {
    static func build(city: CityModel) -> (node: SCNNode, districts: [ExpenseCategory: DistrictInfo]) {
        let layer = SCNNode()
        layer.name = "cityLayer"
        var infos: [ExpenseCategory: DistrictInfo] = [:]
        var vacant = MeshBuilder()

        for category in ExpenseCategory.allCases {
            guard let slot = CityLayout.slots[category] else { continue }
            if let building = city.buildings.first(where: { $0.category == category }) {
                let district = makeDistrict(building)
                district.node.simdPosition = SIMD3(slot.x, 0, slot.y)
                layer.addChildNode(district.node)
                infos[category] = district
            } else {
                vacantLot(&vacant, at: slot, seed: UInt64(category.stableIndex))
            }
        }
        if !vacant.isEmpty {
            layer.addChildNode(vacant.makeNode(name: "vacant", castsShadow: true))
        }

        let vehicleCount = max(4, min(14, city.buildings.reduce(0) { $0 + $1.relatedCount } + 4))
        layer.addChildNode(vehicles(count: vehicleCount))
        layer.addChildNode(pedestrians(count: max(10, min(40, city.population / 7))))
        return (layer, infos)
    }

    // MARK: District

    private enum EmptyCell {
        case parking
        case green
        case terrace
        case field
    }

    private static func makeDistrict(_ building: BuildingModel) -> DistrictInfo {
        let category = building.category
        let look = category.look
        var rng = SeededRandom(seed: UInt64(category.stableIndex * 7919 + 17))
        var b = MeshBuilder()
        let size = CityLayout.plazaSize
        let base = CityLayout.plazaTop

        b.addBox(center: SIMD3(0, base / 2, 0), size: SIMD3(size, base, size), side: CityMaterials.concrete, top: CityMaterials.paving)
        let accent = CityMaterials.accent(for: category)
        let inset = size / 2 - 0.2
        for sign: Float in [-1, 1] {
            b.addBox(center: SIMD3(0, base + 0.004, sign * inset), size: SIMD3(size - 0.24, 0.008, 0.14), side: accent)
            b.addBox(center: SIMD3(sign * inset, base + 0.004, 0), size: SIMD3(0.14, 0.008, size - 0.24), side: accent)
        }

        let count = max(2, min(7, building.level + (building.relatedCount + 1) / 2))
        let grid = count <= 4 ? 2 : 3
        let cellSize = (size - 0.6) / Float(grid)
        let order: [Int] = grid == 2 ? [0, 3, 1, 2] : [4, 1, 3, 5, 7, 0, 2, 6, 8]
        var topY = base
        var emptyIndex = 0

        for (slotIndex, cell) in order.enumerated() {
            let cx = (Float(cell % grid) - Float(grid - 1) / 2) * cellSize
            let cz = (Float(cell / grid) - Float(grid - 1) / 2) * cellSize
            let center = SIMD2<Float>(cx, cz)
            if slotIndex < count {
                let isMain = slotIndex == 0
                let level = Float(building.level)
                let raw = isMain ? (3 + level * 2.2) : (2 + level * 1.3 + rng.range(0, 2))
                let floors = max(2, min(18, Int((raw * look.height).rounded())))
                let top = addBuilding(&b, category: category, center: center, cellSize: cellSize, floors: floors, isMain: isMain, rng: &rng)
                topY = max(topY, top)
            } else {
                let kind: EmptyCell
                if emptyIndex == 0 && category == .cafe {
                    kind = .terrace
                } else if emptyIndex == 0 && category == .education {
                    kind = .field
                } else {
                    kind = emptyIndex % 2 == 0 ? .parking : .green
                }
                addEmptyCell(&b, kind: kind, category: category, center: center, cellSize: cellSize, rng: &rng)
                emptyIndex += 1
            }
        }

        let node = b.makeNode(name: category.rawValue, castsShadow: true)
        return DistrictInfo(node: node, topY: topY)
    }

    /// Returns the roof height.
    private static func addBuilding(_ b: inout MeshBuilder, category: ExpenseCategory, center: SIMD2<Float>, cellSize: Float, floors: Int, isMain: Bool, rng: inout SeededRandom) -> Float {
        let look = category.look
        let bay = CityLayout.bay
        let floorHeight = CityLayout.floorHeight
        let base = CityLayout.plazaTop
        let maxCols = max(2, Int((cellSize - 0.5) / bay))
        let cols = max(2, maxCols - (isMain ? 0 : rng.int(0, 1)))
        let depthCols = max(2, maxCols - rng.int(0, 1))
        let w = Float(cols) * bay, d = Float(depthCols) * bay
        let x0 = CityLayout.snap(center.x - w / 2), z0 = CityLayout.snap(center.y - d / 2)
        let x1 = x0 + w, z1 = z0 + d
        let xc = (x0 + x1) / 2, zc = (z0 + z1) / 2
        let facade = CityMaterials.facade(for: category)
        let roof = CityMaterials.roof(for: category)
        let parapet = CityMaterials.parapet(for: category)

        var roofRect = Rect2(minX: x0, maxX: x1, minZ: z0, maxZ: z1)
        var top: Float
        if floors >= 10 && cols >= 4 && depthCols >= 4 {
            let lower = Int(Float(floors) * 0.6)
            let lowerHeight = Float(lower) * floorHeight
            let upperHeight = Float(floors - lower) * floorHeight
            b.addBox(center: SIMD3(xc, base + lowerHeight / 2, zc), size: SIMD3(w, lowerHeight, d), side: facade, top: roof, vOrigin: base)
            addParapet(&b, rect: roofRect, y: base + lowerHeight, material: parapet)
            roofRect = Rect2(minX: x0 + bay, maxX: x1 - bay, minZ: z0 + bay, maxZ: z1 - bay)
            b.addBox(center: SIMD3(xc, base + lowerHeight + upperHeight / 2, zc), size: SIMD3(w - 2 * bay, upperHeight, d - 2 * bay), side: facade, top: roof, vOrigin: base)
            top = base + lowerHeight + upperHeight
        } else {
            let height = Float(floors) * floorHeight
            b.addBox(center: SIMD3(xc, base + height / 2, zc), size: SIMD3(w, height, d), side: facade, top: roof, vOrigin: base)
            top = base + height
        }
        addParapet(&b, rect: roofRect, y: top, material: parapet)

        if look.storefront {
            b.addBox(center: SIMD3(xc, base + floorHeight / 2, zc), size: SIMD3(w + 0.06, floorHeight, d + 0.06), side: CityMaterials.storefront(for: category), top: parapet, vOrigin: base)
            b.withTransform(Transform3D.translation(SIMD3(xc, base + floorHeight - 0.06, z1 + 0.2)) * Transform3D.rotationX(0.38)) { inner in
                inner.addBox(center: .zero, size: SIMD3(w * 0.86, 0.03, 0.36), side: CityMaterials.awning(for: category), bottom: true)
            }
        }

        // Rooftop equipment.
        let units = rng.int(1, 3)
        for _ in 0..<units {
            let ux = rng.range(roofRect.minX + 0.3, max(roofRect.minX + 0.31, roofRect.maxX - 0.3))
            let uz = rng.range(roofRect.minZ + 0.3, max(roofRect.minZ + 0.31, roofRect.maxZ - 0.3))
            b.addBox(center: SIMD3(ux, top + 0.08, uz), size: SIMD3(0.28, 0.16, 0.22), side: CityMaterials.equipment)
        }
        if (look.facade == .punched || look.facade == .apartment) && rng.chance(0.5) {
            b.addCylinder(base: SIMD3(roofRect.minX + 0.35, top, roofRect.maxZ - 0.35), bottomRadius: 0.17, topRadius: 0.17, height: 0.3, segments: 10, side: CityMaterials.equipment, cap: CityMaterials.equipment)
        }

        guard isMain else { return top }
        switch category {
        case .medical:
            let y = top - 0.7
            b.addBox(center: SIMD3(xc, y, z1 + 0.02), size: SIMD3(0.6, 0.6, 0.04), side: CityMaterials.solid("signWhite", .gray(0.92), roughness: 0.4))
            let cross = CityMaterials.solid("medicalCross", category.rgb, roughness: 0.4, emission: category.rgb.scaled(0.5))
            b.addBox(center: SIMD3(xc, y, z1 + 0.045), size: SIMD3(0.42, 0.13, 0.02), side: cross)
            b.addBox(center: SIMD3(xc, y, z1 + 0.045), size: SIMD3(0.13, 0.42, 0.02), side: cross)
        case .subscription:
            b.addCylinder(base: SIMD3(xc, top, zc), bottomRadius: 0.07, topRadius: 0.025, height: 3.2, segments: 6, side: CityMaterials.steel)
            for (height, angle) in [(Float(1.2), Float(0.6)), (Float(2.0), Float(-0.9))] {
                b.withTransform(Transform3D.translation(SIMD3(xc, top + height, zc)) * Transform3D.rotationY(angle) * Transform3D.rotationX(.pi / 2)) { inner in
                    inner.addCylinder(base: SIMD3(0, 0.1, 0), bottomRadius: 0.24, topRadius: 0.2, height: 0.05, segments: 12, side: CityMaterials.equipment, cap: CityMaterials.equipment)
                }
            }
            b.addSphere(center: SIMD3(xc, top + 3.25, zc), radii: SIMD3(repeating: 0.07), segments: 6, rings: 4, material: CityMaterials.solid("beacon", RGB(0.8, 0.1, 0.08), roughness: 0.3, emission: RGB(0.9, 0.1, 0.05)))
        case .entertainment:
            b.addBox(center: SIMD3(xc, top - 0.9, z1 + 0.03), size: SIMD3(w * 0.78, 1.1, 0.05), side: CityMaterials.screen)
        case .travel, .transport:
            b.addBox(center: SIMD3(xc, top + 0.25, zc), size: SIMD3(min(1.2, w * 0.5), 0.5, min(1.0, d * 0.5)), side: CityMaterials.equipment, top: CityMaterials.genericRoof)
        default:
            break
        }
        return top
    }

    private static func addParapet(_ b: inout MeshBuilder, rect: Rect2, y: Float, material: SCNMaterial) {
        let h: Float = 0.1, t: Float = 0.05
        let w = rect.maxX - rect.minX, d = rect.maxZ - rect.minZ
        let cx = (rect.minX + rect.maxX) / 2, cz = (rect.minZ + rect.maxZ) / 2
        b.addBox(center: SIMD3(cx, y + h / 2, rect.minZ + t / 2), size: SIMD3(w, h, t), side: material)
        b.addBox(center: SIMD3(cx, y + h / 2, rect.maxZ - t / 2), size: SIMD3(w, h, t), side: material)
        b.addBox(center: SIMD3(rect.minX + t / 2, y + h / 2, cz), size: SIMD3(t, h, d - 2 * t), side: material)
        b.addBox(center: SIMD3(rect.maxX - t / 2, y + h / 2, cz), size: SIMD3(t, h, d - 2 * t), side: material)
    }

    private static func addEmptyCell(_ b: inout MeshBuilder, kind: EmptyCell, category: ExpenseCategory, center: SIMD2<Float>, cellSize: Float, rng: inout SeededRandom) {
        let base = CityLayout.plazaTop
        let size = cellSize - 0.3
        switch kind {
        case .parking:
            b.addBox(center: SIMD3(center.x, base + 0.005, center.y), size: SIMD3(size, 0.01, size), side: CityMaterials.asphalt, top: CityMaterials.asphalt)
            let stall: Float = 0.62
            let stalls = max(1, Int((size - 0.2) / stall))
            let startX = center.x - Float(stalls) * stall / 2
            for k in 0...stalls {
                b.addBox(center: SIMD3(startX + Float(k) * stall, base + 0.012, center.y), size: SIMD3(0.03, 0.004, 1.2), side: CityMaterials.marking)
            }
            for k in 0..<stalls where rng.chance(0.65) {
                let x = startX + (Float(k) + 0.5) * stall
                b.withTransform(Transform3D.translation(SIMD3(x, base + 0.01, center.y)) * Transform3D.rotationY(.pi / 2)) { inner in
                    let color = rng.int(0, Props.carColors.count - 1)
                    Props.car(&inner, kind: rng.chance(0.25) ? .van : .sedan, paint: CityMaterials.carPaint(Props.carColors[color], key: color))
                }
            }
        case .green:
            b.addBox(center: SIMD3(center.x, base + 0.015, center.y), size: SIMD3(size, 0.03, size), side: CityMaterials.stone, top: CityMaterials.lawn)
            Props.tree(&b, at: SIMD3(center.x - size * 0.2, base + 0.03, center.y - size * 0.15), height: rng.range(1.7, 2.2), rng: &rng)
            if size > 2 {
                Props.tree(&b, at: SIMD3(center.x + size * 0.22, base + 0.03, center.y + size * 0.2), height: rng.range(1.5, 2), rng: &rng)
            }
            Props.bench(&b, at: SIMD3(center.x + 0.2, base + 0.03, center.y - size * 0.32), yaw: 0)
        case .terrace:
            let white = CityMaterials.solid("parasolWhite", .gray(0.93), roughness: 0.7)
            for i in 0..<4 {
                let px = center.x + (Float(i % 2) - 0.5) * size * 0.5
                let pz = center.y + (Float(i / 2) - 0.5) * size * 0.5
                b.addCylinder(base: SIMD3(px, base, pz), bottomRadius: 0.11, topRadius: 0.11, height: 0.16, segments: 10, side: white, cap: white)
                b.addCylinder(base: SIMD3(px, base, pz), bottomRadius: 0.012, topRadius: 0.012, height: 0.5, segments: 4, side: CityMaterials.metal)
                b.addCylinder(base: SIMD3(px, base + 0.44, pz), bottomRadius: 0.34, topRadius: 0.0, height: 0.12, segments: 10, side: i % 2 == 0 ? CityMaterials.awning(for: category) : white)
            }
        case .field:
            b.addBox(center: SIMD3(center.x, base + 0.005, center.y), size: SIMD3(size, 0.01, size), side: CityMaterials.dirt, top: CityMaterials.dirt)
            let inner = size - 0.4
            for sign: Float in [-1, 1] {
                b.addBox(center: SIMD3(center.x, base + 0.012, center.y + sign * inner / 2), size: SIMD3(inner, 0.004, 0.04), side: CityMaterials.marking)
                b.addBox(center: SIMD3(center.x + sign * inner / 2, base + 0.012, center.y), size: SIMD3(0.04, 0.004, inner), side: CityMaterials.marking)
            }
            b.addBox(center: SIMD3(center.x, base + 0.012, center.y), size: SIMD3(inner, 0.004, 0.04), side: CityMaterials.marking)
        }
    }

    private static func vacantLot(_ b: inout MeshBuilder, at slot: SIMD2<Float>, seed: UInt64) {
        var rng = SeededRandom(seed: seed &* 131 &+ 5)
        let size = CityLayout.plazaSize - 0.6
        b.addBox(center: SIMD3(slot.x, 0.02, slot.y), size: SIMD3(size, 0.04, size), side: CityMaterials.dirt, top: CityMaterials.dirt)
        for _ in 0..<3 {
            let p = SIMD2<Float>(slot.x + rng.range(-size / 2 + 0.6, size / 2 - 0.6), slot.y + rng.range(-size / 2 + 0.6, size / 2 - 0.6))
            b.addBox(center: SIMD3(p.x, 0.045, p.y), size: SIMD3(rng.range(0.8, 1.6), 0.01, rng.range(0.8, 1.6)), side: CityMaterials.lawn, top: CityMaterials.lawn)
        }
        Props.tree(&b, at: SIMD3(slot.x - size / 2 + 0.6, 0.04, slot.y + size / 2 - 0.7), height: rng.range(1.5, 2), rng: &rng)
        Props.tree(&b, at: SIMD3(slot.x + size / 2 - 0.7, 0.04, slot.y - size / 2 + 0.6), height: rng.range(1.4, 1.9), rng: &rng)
        // Small "planned site" signboard.
        b.addBox(center: SIMD3(slot.x, 0.3, slot.y + size / 2 - 0.3), size: SIMD3(0.04, 0.5, 0.04), side: CityMaterials.metal)
        b.addBox(center: SIMD3(slot.x, 0.55, slot.y + size / 2 - 0.28), size: SIMD3(0.7, 0.35, 0.03), side: CityMaterials.solid("signWhite", .gray(0.92), roughness: 0.4))
    }

    /// Plain building used for the outskirts and neutral blocks.
    static func genericBuilding(_ b: inout MeshBuilder, center: SIMD2<Float>, cols: Int, depthCols: Int, floors: Int, base: Float, material: SCNMaterial, rng: inout SeededRandom, detailed: Bool = true) {
        let w = Float(cols) * CityLayout.bay, d = Float(depthCols) * CityLayout.bay
        let x0 = CityLayout.snap(center.x - w / 2), z0 = CityLayout.snap(center.y - d / 2)
        let height = Float(floors) * CityLayout.floorHeight
        b.addBox(center: SIMD3(x0 + w / 2, base + height / 2, z0 + d / 2), size: SIMD3(w, height, d), side: material, top: CityMaterials.genericRoof, vOrigin: base)
        guard detailed else { return }
        if rng.chance(0.6) {
            b.addBox(center: SIMD3(x0 + w * rng.range(0.25, 0.75), base + height + 0.09, z0 + d * rng.range(0.25, 0.75)), size: SIMD3(0.5, 0.18, 0.4), side: CityMaterials.equipment)
        }
    }

    // MARK: Selection

    static func highlight(for category: ExpenseCategory, topY: Float) -> SCNNode {
        let node = SCNNode()
        node.name = "highlight"
        let color = category.uiColor
        let glow = SCNMaterial()
        glow.lightingModel = .constant
        glow.diffuse.contents = color
        glow.emission.contents = color

        let border = SCNNode()
        let outer = CityLayout.plazaSize / 2 + 0.25
        for sign: Float in [-1, 1] {
            let horizontal = SCNBox(width: CGFloat(outer * 2 + 0.16), height: 0.06, length: 0.16, chamferRadius: 0.02)
            horizontal.materials = [glow]
            let h = SCNNode(geometry: horizontal)
            h.simdPosition = SIMD3(0, 0.2, sign * outer)
            border.addChildNode(h)
            let vertical = SCNBox(width: 0.16, height: 0.06, length: CGFloat(outer * 2 + 0.16), chamferRadius: 0.02)
            vertical.materials = [glow]
            let v = SCNNode(geometry: vertical)
            v.simdPosition = SIMD3(sign * outer, 0.2, 0)
            border.addChildNode(v)
        }
        border.castsShadow = false
        border.runAction(.repeatForever(.sequence([.fadeOpacity(to: 0.35, duration: 0.9), .fadeOpacity(to: 1, duration: 0.9)])))
        node.addChildNode(border)

        let pin = SCNNode()
        let cone = SCNCone(topRadius: 0.32, bottomRadius: 0, height: 0.75)
        cone.materials = [glow]
        let coneNode = SCNNode(geometry: cone)
        coneNode.simdPosition = SIMD3(0, 0.375, 0)
        pin.addChildNode(coneNode)
        let ball = SCNSphere(radius: 0.34)
        ball.segmentCount = 20
        ball.materials = [glow]
        let ballNode = SCNNode(geometry: ball)
        ballNode.simdPosition = SIMD3(0, 0.95, 0)
        pin.addChildNode(ballNode)
        pin.simdPosition = SIMD3(0, topY + 0.8, 0)
        let bob = SCNAction.sequence([.moveBy(x: 0, y: 0.35, z: 0, duration: 1.1), .moveBy(x: 0, y: -0.35, z: 0, duration: 1.1)])
        bob.timingMode = .easeInEaseOut
        pin.runAction(.repeatForever(bob))
        node.addChildNode(pin)
        return node
    }

    // MARK: Traffic

    private static func vehicles(count: Int) -> SCNNode {
        let group = SCNNode()
        group.name = "vehicles"
        let routes = CityLayout.vehicleLoops.map { RoutePath(loop: $0, laneOffset: 0.95, y: CityLayout.roadTop) }
        let speed: Float = 3.4
        for index in 0..<count {
            let route = routes[index % routes.count]
            let lap = index / routes.count
            let kind: Props.CarKind = index % 5 == 3 ? .van : .sedan
            let node = SCNNode(geometry: Props.carGeometry(kind: kind, colorIndex: index * 3 + 1))
            node.categoryBitMask = CityLayout.dynamicMask
            node.castsShadow = true
            let offset = route.total * (Float(lap) * 0.37 + Float(index % routes.count) * 0.13)
            node.simdPosition = route.position(at: offset)
            node.runAction(.repeatForever(.customAction(duration: TimeInterval(route.total / speed)) { node, elapsed in
                let d = Float(elapsed) * speed + offset
                let position = route.position(at: d)
                let heading = route.position(at: d + 0.7) - route.position(at: d - 0.7)
                node.simdPosition = position
                node.simdEulerAngles = SIMD3(0, atan2(-heading.z, heading.x), 0)
            }))
            group.addChildNode(node)
        }
        return group
    }

    private static func pedestrians(count: Int) -> SCNNode {
        let group = SCNNode()
        group.name = "pedestrians"
        var rng = SeededRandom(seed: UInt64(count) &* 97 &+ 3)
        // Sidewalk lines near the center: (road, offset from centerline, range along road).
        var walks: [(Road, Float, Float, Float)] = []
        for road in CityLayout.roads {
            let offset = road.width / 2 + 0.45
            if road.width >= 4 {
                let lo: Float = road.from > 0 ? 11 : -38
                let hi: Float = road.from > 0 ? 38 : -11
                walks.append((road, offset, lo, hi))
                walks.append((road, -offset, lo, hi))
            } else if road.width == 3.4 {
                walks.append((road, offset, -36, 36))
                walks.append((road, -offset, -36, 36))
            } else if road.width == 3.6 {
                walks.append((road, road.line > 0 ? offset : -offset, -9.5, 9.5))
            }
        }

        for index in 0..<count {
            let start: SIMD3<Float>
            let end: SIMD3<Float>
            if index % 6 == 5 {
                // Visitors strolling in front of the city hall.
                start = SIMD3(rng.range(-4.6, 4.6), CityLayout.plazaTop, rng.range(1.4, 4.8))
                end = SIMD3(rng.range(-4.6, 4.6), CityLayout.plazaTop, rng.range(1.4, 4.8))
            } else {
                let walk = walks[rng.int(0, walks.count - 1)]
                let length = rng.range(3, 8)
                let t0 = rng.range(walk.2, max(walk.2 + 0.1, walk.3 - length))
                let a = walk.0.point(t0, offset: walk.1)
                let c = walk.0.point(min(walk.3, t0 + length), offset: walk.1)
                start = SIMD3(a.x, CityLayout.sidewalkTop, a.y)
                end = SIMD3(c.x, CityLayout.sidewalkTop, c.y)
            }

            let node = SCNNode()
            node.categoryBitMask = CityLayout.dynamicMask
            let body = SCNNode(geometry: Props.personGeometry(index))
            body.categoryBitMask = CityLayout.dynamicMask
            node.addChildNode(body)
            node.simdPosition = start

            let delta = end - start
            let distance = max(simd_length(delta), 0.5)
            let walkTime = TimeInterval(distance / rng.range(0.45, 0.65))
            let forward = CGFloat(atan2(delta.x, delta.z))
            let backward = CGFloat(atan2(-delta.x, -delta.z))
            node.simdEulerAngles = SIMD3(0, Float(forward), 0)
            node.runAction(.repeatForever(.sequence([
                .rotateTo(x: 0, y: forward, z: 0, duration: 0.25, usesShortestUnitArc: true),
                .move(to: SCNVector3(end), duration: walkTime),
                .wait(duration: TimeInterval(rng.range(0.2, 2.5))),
                .rotateTo(x: 0, y: backward, z: 0, duration: 0.25, usesShortestUnitArc: true),
                .move(to: SCNVector3(start), duration: walkTime),
                .wait(duration: TimeInterval(rng.range(0.2, 2.5)))
            ])))
            let step = SCNAction.sequence([.moveBy(x: 0, y: 0.018, z: 0, duration: 0.2), .moveBy(x: 0, y: -0.018, z: 0, duration: 0.2)])
            body.runAction(.repeatForever(step))
            group.addChildNode(node)
        }
        return group
    }
}
