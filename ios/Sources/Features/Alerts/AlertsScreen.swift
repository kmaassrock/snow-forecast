import SwiftUI
import UserNotifications

/// Powder alerts, then the app's settings (02 §4.13).
struct AlertsScreen: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var permission: UNAuthorizationStatus?        // nil until read, so the banner can't flash

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Group {
                    if permission == .denied { AlertsPermissionBanner() }
                    AlertsRulesSection(permission: $permission)
                    if !env.settings.alertRules.isEmpty { AlertsCheckSection(permission: $permission) }
                    AlertsChannelsSection()
                    AlertsAppearanceSection()
                    AlertsAboutSection()
                }
                .listRowBackground(SnowTheme.C.surface)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(SnowTheme.C.canvas)
            .navigationTitle("Alerts")
            .task(id: env.router.alertsShowSettings) { await showSettings(proxy) }
        }
        .task(id: scenePhase) {                                  // also on the way back from the Settings app
            if scenePhase == .active { permission = await AlertsPermission.status() }
        }
        .onChange(of: env.settings.alertRules) { AlertChecker.schedule() }
    }

    /// More > Settings & privacy sets the flag, often before this list has ever been drawn.
    private func showSettings(_ proxy: ScrollViewProxy) async {
        guard env.router.alertsShowSettings else { return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .smooth) { proxy.scrollTo(AlertsSettings.anchor, anchor: .top) }
        env.router.alertsShowSettings = false
    }
}

enum AlertsPermission {
    static func status() async -> UNAuthorizationStatus { await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
    /// iOS shows its question once. Asked after a mountain is added or on Check now, never at launch.
    static func askIfNeeded() async -> UNAuthorizationStatus {
        if await status() == .notDetermined { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) }
        return await status()
    }
}

private struct AlertsPermissionBanner: View {
    @Environment(\.openURL) private var openURL
    var body: some View {
        Section {
            Label {
                Text("Notifications are off for this app. Turn them on in Settings to get powder alerts.")
                    .font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink)
            } icon: { Image(systemName: "bell.slash").foregroundStyle(SnowTheme.C.warn) }
            Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
        }
    }
}

/// Sentence case, where a grouped List would print capitals.
struct AlertsHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).textCase(nil).font(.subheadline.weight(.semibold)).foregroundStyle(SnowTheme.C.ink2) }
}
