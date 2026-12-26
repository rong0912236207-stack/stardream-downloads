import SwiftUI
import WebKit

/// 把 WebSession 持有的 WKWebView 放進 SwiftUI。
/// 登入時顯示的就是官方網站頁面，使用者自己輸入帳密、自己完成驗證。
struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
