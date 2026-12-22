import SwiftUI
import UserNotifications

@main
struct InbeatApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase
    @State private var model = AppModel.shared

    init() {
        AppModel.shared.observe()
        Reports.shared.scheduleAll()
    }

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
        Reports.shared.report(for: response.notification.request.identifier)?.ask()
    }
    /// Only reaches the app while it is still running. Otherwise the next change in Health, or opening the app, catches up.
    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        Task { await AppModel.shared.unlocked() }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        .banner
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.signedIn, model.setUp {
            MainTabs()
        } else {
            NavigationStack {
                if model.signedIn { ShareView() } else { WelcomeView() }
            }
        }
    }
}

struct MainTabs: View {
    var body: some View {
        TabView {
            NavigationStack { HomeView() }
                .tabItem { Label("Home", systemImage: "house").accessibilityIdentifier("tab_home") }
            NavigationStack { ReportsView() }
                .tabItem { Label("Reports", systemImage: "doc.text").accessibilityIdentifier("tab_reports") }
            NavigationStack { SettingsView() }
                .tabItem { Label("Settings", systemImage: "person").accessibilityIdentifier("tab_settings") }
        }
    }
}
