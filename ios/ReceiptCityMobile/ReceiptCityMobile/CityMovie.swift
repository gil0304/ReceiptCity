import AVFoundation
import SceneKit
import SwiftUI
import UIKit

/// Plays the city month by month: districts rise when they grow, the camera circles slowly,
/// and every month is shown in its own season. Drives both the live preview and the video export.
@MainActor
final class CityMovieDirector {
    struct Chapter {
        var month: Date
        var city: CityModel
        var rising: Set<ExpenseCategory>
    }

    struct Caption: Equatable {
        var title: String
        var subtitle: String
    }

    static let intro = 1.4
    static let chapterLength = 2.6
    static let outro = 2.2
    static let maxChapters = 12

    let scene = SCNScene()
    let cameraNode = SCNNode()
    let chapters: [Chapter]
    private let look: CityLook
    private var layers: [SCNNode] = []
    private var districts: [[ExpenseCategory: DistrictInfo]] = []
    private var shownIndex: Int?

    var duration: Double {
        Self.intro + Self.chapterLength * Double(chapters.count) + Self.outro
    }

    init(receipts: [ReceiptRecord], look: CityLook) {
        self.look = look
        let months = Set(receipts.map { ReceiptCityStore.monthAnchor(for: $0.purchasedAt) }).sorted().suffix(Self.maxChapters)
        var chapters: [Chapter] = []
        var previous: [ExpenseCategory: Int] = [:]
        for month in months.isEmpty ? [ReceiptCityStore.monthAnchor(for: Date())] : Array(months) {
            let city = CityEngine.makeCity(from: receipts, displayMonth: month)
            let levels = Dictionary(uniqueKeysWithValues: city.buildings.map { ($0.category, $0.level) })
            let rising = Set(levels.filter { previous[$0.key] ?? 0 < $0.value }.keys)
            chapters.append(Chapter(month: month, city: city, rising: rising))
            previous = levels
        }
        self.chapters = chapters

        CityMaterials.treeStyle = look.trees
        CityWorld.configure(scene)
        let camera = SCNCamera()
        camera.fieldOfView = 43
        camera.zNear = 0.5
        camera.zFar = 420
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.saturation = 1.08
        camera.contrast = 0.08
        camera.vignettingIntensity = 0.45
        camera.vignettingPower = 0.8
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        // Index 0 is the empty city shown during the intro.
        let empty = CityDistricts.build(city: CityEngine.makeCity(from: []))
        layers.append(empty.node)
        districts.append(empty.districts)
        for chapter in chapters {
            let built = CityDistricts.build(city: chapter.city)
            layers.append(built.node)
            districts.append(built.districts)
        }
    }

    /// Forces the next `apply` to re-apply the chapter's atmosphere (after shared materials changed elsewhere).
    func invalidate() {
        shownIndex = nil
    }

    /// Poses the scene for a moment of the movie.
    func apply(time: Double) {
        let index = layerIndex(at: time)
        if index != shownIndex {
            if let shownIndex { layers[shownIndex].removeFromParentNode() }
            scene.rootNode.addChildNode(layers[index])
            let month = chapters[max(0, index - 1)].month
            CityAtmosphere.apply(.month(month), look: look, to: scene, camera: cameraNode.camera)
            shownIndex = index
        }

        // Districts that grew this month rise out of the ground.
        if index > 0 {
            let local = time - Self.intro - Self.chapterLength * Double(index - 1)
            let progress = Float(easeOutBack(min(1, max(0, local / 0.9))))
            for (category, info) in districts[index] {
                let grows = chapters[index - 1].rising.contains(category)
                info.node.simdScale = SIMD3(1, grows ? max(0.001, progress) : 1, 1)
            }
        }

        // A slow sweep across the front of the city (the side the layout is designed to be seen from),
        // easing in closer towards the end.
        let progress = Float(time / duration)
        let angle = 0.3 + 0.95 * progress
        let radius = 70 - 14 * progress
        let height = 38 - 8 * progress
        cameraNode.simdPosition = SIMD3(sin(angle) * radius, height, cos(angle) * radius)
        cameraNode.simdLook(at: SIMD3(0, 2, 0))
    }

    func caption(at time: Double) -> Caption? {
        let end = Self.intro + Self.chapterLength * Double(chapters.count)
        if time < Self.intro {
            return Caption(title: "Receipt City", subtitle: "\(monthTitle(chapters[0].month)) 〜")
        }
        if time >= end {
            let total = chapters.reduce(0) { $0 + $1.city.totalAmount }
            return Caption(title: "\(chapters.count)か月の街", subtitle: yen(total))
        }
        let chapter = chapters[layerIndex(at: time) - 1]
        return Caption(title: monthTitle(chapter.month), subtitle: "\(yen(chapter.city.totalAmount)) · Lv \(chapter.city.level)")
    }

