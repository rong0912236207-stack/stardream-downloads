import Foundation
import WebKit

/// 持有唯一的 WKWebView，負責載入官方網站、執行 JS 擷取腳本。
///
/// 安全設計：
/// - 登入頁就是官方網站本身（https://sdr.stardreamcruises.com/login），
///   使用者自己輸入 Membership ID、PIN，自己完成 reCAPTCHA 驗證。
/// - App 不讀取、不儲存、不傳送帳號密碼；密碼只進官方網站。
/// - 不繞過任何驗證機制。
/// - 登出時清除網站資料（cookie / localStorage）。
@MainActor
final class WebSession: NSObject, ObservableObject {
    static let baseURL = URL(string: "https://sdr.stardreamcruises.com")!
    static let loginURL = URL(string: "https://sdr.stardreamcruises.com/login")!
    static let homeURL = URL(string: "https://sdr.stardreamcruises.com/")!
    static let myAccountURL = URL(string: "https://sdr.stardreamcruises.com/my-account")!
    static let bookingURL = URL(string: "https://sdr.stardreamcruises.com/booking")!

    let webView: WKWebView

    @Published var currentURL: URL?
    @Published var isLoading: Bool = false
    /// 每次頁面載入完成 +1，掃描流程用來等待換頁
    @Published var loadCounter: Int = 0

    private var loadContinuations: [CheckedContinuation<Void, Never>] = []

    override init() {
        let config = WKWebViewConfiguration()
        // 使用預設 websiteDataStore，讓登入狀態（cookie）能保留，
        // 使用者不用每次開 App 都重新登入。密碼本身不會被 App 儲存。
        config.websiteDataStore = .default()
        // 允許 JS（官方網站需要）
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    func load(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    /// 等待下一次頁面載入完成（或逾時）。
    func waitForLoad(timeoutSeconds: Double = 20) async {
        if !isLoading { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            loadContinuations.append(continuation)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                self.resumeLoadWaiters()
            }
        }
    }

    private func resumeLoadWaiters() {
        let waiters = loadContinuations
        loadContinuations.removeAll()
        waiters.forEach { $0.resume() }
    }

    /// 執行 JS 並把回傳的 JSON 字串 decode 成指定型別。
    func evaluateJSON<T: Decodable>(_ script: String, as type: T.Type) async -> T? {
        do {
            let raw = try await webView.evaluateJavaScript(script)
            guard let text = raw as? String,
                  let data = text.data(using: .utf8) else {
                return nil
            }
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            return nil
        }
    }

    /// 登出：前往官方登出（若有）並清除本機網站資料。
    func logout() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let ours = records.filter { $0.displayName.contains("stardreamcruises") }
        await store.removeData(ofTypes: types, for: ours)
        load(Self.loginURL)
    }
}

extension WebSession: WKNavigationDelegate {
    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor in self.isLoading = true }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.isLoading = false
            self.currentURL = webView.url
            self.loadCounter += 1
            self.resumeLoadWaiters()
        }
    }

    nonisolated func webView(_ webView: WKWebView,
                             didFail navigation: WKNavigation!,
                             withError error: Error) {
        Task { @MainActor in
            self.isLoading = false
            self.resumeLoadWaiters()
        }
    }

    nonisolated func webView(_ webView: WKWebView,
                             didFailProvisionalNavigation navigation: WKNavigation!,
                             withError error: Error) {
        Task { @MainActor in
            self.isLoading = false
            self.resumeLoadWaiters()
        }
    }
}
