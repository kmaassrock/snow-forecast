import SwiftUI

/// The only place that connects the router, the stores and the screens (03 §2.4).
struct RootView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.scenePhase) private var scenePhase
    @State private var sheet: AppSheet?
    @State private var cover: AppSheet?
    @State private var showing: AppSheet?                        // still set while a sheet animates away
    @State private var wasInBackground = false

    var body: some View {
        @Bindable var router = env.router
        TabView(selection: $router.tab) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                NavigationStack(path: path(tab)) {
                    root(tab).moreMenu().navigationDestination(for: AppRoute.self, destination: destination)
                }
                .tabItem { Label(tab.title, systemImage: tab.symbol) }
                .tag(tab)
            }
        }
        .snowToast($router.toast, serial: router.toastSerial, actions: router.toastActions, bottomPadding: 60)   // clears the tab bar
        .sheet(item: $sheet, onDismiss: dismissed) { styled(content($0)) }
        .fullScreenCover(item: $cover, onDismiss: dismissed) { styled(content($0)) }
        .tint(SnowTheme.C.accent)
        .preferredColorScheme(env.settings.appearance.colorScheme)
        .onChange(of: router.sheet, initial: true) { _, next in present(next) }
        .onChange(of: sheet) { old, new in swipedAway(old, new) }
        .onChange(of: cover) { old, new in swipedAway(old, new) }
        .onChange(of: router.tab) { _, tab in if tab != .forecast { router.returnTab = nil } }
        .modifier(StoreWiring())
        .onOpenURL { if let link = DeepLink.parse($0, catalog: env.catalog) { router.open(link) } }
        .task { await firstLoad() }
        .task(id: scenePhase) {                                  // the clock: only while the app is in front
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                if !Task.isCancelled { env.mountain.tick() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { wasInBackground = true }
            if phase == .active, wasInBackground { wasInBackground = false; returned() }
        }
    }

    // MARK: Tabs and pushed screens

    private func path(_ tab: AppTab) -> Binding<[AppRoute]> {
        let router = env.router
        return Binding { router.paths[tab] ?? [] } set: { router.paths[tab] = $0 }
    }
    @ViewBuilder private func root(_ tab: AppTab) -> some View {
        switch tab {
        case .forecast: ForecastScreen()
        case .upcoming: UpcomingScreen()
        case .favorites: FavoritesScreen()
        case .nearby: NearbyScreen()
        case .alerts: AlertsScreen()
        }
    }
    @ViewBuilder private func destination(_ route: AppRoute) -> some View {
        switch route {
        case .compare: CompareScreen()
        case .scoreboard(let region): ScoreboardScreen(region: region)
        case .sharedList(let ids): SharedListScreen(ids: ids)
        case .ntfyChannels: RootNtfyChannels()
        }
    }

    // MARK: Sheets

    /// Sheets don't inherit the root's color scheme, so each one gets it again.
    private func styled(_ view: some View) -> some View {
        view.environment(env).tint(SnowTheme.C.accent).preferredColorScheme(env.settings.appearance.colorScheme)
    }
    /// Screens bring their own NavigationStack and Done button; detents are set here.
    @ViewBuilder private func content(_ item: AppSheet) -> some View {
        switch item {
        case .picker: MountainPickerSheet { env.router.open(resort: $0.id) }.presentationDetents([.large])
        case .snowStakes: SnowStakesSheet()
        case .sharePicture: SharePictureSheet()
        case .location: LocationSheet().presentationDetents([.medium, .large])
        case .alertDetail: RootAlertDetail().presentationDetents([.medium, .large])
        case .widgetHelp: WidgetHelpSheet()
        case .dayDetail(let day): DayDetailSheet(day: day).presentationDetents([.medium, .large])
        case .camViewer(let id, let index): CamViewer(resortID: id, index: index)
        case .openSkiMap(let resort): OpenSkiMapWebSheet(resort: resort)
        case .safari(let url): SafariSheet(url: url)
        }
    }

    /// `router.sheet` drives two modifiers. SwiftUI drops a cover asked for while a sheet is still closing,
    /// so a change from one kind to the other closes the first and waits for its onDismiss.
    private func present(_ next: AppSheet?) {
        guard let next else { sheet = nil; cover = nil; return }
        if let showing, showing.isFullScreen != next.isFullScreen { sheet = nil; cover = nil; return }
        showing = next
        if next.isFullScreen { cover = next } else { sheet = next }
    }
    private func dismissed() {
        showing = sheet ?? cover
        if showing == nil, let waiting = env.router.sheet { present(waiting) }
    }
    private func swipedAway(_ old: AppSheet?, _ new: AppSheet?) {
        if new == nil, let old, env.router.sheet == old { env.router.sheet = nil }
    }

    // MARK: Loading

    private func firstLoad() async {
        let m = env.mountain
        env.showRoutedMountain()                                 // an alert tap can change the route before onChange is listening
        m.tick()                                                 // nothing loaded yet, so this starts the forecast
        async let overview: Void = env.overview.refresh(.ifStale)
        async let extras: Void = env.extras.load(m.resort, policy: .ifStale)
        _ = await (overview, extras)
    }
    private func returned() {
        env.mountain.tick()
        Task { await env.overview.refresh(.ifStale) }
        Task { await env.extras.load(env.mountain.resort, policy: .ifStale) }
    }
}

/// Router and settings changes that reach the stores. No feature calls `mountain.show` itself.
private struct StoreWiring: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    func body(content: Content) -> some View {
        content
            .onChange(of: env.router.resortID) {
                env.showRoutedMountain()
                Task { await env.extras.load(env.mountain.resort, policy: .ifStale) }
            }
            .onChange(of: env.router.section) { _, s in env.settings.section = s }
            .onChange(of: env.mountain.elevation) { _, e in env.settings.elevation = e }
            .onChange(of: env.settings.stationPicks) {
                env.overview.reapplyStationPicks()
                Task { await env.extras.reloadStation(env.mountain.resort) }
            }
    }
}

extension AppTab {
    var title: String { switch self { case .forecast: "Forecast"; case .upcoming: "Upcoming"; case .favorites: "Favorites"; case .nearby: "Nearby"; case .alerts: "Alerts" } }
    var symbol: String { switch self { case .forecast: "snowflake"; case .upcoming: "calendar"; case .favorites: "star.fill"; case .nearby: "location.fill"; case .alerts: "bell.fill" } }
}