    private func layerIndex(at time: Double) -> Int {
        guard time >= Self.intro else { return 0 }
        return min(chapters.count, Int((time - Self.intro) / Self.chapterLength) + 1)
    }

    private func easeOutBack(_ x: Double) -> Double {
        let c1 = 1.4
        let c3 = c1 + 1
        return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
    }
}

// MARK: - Export

enum CityMovieExportError: Error {
    case writerFailed
}

/// Renders the movie offscreen into an H.264 video (1080x1920, 30 fps) with captions.
@MainActor
enum CityMovieExporter {
    static let size = CGSize(width: 1080, height: 1920)
    static let fps: Int32 = 30

    static func export(receipts: [ReceiptRecord], look: CityLook, progress: @escaping (Double) -> Void) async throws -> URL {
        let director = CityMovieDirector(receipts: receipts, look: look)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = director.scene
        renderer.pointOfView = director.cameraNode
        renderer.autoenablesDefaultLighting = false

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ReceiptCity.mp4")
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000]
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height)
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CityMovieExportError.writerFailed }
        writer.startSession(atSourceTime: .zero)

        let frames = Int(director.duration * Double(fps))
        for frame in 0..<frames {
            try Task.checkCancellation()
            let time = Double(frame) / Double(fps)
            director.apply(time: time)
            let image = renderer.snapshot(atTime: time, with: size, antialiasingMode: .multisampling4X)
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(4))
            }
            guard let pool = adaptor.pixelBufferPool,
                  let buffer = makeFrame(image: image, caption: director.caption(at: time), pool: pool)
            else { throw CityMovieExportError.writerFailed }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
            if frame % 6 == 0 {
                progress(Double(frame) / Double(frames))
                await Task.yield()
            }
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CityMovieExportError.writerFailed }
        progress(1)
        return url
    }

    private static func makeFrame(image: UIImage, caption: CityMovieDirector.Caption?, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        // Flip to UIKit coordinates so images and text draw upright.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        image.draw(in: CGRect(origin: .zero, size: size))
        if let caption { drawCaption(caption) }
        drawMark()
        return buffer
    }

    private static func drawCaption(_ caption: CityMovieDirector.Caption) {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor(white: 0, alpha: 0.45)
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = CGSize(width: 0, height: 4)
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        let title = NSAttributedString(string: caption.title, attributes: [
            .font: UIFont.systemFont(ofSize: 84, weight: .heavy),
            .foregroundColor: UIColor.white,
            .shadow: shadow,
            .paragraphStyle: center
        ])
        let subtitle = NSAttributedString(string: caption.subtitle, attributes: [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 44, weight: .semibold),
            .foregroundColor: UIColor(white: 1, alpha: 0.92),
            .shadow: shadow,
            .paragraphStyle: center
        ])
        title.draw(in: CGRect(x: 0, y: 230, width: size.width, height: 110))
        subtitle.draw(in: CGRect(x: 0, y: 350, width: size.width, height: 60))
    }

    private static func drawMark() {
        let mark = NSAttributedString(string: "Receipt City", attributes: [
            .font: UIFont.systemFont(ofSize: 30, weight: .bold),
            .foregroundColor: UIColor(white: 1, alpha: 0.75)
        ])
        let width = mark.size().width
        mark.draw(at: CGPoint(x: size.width - width - 48, y: size.height - 110))
    }
}

// MARK: - Player

struct CityMovieView: View {
    let receipts: [ReceiptRecord]
    let look: CityLook

    @EnvironmentObject private var premium: PremiumStore
    @Environment(\.dismiss) private var dismiss
    @State private var director: CityMovieDirector?
    @State private var time = 0.0
    @State private var isPlaying = true
    @State private var isCaptured = false
    @State private var isShowingPaywall = false
    @State private var exportProgress: Double?
    @State private var exportTask: Task<Void, Never>?
    @State private var exportedFile: ExportedMovie?
    @State private var errorMessage: String?

