import Foundation

/// JS 回傳的搜尋結果（對應 ExtractionScripts.parseResults）
private struct RawSearchResult: Decodable {
    struct RawCabin: Decodable {
        var cabinType: String
        var cabinCredits: Int
    }
    var cabins: [RawCabin]
    var noCabin: Bool
    var totalPortChargesTWD: Int?
    var departureDate: String?
    var returnDate: String?
}

private struct RawActionResult: Decodable {
    var ok: Bool?
    var picked: String?
    var clicked: String?
    var dateClicked: Bool?
    var reason: String?
    var calendarOpen: Bool?
}

private struct RawFormState: Decodable {
    var comboboxCount: Int
    var port: String
    var itinerary: String
    var pax: String
    var dateValue: String
    var hasDateInput: Bool
    var searchFound: Bool
    var searchEnabled: Bool
    var path: String
}

private struct RawCalendarState: Decodable {
    var calendarOpen: Bool
    var header: String
    var dates: [String]
}

private struct RawResultsState: Decodable {
    var ready: Bool
    var path: String
}


private struct RawFastOffer: Decodable {
    var port: String
    var itinerary: String
    var departureDate: String
    var cabinType: String
    var cabinCredits: Int
    var totalPortChargesTWD: Int?
    var currency: String?
    var portOffset: Bool?
    var portOffsetCredits: Int?
    var allotmentId: Int?
    var gratuityChargeId: Int?
    var itineraryId: Int?
    var forexId: Int?
    var nonMemberSurchargeId: Int?
    var recordUpdatedTime: String?
}

private struct RawFastDebug: Decodable {
    var tokenFound: Bool?
    var ports: Int?
    var selectedPorts: [String]?
    var cabinItems: Int?
    var missingCredits: Int?
    var firstCabinKeys: [String]?
    var itineraries: [String: Int]?
}

private struct RawFastResult: Decodable {
    var offers: [RawFastOffer]
    var checked: Int
    var errors: [String]
    var debug: RawFastDebug?
    var cancelled: Bool?
}

private struct RawFastPoll: Decodable {
    var done: Bool
    var progress: String
    var result: String?
}

/// 自動掃描：在已登入的 WebView 裡操作官方搜尋表單（Ant Design 自訂下拉），
/// 逐港口 → 行程 → 可選日期查詢，讀取結果頁艙型與扣分。只查詢，不訂房、不付款。
///
/// 流程要點（依 2026-12-13 實站查證）：
/// - 表單在首頁；搜尋後跳到 /booking，改條件會殘留舊結果，
///   所以每個日期都重新載入首頁、重填表單再查。
/// - 行程清單在選完港口後非同步載入，需輪詢等選項穩定。
/// - 日曆可選日期先一次收集（逐月翻），再逐日查詢；
///   查某日需重開日曆並翻月到該日所在月份。
/// - 結果非同步載入，輪詢最長約 15 秒。
/// 每一步失敗都在進度訊息寫明卡在哪一步，方便截圖除錯。
@MainActor
final class CabinScanner {
    private let session: WebSession
    private var cancelled = false

    init(session: WebSession) {
        self.session = session
    }

    func cancel() {
        cancelled = true
        Task { @MainActor in
            _ = await session.evaluateJSON(ExtractionScripts.fastScanCancel, as: RawActionResult.self)
        }
    }

    /// 先快速掃描（直接打官方資料接口，數秒完成）；
    /// 快速掃描完全失敗（0 間且有錯誤）才退回逐頁 UI 掃描。
    func scan(config: ScanConfig,
              progress: @escaping (ScanProgress) -> Void) async -> [CabinOffer] {
        cancelled = false
        if let fast = await fastScan(config: config, progress: progress) {
            return fast
        }
        if cancelled {
            progress(ScanProgress(message: "掃描已取消", checkedSailings: 0,
                                  foundCabins: 0, isRunning: false))
            return []
        }
        return await scanViaUI(config: config, progress: progress)
    }

