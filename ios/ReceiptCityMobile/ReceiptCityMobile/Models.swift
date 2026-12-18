import Foundation
import SwiftUI
import UIKit

enum ExpenseCategory: String, CaseIterable, Codable, Identifiable {
    case food
    case cafe
    case transport
    case daily
    case fashion
    case entertainment
    case education
    case beauty
    case medical
    case travel
    case subscription
    case gift
    case housing
    case other

    var id: String { rawValue }

    var name: String {
        switch self {
        case .food: "食費"
        case .cafe: "カフェ"
        case .transport: "交通費"
        case .daily: "日用品"
        case .fashion: "服飾"
        case .entertainment: "娯楽"
        case .education: "本・学習"
        case .beauty: "美容"
        case .medical: "医療"
        case .travel: "旅行"
        case .subscription: "サブスク"
        case .gift: "プレゼント"
        case .housing: "家賃・光熱費"
        case .other: "その他"
        }
    }

    var shortName: String {
        switch self {
        case .food: "食"
        case .cafe: "茶"
        case .transport: "交"
        case .daily: "日"
        case .fashion: "服"
        case .entertainment: "楽"
        case .education: "学"
        case .beauty: "美"
        case .medical: "医"
        case .travel: "旅"
        case .subscription: "電"
        case .gift: "贈"
        case .housing: "住"
        case .other: "他"
        }
    }

    var areaName: String {
        switch self {
        case .food, .cafe: "フードエリア"
        case .daily, .housing: "ライフエリア"
        case .education, .entertainment: "カルチャーエリア"
        case .fashion, .beauty: "ファッションエリア"
        case .medical: "メディカルエリア"
        case .transport: "トランスポートエリア"
        case .travel: "トラベルエリア"
        case .subscription: "デジタルエリア"
        case .gift: "ギフトエリア"
        case .other: "ミステリーエリア"
        }
    }

    var color: Color {
        switch self {
        case .food: Color(red: 0.86, green: 0.38, blue: 0.28)
        case .cafe: Color(red: 0.65, green: 0.47, blue: 0.29)
        case .transport: Color(red: 0.82, green: 0.64, blue: 0.20)
        case .daily: Color(red: 0.37, green: 0.62, blue: 0.45)
        case .fashion: Color(red: 0.79, green: 0.40, blue: 0.54)
        case .entertainment: Color(red: 0.52, green: 0.40, blue: 0.78)
        case .education: Color(red: 0.27, green: 0.49, blue: 0.73)
        case .beauty: Color(red: 0.46, green: 0.74, blue: 0.82)
        case .medical: Color(red: 0.35, green: 0.72, blue: 0.66)
        case .travel: Color(red: 0.29, green: 0.62, blue: 0.75)
        case .subscription: Color(red: 0.18, green: 0.60, blue: 0.61)
        case .gift: Color(red: 0.83, green: 0.42, blue: 0.41)
        case .housing: Color(red: 0.46, green: 0.55, blue: 0.34)
        case .other: Color(red: 0.49, green: 0.51, blue: 0.56)
        }
    }

    var uiColor: UIColor {
        UIColor(color)
    }

    var keywords: [String] {
        switch self {
        case .food:
            ["スーパー", "セブン", "ローソン", "ファミマ", "イオン", "西友", "食品", "弁当", "おにぎり", "お茶", "飲み物", "パン", "惣菜", "寿司", "ラーメン", "レストラン", "マクドナルド", "モス"]
        case .cafe:
            ["スターバックス", "スタバ", "ドトール", "タリーズ", "カフェ", "喫茶", "コーヒー", "ラテ", "ベーカリー"]
        case .transport:
            ["JR", "Suica", "PASMO", "電車", "地下鉄", "バス", "タクシー", "ガソリン", "駐輪", "高速"]
        case .daily:
            ["日用品", "洗剤", "ティッシュ", "ドラッグ", "マツモトキヨシ", "ウエルシア", "スギ薬局", "ロフト", "無印", "ホームセンター"]
        case .fashion:
            ["ユニクロ", "GU", "ZARA", "服", "シャツ", "靴", "バッグ", "アパレル"]
        case .entertainment:
            ["TOHO", "シネマ", "映画", "ライブ", "カラオケ", "ゲーム", "イベント", "展覧会", "美術館", "チケット"]
        case .education:
            ["紀伊國屋", "書店", "本", "文房具", "ノート", "講座", "資格", "教材", "学校", "図書館", "学習"]
        case .beauty:
            ["美容", "コスメ", "化粧", "ヘア", "サロン", "ネイル", "スパ"]
        case .medical:
            ["病院", "診療", "クリニック", "薬", "医療", "処方", "歯科", "眼科"]
        case .travel:
            ["ホテル", "旅行", "航空", "JAL", "ANA", "新幹線", "宿泊", "旅館", "空港", "観光"]
        case .subscription:
            ["Netflix", "Spotify", "Amazon", "iCloud", "YouTube", "サブスク", "配信", "アプリ", "通信"]
        case .gift:
            ["プレゼント", "ギフト", "花", "贈り物", "誕生日", "祝い", "手土産"]
        case .housing:
            ["家賃", "電気", "ガス", "水道", "光熱", "固定費"]
        case .other:
            ["その他", "不明", "雑費"]
        }
    }

