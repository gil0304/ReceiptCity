import SwiftUI
import SceneKit

struct CitySceneView: UIViewRepresentable {
    var city: CityModel
    var selectedCategory: ExpenseCategory?
    var cameraZoom: CGFloat
    var onSelect: (ExpenseCategory) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = UIColor(red: 0.82, green: 0.93, blue: 0.94, alpha: 1)
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = true
        view.defaultCameraController.maximumVerticalAngle = 65
        view.defaultCameraController.minimumVerticalAngle = 25
        view.defaultCameraController.inertiaEnabled = true

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        context.coordinator.sceneView = view
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.onSelect = onSelect
        context.coordinator.sceneView = view
        view.scene = CitySceneFactory.makeScene(city: city, selectedCategory: selectedCategory, cameraZoom: cameraZoom)
    }

    @MainActor final class Coordinator: NSObject {
        weak var sceneView: SCNView?
        var onSelect: (ExpenseCategory) -> Void

        init(onSelect: @escaping (ExpenseCategory) -> Void) {
            self.onSelect = onSelect
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = sceneView else { return }
            let location = gesture.location(in: view)
            for result in view.hitTest(location, options: [:]) {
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

private enum CitySceneFactory {
    static func makeScene(city: CityModel, selectedCategory: ExpenseCategory?, cameraZoom: CGFloat) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = UIColor(red: 0.82, green: 0.93, blue: 0.94, alpha: 1)

        addCamera(scene, zoom: cameraZoom)
        addLights(scene)
        addGround(scene)
        addRoads(scene)
        addCityHall(scene)
        addParks(scene, city: city)
        addBuildings(scene, city: city, selectedCategory: selectedCategory)
        addVehicles(scene, count: max(4, min(14, city.buildings.reduce(0) { $0 + $1.relatedCount } + 4)))
        addCitizens(scene, count: max(10, min(40, city.population / 7)))

        return scene
    }

    private static func addCamera(_ scene: SCNScene, zoom: CGFloat) {
        let camera = SCNCamera()
        camera.fieldOfView = 43
        camera.zFar = 220
        let node = SCNNode()
        node.camera = camera
        let clampedZoom = Float(max(0.65, min(1.6, zoom)))
        let distanceScale = 1 / clampedZoom
        node.position = SCNVector3(44 * distanceScale, 35 * distanceScale, 48 * distanceScale)
        node.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(node)
    }

    private static func addLights(_ scene: SCNScene) {
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.color = UIColor(white: 0.88, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        let sun = SCNLight()
        sun.type = .directional
        sun.intensity = 920
        sun.castsShadow = true
        sun.shadowMode = .deferred
        sun.shadowColor = UIColor.black.withAlphaComponent(0.16)
        sun.shadowRadius = 18
        sun.shadowSampleCount = 24
        let sunNode = SCNNode()
        sunNode.light = sun
        sunNode.position = SCNVector3(-26, 42, 30)
        sunNode.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(sunNode)

        let fill = SCNLight()
        fill.type = .directional
        fill.intensity = 360
        fill.castsShadow = false
        let fillNode = SCNNode()
        fillNode.light = fill
        fillNode.position = SCNVector3(30, 22, -24)
        fillNode.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(fillNode)
    }

    private static func addGround(_ scene: SCNScene) {
        let ground = SCNFloor()
        ground.reflectivity = 0
        ground.firstMaterial?.diffuse.contents = UIColor(red: 0.80, green: 0.88, blue: 0.76, alpha: 1)
        let node = SCNNode(geometry: ground)
        scene.rootNode.addChildNode(node)

        let river = box(width: 8, height: 0.05, length: 82, color: UIColor(red: 0.48, green: 0.74, blue: 0.82, alpha: 0.75))
        river.position = SCNVector3(-31, 0.03, 4)
        river.eulerAngles.y = -0.22
        scene.rootNode.addChildNode(river)
    }

    private static func addRoads(_ scene: SCNScene) {
        let roadColor = UIColor(red: 0.32, green: 0.38, blue: 0.36, alpha: 1)
        let segments: [(Float, Float, Float, Float)] = [
            (27, 4.8, -23.5, 0), (27, 4.8, 23.5, 0),
            (4.8, 27, 0, -23.5), (4.8, 27, 0, 23.5),
            (21, 3.6, 0, -8.2), (21, 3.6, 0, 8.2),
            (3.6, 21, -8.2, 0), (3.6, 21, 8.2, 0),
            (26, 3.4, -23.5, 22), (26, 3.4, 23.5, 22),
            (3.4, 52, 23, 0), (25, 2.8, -23.5, -22)
        ]

        for segment in segments {
            let node = box(width: segment.0, height: 0.12, length: segment.1, color: roadColor)
            node.position = SCNVector3(segment.2, 0.08, segment.3)
            scene.rootNode.addChildNode(node)
        }

        for value in stride(from: Float(-32), through: 32, by: 7) where abs(value) >= 8 {
            let horizontal = box(width: 2.8, height: 0.04, length: 0.12, color: UIColor(red: 0.93, green: 0.88, blue: 0.62, alpha: 1))
            horizontal.position = SCNVector3(value, 0.18, 0)
            scene.rootNode.addChildNode(horizontal)
            let vertical = box(width: 0.12, height: 0.04, length: 2.8, color: UIColor(red: 0.93, green: 0.88, blue: 0.62, alpha: 1))
            vertical.position = SCNVector3(0, 0.18, value)
            scene.rootNode.addChildNode(vertical)
        }

        let railColor = UIColor(red: 0.08, green: 0.12, blue: 0.13, alpha: 1)
        for x in [29.1, 31.3] {
            let rail = box(width: 0.18, height: 0.16, length: 52, color: railColor)
            rail.position = SCNVector3(Float(x), 0.25, -2)
            scene.rootNode.addChildNode(rail)
        }
    }

    private static func addCityHall(_ scene: SCNScene) {
        let plaza = box(width: 9.8, height: 0.16, length: 8.6, color: UIColor(red: 0.84, green: 0.82, blue: 0.76, alpha: 1))
        plaza.position = SCNVector3(0, 0.08, 0)
        scene.rootNode.addChildNode(plaza)

        let base = box(width: 5.4, height: 3.6, length: 4.7, color: UIColor(red: 0.84, green: 0.87, blue: 0.83, alpha: 1))
        base.position = SCNVector3(0, 1.95, 0)
        scene.rootNode.addChildNode(base)

        for x in stride(from: -1.6, through: 1.6, by: 0.8) {
            let column = cylinder(radius: 0.14, height: 2.4, color: .white)
            column.position = SCNVector3(Float(x), 1.36, -2.45)
            scene.rootNode.addChildNode(column)
        }

        let dome = SCNSphere(radius: 1.45)
        dome.segmentCount = 32
        dome.firstMaterial?.diffuse.contents = UIColor(red: 0.42, green: 0.55, blue: 0.50, alpha: 1)
        let domeNode = SCNNode(geometry: dome)
        domeNode.scale.y = 0.45
        domeNode.position = SCNVector3(0, 4.0, 0)
        scene.rootNode.addChildNode(domeNode)
    }

    private static func addBuildings(_ scene: SCNScene, city: CityModel, selectedCategory: ExpenseCategory?) {
        for (index, building) in city.buildings.enumerated() {
            let district = SCNNode()
            district.name = building.category.rawValue
            district.position = districtCenter(for: building.category)

            let footprint = Float(4.8 + Double(building.level) * 0.5)
            let plaza = box(width: footprint + 2.1, height: 0.16, length: footprint + 2.1, color: UIColor(red: 0.85, green: 0.83, blue: 0.78, alpha: 1))
            plaza.position.y = 0.08
            district.addChildNode(plaza)

            let count = max(2, min(7, building.level + (building.relatedCount + 1) / 2))
            for i in 0..<count {
                let offset = districtOffset(index: i, count: count)
                let height = Float(2.2 + Double(building.level) * 0.9 + Double(i % 4) * 0.52)
                let width = Float(1.55 + Double((i + building.level) % 3) * 0.42)
                let length = Float(1.45 + Double((i + index) % 3) * 0.38)
                let node = categoryBuilding(category: building.category, width: width, height: height, length: length, selected: selectedCategory == building.category && i == 0)
                node.position = SCNVector3(offset.x, height / 2 + 0.16, offset.z)
                node.eulerAngles.y = Float((Double(i % 4) - 1.5) * 0.08)
                district.addChildNode(node)
            }

            if selectedCategory == building.category {
                let ring = SCNTorus(ringRadius: CGFloat(footprint * 0.7), pipeRadius: 0.08)
                ring.firstMaterial?.diffuse.contents = building.category.uiColor
                ring.firstMaterial?.emission.contents = building.category.uiColor
                let ringNode = SCNNode(geometry: ring)
                ringNode.eulerAngles.x = .pi / 2
                ringNode.position.y = 0.26
                district.addChildNode(ringNode)
            }

            scene.rootNode.addChildNode(district)
        }
    }

    private static func addParks(_ scene: SCNScene, city: CityModel) {
        let park = box(width: 12, height: 0.12, length: 8, color: UIColor(red: 0.58, green: 0.72, blue: 0.50, alpha: 1))
        park.position = SCNVector3(-22, 0.1, 22)
        scene.rootNode.addChildNode(park)

        let count = 24 + city.buildings.count * 3
        for i in 0..<count {
            let angle = Double(i) * 2.399
            let radius = 8 + Double(i % 7) * 3.2
            let x = cos(angle) * radius - 8
            let z = sin(angle) * radius + 6
            if abs(x) < 5 || abs(z) < 5 { continue }
            let tree = treeNode(variant: i)
            tree.position = SCNVector3(Float(x), 0.08, Float(z))
            scene.rootNode.addChildNode(tree)
        }
    }

    private static func addVehicles(_ scene: SCNScene, count: Int) {
        let routes = vehicleRoutes()
        for index in 0..<count {
            let vehicle = vehicleNode(color: [UIColor.systemRed, UIColor.systemYellow, UIColor.systemBlue, UIColor.systemGreen][index % 4])
            let route = routes[index % routes.count]
            vehicle.position = route[0]
            scene.rootNode.addChildNode(vehicle)
            vehicle.runAction(.repeatForever(routeAction(route: route, duration: 18 - Double(index % 5) * 1.7, phase: Double(index) / Double(count))))
        }
    }

    private static func addCitizens(_ scene: SCNScene, count: Int) {
        for index in 0..<count {
            let citizen = citizenNode(index: index)
            let x = Float((index * 9) % 54) - 27
            let z = Float((index * 13) % 50) - 25
            citizen.position = SCNVector3(abs(x) < 5 ? (x < 0 ? -5.8 : 5.8) : x, 0.16, abs(z) < 5 ? (z < 0 ? -5.8 : 5.8) : z)
            scene.rootNode.addChildNode(citizen)
            citizen.runAction(.repeatForever(.sequence([
                .moveBy(x: 0.6, y: 0.04, z: -0.4, duration: 1.4),
                .moveBy(x: -0.6, y: -0.04, z: 0.4, duration: 1.4)
            ])))
        }
    }

    private static func categoryBuilding(category: ExpenseCategory, width: Float, height: Float, length: Float, selected: Bool) -> SCNNode {
        let group = SCNNode()
        group.name = category.rawValue
        let base = box(width: width, height: height, length: length, color: category.uiColor.withAlphaComponent(0.78))
        group.addChildNode(base)

        let roof = box(width: width + 0.24, height: 0.32, length: length + 0.24, color: category.uiColor)
        roof.position.y = height / 2 + 0.18
        group.addChildNode(roof)

        addWindows(to: group, width: width, height: height, length: length)

        if selected {
            let outline = box(width: width + 0.3, height: height + 0.3, length: length + 0.3, color: category.uiColor.withAlphaComponent(0.18))
            outline.geometry?.firstMaterial?.fillMode = .lines
            group.addChildNode(outline)
        }

        if category == .subscription {
            let mast = cylinder(radius: 0.08, height: CGFloat(height + 2.8), color: UIColor(red: 0.15, green: 0.20, blue: 0.22, alpha: 1))
            mast.position.y = 1.5
            group.addChildNode(mast)
        }
        if category == .medical {
            let crossA = box(width: 0.8, height: 0.16, length: 0.08, color: .white)
            let crossB = box(width: 0.16, height: 0.8, length: 0.08, color: .white)
            crossA.position = SCNVector3(0, height * 0.1, length / 2 + 0.05)
            crossB.position = crossA.position
            group.addChildNode(crossA)
            group.addChildNode(crossB)
        }

        return group
    }

    private static func addWindows(to group: SCNNode, width: Float, height: Float, length: Float) {
        let rows = max(1, Int(height / 0.9))
        let cols = max(1, Int(width / 0.55))
        for row in 0..<rows {
            for col in 0..<cols where (row + col) % 3 != 0 {
                let window = box(width: 0.22, height: 0.28, length: 0.03, color: UIColor(red: 0.90, green: 0.96, blue: 0.98, alpha: 1))
                window.position = SCNVector3(-width / 2 + 0.42 + Float(col) * 0.5, -height / 2 + 0.65 + Float(row) * 0.68, length / 2 + 0.03)
                group.addChildNode(window)
            }
        }
    }

    private static func districtCenter(for category: ExpenseCategory) -> SCNVector3 {
        let map: [ExpenseCategory: SCNVector3] = [
            .food: SCNVector3(-15, 0, -12),
            .cafe: SCNVector3(-14, 0, 12),
            .transport: SCNVector3(14, 0, 12),
            .daily: SCNVector3(-27, 0, 11),
            .fashion: SCNVector3(15, 0, -18),
            .entertainment: SCNVector3(-12, 0, -30),
            .education: SCNVector3(-27, 0, -16),
            .beauty: SCNVector3(17, 0, -31),
            .medical: SCNVector3(-31, 0, -8),
            .travel: SCNVector3(32, 0, 11),
            .subscription: SCNVector3(32, 0, -29),
            .gift: SCNVector3(-13, 0, 32),
            .housing: SCNVector3(-31, 0, 31),
            .other: SCNVector3(32, 0, 32)
        ]
        return map[category] ?? SCNVector3(30, 0, 30)
    }

    private static func districtOffset(index: Int, count: Int) -> SCNVector3 {
        if index == 0 { return SCNVector3Zero }
        let angle = Double(index) / Double(max(count, 2)) * Double.pi * 2
        let radius = 1.8 + Double(index % 3) * 0.8
        return SCNVector3(Float(cos(angle) * radius), 0, Float(sin(angle) * radius))
    }

    private static func vehicleRoutes() -> [[SCNVector3]] {
        // Vehicle paths only use points that sit on visible road slabs.
        [
            [SCNVector3(-35, 0.15, -1.35), SCNVector3(-8.2, 0.15, -1.35), SCNVector3(-8.2, 0.15, -8.2), SCNVector3(8.2, 0.15, -8.2), SCNVector3(8.2, 0.15, -1.35), SCNVector3(35, 0.15, -1.35), SCNVector3(35, 0.15, 1.35), SCNVector3(8.2, 0.15, 1.35), SCNVector3(8.2, 0.15, 8.2), SCNVector3(-8.2, 0.15, 8.2), SCNVector3(-8.2, 0.15, 1.35), SCNVector3(-35, 0.15, 1.35)],
            [SCNVector3(1.35, 0.15, -35), SCNVector3(1.35, 0.15, -8.2), SCNVector3(8.2, 0.15, -8.2), SCNVector3(8.2, 0.15, 8.2), SCNVector3(1.35, 0.15, 8.2), SCNVector3(1.35, 0.15, 35), SCNVector3(-1.35, 0.15, 35), SCNVector3(-1.35, 0.15, 8.2), SCNVector3(-8.2, 0.15, 8.2), SCNVector3(-8.2, 0.15, -8.2), SCNVector3(-1.35, 0.15, -8.2), SCNVector3(-1.35, 0.15, -35)],
            [SCNVector3(21.65, 0.15, -26), SCNVector3(21.65, 0.15, 22), SCNVector3(34, 0.15, 22), SCNVector3(34, 0.15, 23.5), SCNVector3(24.35, 0.15, 23.5), SCNVector3(24.35, 0.15, -26)]
        ]
    }

    private static func routeAction(route: [SCNVector3], duration: TimeInterval, phase: Double) -> SCNAction {
        .customAction(duration: duration) { node, elapsed in
            let progress = (Double(elapsed) / duration + phase).truncatingRemainder(dividingBy: 1)
            let result = point(on: route, progress: progress)
            node.position = result.position
            node.eulerAngles.y = result.angle + .pi / 2
        }
    }

    private static func point(on route: [SCNVector3], progress: Double) -> (position: SCNVector3, angle: Float) {
        let lengths = route.indices.map { route[$0].distance(to: route[($0 + 1) % route.count]) }
        let total = lengths.reduce(0, +)
        var distance = Float(progress) * total
        for index in route.indices {
            let start = route[index]
            let end = route[(index + 1) % route.count]
            let length = lengths[index]
            if distance <= length {
                let ratio = length == 0 ? 0 : distance / length
                let position = start.lerp(to: end, t: ratio)
                let direction = end - start
                return (position, atan2(direction.x, direction.z))
            }
            distance -= length
        }
        return (route[0], 0)
    }

    private static func box(width: Float, height: Float, length: Float, color: UIColor) -> SCNNode {
        let geometry = SCNBox(width: CGFloat(width), height: CGFloat(height), length: CGFloat(length), chamferRadius: 0.04)
        geometry.firstMaterial?.diffuse.contents = color
        geometry.firstMaterial?.ambient.contents = color.withAlphaComponent(0.72)
        geometry.firstMaterial?.roughness.contents = 0.72
        geometry.firstMaterial?.lightingModel = .blinn
        let node = SCNNode(geometry: geometry)
        node.castsShadow = height >= 0.3 && width >= 0.45 && length >= 0.45
        return node
    }

    private static func cylinder(radius: CGFloat, height: CGFloat, color: UIColor) -> SCNNode {
        let geometry = SCNCylinder(radius: radius, height: height)
        geometry.firstMaterial?.diffuse.contents = color
        let node = SCNNode(geometry: geometry)
        node.castsShadow = true
        return node
    }

    private static func treeNode(variant: Int) -> SCNNode {
        let group = SCNNode()
        let trunk = cylinder(radius: 0.13, height: 0.9, color: UIColor(red: 0.48, green: 0.34, blue: 0.23, alpha: 1))
        trunk.position.y = 0.55
        group.addChildNode(trunk)

        let crownGeometry: SCNGeometry = variant % 2 == 0 ? SCNSphere(radius: 0.62) : SCNCone(topRadius: 0, bottomRadius: 0.68, height: 1.2)
        crownGeometry.firstMaterial?.diffuse.contents = [UIColor(red: 0.37, green: 0.62, blue: 0.45, alpha: 1), UIColor(red: 0.47, green: 0.61, blue: 0.33, alpha: 1)][variant % 2]
        let crown = SCNNode(geometry: crownGeometry)
        crown.position.y = 1.24
        crown.castsShadow = true
        group.addChildNode(crown)
        return group
    }

    private static func vehicleNode(color: UIColor) -> SCNNode {
        let group = SCNNode()
        let body = box(width: 1.35, height: 0.48, length: 0.75, color: color)
        body.position.y = 0.54
        group.addChildNode(body)
        let cabin = box(width: 0.68, height: 0.34, length: 0.62, color: UIColor(red: 0.81, green: 0.90, blue: 0.91, alpha: 1))
        cabin.position = SCNVector3(0.05, 0.92, 0)
        group.addChildNode(cabin)
        return group
    }

    private static func citizenNode(index: Int) -> SCNNode {
        let colors = [UIColor.systemTeal, UIColor.systemPurple, UIColor.systemRed, UIColor.systemBlue]
        let group = SCNNode()
        let body = SCNCapsule(capRadius: 0.13, height: 0.62)
        body.firstMaterial?.diffuse.contents = colors[index % colors.count]
        let bodyNode = SCNNode(geometry: body)
        bodyNode.position.y = 0.48
        group.addChildNode(bodyNode)
        let head = SCNSphere(radius: 0.14)
        head.firstMaterial?.diffuse.contents = UIColor(red: 0.82, green: 0.62, blue: 0.43, alpha: 1)
        let headNode = SCNNode(geometry: head)
        headNode.position.y = 0.9
        group.addChildNode(headNode)
        return group
    }
}

private extension SCNVector3 {
    static func - (lhs: SCNVector3, rhs: SCNVector3) -> SCNVector3 {
        SCNVector3(lhs.x - rhs.x, lhs.y - rhs.y, lhs.z - rhs.z)
    }

    func distance(to other: SCNVector3) -> Float {
        let dx = x - other.x
        let dy = y - other.y
        let dz = z - other.z
        return sqrt(dx * dx + dy * dy + dz * dz)
    }

    func lerp(to other: SCNVector3, t: Float) -> SCNVector3 {
        SCNVector3(x + (other.x - x) * t, y + (other.y - y) * t, z + (other.z - z) * t)
    }
}
