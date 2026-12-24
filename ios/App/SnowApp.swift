import SwiftUI
import UserNotifications

@main
struct SnowApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(Router.shared)
                .onOpenURL { Router.shared.open(url: $0) }
        }
        // iOS wakes the app now and then to check the forecast for powder alerts.
        .backgroundTask(.appRefresh(AlertChecker.taskID)) {
            await AlertChecker.run()
            AlertChecker.schedule()
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .background { AlertChecker.schedule() }
            if newPhase == .active { Task { await AlertChecker.run() } }
        }
    }
}

/// Shows alerts while the app is open, and opens the mountain when one is tapped.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Pick up a recording that was running when iOS closed the app.
        TrackRecorder.shared.resumeIfNeeded()
        #if DEBUG
        // Launch with `-recordNow 1` to start recording (the build's recorder check uses this).
        if UserDefaults.standard.bool(forKey: "recordNow") { TrackRecorder.shared.start() }
        #endif
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if let id = response.notification.request.content.userInfo["resort"] as? String {
            await MainActor.run { Router.shared.openResort(id) }
        }
    }
}

/// Which tab is showing, and which mountain the Forecast tab should open.
@MainActor
final class Router: ObservableObject {
    static let shared = Router()
    /// Launch with `-startTab 1` to open on another tab (the build's screenshots use this).
    @Published var tab = UserDefaults.standard.integer(forKey: "startTab")
    @Published var resortToOpen: String?

    func openResort(_ id: String) {
        resortToOpen = id
        tab = 0
    }

    /// snowforecast://resort/vail, from the widget.
    func open(url: URL) {
        guard url.host == "resort", let id = url.pathComponents.dropFirst().first else { return }
        openResort(id)
    }
}
