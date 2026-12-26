import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var session: SessionStore
    @State private var notificationAuthorized: Bool?
    @State private var editingAccount: SavedAccount?
    @State private var showingNewAccount = false
    @State private var showingLogin = false
    @State private var updateMessage: String?
    @ObservedObject private var unlock = UnlockStore.shared

    var body: some View {
        NavigationStack {
            List {
                Section("已儲存帳號") {
                    if session.savedAccounts.isEmpty {
                        Text("尚未儲存帳號。新增後，登入頁點一下就能自動填入。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(session.savedAccounts) { account in
                        Button {
                            editingAccount = account
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.nickname)
                                        .foregroundStyle(.primary)
                                    Text("會員編號 \(account.membershipID)")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "pencil")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        session.deleteSavedAccounts(at: offsets)
                    }
                    Button {
                        showingNewAccount = true
                    } label: {
                        Label("新增帳號", systemImage: "plus.circle")
                    }
                    Text("會員編號與 PIN 只存在這支手機的 Keychain，不會上傳。登入時仍需自己完成驗證並按登入。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("帳號") {
                    if session.isLoggedIn {
                        Button("切換帳號（登出後重新登入）") {
                            Task {
                                await session.logout()
                                showingLogin = true
                            }
                        }
                        Button("登出並清除登入狀態", role: .destructive) {
                            Task { await session.logout() }
                        }
                    } else {
                        Button("登入") { showingLogin = true }
                    }
                }

                Section("付費開啟") {
                    Text(unlock.unlocked
                         ? "已付費開啟 ✅ 所有功能都能使用"
                         : "尚未付費開啟（付費 NT$100 或輸入啟動碼）")
                    Text("🔓 付費 NT$100 一次即可一直使用（綁定這台機器，不是月費）：開啟後所有功能都能用，包含查房間、攻略、聊天室、已訂房間、查看付款方式（看港務費能不能用客房積分抵扣）")
                        .font(.footnote)
                    Text("機器碼：\(unlock.machineCode)")
                    Link("LINE 聯繫作者 @577nxwzp", destination: URL(string: "https://lin.ee/96I2R0O")!)
                    Text("不會用程式沒關係！幫你查探索星號房間和積分；代查房代訂房費用洽詢，LINE聯繫 @577nxwzp")
                        .font(.footnote)
                }

                Section("關於") {
                    LabeledContent("作者", value: "小新")
                    LabeledContent("版本", value: "v\(Theme.appVersion)")
                    Button("檢查更新") {
                        Task {
                            if let v = await UpdateChecker.check() {
                                updateMessage = "有新版 v\(v)，請到下載網站下載新版重新安裝，帳號資料會保留。"
                            } else {
                                updateMessage = "已是最新版 v\(Theme.appVersion)"
                            }
                        }
                    }
                    Link("官方網站", destination: WebSession.homeURL)
                    Text("本 App 為查詢工具，與 StarDream Cruises 無官方合作關係；房間、積分與港務費以官方網站顯示為準。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("設定")
            .cruiseBackground()
            .alert("檢查更新", isPresented: Binding(get: { updateMessage != nil }, set: { if !$0 { updateMessage = nil } })) { Button("好") {} } message: { Text(updateMessage ?? "") }
            .sheet(isPresented: $showingNewAccount) {
                SavedAccountEditor(account: SavedAccount(nickname: "", membershipID: "", pin: "")) { saved in
                    session.upsertSavedAccount(saved)
                }
            }
            .sheet(item: $editingAccount) { account in
                SavedAccountEditor(account: account) { saved in
                    session.upsertSavedAccount(saved)
                }
            }
            .sheet(isPresented: $showingLogin) {
                LoginView()
                    .environmentObject(session)
            }
        }
    }
}

/// 新增／編輯已儲存帳號。
private struct SavedAccountEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var nickname: String
    @State private var membershipID: String
    @State private var pin: String
    private let originalID: UUID
    private let onSave: (SavedAccount) -> Void

    init(account: SavedAccount, onSave: @escaping (SavedAccount) -> Void) {
        self.originalID = account.id
        self.onSave = onSave
        _nickname = State(initialValue: account.nickname)
        _membershipID = State(initialValue: account.membershipID)
        _pin = State(initialValue: account.pin)
    }

    private var canSave: Bool {
        !nickname.trimmingCharacters(in: .whitespaces).isEmpty &&
        !membershipID.trimmingCharacters(in: .whitespaces).isEmpty &&
        !pin.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("暱稱（例如：我的、老婆的）", text: $nickname)
                TextField("會員編號", text: $membershipID)
                    .keyboardType(.numberPad)
                    .autocorrectionDisabled()
                SecureField("PIN", text: $pin)
                    .keyboardType(.numberPad)
                Text("只存在這支手機的 Keychain，不會上傳或記錄。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("儲存帳號")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        onSave(SavedAccount(
                            id: originalID,
                            nickname: nickname.trimmingCharacters(in: .whitespaces),
                            membershipID: membershipID.trimmingCharacters(in: .whitespaces),
                            pin: pin))
                        dismiss()
                    }
                    .bold()
                    .disabled(!canSave)
                }
            }
        }
    }
}
