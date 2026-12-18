import SceneKit
import UIKit
import simd

// MARK: - Mesh builder

/// Accumulates many primitives into a single SCNGeometry with one element per material.
/// Merging static scenery this way keeps draw calls low (one per material instead of one per node)
/// while letting the city carry far more detail.
struct MeshBuilder {
    private var positions: [Float] = []
    private var normals: [Float] = []
    private var uvs: [Float] = []
    private var bucketIndex: [ObjectIdentifier: Int] = [:]
    private var materials: [SCNMaterial] = []
    private var indices: [[UInt32]] = []

    /// Applied to every vertex added afterwards. UVs are computed before this transform,
    /// so world-aligned facade textures stay aligned for axis-aligned boxes.
    var transform = matrix_identity_float4x4

    var isEmpty: Bool { positions.isEmpty }

    mutating func withTransform(_ matrix: simd_float4x4, _ body: (inout MeshBuilder) -> Void) {
        let saved = transform
        transform = saved * matrix
        body(&self)
        transform = saved
    }

    private mutating func bucket(for material: SCNMaterial) -> Int {
        let key = ObjectIdentifier(material)
        if let index = bucketIndex[key] { return index }
        materials.append(material)
        indices.append([])
        bucketIndex[key] = materials.count - 1
        return materials.count - 1
    }

