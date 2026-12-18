import Foundation
import SceneKit
import SwiftUI

enum SaveReceiptResult {
    case saved
    case duplicated
}

struct MonthTotal: Identifiable, Hashable {
    var month: Date
    var amount: Int
    var id: Date { month }
}

struct CategoryTotal: Identifiable, Hashable {
    var category: ExpenseCategory
    var amount: Int
    var id: ExpenseCategory { category }
}

@MainActor
final class ReceiptCityStore: ObservableObject {
    @Published private(set) var receipts: [ReceiptRecord] = []
    @Published private(set) var city: CityModel = CityEngine.makeCity(from: [])
    @Published var selectedBuilding: BuildingModel?
    @Published private(set) var displayMonth: Date = ReceiptCityStore.monthAnchor(for: Date())

    private let storage = ReceiptStorage()
    private var remoteChanges: Task<Void, Never>?

    init() {
        receipts = storage.load()
        rebuildCity()
        #if DEBUG
        seedDemoIfRequested()
        #endif
        remoteChanges = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: ReceiptStorage.remoteChange) {
                self?.reload()
            }
        }
    }

    deinit {
        remoteChanges?.cancel()
    }

    /// Whether receipts are kept in the user's iCloud (signed in and the store is CloudKit-backed).
    var isSyncingWithICloud: Bool {
        storage.isCloudBacked && FileManager.default.ubiquityIdentityToken != nil
    }

    /// Re-reads receipts, picking up changes synced from other devices.
    func reload() {
        let latest = storage.load()
        guard latest != receipts else { return }
        receipts = latest
        rebuildCity()
    }

    var currentMonth: Date { Self.monthAnchor(for: Date()) }

    var monthReceipts: [ReceiptRecord] {
        receipts
            .filter { Calendar.current.isDate($0.purchasedAt, equalTo: displayMonth, toGranularity: .month) }
            .sorted { $0.purchasedAt > $1.purchasedAt }
    }

    var categoryTotals: [CategoryTotal] {
        Dictionary(grouping: monthReceipts, by: \.category)
            .map { CategoryTotal(category: $0.key, amount: $0.value.reduce(0) { $0 + $1.totalAmount }) }
            .sorted { $0.amount > $1.amount }
    }

    /// Totals for the `count` months ending at the displayed month, oldest first.
    func monthTotals(count: Int) -> [MonthTotal] {
        let calendar = Calendar.current
        return (0..<count).reversed().compactMap { offset in
            guard let month = calendar.date(byAdding: .month, value: -offset, to: displayMonth) else { return nil }
            let amount = receipts
                .filter { calendar.isDate($0.purchasedAt, equalTo: month, toGranularity: .month) }
                .reduce(0) { $0 + $1.totalAmount }
            return MonthTotal(month: month, amount: amount)
        }
    }

    func month(offsetBy value: Int) -> Date? {
        Calendar.current.date(byAdding: .month, value: value, to: displayMonth).map(Self.monthAnchor(for:))
    }

    func show(month: Date) {
        displayMonth = Self.monthAnchor(for: month)
        rebuildCity()
    }

    /// Saves a new receipt or updates the one the draft was opened from.
    /// `focus` moves the city to the receipt's month.
    func save(_ draft: ReceiptDraft, focus: Bool = true) -> SaveReceiptResult {
        if draft.recordID == nil, isDuplicate(draft) {
            return .duplicated
        }

        var receipt = ReceiptRecord(
            storeName: draft.storeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未設定の店" : draft.storeName,
            storeAddress: nilIfEmpty(draft.storeAddress),
            storePhone: nilIfEmpty(draft.storePhone),
            receiptNumber: nilIfEmpty(draft.receiptNumber),
            purchasedAt: draft.purchasedAt,
            totalAmount: draft.totalAmount,
            taxAmount: draft.taxAmount,
            paymentMethod: draft.paymentMethod,
            category: draft.category,
            items: draft.items,
            rawOCRText: draft.rawOCRText,
            memo: nilIfEmpty(draft.memo)
        )

        if let id = draft.recordID, let index = receipts.firstIndex(where: { $0.id == id }) {
            receipt.id = id
            receipts[index] = receipt
            storage.update(receipt)
        } else {
            receipts.insert(receipt, at: 0)
            storage.insert(receipt, image: draft.image)
        }

        if focus {
            displayMonth = Self.monthAnchor(for: receipt.purchasedAt)
        }
        rebuildCity(selecting: receipt.category)
        return .saved
    }

    func delete(_ id: UUID) {
        receipts.removeAll { $0.id == id }
        storage.delete(id)
        rebuildCity()
    }

    func clear() {
        receipts = []
        storage.deleteAll()
        displayMonth = currentMonth
        selectedBuilding = nil
        rebuildCity()
    }

    func draft(for receipt: ReceiptRecord) -> ReceiptDraft {
        ReceiptDraft(
            recordID: receipt.id,
            image: storage.image(for: receipt.id),
            rawOCRText: receipt.rawOCRText,
            storeName: receipt.storeName,
            storeAddress: receipt.storeAddress ?? "",
            storePhone: receipt.storePhone ?? "",
            receiptNumber: receipt.receiptNumber ?? "",
            purchasedAt: receipt.purchasedAt,
            totalAmount: receipt.totalAmount,
            taxAmount: receipt.taxAmount,
            paymentMethod: receipt.paymentMethod,
            category: receipt.category,
            items: receipt.items,
            memo: receipt.memo ?? ""
        )
    }

    /// Writes every receipt to a CSV file in the temporary directory.
    func exportCSV() throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        var lines = ["日時,店名,カテゴリ,金額,税,支払方法,メモ"]
        for receipt in receipts.sorted(by: { $0.purchasedAt < $1.purchasedAt }) {
            let fields = [
                formatter.string(from: receipt.purchasedAt),
                receipt.storeName,
                receipt.category.name,
                String(receipt.totalAmount),
                String(receipt.taxAmount),
                receipt.paymentMethod,
                receipt.memo ?? ""
            ]
            lines.append(fields.map(Self.csvField).joined(separator: ","))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ReceiptCity.csv")
        // BOM so Excel opens the Japanese text as UTF-8.
        try ("\u{FEFF}" + lines.joined(separator: "\r\n")).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func rebuildCity(selecting category: ExpenseCategory? = nil) {
        city = CityEngine.makeCity(from: receipts, displayMonth: displayMonth)
        if let category {
            selectedBuilding = city.buildings.first(where: { $0.category == category })
        } else if let selectedBuilding {
            self.selectedBuilding = city.buildings.first(where: { $0.category == selectedBuilding.category })
        }
    }

    private func isDuplicate(_ draft: ReceiptDraft) -> Bool {
        let number = nilIfEmpty(draft.receiptNumber)
        let phone = nilIfEmpty(draft.storePhone)
        let storeName = draft.storeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let calendar = Calendar.current

        return receipts.contains { receipt in
            guard receipt.storeName.localizedCaseInsensitiveCompare(storeName) == .orderedSame,
                  calendar.isDate(receipt.purchasedAt, inSameDayAs: draft.purchasedAt),
                  receipt.totalAmount == draft.totalAmount
            else { return false }

            // A number alone is not enough: some stores print one that never changes.
            if let number, receipt.receiptNumber == number { return true }
            return phone == nil || receipt.storePhone == nil || receipt.storePhone == phone
        }
    }

    private func nilIfEmpty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func csvField(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func monthAnchor(for date: Date) -> Date {
        let components = Calendar.current.dateComponents([.year, .month], from: date)
        return Calendar.current.date(from: components) ?? date
    }
}

#if DEBUG
/// Launch arguments for App Store screenshots in the simulator, for example
/// `-seedDemo -screen records -demoHour 17.5 -demoSeason spring -demoTrees sakura`.
@MainActor
enum ScreenshotDemo {
    private static var defaults: UserDefaults { .standard }

    static var seeds: Bool { ProcessInfo.processInfo.arguments.contains("-seedDemo") }

    /// The sheet to open on launch: records, customize, paywall or confirm.
    static var screen: String? { defaults.string(forKey: "screen") }

    static var environment: CityEnvironment? {
        guard defaults.object(forKey: "demoHour") != nil else { return nil }
        let season = defaults.string(forKey: "demoSeason").flatMap(Season.init(rawValue:)) ?? .summer
        let dayOfYear = [Season.spring: 95, .summer: 200, .autumn: 300, .winter: 15][season] ?? 120
        return CityEnvironment(
            hour: defaults.double(forKey: "demoHour"),
            dayOfYear: dayOfYear,
            season: season,
            weather: defaults.string(forKey: "demoWeather").flatMap(CityWeather.init(rawValue:)) ?? .clear
        )
    }

    static var look: CityLook? {
        let keys = ["demoTrees", "demoPaving", "demoSkyline", "demoTrain"]
        guard keys.contains(where: { defaults.string(forKey: $0) != nil }) else { return nil }
        var look = CityLook.standard
        if let value = defaults.string(forKey: "demoTrees").flatMap(CityLook.Trees.init(rawValue:)) { look.trees = value }
        if let value = defaults.string(forKey: "demoPaving").flatMap(CityLook.Paving.init(rawValue:)) { look.paving = value }
        if let value = defaults.string(forKey: "demoSkyline").flatMap(CityLook.Skyline.init(rawValue:)) { look.skyline = value }
        if let value = defaults.string(forKey: "demoTrain").flatMap(CityLook.Train.init(rawValue:)) { look.train = value }
        return look
    }

    /// A receipt shown in the confirmation sheet.
    static var draft: ReceiptDraft {
        ReceiptDraft(
            image: nil,
            rawOCRText: "demo",
            storeName: "カフェ 木漏れ日",
            storeAddress: "",
            storePhone: "",
            receiptNumber: "",
            purchasedAt: Calendar.current.date(bySettingHour: 10, minute: 24, second: 0, of: Date()) ?? Date(),
            totalAmount: 680,
            taxAmount: 50,
            paymentMethod: "",
            category: .cafe,
            items: [],
            memo: "朝のラテとスコーン"
        )
    }

    /// Sample month of spending (plus five earlier months for the trend chart).
    static func receipts(now: Date = Date()) -> [ReceiptRecord] {
        let calendar = Calendar.current
        let thisMonth: [(String, ExpenseCategory, Int, Int)] = [
            ("スーパーみどり", .food, 2, 3_480), ("まちの八百屋", .food, 4, 1_260), ("スーパーみどり", .food, 7, 4_120),
            ("定食 ひだまり", .food, 9, 980), ("スーパーみどり", .food, 13, 3_760), ("ベーカリー 小麦堂", .food, 16, 840),
            ("スーパーみどり", .food, 21, 4_350), ("お弁当 みのり", .food, 25, 720),
            ("カフェ 木漏れ日", .cafe, 3, 620), ("珈琲 灯", .cafe, 11, 1_150), ("カフェ 木漏れ日", .cafe, 18, 680), ("喫茶 ポプラ", .cafe, 26, 890),
            ("交通ICチャージ", .transport, 1, 5_000), ("交通ICチャージ", .transport, 15, 3_000),
            ("ドラッグ そよかぜ", .daily, 5, 2_380), ("ホームストア 森", .daily, 19, 3_920),
            ("セレクトショップ 縁", .fashion, 12, 8_900),
            ("シネマ 星空座", .entertainment, 8, 1_900), ("ボウリング 光が丘", .entertainment, 22, 2_600),
            ("ブックス 木の葉", .education, 6, 2_640), ("文具の店 えんぴつ", .education, 20, 1_180),
            ("ヘアサロン 凪", .beauty, 14, 5_500),
            ("電気・ガス", .housing, 10, 9_840),
            ("動画配信サービス", .subscription, 1, 1_490), ("音楽配信サービス", .subscription, 3, 1_080),
            ("花屋 ミモザ", .gift, 24, 3_300)
        ]
        let monthStart = ReceiptCityStore.monthAnchor(for: now)
        let today = calendar.component(.day, from: now)
        var records = thisMonth.compactMap { name, category, day, amount -> ReceiptRecord? in
            guard let date = calendar.date(byAdding: DateComponents(day: min(day, today) - 1, hour: 9 + day % 10), to: monthStart) else { return nil }
            return record(name, category, date, amount)
        }
        let earlier = [68_000, 81_000, 72_000, 79_000, 70_000]
        for (offset, total) in earlier.enumerated() {
            guard let month = calendar.date(byAdding: .month, value: -(offset + 1), to: monthStart) else { continue }
            records.append(record("スーパーみどり", .food, month.addingTimeInterval(86_400 * 10), total))
        }
        return records
    }

    private static func record(_ name: String, _ category: ExpenseCategory, _ date: Date, _ amount: Int) -> ReceiptRecord {
        ReceiptRecord(
            storeName: name, purchasedAt: date, totalAmount: amount, taxAmount: amount * 8 / 108,
            paymentMethod: "", category: category, items: [], rawOCRText: ""
        )
    }
}

extension ReceiptCityStore {
    /// Replaces every receipt with the screenshot sample when launched with `-seedDemo`.
    func seedDemoIfRequested() {
        guard ScreenshotDemo.seeds else { return }
        storage.deleteAll()
        for record in ScreenshotDemo.receipts() {
            storage.insert(record, imageData: nil)
        }
        storage.save()
        receipts = storage.load()
        displayMonth = currentMonth
        selectedBuilding = nil
        rebuildCity()
        ScreenshotDemo.renderWideStills(city: city)
    }
}

extension ScreenshotDemo {
    /// Renders wide stills of the city into Documents for the App Store header (launch with `-renderWide`).
    static func renderWideStills(city: CityModel) {
        guard ProcessInfo.processInfo.arguments.contains("-renderWide") else { return }
        var sakura = CityLook.standard
        sakura.trees = .sakura
        sakura.paving = .brick
        sakura.skyline = .brick
        sakura.train = .red
        let shots: [(String, CityEnvironment, CityLook)] = [
            ("wide_day", CityEnvironment(hour: 14.5, dayOfYear: 200, season: .summer, weather: .clear), .standard),
            ("wide_sakura", CityEnvironment(hour: 17.4, dayOfYear: 95, season: .spring, weather: .clear), sakura),
            ("wide_night", CityEnvironment(hour: 19.5, dayOfYear: 300, season: .autumn, weather: .clear), .standard)
        ]
        let defaults = UserDefaults.standard
        let angle = Float(defaults.object(forKey: "wideAngle") as? Double ?? 0.55)
        let radius = Float(defaults.object(forKey: "wideRadius") as? Double ?? 78)
        let height = Float(defaults.object(forKey: "wideHeight") as? Double ?? 40)
        let fov = CGFloat(defaults.object(forKey: "wideFOV") as? Double ?? 30)
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for (name, environment, look) in shots {
            let scene = SCNScene()
            CityMaterials.treeStyle = look.trees
            CityWorld.configure(scene)
            scene.rootNode.addChildNode(CityDistricts.build(city: city).node)
            let camera = SCNCamera()
            camera.fieldOfView = fov
            camera.zNear = 0.5
            camera.zFar = 600
            camera.wantsHDR = true
            camera.wantsExposureAdaptation = false
            camera.saturation = 1.08
            camera.contrast = 0.08
            let cameraNode = SCNNode()
            cameraNode.camera = camera
            cameraNode.simdPosition = SIMD3(sin(angle) * radius, height, cos(angle) * radius)
            cameraNode.simdLook(at: SIMD3(0, 2, 0))
            scene.rootNode.addChildNode(cameraNode)
            CityAtmosphere.apply(environment, look: look, to: scene, camera: camera)
            let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
            renderer.scene = scene
            renderer.pointOfView = cameraNode
            renderer.autoenablesDefaultLighting = false
            let image = renderer.snapshot(atTime: 0, with: CGSize(width: 3840, height: 2160), antialiasingMode: .multisampling4X)
            try? image.pngData()?.write(to: folder.appendingPathComponent("\(name).png"))
        }
    }
}
#endif
