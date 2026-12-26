import SwiftUI
import UserNotifications
import WidgetKit

@main
struct SnowForecastApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup { root }
            .backgroundTask(.appRefresh(AppConfig.refreshTaskID)) {
                AlertChecker.schedule()                          // first: if iOS stops us early, the next run is still booked
                _ = await AlertChecker.run()
                WidgetCenter.shared.reloadAllTimelines()
            }
            .onChange(of: phase) { _, new in
                if new == .background { AlertChecker.schedule() }
                if new == .active, !isFixture { Task { _ = await AlertChecker.run() } }
            }
    }

    @ViewBuilder private var root: some View {
        #if DEBUG
        if DebugLaunch.current.gallery { ComponentGallery() } else { RootView().environment(AppEnvironment.shared) }
        #else
        RootView().environment(AppEnvironment.shared)
        #endif
    }
    /// A fixture run stays off the network.
    private var isFixture: Bool {
        #if DEBUG
        DebugLaunch.current.fixture != nil || DebugLaunch.current.gallery
        #else
        false
        #endif
    }
}

/// Shows alerts while the app is open, and opens the mountain when one is tapped.
/// The delegate is set before launch finishes: any later and the tap that started the app is lost.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let id = response.notification.request.content.userInfo["resort"] as? String else { return }    // the old app's key, kept by AlertChecker
        await MainActor.run {
            let env = AppEnvironment.shared
            if env.catalog.byID[id] != nil { env.router.open(.resort(id: id, section: nil, day: nil)) }
        }
    }
}