    private func fastScan(config: ScanConfig,
                          progress: @escaping (ScanProgress) -> Void) async -> [CabinOffer]? {
        progress(ScanProgress(message: "快速掃描中…", checkedSailings: 0,
                              foundCabins: 0, isRunning: true))
        session.load(WebSession.homeURL)
        await session.waitForLoad()
        await sleep(seconds: 1.0)
        let portsJSON: [[String: Any]] = Array(config.ports)
            .map { ["raw": $0.rawValue, "patterns": $0.matchPatterns] }
        let cfg: [String: Any] = ["ports": portsJSON,
                                  "passengers": config.passengers,
                                  "months": max(1, config.monthsToScan)]
        guard let cfgData = try? JSONSerialization.data(withJSONObject: cfg),
              let cfgText = String(data: cfgData, encoding: .utf8) else { return nil }
        let started = await session.evaluateJSON(
            ExtractionScripts.fastScanStart(configJSON: cfgText), as: RawActionResult.self)
        guard started?.ok == true else {
            progress(ScanProgress(message: "快速掃描啟動失敗，改用逐頁掃描…",
                                  checkedSailings: 0, foundCabins: 0, isRunning: true))
            return nil
        }
        var result: RawFastResult?
        for _ in 0..<360 { // 最長約 180 秒
            if cancelled {
                _ = await session.evaluateJSON(ExtractionScripts.fastScanCancel, as: RawActionResult.self)
            }
            await sleep(seconds: 0.5)
            guard let poll = await session.evaluateJSON(
                ExtractionScripts.fastScanPoll, as: RawFastPoll.self) else { continue }
            if !poll.done {
                progress(ScanProgress(message: poll.progress, checkedSailings: 0,
                                      foundCabins: 0, isRunning: true))
                continue
            }
            if let text = poll.result, let data = text.data(using: .utf8) {
                result = try? JSONDecoder().decode(RawFastResult.self, from: data)
            }
            break
        }
        guard let result else {
            progress(ScanProgress(message: "快速掃描逾時，改用逐頁掃描…",
                                  checkedSailings: 0, foundCabins: 0, isRunning: true))
            return nil
        }
        if result.offers.isEmpty && (!result.errors.isEmpty || result.checked == 0) {
            let dbg = result.debug
            let detail = "token:\(dbg?.tokenFound == true ? "有" : "無") 港口:\(dbg?.ports ?? 0) 艙房資料:\(dbg?.cabinItems ?? 0) 錯誤:\(result.errors.prefix(2).joined(separator: "；"))"
            progress(ScanProgress(message: "快速掃描失敗（\(detail)），改用逐頁掃描…",
                                  checkedSailings: result.checked, foundCabins: 0, isRunning: true))
            return nil
        }
        let offers: [CabinOffer] = result.offers.compactMap { raw in
            let port = DeparturePort(rawValue: raw.port)
            return CabinOffer(port: port, itinerary: raw.itinerary,
                              departureDate: raw.departureDate, returnDate: nil,
                              cabinType: raw.cabinType, cabinCredits: raw.cabinCredits,
                              totalPortChargesTWD: raw.totalPortChargesTWD,
                              passengers: config.passengers,
                              portChargesOffsetByCredits: raw.portOffset, portChargesCreditsNeeded: raw.portOffsetCredits,
                              allotmentId: raw.allotmentId, gratuityChargeId: raw.gratuityChargeId,
                              itineraryId: raw.itineraryId, forexId: raw.forexId,
                              nonMemberSurchargeId: raw.nonMemberSurchargeId,
                              recordUpdatedTime: raw.recordUpdatedTime)
        }
        var seenIDs = Set<String>()
        let deduped = offers.filter { seenIDs.insert($0.id).inserted }
        // 保留官方回傳順序（房型照網站由上到下），只照日期排
        let sorted = deduped
            .enumerated().sorted {
                if $0.element.departureDate != $1.element.departureDate {
                    return $0.element.departureDate < $1.element.departureDate
                }
                return $0.offset < $1.offset
            }.map { $0.element }
        var message = cancelled ? "掃描已取消" : "快速掃描完成"
        if let dbg = result.debug {
            let itinText = (dbg.itineraries ?? [:]).map { "\($0.key):\($0.value)條" }.sorted().joined(separator: " ")
            message += "（行程 \(itinText)，查了 \(result.checked) 個航次）"
            if !result.errors.isEmpty {
                message += " 錯誤：\(result.errors.prefix(2).joined(separator: "；"))"
            }
        }
        if let missing = result.debug?.missingCredits, missing > 0 {
            message += "（\(missing) 間扣分欄位未辨識，顯示 0，請截圖回報）"
        }
        progress(ScanProgress(message: message, checkedSailings: result.checked,
                              foundCabins: sorted.count, isRunning: false))
        return sorted
    }

