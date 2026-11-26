import Foundation
import UserNotifications

enum Notifier {
    private static var hasRequestedAuth = false

    private static var isBundledApp: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    static func requestPermissionIfPossible() {
        guard isBundledApp, !hasRequestedAuth else { return }
        hasRequestedAuth = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Only sends notifications at the 3 allowed milestones: start, live complete (or done), failed/interrupted.
    static func send(title: String, body: String) {
        guard isBundledApp else { return }
        requestPermissionIfPossible()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let req = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }
}
