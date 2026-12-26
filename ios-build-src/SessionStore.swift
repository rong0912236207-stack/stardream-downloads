import Foundation
import Security

/// 使用者自行儲存的會員帳號（暱稱 + 會員編號 + PIN）。
/// 只存在 iPhone Keychain，不進 UserDefaults、不寫檔案、不上傳、不記錄 log。
struct SavedAccount: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var nickname: String
    var membershipID: String
    var pin: String
}

/// Keychain 存取：整份帳號清單 JSON 存為一筆 generic password。
enum KeychainAccounts {
    private static let service = "stardream-cabin-saved-accounts"
    private static let account = "savedAccounts"

    static func load() -> [SavedAccount] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let accounts = try? JSONDecoder().decode([SavedAccount].self, from: data) else {
            return []
        }
        return accounts
    }

    static func save(_ accounts: [SavedAccount]) {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            var addQuery = query
            for (key, value) in attributes { addQuery[key] = value }
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }
}

/// App 全域狀態：登入狀態、帳戶資訊、訂房、掃描結果與設定。
@MainActor
final class SessionStore: ObservableObject {
    let webSession = WebSession()

    @Published var isLoggedIn: Bool = false
    @Published var account: AccountInfo?
    @Published var bookings: [Booking] = []
    @Published var offers: [CabinOffer] = []
    @Published var scanConfig = ScanConfig()
    @Published var scanProgress = ScanProgress()
    @Published var lastScanDate: Date?
    @Published var statusMessage: String?
    /// 已儲存帳號（Keychain），登入頁點選自動填入官方登入欄位
    @Published var availablePorts: [DeparturePort] = []
    @Published var savedAccounts: [SavedAccount] = KeychainAccounts.load()

    private var scanner: CabinScanner?

    // 通知設定（存在 UserDefaults，非敏感資料）
    @Published var notifyNewCabins: Bool {
        didSet { UserDefaults.standard.set(notifyNewCabins, forKey: "notifyNewCabins") }
    }
    @Published var notifyPointsDrop: Bool {
        didSet { UserDefaults.standard.set(notifyPointsDrop, forKey: "notifyPointsDrop") }
    }

    init() {
        self.notifyNewCabins = UserDefaults.standard.object(forKey: "notifyNewCabins") as? Bool ?? true
        self.notifyPointsDrop = UserDefaults.standard.object(forKey: "notifyPointsDrop") as? Bool ?? true
    }

    private struct LoginCheck: Decodable {
        var loggedIn: Bool
        var path: String
    }

    private struct RawAccount: Decodable {
        var memberName: String?
        var tier: String?
        var cabinCredits: Int?
        var cabinCreditsExpiry: String?
        var rewardsPoints: Double?
        var tierPoints: Double?
        var debugPath: String?
        var debugLines: String?
    }

    /// 登入頁載入後檢查是否已登入（使用者在官方頁面自己完成驗證）。
    func refreshLoginState() async {
        if let check = await webSession.evaluateJSON(ExtractionScripts.checkLoggedIn,
                                                     as: LoginCheck.self) {
            isLoggedIn = check.loggedIn
        }
    }

    /// 前往「我的帳戶」擷取餘額與訂房列表。
    /// 官方頁面是非同步載入，初次可能空白，所以等待後重試幾次。
    func refreshAccountAndBookings() async {
        statusMessage = "正在讀取我的帳戶…"
        webSession.load(WebSession.myAccountURL)
        await webSession.waitForLoad()

        var rawAccount: RawAccount?
        var rawBookings: [Booking] = []
        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            // 官方頁面先顯示 0 佔位，數秒後才填真值，所以每輪都重讀
            if let parsedAccount = await webSession.evaluateJSON(ExtractionScripts.parseAccount,
                                                                 as: RawAccount.self) {
                if rawAccount == nil || parsedAccount.tier != nil || (parsedAccount.cabinCredits ?? 0) > 0 {
                    rawAccount = parsedAccount
                }
            }
            _ = await webSession.evaluateJSON(ExtractionScripts.clickBookingTabs, as: LoginCheck.self)
            try? await Task.sleep(nanoseconds: 800_000_000)
            let parsed = await webSession.evaluateJSON(ExtractionScripts.parseBookings,
                                                       as: [Booking].self) ?? []
            if !parsed.isEmpty {
                rawBookings = parsed
            }
            if rawAccount?.tier != nil && !rawBookings.isEmpty {
                break
            }
        }

