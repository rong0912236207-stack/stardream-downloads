import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var session: SessionStore
    @State private var showingLogin = false
    @ObservedObject private var homeStore = HomeSailingsStore.shared
    @ObservedObject private var terminals = TerminalsStore.shared

    var body: some View {
        NavigationStack {
            List {
                if session.isLoggedIn {
                    accountSection
                } else {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("尚未登入")
                                .font(.headline)
                            Text("登入後可以查看客房積分、自動掃描可兌換房間與已訂房間。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button("前往官方網站登入") {
                                showingLogin = true
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(.vertical, 4)
                    }
                }

                if let message = session.statusMessage {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                sailingsSection

                Section("說明") {
                    Text("本 App 只負責查詢：顯示有什麼房間、扣多少客房積分、港務費多少。訂房與付款請到官方網站完成。本 App 為非官方工具，與麗星郵輪、星夢郵輪無隸屬或合作關係；查詢結果僅供參考，實際房況、扣分與費用以官方網站為準。攻略分頁內容為第三方網站所有，非官方資料。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Link("開啟官方網站", destination: WebSession.homeURL)
                }
            }
            .navigationTitle("首頁")
            .cruiseBackground()
            .toolbar {
                if session.isLoggedIn {
                    ToolbarItem(placement: .primaryAction) {
                        Button("重新整理") {
                            Task {
                                await homeStore.load(session: session, force: true)
                                await session.refreshAccountAndBookings()
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showingLogin, onDismiss: {
                Task {
                    await session.refreshLoginState()
                    await homeStore.load(session: session, force: true)
                    if session.isLoggedIn {
                        await session.refreshAccountAndBookings()
                    }
                }
            }) {
                LoginView()
            }
            .task {
                await session.refreshLoginState()
                Task { await homeStore.load(session: session, force: false) }
                if session.isLoggedIn {
                    await session.refreshAccountAndBookings()
                }
            }
        }
    }

    // MARK: - ⚓ 基隆航班（官網目前開放航程，桌面 renderOfficialSailings/renderPdfSailings）

    private var sailingsSection: some View {
        Section("⚓ 基隆航班（官網目前開放航程）") {
            if homeStore.isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(homeStore.progressText.isEmpty ? "正在讀取官網目前開放航程…" : homeStore.progressText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else if let sailings = homeStore.official {
                Text("官網目前開放共 \(sailings.count) 班（基隆出發）" + (homeStore.partial ? "（讀取較慢，先顯示已抓到的部分，按重新整理可補齊）" : ""))
                    .font(.headline).bold()
                    .foregroundStyle(Theme.pink)
                ForEach(sailings) { sailing in
                    sailingRow(date: sailing.date, title: sailing.itinerary, port: sailing.port ?? "基隆")
                }
                Text("航班來源：麗星夢郵輪官網目前顯示的航程與出發日期（登入後抓取，不是掃房結果）；哪上哪下依臺灣港務公司船期表（經快取，最多約6小時）推導，抓不到就不標，實際以船票通知為準。航程表時間為內嵌航程表資料。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if let reason = homeStore.fallbackReason {
                Text("⚠️ " + fallbackWhy(reason) + "\n下面先顯示內嵌航程表即將出發的 \(upcomingSailings.count) 班（航程表資料，不是官網即時開放清單）：")
                    .font(.subheadline)
                    .foregroundStyle(.black)
                if upcomingSailings.isEmpty {
                    Text("航程表裡目前沒有即將出發的基隆航班資料。")
                        .font(.subheadline)
                } else {
                    ForEach(Array(upcomingSailings.enumerated()), id: \.offset) { _, item in
                        sailingRow(date: item.date, title: item.entry.title, port: "基隆")
                    }
                }
                Text("航程表來源：探索星號基隆出發航程表（2026/12/11–2027/9/3）；哪上哪下依臺灣港務公司船期表（經快取，最多約6小時）推導，抓不到就不標，實際以船票通知為準。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("正在讀取官網目前開放航程…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button {
                Task {
                    await session.refreshLoginState()
                    await homeStore.load(session: session, force: true)
                }
            } label: {
                Text(homeStore.isLoading ? "🔄 重新讀取航班" : "重新整理航班（抓官網最新）")
                    .font(.headline).bold()
            }
        }
    }

    private var upcomingSailings: [(date: String, entry: ItinEntry)] {
        ItineraryData.upcoming(limit: 14)
    }

    private func fallbackWhy(_ reason: String) -> String {
        if reason == "not_logged_in" {
            return "尚未登入官網，抓不到官網目前開放航程。請先登入，再按下方按鈕重新讀取航班。"
        }
        return "官網航程暫時抓不到（\(reason)），請確認已登入後按下方按鈕重新讀取航班再試。"
    }

    private func sailingRow(date: String, title: String, port: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("📅 \(date)　🚢 \(DesktopSync.zhText(title))")
                .font(.body).bold()
                .foregroundStyle(.black)
            if let tl = terminals.label(date: date, itineraryName: title, portRaw: port) {
                Text(tl)
                    .font(.headline).bold()
                    .foregroundStyle(Color(red: 0.05, green: 0.35, blue: 0.55))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Color(red: 0.88, green: 0.95, blue: 1.0), in: Capsule())
            }
            ItinerarySectionView(date: date, port: port, itineraryName: title)
        }
        .padding(.vertical, 4)
    }

    private var accountSection: some View {
        Section("我的帳戶") {
            if let account = session.account {
                if let name = account.memberName {
                    LabeledContent("會員", value: name)
                }
                if let tier = account.tier {
                    LabeledContent("等級", value: DesktopSync.zhText(tier))
                }
                LabeledContent("客房積分") {
                    Text(account.cabinCredits.map { "\($0) 分" } ?? "讀取中…")
                        .bold()
                }
                if let expiry = account.cabinCreditsExpiry {
                    LabeledContent("客房積分到期日", value: expiry)
                }
                if let rewards = account.rewardsPoints {
                    LabeledContent("獎賞積分", value: String(format: "%.0f HKD", rewards))
                }
                if let tierPoints = account.tierPoints {
                    LabeledContent("等級積分", value: String(format: "%.0f HKD", tierPoints))
                }
                Text("只有客房積分可以兌換房間；獎賞積分與等級積分不能換房。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    ProgressView()
                    Text("正在讀取帳戶資料…")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