    var buildingNames: [String] {
        switch self {
        case .food: ["市場", "レストラン街", "スーパーマーケット", "スイーツショップ", "自販機通り"]
        case .cafe: ["カフェ通り", "ベーカリー", "休憩広場", "ロースタリー", "小さな喫茶店"]
        case .transport: ["駅前広場", "バスロータリー", "線路区画", "タクシースタンド", "サイクルポート"]
        case .daily: ["住宅街", "薬局前商店", "生活センター", "ホームストア", "公園通り"]
        case .fashion: ["ショップ街", "ブティック", "テーラー", "靴屋横丁", "商業モール"]
        case .entertainment: ["映画館", "ライブハウス", "ゲームセンター", "劇場", "イベントホール"]
        case .education: ["図書館", "学校", "研究所", "文具店", "学習センター"]
        case .beauty: ["美容院", "スパ", "コスメショップ", "ネイルサロン", "ヘアスタジオ"]
        case .medical: ["病院", "診療所", "薬局", "ヘルスセンター", "救護ステーション"]
        case .travel: ["ホテル", "空港デッキ", "観光案内所", "港", "ゲストハウス"]
        case .subscription: ["電波塔", "データセンター", "配信スタジオ", "ガジェット店", "クラウド棟"]
        case .gift: ["花屋", "ギフトショップ", "記念広場", "カード店", "ラッピング工房"]
        case .housing: ["住宅棟", "発電所", "水道施設", "管理センター", "灯りの通り"]
        case .other: ["空き地", "倉庫", "謎の施設", "小さな広場", "作業場"]
        }
    }
}

struct ReceiptItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var price: Int
    var category: ExpenseCategory
}

struct ReceiptRecord: Identifiable, Codable, Hashable {
    var id = UUID()
    var storeName: String
    var storeAddress: String?
    var storePhone: String?
    var receiptNumber: String?
    var purchasedAt: Date
    var totalAmount: Int
    var taxAmount: Int
    var paymentMethod: String
    var category: ExpenseCategory
    var items: [ReceiptItem]
    var rawOCRText: String
    var memo: String?
    var imageFileName: String?
}

struct ReceiptDraft: Identifiable, Hashable {
    var id = UUID()
    /// Set when the draft edits an existing record instead of creating a new one.
    var recordID: UUID?
    var image: UIImage?
    var rawOCRText: String
    var storeName: String
    var storeAddress: String
    var storePhone: String
    var receiptNumber: String
    var purchasedAt: Date
    var totalAmount: Int
    var taxAmount: Int
    var paymentMethod: String
    var category: ExpenseCategory
    var items: [ReceiptItem]
    var memo: String
}

struct BuildingModel: Identifiable, Hashable {
    var id: ExpenseCategory { category }
    var category: ExpenseCategory
    var name: String
    var level: Int
    var relatedAmount: Int
    var relatedCount: Int
    var firstDate: Date
    var latestDate: Date
}

struct CityModel: Hashable {
    var level: Int
    var population: Int
    var title: String
    var cityType: String
    var totalAmount: Int
    var todayAmount: Int
    var buildings: [BuildingModel]
    var residentComment: String
}
