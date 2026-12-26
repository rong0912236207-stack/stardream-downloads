import SwiftUI
import WebKit
import CryptoKit

/// 電腦版同款配色：奶油粉藍漸層、藍粉標題、白卡圓角
enum Theme {
    static let bg = LinearGradient(colors: [Color(red:0.92,green:0.96,blue:1.0), Color(red:1.0,green:0.93,blue:0.96), Color(red:1.0,green:0.97,blue:0.92)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let header = LinearGradient(colors: [Color(red:0.49,green:0.78,blue:0.97), Color(red:1.0,green:0.62,blue:0.77)], startPoint: .leading, endPoint: .trailing)
    static let primary = LinearGradient(colors: [Color(red:0.29,green:0.66,blue:0.91), Color(red:0.08,green:0.40,blue:0.66)], startPoint: .top, endPoint: .bottom)
    static let pink = Color(red:0.76,green:0.09,blue:0.37)
    static let navy = Color(red:0.08,green:0.40,blue:0.66)
    static let appVersion = "4.6"
}

extension View {
    func cruiseBackground() -> some View {
        self.scrollContentBackground(.hidden).background(Theme.bg.ignoresSafeArea())
    }
}

/// 線上更新檢查：讀公開 update.json 的 ios.version，有新版提示（不強制，蘋果版需下載新版重裝）
enum UpdateChecker {
    static func check() async -> String? {
        guard let url = URL(string: "https://raw.githubusercontent.com/rong0912236207-stack/stardream-downloads/main/update.json"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ios = obj["ios"] as? [String: Any],
              let version = ios["version"] as? String,
              version.compare(Theme.appVersion, options: .numeric) == .orderedDescending
        else { return nil }
        return version
    }
}

struct ContentView: View {
    @EnvironmentObject private var session: SessionStore
    @ObservedObject private var unlock = UnlockStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0
    @State private var updateVersion: String?

    private let tabs = [("首頁","house"),("查房間","magnifyingglass"),("攻略","map"),("聊天室","bubble.left.and.bubble.right"),("訂房","ticket"),("設定","gearshape")]

    var body: some View {
        if !unlock.unlocked {
            PaywallView()
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await unlock.refreshStatus() } }
                }
        } else {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("🚢 小新郵輪助手 ✨")
                    .font(.title2).bold()
                    .foregroundStyle(Color(red:0.10,green:0.25,blue:0.40))
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Theme.header)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { i, t in
                        Button { tab = i } label: {
                            Label(t.0, systemImage: t.1)
                                .font(.subheadline).bold()
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .foregroundStyle(tab == i ? .white : Theme.navy)
                                .background(tab == i ? AnyShapeStyle(Theme.header) : AnyShapeStyle(Color.white), in: Capsule())
                                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .background(Theme.bg)

            Group {
                switch tab {
                case 0: HomeView()
                case 1: ScanView()
                case 2: GuideView()
                case 3: ChatView()
                case 4: BookingsView()
                default: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.light)
        .task { updateVersion = await UpdateChecker.check() }
        .alert("有新版 v\(updateVersion ?? "")", isPresented: Binding(get: { updateVersion != nil }, set: { if !$0 { updateVersion = nil } })) {
            Button("稍後再說", role: .cancel) {}
            Button("前往下載") {
                if let url = URL(string: "https://rong0912236207-stack.github.io/stardream-downloads/") {
                    UIApplication.shared.open(url)
                }
            }
        } message: {
            Text("蘋果版更新需下載新版重新安裝，帳號資料會保留。不更新也能繼續用。")
        }
        }
    }
}

/// 探索星號攻略（外部網站，App 內開啟）
struct GuideView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GuideWebView()
            }
                .navigationTitle("探索星號攻略")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct ChatView: View { var body: some View { GuideWebView(urlString: "https://rong0912236207-stack.github.io/stardream-downloads/chat.html") } }
struct GuideWebView: UIViewRepresentable {
    var urlString: String = "https://rong0912236207-stack.github.io/stardream-downloads/guide.html"
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.allowsBackForwardNavigationGestures = true
        webView.uiDelegate = context.coordinator
        webView.navigationDelegate = context.coordinator
        if let url = URL(string: urlString) {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            webView.load(request)
        }
        return webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}