    private mutating func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: SIMD2<Float>) -> UInt32 {
        let index = UInt32(positions.count / 3)
        let wp = transform * SIMD4<Float>(p, 1)
        let wn = simd_normalize((transform * SIMD4<Float>(n, 0)).xyz)
        positions.append(contentsOf: [wp.x, wp.y, wp.z])
        normals.append(contentsOf: [wn.x, wn.y, wn.z])
        uvs.append(contentsOf: [uv.x, uv.y])
        return index
    }

    /// Axis-aligned box (before `transform`). The bottom face is omitted because everything rests on the ground.
    /// Side UVs are world units: u runs along the face, v = vOrigin - y (so floors line up from the base).
    mutating func addBox(center: SIMD3<Float>, size: SIMD3<Float>, side: SCNMaterial, top: SCNMaterial? = nil, vOrigin: Float? = nil, bottom: Bool = false) {
        let h = size / 2
        let origin = vOrigin ?? (center.y - h.y)
        var faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)),
            (SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 0)),
            (SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 0)),
            (SIMD3(0, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 1, 0)),
            (SIMD3(0, 0, -1), SIMD3(0, 1, 0), SIMD3(1, 0, 0))
        ]
        if bottom { faces.append((SIMD3(0, -1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1))) }

        for (n, u, v) in faces {
            let material = n.y != 0 ? (top ?? side) : side
            let b = bucket(for: material)
            let corners: [SIMD3<Float>] = [
                center + (n - u - v) * h,
                center + (n + u - v) * h,
                center + (n + u + v) * h,
                center + (n - u + v) * h
            ]
            var ids: [UInt32] = []
            for c in corners {
                let uv: SIMD2<Float>
                if n.y != 0 {
                    uv = SIMD2(c.x, c.z)
                } else if n.z != 0 {
                    uv = SIMD2(c.x * n.z, origin - c.y)
                } else {
                    uv = SIMD2(-c.z * n.x, origin - c.y)
                }
                ids.append(vertex(c, n, uv))
            }
            indices[b].append(contentsOf: [ids[0], ids[1], ids[2], ids[0], ids[2], ids[3]])
        }
    }

    /// Vertical cylinder / cone frustum standing on `base`.
    mutating func addCylinder(base: SIMD3<Float>, bottomRadius: Float, topRadius: Float, height: Float, segments: Int, side: SCNMaterial, cap: SCNMaterial? = nil) {
        let b = bucket(for: side)
        let slope = (bottomRadius - topRadius) / max(height, 0.0001)
        let circumference = (bottomRadius + topRadius) * .pi
        for i in 0..<segments {
            let t0 = Float(i) / Float(segments)
            let t1 = Float(i + 1) / Float(segments)
            let a0 = t0 * 2 * .pi
            let a1 = t1 * 2 * .pi
            let d0 = SIMD3<Float>(cos(a0), 0, sin(a0))
            let d1 = SIMD3<Float>(cos(a1), 0, sin(a1))
            let n0 = simd_normalize(SIMD3(d0.x, slope, d0.z))
            let n1 = simd_normalize(SIMD3(d1.x, slope, d1.z))
            let p0b = base + d0 * bottomRadius
            let p1b = base + d1 * bottomRadius
            let p0t = base + d0 * topRadius + SIMD3(0, height, 0)
            let p1t = base + d1 * topRadius + SIMD3(0, height, 0)
            let ia = vertex(p1b, n1, SIMD2(t1 * circumference, 0))
            let ib = vertex(p0b, n0, SIMD2(t0 * circumference, 0))
            let ic = vertex(p0t, n0, SIMD2(t0 * circumference, -height))
            let id = vertex(p1t, n1, SIMD2(t1 * circumference, -height))
            indices[b].append(contentsOf: [ia, ib, ic, ia, ic, id])
        }
        if let cap, topRadius > 0 {
            let cb = bucket(for: cap)
            let top = base + SIMD3(0, height, 0)
            let up = SIMD3<Float>(0, 1, 0)
            let center = vertex(top, up, SIMD2(top.x, top.z))
            for i in 0..<segments {
                let a0 = Float(i) / Float(segments) * 2 * .pi
                let a1 = Float(i + 1) / Float(segments) * 2 * .pi
                let p0 = top + SIMD3(cos(a0), 0, sin(a0)) * topRadius
                let p1 = top + SIMD3(cos(a1), 0, sin(a1)) * topRadius
                let i0 = vertex(p0, up, SIMD2(p0.x, p0.z))
                let i1 = vertex(p1, up, SIMD2(p1.x, p1.z))
                indices[cb].append(contentsOf: [center, i1, i0])
            }
        }
    }

    /// Ellipsoid (low-poly is fine for foliage and domes).
    mutating func addSphere(center: SIMD3<Float>, radii: SIMD3<Float>, segments: Int, rings: Int, material: SCNMaterial, upperOnly: Bool = false) {
        let b = bucket(for: material)
        let ringLimit = upperOnly ? rings / 2 : rings
        var grid: [[UInt32]] = []
        for j in 0...ringLimit {
            let phi = Float(j) / Float(rings) * .pi
            var row: [UInt32] = []
            for i in 0...segments {
                let theta = Float(i) / Float(segments) * 2 * .pi
                let unit = SIMD3<Float>(sin(phi) * cos(theta), cos(phi), sin(phi) * sin(theta))
                let p = center + unit * radii
                let n = simd_normalize(unit / radii)
                row.append(vertex(p, n, SIMD2(Float(i) / Float(segments) * 4, Float(j) / Float(rings) * 2)))
            }
            grid.append(row)
        }
        for j in 0..<ringLimit {
            for i in 0..<segments {
                let a = grid[j + 1][i + 1]
                let bb = grid[j + 1][i]
                let c = grid[j][i]
                let d = grid[j][i + 1]
                indices[b].append(contentsOf: [a, bb, c, a, c, d])
            }
        }
    }

    func makeGeometry() -> SCNGeometry? {
        guard !positions.isEmpty else { return nil }
        let count = positions.count / 3
        let positionData = positions.withUnsafeBufferPointer { Data(buffer: $0) }
        let normalData = normals.withUnsafeBufferPointer { Data(buffer: $0) }
        let uvData = uvs.withUnsafeBufferPointer { Data(buffer: $0) }
        let sources = [
            SCNGeometrySource(data: positionData, semantic: .vertex, vectorCount: count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
            SCNGeometrySource(data: normalData, semantic: .normal, vectorCount: count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
            SCNGeometrySource(data: uvData, semantic: .texcoord, vectorCount: count, usesFloatComponents: true, componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0, dataStride: 8)
        ]
        var elements: [SCNGeometryElement] = []
        var usedMaterials: [SCNMaterial] = []
        for (index, list) in indices.enumerated() where !list.isEmpty {
            let data = list.withUnsafeBufferPointer { Data(buffer: $0) }
            elements.append(SCNGeometryElement(data: data, primitiveType: .triangles, primitiveCount: list.count / 3, bytesPerIndex: 4))
            usedMaterials.append(materials[index])
        }
        let geometry = SCNGeometry(sources: sources, elements: elements)
        geometry.materials = usedMaterials
        return geometry
    }

    func makeNode(name: String? = nil, castsShadow: Bool = true) -> SCNNode {
        let node = SCNNode(geometry: makeGeometry())
        node.name = name
        node.castsShadow = castsShadow
        return node
    }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}

enum Transform3D {
    static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(t, 1)
        return m
    }

    static func rotationY(_ angle: Float) -> simd_float4x4 {
        simd_float4x4(simd_quatf(angle: angle, axis: SIMD3(0, 1, 0)))
    }

    static func rotationX(_ angle: Float) -> simd_float4x4 {
        simd_float4x4(simd_quatf(angle: angle, axis: SIMD3(1, 0, 0)))
    }

    static func rotationZ(_ angle: Float) -> simd_float4x4 {
        simd_float4x4(simd_quatf(angle: angle, axis: SIMD3(0, 0, 1)))
    }
}

