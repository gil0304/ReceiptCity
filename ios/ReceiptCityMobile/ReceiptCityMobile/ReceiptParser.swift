import Foundation
import UIKit

enum ReceiptParser {
    static func parse(text rawText: String, image: UIImage?) -> ReceiptDraft {
        let text = normalize(rawText)
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let storeName = inferStoreName(lines: lines)
        let address = inferAddress(lines: lines)
        let phone = inferPhone(text: text)
        let receiptNumber = inferReceiptNumber(text: text)
        let items = inferItems(lines: lines, storeName: storeName)
        let total = inferTotal(text: text, items: items)
        let tax = inferTax(text: text)
        let date = inferDate(text: text) ?? Date()
        let paymentMethod = inferPayment(text: text)
        let category = inferCategory(storeName: storeName, items: items, memo: text)

        return ReceiptDraft(
            image: image,
            rawOCRText: rawText,
            storeName: storeName,
            storeAddress: address,
            storePhone: phone,
            receiptNumber: receiptNumber,
            purchasedAt: date,
            totalAmount: total,
            taxAmount: tax,
            paymentMethod: paymentMethod,
            category: category,
            items: items,
            memo: ""
        )
    }

    static func inferCategory(storeName: String, items: [ReceiptItem], memo: String = "") -> ExpenseCategory {
        let haystack = normalize(([storeName, memo] + items.map(\.name)).joined(separator: " ")).lowercased()
        let scores = ExpenseCategory.allCases.map { category in
            let score = category.keywords.reduce(0) { total, keyword in
                haystack.contains(keyword.lowercased()) ? total + 1 : total
            }
            return (category: category, score: score)
        }
        guard let winner = scores.max(by: { $0.score < $1.score }), winner.score > 0 else {
            return .other
        }
        return winner.category
    }

    private static func inferStoreName(lines: [String]) -> String {
        let ignored = ["領収", "レシート", "receipt", "電話", "TEL", "登録番号", "合計", "小計", "税", "日時", "支払", "釣銭", "ポイント"]
        return lines.first { line in
            !ignored.contains { line.localizedCaseInsensitiveContains($0) }
                && line.rangeOfCharacter(from: .decimalDigits) == nil
                && line.count <= 32
        } ?? "未設定の店"
    }

    private static func inferAddress(lines: [String]) -> String {
        let addressMarkers = ["都", "道", "府", "県", "市", "区", "町", "村", "丁目", "番地"]
        return lines.first { line in
            addressMarkers.contains { line.contains($0) }
                && !line.localizedCaseInsensitiveContains("TEL")
                && !line.contains("合計")
                && line.count >= 6
                && line.count <= 60
        } ?? ""
    }

    private static func inferPhone(text: String) -> String {
        let patterns = [
            #"(?:TEL|電話|Tel)[^\d]*(0\d{1,4}[-－ー]\d{1,4}[-－ー]\d{3,4})"#,
            #"(0\d{1,4}[-－ー]\d{1,4}[-－ー]\d{3,4})"#
        ]
        for pattern in patterns {
            if let value = firstString(text: text, pattern: pattern) {
                return value.replacingOccurrences(of: "－", with: "-").replacingOccurrences(of: "ー", with: "-")
            }
        }
        return ""
    }

    private static func inferReceiptNumber(text: String) -> String {
        // Only numbers that identify one receipt: skip the store's tax registration number,
        // phone, member and card numbers, and a date printed next to "領収書".
        let label = #"(?:レシート|領収|取引|伝票|No\.?|(?<!登録|事業者|電話|会員|カード)番号)"#
        let date = #"20\d{2}\s*[年/.\-]\s*\d{1,2}\s*[月/.\-]\s*\d{1,2}"#
        let pattern = label + #"[^\dA-Z\n]{0,8}(?!"# + date + #"|T\d{13}|0\d{1,4}-\d{1,4}-\d{3,4})([A-Z0-9\-]{4,})"#
        return firstString(text: text, pattern: pattern) ?? ""
    }

