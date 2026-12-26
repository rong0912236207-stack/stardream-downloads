import SwiftUI

/// 登入頁：嵌入官方登入頁面。
/// 可點選已儲存帳號自動填入會員編號與 PIN（存於手機 Keychain），
/// 但驗證（我不是機器人）與按下登入都由使用者自己完成，App 不自動送出。
struct LoginView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var fillMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("這是官方網站登入頁。點已儲存帳號可自動填入，再自行完成驗證並按登入。帳號只存在這支手機的 Keychain。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground))

                if !session.savedAccounts.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(session.savedAccounts) { account in
                                Button {
                                    Task {
                                        let ok = await session.fillLoginFields(with: account)
                                        fillMessage = ok
                                            ? "已填入「\(account.nickname)」，請完成驗證後按登入。"
                                            : "自動填入失敗，請手動輸入會員編號與 PIN。"
                                    }
                                } label: {
                                    Label(account.nickname, systemImage: "person.crop.circle")
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(Color(.tertiarySystemBackground))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                } else {
                    Text("尚未儲存帳號，可到「設定」新增，之後登入不用再打。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let fillMessage {
                    Text(fillMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                WebViewContainer(webView: session.webSession.webView)
            }
            .navigationTitle("會員登入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("我已登入") {
                        Task {
                            await session.refreshAccountAndBookings()
                            dismiss()
                        }
                    }
                    .bold()
                }
            }
            .onAppear {
                session.webSession.load(WebSession.loginURL)
                if let first = session.savedAccounts.first {
                    Task {
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        let ok = await session.fillLoginFields(with: first)
                        fillMessage = ok ? "已自動填入「\(first.nickname)」，請完成驗證後按登入。" : nil
                    }
                }
            }
        }
    }
}
