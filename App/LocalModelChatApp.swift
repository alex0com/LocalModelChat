import GueeeCore
import SwiftUI
import UserNotifications

@main
struct LocalModelChatApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var app = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup(for: UUID.self) { $workspaceID in
            RootView(initialWorkspaceID: workspaceID)
                .environment(app)
                .environment(app.settingsStore)
                .preferredColorScheme(app.settingsStore.colorScheme)
        }
        .onChange(of: scenePhase) { _, phase in
            app.scenePhaseChanged(phase)
        }
        .commands {
            AppCommands()
        }
    }
}

/// Opens the chat a notification belongs to.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let raw = response.notification.request.content.userInfo["conversationID"] as? String,
              let id = UUID(uuidString: raw) else { return }
        await MainActor.run {
            NotificationCenter.default.post(name: .openConversation, object: nil, userInfo: ["conversationID": id])
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [] // The app is on screen; the chat itself shows the reply.
    }
}

extension Notification.Name {
    static let openConversation = Notification.Name("GUeeeChat.openConversation")
}
