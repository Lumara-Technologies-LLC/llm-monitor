import Foundation
import LLMMonitorCore
import UserNotifications

@MainActor
final class AlertNotifier {
    private var hasRequestedAuthorization = false

    private var isSupportedAppBundle: Bool {
        Bundle.main.bundleIdentifier != nil
            && Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    func requestAuthorizationIfNeeded() {
        guard isSupportedAppBundle, !hasRequestedAuthorization else { return }
        hasRequestedAuthorization = true

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func deliver(_ alerts: [MonitorAlert]) {
        guard isSupportedAppBundle, !alerts.isEmpty else { return }
        requestAuthorizationIfNeeded()

        let center = UNUserNotificationCenter.current()
        for alert in alerts {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = .default

            let request = UNNotificationRequest(
                identifier: alert.id,
                content: content,
                trigger: nil
            )
            center.add(request) { _ in }
        }
    }
}
