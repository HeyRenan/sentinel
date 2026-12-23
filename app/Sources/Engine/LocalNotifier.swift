import Foundation
import UserNotifications

/// Native macOS notification delivery (zero `osascript`, zero `say`, zero blocking dialogs).
final class LocalNotifier: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled = true
    private var requestedAuth = false

    private static var isAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    func setEnabled(_ value: Bool) {
        lock.lock()
        enabled = value
        lock.unlock()
    }

    func requestAuthorizationIfNeeded() {
        guard Self.isAppBundle else { return }
        lock.lock()
        let shouldRequest = !requestedAuth
        requestedAuth = true
        lock.unlock()
        guard shouldRequest else { return }

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func send(title: String, body: String, critical: Bool) {
        guard Self.isAppBundle else { return }
        lock.lock()
        let isEnabled = enabled
        lock.unlock()
        guard isEnabled else { return }

        requestAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = critical ? tr("Sentinel — Critical Alert", pt: "Sentinel — Alerta Crítico") : "Sentinel"
        content.subtitle = String(title.prefix(120))
        content.body = String(body.prefix(240))
        content.sound = .default
        if #available(macOS 12.0, *) {
            content.interruptionLevel = critical ? .timeSensitive : .active
        }

        let request = UNNotificationRequest(
            identifier: "sentinel-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}
