import Foundation
import UIKit
import FoundationModels

enum ReceiptExtractionService {
    /// Parses OCR text with the rule-based parser, then refines it with the on-device model when the device has one.
    static func extract(from ocrText: String, image: UIImage?) async -> ReceiptDraft {
        let fallback = ReceiptParser.parse(text: ocrText, image: image)
        guard ReceiptAI.isAvailable else { return fallback }
        return (try? await ReceiptAI.refine(ocrText: ocrText, fallback: fallback)) ?? fallback
    }

    static func manualDraft(now: Date = Date()) -> ReceiptDraft {
        ReceiptDraft(
            image: nil,
            rawOCRText: "",
            storeName: "",
            storeAddress: "",
            storePhone: "",
            receiptNumber: "",
            purchasedAt: now,
            totalAmount: 0,
            taxAmount: 0,
            paymentMethod: "",
            category: .other,
            items: [],
            memo: ""
        )
    }
}

/// Receipt understanding with Apple's on-device foundation model.
/// Needs an Apple Intelligence device with the feature turned on. Nothing leaves the device.
enum ReceiptAI {
    static var isAvailable: Bool {
        let model = SystemLanguageModel.default
        return model.availability == .available && model.supportsLocale(Locale(identifier: "ja_JP"))
    }

    static func refine(ocrText: String, fallback: ReceiptDraft) async throws -> ReceiptDraft {
        let session = LanguageModelSession(instructions: """
        You extract data from Japanese receipts read by OCR. \
        The total is the final paid amount (合計, お支払金額, 領収金額, TOTAL), never the subtotal, tax, change, points or balance. \
        Classify the category from the store and item names.
        """)
        let prompt = """
        Categories: food=食費/スーパー/コンビニ/飲食, cafe=カフェ, transport=交通費, daily=日用品, fashion=服飾, \
        entertainment=娯楽, education=本・学習, beauty=美容, medical=医療, travel=旅行, \
        subscription=サブスク/通信/アプリ, gift=プレゼント, housing=家賃・光熱費, other=その他

        OCR text:
        \(ocrText.prefix(3000))
        """
        let response = try await session.respond(to: prompt, generating: AIReceipt.self)
        return response.content.draft(fallback: fallback)
    }
}

@Generable
private struct AIReceipt {
    @Guide(description: "Store name as printed on the receipt")
    var storeName: String

    @Guide(description: "Final paid amount in yen", .minimum(0))
    var totalAmount: Int

    @Guide(description: "Spending category", .anyOf(ExpenseCategory.allCases.map(\.rawValue)))
    var category: String

    @Guide(description: "Purchased items", .maximumCount(30))
    var items: [AIReceiptItem]

    func draft(fallback: ReceiptDraft) -> ReceiptDraft {
        var draft = fallback
        let name = storeName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { draft.storeName = name }
        if totalAmount > 0 { draft.totalAmount = totalAmount }
        if let category = ExpenseCategory(rawValue: category) { draft.category = category }
        let cleaned = items
            .filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.price > 0 }
            .map { ReceiptItem(name: $0.name, price: $0.price, category: ExpenseCategory(rawValue: $0.category) ?? draft.category) }
        if !cleaned.isEmpty { draft.items = cleaned }
        return draft
    }
}

@Generable
private struct AIReceiptItem {
    var name: String
    @Guide(.minimum(0))
    var price: Int
    @Guide(.anyOf(ExpenseCategory.allCases.map(\.rawValue)))
    var category: String
}
