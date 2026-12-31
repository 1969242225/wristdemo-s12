import Foundation
import UserNotifications
import WatchKit

/// One local alert per completed request. This does not start new model calls
/// or claim that watchOS will keep foreground networking alive when suspended.
final class ReplyCompletionAlert: NSObject, UNUserNotificationCenterDelegate {
    private static let retainedDelegate = ReplyCompletionAlert()
    private static let prefix = "startalk.reply."
    private static let preferenceKey = "watch-reply-alerts-v1"

    @MainActor
    static func install() {
        UNUserNotificationCenter.current().delegate = retainedDelegate
    }

    private static var enabled: Bool {
        UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true
    }

    @MainActor
    static func preparePermission() async {
        guard enabled, WKApplication.shared().applicationState == .active else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    @MainActor
    static func replyArrived(id: UUID) async {
        guard enabled else { return }
        if WKApplication.shared().applicationState == .active {
            WKInterfaceDevice.current().play(.success)
        } else {
            let content = UNMutableNotificationContent()
            content.title = "星语有新消息"
            content.body = "回复已到达，抬腕查看。"
            content.sound = .default
            // Generic notification: no question, response, or credentials on lock screen.
            let request = UNNotificationRequest(identifier: prefix + id.uuidString, content: content, trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    // Always On/frontmost inactive apps can still receive willPresent.
    // Deliver reply alerts through the system instead of foreground-only haptics.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if notification.request.identifier.hasPrefix(Self.prefix), Self.enabled {
            completionHandler([.banner, .sound])
        } else {
            completionHandler([])
        }
    }
}
