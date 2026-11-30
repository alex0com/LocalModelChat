import Foundation
import UIKit
import UserNotifications

/// Keeps replies streaming briefly after the app leaves the screen, and tells the user when a
/// reply finished (or stopped) while the app was in the background.
@MainActor
final class BackgroundActivity {
    static let shared = BackgroundActivity()

    private var tasks: [UUID: UIBackgroundTaskIdentifier] = [:]
    private var notificationsRequested = false

    /// A generation started for `conversationID`.
    func begin(_ conversationID: UUID) {
        guard tasks[conversationID] == nil else { return }
        let identifier = UIApplication.shared.beginBackgroundTask(withName: "Reply \(conversationID.uuidString)") { [weak self] in
            // iOS is about to suspend the app: the stream will stop; the chat shows it as interrupted.
            MainActor.assumeIsolated { self?.end(conversationID) }
        }
        tasks[conversationID] = identifier
    }

    /// The app is leaving the screen. The first time this happens during a reply, ask once whether
    /// the user wants a notification when replies finish.
    func appMovedToBackground() {
        guard !tasks.isEmpty else { return }
        requestNotificationPermissionIfNeeded()
    }

    /// The generation ended. Posts a notification if the app isn't on screen.
    func end(_ conversationID: UUID, title: String? = nil, body: String? = nil) {
        if let title, UIApplication.shared.applicationState != .active {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body ?? ""
            content.sound = .default
            content.userInfo = ["conversationID": conversationID.uuidString]
            let request = UNNotificationRequest(identifier: conversationID.uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
        if let identifier = tasks.removeValue(forKey: conversationID) {
            UIApplication.shared.endBackgroundTask(identifier)
        }
    }

    private func requestNotificationPermissionIfNeeded() {
        guard !notificationsRequested else { return }
        notificationsRequested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}