    /// 攻略外連（KKday/JOYTEL/蝦皮聯盟 target=_blank）：站內留 WebView，外部連結開 Safari。
    final class Coordinator: NSObject, WKUIDelegate, WKNavigationDelegate {
        private let guideHost = "rong0912236207-stack.github.io"

        private func openExternal(_ url: URL) {
            guard url.scheme == "http" || url.scheme == "https" else { return }
            UIApplication.shared.open(url)
        }

        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url {
                if url.host == guideHost {
                    webView.load(navigationAction.request)
                } else {
                    openExternal(url)
                }
            }
            return nil
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               url.host != guideHost {
                openExternal(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

// MARK: - 付費開啟（iOS v4.6，同安卓 v3.41/桌面 v1.8.25）
// 打開程式付費 NT$100 一次、綁定這台機器一直使用（不是月費），開啟後所有功能都能用，
// 含查房間、攻略、聊天室、已訂房間、查看付款方式。未付費只顯示付費頁，不能使用。
// 綠界付款自動解鎖（xiaoxin-unlock 伺服器）；保留機器碼＋啟動碼免費開通指定機器。
// 啟動碼密鑰不放公開原始碼：打包時由 GitHub Actions secret LICENSE_PARTS 注入（同桌面版）。


@MainActor
final class UnlockStore: ObservableObject {
    static let shared = UnlockStore()
    private let api = "https://xiaoxin-unlock.rong0912236207.workers.dev"
    private let defaults = UserDefaults.standard

    @Published private(set) var unlocked: Bool
    @Published var message: String = ""
    @Published var payHTML: String?

    private init() {
        unlocked = defaults.bool(forKey: "unlockPaid") || defaults.bool(forKey: "unlockManual")
    }

    var deviceId: String {
        if let id = defaults.string(forKey: "unlockDeviceId"), !id.isEmpty { return id }
        let id = "dev-" + UUID().uuidString.lowercased()
        defaults.set(id, forKey: "unlockDeviceId")
        return id
    }

    var machineCode: String {
        let hash = SHA256.hash(data: Data(deviceId.utf8))
        let hex = hash.prefix(6).map { String(format: "%02X", $0) }.joined()
        return "\(hex.prefix(4))-\(hex.dropFirst(4).prefix(4))-\(hex.dropFirst(8).prefix(4))"
    }

    private func setUnlocked(paid: Bool) {
        defaults.set(true, forKey: paid ? "unlockPaid" : "unlockManual")
        unlocked = true
        message = "已付費開啟，所有功能都能使用了"
        payHTML = nil
    }

    func refreshStatus() async {
        guard !unlocked,
              let encoded = deviceId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(api)/api/status?deviceId=\(encoded)"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["activated"] as? Bool == true
        else { return }
        setUnlocked(paid: true)
    }

    func startPay() async {
        message = "正在建立訂單…"
        do {
            var request = URLRequest(url: URL(string: "\(api)/api/order")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["deviceId": deviceId])
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw NSError(domain: "unlock", code: 1)
            }
            if obj["alreadyActivated"] as? Bool == true {
                await refreshStatus()
                if !unlocked { setUnlocked(paid: true) }
                return
            }
            guard obj["ok"] as? Bool == true,
                  let action = obj["action"] as? String,
                  let params = obj["params"] as? [String: Any] else {
                throw NSError(domain: "unlock", code: 2)
            }
            func esc(_ v: String) -> String {
                v.replacingOccurrences(of: "&", with: "&amp;")
                 .replacingOccurrences(of: "\"", with: "&quot;")
                 .replacingOccurrences(of: "<", with: "&lt;")
            }
            var html = "<html><body><form id=f method=POST action=\"\(esc(action))\">"
            for (k, v) in params {
                html += "<input type=hidden name=\"\(esc(k))\" value=\"\(esc(String(describing: v)))\">"
            }
            html += "</form><script>document.getElementById('f').submit()</script></body></html>"
            payHTML = html
            message = "已開啟綠界付款頁，付完回到程式會自動解鎖（正在確認付款…）"
            Task { await pollUnlock() }
        } catch {
            message = "建立訂單失敗，請檢查網路再試一次。"
        }
    }

    private func pollUnlock() async {
        for _ in 0..<60 {
            if unlocked { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await refreshStatus()
        }
    }

    // 啟動碼驗證（同桌面/安卓：HMAC-SHA256("stardream-activate:"+機器碼去符號) 前 16 碼）
    private let licenseParts: [String] = __LICENSE_PARTS__

    private var licenseSecret: String {
        licenseParts.compactMap { part in
            Data(base64Encoded: part).flatMap { String(data: $0, encoding: .utf8) }
                .map { String($0.reversed()) }
        }.joined()
    }

    func activate(code: String) {
        let norm = code.uppercased().filter { $0.isLetter || $0.isNumber }
        let mc = machineCode.filter { $0.isLetter || $0.isNumber }
        let secret = licenseSecret
        guard !secret.isEmpty, !norm.isEmpty else {
            message = norm.isEmpty ? "請輸入啟動碼。" : "啟動碼不正確。"
            return
        }
        let key = SymmetricKey(data: Data(secret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data("stardream-activate:\(mc)".utf8), using: key)
        let hex = mac.map { String(format: "%02X", $0) }.joined()
        if String(hex.prefix(16)) == norm {
            setUnlocked(paid: false)
            message = "啟動成功，所有功能都能使用了"
        } else {
            message = "啟動碼不正確。"
        }
    }
}

struct PayWebView: UIViewRepresentable {
    let html: String
    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.loadHTMLString(html, baseURL: nil)
        return webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct PaywallView: View {
    @ObservedObject private var unlock = UnlockStore.shared
    @State private var code = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("🔓 打開程式付費 NT$100 一次，綁定這台機器一直使用")
                    .font(.title3).bold()
                Text("開啟後所有功能都能用：查房間、攻略、聊天室、已訂房間、查看付款方式（看港務費能不能用客房積分抵扣、扣幾分、實際金額）")
                Text("付費 NT$100 一次即可一直使用，不是月費；付費即自動解鎖開啟，不用打任何碼。查付款方式請慢慢一個一個查，不要一次查一堆，官網會擋。")
                if !unlock.message.isEmpty {
                    Text(unlock.message).foregroundStyle(Theme.pink).bold()
                }
                Button {
                    Task { await unlock.startPay() }
                } label: {
                    Text("付費 NT$100 一次解鎖一直使用（信用卡／Apple Pay）")
                        .font(.headline).bold()
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.navy)

                Button("已付款，重新檢查解鎖") {
                    unlock.message = "確認付款中…"
                    Task {
                        await unlock.refreshStatus()
                        if !unlock.unlocked {
                            unlock.message = "尚未確認付款，付完請稍等再按重新檢查。"
                        }
                    }
                }
                .buttonStyle(.bordered)

                Text("不會用程式沒關係！幫你查探索星號房間和積分；代查房代訂房費用洽詢，LINE聯繫 @577nxwzp")
                Link("LINE 聯繫作者 @577nxwzp", destination: URL(string: "https://lin.ee/96I2R0O")!)

                Divider()
                Text("已有啟動碼（免費啟用）").font(.headline).bold()
                Text("機器碼：\(unlock.machineCode)").font(.headline)
                Button("複製機器碼") {
                    UIPasteboard.general.string = unlock.machineCode
                    unlock.message = "機器碼已複製，傳給作者取得啟動碼"
                }
                .buttonStyle(.bordered)
                TextField("輸入啟動碼 XXXX-XXXX-XXXX-XXXX", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                Button("啟動") { unlock.activate(code: code) }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.pink)
                Text("作者：小新・版本：v\(Theme.appVersion)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.light)
        .sheet(isPresented: Binding(get: { unlock.payHTML != nil },
                                     set: { if !$0 { unlock.payHTML = nil } })) {
            if let html = unlock.payHTML {
                NavigationStack {
                    PayWebView(html: html)
                        .navigationTitle("綠界付款 NT$100")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("關閉付款頁") { unlock.payHTML = nil }
                            }
                        }
                }
            }
        }
        .task { await unlock.refreshStatus() }
    }
}