    private static func inferItems(lines: [String], storeName: String) -> [ReceiptItem] {
        let ignored = ["合計", "小計", "税", "対象", "預", "釣銭", "支払", "現金", "クレジット", "電子マネー", "ポイント", "登録番号", "番号", "TEL", "電話", "領収", "レシート", "No", "NO", "お買上", "請求", "釣"]
        let pattern = #"^(.+?)[\s　]*[¥￥]?\s*([0-9][0-9,\.\s]{0,12}[0-9]|[0-9])\s*(?:円)?$"#
        let regex = try? NSRegularExpression(pattern: pattern)

        return lines.compactMap { line in
            let label = compactLabel(line)
            guard totalScore(for: label) == 0,
                  !ignored.contains(where: { label.localizedCaseInsensitiveContains($0) })
            else { return nil }
            guard let match = regex?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let nameRange = Range(match.range(at: 1), in: line),
                  let priceRange = Range(match.range(at: 2), in: line)
            else { return nil }

            let name = String(line[nameRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let price = amount(from: String(line[priceRange]))
            // "丸の内1-2-3" or "18:42" split before their last number are addresses, dates or times.
            if let last = name.last, "-:/.,年月日".contains(last) { return nil }
            let category = inferCategory(storeName: storeName, items: [], memo: name)
            guard price > 0,
                  price <= 999_999,
                  name.count >= 2,
                  name.rangeOfCharacter(from: CharacterSet.letters.union(.init(charactersIn: "ぁ-んァ-ン一-龯"))) != nil
            else { return nil }
            return ReceiptItem(name: name, price: price, category: category)
        }
        .prefix(30)
        .map { $0 }
    }

    private static func inferTotal(text: String, items: [ReceiptItem]) -> Int {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let lineBasedTotal = inferTotalFromLines(lines) {
            return lineBasedTotal
        }

        let itemSum = items.reduce(0) { $0 + $1.price }
        if itemSum > 0 {
            return itemSum
        }

        return plausibleFallbackTotal(from: lines) ?? 0
    }

    private static func inferTax(text: String) -> Int {
        // Drop rates such as "(8%)" so they are not read as the tax amount.
        let withoutRates = text.replacingOccurrences(of: #"[(（]?\s*[0-9]{1,2}\s*[%％]\s*[)）]?"#, with: " ", options: .regularExpression)
        return firstAmount(text: withoutRates, pattern: #"(?:消費税|税額|内税|外税)[^\d¥￥]*[¥￥]?\s*([0-9][0-9,]{0,7})"#) ?? 0
    }

    private static func inferPayment(text: String) -> String {
        if text.localizedCaseInsensitiveContains("クレジット")
            || text.localizedCaseInsensitiveContains("VISA")
            || text.localizedCaseInsensitiveContains("Master")
        { return "クレカ" }
        if text.localizedCaseInsensitiveContains("Suica")
            || text.localizedCaseInsensitiveContains("PASMO")
            || text.localizedCaseInsensitiveContains("電子マネー")
            || text.localizedCaseInsensitiveContains("PayPay")
        { return "電子マネー" }
        if text.contains("現金") || text.contains("釣銭") || text.contains("お預") { return "現金" }
        return "未設定"
    }

    private static func inferDate(text: String) -> Date? {
        let pattern = #"(20\d{2})\s*[年\/.\-]\s*(\d{1,2})\s*(?:月|[\/.\-])\s*(\d{1,2})(?:日)?(?:\s+(\d{1,2})\s*:\s*(\d{2}))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }

        func int(_ index: Int, fallback: Int = 0) -> Int {
            guard match.range(at: index).location != NSNotFound,
                  let range = Range(match.range(at: index), in: text)
            else { return fallback }
            return Int(text[range]) ?? fallback
        }

        var components = DateComponents()
        components.year = int(1)
        components.month = int(2)
        components.day = int(3)
        components.hour = int(4, fallback: 12)
        components.minute = int(5, fallback: 0)
        return Calendar.current.date(from: components)
    }

    private static func firstAmount(text: String, pattern: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return amount(from: String(text[range]))
    }

    private static func inferTotalFromLines(_ lines: [String]) -> Int? {
        struct Candidate {
            var amount: Int
            var score: Int
            var index: Int
        }

        var candidates: [Candidate] = []

        for (index, line) in lines.enumerated() {
            let label = compactLabel(line)
            let score = totalScore(for: label)
            guard score > 0 else { continue }

            if let amount = amountValues(in: line).max() {
                candidates.append(Candidate(amount: amount, score: score, index: index))
                continue
            }

            for offset in 1...2 where index + offset < lines.count {
                if let amount = amountValues(in: lines[index + offset]).max() {
                    candidates.append(Candidate(amount: amount, score: score - offset * 8, index: index + offset))
                    break
                }
            }
        }

        return candidates
            .filter { $0.amount > 0 }
            .sorted {
                if $0.score == $1.score {
                    return $0.index > $1.index
                }
                return $0.score > $1.score
            }
            .first?
            .amount
    }

    private static func totalScore(for label: String) -> Int {
        let strongLabels = [
            "合計", "総合計", "税込合計", "お支払金額", "お支払い金額", "支払金額",
            "ご請求額", "請求額", "領収金額", "お買上金額", "お買上げ金額",
            "お会計", "TOTAL", "GRANDTOTAL", "AMOUNTDUE"
        ]
        let mediumLabels = ["現計", "クレジット売上", "カード売上", "電子マネー売上", "売上"]
        let weakLabels = ["税込", "小計"]
        let negativeLabels = [
            "消費税", "税額", "内税", "外税", "対象", "税率", "預り", "お預り", "お預かり",
            "釣銭", "お釣り", "返金", "ポイント", "残高", "割引", "値引",
            "合計点数", "点数", "個数"
        ]

        if negativeLabels.contains(where: { label.localizedCaseInsensitiveContains($0) }) {
            return 0
        }
        if strongLabels.contains(where: { label.localizedCaseInsensitiveContains($0) }) {
            return 100
        }
        if mediumLabels.contains(where: { label.localizedCaseInsensitiveContains($0) }) {
            return 76
        }
        if weakLabels.contains(where: { label.localizedCaseInsensitiveContains($0) }) {
            return 42
        }
        return 0
    }

    private static func plausibleFallbackTotal(from lines: [String]) -> Int? {
        let values = lines
            .filter { line in
                let label = compactLabel(line)
                return !label.localizedCaseInsensitiveContains("TEL")
                    && !label.contains("電話")
                    && !label.contains("登録番号")
                    && !label.contains("レシート")
                    && !label.contains("領収")
                    && !label.contains("/")
                    && !label.contains(":")
            }
            .flatMap(amountValues)
            .filter { $0 >= 10 && $0 <= 999_999 }

        return values.max()
    }

    private static func firstString(text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func amount(from value: String) -> Int {
        let normalized = normalize(value)
        let digits = normalized
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "　", with: "")
            .filter(\.isNumber)
        return Int(String(digits)) ?? 0
    }

    private static func amountValues(in line: String) -> [Int] {
        let normalized = normalize(line)
        let pattern = #"(?:[¥￥]\s*)?([0-9][0-9,\.\s]{0,12}[0-9]|[0-9])\s*(?:円)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let matches = regex.matches(in: normalized, range: NSRange(normalized.startIndex..., in: normalized))
        return matches.compactMap { match in
            guard let range = Range(match.range(at: 1), in: normalized) else { return nil }
            let value = amount(from: String(normalized[range]))
            return value > 0 ? value : nil
        }
    }

    private static func compactLabel(_ text: String) -> String {
        normalize(text)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "　", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "：", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
    }

    /// NFKC: full-width letters, digits and symbols become ASCII, half-width katakana becomes full-width.
    private static func normalize(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping
    }
}
