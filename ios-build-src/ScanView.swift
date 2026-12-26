import SwiftUI
import UIKit

struct ScanView: View {
    @EnvironmentObject private var session: SessionStore
    @State private var showingLogin = false
    @State private var showingResults = false
    @State private var scanningPorts = false
    @State private var portScanMessage: String? = nil
    @State private var estimator = ScanProgressEstimator()
    @State private var stopping = false
    @State private var history: [ScanHistoryEntry] = ScanHistoryStore.load()
    @State private var lastHistoryScanDate: Date? = nil

    var body: some View {
        NavigationStack {
            List {
                Section("出發港口（可多選）") {
                    if scanningPorts {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("掃描港口中，請稍等…").font(.headline).bold()
                        }
                        .padding(.vertical, 6)
                    } else if session.availablePorts.isEmpty {
                        Button(session.isLoggedIn ? "掃描目前港口" : "先登入再掃描港口") {
                            if session.isLoggedIn { scanPorts() }
                            else { showingLogin = true }
                        }
                        .font(.headline).bold()
                    } else {
                        ForEach(session.availablePorts) { port in
                            Toggle(DesktopSync.portDisplay(port.rawValue), isOn: portBinding(port))
                        }
                        Button("重新掃描港口") { scanPorts() }
                    }
                    if let portScanMessage, !scanningPorts {
                        Text(portScanMessage)
                            .font(.subheadline).bold()
                            .foregroundStyle(portScanMessage.hasPrefix("✅") ? .green : .red)
                    }
                }

                Section("人數") {
                    Picker("人數", selection: $session.scanConfig.passengers) {
                        ForEach(1...4, id: \.self) { count in
                            Text("\(count) 人").tag(count)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("掃描範圍") {
                    Stepper(value: $session.scanConfig.monthsToScan, in: 1...3) {
                        Text("掃描未來 \(session.scanConfig.monthsToScan) 個月")
                    }
                }

                Section {
                    if session.scanProgress.isRunning {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                ProgressView()
                                Text("\(session.scanProgress.message)（\(Int(estimator.percent.rounded()))%）")
                                    .font(.subheadline).bold()
                            }
                            ProgressView(value: estimator.percent, total: 100)
                                .tint(Theme.navy)
                                .animation(.easeInOut(duration: 0.4), value: estimator.percent)
                            if let checked = ScanProgressEstimator.checkedCount(session.scanProgress.message) {
                                Text("已查詢 \(checked) 個航次，找到 \(ScanProgressEstimator.foundCount(session.scanProgress.message) ?? 0) 間房")
                                    .font(.footnote)
                                    .foregroundStyle(.black)
                            }
                            if stopping {
                                Text("正在停止…已查到的結果會保留")
                                    .font(.subheadline).bold()
                                    .foregroundStyle(.red)
                            } else {
                                Button("停止掃描", role: .destructive) {
                                    stopping = true
                                    session.cancelScan()
                                }
                                .font(.headline).bold()
                            }
                        }
                    } else {
                        Button {
                            if session.isLoggedIn {
                                estimator.reset()
                                stopping = false
                                PayCheckStore.shared.reset()
                                Task {
                                    await session.startScan()
                                    // startScan 回來後 offers/lastScanDate 才更新完，在這裡存歷史與開結果頁最準
                                    saveHistoryIfNeeded()
                                    if !session.offers.isEmpty {
                                        showingResults = true
                                    }
                                    // 已訂班次標示需要訂房紀錄；結果頁先開，背景補讀
                                    if session.bookings.isEmpty {
                                        await session.refreshAccountAndBookings()
                                    }
                                }
                            } else {
                                showingLogin = true
                            }
                        } label: {
                            Label(session.isLoggedIn ? "開始自動掃描" : "先登入再掃描",
                                  systemImage: "magnifyingglass")
                                .font(.title3).bold()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.navy)
                        .disabled(session.scanConfig.ports.isEmpty)

                        if let last = session.lastScanDate {
                            Text("上次掃描：\(last.formatted(date: .abbreviated, time: .shortened))，共 \(session.offers.count) 間房")
                                .font(.footnote)
                                .foregroundStyle(.black)
                        }
                        if !session.offers.isEmpty {
                            Button {
                                showingResults = true
                            } label: {
                                Label("查看掃描結果（\(session.offers.count) 間房）", systemImage: "list.bullet.rectangle")
                                    .font(.headline).bold()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.bordered)
                            .tint(Theme.pink)
                        }
                    }
                }

                if !history.isEmpty {
                    Section("🕘 最近搜尋紀錄") {
                        ForEach(history) { entry in
                            Text("・\(entry.time)｜\(entry.ports)｜\(entry.pax)人｜未來\(entry.months)個月｜查到 \(entry.count) 個航次")
                                .font(.subheadline)
                                .foregroundStyle(.black)
                        }
                    }
                }

                if session.offers.isEmpty && !session.scanProgress.isRunning && session.lastScanDate != nil {
                    Section {
                        Text("這次掃描沒有找到可兌換的房間。日期可選不代表有房，建議換港口或人數再掃一次。")
                            .font(.footnote)
                            .foregroundStyle(.black)
                    }
                }
            }
            .navigationTitle("查房間")
            .cruiseBackground()
            .sheet(isPresented: $showingLogin) {
                LoginView()
            }
            .fullScreenCover(isPresented: $showingResults) {
                ScanResultsView(session: session)
            }
            .onChange(of: session.scanProgress.message) { _, message in
                if session.scanProgress.isRunning {
                    _ = estimator.update(message: message)
                }
            }
            .onChange(of: session.scanProgress.isRunning) { wasRunning, isRunning in
                if isRunning {
                    estimator.reset()
                    _ = estimator.update(message: session.scanProgress.message)
                }
                if wasRunning && !isRunning {
                    estimator.finish()
                    stopping = false
                    saveHistoryIfNeeded()
                    if !session.offers.isEmpty {
                        showingResults = true
                    }
                }
            }
            .onChange(of: session.needsLogin) { _, needs in
                if needs { showingLogin = true; session.needsLogin = false }
            }
        }
    }

    private func saveHistoryIfNeeded() {
        guard let last = session.lastScanDate, last != lastHistoryScanDate else { return }
        lastHistoryScanDate = last
        let ports = session.scanConfig.ports
            .map { DesktopSync.portDisplay($0.rawValue) }
            .sorted()
            .joined(separator: "、")
        let count = Set(session.offers.map { $0.departureDate + "|" + $0.port.rawValue + "|" + $0.itinerary }).count
        history = ScanHistoryStore.save(ports: ports,
                                        pax: session.scanConfig.passengers,
                                        months: session.scanConfig.monthsToScan,
                                        count: count)
    }

    private func scanPorts() {
        guard !scanningPorts else { return }
        scanningPorts = true
        portScanMessage = nil
        let hadPorts = !session.availablePorts.isEmpty
        Task {
            await session.refreshPorts()
            if !hadPorts { session.scanConfig.ports = [] }
            scanningPorts = false
            if session.availablePorts.isEmpty {
                portScanMessage = "❌ 港口掃描不到，請先登入再試一次"
            } else {
                portScanMessage = "✅ 已掃描到 \(session.availablePorts.count) 個港口，請勾選要查的港口"
            }
        }
    }

    private func portBinding(_ port: DeparturePort) -> Binding<Bool> {
        Binding(
            get: { session.scanConfig.ports.contains(port) },
            set: { isOn in
                if isOn {
                    session.scanConfig.ports.insert(port)
                } else {
                    session.scanConfig.ports.remove(port)
                }
            }
        )
    }
}

/// 日期勾選晶片（桌面 dateFilter/shareDates 的 checkbox，手機改大按鈕好按）
struct DateChipsView: View {
    let dates: [String]
    @Binding var selection: Set<String>

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(dates, id: \.self) { date in
                let on = selection.contains(date)
                Button {
                    if on { selection.remove(date) } else { selection.insert(date) }
                } label: {
                    Text((on ? "☑ " : "☐ ") + date)
                        .font(.subheadline).bold()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(on ? .white : Theme.navy)
                        .background(on ? Theme.navy : Color(red: 1.0, green: 0.97, blue: 0.98),
                                    in: Capsule())
                        .overlay(Capsule().stroke(Color(red: 1.0, green: 0.78, blue: 0.87), lineWidth: 1.5))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}

/// 掃描結果獨立頁：掃完自動跳出，返回回到掃描頁；篩選/日期勾選/匯出/圖片/查看付款方式都在這頁
struct ScanResultsView: View {
    @ObservedObject var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var maxCredits = 0
    @State private var weekendOnly = false
    @State private var selectedDates: Set<String> = []
    @State private var shareDates: Set<String> = []
    @State private var copied = false
    @State private var shareImage: UIImage? = nil
    @State private var generatingImage = false
    @ObservedObject private var terminals = TerminalsStore.shared
    @ObservedObject private var payStore = PayCheckStore.shared

    var body: some View {
        NavigationStack {
            List {
                Section("篩選") {
                    Picker("扣分上限", selection: $maxCredits) {
                        Text("全部").tag(0)
                        Text("扣 1 分").tag(1)
                        Text("扣 2 分以內").tag(2)
                        Text("扣 3 分以內").tag(3)
                        Text("扣 4 分以內").tag(4)
                    }
                    Toggle("只看週五六日出發", isOn: $weekendOnly)
                }
                Section("📅 只看這些出發日期（不勾＝全部）") {
                    if !allMonths.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(allMonths, id: \.self) { month in
                                    Button("\(month) 整月全選") {
                                        selectedDates = Set(allDates.filter { $0.hasPrefix(month) })
                                    }
                                    .buttonStyle(.bordered)
                                    .font(.subheadline).bold()
                                }
                                Button("清除日期篩選") { selectedDates = [] }
                                    .buttonStyle(.bordered)
                                    .font(.subheadline).bold()
                            }
                        }
                    }
                    DateChipsView(dates: allDates, selection: $selectedDates)
                }
                Section("🖼️ 分享圖片要包含的日期（不勾＝全部）") {
                    DateChipsView(dates: allDates, selection: $shareDates)
                }
                Section {
                    Button {
                        UIPasteboard.general.string = exportText
                        copied = true
                    } label: {
                        Label("📋 匯出結果（複製文字，貼到 LINE 傳送）", systemImage: "doc.on.doc")
                            .font(.headline).bold()
                    }
                    if copied {
                        Text("✅ 結果已複製，可貼到 LINE 分享")
                            .font(.subheadline).bold()
                            .foregroundStyle(.green)
                    }
                    Button {
                        makeShareImage()
                    } label: {
                        if generatingImage {
                            HStack { ProgressView(); Text("產生圖片中…").font(.headline).bold() }
                        } else {
                            Label("🖼️ 存成圖片分享（PNG 圖片檔）", systemImage: "photo")
                                .font(.headline).bold()
                        }
                    }
                    .disabled(generatingImage || imageGroups.isEmpty)
                }
                if groupedOffers.isEmpty {
                    Section {
                        Text("目前篩選條件下沒有航次，放寬扣分上限、取消週末篩選或清除日期篩選再看。")
                            .font(.body)
                            .foregroundStyle(.black)
                    }
                } else {
                    Section {
                        ForEach(groupedOffers) { group in
                            CabinDateRow(offers: group.offers,
                                         session: session,
                                         terminalLabel: terminalLabel(for: group.offers.first),
                                         isBooked: isBooked(group.offers.first),
                                         payStore: payStore)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        }
                    }
                }
            }
            .navigationTitle("掃描結果（共 \(groupedOffers.count) 個航次）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Label("返回", systemImage: "chevron.left")
                            .font(.headline).bold()
                    }
                }
            }
            .cruiseBackground()
            .task { await terminals.loadIfNeeded() }
            .sheet(isPresented: Binding(get: { shareImage != nil },
                                         set: { if !$0 { shareImage = nil } })) {
                if let shareImage {
                    ActivityShareSheet(items: [shareImage])
                }
            }
        }
    }

    private var allDates: [String] {
        Array(Set(session.offers.map { $0.departureDate })).sorted()
    }

    private var allMonths: [String] {
        Array(Set(allDates.map { String($0.prefix(7)) })).sorted()
    }

    private var bookedDates: Set<String> {
        Set(session.bookings
            .map { DesktopSync.fmtBookingDate($0.departureDate) }
            .filter { DesktopSync.isISODate($0) })
    }

    private func isBooked(_ offer: CabinOffer?) -> Bool {
        guard let offer else { return false }
        return bookedDates.contains(offer.departureDate)
    }

    /// ⚓哪上哪下自己一排；非基隆出發不標、查不到不標
    private func terminalLabel(for offer: CabinOffer?) -> String? {
        guard let offer else { return nil }
        return terminals.label(date: offer.departureDate,
                               itineraryName: offer.itinerary,
                               portRaw: offer.port.rawValue)
    }

    /// 同一日期（同港口、同行程）的幾種房間放在一起，照日期排序；已預訂排第一（桌面 groups）
    private var groupedOffers: [CabinDateGroup] {
        var map: [String: [CabinOffer]] = [:]
        var order: [String] = []
        for offer in session.offers {
            if maxCredits > 0 && offer.cabinCredits > maxCredits { continue }
            if weekendOnly && !isWeekend(offer.departureDate) { continue }
            if !selectedDates.isEmpty && !selectedDates.contains(offer.departureDate) { continue }
            let key = offer.departureDate + "|" + offer.port.rawValue + "|" + offer.itinerary
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(offer)
        }
        var groups = order.compactMap { key in map[key].map { CabinDateGroup(id: key, offers: $0) } }
        groups.sort { a, b in
            let bookedA = isBooked(a.offers.first)
            let bookedB = isBooked(b.offers.first)
            if bookedA != bookedB { return bookedA }
            let da = a.offers.first?.departureDate ?? ""
            let db = b.offers.first?.departureDate ?? ""
            if da != db { return da < db }
            let pa = a.offers.first?.port.displayName ?? ""
            let pb = b.offers.first?.port.displayName ?? ""
            if pa != pb { return pa < pb }
            return (a.offers.first?.itinerary ?? "") < (b.offers.first?.itinerary ?? "")
        }
        return groups
    }

    /// 圖片分享的班次：目前篩選結果再依分享日期勾選（桌面 shareImage）
    private var imageGroups: [CabinDateGroup] {
        groupedOffers.filter { group in
            shareDates.isEmpty || shareDates.contains(group.offers.first?.departureDate ?? "")
        }
    }

    private func isWeekend(_ dateText: String) -> Bool {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: dateText) else { return false }
        let weekday = Calendar.current.component(.weekday, from: date)
        return weekday == 1 || weekday == 6 || weekday == 7
    }

    private var exportText: String {
        var s = "小新郵輪助手結果\n"
        for group in groupedOffers {
            guard let first = group.offers.first else { continue }
            s += "\n"
            if isBooked(first) { s += "🧾 您已預訂這班\n" }
            s += "\(first.departureDate)・\(DesktopSync.portDisplay(first.port.rawValue))出發\n"
            s += DesktopSync.zhText(first.itinerary) + "\n"
            if let tl = terminalLabel(for: first) { s += tl + "\n" }
            for offer in group.offers {
                let zh = DesktopSync.zhText(offer.cabinTypeDisplayName)
                s += "\(zh)（\(DesktopSync.occupancy(zh))）\n"
            }
            s += "扣 \(first.cabinCredits) 積分\n"
            if first.portChargesOffsetByCredits == true {
                s += "✅ 港務費可用客房積分折抵\n"
            }
            if let charges = first.totalPortChargesTWD {
                s += "港務費 NT$\(charges)\n"
            }
        }
        return s
    }

    private func makeShareImage() {
        generatingImage = true
        let lines = shareLines
        Task { @MainActor in
            let renderer = ImageRenderer(content: ShareImageContent(lines: lines))
            renderer.scale = 2
            shareImage = renderer.uiImage
            generatingImage = false
        }
    }

    /// 圖片內容逐行（桌面 shareImage 的 lines）
    private var shareLines: [ShareLine] {
        var lines = [ShareLine(text: "🚢 小新郵輪助手 掃描結果", bold: true, size: 22)]
        for group in imageGroups {
            guard let first = group.offers.first else { continue }
            lines.append(ShareLine(text: "", bold: false, size: 12))
            if isBooked(first) {
                lines.append(ShareLine(text: "🧾 您已預訂這班", bold: true, size: 16))
            }
            lines.append(ShareLine(text: "📅 \(first.departureDate)・\(DesktopSync.portDisplay(first.port.rawValue))出發", bold: true, size: 18))
            lines.append(ShareLine(text: "🚢 " + DesktopSync.zhText(first.itinerary), bold: false, size: 16))
            if let tl = terminalLabel(for: first) {
                lines.append(ShareLine(text: tl, bold: false, size: 15))
            }
            for offer in group.offers {
                let zh = DesktopSync.zhText(offer.cabinTypeDisplayName)
                lines.append(ShareLine(text: "🛏 \(zh)（\(DesktopSync.occupancy(zh))）", bold: false, size: 15))
            }
            var creditLine = "⭐ 扣 \(first.cabinCredits) 積分"
            if let charges = first.totalPortChargesTWD {
                creditLine += "　💰 港務費 NT$\(charges)"
            }
            lines.append(ShareLine(text: creditLine, bold: true, size: 16))
            if first.portChargesOffsetByCredits == true {
                lines.append(ShareLine(text: "✅ 港務費可用客房積分折抵", bold: false, size: 15))
            }
        }
        return lines
    }
}