    private func scanViaUI(config: ScanConfig,
                           progress: @escaping (ScanProgress) -> Void) async -> [CabinOffer] {
        cancelled = false
        var offers: [CabinOffer] = []
        var checked = 0
        var failures: [String] = []

        func report(_ message: String, running: Bool = true) {
            progress(ScanProgress(message: message,
                                  checkedSailings: checked,
                                  foundCabins: offers.count,
                                  isRunning: running))
        }

        for port in config.ports {
            if cancelled { break }
            report("正在掃描\(port.displayName)出發的行程…")

            // 先讀行程清單：載入首頁 → 選港口 → 等行程選項載入
            guard await loadHomeAndSelectPort(port, report: { report($0) }) else {
                failures.append("\(port.displayName)：找不到港口選單")
                continue
            }
            let itineraries = await readItineraryOptions()
            if itineraries.isEmpty {
                failures.append("\(port.displayName)：行程清單為空")
                report("\(port.displayName)：行程清單為空，請截圖回報")
                continue
            }
            report("\(port.displayName)：共 \(itineraries.count) 條行程，開始逐條掃描")

            for itinerary in itineraries {
                if cancelled { break }
                report("\(port.displayName)｜\(itinerary)")

                // 填表單收集可選日期
                guard await fillForm(port: port, itinerary: itinerary,
                                     passengers: config.passengers, report: { report($0) }) else {
                    failures.append("\(port.displayName)｜\(itinerary)：表單填寫失敗")
                    continue
                }
                let dates = await collectDates(months: max(1, config.monthsToScan))
                if dates.isEmpty {
                    failures.append("\(port.displayName)｜\(itinerary)：日曆無可選日期")
                    report("\(port.displayName)｜\(itinerary)：日曆無可選日期")
                    continue
                }
                report("\(port.displayName)｜\(itinerary)：\(dates.count) 個可選日期，逐日查詢")

                for dateText in dates {
                    if cancelled { break }
                    checked += 1
                    report("\(port.displayName)｜\(itinerary)｜\(dateText)")

                    // 每個日期都用全新表單狀態，避免舊結果殘留
                    guard await fillForm(port: port, itinerary: itinerary,
                                         passengers: config.passengers, report: { report($0) }) else {
                        failures.append("\(dateText)：表單填寫失敗")
                        continue
                    }
                    guard await pickDateByAdvancing(dateText) else {
                        failures.append("\(dateText)：日曆找不到該日期")
                        report("\(port.displayName)｜\(itinerary)｜\(dateText)：日曆找不到該日期")
                        continue
                    }
                    // 等搜尋按鈕可用
                    var searchEnabled = false
                    for _ in 0..<10 {
                        if let state = await formState(), state.searchEnabled {
                            searchEnabled = true
                            break
                        }
                        await sleep(seconds: 0.5)
                    }
                    guard searchEnabled else {
                        failures.append("\(dateText)：搜尋按鈕未啟用")
                        report("\(port.displayName)｜\(itinerary)｜\(dateText)：搜尋按鈕未啟用（欄位未選完）")
                        continue
                    }
                    let click = await session.evaluateJSON(
                        ExtractionScripts.clickSearch, as: RawActionResult.self)
                    guard click?.ok == true else {
                        failures.append("\(dateText)：搜尋按鈕點不到")
                        continue
                    }

                    // 輪詢結果載入，最長約 15 秒
                    var ready = false
                    for _ in 0..<30 {
                        await sleep(seconds: 0.5)
                        if let state = await session.evaluateJSON(
                            ExtractionScripts.resultsState, as: RawResultsState.self),
                           state.ready {
                            ready = true
                            break
                        }
                    }
                    guard ready else {
                        failures.append("\(dateText)：搜尋結果逾時")
                        report("\(port.displayName)｜\(itinerary)｜\(dateText)：搜尋結果逾時")
                        continue
                    }
                    await sleep(seconds: 0.8) // 等卡片完全渲染

                    if let raw = await session.evaluateJSON(
                        ExtractionScripts.parseResults, as: RawSearchResult.self),
                       !raw.noCabin {
                        for cabin in raw.cabins {
                            offers.append(CabinOffer(
                                port: port,
                                itinerary: itinerary,
                                departureDate: dateText,
                                returnDate: raw.returnDate,
                                cabinType: cabin.cabinType,
                                cabinCredits: cabin.cabinCredits,
                                totalPortChargesTWD: raw.totalPortChargesTWD,
                                passengers: config.passengers,
                                portChargesOffsetByCredits: nil
                            ))
                        }
                    }
                    await sleep(seconds: 0.8) // 禮貌性間隔
                }
            }
        }

        var unique: [String: CabinOffer] = [:]
        for offer in offers { unique[offer.id] = offer }
        let sorted = unique.values.sorted {
            if $0.port.displayName != $1.port.displayName {
                return $0.port.displayName < $1.port.displayName
            }
            if $0.departureDate != $1.departureDate {
                return $0.departureDate < $1.departureDate
            }
            return $0.cabinCredits < $1.cabinCredits
        }
        var finalMessage = cancelled ? "掃描已取消" : "掃描完成"
        if !failures.isEmpty {
            finalMessage += "（\(failures.count) 步失敗：\(failures.prefix(3).joined(separator: "；"))）"
        }
        progress(ScanProgress(message: finalMessage,
                              checkedSailings: checked,
                              foundCabins: sorted.count,
                              isRunning: false))
        return sorted
    }

