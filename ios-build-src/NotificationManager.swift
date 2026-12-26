import Foundation
import UserNotifications

/// 本機通知：掃描完成後比對上次結果，有新房或扣分變少時通知使用者。
/// 注意：這是「使用者打開 App 掃描後」的本機通知；
/// App 在背景自動掃描需要官方授權與伺服器配合，本專案不做背景自動登入掃描。
@MainActor
final class NotificationManager {
    static let shared = NotificationManager()
    private init() {}

    private let snapshotKey = "lastScanSnapshot"

    func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    /// 比對新舊掃描結果並視設定發通知，最後存下新快照。
    func compareAndNotify(newOffers: [CabinOffer],
                          notifyNewCabins: Bool,
                          notifyPointsDrop: Bool) {
        let previous = loadSnapshot()
        saveSnapshot(newOffers)

        guard !previous.isEmpty else { return }
        let previousBySignature = Dictionary(
            previous.map { ($0.signature, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var messages: [String] = []
        for offer in newOffers {
            if let old = previousBySignature[offer.signature] {
                if notifyPointsDrop && offer.cabinCredits < old.cabinCredits {
                    messages.append("\(offer.port.displayName) \(offer.departureDate) \(offer.cabinTypeDisplayName) 扣分由 \(old.cabinCredits) 降為 \(offer.cabinCredits)")
                }
            } else if notifyNewCabins {
                messages.append("新房：\(offer.port.displayName) \(offer.departureDate) \(offer.cabinTypeDisplayName) 扣 \(offer.cabinCredits) 分")
            }
        }

        guard !messages.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = "客房積分查房通知"
        content.body = messages.prefix(3).joined(separator: "\n")
        if messages.count > 3 {
            content.body += "\n…共 \(messages.count) 項變化"
        }
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "cabin-scan-\(Date().timeIntervalSince1970)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func loadSnapshot() -> [CabinOffer] {
        guard let data = UserDefaults.standard.data(forKey: snapshotKey),
              let offers = try? JSONDecoder().decode([CabinOffer].self, from: data) else {
            return []
        }
        return offers
    }

    private func saveSnapshot(_ offers: [CabinOffer]) {
        if let data = try? JSONEncoder().encode(offers) {
            UserDefaults.standard.set(data, forKey: snapshotKey)
        }
    }
}