struct ShareLine {
    let text: String
    let bold: Bool
    let size: CGFloat
}

struct ShareImageContent: View {
    let lines: [ShareLine]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line.text.isEmpty ? " " : line.text)
                    .font(.system(size: line.size, weight: line.bold ? .heavy : .regular))
                    .foregroundStyle(line.bold ? Color(red: 0.07, green: 0.23, blue: 0.36)
                                               : Color(red: 0.15, green: 0.20, blue: 0.22))
            }
        }
        .padding(24)
        .frame(width: 450, alignment: .leading)
        .background(Color.white)
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct CabinDateGroup: Identifiable {
    let id: String
    let offers: [CabinOffer]
}

/// 同一日期只顯示一次：日期、行程、港務費各一次，下面列出有的房型（含人數）與扣分
struct CabinDateRow: View {
    let offers: [CabinOffer]
    @ObservedObject var session: SessionStore
    var terminalLabel: String? = nil
    var isBooked: Bool = false
    @ObservedObject var payStore: PayCheckStore

    private var payKey: String {
        offers.first.map { payStore.key(for: $0) } ?? ""
    }

    var body: some View {
        if let first = offers.first {
            VStack(alignment: .leading, spacing: 9) {
                if isBooked {
                    Text("🧾 您已預訂這班")
                        .font(.headline).bold()
                        .foregroundStyle(Color(red: 0.48, green: 0.32, blue: 0.0))
                        .padding(.horizontal, 14).padding(.vertical, 5)
                        .background(Color(red: 1.0, green: 0.95, blue: 0.80), in: Capsule())
                        .overlay(Capsule().stroke(Color(red: 1.0, green: 0.82, blue: 0.40), lineWidth: 2))
                }
                Text("📅 \(first.departureDate)・\(DesktopSync.portDisplay(first.port.rawValue))出發")
                    .font(.title3).bold()
                Text("🚢 " + DesktopSync.zhText(first.itinerary))
                    .font(.body)
                    .bold()
                    .foregroundStyle(Color(red: 0.05, green: 0.25, blue: 0.65))
                if let terminalLabel {
                    Text(terminalLabel)
                        .font(.headline).bold()
                        .foregroundStyle(Color(red: 0.05, green: 0.35, blue: 0.55))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Color(red: 0.88, green: 0.95, blue: 1.0), in: Capsule())
                }
                FlowPills(names: offers.map { $0.cabinTypeDisplayName })
                Text("⭐ 扣 \(first.cabinCredits) 積分")
                    .font(.title3).bold()
                    .foregroundStyle(.red)
                if let charges = first.totalPortChargesTWD {
                    Text("💰 港務費：NT$\(charges)（\(first.passengers) 人合計）")
                        .font(.subheadline)
                        .foregroundStyle(.black)
                }
                if first.portChargesOffsetByCredits == true {
                    Text("✅ 港務費可用客房積分折抵")
                        .font(.subheadline).bold()
                        .foregroundStyle(.green)
                }
                ItinerarySectionView(date: first.departureDate,
                                     port: first.port.rawValue,
                                     itineraryName: first.itinerary)
                if payStore.checking.contains(payKey) {
                    HStack {
                        ProgressView()
                        Text("查看付款方式（查詢中…\(payStore.steps[payKey] ?? "")）")
                            .font(.subheadline).bold()
                    }
                } else if payStore.cooldownLeft > 0 {
                    Text(payStore.cooldownLeft > 3 ? "查看付款方式（官方暫時擋住，請等 \(payStore.cooldownLeft) 秒再查）" : "查看付款方式（準備中，請等 \(payStore.cooldownLeft) 秒）")
                        .font(.subheadline).bold()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color(red: 0.94, green: 0.94, blue: 0.96), in: Capsule())
                } else if payStore.isCheckingAny {
                    Text("查看付款方式（查詢中，請稍等）")
                        .font(.subheadline).bold()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color(red: 0.94, green: 0.94, blue: 0.96), in: Capsule())
                } else {
                    Button {
                        Task { await payStore.check(session: session, offer: first) }
                    } label: {
                        Text("查看付款方式（港務費能不能用積分抵）" + (payStore.results[payKey] != nil ? " ✓已查詢" : ""))
                            .font(.subheadline).bold()
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Color(red: 0.90, green: 0.96, blue: 1.0), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                if let result = payStore.results[payKey] {
                    Text(result)
                        .font(.subheadline).bold()
                        .foregroundStyle(Color(red: 0.05, green: 0.35, blue: 0.20))
                        .textSelection(.enabled)
                }
                if let failure = payStore.failures[payKey] {
                    Text(failure)
                        .font(.subheadline).bold()
                        .foregroundStyle(.red)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.black)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color(red: 0.85, green: 0.90, blue: 0.97), lineWidth: 1))
            .shadow(color: .black.opacity(0.07), radius: 8, y: 3)
        }
    }
}

/// 房型藥丸標籤：一般藍底、皇宮紫、行政金；含人數範圍
struct FlowPills: View {
    let names: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                pill(name)
            }
        }
    }

    private func pill(_ name: String) -> some View {
        let zh = DesktopSync.zhText(name)
        return HStack(spacing: 6) {
                    Text("🛏 " + zh)
                    Text(DesktopSync.occupancy(zh))
                        .foregroundStyle(zh.contains("皇宮") ? Color(red: 1.0, green: 0.90, blue: 0.60)
                                                             : Color(red: 0.42, green: 0.24, blue: 0.57))
                }
                .font(.subheadline).bold()
                .foregroundStyle(zh.contains("皇宮") ? .white : (zh.contains("行政") ? Color(red: 0.45, green: 0.30, blue: 0.0) : Theme.navy))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(zh.contains("皇宮") ? Color(red: 0.55, green: 0.0, blue: 0.75) : (zh.contains("行政") ? Color(red: 1.0, green: 0.82, blue: 0.40) : Color(red: 0.90, green: 0.96, blue: 1.0)), in: Capsule())
    }
}


// MARK: - 桌面同步（iOS v4.6：查付款每筆查完重載官方頁清連線池＋鎖 3 秒準備中，真 429 冷卻 60 秒，同安卓 v3.41）
// 本檔集中放桌面版已驗證的邏輯移植：中文對照、房型人數、航程表/碼頭資料、
// 付款方式金額擷取（PAYJS）、查看乘客（PASSJS）、首頁官網航班（HOMEJS）。
// 航程表、碼頭、中文對照與三段 JS 均由桌面 desktop-index.html 逐字抽取，未自行編造。
// 只查詢：不訂房、不付款；付款查詢建的草稿查完取消（同桌面）。

enum DesktopSync {
    // 中文對照（桌面 ZH_MAP，順序照桌面：長詞在前）
    static let zhMap: [(String, String)] = [
        ("Star Navigator", "探索星號"),
        ("Genting Dream", "雲頂夢號"),
        ("Port Klang", "巴生港"),
        ("Hong Kong", "香港"),
        ("Keelung", "基隆"),
        ("Kaohsiung", "高雄"),
        ("Singapore", "新加坡"),
        ("Naha", "那霸"),
        ("Miyakojima", "宮古島"),
        ("Ishigaki", "石垣島"),
        ("Motobu", "本部町"),
        ("Sasebo", "佐世保"),
        ("Kagoshima", "鹿兒島"),
        ("Kumamoto", "熊本"),
        ("Nagasaki", "長崎"),
        ("Fukuoka", "福岡"),
        ("Kochi", "高知"),
        ("Wakayama", "和歌山"),
        ("Osaka", "大阪"),
        ("Kobe", "神戶"),
        ("Tokyo", "東京"),
        ("Yokohama", "橫濱"),
        ("Shimizu", "清水"),
        ("Busan", "釜山"),
        ("Seogwipo", "西歸浦"),
        ("Jeju", "濟州"),
        ("Palace Suite", "皇宮套房"),
        ("Palace Deluxe", "皇宮豪華"),
        ("Executive Suite", "行政套房"),
        ("Deluxe Balcony", "豪華露台"),
        ("Balcony Stateroom", "露台客房"),
        ("Ocean View Stateroom", "海景客房"),
        ("Oceanview Stateroom", "海景客房"),
        ("Interior Stateroom", "內側客房"),
        ("Inside Stateroom", "內側客房"),
        ("Family Stateroom", "家庭客房"),
        ("Connecting Stateroom", "連通客房"),
        ("Stateroom", "客房"),
        ("Cabin", "客房"),
        ("Suite", "套房"),
        ("Balcony", "露台"),
        ("Ocean View", "海景"),
        ("Oceanview", "海景"),
        ("Interior", "內側"),
        ("Inside", "內側"),
        ("Deluxe", "豪華"),
        ("Executive", "行政"),
        ("Palace", "皇宮"),
        ("Family", "家庭"),
        ("Connecting", "連通"),
        ("Accessible", "無障礙"),
        ("Premium", "尊貴"),
        ("Standard", "標準"),
        ("Completed", "已完成"),
        ("Upcoming", "即將出發"),
        ("Confirmed", "已確認"),
        ("Cancelled", "已取消"),
        ("Canceled", "已取消"),
        ("Pending", "待處理"),
        ("Standby", "候補中"),
        ("Waitlist", "候補中"),
        ("Waitlisted", "候補中"),
        ("Classic", "經典"),
        ("Silver", "銀卡"),
        ("Gold", "金卡"),
        ("Platinum", "白金卡"),
        ("Cruise", "海上遊"),
        ("Departure", "出發"),
        ("Return", "返回"),
        ("At Sea", "海上巡遊"),
        ("Sea Day", "海上巡遊"),
        ("Passengers", "乘客"),
        ("Passenger", "乘客")
    ]

