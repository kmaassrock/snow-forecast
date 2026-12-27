import SwiftUI

extension View {
    /// The trailing ellipsis menu on every tab root (02 §2.2). RootView applies it; screens don't.
    func moreMenu() -> some View { modifier(MoreMenu()) }
}

private struct MoreMenu: ViewModifier {
    @Environment(AppEnvironment.self) private var env

    func body(content: Content) -> some View {
        @Bindable var settings = env.settings
        let router = env.router
        content.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Compare mountains", systemImage: "rectangle.split.3x1") { router.push(.compare) }
                    Button("Forecast scoreboard", systemImage: "target") { router.push(.scoreboard(region: nil)) }
                    Button("All snow stakes", systemImage: "ruler") { router.sheet = .snowStakes }
                    Picker("Appearance", selection: $settings.appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.label).tag($0) } }
                        .pickerStyle(.inline)
                    Button("Settings & privacy", systemImage: "gearshape") {
                        router.paths[.alerts] = []; router.alertsShowSettings = true; router.tab = .alerts
                    }
                } label: { Label("More", systemImage: "ellipsis.circle") }
            }
        }
    }
}

extension Appearance {
    var label: String { switch self { case .system: "Match device"; case .light: "Light"; case .dark: "Dark" } }
}
