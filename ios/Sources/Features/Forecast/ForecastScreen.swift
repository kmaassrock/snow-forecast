import Network
import SwiftUI

extension AppEnvironment {
    /// Pull to refresh and Summary's refresh button. In its own task, so a redraw that cancels the caller can't drop the alerts.
    func forecastRefresh() async {
        let resort = mountain.resort, extras = extras
        mountain.refresh(.force)
        await Task { await extras.load(resort, policy: .force) }.value
    }
}

/// The open mountain: hero, alerts, and seven sections under a tab strip that pins (02 §2.4).
struct ForecastScreen: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.colorScheme) private var colorScheme
    @State private var nameHidden = false
    @State private var tabsStuck = false
    private static let tabsAnchor = "forecast-tabs", topAnchor = "forecast-top"

    var body: some View {
        @Bindable var router = env.router
        let m = env.mountain
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForecastHero { nameHidden = $0 }.id(Self.topAnchor)
                    notices
                    Color.clear.frame(height: 0).id(Self.tabsAnchor)
                        .onGeometryChange(for: Bool.self) { $0.frame(in: .named(ForecastHero.space)).minY < -0.5 } action: { tabsStuck = $0 }
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        Section {
                            content.padding(.horizontal, SnowTheme.Space.l).padding(.top, SnowTheme.Space.m).padding(.bottom, SnowTheme.Space.xl)
                        } header: {
                            ForecastSectionTabs(section: $router.section, isStuck: tabsStuck)
                        }
                    }
                }
            }
            .coordinateSpace(.named(ForecastHero.space))
            .onChange(of: router.section) { if tabsStuck { proxy.scrollTo(Self.tabsAnchor, anchor: .top) } }
            .onChange(of: router.resortID) { proxy.scrollTo(Self.topAnchor, anchor: .top) }
        }
        .background(SnowTheme.C.canvas)
        .refreshable { await env.forecastRefresh() }
        .navigationTitle(m.resort.name).navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color(hex: colorScheme == .dark ? 0x050A14 : 0x0B2140), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar { toolbar }
        .task(id: m.isOffline) { await refetchWhenBackOnline() }
    }

    // MARK: Between the hero and the tabs

    @ViewBuilder private var notices: some View {
        let m = env.mountain
        VStack(spacing: SnowTheme.Space.s) {
            ForecastAlertBanner(alerts: env.extras.alerts, resort: m.resort) { env.router.sheet = .alertDetail }
            TimelineView(.everyMinute) { clock in
                if let notice = ForecastStatus.notice(m, now: clock.date) { ForecastNoticeStrip(status: notice, isRefreshing: m.isRefreshing) { m.refresh(.force) } }
            }
        }
        .padding(.horizontal, SnowTheme.Space.l)
    }

    // MARK: Section

    @ViewBuilder private var content: some View {
        let m = env.mountain, section = env.router.section
        VStack(spacing: SnowTheme.Space.m) {
            if case .failed(let error) = m.phase, m.forecast == nil, [.summary, .daily, .hourly, .models].contains(section) {
                ForecastUnavailable(isOffline: error == .offline, isRefreshing: m.isRefreshing) { m.refresh(.force) }
                if section == .summary { SummarySection() }          // the snow report and cams don't need the forecast
            } else {
                switch section {
                case .summary: SummarySection()
                case .daily: DailySection()
                case .hourly: HourlySection()
                case .models: ModelsSection()
                case .history: HistorySection()
                case .mountain: MountainInfoSection()
                case .about: AboutSection()
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Bar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        let router = env.router, r = env.mountain.resort, isFavorite = env.settings.isFavorite(r.id)
        if let back = router.returnTab {
            ToolbarItem(placement: .topBarLeading) {
                Button { router.returnTab = nil; router.tab = back } label: {
                    HStack(spacing: 4) { Image(systemName: "chevron.left").fontWeight(.semibold); Text(backTitle(back)) }
                }
                .tint(.white).accessibilityLabel("Back to \(backTitle(back))")
            }
        }
        ToolbarItem(placement: .principal) {
            ForecastMountainMenu {
                VStack(spacing: 0) {
                    HStack(spacing: 4) { Text(r.name).font(.headline); Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
                    Text("\(env.mountain.elevation.forecastTitle) \(Format.feet(meters: r.elevations[env.mountain.elevation]))").font(.caption).monospacedDigit().opacity(0.86)
                }
                .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7).contentShape(Rectangle())
            }
            .opacity(nameHidden ? 1 : 0).animation(.easeInOut(duration: 0.15), value: nameHidden)
            .allowsHitTesting(nameHidden).accessibilityHidden(!nameHidden)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { env.settings.toggleFavorite(r.id) } label: { Image(systemName: isFavorite ? "star.fill" : "star") }
                .tint(isFavorite ? SnowTheme.C.star : .white)
                .sensoryFeedback(.selection, trigger: isFavorite)
                .accessibilityLabel(isFavorite ? "Remove from favorites" : "Add to favorites")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                ShareLink(item: DeepLink.resort(id: r.id, section: router.section, day: nil).webURL(),
                          message: Text(env.mountain.context().map(ScoringEngine.shareText) ?? "\(r.name) snow forecast")) { Label("Share link", systemImage: "link") }
                Button("Share as picture", systemImage: "photo") { router.sheet = .sharePicture }.disabled(env.mountain.forecast == nil)
            } label: { Image(systemName: "square.and.arrow.up") }
                .tint(.white).accessibilityLabel("Share this forecast")
        }
    }
    /// The screen left behind on that tab, when it isn't the tab's first.
    private func backTitle(_ tab: AppTab) -> String {
        switch env.router.paths[tab]?.last {
        case .compare: "Compare"
        case .scoreboard: "Scoreboard"
        case .sharedList: "Shared list"
        case .ntfyChannels, nil: tab.title
        }
    }

    // MARK: Connection

    /// Waits for the phone to lose and regain its connection. A failure while connected is left to the clock and Try again.
    private func refetchWhenBackOnline() async {
        guard env.mountain.isOffline else { return }
        var wasDown = false
        for await path in NWPathMonitor() {
            if path.status != .satisfied { wasDown = true } else if wasDown { return env.mountain.refresh(.force) }
        }
    }
}

/// No forecast at all: nothing saved and the request failed.
private struct ForecastUnavailable: View {
    let isOffline: Bool, isRefreshing: Bool
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label(isOffline ? "Can't reach the forecast" : "Couldn't load the forecast", systemImage: isOffline ? "wifi.slash" : "cloud.bolt")
        } description: {
            Text(isOffline ? "Check your connection and try again." : "The weather service didn't answer. Try again in a minute.")
        } actions: {
            Button(action: retry) { if isRefreshing { ProgressView() } else { Text("Try again") } }.buttonStyle(.borderedProminent).disabled(isRefreshing)
        }
        .padding(.vertical, SnowTheme.Space.xl)
    }
}
