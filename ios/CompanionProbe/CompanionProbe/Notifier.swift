// Local notifications for Claude Code permission prompts (ADR 0009). Garmin Connect can
// mirror iPhone notifications to the watch, which helps when AgentFlow isn't open there.
import UserNotifications

enum Notifier {
    private static var asked = false

    static func requestPermissionOnce() {
        guard !asked else { return }
        asked = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String, id: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    static func clear(id: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }
}