// MARK: - Deterministic random

struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> Float {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Float(z >> 40) / Float(1 << 24)
    }

    mutating func range(_ lower: Float, _ upper: Float) -> Float {
        lower + (upper - lower) * next()
    }

    mutating func int(_ lower: Int, _ upper: Int) -> Int {
        lower + Int(next() * Float(upper - lower + 1)).clamped(0, upper - lower)
    }

    mutating func chance(_ probability: Float) -> Bool {
        next() < probability
    }
}

extension Comparable {
    func clamped(_ lower: Self, _ upper: Self) -> Self {
        min(max(self, lower), upper)
    }
}

// MARK: - Color helpers

struct RGB {
    var r: Float
    var g: Float
    var b: Float

    init(_ r: Float, _ g: Float, _ b: Float) {
        self.r = r
        self.g = g
        self.b = b
    }

    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(Float(r), Float(g), Float(b))
    }

    func mix(_ other: RGB, _ t: Float) -> RGB {
        RGB(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t)
    }

    func scaled(_ s: Float) -> RGB {
        RGB((r * s).clamped(0, 1), (g * s).clamped(0, 1), (b * s).clamped(0, 1))
    }

    var ui: UIColor { UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1) }
    var cg: CGColor { ui.cgColor }

    static func gray(_ v: Float) -> RGB { RGB(v, v, v) }
}

// MARK: - Procedural textures

enum ProceduralTexture {
    static func hash(_ x: Int, _ y: Int, _ seed: UInt32) -> Float {
        var h = UInt32(truncatingIfNeeded: x) &* 374_761_393
        h = h &+ UInt32(truncatingIfNeeded: y) &* 668_265_263
        h = h &+ seed &* 2_246_822_519
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Float(h & 0xFFFF) / 65535
    }

    /// Tileable value noise with `period` lattice cells across the texture.
    static func valueNoise(_ x: Float, _ y: Float, period: Int, seed: UInt32) -> Float {
        let xf = floor(x), yf = floor(y)
        let fx = x - xf, fy = y - yf
        let ux = fx * fx * (3 - 2 * fx)
        let uy = fy * fy * (3 - 2 * fy)
        let x0 = ((Int(xf) % period) + period) % period
        let y0 = ((Int(yf) % period) + period) % period
        let x1 = (x0 + 1) % period
        let y1 = (y0 + 1) % period
        let a = hash(x0, y0, seed), b = hash(x1, y0, seed)
        let c = hash(x0, y1, seed), d = hash(x1, y1, seed)
        return (a + (b - a) * ux) * (1 - uy) + (c + (d - c) * ux) * uy
    }

    static func fbm(_ u: Float, _ v: Float, basePeriod: Int, octaves: Int, seed: UInt32) -> Float {
        var total: Float = 0
        var amplitude: Float = 0.5
        var period = basePeriod
        var norm: Float = 0
        for octave in 0..<octaves {
            total += valueNoise(u * Float(period), v * Float(period), period: period, seed: seed &+ UInt32(octave * 31)) * amplitude
            norm += amplitude
            amplitude *= 0.5
            period *= 2
        }
        return total / norm
    }

    /// Per-pixel generated texture. `pixel` receives normalized (u, v) in 0..<1.
    static func bitmap(size: Int, pixel: (Float, Float, Int, Int) -> RGB) -> CGImage? {
        var data = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let c = pixel(Float(x) / Float(size), Float(y) / Float(size), x, y)
                let o = (y * size + x) * 4
                data[o] = UInt8((c.r.clamped(0, 1) * 255).rounded())
                data[o + 1] = UInt8((c.g.clamped(0, 1) * 255).rounded())
                data[o + 2] = UInt8((c.b.clamped(0, 1) * 255).rounded())
            }
        }
        let space = CGColorSpaceCreateDeviceRGB()
        return data.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let context = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            return context.makeImage()
        }
    }

    /// Vector-drawn texture with a top-left origin.
    static func drawn(width: Int, height: Int, draw: (CGContext) -> Void) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.image { draw($0.cgContext) }.cgImage
    }

    static func gradient(_ ctx: CGContext, rect: CGRect, top: RGB, bottom: RGB) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cg, bottom.cg] as CFArray, locations: [0, 1]) else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
        ctx.restoreGState()
    }

    static func fill(_ ctx: CGContext, _ color: RGB, _ rect: CGRect) {
        ctx.setFillColor(color.cg)
        ctx.fill(rect)
    }
}