    // MARK: - 表單操作

    private func formState() async -> RawFormState? {
        await session.evaluateJSON(ExtractionScripts.formState, as: RawFormState.self)
    }

    /// 載入首頁並等表單出現（combobox >= 3）。
    private func loadHome(report: (String) -> Void) async -> Bool {
        session.load(WebSession.homeURL)
        await session.waitForLoad()
        for _ in 0..<20 {
            if let state = await formState(), state.comboboxCount >= 3 {
                return true
            }
            await sleep(seconds: 0.5)
        }
        report("找不到搜尋表單（可能未登入或網站改版），請截圖回報")
        return false
    }

    /// 開下拉 → 等選項出現 → 點選 → 驗證已選文字；失敗重試一次。
    private func selectOption(comboboxIndex: Int,
                              patterns: [String],
                              exact: Bool) async -> Bool {
        for _ in 0..<2 {
            _ = await session.evaluateJSON(
                ExtractionScripts.openCombobox(comboboxIndex), as: RawActionResult.self)
            // 等選項載入（行程清單是非同步的）
            var options: [String] = []
            for _ in 0..<16 {
                await sleep(seconds: 0.5)
                options = await session.evaluateJSON(
                    ExtractionScripts.dropdownOptions, as: [String].self) ?? []
                if !options.isEmpty { break }
            }
            if options.isEmpty { continue }
            let click = await session.evaluateJSON(
                ExtractionScripts.clickOption(patterns: patterns, exact: exact),
                as: RawActionResult.self)
            guard click?.ok == true, let picked = click?.picked else { continue }
            // 驗證選取文字真的進了欄位
            for _ in 0..<6 {
                await sleep(seconds: 0.4)
                if let state = await formState() {
                    let selected = [state.port, state.itinerary, state.pax][comboboxIndex]
                    if selected == picked || selected.contains(picked) || picked.contains(selected) && !selected.isEmpty {
                        return true
                    }
                }
            }
            // 點到了但欄位沒更新，重試
        }
        return false
    }

    private func loadHomeAndSelectPort(_ port: DeparturePort,
                                       report: (String) -> Void) async -> Bool {
        guard await loadHome(report: { report($0) }) else { return false }
        let ok = await selectOption(comboboxIndex: 0,
                                    patterns: port.matchPatterns, exact: false)
        if !ok { report("\(port.displayName)：找不到港口選單，請截圖回報") }
        return ok
    }