    /// 官網切英文程式仍中文（桌面 zhText）
    static func zhText(_ s: String?) -> String {
        guard let s else { return "" }
        var r = s
        if r.range(of: "[A-Za-z]", options: .regularExpression) == nil { return r }
        r = regexReplace(r, pattern: "\\b(\\d+)\\s*Nights?\\b", template: "$1晚")
        r = regexReplace(r, pattern: "\\b(\\d+)N\\b", template: "$1晚")
        for (en, zh) in zhMap {
            r = r.replacingOccurrences(of: en, with: zh, options: .caseInsensitive)
        }
        r = regexReplace(r, pattern: "\\s{2,}", template: " ")
        r = regexReplace(r, pattern: "\\s*-\\s*", template: " - ")
        return r.trimmingCharacters(in: .whitespaces)
    }

    private static func regexReplace(_ s: String, pattern: String, template: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    /// 房型人數範圍：依房型名推定（桌面 occupancy，輸入先轉中文）
    static func occupancy(_ cabinName: String) -> String {
        let n = zhText(cabinName)
        if n.contains("皇宮") || n.contains("套房") { return "1-4人" }
        if n.contains("家庭") || n.contains("四人") || n.contains("4人") { return "1-4人" }
        if n.contains("三人") || n.contains("3人") { return "1-3人" }
        if n.contains("單人") || n.contains("1人") { return "1人" }
        return "1-4人"
    }

    /// 港口中文顯示（桌面 portDisplay）
    static func portDisplay(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        let r = raw
        if matches(r, "Keelung|KEL|基隆") { return "基隆" }
        if matches(r, "Kaohsiung|KHH|高雄") { return "高雄" }
        if matches(r, "Singapore|SGSIN|新加坡") { return "新加坡" }
        if matches(r, "Port Klang|MYKUL|巴生") { return "巴生港" }
        if matches(r, "Hong Kong|HKG|香港") { return "香港" }
        return zhText(r)
    }

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// yyyy-MM-dd 加天數（桌面 addDays，UTC 計算避免時區跳日）
    static func addDays(_ dateText: String, _ n: Int) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.locale = Locale(identifier: "en_US_POSIX")
        guard let d = f.date(from: dateText),
              let r = Calendar(identifier: .gregorian).date(byAdding: .day, value: n, to: d) else { return dateText }
        return f.string(from: r)
    }

    static func weekdayText(_ dateText: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.locale = Locale(identifier: "en_US_POSIX")
        guard let d = f.date(from: dateText) else { return "" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let wk = ["日", "一", "二", "三", "四", "五", "六"]
        return wk[cal.component(.weekday, from: d) - 1]
    }

    /// 訂房日期正規化成 yyyy-MM-dd（桌面 fmtBookingDate）
    static func fmtBookingDate(_ s: String?) -> String {
        let str = s ?? ""
        if let m = firstMatch(str, "(\\d{4})[-/](\\d{1,2})[-/](\\d{1,2})") {
            return "\(m[1])-\(pad2(m[2]))-\(pad2(m[3]))"
        }
        if let m = firstMatch(str, "(\\d{1,2})[\\/-](\\d{1,2})[\\/-](\\d{4})") {
            return "\(m[3])-\(pad2(m[1]))-\(pad2(m[2]))"
        }
        let months = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
                      "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12]
        if let m = firstMatch(str, "(\\d{1,2})\\s+([A-Za-z]{3,9})\\s+(\\d{4})"),
           let mon = months[String(m[2].prefix(3)).lowercased()] {
            return "\(m[3])-\(String(format: "%02d", mon))-\(pad2(m[1]))"
        }
        return str
    }

    static func isISODate(_ s: String) -> Bool {
        s.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil
    }

    private static func pad2(_ s: String) -> String { s.count < 2 ? "0" + s : s }

    static func firstMatch(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            guard let r = Range(m.range(at: i), in: s) else { return "" }
            return String(s[r])
        }
    }

    /// 航程晚數：先查內嵌航程表，再從航程名推（桌面 terminalLabel 邏輯）
    static func nights(date: String, itineraryName: String?) -> Int? {
        if let it = ItineraryData.byDate(date) { return it.days.count - 1 }
        let name = itineraryName ?? ""
        if let m = firstMatch(name, "(\\d+)\\s*(?:晚|Nights?)") { return Int(m[1]) }
        if let m = firstMatch(name, "(\\d+)N\\b") { return Int(m[1]) }
        if let m = firstMatch(name, "(\\d+)\\s*天"), let d = Int(m[1]) { return d - 1 }
        return nil
    }

    static func fmtMoney(_ amount: Double, _ currency: String?) -> String {
        let cur: String
        switch currency {
        case "TWD": cur = "NT$"
        case "HKD": cur = "HK$"
        case "SGD": cur = "S$"
        case let c?: cur = c + " "
        case nil: cur = ""
        }
        return cur + numberText(amount)
    }

    static func numberText(_ n: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "zh_TW")
        f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }
}

// MARK: - 掃描進度百分比（桌面 setProgress：只能往前、平滑）

struct ScanProgressEstimator {
    private(set) var percent: Double = 0
    private var estTotal = 0
    private var ticks = 0

    mutating func reset() {
        percent = 0
        estTotal = 0
        ticks = 0
    }

    /// 桌面算法：訊息有「已查 N 個航次」時 estTotal=max(estTotal,N+10)、pct=min(95,N/estTotal*100)；
    /// 還沒有時 pct=min(30,2+i/2)；最後 pct=max(舊pct,新pct) 不倒退。
    mutating func update(message: String) -> Double {
        ticks += 1
        let target: Double
        if let n = Self.checkedCount(message) {
            estTotal = max(estTotal, n + 10)
            target = min(95, Double(n) / Double(max(estTotal, 1)) * 100)
        } else {
            target = min(30, 2 + Double(ticks) / 2)
        }
        percent = max(percent, target)
        return percent
    }

    mutating func finish() { percent = 100 }

    static func checkedCount(_ message: String) -> Int? {
        guard let m = DesktopSync.firstMatch(message, "已查\\s*(\\d+)\\s*個航次") else { return nil }
        return Int(m[1])
    }

    static func foundCount(_ message: String) -> Int? {
        guard let m = DesktopSync.firstMatch(message, "找到\\s*(\\d+)\\s*間房") else { return nil }
        return Int(m[1])
    }
}

// MARK: - 最近5筆搜尋紀錄（桌面 saveHistory/renderHistory，本機 UserDefaults）

struct ScanHistoryEntry: Codable, Identifiable {
    var id: String { time + "|" + ports + "|" + String(pax) + "|" + String(count) }
    var time: String
    var ports: String
    var pax: Int
    var months: Int
    var count: Int
}

enum ScanHistoryStore {
    private static let key = "scanHistory"

    static func load() -> [ScanHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([ScanHistoryEntry].self, from: data) else { return [] }
        return list
    }

    @discardableResult
    static func save(ports: String, pax: Int, months: Int, count: Int) -> [ScanHistoryEntry] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_TW")
        f.dateStyle = .medium
        f.timeStyle = .short
        var h = load()
        h.insert(ScanHistoryEntry(time: f.string(from: Date()), ports: ports, pax: pax, months: months, count: count), at: 0)
        h = Array(h.prefix(5))
        if let data = try? JSONEncoder().encode(h) {
            UserDefaults.standard.set(data, forKey: key)
        }
        return h
    }
}

// MARK: - 基隆哪上哪下（港務船期表經 Cloudflare 快取，抓不到就不標）

@MainActor
final class TerminalsStore: ObservableObject {
    static let shared = TerminalsStore()
    @Published private(set) var terminals: [String: String] = [:]
    private var loading = false

    func loadIfNeeded() async {
        guard terminals.isEmpty, !loading else { return }
        loading = true
        defer { loading = false }
        guard let url = URL(string: "https://xiaoxin-chat.rong0912236207.workers.dev/terminals"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let map = obj["terminals"] as? [String: String] else { return }
        terminals = map
    }

    /// 只取西/東第一個字，標「⚓ 西上西下」；查不到回 nil 不猜（桌面 terminalLabelFor）
    func label(date: String, nights: Int?) -> String? {
        guard let dep = side(terminals[date]) else { return nil }
        if let nights, nights > 0, let ret = side(terminals[DesktopSync.addDays(date, nights)]) {
            return "⚓ \(dep)上\(ret)下"
        }
        return "⚓ \(dep)上"
    }

    func label(date: String, itineraryName: String?, portRaw: String?) -> String? {
        guard DesktopSync.portDisplay(portRaw) == "基隆" else { return nil }
        return label(date: date, nights: DesktopSync.nights(date: date, itineraryName: itineraryName))
    }

    private func side(_ term: String?) -> String? {
        guard let first = term?.first, first == "西" || first == "東" else { return nil }
        return String(first)
    }
}

// MARK: - 航程表與碼頭資料（桌面 ITIN / PIER_INFO 逐字抽取）
// 航程表：探索星號基隆出發 2026/12/11–2027/9/3（V3，2026-11-04 版），17 種航程、91 個日期。
// days 每列 [目的地, 抵港, 離港]；時間格式 船上時間(當地時間)，括號內為當地時間。
// ex 為 PDF 例外註腳：dep=啟航時間改為、ret=返港時間改為，並附註原文重點。
// 碼頭來源：2026 年日本、韓國停泊碼頭圖（2026.01.05 第一版）；
// 那霸、佐世保、釜山各有兩個可能碼頭，顯示時標示可能停靠，不假裝確定。

struct PierInfo {
    let name: String
    let addr: String
}

struct ItinException {
    var dep: String? = nil
    var ret: String? = nil
    let note: String
}

struct ItinEntry {
    let title: String
    let dates: [String]
    let days: [[String]]
    var exceptions: [String: ItinException] = [:]
}

enum ItineraryData {
    static let piers: [String: [PierInfo]] = [
        "那霸": [PierInfo(name: "若狹碼頭 NAHA CRUISE TERMINAL (NCT/TOMARI 8)", addr: "TOMARI WHARF NO. 8 /1-CHOME-28 WAKASA, NAHA, OKINAWA, JAPAN 900-0031"), PierInfo(name: "安謝新港 NAHA 2ND CRUISE BERTH (2CB)", addr: "4-CHOME-4 MINATOMACHI, NAHA, OKINAWA, JAPAN 900-0001")],
        "宮古島": [PierInfo(name: "平良港 HIRARA PORT INTERNATIONAL CRUISE TERMINAL", addr: "NISHINAKASONE-2-43, HIRARA, MIYAKOJIMA, OKINAWA, JAPAN 906-0006")],
        "石垣島": [PierInfo(name: "石垣新港 ISHIGAKI NEW CRUISES BERTH", addr: "PAINUHAMACHO, ISHIGAKI, OKINAWA, JAPAN 907-0015")],
        "本部町": [PierInfo(name: "本部港 PORT MOTOBU", addr: "5232 SAKIMOTOBU, MOTOBU, KUNIGAMI DISTRICT, OKINAWA, JAPAN 905-0225")],
        "佐世保": [PierInfo(name: "佐世保國際郵輪碼頭 SASEBO PORT INTERNATIONAL TERMINAL (URAGASHIRA PIER)", addr: "1-42, HIZUKUSHIMACHI, SASEBO, NAGASAKI, 857-0852"), PierInfo(name: "浦頭國際碼頭 URAGASHIRA INTERNATIONAL TERMINAL (URAGASHIRA PIER)", addr: "342-2 HARIOKITAMACHI, SASEBO CITY, NAGASAKI 859-3454")],
        "鹿兒島": [PierInfo(name: "鹿兒島郵輪碼頭 MARINE PORT NO.1", addr: "1 CHUO-KO SHINMACHI, KAGOSHIMA-CITY, 890-0076")],
        "熊本": [PierInfo(name: "八代港 YATSUSHIRO CRUISE TERMINAL (YATSUSHIRO GAIKO WHARF NO.0)", addr: "1-25, SHINMINATOMACHI, YATSUSHIROSHI, KUMAMOTO, 866-0034")],
        "長崎": [PierInfo(name: "松枝碼頭 MATSUGAE PIER", addr: "7-16 MATSUGAEMACHI, NAGASAKI, 850-0921")],
        "福岡": [PierInfo(name: "福岡中央碼頭5號 CHUO WHARF NO.5", addr: "24 OKIHAMA-CHO, HAKATA-KU, FUKUOKA CITY, FUKUOKA, 812-0031")],
        "高知": [PierInfo(name: "高知港郵輪碼頭 KOCHI PORT CRUISE TERMINAL", addr: "4705, SHINKOU, NIIDA, KOCHI-CITY, KOCHI, 781-0112")],
        "和歌山": [PierInfo(name: "和歌山西濱碼頭5號&3號 NISHIHAMA WHARF NO. 5 & 3", addr: "1660-634, NISHIHAMA, WAKAYAMA CITY 641-0036")],
        "大阪": [PierInfo(name: "天保山郵輪碼頭 TEMPOZAN OSAKA CRUISE TERMINAL (WHARF NO.3)", addr: "11-8, CHIKKO 3-CHOME, MINATO-KU, OSAKA-SHI 552-0021")],
        "神戶": [PierInfo(name: "神戶港郵輪碼頭 KOBE PORT TERMINAL (SHINKO PIER NO.4Q1/2)", addr: "4-5, SHINKO-CHO, CHUO-KU, KOBE 650-0041 JAPAN")],
        "東京(橫濱)": [PierInfo(name: "新港碼頭 SHINKO PIER", addr: "2-14-1 SHINKO, NAKA-KU, YOKOHAMA CITY 231-0001")],
        "清水": [PierInfo(name: "清水港（日之出2號） SHIMIZU MARINE TERMINAL (HINODE WHARF NO.2 BERTH)", addr: "10-80, HINODE-CHO, SHIMIZU-WARD, SHIZUOKA-CITY 424-0922")],
        "釜山": [PierInfo(name: "釜山港國際客運碼頭1號 BUSAN PORT INTERNATIONAL PASSENGER TERMINAL NO.1 (BPIT)", addr: "206, CHUNGJANG-DAERO, DONG-GU, BUSAN, KOREA 48751"), PierInfo(name: "釜山國際郵輪碼頭 BUSAN INTERNATIONAL CRUISE TERMINAL (BICT)", addr: "17 HAEYANG-RO 301BEON-GIL, YEONGDO-GU, BUSAN, KOREA 49134")],
        "濟州": [PierInfo(name: "濟州港國際客運碼頭 JEJU PORT INTERNATIONAL PASSENGER TERMINAL", addr: "191, IMHANG-RO, JEJU-SI, JEJU-DO")],
        "西歸浦": [PierInfo(name: "西歸浦江汀郵輪碼頭 SEOGWIPO-GANGJEONG CRUISE TERMINAL", addr: "261, MALJIL, ROSEOGWIPO-SI, JEJU")]
    ]