// MARK: - Facades

enum FacadeStyle: Int {
    case punched
    case apartment
    case glass
    case ribbon
    case solid
}

/// Colors for one render pass of a facade (albedo, roughness or metalness).
struct FacadePaint {
    var wall: RGB
    var accent: RGB
    var frame: RGB
    var glassTop: RGB
    var glassBottom: RGB
    var sill: RGB
    var curtain: RGB
    var lit: RGB
    var wallJitter: Float

    static let roughness = FacadePaint(wall: .gray(0.86), accent: .gray(0.7), frame: .gray(0.45), glassTop: .gray(0.08), glassBottom: .gray(0.14), sill: .gray(0.7), curtain: .gray(0.55), lit: .gray(0.3), wallJitter: 0)
    static let metalness = FacadePaint(wall: .gray(0), accent: .gray(0.05), frame: .gray(0.7), glassTop: .gray(0.55), glassBottom: .gray(0.55), sill: .gray(0), curtain: .gray(0.1), lit: .gray(0.1), wallJitter: 0)
}

enum FacadePainter {
    static let columns = 4
    static let floors = 4
    static let cell = 64

    /// 4 bays x 4 floors. World tile size is (4 * bayWidth, 4 * floorHeight).
    static func image(style: FacadeStyle, paint: FacadePaint, seed: UInt64) -> CGImage? {
        draw(style: style, paint: paint, seed: seed, litRatio: nil)
    }

    /// Emission map for night: same layout as `image`, with a random share of windows lit warm and the rest dark.
    static func nightWindows(style: FacadeStyle, seed: UInt64, litRatio: Float = 0.5) -> CGImage? {
        let dark = RGB.gray(0)
        let paint = FacadePaint(wall: dark, accent: dark, frame: dark, glassTop: dark, glassBottom: dark, sill: dark, curtain: dark, lit: RGB(1, 0.78, 0.48), wallJitter: 0)
        return draw(style: style, paint: paint, seed: seed, litRatio: litRatio)
    }

    private static func draw(style: FacadeStyle, paint: FacadePaint, seed: UInt64, litRatio: Float?) -> CGImage? {
        ProceduralTexture.drawn(width: columns * cell, height: floors * cell) { ctx in
            var rng = SeededRandom(seed: seed)
            // A separate stream decides which windows are lit, so the layout matches the day texture.
            var lights = SeededRandom(seed: seed &* 31 &+ 977)
            let full = CGRect(x: 0, y: 0, width: columns * cell, height: floors * cell)
            ProceduralTexture.fill(ctx, paint.wall, full)
            for row in 0..<floors {
                for col in 0..<columns {
                    let x = CGFloat(col * cell)
                    let y = CGFloat(row * cell)
                    let jitter = 1 + (rng.next() - 0.5) * paint.wallJitter
                    let variant = rng.next()
                    let lit = litRatio.map { lights.next() < $0 }
                    drawCell(ctx, style: style, paint: paint, x: x, y: y, jitter: jitter, variant: variant, col: col, lit: lit)
                }
            }
        }
    }

    private static func drawCell(_ ctx: CGContext, style: FacadeStyle, paint: FacadePaint, x: CGFloat, y: CGFloat, jitter: Float, variant: Float, col: Int, lit: Bool?) {
        let c = CGFloat(cell)
        let wall = paint.wall.scaled(jitter)
        ProceduralTexture.fill(ctx, wall, CGRect(x: x, y: y, width: c, height: c))

        func glass(_ rect: CGRect) {
            if let lit {
                ProceduralTexture.fill(ctx, lit ? paint.lit.scaled(0.75 + variant * 0.3) : .gray(0), rect)
            } else if variant < 0.16 {
                ProceduralTexture.gradient(ctx, rect: rect, top: paint.curtain, bottom: paint.glassBottom)
                ProceduralTexture.fill(ctx, paint.curtain, CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * 0.42))
            } else if variant < 0.22 {
                ProceduralTexture.gradient(ctx, rect: rect, top: paint.lit, bottom: paint.lit.scaled(0.8))
            } else {
                ProceduralTexture.gradient(ctx, rect: rect, top: paint.glassTop, bottom: paint.glassBottom)
            }
        }

