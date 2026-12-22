import SwiftUI
import UserNotifications

@main
struct InbeatApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase
    @State private var model = AppModel.shared

    init() { AppModel.shared.observe() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(.ink)
                .onChange(of: phase, initial: true) {
                    if phase == .active { Task { await model.sync() } }
                }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    @MainActor
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if response.notification.request.identifier == MorningReport.notification { MorningReport.ask() }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        .banner
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            if !model.signedIn { WelcomeView() }
            else if !model.setUp { ShareView() }
            else { HomeView() }
        }
    }
}