    static let entries: [ItinEntry] = [
        ItinEntry(title: "2晚那霸海上遊（週三）", dates: ["2026-12-16", "2027-01-06", "2027-01-13", "2027-01-20", "2027-02-10", "2027-02-17", "2027-03-10", "2027-03-31", "2027-04-14", "2027-04-21", "2027-05-19", "2027-06-02", "2027-06-16", "2027-06-23", "2027-07-07", "2027-07-14", "2027-07-21", "2027-08-11", "2027-08-25", "2027-09-01"], days: [["基隆", "-", "1600"], ["那霸", "1100(1200)", "2000(2100)"], ["基隆", "1500", "-"]], exceptions: ["2027-04-14": ItinException(ret: "1700", note: "航程表註腳：船將於 4 月 16 日下午 5 點返回基隆。")]),
        ItinEntry(title: "2晚那霸海上遊（週日）", dates: ["2027-04-04"], days: [["基隆", "-", "1300"], ["那霸", "0800(0900)", "1700(1800)"], ["基隆", "1200", "-"]]),
        ItinEntry(title: "2晚海上遊（週五）", dates: ["2026-12-18", "2027-01-22", "2027-02-12", "2027-03-05", "2027-03-12", "2027-03-26", "2027-04-23", "2027-05-14", "2027-06-04", "2027-06-25", "2027-07-16", "2027-08-13", "2027-08-27"], days: [["基隆", "-", "2100"], ["海上巡遊（與那國島）", "0900(1000)", "0930(1030)"], ["基隆", "1400", "-"]], exceptions: ["2027-03-12": ItinException(ret: "1900", note: "航程表註腳：船將於 3 月 14 日晚上 7 點返回基隆。")]),
        ItinEntry(title: "2晚石垣島海上遊（週五）", dates: ["2026-12-11", "2026-12-25", "2027-01-08", "2027-01-15", "2027-02-05", "2027-02-19", "2027-03-19", "2027-04-02", "2027-04-09", "2027-04-16", "2027-04-30", "2027-05-07", "2027-05-21", "2027-05-28", "2027-06-11", "2027-06-18", "2027-07-02", "2027-07-09", "2027-07-23", "2027-07-30", "2027-08-20"], days: [["基隆", "-", "2100"], ["石垣島", "0900(1000)", "1800(1900)"], ["基隆", "1400", "-"]], exceptions: ["2027-04-02": ItinException(ret: "0700", note: "航程表註腳：船將於 4 月 4 日早上 7 點返回基隆。"), "2027-04-16": ItinException(dep: "2200", note: "航程表註腳：船將於 4 月 16 日晚上 10 點從基隆啟航。"), "2027-07-30": ItinException(ret: "0900", note: "航程表註腳：船將於 8 月 1 日早上 9 點返回基隆。")]),
        ItinEntry(title: "3晚那霸海上遊（週四）– 新年航程", dates: ["2026-12-31"], days: [["基隆", "-", "1500"], ["海上巡遊", "-", "-"], ["那霸", "0800(0900)", "1800(1900)"], ["基隆", "1400", "-"]]),
        ItinEntry(title: "3晚那霸海上遊（週五）", dates: ["2027-02-26"], days: [["基隆", "-", "2000"], ["那霸", "1400(1500)", "2300(2359)"], ["海上巡遊", "-", "-"], ["基隆", "1400", "-"]]),
        ItinEntry(title: "3晚那霸海上遊（週二）", dates: ["2027-04-06"], days: [["基隆", "-", "1800"], ["那霸", "1300(1400)", "2300(2359)"], ["海上巡遊", "-", "-"], ["基隆", "1400", "-"]]),
        ItinEntry(title: "3晚那霸 - 石垣島海上遊（週日）", dates: ["2027-01-03"], days: [["基隆", "-", "1900"], ["那霸", "1400(1500)", "2300(2359)"], ["石垣島", "1300(1400)", "2200(2300)"], ["基隆", "1000", "-"]]),
        ItinEntry(title: "3晚那霸 - 宮古島海上遊（週日）", dates: ["2026-12-13", "2027-05-30", "2027-06-13", "2027-07-11", "2027-08-08", "2027-08-22"], days: [["基隆", "-", "1900"], ["那霸", "1400(1500)", "2300(2359)"], ["宮古島", "1200(1300)", "2100(2200)"], ["基隆", "1000", "-"]], exceptions: ["2027-08-08": ItinException(dep: "2000", note: "航程表註腳：船將於 8 月 8 日晚上 8 點從基隆啟航。")]),
        ItinEntry(title: "3晚宮古島 - 那霸海上遊（週日）", dates: ["2027-01-10", "2027-01-17", "2027-02-07", "2027-02-14", "2027-03-07", "2027-03-28", "2027-05-16", "2027-06-20", "2027-07-04", "2027-07-18", "2027-08-29"], days: [["基隆", "-", "2000"], ["宮古島", "0800(0900)", "1700(1800)"], ["那霸", "0600(0700)", "1500(1600)"], ["基隆", "1000", "-"]]),
        ItinEntry(title: "4晚宮古島 - 那霸 - 石垣島海上遊（週日/一）", dates: ["2026-12-27", "2027-03-01"], days: [["基隆", "-", "2000"], ["宮古島", "0800(0900)", "1700(1800)"], ["那霸", "0700(0800)", "1900(2000)"], ["石垣島", "1300(1400)", "2200(2300)"], ["基隆", "0900", "-"]], exceptions: ["2027-03-01": ItinException(ret: "1500", note: "航程表註腳：船將於 3 月 5 日下午 3 時返回基隆。")]),
        ItinEntry(title: "5晚釜山 - 佐世保 - 那霸海上遊（週日）", dates: ["2026-12-20", "2027-02-21", "2027-03-21"], days: [["基隆", "-", "1900"], ["海上巡遊", "-", "-"], ["釜山", "0900(1000)", "1900(2000)"], ["佐世保", "0600(0700)", "1500(1600)"], ["那霸", "1400(1500)", "2100(2200)"], ["基隆", "1500", "-"]], exceptions: ["2026-12-20": ItinException(dep: "2000", note: "航程表註腳：船將於 12 月 20 日晚上 8 點從基隆啟航。")]),
        ItinEntry(title: "5晚釜山 - 長崎 - 那霸海上遊（週日）", dates: ["2027-05-23", "2027-06-06"], days: [["基隆", "-", "2000"], ["海上巡遊", "-", "-"], ["釜山", "0900(1000)", "1900(2000)"], ["長崎", "0600(0700)", "1500(1600)"], ["那霸", "1300(1400)", "2000(2100)"], ["基隆", "1500", "-"]]),
        ItinEntry(title: "5晚濟州 - 佐世保 - 那霸海上遊（週日）", dates: ["2027-03-14"], days: [["基隆", "-", "2359"], ["海上巡遊", "-", "-"], ["濟州", "0900(1000)", "1900(2000)"], ["佐世保", "0600(0700)", "1500(1600)"], ["那霸", "1400(1500)", "2100(2200)"], ["基隆", "1500", "-"]]),
        ItinEntry(title: "5晚濟州 - 鹿兒島 - 那霸海上遊（週日）", dates: ["2027-04-25", "2027-05-09", "2027-07-25", "2027-08-15"], days: [["基隆", "-", "2000"], ["海上巡遊", "-", "-"], ["濟州", "0600(0700)", "1600(1700)"], ["鹿兒島", "0900(1000)", "1800(1900)"], ["那霸", "1400(1500)", "2100(2200)"], ["基隆", "1500", "-"]]),
        ItinEntry(title: "5晚福岡 - 長崎 - 那霸海上遊（週日）", dates: ["2027-05-02", "2027-06-27"], days: [["基隆", "-", "2000"], ["海上巡遊", "-", "-"], ["福岡", "0900(1000)", "1900(2000)"], ["長崎", "0600(0700)", "1500(1600)"], ["那霸", "1400(1500)", "2100(2200)"], ["基隆", "1500", "-"]]),
        ItinEntry(title: "7晚高知 - 東京 - 清水 - 大阪海上遊（週日）", dates: ["2027-08-01"], days: [["基隆", "-", "1500"], ["海上巡遊", "-", "-"], ["高知", "0800(0900)", "1700(1800)"], ["東京(橫濱)", "1300(1400)", "2300(2359)"], ["清水", "0700(0800)", "1400(1500)"], ["大阪", "0700(0800)", "1600(1700)"], ["海上巡遊", "-", "-"], ["基隆", "1500", "-"]])
    ]

    static func byDate(_ date: String) -> ItinEntry? {
        entries.first { $0.dates.contains(date) }
    }

