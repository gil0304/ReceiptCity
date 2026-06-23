import Foundation
import SwiftUI

enum SaveReceiptResult {
    case saved
    case duplicated
}

@MainActor
final class ReceiptCityStore: ObservableObject {
    @Published private(set) var receipts: [ReceiptRecord] = []
    @Published private(set) var city: CityModel = CityEngine.makeCity(from: [])
    @Published var selectedBuilding: BuildingModel?
    @Published private(set) var displayMonth: Date = ReceiptCityStore.monthAnchor(for: Date())

    private let storageKey = "receipt-city.native.receipts"

    init() {
        load()
    }

    var availableMonths: [Date] {
        let months = Set(receipts.map { Self.monthAnchor(for: $0.purchasedAt) })
        let sorted = months.sorted(by: >)
        return sorted.isEmpty ? [Self.monthAnchor(for: Date())] : sorted
    }

    func save(_ draft: ReceiptDraft) -> SaveReceiptResult {
        if isDuplicate(draft) {
            displayMonth = Self.monthAnchor(for: draft.purchasedAt)
            rebuildCity(selecting: draft.category)
            return .duplicated
        }

        let receipt = ReceiptRecord(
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
        receipts.insert(receipt, at: 0)
        displayMonth = Self.monthAnchor(for: receipt.purchasedAt)
        rebuildCity(selecting: receipt.category)
        persist()
        return .saved
    }

    func clear() {
        receipts = []
        displayMonth = Self.monthAnchor(for: Date())
        selectedBuilding = nil
        rebuildCity()
        persist()
    }

    func moveMonth(by value: Int) {
        guard let target = Calendar.current.date(byAdding: .month, value: value, to: displayMonth) else { return }
        displayMonth = Self.monthAnchor(for: target)
        rebuildCity()
    }

    func rebuildCity(selecting category: ExpenseCategory? = nil) {
        city = CityEngine.makeCity(from: receipts, displayMonth: displayMonth)
        if let category {
            selectedBuilding = city.buildings.first(where: { $0.category == category })
        } else if let selectedBuilding {
            self.selectedBuilding = city.buildings.first(where: { $0.category == selectedBuilding.category })
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else {
            rebuildCity()
            return
        }
        do {
            receipts = try JSONDecoder().decode([ReceiptRecord].self, from: data)
        } catch {
            receipts = []
        }
        rebuildCity()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(receipts) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    private func isDuplicate(_ draft: ReceiptDraft) -> Bool {
        let number = nilIfEmpty(draft.receiptNumber)
        let phone = nilIfEmpty(draft.storePhone)
        let storeName = draft.storeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let calendar = Calendar.current

        return receipts.contains { receipt in
            if let number,
               let existingNumber = receipt.receiptNumber,
               existingNumber == number,
               receipt.storeName.localizedCaseInsensitiveCompare(storeName) == .orderedSame {
                return true
            }

            let samePhone = phone == nil || receipt.storePhone == nil || receipt.storePhone == phone
            return receipt.storeName.localizedCaseInsensitiveCompare(storeName) == .orderedSame
                && calendar.isDate(receipt.purchasedAt, inSameDayAs: draft.purchasedAt)
                && receipt.totalAmount == draft.totalAmount
                && samePhone
        }
    }

    private func nilIfEmpty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func monthAnchor(for date: Date) -> Date {
        let components = Calendar.current.dateComponents([.year, .month], from: date)
        return Calendar.current.date(from: components) ?? date
    }
}
