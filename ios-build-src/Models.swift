import Foundation

// MARK: - 出發港口

struct DeparturePort: Hashable, Codable, Identifiable {
    var rawValue: String
    var id: String { rawValue }
    init(rawValue: String) { self.rawValue = rawValue }
    static let keelung = DeparturePort(rawValue: "Keelung")
    static let kaohsiung = DeparturePort(rawValue: "Kaohsiung")
    static let singapore = DeparturePort(rawValue: "Singapore")
    static let portKlang = DeparturePort(rawValue: "Port Klang")
    static let allCases: [DeparturePort] = [.keelung, .kaohsiung, .singapore, .portKlang]
    var displayName: String {
        switch rawValue {
        case "Keelung": return "基隆"
        case "Kaohsiung": return "高雄"
        case "Singapore": return "新加坡"
        case "Port Klang": return "巴生港"
        default: return rawValue
        }
    }
    var matchPatterns: [String] {
        switch rawValue {
        case "Keelung": return ["Keelung", "基隆", "12-KEL", "KEL"]
        case "Kaohsiung": return ["Kaohsiung", "高雄", "13-KHH", "KHH"]
        case "Singapore": return ["Singapore", "新加坡", "SGSIN"]
        case "Port Klang": return ["Port Klang", "巴生", "MYKUL"]
        default: return [rawValue]
        }
    }
}

// MARK: - 帳戶資訊（從官方網站頁面文字擷取）

struct AccountInfo: Codable, Equatable {
    var memberName: String?
    var tier: String?
    /// 客房積分餘額（Cabin Credits）
    var cabinCredits: Int?
    /// 客房積分到期日（網站顯示原文）
    var cabinCreditsExpiry: String?
    /// 獎賞積分（Rewards Points，HKD）
    var rewardsPoints: Double?
    /// 等級積分（Tier Points，HKD）
    var tierPoints: Double?
    var updatedAt: Date = Date()
}

// MARK: - 已訂房間

struct Booking: Codable, Identifiable, Equatable {
    var id: String { bookingNumber }
    var bookingNumber: String
    var vessel: String?
    var departingPort: String?
    var itinerary: String?
    var departureDate: String?
    var status: String?
    var cabinType: String?
    /// 扣除的客房積分（詳情頁才有，列表頁通常沒有）
    var cabinCreditsUsed: Int?
    /// 港務費是否以客房積分抵扣（詳情頁付款明細才看得到）
    var portChargesPaidByCredits: Bool?
}

// MARK: - 掃描到的艙房

struct CabinOffer: Codable, Identifiable, Equatable {
    var id: String {
        "\(port.rawValue)|\(itinerary)|\(departureDate)|\(cabinType)|\(passengers)"
    }

    var port: DeparturePort
    var itinerary: String
    /// 出發日期（網站顯示原文，例如 16 Dec 2026 或 2026-12-16）
    var departureDate: String
    var returnDate: String?
    /// 艙型原文（Interior / Oceanview / Balcony / Standby 等）
    var cabinType: String
    /// 扣除客房積分
    var cabinCredits: Int
    /// 港務費總額（TWD，依人數加總）
    var totalPortChargesTWD: Int?
    var passengers: Int
    /// 港務費可否以客房積分抵扣：搜尋結果頁看不到，
    /// 只有付款明細才會出現，所以預設 nil（未知），UI 必須標示需於付款明細確認。
    var portChargesOffsetByCredits: Bool?
    /// 港務費抵扣需要的客房積分（查得到時）
    var portChargesCreditsNeeded: Int?
    var allotmentId: Int?
    var gratuityChargeId: Int?
    var itineraryId: Int?
    var forexId: Int?
    var nonMemberSurchargeId: Int?
    var recordUpdatedTime: String?

    /// 艙型繁體中文名稱
    var cabinTypeDisplayName: String {
        // 完整顯示官方房型名稱，不簡化
        return cabinType
    }

    /// 用來比對「新房 / 扣分變少」的簽名（不含扣分）
    var signature: String {
        "\(port.rawValue)|\(itinerary)|\(departureDate)|\(cabinType)|\(passengers)"
    }
}

// MARK: - 掃描設定

struct ScanConfig: Equatable {
    var ports: Set<DeparturePort> = [.keelung, .kaohsiung]
    var passengers: Int = 2
    /// 掃描未來幾個月（網站日曆能切到哪就掃到哪，上限由此控制）
    var monthsToScan: Int = 3
}

// MARK: - 掃描進度

struct ScanProgress: Equatable {
    var message: String = ""
    var checkedSailings: Int = 0
    var foundCabins: Int = 0
    var isRunning: Bool = false
}