    /// 內嵌航程表即將出發的班次（首頁官網抓不到時的誠實備援，桌面 renderPdfSailings）
    static func upcoming(limit: Int = 14) -> [(date: String, entry: ItinEntry)] {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        let today = f.string(from: Date())
        var list: [(date: String, entry: ItinEntry)] = []
        for it in entries {
            for d in it.dates where d >= today {
                list.append((date: d, entry: it))
            }
        }
        list.sort { $0.date < $1.date }
        return Array(list.prefix(limit))
    }
}

/// 「查看航程表」按鈕＋展開內容（三處共用：首頁航班、掃描結果、訂房紀錄；桌面 toggleItinEl/itineraryHtml）
struct ItinerarySectionView: View {
    let date: String
    var port: String? = "基隆"
    var itineraryName: String? = nil
    @State private var expanded = false
    @ObservedObject private var terminals = TerminalsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                expanded.toggle()
                if expanded { Task { await terminals.loadIfNeeded() } }
            } label: {
                Text(expanded ? "🗓️ 收起航程表" : "🗓️ 查看航程表")
                    .font(.subheadline).bold()
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color(red: 0.90, green: 0.96, blue: 1.0), in: Capsule())
            }
            .buttonStyle(.plain)
            if expanded {
                content
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let port, DesktopSync.portDisplay(port) != "基隆" {
            messageBox("這班不是基隆出發，內嵌航程表只含基隆出發航程，查不到對應資料，不硬湊時間，請以官方公告為準。")
        } else if let it = ItineraryData.byDate(date), let name = itineraryName,
                  let m = DesktopSync.firstMatch(name, "(\\d+)\\s*(?:晚|Nights?|N\\b)"),
                  let n = Int(m[1]), n != it.days.count - 1 {
            messageBox("這班的晚數與航程表對不上，查不到對應航程表資料，不硬湊時間，請以官方公告為準。")
        } else if let it = ItineraryData.byDate(date) {
            itineraryBox(it)
        } else {
            messageBox("這班查不到對應航程表資料（航程表只含基隆出發、2026/12/11–2027/9/3 的航程），不硬湊時間，請以官方公告為準。")
        }
    }

    private func messageBox(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.black)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(red: 0.96, green: 0.98, blue: 1.0), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(red: 0.85, green: 0.90, blue: 0.97), lineWidth: 1))
    }

    private func itineraryBox(_ it: ItinEntry) -> some View {
        let ex = it.exceptions[date]
        return VStack(alignment: .leading, spacing: 8) {
            Text("🗓️ \(it.title)｜\(date) 出發")
                .font(.headline).bold()
                .foregroundStyle(Color(red: 0.08, green: 0.40, blue: 0.66))
            if let ex {
                Text("⚠️ \(ex.note)（下表時間已照註腳調整）")
                    .font(.subheadline).bold()
                    .foregroundStyle(Color(red: 0.42, green: 0.30, blue: 0.0))
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(red: 1.0, green: 0.97, blue: 0.84), in: RoundedRectangle(cornerRadius: 8))
            }
            Text("抵港 – 離港（當地時間）／船上時間不同時另標")
                .font(.footnote).bold()
                .foregroundStyle(.secondary)
            ForEach(Array(it.days.enumerated()), id: \.offset) { i, day in
                dayRow(it: it, index: i, day: day, ex: ex)
                if i < it.days.count - 1 { Divider() }
            }
            Text("航程表來源：探索星號基隆出發航程表（2026/12/11–2027/9/3，V3 版）；括號內為當地時間。碼頭來源：2026 年日本、韓國停泊碼頭圖（2026.01.05 第一版）。行程如有更改，以官方公告為準。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.96, green: 0.98, blue: 1.0), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(red: 0.85, green: 0.90, blue: 0.97), lineWidth: 1))
    }

    private func dayRow(it: ItinEntry, index i: Int, day: [String], ex: ItinException?) -> some View {
        let dayDate = DesktopSync.addDays(date, i)
        let parts = dayDate.split(separator: "-").map(String.init)
        let md = parts.count == 3 ? "\(Int(parts[1]) ?? 0)/\(Int(parts[2]) ?? 0)" : dayDate
        var arr = day.count > 1 ? day[1] : "-"
        var dep = day.count > 2 ? day[2] : "-"
        if let ex, i == 0, let d = ex.dep { dep = d }
        if let ex, i == it.days.count - 1, let r = ex.ret { arr = r }
        let a = fmtHM(arr)
        let b = fmtHM(dep)
        let local = "\(a?.local ?? "—") – \(b?.local ?? "—")"
        let shipDiffers = (a != nil && a!.ship != a!.local) || (b != nil && b!.ship != b!.local)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(md)（週\(DesktopSync.weekdayText(dayDate))）")
                    .font(.subheadline).bold()
                    .frame(width: 92, alignment: .leading)
                Text(day.first ?? "")
                    .font(.body).bold()
                Spacer()
                Text(local)
                    .font(.body).bold()
            }
            if shipDiffers {
                Text("船上時間 \(a?.ship ?? "—") – \(b?.ship ?? "—")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 100)
            }
            pierView(it: it, dest: day.first ?? "")
                .padding(.leading, 100)
        }
    }

    @ViewBuilder
    private func pierView(it: ItinEntry, dest: String) -> some View {
        if dest == "基隆" {
            if let tl = terminals.label(date: date, nights: it.days.count - 1) {
                Text("⚓ 基隆港（\(tl.replacingOccurrences(of: "⚓ ", with: ""))）")
                    .font(.footnote)
                    .foregroundStyle(Color(red: 0.22, green: 0.28, blue: 0.33))
            } else {
                Text("⚓ 基隆港（哪上哪下依港務船期表，尚未取得）")
                    .font(.footnote)
                    .foregroundStyle(Color(red: 0.22, green: 0.28, blue: 0.33))
            }
        } else if let list = ItineraryData.piers[dest] {
            VStack(alignment: .leading, spacing: 2) {
                if list.count > 1 {
                    Text("⚠️ 可能停靠碼頭（兩個都有可能，實際以船票／船上公告為準）：")
                        .font(.footnote).bold()
                        .foregroundStyle(Theme.pink)
                } else {
                    Text("碼頭：")
                        .font(.footnote).bold()
                        .foregroundStyle(Theme.pink)
                }
                ForEach(Array(list.enumerated()), id: \.offset) { _, p in
                    Text("📍 \(p.name)")
                        .font(.footnote)
                        .foregroundStyle(Color(red: 0.22, green: 0.28, blue: 0.33))
                    Text("地址：\(p.addr)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func fmtHM(_ v: String) -> (ship: String, local: String)? {
        if v.isEmpty || v == "-" { return nil }
        guard let m = DesktopSync.firstMatch(v, "^(\\d{2})(\\d{2})(?:\\((\\d{2})(\\d{2})\\))?$") else {
            return (ship: v, local: v)
        }
        let ship = "\(m[1]):\(m[2])"
        let local = m[3].isEmpty ? ship : "\(m[3]):\(m[4])"
        return (ship: ship, local: local)
    }
}

// MARK: - 查看付款方式（金額全標，桌面 PAYJS + formatPayText）
// 金額只用官方回傳欄位（擷取清單同桌面，避開 cabin_fare 冒充）；
// 無金額欄位明標「可用，金額查不到（官方回傳沒有金額欄位）」，不可用 ❌。
// 以 1 人查並標明；查完取消草稿，不訂房、不付款。

struct PayAmount: Decodable {
    var enabled: Bool?
    var amount: Double?
    var currency: String?
}

struct PayGratuity: Decodable {
    var amount: Double?
    var currency: String?
}

struct PayResult: Decodable {
    var ok: Bool
    var credit_card: Bool?
    var rwcc_points: Bool?
    var genting_points: Bool?
    var amounts: [String: PayAmount]?
    var gratuity: PayGratuity?
    var cabinType: String?
    var error: String?
    var diag: String?
}

enum PayText {
    static func format(_ x: PayResult) -> String {
        guard x.ok else { return "" }
        let a = x.amounts ?? [:]
        func line(_ label: String, _ enabled: Bool?, _ amt: PayAmount?, _ unit: String) -> String {
            if enabled != true { return "❌ \(label)：不可用" }
            guard let amount = amt?.amount else {
                return "✅ \(label)：可用，金額查不到（官方回傳沒有金額欄位）"
            }
            if unit == "money" {
                return "✅ \(label)：\(DesktopSync.fmtMoney(amount, amt?.currency))"
            }
            return "✅ \(label)：扣 \(DesktopSync.numberText(amount)) \(unit)"
        }
        var t = "💰 港務費付款方式（以 1 人查，官方付款流程回傳）：\n"
            + line("信用卡", x.credit_card, a["credit_card"], "money") + "\n"
            + line("客房積分", x.rwcc_points, a["rwcc_points"], "分") + "\n"
            + line("獎賞積分", x.genting_points, a["genting_points"], a["genting_points"]?.currency ?? "HKD")
        if let g = x.gratuity, let amount = g.amount {
            t += "\n🧾 服務費：\(DesktopSync.fmtMoney(amount, g.currency))"
                + (x.cabinType.map { "（查詢房型：\(DesktopSync.zhText($0))；官方回傳金額，未註明每人或合計）" }
                   ?? "（官方回傳金額，未註明每人或合計）")
        } else {
            t += "\n🧾 服務費：金額查不到（官方回傳沒有服務費金額欄位）"
        }
        return t
    }
}

private struct JSPoll: Decodable {
    var done: Bool
    var result: String?
    var step: String?
    var progress: String?
}

private struct JSOk: Decodable {
    var ok: Bool?
    var result: String?
}

@MainActor
final class PayCheckStore: ObservableObject {
    static let shared = PayCheckStore()
    /// 查成功的結果保留（✓已查詢），新掃描時清除（同桌面 payChecked）
    @Published private(set) var results: [String: String] = [:]
    @Published private(set) var checking: Set<String> = []
    @Published private(set) var steps: [String: String] = [:]
    /// 查失敗的訊息（不標已查詢，可再按）
    @Published private(set) var failures: [String: String] = [:]
    /// v4.6（同安卓 v3.41）：每筆查完背景重載官方頁清 WKWebView 連線池、cookie 保留，
    /// 按鈕鎖 3 秒準備中；真 429 才冷卻 60 秒自動恢復（取代舊 20 秒冷卻）
    @Published private(set) var cooldownLeft: Int = 0
    private var cooldownTask: Task<Void, Never>?
    private var payConsecutive = 0
    private var payLastFinishAt: Date?

    var isCheckingAny: Bool { !checking.isEmpty }

    private func startCooldown(seconds: Int) {
        cooldownTask?.cancel()
        cooldownLeft = seconds
        cooldownTask = Task { @MainActor in
            while cooldownLeft > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                cooldownLeft -= 1
            }
        }
    }

    /// 後台錯誤記錄（同安卓 v3.41）：每筆查完送一筆，不記會員編號/PIN/token/姓名，失敗全吞
    private func logAppError(step: String, message: String, nth: Int, elapsedSec: Int, diag: String) {
        var sys = utsname()
        uname(&sys)
        let model = withUnsafeBytes(of: &sys.machine) { raw in
            String(cString: raw.baseAddress!.assumingMemoryBound(to: CChar.self))
        }
        let body: [String: Any] = [
            "ts": Int(Date().timeIntervalSince1970 * 1000),
            "app_version": Theme.appVersion,
            "platform": "ios",
            "model": model,
            "feature": "pay",
            "step": step,
            "message": String(message.prefix(500)),
            "elapsed_sec": elapsedSec,
            "nth": nth,
            "diag": String(diag.prefix(500))
        ]
        Task.detached {
            guard let url = URL(string: "https://xiaoxin-chat.rong0912236207.workers.dev/app-errors"),
                  let data = try? JSONSerialization.data(withJSONObject: body) else { return }
            var req = URLRequest(url: url, timeoutInterval: 3)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = data
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    func reset() {
        results = [:]
        failures = [:]
        steps = [:]
    }

    func key(for offer: CabinOffer) -> String {
        offer.departureDate + "|" + offer.itinerary
    }

    func check(session: SessionStore, offer: CabinOffer) async {
        let key = key(for: offer)
        guard checking.isEmpty, cooldownLeft <= 0 else { return }
        checking.insert(key)
        steps[key] = "開始"
        let startedAt = Date()
        var lastStep = ""
        var outcome = ""
        var outcomeDiag = ""
        var is429 = false
        defer {
            checking.remove(key)
            steps[key] = nil
            // v4.6 同安卓 v3.41 finishPayJob：後台記錄＋重載官方頁清連線池（cookie 保留）＋鎖 3 秒準備中，真 429 冷卻 60 秒
            let now = Date()
            if let last = payLastFinishAt, now.timeIntervalSince(last) > 300 { payConsecutive = 0 }
            payLastFinishAt = now
            payConsecutive += 1
            logAppError(step: lastStep, message: outcome, nth: payConsecutive,
                        elapsedSec: Int(now.timeIntervalSince(startedAt)), diag: outcomeDiag)
            session.webSession.load(WebSession.homeURL)
            startCooldown(seconds: is429 ? 60 : 3)
        }
        // 掃描已拿到的房間編號一起傳，直接建立草稿，跳過讀取港口/讀取房間重查（同安卓 v3.27+）
        var payload: [String: Any] = [
            "departureDate": offer.departureDate,
            "itinerary": offer.itinerary,
            "port": offer.port.displayName,
            "rawPort": offer.port.rawValue,
            "cabinType": offer.cabinType
        ]
        if let v = offer.allotmentId { payload["allotmentId"] = v }
        if let v = offer.gratuityChargeId { payload["gratuityChargeId"] = v }
        if let v = offer.itineraryId { payload["itineraryId"] = v }
        if let v = offer.forexId { payload["forexId"] = v }
        if let v = offer.nonMemberSurchargeId { payload["nonMemberSurchargeId"] = v }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return }
        // 帳戶/訂房背景讀取會讓官網頁面跳轉，先等它讀完再注入，避免查詢被沖掉
        for _ in 0..<40 where session.statusMessage == "正在讀取我的帳戶…" {
            steps[key] = "等帳戶資料讀完"
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        steps[key] = "開始"
        let js = DesktopScripts.payJS.replacingOccurrences(of: "\\#(offerJSON)", with: text)
        _ = await session.webSession.evaluateJSON(js, as: JSOk.self)
        for _ in 0..<160 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let poll = await session.webSession.evaluateJSON(DesktopScripts.payPoll, as: JSPoll.self) else { continue }
            if let step = poll.step, !step.isEmpty {
                lastStep = step
                steps[key] = step
            }
            guard poll.done, let resultText = poll.result,
                  let resultData = resultText.data(using: .utf8),
                  let result = try? JSONDecoder().decode(PayResult.self, from: resultData) else { continue }
            outcomeDiag = result.diag ?? ""
            if result.ok {
                results[key] = PayText.format(result)
                failures[key] = nil
                outcome = "ok " + PayText.format(result)
            } else {
                let err = result.error ?? "進不到付款頁"
                is429 = err.contains("429") || err.lowercased().contains("too many requests")
                failures[key] = is429
                    ? "官方暫時擋住查詢（查太頻繁），不是程式壞掉。請等幾分鐘再查，不要連續按"
                    : "查不到付款方式（\(err)）"
                outcome = failures[key] ?? err
            }
            return
        }
        failures[key] = "查付款方式逾時（卡在：\(lastStep)），已自動停止，不用重開程式。請等一下再點這筆，或先查其他航程"
        outcome = failures[key] ?? ""
    }
}

// MARK: - 查看乘客（桌面 PASSJS + viewPassengers）

@MainActor
final class PassengersStore: ObservableObject {
    enum State: Equatable {
        case loading
        case loaded([String])
        case failed(String)
    }
    @Published private(set) var states: [String: State] = [:]

    func load(session: SessionStore, bookingNumber: String) async {
        if case .loading = states[bookingNumber] { return }
        states[bookingNumber] = .loading
        // 等帳戶/訂房背景讀取完成再跳頁，避免互相沖掉
        for _ in 0..<40 where session.statusMessage == "正在讀取我的帳戶…" {
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        let web = session.webSession
        web.load(WebSession.myAccountURL)
        await web.waitForLoad()
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        _ = await web.evaluateJSON(DesktopScripts.miniLib + DesktopScripts.passJS, as: JSOk.self)
        _ = await web.evaluateJSON(DesktopScripts.clickBookingTabs, as: JSOk.self)
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        _ = await web.evaluateJSON(DesktopScripts.miniLib + DesktopScripts.passJS, as: JSOk.self)
        let codeJSON = (try? JSONSerialization.data(withJSONObject: [bookingNumber]))
            .flatMap { String(data: $0, encoding: .utf8) }
            .map { String($0.dropFirst().dropLast()) } ?? "\"\""
        var names: [String] = []
        for i in 0..<16 where names.isEmpty {
            if i == 0 || i == 6 {
                _ = await web.evaluateJSON(
                    "JSON.stringify({ok:!!window.__sdPassClick(\(codeJSON))})", as: JSOk.self)
            }
            try? await Task.sleep(nanoseconds: 900_000_000)
            if let wrapped = await web.evaluateJSON(
                "JSON.stringify({result: window.__sdPassParse ? window.__sdPassParse() : \"[]\"})", as: JSOk.self),
               let text = wrapped.result,
               let data = text.data(using: .utf8),
               let parsed = try? JSONDecoder().decode([String].self, from: data) {
                names = parsed
            }
        }
        if names.isEmpty {
            states[bookingNumber] = .failed("讀不到乘客名單，請先確認已登入，再按一次「查看乘客」；也可以到官網「我的帳戶」訂單詳情看 Passengers 欄位。")
        } else {
            states[bookingNumber] = .loaded(names)
        }
    }
}

// MARK: - 首頁官網目前開放航班（桌面 HOMEJS + loadHomeSailings）
// 抓官網航程清單（/customers/list/port → itinerary → departure-date），不是掃房結果；
// 每個請求有逾時（JS 內 AbortController），整體有進度與秒數，不會無限卡住；
// 抓不到誠實備援：顯示內嵌航程表即將出發班次並標明來源。

struct HomeSailing: Decodable, Identifiable {
    var date: String
    var itinerary: String
    var port: String?
    var id: String { date + "|" + itinerary }
}

private struct HomeResult: Decodable {
    var ok: Bool
    var sailings: [HomeSailing]?
    var partial: Bool?
    var error: String?
}

@MainActor
final class HomeSailingsStore: ObservableObject {
    static let shared = HomeSailingsStore()
    @Published private(set) var isLoading = false
    @Published private(set) var progressText = ""
    @Published private(set) var official: [HomeSailing]?
    @Published private(set) var partial = false
    @Published private(set) var fallbackReason: String?
    private var loadedAt: Date?
    private var retryCount = 0
    private var generation = 0
    private let limitSeconds: TimeInterval = 40

    func load(session: SessionStore, force: Bool) async {
        if !force, let official, let loadedAt, Date().timeIntervalSince(loadedAt) < 600 {
            _ = official
            return
        }
        if !force && isLoading { return } // 自動觸發不打斷進行中的一輪
        // 讀取中按重新讀取（force）＝取消這一輪、立刻重讀；舊輪靠 generation 失效，結果不覆蓋新輪
        generation += 1
        let gen = generation
        isLoading = true
        progressText = "正在讀取官網目前開放航程…（讀太久可按「🔄 重新讀取航班」重讀）"
        defer { if gen == generation { isLoading = false } }
        Task { await TerminalsStore.shared.loadIfNeeded() }
        let startedAt = Date()
        func remain() -> TimeInterval { limitSeconds - Date().timeIntervalSince(startedAt) }
        var reinjects = 0
        var seenProgress = false
        var lostPolls = 0
        var lastProgress = ""
        var done = false

        func inject() async {
            // HOMEJS 內部 partial 期限設在總上限前 5 秒，讓已抓到的部分能先回來
            let ms = max(3000, Int((remain() - 5) * 1000))
            _ = await session.webSession.evaluateJSON("window.__sdHomeDeadlineMs=\(ms);JSON.stringify({ok:true})", as: JSOk.self)
            _ = await session.webSession.evaluateJSON(DesktopScripts.homeJS, as: JSOk.self)
            seenProgress = false
            lostPolls = 0
        }
        await inject()
        while !done && remain() > 0 {
            if gen != generation { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            if gen != generation { return }
            guard let poll = await session.webSession.evaluateJSON(DesktopScripts.homePoll, as: JSPoll.self) else { continue }
            if gen != generation { return }
            if !poll.done {
                if let p = poll.progress, !p.isEmpty {
                    seenProgress = true
                    lostPolls = 0
                    lastProgress = p
                } else if seenProgress {
                    lostPolls += 1
                }
                let secs = Int(Date().timeIntervalSince(startedAt).rounded())
                progressText = "\(lastProgress.isEmpty ? "正在讀取官網目前開放航程…" : lastProgress)（已讀取 \(secs) 秒，讀太久可按「🔄 重新讀取航班」重讀）"
                // 帳戶讀取讓官網頁面跳轉、注入程式被沖掉時重新注入；計入 40 秒總上限
                if lostPolls >= 4 && reinjects < 3 && remain() > 3 {
                    reinjects += 1
                    lastProgress = "頁面跳轉，重新讀取官網航程…"
                    progressText = lastProgress
                    await inject()
                }
                continue
            }
            done = true
            if let text = poll.result,
               let data = text.data(using: .utf8),
               let result = try? JSONDecoder().decode(HomeResult.self, from: data),
               result.ok, let sailings = result.sailings, !sailings.isEmpty {
                official = sailings
                partial = result.partial ?? false
                fallbackReason = nil
                loadedAt = Date()
                retryCount = 0
            } else {
                let reason: String
                if let text = poll.result,
                   let data = text.data(using: .utf8),
                   let result = try? JSONDecoder().decode(HomeResult.self, from: data) {
                    reason = result.error ?? "official_no_sailings"
                } else {
                    reason = "official_no_sailings"
                }
                await fail(session: session, force: force, reason: reason, gen: gen)
            }
        }
        if gen != generation { return }
        if !done {
            await fail(session: session, force: force, reason: "讀取逾時", gen: gen)
        }
    }

    private func fail(session: SessionStore, force: Bool, reason: String, gen: Int) async {
        if gen != generation { return }
        official = nil
        fallbackReason = reason
        // 桌面 homeFail：非強制、非未登入時自動重試一次（使用者已手動重讀則不插隊）
        if !force && reason != "not_logged_in" && retryCount < 1 {
            retryCount += 1
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if gen != generation { return }
            isLoading = false
            await load(session: session, force: false)
        }
    }
}

// MARK: - 桌面 JS（逐字抽取，勿手改邏輯）

enum DesktopScripts {
    static let payPoll = "JSON.stringify({done:!!window.__sdPayResult,result:window.__sdPayResult||null,step:window.__sdPayStep||\"\"})"
    static let homePoll = "JSON.stringify({done:!!window.__sdHomeResult,result:window.__sdHomeResult||null,progress:window.__sdHomeProgress||\"\"})"
    static let clickBookingTabs = """
    (function(){var els=document.querySelectorAll('button,a,[role=tab],.ant-tabs-tab');for(var i=0;i<els.length;i++){var t=(els[i].innerText||'').trim();if(/已完成|Completed|全部|All/i.test(t)&&t.length<20)els[i].click();}return JSON.stringify({ok:true});})()
    """
    /// PASSJS 只需要 __sd.text/norm；已注入完整 library 時不覆蓋
    static let miniLib = """
    window.__sd = window.__sd || {};
    if (!window.__sd.text) { window.__sd.text = function () { return (document.body && document.body.innerText) ? document.body.innerText : ""; }; }
    if (!window.__sd.norm) { window.__sd.norm = function (s) { return (s || "").replace(/\\s+/g, " ").trim(); }; }
    """

    static let payJS = ##"""
(function(){
 var offer=\#(offerJSON);
 var myGen=offer.payGen||0; if(window.__sdPayAbort){try{window.__sdPayAbort();}catch(e){}} window.__sdPayGen=myGen; window.__sdPayResult=null; var curStep="開始"; curStep=curStep; var deadline=Date.now()+45000; function setStep(s){curStep=s;if(window.__sdPayGen===myGen)window.__sdPayStep=s;} function checkDeadline(){if(Date.now()>deadline)throw new Error("查付款方式逾時，已自動停止（步驟："+curStep+"）");}
 var API="https://backend-prd.b2m.stardreamcruises.com";
 function cookie(n){var a=document.cookie.split(";");for(var i=0;i<a.length;i++){var p=a[i].trim();if(p.indexOf(n+"=")===0)return decodeURIComponent(p.slice(n.length+1));}return null;}
 function setCookie(n,v){document.cookie=n+"="+encodeURIComponent(v)+"; domain=.stardreamcruises.com; path=/";}
 var token=cookie("SDC-WEB-TOKEN");
 function tz(){try{return Intl.DateTimeFormat().resolvedOptions().timeZone||"Asia/Taipei";}catch(e){return "Asia/Taipei";}}
 function fetchT(url,opt,ms){opt=opt||{};var tm=null;if(window.AbortController){var ac=new AbortController();opt.signal=ac.signal;if(!window.__sdPayAborts)window.__sdPayAborts=[];window.__sdPayAborts.push(ac);window.__sdPayAbort=function(){(window.__sdPayAborts||[]).forEach(function(a){try{a.abort();}catch(e){}});window.__sdPayAborts=[];};tm=setTimeout(function(){try{ac.abort();}catch(e){}},ms||8000);}return fetch(url,opt).then(function(r){r.__sdClear=function(){if(tm)clearTimeout(tm);};return r;},function(e){if(tm)clearTimeout(tm);if(e&&(e.name==="AbortError"||/abort/i.test(String(e.message||e))))throw new Error("官方回應逾時（"+curStep+"），已自動停止，請再點一次");throw e;});}
 function refresh(){var rt=cookie("SDC-WEB-REFRESH-TOKEN");if(!rt)return Promise.resolve(false);
  return fetchT(API+"/auth/customer/refresh",{headers:{Authorization:"Bearer "+rt,timezone:tz()}},8000).then(function(r){return r.json();}).then(function(j){var d=(j&&j.data)||j||{};if(d.accessToken){token=d.accessToken;setCookie("SDC-WEB-TOKEN",d.accessToken);if(d.refreshToken)setCookie("SDC-WEB-REFRESH-TOKEN",d.refreshToken);return true;}return false;}).catch(function(){return false;});}
 function req(method,path,body,retried,skipDeadline){if(!skipDeadline)checkDeadline();
  var h={Accept:"application/json","Accept-Language":"zh-TW",timezone:tz()}; if(token)h.Authorization="Bearer "+token;
  var opt={method:method,headers:h};
  if(body!==undefined){h["Content-Type"]="application/json";opt.body=JSON.stringify(body);}
  return fetchT(API+path,opt,8000).then(function(r){
   return r.text().then(function(t){if(r.__sdClear)r.__sdClear();var j=null;try{j=JSON.parse(t);}catch(e){}
    if(r.status===401&&!retried)return refresh().then(function(ok){if(ok)return req(method,path,body,true);throw new Error("登入已過期，請重新登入");});
    if(!r.ok){var msg=(j&&(j.message||j.code))||t.slice(0,120);var er=new Error(path+" HTTP "+r.status+" "+msg);er.status=r.status;throw er;}
    return j;});});}
 function itemsOf(j){if(!j)return[];if(Array.isArray(j))return j;if(Array.isArray(j.items))return j.items;var d=j.data;if(Array.isArray(d))return d;if(d&&Array.isArray(d.items))return d.items;return[];}
 function deepVal(o,key,depth){if(!o||typeof o!=="object"||depth>7)return null;if(o[key]!==undefined&&o[key]!==null)return o[key];for(var k in o){var v=deepVal(o[k],key,depth+1);if(v!==null)return v;}return null;}
 function findMode(o,depth){if(!o||typeof o!=="object"||depth>7)return null;
  if(o.port_charge_mode&&typeof o.port_charge_mode==="object")return o.port_charge_mode;
  for(var k in o){var v=findMode(o[k],depth+1);if(v)return v;}return null;}
 function qs(p){var out=[];for(var k in p){if(p[k]===undefined||p[k]===null||p[k]==="")continue;out.push(encodeURIComponent(k)+"="+encodeURIComponent(p[k]));}return out.length?"?"+out.join("&"):"";}


 var sources=[];
 function numVal(v){if(typeof v==="number"&&isFinite(v))return v;if(typeof v==="string"&&v.trim()!==""&&isFinite(parseFloat(v)))return parseFloat(v);return null;}
 function modeValue(v){
  if(v===undefined||v===null)return{enabled:false,amount:null,currency:null};
  if(typeof v==="boolean")return{enabled:v,amount:null,currency:null};
  var n=numVal(v);
  if(n!==null)return{enabled:n>0,amount:n>0?n:null,currency:null};
  if(typeof v==="object"){
   var amt=null,cur=v.currency||v.currency_code||null;
   var keys=["amount","value","points","point","credits","credit","charge","total","price","required","needed"];
   for(var i=0;i<keys.length&&amt===null;i++)amt=numVal(v[keys[i]]);
   var en=null;
   var ekeys=["enabled","available","is_available","allow","allowed","status"];
   for(var j=0;j<ekeys.length&&en===null;j++){if(typeof v[ekeys[j]]==="boolean")en=v[ekeys[j]];}
   if(en===null)en=amt!==null?amt>0:true;
   return{enabled:!!en,amount:(amt!==null&&amt>0)?amt:null,currency:cur};
  }
  return{enabled:!!v,amount:null,currency:null};
 }
 function findAmount(keys){
  function walk(o,depth,parentCur){
   if(!o||typeof o!=="object"||depth>7)return null;
   var cur=o.currency||o.currency_code||parentCur||null;
   for(var i=0;i<keys.length;i++){
    if(o[keys[i]]!==undefined){
     var v=o[keys[i]],n=numVal(v);
     if(n!==null&&n>0)return{amount:n,currency:cur,field:keys[i]};
     if(v&&typeof v==="object"){var m=numVal(v.amount!==undefined?v.amount:v.value);if(m!==null&&m>0)return{amount:m,currency:v.currency||v.currency_code||cur,field:keys[i]};}
    }
   }
   for(var k in o){var r=walk(o[k],depth+1,cur);if(r)return r;}
   return null;
  }
  for(var s=0;s<sources.length;s++){var hit=walk(sources[s],0,null);if(hit)return hit;}
  return null;
 }
 function payResult(mode){
  var credit=modeValue(mode.credit_card),rwcc=modeValue(mode.rwcc_points),genting=modeValue(mode.genting_points);
  // mode 同層若另有 *_amount 欄位，優先補金額
  var extra={credit_card:["credit_card_amount","credit_card_charge","credit_card_total"],
   rwcc_points:["rwcc_points_amount","rwcc_point_amount","rwcc_amount","rwcc_credits"],
   genting_points:["genting_points_amount","genting_point_amount","genting_amount","genting_credits"]};
  [["credit_card",credit],["rwcc_points",rwcc],["genting_points",genting]].forEach(function(pair){
   if(pair[1].amount===null){for(var i=0;i<extra[pair[0]].length;i++){var n=numVal(mode[extra[pair[0]][i]]);if(n!==null&&n>0){pair[1].amount=n;break;}}}
  });
  if(credit.amount===null){var ca=findAmount(["total_port_charge","total_port_charges","port_charge_amount","port_charges_amount","port_charge","port_charges"]);if(ca){credit.amount=ca.amount;credit.currency=credit.currency||ca.currency||offer.currency||null;credit.field=ca.field;}}
  if(rwcc.amount===null){var ra=findAmount(["rwcc_points_amount","rwcc_point_amount","port_charge_rwcc_points","rwcc_credits_required","rwcc_points_required"]);if(ra){rwcc.amount=ra.amount;rwcc.field=ra.field;}}
  if(genting.amount===null){var ga=findAmount(["genting_points_amount","genting_point_amount","port_charge_genting_points","genting_credits_required","genting_points_required","reward_points_amount","rewards_points_amount"]);if(ga){genting.amount=ga.amount;genting.currency=genting.currency||ga.currency;genting.field=ga.field;}}
  return{ok:true,credit_card:credit.enabled,rwcc_points:rwcc.enabled,genting_points:genting.enabled,
   amounts:{credit_card:credit,rwcc_points:rwcc,genting_points:genting},gratuity:grat,cabinType:payCabinType};
 }
 var payCabinType=null;
 function findGratuity(o,depth){if(!o||typeof o!=="object"||depth>7)return null;
  for(var k in o){var v=o[k];
   if(/^(gratuity|service)[_-]?(charge|fee|amount)([_-]?(amount|total))?$/i.test(k)){
    if(typeof v==="number"&&isFinite(v)&&v>0)return{amount:v,currency:o.currency||o.currency_code||null,field:k};
    if(typeof v==="string"&&isFinite(parseFloat(v))&&parseFloat(v)>0)return{amount:parseFloat(v),currency:o.currency||o.currency_code||null,field:k};
    if(v&&typeof v==="object"&&isFinite(parseFloat(v.amount))&&parseFloat(v.amount)>0)return{amount:parseFloat(v.amount),currency:v.currency||v.currency_code||o.currency||null,field:k};
   }}
  for(var k2 in o){var r=findGratuity(o[k2],depth+1);if(r)return r;}
  return null;}
 var grat=null;
 var bookingId=null, cancelId=null, cancelIds=[];
 function pad(n){return (n<10?"0":"")+n;}
 function fmtNow(){return new Date().toISOString();}
 function sleep(ms){return new Promise(function(r){setTimeout(r,ms);});}
 async function run(){
  if(!token)throw new Error("請先登入");
  var page=null,item=null,draft=null;
  var recordTime=fmtNow();
  async function makeDraft(allotId,gratId,forexId,nonMemId,itinId){
   setStep("建立草稿");
   return await req("POST","/customers/v2/booking/draft",{
    cabin_allotment_id:allotId,customer_pax:1,record_updated_time:recordTime,
    forex_conversion_item_id:forexId,gratuity_charge_id:gratId,
    non_member_surcharge_id:nonMemId,itinerary_id:itinId});
  }
  if(offer.allotmentId){
   // v3.27：掃描已拿到房間編號，直接建草稿，不再重查房間（重查 cabin-allotment 是卡 25 秒主因）
   payCabinType=offer.cabinType||null;item={id:offer.allotmentId};
   try{draft=await makeDraft(offer.allotmentId,offer.gratuityChargeId||null,offer.forexId||null,offer.nonMemberSurchargeId||null,offer.itineraryId||null);
    if(!deepVal(draft,"booking_id",0))draft=null;
   }catch(e){if(e&&(e.status===429||e.status===401))throw e;draft=null;}
  }
  if(!draft){
    setStep("讀取港口");
    var knownIds={"基隆":12,"Keelung":12,"KEL":12};
    var knownId=knownIds[offer.port]||knownIds[offer.rawPort]||null;
    var ports=null;
    try{if(window.__sdPortsCache&&Date.now()-window.__sdPortsCache.at<600000)ports=window.__sdPortsCache.ports;}catch(e){}
    if(!ports&&!knownId){ports=itemsOf(await req("GET","/customers/list/port"+qs({lang:"hant",page:1,limit:100})));
     try{window.__sdPortsCache={at:Date.now(),ports:ports};}catch(e){}}
    var groups=[["基隆","Keelung","KEL"],["高雄","Kaohsiung","KHH"],["新加坡","Singapore","SIN","SGSIN"],["巴生港","Port Klang","KUL","MYKUL"],["香港","Hong Kong","HKG"]];
    var want=[offer.port,offer.rawPort].filter(Boolean);
    var pats=want.slice();
    for(var g=0;g<groups.length;g++){var hit=false;
     for(var w=0;w<want.length;w++)for(var a=0;a<groups[g].length;a++)
      if(String(want[w]).toLowerCase().indexOf(groups[g][a].toLowerCase())!==-1||groups[g][a].toLowerCase().indexOf(String(want[w]).toLowerCase())!==-1)hit=true;
     if(hit)pats=pats.concat(groups[g]);}
    var port=knownId?{id:knownId}:null;
    for(var i=0;ports&&i<ports.length&&!port;i++){var hay=JSON.stringify(ports[i]).toLowerCase();
     for(var j=0;j<pats.length;j++)if(pats[j]&&hay.indexOf(String(pats[j]).toLowerCase())!==-1){port=ports[i];break;}}
    if(!port)throw new Error("找不到港口（"+want.join("/")+"）");
    setStep("讀取房間");
    var portIds=[port.id,port.port_id,port.code,port.port_code].filter(function(x){return x!==undefined&&x!==null&&x!=="";});
    var itinNames=[offer.itinerary,null];
    var page=null,items=[],allotTries=0;
    for(var pi=0;pi<portIds.length&&!items.length&&allotTries<2;pi++)
     for(var ii=0;ii<itinNames.length&&!items.length;ii++)
      for(var li=0;li<1&&!items.length&&allotTries<2;li++){allotTries++;
       try{var pg=await req("GET","/customers/cabin-allotment"+qs({itinerary_name:itinNames[ii],departure_date:offer.departureDate,departure_port:portIds[pi],pax:1,lang:li?"en":"hant",page:1,limit:100}));
        var its=itemsOf(pg); if(its.length){page=pg;items=its;}}catch(e){if(e&&(e.status===429||e.status===401))throw e;}}
    if(!items.length)throw new Error("查不到可訂房間（"+want.join("/")+" "+offer.departureDate+"）");

    sources.push(page);items.forEach(function(it){sources.push(it);});
    item=items[0];
    for(var c=0;c<items.length;c++){var nm=JSON.stringify(items[c]);if(nm.indexOf("候補")===-1&&nm.indexOf("Standby")===-1){item=items[c];break;}}
    payCabinType=item.traditional_chinese_name||item.cabin_name||item.name||item.english_name||null;
    draft=await makeDraft(item.id,item.gratuity_charge_id||deepVal(item,"gratuity_charge_id",0),
     deepVal(page,"forex_conversion_item_id",0),deepVal(page,"non_member_surcharge_id",0),deepVal(page,"itinerary_id",0));
  }
  sources.push(draft);
  grat=findGratuity(draft,0)||grat;
  bookingId=deepVal(draft,"booking_id",0);
  if(!bookingId)throw new Error("草稿建立失敗");
  cancelId=bookingId;
  var mode=findMode(draft,0);
  // 官方流程：輪詢 check-status 取得正式 id，再 GET /booking/{id} 讀 info
  setStep("等草稿確認");
  var infoId=null;
  for(var k=0;k<10&&!infoId;k++){checkDeadline();
   try{var st=await req("GET","/booking/check-status/"+bookingId);
    var sd=(st&&st.data)||st||{}; infoId=sd.id||null;}catch(e){if(e&&(e.status===429||e.status===401))throw e;}
   if(!infoId)await sleep(600);}
  var info=null;
  if(infoId){cancelId=infoId;
   setStep("讀取付款方式");
   try{var det=await req("GET","/booking/"+infoId);info=(det&&det.data)||det;sources.push(det);mode=findMode(det,0)||mode;grat=findGratuity(det,0)||grat;}catch(e){}}
  if(mode)return payResult(mode);
  if(!infoId)throw new Error("草稿確認逾時");
  // 草稿無付款方式才送佔位乘客（官方格式）
  setStep("填乘客資料");
  var prof=window.__sdProfileCache||null; if(!prof){try{prof=await req("GET","/auth/customer/report");window.__sdProfileCache=prof;}catch(e){}}
  var pd=(prof&&prof.data)||prof||{};
  var full=String(pd.name||"TEST TEST").replace(/\[[^\]]+\]/,"").trim();
  var parts=full.split(/\s+/);
  var dob=String(pd.date_of_birth||"1990-01-01").slice(0,10);
  var gender=(String(pd.gender||"M").toUpperCase()==="F")?"female":"male";
  var resp;
  try{resp=await req("POST","/customers/v2/booking",{
   id:infoId,
   main_passenger:{id:pd.id,first_name:parts[0]||"TEST",last_name:parts.slice(1).join(" ")||"TEST",chinese_name:"",
    date_of_birth:dob,gender:gender,nationality:"SG",
    passport_number:"E1234567A",passport_issuance_date:"2024-01-01",passport_expiry_date:"2034-01-01",
    email:"test@example.com",phone_number:"886912345678",phone_country_code:"TW"},
   emergency_contact:{given_name:"TEST",surname:"TEST",relationship_type:"FRIEND",
    phone_number:"886912345678",phone_country_code:"TW",phone_country_code_number:"886",email:"test@example.com"},
   passenger_list:[],
   cabin_allotment_id:(info&&info.cabin_allotment_id)||item.id,
   customer_pax:(info&&info.customer_pax)||1,
   recordUpdatedTime:recordTime,
   non_member_surcharge_id:deepVal(page,"non_member_surcharge_id",0)});}
  catch(e){throw new Error("乘客資料被擋（"+curStep+"）："+e.message);}
  sources.push(resp);
  mode=findMode(resp,0);grat=findGratuity(resp,0)||grat;
  if(!mode){setStep("讀取付款方式");
   try{var d2=await req("GET","/customers/booking/"+infoId+"?transaction_type=Original");sources.push(d2);mode=findMode(d2,0);grat=findGratuity(d2,0)||grat;}catch(e){}
   if(!mode)try{var d3=await req("GET","/booking/"+infoId);sources.push(d3);mode=findMode(d3,0);grat=findGratuity(d3,0)||grat;}catch(e){}}
  if(!mode)throw new Error("讀不到付款方式（"+curStep+"）");
  return payResult(mode);
 }
 function cancelAll(){var id=cancelId||bookingId;window.__sdCancelLog="";if(!id){window.__sdCancelLog="cancel:無草稿";return Promise.resolve();}return req("POST","/customers/booking/cancel/"+id,undefined,false,true).then(function(){window.__sdCancelLog="cancel:"+id+" 成功";}).catch(function(e){window.__sdCancelLog="cancel:"+id+" 失敗 "+(e.message||e);return req("POST","/customers/booking/cancel/"+id,undefined,false,true).then(function(){window.__sdCancelLog="cancel:"+id+" 重試成功";}).catch(function(e2){window.__sdCancelLog="cancel:"+id+" 重試失敗 "+(e2.message||e2);});});}
 run().then(function(r){return cancelAll().then(function(){if(window.__sdPayGen===myGen)r.diag=window.__sdCancelLog;window.__sdPayResult=JSON.stringify(r);});})
 .catch(function(e){return cancelAll().then(function(){if(window.__sdPayGen===myGen)window.__sdPayResult=JSON.stringify({ok:false,error:String(e&&e.message||e)+"（步驟："+curStep+"）",diag:window.__sdCancelLog});});});
 return JSON.stringify({ok:true,started:true});
})()
"""##
    static let passJS = ##"""

(function () {
  var sd = window.__sd;
  function pageLines() {
    return sd.text().split(/\n+/).map(function (x) { return sd.norm(x); }).filter(function (x) { return x; });
  }
  var STOP = /^(Payment Summary|Booking Summary|Cabin|Itinerary|Total|Amount|Port Charges|Gratuity|Service Charge|Check-?in|Boarding|Departure|Return|Status|Booking Number|付款|付款摘要|訂房摘要|房型|行程|總計|金額|港務費|服務費|登船|出發|返回|狀態|訂房編號|訂單編號)/i;
  function cleanName(s) {
    var n = sd.norm(String(s || "").replace(/^\d+\s*[.、)]\s*/, "").replace(/^[-•·]\s*/, ""));
    if (n.length < 2 || n.length > 60) return null;
    if (/[$€£¥]|\d{4}[-/]\d{1,2}|\d{1,2}:\d{2}/.test(n)) return null;
    if (STOP.test(n)) return null;
    if (/^(Passengers?|乘客|旅客|Name|姓名)[:：]?$/i.test(n)) return null;
    if (!/[A-Za-z\u4e00-\u9fff]/.test(n)) return null;
    if (/^[A-Z0-9]{8,10}$/.test(n) && /[0-9]/.test(n)) return null;
    return n;
  }
  function collectAfter(lines, startIdx) {
    var numbered = [], plain = [];
    for (var i = startIdx + 1; i < Math.min(lines.length, startIdx + 14); i++) {
      var line = lines[i];
      if (STOP.test(line)) break;
      if (/^(Passengers?|乘客|旅客)/i.test(line)) break;
      var m = line.match(/^\d+\s*[.、)]\s*(.+)$/);
      if (m) {
        var nn = cleanName(m[1]);
        if (nn) numbered.push(nn);
        continue;
      }
      if (numbered.length) break;
      var pn = cleanName(line);
      if (pn) plain.push(pn);
      if (plain.length >= 8) break;
    }
    return numbered.length ? numbered : plain;
  }
  function parsePassengers() {
    var lines = pageLines();
    var i, line;
    // 1) Booking Summary 的 Passengers 欄位（編號清單）
    for (i = 0; i < lines.length; i++) {
      line = lines[i];
      if (/^(Passengers?|乘客名單|乘客|旅客)[:：]?$/i.test(line)) {
        var got = collectAfter(lines, i);
        if (got.length) return got;
      }
      var inline = line.match(/^(?:Passengers?|乘客|旅客)[:：]\s*(.+)$/i);
      if (inline) {
        var parts = inline[1].split(/\s{2,}|\s*[,、;；]\s*/);
        var names = [];
        parts.forEach(function (p) { var c = cleanName(p); if (c) names.push(c); });
        if (names.length) return names;
        var got2 = collectAfter(lines, i);
        if (got2.length) return got2;
      }
    }
    // 2) Payment Summary 的 Passenger(s) 欄位
    for (i = 0; i < lines.length; i++) {
      if (/^Passenger\(s\)[:：]?$/i.test(lines[i])) {
        var got3 = collectAfter(lines, i);
        if (got3.length) return got3;
      }
    }
    return [];
  }
  function tapEl(el) {
    if (!el) return false;
    try { el.scrollIntoView({ block: "center" }); } catch (e) {}
    var types = ["mousedown", "mouseup", "click"];
    for (var i = 0; i < types.length; i++) {
      el.dispatchEvent(new MouseEvent(types[i], { bubbles: true, cancelable: true, view: window }));
    }
    return true;
  }
  function clickBooking(code) {
    var all = document.querySelectorAll("a,button,[role=button],li,tr,div,span,td");
    var best = null, bestLen = Infinity;
    for (var i = 0; i < all.length; i++) {
      var el = all[i];
      var t = sd.norm(el.innerText || "");
      if (t.indexOf(code) === -1) continue;
      if (t.length < bestLen) { best = el; bestLen = t.length; }
    }
    if (!best) return false;
    // 先找同一張訂單卡片裡的「查看詳情 / View details」按鈕
    var node = best;
    for (var up = 0; up < 7 && node; up++) {
      var btns = node.querySelectorAll ? node.querySelectorAll("a,button,[role=button]") : [];
      for (var b = 0; b < btns.length; b++) {
        var bt = sd.norm(btns[b].innerText || "");
        if (/^(查看詳情|詳情|查看|View details|Details|View)$/i.test(bt)) return tapEl(btns[b]);
      }
      node = node.parentElement;
    }
    // 沒有詳情按鈕就點訂單本身（往上找可點的祖先）
    node = best;
    for (var up2 = 0; up2 < 5 && node; up2++) {
      if (node.tagName === "A" || node.tagName === "BUTTON" || node.getAttribute("role") === "button") {
        return tapEl(node);
      }
      node = node.parentElement;
    }
    return tapEl(best);
  }
  window.__sdPassParse = function () { return JSON.stringify(parsePassengers()); };
  window.__sdPassClick = function (code) { return clickBooking(String(code || "")); };
  return JSON.stringify({ ok: true });
})();
"""##
    static let homeJS = ##"""

(function () {
  window.__sdHomeResult = null;
  window.__sdHomeProgress = "讀取官網港口…";
  var API = "https://backend-prd.b2m.stardreamcruises.com";
  function cookie(n){var a=document.cookie.split(";");for(var i=0;i<a.length;i++){var p=a[i].trim();if(p.indexOf(n+"=")===0)return decodeURIComponent(p.slice(n.length+1));}return null;}
  function setCookie(n,v){document.cookie=n+"="+encodeURIComponent(v)+"; domain=.stardreamcruises.com; path=/";}
  var token = cookie("SDC-WEB-TOKEN");
  function tz(){try{return Intl.DateTimeFormat().resolvedOptions().timeZone||"Asia/Taipei";}catch(e){return "Asia/Taipei";}}
  function fetchT(url,opts,ms){
    // 每個請求都要有逾時，官網沒回應時不要無限卡住
    opts=opts||{};
    if(typeof AbortController!=="undefined"){
      var ctl=new AbortController();opts.signal=ctl.signal;
      var timer=setTimeout(function(){try{ctl.abort();}catch(e){}},ms);
      return fetch(url,opts).then(function(r){clearTimeout(timer);return r;},function(e){clearTimeout(timer);throw new Error("timeout");});
    }
    return Promise.race([fetch(url,opts),new Promise(function(_,rej){setTimeout(function(){rej(new Error("timeout"));},ms);})]);
  }
  function refresh(){var rt=cookie("SDC-WEB-REFRESH-TOKEN");if(!rt)return Promise.resolve(false);
    return fetchT(API+"/auth/customer/refresh",{headers:{Authorization:"Bearer "+rt,timezone:tz()}},10000).then(function(r){return r.json();}).then(function(j){var d=(j&&j.data)||j||{};if(d.accessToken){token=d.accessToken;setCookie("SDC-WEB-TOKEN",d.accessToken);if(d.refreshToken)setCookie("SDC-WEB-REFRESH-TOKEN",d.refreshToken);return true;}return false;}).catch(function(){return false;});}
  function qs(p){var out=[];for(var k in p){if(p[k]===undefined||p[k]===null||p[k]==="")continue;out.push(encodeURIComponent(k)+"="+encodeURIComponent(p[k]));}return out.length?"?"+out.join("&"):"";}
  function req(path,params,retried){
    var h={Accept:"application/json","Accept-Language":"zh-TW",timezone:tz()};
    if(token)h.Authorization="Bearer "+token;
    return fetchT(API+path+qs(params),{headers:h},window.__sdHomeReqMs||12000).then(function(r){
      return r.text().then(function(t){var j=null;try{j=JSON.parse(t);}catch(e){}
        if(r.status===401&&!retried)return refresh().then(function(ok){if(ok)return req(path,params,true);throw new Error("not_logged_in");});
        if(!r.ok)throw new Error(path+" HTTP "+r.status);
        return j;});});}
  function itemsOf(j){if(!j)return[];if(Array.isArray(j))return j;if(Array.isArray(j.items))return j.items;if(Array.isArray(j.results))return j.results;var d=j.data;if(Array.isArray(d))return d;if(d&&Array.isArray(d.items))return d.items;if(d&&Array.isArray(d.results))return d.results;if(d&&Array.isArray(d.data))return d.data;return[];}
  function metaOf(j){if(!j)return{};if(j.meta)return j.meta;if(j.data&&j.data.meta)return j.data.meta;return{};}
  function fetchAll(path,params){
    var all=[];
    function sig(items){return items.map(function(it){return (it&&typeof it==="object")?String(it.id!==undefined?it.id:JSON.stringify(it).slice(0,80)):String(it);}).join(",");}
    function next(page,prev){
      var p={};for(var k in params)p[k]=params[k];p.page=page;p.limit=100;
      return req(path,p).then(function(j){
        var items=itemsOf(j),s=sig(items);
        if(!items.length||s===prev)return all;
        all=all.concat(items);
        var meta=metaOf(j),total=parseInt(meta.totalPages||meta.total_pages||0,10)||0;
        if(page>=20)return all;
        if(total&&page>=total)return all;
        if(!total&&items.length<10)return all;
        return next(page+1,s);});}
    return next(1,null);}
  function strFields(o){var out=[];if(!o||typeof o!=="object")return out;for(var k in o){var v=o[k];if(typeof v==="string"||typeof v==="number")out.push(String(v));}return out;}
  function pickName(o,keys){for(var i=0;i<keys.length;i++){var v=o&&o[keys[i]];if(typeof v==="string"&&v.trim())return v.trim();}return null;}
  var ZH=["traditional_chinese_name","hant_name","tc_name","name_zh_tw","zh_tw_name","traditional_chinese_port_name"];
  var EN=["english_name","en_name","name","port_name"];
  function normDate(s){var m=String(s).match(/(\d{4})[-/](\d{1,2})[-/](\d{1,2})/);if(!m)return null;function pad(n){return (n.length<2?"0":"")+n;}return m[1]+"-"+pad(m[2])+"-"+pad(m[3]);}
  function datesOf(items){var out=[];items.forEach(function(it){
    if(typeof it==="string"){var d=normDate(it);if(d)out.push(d);return;}
    if(it&&typeof it==="object"){var v=it.departure_date||it.date||it.departureDate||it.value||it.name;var d2=v&&normDate(v);if(d2)out.push(d2);}});return out;}
  function sleep(ms){return new Promise(function(r){setTimeout(r,ms);});}
  function todayStr(){var n=new Date();function pad(x){return (x<10?"0":"")+x;}return n.getFullYear()+"-"+pad(n.getMonth()+1)+"-"+pad(n.getDate());}
  async function run(){
    var ports=await fetchAll("/customers/list/port",{lang:"hant"});
    var port=null;
    for(var i=0;i<ports.length&&!port;i++){
      var vals=strFields(ports[i]);
      for(var v=0;v<vals.length;v++){
        var s=vals[v].trim();
        if(s==="基隆"||/^keelung$/i.test(s)||/^KEL$/i.test(s)||s.indexOf("基隆")!==-1||/keelung/i.test(s)){port=ports[i];break;}
      }
    }
    if(!port)throw new Error("official_no_keelung_port");
    window.__sdHomeProgress="讀取官網基隆航程…";
    var zhItems=await fetchAll("/customers/list/itinerary",{lang:"hant",port_id:port.id});
    var enItems=[];
    try{enItems=await fetchAll("/customers/list/itinerary",{lang:"en",port_id:port.id});}catch(e){}
    var enById={};
    enItems.forEach(function(it){if(it.id!==undefined)enById[it.id]=pickName(it,EN);});
    var itineraries=[],seenItin={};
    zhItems.forEach(function(it,idx){
      var zh=pickName(it,ZH)||pickName(it,EN);
      var en=(it.id!==undefined&&enById[it.id])||(enItems[idx]&&pickName(enItems[idx],EN))||null;
      var key=zh||en;
      if(key&&!seenItin[key]){seenItin[key]=1;itineraries.push({zh:zh,en:en});}
    });
    if(!itineraries.length)throw new Error("official_no_itinerary");
    var today=todayStr(),sailings=[],seen={},errors=0,partial=false;
    var deadline=Date.now()+(window.__sdHomeDeadlineMs||50000);
    for(var n=0;n<itineraries.length;n++){
      var itin=itineraries[n];
      if(Date.now()>deadline){partial=true;break;}
      window.__sdHomeProgress="讀取官網出發日期（"+(n+1)+"/"+itineraries.length+"）"+(itin.zh||itin.en||"")+"…";
      var names=[];
      if(itin.zh)names.push(itin.zh);
      if(itin.en&&names.indexOf(itin.en)===-1)names.push(itin.en);
      var dates=[];
      for(var q=0;q<names.length;q++){
        try{
          var items=await fetchAll("/customers/list/departure-date",{departure_port:port.id,itinerary_name:names[q],lang:"hant"});
          datesOf(items).forEach(function(d){if(dates.indexOf(d)===-1)dates.push(d);});
        }catch(e){errors++;if(/not_logged_in/.test(e.message||""))throw e;}
        if(dates.length)break; // 中文名已抓到日期就不用再用英文名重查，少一半請求
        if(q+1<names.length)await sleep(120);
      }
      dates.filter(function(d){return d>=today;}).sort().forEach(function(d){
        var key=d+"|"+(itin.zh||itin.en);
        if(!seen[key]){seen[key]=1;sailings.push({date:d,itinerary:itin.zh||itin.en,port:"基隆"});}
      });
      if(n+1<itineraries.length)await sleep(150);
    }
    sailings.sort(function(a,b){return a.date===b.date?String(a.itinerary).localeCompare(String(b.itinerary)):a.date<b.date?-1:1;});
    if(!sailings.length)throw new Error("official_no_sailings");
    return {ok:true,source:"official",port:"基隆",itineraryCount:itineraries.length,sailings:sailings,errors:errors,partial:partial,loggedIn:!!token};
  }
  run().then(function(r){window.__sdHomeResult=JSON.stringify(r);})
    .catch(function(e){window.__sdHomeResult=JSON.stringify({ok:false,error:String(e&&e.message||e)});});
  return JSON.stringify({ok:true,started:true});
})()
"""##
}
