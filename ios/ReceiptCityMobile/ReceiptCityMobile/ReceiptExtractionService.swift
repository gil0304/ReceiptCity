import Foundation
import UIKit

enum ReceiptExtractionService {
    static func extract(from ocrText: String, image: UIImage?) async -> ReceiptDraft {
        let fallback = ReceiptParser.parse(text: ocrText, image: image)
        guard OpenAIReceiptInterpreter.isConfigured else {
            return fallback
        }

        do {
            return try await OpenAIReceiptInterpreter.extract(from: ocrText, image: image, fallback: fallback)
        } catch {
            return fallback
        }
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

private enum OpenAIReceiptInterpreter {
    static var isConfigured: Bool {
        apiKey != nil
    }

    static func extract(from ocrText: String, image: UIImage?, fallback: ReceiptDraft) async throws -> ReceiptDraft {
        guard let apiKey else { return fallback }

        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody(ocrText: ocrText), options: [])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode)
        else {
            throw URLError(.badServerResponse)
        }

        let responseObject = try JSONSerialization.jsonObject(with: data, options: [])
        guard let outputText = outputText(from: responseObject),
              let jsonData = outputText.data(using: .utf8)
        else {
            throw URLError(.cannotParseResponse)
        }

        let extracted = try JSONDecoder().decode(AIReceiptExtraction.self, from: jsonData)
        return extracted.draft(image: image, rawOCRText: ocrText, fallback: fallback)
    }

    private static var apiKey: String? {
        let candidates = [
            Bundle.main.object(forInfoDictionaryKey: "OPENAI_API_KEY") as? String,
            ProcessInfo.processInfo.environment["OPENAI_API_KEY"]
        ]

        return candidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && !$0.contains("$(") }
    }

    private static var model: String {
        let configured = (Bundle.main.object(forInfoDictionaryKey: "OPENAI_MODEL") as? String)
            ?? ProcessInfo.processInfo.environment["OPENAI_MODEL"]
        let trimmed = configured?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty || trimmed.contains("$(") ? "gpt-5.2" : trimmed
    }

    private static func requestBody(ocrText: String) -> [String: Any] {
        [
            "model": model,
            "store": false,
            "input": [
                [
                    "role": "system",
                    "content": """
                    You extract Japanese receipt data. Return only values supported by the JSON schema. \
                    Prefer the final paid amount over subtotal, tax, change, points, balance, or item count. \
                    If multiple amounts exist, choose labels like 合計, お支払金額, 領収金額, TOTAL, ご請求額. \
                    Classify category from store and item names.
                    """
                ],
                [
                    "role": "user",
                    "content": """
                    Categories:
                    food=食費/スーパー/コンビニ/飲食, cafe=カフェ, transport=交通費, daily=日用品, fashion=服飾,
                    entertainment=娯楽, education=本・学習, beauty=美容, medical=医療, travel=旅行,
                    subscription=サブスク/通信/アプリ, gift=プレゼント, housing=家賃・光熱費, other=その他。

                    OCR text:
                    \(ocrText)
                    """
                ]
            ],
            "text": [
                "format": [
                    "type": "json_schema",
                    "name": "receipt_city_extraction",
                    "strict": true,
                    "schema": receiptSchema()
                ]
            ]
        ]
    }

    private static func receiptSchema() -> [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "properties": [
                "storeName": ["type": "string"],
                "purchasedAt": [
                    "type": "string",
                    "description": "ISO 8601 datetime if known, otherwise an empty string."
                ],
                "totalAmount": [
                    "type": "integer",
                    "description": "Final paid amount in JPY. Use 0 only if no total can be inferred."
                ],
                "category": [
                    "type": "string",
                    "enum": ExpenseCategory.allCases.map(\.rawValue)
                ],
                "memo": ["type": "string"],
                "items": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "properties": [
                            "name": ["type": "string"],
                            "price": ["type": "integer"],
                            "category": [
                                "type": "string",
                                "enum": ExpenseCategory.allCases.map(\.rawValue)
                            ]
                        ],
                        "required": ["name", "price", "category"]
                    ]
                ]
            ],
            "required": ["storeName", "purchasedAt", "totalAmount", "category", "memo", "items"]
        ]
    }

    private static func outputText(from responseObject: Any) -> String? {
        guard let root = responseObject as? [String: Any] else { return nil }
        if let outputText = root["output_text"] as? String {
            return outputText
        }

        guard let output = root["output"] as? [[String: Any]] else { return nil }
        for item in output {
            guard let content = item["content"] as? [[String: Any]] else { continue }
            for part in content {
                if let text = part["text"] as? String {
                    return text
                }
            }
        }
        return nil
    }
}

private struct AIReceiptExtraction: Decodable {
    var storeName: String
    var purchasedAt: String
    var totalAmount: Int
    var category: ExpenseCategory
    var memo: String
    var items: [AIReceiptItem]

    func draft(image: UIImage?, rawOCRText: String, fallback: ReceiptDraft) -> ReceiptDraft {
        let cleanedItems = items
            .filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.price > 0 }
            .map { ReceiptItem(name: $0.name, price: $0.price, category: $0.category) }

        return ReceiptDraft(
            image: image,
            rawOCRText: rawOCRText,
            storeName: storeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback.storeName : storeName,
            storeAddress: fallback.storeAddress,
            storePhone: fallback.storePhone,
            receiptNumber: fallback.receiptNumber,
            purchasedAt: parsedDate(from: purchasedAt) ?? fallback.purchasedAt,
            totalAmount: totalAmount > 0 ? totalAmount : fallback.totalAmount,
            taxAmount: fallback.taxAmount,
            paymentMethod: fallback.paymentMethod,
            category: category,
            items: cleanedItems.isEmpty ? fallback.items : cleanedItems,
            memo: memo
        )
    }

    private func parsedDate(from value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let isoFormatter = ISO8601DateFormatter()
        if let date = isoFormatter.date(from: trimmed) {
            return date
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.timeZone = .current
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy/MM/dd HH:mm", "yyyy/MM/dd", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }
        return nil
    }
}

private struct AIReceiptItem: Decodable {
    var name: String
    var price: Int
    var category: ExpenseCategory
}
