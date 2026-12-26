import Foundation
import UserNotifications

/// 原生定时提醒（iOS 版）：把页面算好的提醒时间表排成系统本地通知，App 关掉也能准时提醒。
///
/// - 页面脚本（HTML 里的 `/* APP TRIP NOTIFY */`）通过桥发来 19 条 `{id, at, page, title, body}`；
/// - 这里用 UNCalendarNotificationTrigger 按「年月日时分秒」定时（到点由系统弹出，不依赖进程存活）；
/// - 点通知打开 App 并切到「交通」页；
/// - iOS 没有"精确闹钟"开关，status 里 exact 恒为 true，只检查通知权限。
final class TripNotify: NSObject, UNUserNotificationCenterDelegate {
    static let shared = TripNotify()
    static let statusChanged = Notification.Name("TripNotifyStatusChanged")

    private let center = UNUserNotificationCenter.current()
    private let itemsKey = "trip_notify.items"

    /// 页面就绪后由 WebViewController 设置：收到通知点击时切页
    var onOpenPage: ((String) -> Void)?
    private var pendingPage: String?

    // MARK: - 通知权限

    /// 首次启动请求通知授权（系统只会弹一次；拒绝后由交通页状态条的「去开启」引导去设置）
    func requestAuthorizationIfNeeded() {
        center.getNotificationSettings { [weak self] settings in
            guard let self = self else { return }
            if settings.authorizationStatus == .notDetermined {
                self.center.requestAuthorization(options: [.alert, .sound]) { _, _ in
                    self.fetchStatus { json in
                        DispatchQueue.main.async {
                            NotificationCenter.default.post(name: TripNotify.statusChanged, object: json)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 同步时间表

    /// 页面调 `TripNotify.sync(json)`：重排全部系统通知，然后回调最新状态 JSON
    func sync(json: String, completion: @escaping (String) -> Void) {
        let items = TripNotify.parse(json)
        DispatchQueue.main.async {
            UserDefaults.standard.set(json, forKey: self.itemsKey)
        }
        center.getNotificationSettings { [weak self] settings in
            guard let self = self else { return }
            let authorized = TripNotify.isAuthorized(settings.authorizationStatus)
            self.center.getPendingNotificationRequests { pending in
                let old = pending.map { $0.identifier }.filter { $0.hasPrefix("trip-") }
                self.center.removePendingNotificationRequests(withIdentifiers: old)

                let now = Date().timeIntervalSince1970
                var scheduled = 0
                for it in items {
                    guard it.at > now + 1 else { continue }
                    let date = Date(timeIntervalSince1970: it.at)
                    let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                    let content = UNMutableNotificationContent()
                    content.title = it.title
                    content.body = it.body
                    content.sound = .default
                    content.userInfo = ["page": it.page]
                    let req = UNNotificationRequest(identifier: it.id, content: content, trigger: trigger)
                    self.center.add(req, withCompletionHandler: nil)
                    scheduled += 1
                }
                completion(self.statusJSON(notif: authorized, count: scheduled))
            }
        }
    }

    func fetchStatus(_ completion: @escaping (String) -> Void) {
        center.getNotificationSettings { [weak self] settings in
            guard let self = self else { return }
            let ok = TripNotify.isAuthorized(settings.authorizationStatus)
            self.center.getPendingNotificationRequests { pending in
                let n = pending.filter { $0.identifier.hasPrefix("trip-") }.count
                completion(self.statusJSON(notif: ok, count: n))
            }
        }
    }

    func consumePendingPage() -> String? {
        let p = pendingPage
        pendingPage = nil
        return p
    }

    private func statusJSON(notif: Bool, count: Int) -> String {
        return "{\"notif\":\(notif ? "true" : "false"),\"exact\":true,\"count\":\(count)}"
    }

    // MARK: - 解析页面传来的时间表

    private struct Item {
        let id: String
        let at: TimeInterval   // 秒（页面给的是毫秒时间戳）
        let title: String
        let body: String
        let page: String
    }

    private static func parse(_ json: String) -> [Item] {
        guard let data = json.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return []
        }
        var out: [Item] = []
        for d in arr {
            guard let id = d["id"] as? String,
                  let atMs = d["at"] as? Double,
                  let title = d["title"] as? String else { continue }
            let body = d["body"] as? String ?? ""
            var page = d["page"] as? String ?? "transport"
            if page.range(of: "^[a-z0-9/_-]+$", options: .regularExpression) == nil { page = "transport" }
            out.append(Item(id: id, at: atMs / 1000.0, title: title, body: body, page: page))
        }
        return out
    }

    private static func isAuthorized(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return true
        default:
            return false
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// App 在前台时由页面内横幅提醒，不重复弹系统通知
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([])
    }

    /// 点通知：打开 App 并切到交通页
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let page = response.notification.request.content.userInfo["page"] as? String ?? "transport"
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let cb = self.onOpenPage {
                cb(page)
            } else {
                self.pendingPage = page
            }
        }
        completionHandler()
    }
}
