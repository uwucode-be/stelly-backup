import StellyCore
import UserNotifications

/// Wraps macOS notifications. Does nothing outside an app bundle.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()

    /// Returns false when the person refused notifications.
    func authorize() async -> Bool {
        center?.delegate = self
        return (try? await center?.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(_ notice: Notice) {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = String(notice.body.prefix(300))
        // Re-adding a delivered identifier updates it silently: remove it so the banner shows again.
        center?.removeDeliveredNotifications(withIdentifiers: [notice.id])
        center?.add(UNNotificationRequest(identifier: notice.id, content: content, trigger: nil))
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