    /// Free users can watch the preview but not record it.
    private var isBlocked: Bool { isCaptured && !premium.isActive }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let director {
                MovieSceneView(director: director, time: $time, isPlaying: isPlaying && !isBlocked && exportProgress == nil)
                    .ignoresSafeArea()
                    .overlay(alignment: .top) { captionView(director.caption(at: time)) }
            } else {
                ProgressView().tint(.white)
            }
            if isBlocked {
                Color.black.ignoresSafeArea()
                Label("画面収録中は再生できません", systemImage: "record.circle")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            VStack {
                HStack {
                    CircleButton(symbol: "xmark", label: "閉じる") { dismiss() }
                    Spacer()
                }
                Spacer()
                controls
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            if let exportProgress {
                exportOverlay(exportProgress)
            }
        }
        .background(CaptureStateObserver(isCaptured: $isCaptured))
        .task {
            // Let the spinner render before building the months.
            try? await Task.sleep(for: .milliseconds(50))
            director = CityMovieDirector(receipts: receipts, look: look)
        }
        .sheet(isPresented: $isShowingPaywall) { PaywallView() }
        .sheet(item: $exportedFile) { file in
            ActivityView(items: [file.url])
                .presentationDetents([.medium, .large])
        }
        .alert("保存できませんでした", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onDisappear { exportTask?.cancel() }
        .statusBarHidden()
    }

    private func captionView(_ caption: CityMovieDirector.Caption?) -> some View {
        VStack(spacing: 6) {
            if let caption {
                Text(caption.title)
                    .font(.system(size: 34, weight: .heavy))
                Text(caption.subtitle)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .opacity(0.92)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 10, y: 2)
        .padding(.top, 96)
        .animation(.easeInOut(duration: 0.3), value: caption)
        .allowsHitTesting(false)
    }

    private var controls: some View {
        let duration = director?.duration ?? 1
        let finished = time >= duration
        return VStack(spacing: 14) {
            ProgressView(value: min(time, duration), total: duration)
                .tint(.white)
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        if finished { time = 0 }
                        isPlaying = finished ? true : !isPlaying
                    } label: {
                        Image(systemName: finished ? "arrow.counterclockwise" : (isPlaying ? "pause.fill" : "play.fill"))
                            .font(.headline)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel(finished ? "もう一度" : (isPlaying ? "一時停止" : "再生"))

                    Button(action: save) {
                        Label("保存", systemImage: premium.isActive ? "square.and.arrow.down" : "lock.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(director == nil)
                }
                .controlSize(.large)
            }
        }
    }

    private func exportOverlay(_ progress: Double) -> some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView(value: progress)
                    .tint(.white)
                    .frame(width: 180)
                Text("\(Int(progress * 100))%")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.white)
                Button("キャンセル") {
                    exportTask?.cancel()
                }
                .buttonStyle(.glass)
            }
            .padding(28)
            .glassEffect(in: .rect(cornerRadius: 22))
        }
    }

    private func save() {
        guard premium.isActive else {
            isPlaying = false
            isShowingPaywall = true
            return
        }
        isPlaying = false
        exportProgress = 0
        exportTask = Task {
            do {
                let url = try await CityMovieExporter.export(receipts: receipts, look: look) { value in
                    exportProgress = value
                }
                exportedFile = ExportedMovie(url: url)
            } catch is CancellationError {
                // Cancelled by the user.
            } catch {
                errorMessage = error.localizedDescription
            }
            exportProgress = nil
            // The export changed shared materials; re-apply this preview's month.
            director?.invalidate()
            if let director { director.apply(time: time) }
        }
    }
}

private struct ExportedMovie: Identifiable {
    let id = UUID()
    var url: URL
}

/// Hosts the director's scene and advances the movie clock with the display.
private struct MovieSceneView: UIViewRepresentable {
    let director: CityMovieDirector
    @Binding var time: Double
    var isPlaying: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .black
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.scene = director.scene
        view.pointOfView = director.cameraNode
        view.isPlaying = true
        view.isUserInteractionEnabled = false
        director.apply(time: time)
        context.coordinator.start(view: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.director = director
        context.coordinator.isPlaying = isPlaying
        context.coordinator.setTime = { time = $0 }
        context.coordinator.time = time
        if !isPlaying { director.apply(time: time) }
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor final class Coordinator: NSObject {
        var director: CityMovieDirector?
        var isPlaying = true
        var time = 0.0
        var setTime: ((Double) -> Void)?
        private var link: CADisplayLink?
        private var lastTimestamp: CFTimeInterval?

        func start(view: SCNView) {
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        @objc private func tick(_ link: CADisplayLink) {
            defer { lastTimestamp = link.timestamp }
            guard isPlaying, let director, let last = lastTimestamp else { return }
            let next = min(director.duration, time + (link.timestamp - last))
            guard next != time else { return }
            time = next
            director.apply(time: next)
            setTime?(next)
        }
    }
}

/// Reports whether the screen is being recorded, mirrored or captured.
private struct CaptureStateObserver: UIViewRepresentable {
    @Binding var isCaptured: Bool

    func makeUIView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.isUserInteractionEnabled = false
        view.onChange = { captured in
            if isCaptured != captured { isCaptured = captured }
        }
        return view
    }

    func updateUIView(_ view: CaptureView, context: Context) {}

    final class CaptureView: UIView {
        var onChange: ((Bool) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            registerForTraitChanges([UITraitSceneCaptureState.self]) { (view: CaptureView, _: UITraitCollection) in
                view.report()
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        private func report() {
            onChange?(traitCollection.sceneCaptureState == .active)
        }
    }
}
