import AppKit
import UserNotifications

/// For a followed session's reply: a sound plus a macOS notification with a Play button.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onPlay: ((String) -> Void)? // session id

    private static let category = "PROMPTBACK_READY"
    private static let playAction = "PLAY"

    /// UNUserNotificationCenter needs a real app bundle; `swift run` has none.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    func setUp() {
        guard let center = center else { return }
        center.delegate = self
        let play = UNNotificationAction(identifier: Self.playAction, title: "Play", options: [.foreground])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [play], intentIdentifiers: [])])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func replyReady(_ s: TrackedSession, ding: Bool) {
        if ding { NSSound(named: "Glass")?.play() }
        guard let center = center else { return }
        let content = UNMutableNotificationContent()
        content.title = "Reply ready: \(s.title)"
        content.body = "\(s.host.label). Tap right Option or click to listen."
        content.categoryIdentifier = Self.category
        content.userInfo = ["sessionId": s.id]
        center.add(UNNotificationRequest(identifier: "reply-\(s.id)", content: content, trigger: nil))
    }

    func clear(_ sessionId: String) {
        center?.removeDeliveredNotifications(withIdentifiers: ["reply-\(sessionId)"])
    }

    // Clicking the notification or its Play button plays that session.
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if let id = response.notification.request.content.userInfo["sessionId"] as? String {
            DispatchQueue.main.async { self.onPlay?(id) }
        }
        done()
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list]) // our own ding already played
    }
}
