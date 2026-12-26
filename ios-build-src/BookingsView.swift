import SwiftUI

struct BookingsView: View {
    @EnvironmentObject private var session: SessionStore
    @State private var showingLogin = false
    @StateObject private var passengers = PassengersStore()

    var body: some View {
        NavigationStack {
            List {
                if !session.isLoggedIn {
                    Section {
                        Text("登入後顯示你的已訂房間。")
                            .foregroundStyle(.black)
                        Button("前往官方網站登入") {
                            showingLogin = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if session.bookings.isEmpty {
                    Section {
                        Text("目前讀不到訂房紀錄。官方頁面載入較慢，請按重新整理再試；若仍無資料，代表目前沒有訂房。")
                            .font(.footnote)
                            .foregroundStyle(.black)
                    }
                } else {
                    Section("我的客房積分預訂（\(session.bookings.count) 筆）") {
                        ForEach(session.bookings) { booking in
                            bookingRow(booking)
                        }
                    }
                }
            }
            .navigationTitle("我的訂房")
            .cruiseBackground()
            .onAppear { if session.isLoggedIn { Task { await session.refreshAccountAndBookings() } } }
            .toolbar {
                if session.isLoggedIn {
                    ToolbarItem(placement: .primaryAction) {
                        Button("重新整理") {
                            Task { await session.refreshAccountAndBookings() }
                        }
                    }
                }
            }
            .sheet(isPresented: $showingLogin) {
                LoginView()
            }
        }
    }

    private func bookingRow(_ booking: Booking) -> some View {
        let depDate = DesktopSync.fmtBookingDate(booking.departureDate)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("🧾 \(booking.bookingNumber)")
                    .font(.headline)
                Spacer()
                if let status = booking.status {
                    Text(DesktopSync.zhText(status))
                        .font(.subheadline)
                        .foregroundStyle(.black)
                }
            }
            if let vessel = booking.vessel {
                Text("🚢 \(DesktopSync.zhText(vessel))")
                    .font(.subheadline)
            }
            if let itinerary = booking.itinerary {
                Text("🚢 \(DesktopSync.zhText(itinerary))")
                    .font(.subheadline).bold()
                    .foregroundStyle(Color(red: 0.05, green: 0.25, blue: 0.65))
            }
            if let port = booking.departingPort {
                Text("出發港口：\(DesktopSync.portDisplay(port))")
                    .font(.footnote)
                    .foregroundStyle(.black)
            }
            if booking.departureDate != nil {
                Text("📅 出發日期：\(depDate)")
                    .font(.footnote)
                    .foregroundStyle(.black)
            }
            if let cabin = booking.cabinType {
                let zh = DesktopSync.zhText(cabin)
                Text("艙型：\(zh)（\(DesktopSync.occupancy(zh))）")
                    .font(.footnote)
            }
            if let used = booking.cabinCreditsUsed {
                Text("扣除客房積分：\(used) 分")
                    .font(.footnote)
            }
            if booking.portChargesPaidByCredits == true {
                Label("港務費以客房積分抵扣", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.green)
            }
            passengersSection(booking)
            if DesktopSync.isISODate(depDate) {
                ItinerarySectionView(date: depDate,
                                     port: booking.departingPort ?? "基隆",
                                     itineraryName: booking.itinerary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func passengersSection(_ booking: Booking) -> some View {
        switch passengers.states[booking.bookingNumber] {
        case .loading:
            HStack {
                ProgressView()
                Text("讀取乘客中…（到官網訂單詳情讀取）")
                    .font(.subheadline)
            }
        case .loaded(let names):
            passengersButton(booking)
            VStack(alignment: .leading, spacing: 3) {
                Text("👥 乘客名單")
                    .font(.subheadline).bold()
                ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                    Text((i == 0 ? "主乘客：" : "同行乘客：") + name)
                        .font(.body)
                }
                Text("官網訂單詳情沒有獨立主訂者欄位，依名單順序第一位標主乘客、其餘同行。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(red: 1.0, green: 0.97, blue: 0.98), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(red: 1.0, green: 0.78, blue: 0.87), lineWidth: 1.5))
        case .failed(let message):
            passengersButton(booking)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.red)
        case nil:
            passengersButton(booking)
        }
    }

    private func passengersButton(_ booking: Booking) -> some View {
        Button {
            Task { await passengers.load(session: session, bookingNumber: booking.bookingNumber) }
        } label: {
            Text("👥 查看乘客")
                .font(.subheadline).bold()
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color(red: 1.0, green: 0.95, blue: 0.98), in: Capsule())
                .overlay(Capsule().stroke(Color(red: 1.0, green: 0.78, blue: 0.87), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

}