    /// 讀行程清單：開行程下拉，輪詢到選項數量穩定為止。
    private func readItineraryOptions() async -> [String] {
        _ = await session.evaluateJSON(
            ExtractionScripts.openCombobox(1), as: RawActionResult.self)
        var previous: [String] = []
        var stableRounds = 0
        for _ in 0..<20 {
            await sleep(seconds: 0.5)
            let options = await session.evaluateJSON(
                ExtractionScripts.dropdownOptions, as: [String].self) ?? []
            let itineraries = options.filter { isItineraryText($0) }
            if !itineraries.isEmpty && itineraries == previous {
                stableRounds += 1
                if stableRounds >= 2 { break }
            } else {
                stableRounds = 0
            }
            previous = itineraries
        }
        _ = await session.evaluateJSON(
            ExtractionScripts.closeDropdowns, as: RawActionResult.self)
        return previous
    }

    private func isItineraryText(_ text: String) -> Bool {
        if text.contains("晚") { return true }
        return text.range(of: #"\d+\s*N\b"#, options: .regularExpression) != nil
    }

    /// 載入首頁並填好港口 / 行程 / 人數（不含日期）。
    private func fillForm(port: DeparturePort,
                          itinerary: String,
                          passengers: Int,
                          report: (String) -> Void) async -> Bool {
        guard await loadHome(report: { report($0) }) else { return false }
        guard await selectOption(comboboxIndex: 0,
                                 patterns: port.matchPatterns, exact: false) else {
            report("\(port.displayName)：找不到港口選單")
            return false
        }
        guard await selectOption(comboboxIndex: 1,
                                 patterns: [itinerary], exact: true) else {
            report("\(port.displayName)｜\(itinerary)：行程選不到")
            return false
        }
        guard await selectOption(comboboxIndex: 2,
                                 patterns: ["\(passengers)"], exact: true) else {
            report("\(port.displayName)：人數選不到")
            return false
        }
        return true
    }

    /// 開日曆，逐月收集可選日期（最多 months 個月，翻不動就停）。
    private func collectDates(months: Int) async -> [String] {
        guard await openCalendar() else { return [] }
        var all = Set<String>()
        var lastHeader = ""
        for _ in 0..<months {
            if cancelled { break }
            var state: RawCalendarState?
            for _ in 0..<10 {
                state = await session.evaluateJSON(
                    ExtractionScripts.calendarState, as: RawCalendarState.self)
                if let state, state.calendarOpen { break }
                await sleep(seconds: 0.4)
            }
            guard let state, state.calendarOpen else { break }
            if state.header == lastHeader && !all.isEmpty {
                break // 翻月沒前進
            }
            lastHeader = state.header
            let before = all.count
            all.formUnion(state.dates)
            if all.count == before && !all.isEmpty {
                // 這個月沒有新日期，可能已到可查範圍尾端，再翻一次確認
            }
            let next = await session.evaluateJSON(
                ExtractionScripts.calendarNextMonth, as: RawActionResult.self)
            if next?.ok != true { break }
            await sleep(seconds: 0.6)
        }
        _ = await session.evaluateJSON(
            ExtractionScripts.closeDropdowns, as: RawActionResult.self)
        return all.sorted()
    }

    private func openCalendar() async -> Bool {
        for _ in 0..<2 {
            _ = await session.evaluateJSON(
                ExtractionScripts.openCalendar, as: RawActionResult.self)
            for _ in 0..<10 {
                await sleep(seconds: 0.4)
                if let state = await session.evaluateJSON(
                    ExtractionScripts.calendarState, as: RawCalendarState.self),
                   state.calendarOpen {
                    return true
                }
            }
        }
        return false
    }

    /// 開日曆並逐月翻到目標日期所在月份後點選。
    private func pickDateByAdvancing(_ dateText: String) async -> Bool {
        guard await openCalendar() else { return false }
        for _ in 0..<24 {
            let pick = await session.evaluateJSON(
                ExtractionScripts.pickDate(dateText), as: RawActionResult.self)
            if pick?.ok == true {
                await sleep(seconds: 0.5)
                return true
            }
            if pick?.reason == "disabled" { return false }
            let next = await session.evaluateJSON(
                ExtractionScripts.calendarNextMonth, as: RawActionResult.self)
            if next?.ok != true { return false }
            await sleep(seconds: 0.6)
        }
        return false
    }

    private func sleep(seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}
