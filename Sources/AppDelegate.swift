import UIKit
import UserNotifications

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // 通知代理尽早挂上：App 被通知点开冷启动时也能收到回调
        UNUserNotificationCenter.current().delegate = TripNotify.shared
        return true
    }
}
