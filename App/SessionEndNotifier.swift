import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Delivers one optional, local completion notification. Permission is requested only
/// after the person enabled this setting and an app-owned session actually ends.
@MainActor
protocol SessionEndNotifying: AnyObject {
    func notifySessionEnded() async -> String?
}

final class NoopSessionEndNotifier: SessionEndNotifying {
    func notifySessionEnded() async -> String? { nil }
}

#if canImport(UserNotifications)
final class NativeSessionEndNotifier: SessionEndNotifying {
    private let center: UNUserNotificationCenter
    init(center: UNUserNotificationCenter = .current()) { self.center = center }

    func notifySessionEnded() async -> String? {
        let granted: Bool
        do {
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: granted = true
            case .notDetermined: granted = try await center.requestAuthorization(options: [.alert, .sound])
            case .denied: return "Session ended, but notifications are disabled in System Settings."
            @unknown default: return "Session ended, but notification permission is unavailable."
            }
            guard granted else { return "Session ended, but notification permission was not granted." }
            let content = UNMutableNotificationContent()
            content.title = "LidGuard session ended"
            content.body = "Normal lid sleep has been restored."
            content.sound = .default
            try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            return nil
        } catch {
            return "Session ended, but LidGuard could not deliver its notification."
        }
    }
}
#endif