        if rawAccount == nil {
            rawAccount = RawAccount(memberName: nil, tier: nil, cabinCredits: nil,
                                    cabinCreditsExpiry: nil, rewardsPoints: nil, tierPoints: nil,
                                    debugPath: nil, debugLines: nil)
        }
        if let raw = rawAccount {
            account = AccountInfo(memberName: raw.memberName,
                                  tier: raw.tier,
                                  cabinCredits: raw.cabinCredits,
                                  cabinCreditsExpiry: raw.cabinCreditsExpiry,
                                  rewardsPoints: raw.rewardsPoints,
                                  tierPoints: raw.tierPoints,
                                  updatedAt: Date())
        }
        bookings = rawBookings
        await refreshLoginState()
        if !isLoggedIn {
            statusMessage = "尚未登入，請先在官方頁面登入"
        } else if account?.cabinCredits == nil {
            statusMessage = "帳戶資料讀取不到（頁面：\(rawAccount?.debugPath ?? "?")）請按重新整理再試"
        } else {
            statusMessage = nil
        }
    }

    func refreshPorts() async {
        webSession.load(WebSession.homeURL)
        await webSession.waitForLoad()
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        _ = await webSession.evaluateJSON(ExtractionScripts.listPortsStart, as: LoginCheck.self)
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let poll = await webSession.evaluateJSON(ExtractionScripts.listPortsPoll, as: OffsetPoll.self),
                  poll.done, let text = poll.result,
                  let data = text.data(using: .utf8),
                  let names = try? JSONDecoder().decode([String].self, from: data), !names.isEmpty else { continue }
            availablePorts = names.map { DeparturePort(rawValue: $0) }
            scanConfig.ports = scanConfig.ports.intersection(Set(availablePorts))
            if scanConfig.ports.isEmpty, let first = availablePorts.first { scanConfig.ports = [first] }
            return
        }
    }

    func startScan() async {
        guard isLoggedIn else {
            statusMessage = "請先登入官方網站"
            return
        }
        let scanner = CabinScanner(session: webSession)
        self.scanner = scanner
        scanProgress = ScanProgress(message: "開始掃描…", isRunning: true)
        let results = await scanner.scan(config: scanConfig) { [weak self] progress in
            self?.scanProgress = progress
        }
        offers = results
        lastScanDate = Date()
    }

    @Published var offsetResults: [String: String] = [:]
    @Published var offsetChecking: Set<String> = []
    @Published var needsLogin = false

    private struct OffsetPoll: Decodable { var done: Bool; var result: String?; var step: String? }
    private struct OffsetResult: Decodable {
        var ok: Bool
        var credit_card: Bool?
        var rwcc_points: Bool?
        var genting_points: Bool?
        var error: String?
    }

    /// 查單一航程付款方式：API 建草稿讀 port_charge_mode，查完取消，不跳官網
    func checkPortOffset(offer: CabinOffer) async {
        let key = offer.departureDate + "|" + offer.itinerary
        offsetChecking.insert(key)
        defer { offsetChecking.remove(key) }
        let payload: [String: Any] = [
            "departureDate": offer.departureDate,
            "itinerary": offer.itinerary,
            "port": offer.port.displayName,
            "rawPort": offer.port.rawValue
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return }
        _ = await webSession.evaluateJSON(ExtractionScripts.paymentPageCheck(offerJSON: text),
                                          as: OffsetPoll.self)
        var lastStep = ""
        for _ in 0..<240 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let p = await webSession.evaluateJSON(ExtractionScripts.paymentPagePoll, as: OffsetPoll.self), let st = p.step { lastStep = st }
            guard let poll = await webSession.evaluateJSON(ExtractionScripts.paymentPagePoll,
                                                           as: OffsetPoll.self), poll.done,
                  let resultText = poll.result,
                  let resultData = resultText.data(using: .utf8),
                  let result = try? JSONDecoder().decode(OffsetResult.self, from: resultData) else { continue }
            if result.ok {
                offsetResults[key] = "💰 港務費付款方式："
                    + ((result.credit_card ?? false) ? "✅信用卡 " : "❌信用卡 ")
                    + ((result.rwcc_points ?? false) ? "✅客房積分 " : "❌客房積分 ")
                    + ((result.genting_points ?? false) ? "✅獎賞積分" : "❌獎賞積分")
            } else {
                let err = result.error ?? "進不到付款頁"
                offsetResults[key] = (err.contains("429") || err.lowercased().contains("too many requests"))
                    ? "官方暫時擋住查詢（查太頻繁），不是程式壞掉。請等幾分鐘再查，不要連續按"
                    : "查不到付款方式（" + err + "）"
            }
            return
        }
        offsetResults[key] = "查付款方式逾時（卡在：" + lastStep + "），請再試一次"
    }

    func cancelScan() {
        scanner?.cancel()
    }

    func logout() async {
        await webSession.logout()
        isLoggedIn = false
        account = nil
        bookings = []
        offers = []
    }

    // MARK: - 已儲存帳號

    func upsertSavedAccount(_ account: SavedAccount) {
        if let index = savedAccounts.firstIndex(where: { $0.id == account.id }) {
            savedAccounts[index] = account
        } else {
            savedAccounts.append(account)
        }
        KeychainAccounts.save(savedAccounts)
    }

    func deleteSavedAccounts(at offsets: IndexSet) {
        savedAccounts.remove(atOffsets: offsets)
        KeychainAccounts.save(savedAccounts)
    }

    private struct FillResult: Decodable {
        var ok: Bool
        var idFilled: Bool
        var pinFilled: Bool
    }

    /// 把已儲存帳號填入官方登入頁欄位；不自動送出，驗證與登入由使用者自己按。
    func fillLoginFields(with account: SavedAccount) async -> Bool {
        let result = await webSession.evaluateJSON(
            ExtractionScripts.fillLoginFields(membershipID: account.membershipID, pin: account.pin),
            as: FillResult.self)
        return result?.ok == true
    }
}
