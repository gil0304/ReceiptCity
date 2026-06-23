import Foundation

enum CityEngine {
    static func makeCity(from receipts: [ReceiptRecord], displayMonth: Date = Date(), today: Date = Date()) -> CityModel {
        let calendar = Calendar.current
        let monthReceipts = receipts.filter { calendar.isDate($0.purchasedAt, equalTo: displayMonth, toGranularity: .month) }
        let todayAmount = calendar.isDate(displayMonth, equalTo: today, toGranularity: .month)
            ? monthReceipts
                .filter { calendar.isDate($0.purchasedAt, inSameDayAs: today) }
                .reduce(0) { $0 + $1.totalAmount }
            : 0

        let grouped = Dictionary(grouping: monthReceipts, by: \.category)
        let unsortedBuildings = grouped.map { category, records in
            makeBuilding(category: category, records: records, displayMonth: displayMonth)
        }
        let buildings = unsortedBuildings.sorted { left, right in
            if left.relatedAmount == right.relatedAmount {
                return left.relatedCount > right.relatedCount
            }
            return left.relatedAmount > right.relatedAmount
        }

        let total = monthReceipts.reduce(0) { $0 + $1.totalAmount }
        let cityType = determineCityType(buildings)
        let title = determineTitle(buildings)
        let level = max(1, min(50, 1 + monthReceipts.count / 2 + buildings.count * 2))
        let population = 28 + monthReceipts.count * 4 + buildings.count * 10
        let comment = makeComment(buildings: buildings, cityType: cityType)

        return CityModel(
            level: level,
            population: population,
            title: title,
            cityType: cityType,
            totalAmount: total,
            todayAmount: todayAmount,
            buildings: buildings,
            residentComment: comment
        )
    }

    private static func makeBuilding(category: ExpenseCategory, records: [ReceiptRecord], displayMonth: Date) -> BuildingModel {
        let amount = records.reduce(0) { partial, receipt in
            partial + receipt.totalAmount
        }
        let count = records.count
        let countLevel = min(5, max(1, 1 + count / 2))
        let amountLevel = amountLevel(for: amount)
        let level = max(countLevel, amountLevel)
        let names = category.buildingNames
        let nameIndex = min(level - 1, names.count - 1)
        let dates = records.map(\.purchasedAt)

        return BuildingModel(
            category: category,
            name: names[nameIndex],
            level: level,
            relatedAmount: amount,
            relatedCount: count,
            firstDate: dates.min() ?? displayMonth,
            latestDate: dates.max() ?? displayMonth
        )
    }

    private static func amountLevel(for amount: Int) -> Int {
        switch amount {
        case 10_001...: 5
        case 5_001...10_000: 4
        case 1_501...5_000: 3
        case 501...1_500: 2
        default: 1
        }
    }

    private static func determineCityType(_ buildings: [BuildingModel]) -> String {
        guard let top = buildings.first else { return "はじまりの街" }
        if buildings.count >= 5 { return "バランス都市" }
        switch top.category {
        case .food, .cafe: return "グルメ都市"
        case .education, .entertainment: return "文化都市"
        case .transport, .travel: return "移動都市"
        case .daily, .housing, .medical: return "生活都市"
        case .fashion, .beauty: return "ファッション都市"
        case .subscription: return "デジタル都市"
        case .gift: return "ギフト都市"
        case .other: return "ミステリー都市"
        }
    }

    private static func determineTitle(_ buildings: [BuildingModel]) -> String {
        guard let top = buildings.first else { return "新米都市開発者" }
        switch top.category {
        case .cafe: return "カフェ通りの設計者"
        case .education: return "知の都市の市長"
        case .transport, .travel: return "移動都市プランナー"
        case .food: return "食文化都市の管理人"
        default: return "暮らしを眺める都市開発者"
        }
    }

    private static func makeComment(buildings: [BuildingModel], cityType: String) -> String {
        guard let top = buildings.first else {
            return "中央広場が静かに開いています。最初のレシートを読み取ると街が動き始めます。"
        }
        return "\(cityType)として育っています。\(top.category.areaName)の\(top.name)に人が集まり始めました。"
    }
}
