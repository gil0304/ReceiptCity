import CoreData
import Foundation
import SwiftData
import UIKit

/// A receipt as stored by SwiftData. Every attribute has a default so the store can sync through CloudKit.
@Model
final class StoredReceipt {
    var id: UUID = UUID()
    var storeName: String = ""
    var storeAddress: String?
    var storePhone: String?
    var receiptNumber: String?
    var purchasedAt: Date = Date()
    var totalAmount: Int = 0
    var taxAmount: Int = 0
    var paymentMethod: String = ""
    var categoryRaw: String = ExpenseCategory.other.rawValue
    var itemsData: Data?
    var rawOCRText: String = ""
    var memo: String?
    @Attribute(.externalStorage) var imageData: Data?
    var updatedAt: Date = Date()

    init(id: UUID) {
        self.id = id
    }

    func apply(_ record: ReceiptRecord) {
        storeName = record.storeName
        storeAddress = record.storeAddress
        storePhone = record.storePhone
        receiptNumber = record.receiptNumber
        purchasedAt = record.purchasedAt
        totalAmount = record.totalAmount
        taxAmount = record.taxAmount
        paymentMethod = record.paymentMethod
        categoryRaw = record.category.rawValue
        itemsData = try? JSONEncoder().encode(record.items)
        rawOCRText = record.rawOCRText
        memo = record.memo
        updatedAt = Date()
    }

    var record: ReceiptRecord {
        ReceiptRecord(
            id: id,
            storeName: storeName,
            storeAddress: storeAddress,
            storePhone: storePhone,
            receiptNumber: receiptNumber,
            purchasedAt: purchasedAt,
            totalAmount: totalAmount,
            taxAmount: taxAmount,
            paymentMethod: paymentMethod,
            category: ExpenseCategory(rawValue: categoryRaw) ?? .other,
            items: itemsData.flatMap { try? JSONDecoder().decode([ReceiptItem].self, from: $0) } ?? [],
            rawOCRText: rawOCRText,
            memo: memo
        )
    }
}

/// Stores receipts with SwiftData and syncs them through the user's private iCloud database.
/// Falls back to a local-only store when CloudKit is unavailable.
@MainActor
final class ReceiptStorage {
    static let cloudContainer = "iCloud.com.receiptcity.mobile"

    private let container: ModelContainer
    private let context: ModelContext
    private(set) var isCloudBacked: Bool

    init() {
        let schema = Schema([StoredReceipt.self])
        if let cloud = try? ModelContainer(
            for: schema,
            configurations: ModelConfiguration(schema: schema, cloudKitDatabase: .private(Self.cloudContainer))
        ) {
            container = cloud
            isCloudBacked = true
        } else {
            // Without the iCloud entitlement (or on a broken store) keep working locally.
            container = try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, cloudKitDatabase: .none))
            isCloudBacked = false
        }
        context = ModelContext(container)
        context.autosaveEnabled = false
        LegacyReceiptFiles.migrate(into: self)
    }

    /// Posted after CloudKit merged changes made on another device.
    static let remoteChange = Notification.Name.NSPersistentStoreRemoteChange

    func load() -> [ReceiptRecord] {
        // A fresh context so changes merged from iCloud are always visible.
        let reader = ModelContext(container)
        let descriptor = FetchDescriptor<StoredReceipt>(sortBy: [SortDescriptor(\.purchasedAt, order: .reverse)])
        let stored = (try? reader.fetch(descriptor)) ?? []
        var seen = Set<UUID>()
        // Two devices importing the same receipt can create twins; keep the first.
        return stored.compactMap { seen.insert($0.id).inserted ? $0.record : nil }
    }

    func insert(_ record: ReceiptRecord, image: UIImage?) {
        let stored = StoredReceipt(id: record.id)
        stored.apply(record)
        stored.imageData = image.flatMap(Self.jpeg)
        context.insert(stored)
        save()
    }

    func insert(_ record: ReceiptRecord, imageData: Data?) {
        let stored = StoredReceipt(id: record.id)
        stored.apply(record)
        stored.imageData = imageData
        context.insert(stored)
    }

    func update(_ record: ReceiptRecord) {
        for stored in fetch(record.id) {
            stored.apply(record)
        }
        save()
    }

    func delete(_ id: UUID) {
        fetch(id).forEach(context.delete)
        save()
    }

    func deleteAll() {
        try? context.delete(model: StoredReceipt.self)
        save()
    }

    func image(for id: UUID) -> UIImage? {
        fetch(id).first?.imageData.flatMap(UIImage.init(data:))
    }

    var isEmpty: Bool {
        ((try? context.fetchCount(FetchDescriptor<StoredReceipt>())) ?? 0) == 0
    }

    func save() {
        do {
            try context.save()
        } catch {
            assertionFailure("Failed to save receipts: \(error)")
        }
    }

    private func fetch(_ id: UUID) -> [StoredReceipt] {
        (try? context.fetch(FetchDescriptor<StoredReceipt>(predicate: #Predicate { $0.id == id }))) ?? []
    }

    /// Downscaled JPEG, small enough to sync comfortably.
    static func jpeg(_ image: UIImage) -> Data? {
        let maxSide: CGFloat = 1600
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.7)
    }
}

/// Earlier builds kept receipts in UserDefaults, then in a JSON file with JPEGs beside it.
/// Both are imported once into SwiftData; the JSON file is kept as a renamed backup.
@MainActor
private enum LegacyReceiptFiles {
    private static let defaultsKey = "receipt-city.native.receipts"

    private static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ReceiptCity", isDirectory: true)
    }

    static func migrate(into storage: ReceiptStorage) {
        let fileManager = FileManager.default
        let jsonURL = directory.appendingPathComponent("receipts.json")
        let decoder = JSONDecoder()
        var records: [ReceiptRecord] = []
        var fromFile = false

        if let data = try? Data(contentsOf: jsonURL), let decoded = try? decoder.decode([ReceiptRecord].self, from: data) {
            records = decoded
            fromFile = true
        } else if let data = UserDefaults.standard.data(forKey: defaultsKey),
                  let decoded = try? decoder.decode([ReceiptRecord].self, from: data) {
            records = decoded
        }
        guard !records.isEmpty || fromFile else { return }

        let existing = Set(storage.load().map(\.id))
        for record in records where !existing.contains(record.id) {
            let imageData = record.imageFileName.flatMap {
                try? Data(contentsOf: directory.appendingPathComponent("Images").appendingPathComponent($0))
            }
            storage.insert(record, imageData: imageData)
        }
        storage.save()

        if fromFile {
            let backup = directory.appendingPathComponent("receipts.migrated.json")
            try? fileManager.removeItem(at: backup)
            try? fileManager.moveItem(at: jsonURL, to: backup)
        }
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }
}