        switch style {
        case .punched:
            ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x + 13, y: y + 13, width: 38, height: 36))
            glass(CGRect(x: x + 15, y: y + 15, width: 34, height: 32))
            ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x + 31, y: y + 15, width: 2, height: 32))
            ProceduralTexture.fill(ctx, paint.sill, CGRect(x: x + 11, y: y + 49, width: 42, height: 4))
        case .apartment:
            ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x + 7, y: y + 8, width: 50, height: 42))
            glass(CGRect(x: x + 9, y: y + 10, width: 46, height: 38))
            ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x + 31, y: y + 10, width: 2, height: 38))
            // Balcony railing and slab running across the bay.
            ProceduralTexture.fill(ctx, paint.accent.scaled(0.92), CGRect(x: x, y: y + 38, width: c, height: 14))
            ProceduralTexture.fill(ctx, paint.sill, CGRect(x: x, y: y + 52, width: c, height: 5))
            if col % 2 == 0 {
                ProceduralTexture.fill(ctx, wall.scaled(0.9), CGRect(x: x, y: y, width: 3, height: c))
            }
        case .glass:
            glass(CGRect(x: x, y: y, width: c, height: c))
            ProceduralTexture.fill(ctx, paint.accent, CGRect(x: x, y: y, width: c, height: 11))
            ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x, y: y, width: 2, height: c))
            ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x + 32, y: y + 11, width: 1, height: c - 11))
            ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x, y: y + 11, width: c, height: 1))
        case .ribbon:
            glass(CGRect(x: x, y: y + 16, width: c, height: 30))
            ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x, y: y + 16, width: 2, height: 30))
            ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x + 32, y: y + 16, width: 1, height: 30))
            ProceduralTexture.fill(ctx, paint.sill, CGRect(x: x, y: y + 46, width: c, height: 3))
        case .solid:
            ProceduralTexture.fill(ctx, paint.accent, CGRect(x: x, y: y, width: c, height: 1))
            ProceduralTexture.fill(ctx, paint.accent, CGRect(x: x + 31, y: y, width: 1, height: c))
            ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x + 7, y: y + 12, width: 12, height: 40))
            if lit != nil {
                glass(CGRect(x: x + 8, y: y + 13, width: 10, height: 38))
            } else {
                ProceduralTexture.gradient(ctx, rect: CGRect(x: x + 8, y: y + 13, width: 10, height: 38), top: paint.glassTop, bottom: paint.glassBottom)
            }
            ProceduralTexture.fill(ctx, paint.accent.scaled(0.9), CGRect(x: x, y: y + 56, width: c, height: 3))
            if variant < 0.18 {
                ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x + 16, y: y + 22, width: 32, height: 16))
                for line in 0..<4 {
                    ProceduralTexture.fill(ctx, paint.accent, CGRect(x: x + 16, y: y + 24 + CGFloat(line * 4), width: 32, height: 1))
                }
            }
        }
    }

    /// Ground floor shopfront: 4 bays x 1 floor. Sign band in the district color, warm interior behind glass.
    static func storefront(paint: StorefrontPaint, seed: UInt64) -> CGImage? {
        ProceduralTexture.drawn(width: columns * cell, height: cell) { ctx in
            var rng = SeededRandom(seed: seed)
            let width = CGFloat(columns * cell)
            ProceduralTexture.fill(ctx, paint.frame, CGRect(x: 0, y: 0, width: width, height: CGFloat(cell)))
            ProceduralTexture.fill(ctx, paint.sign, CGRect(x: 0, y: 0, width: width, height: 15))
            for col in 0..<columns {
                let x = CGFloat(col * cell)
                if rng.next() < 0.7 {
                    let w = CGFloat(rng.range(14, 34))
                    ProceduralTexture.fill(ctx, paint.lettering, CGRect(x: x + 8, y: 5, width: w, height: 5))
                }
                let isDoor = col == 1
                let glassRect = CGRect(x: x + 3, y: 18, width: CGFloat(cell) - 6, height: CGFloat(cell) - 19)
                ProceduralTexture.gradient(ctx, rect: glassRect, top: paint.glassTop, bottom: isDoor ? paint.glassBottom.scaled(0.7) : paint.glassBottom)
                ProceduralTexture.fill(ctx, paint.frame, CGRect(x: x + 31, y: 18, width: 2, height: CGFloat(cell) - 19))
            }
        }
    }
}

struct StorefrontPaint {
    var frame: RGB
    var sign: RGB
    var lettering: RGB
    var glassTop: RGB
    var glassBottom: RGB
}
