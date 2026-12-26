import SwiftUI

struct UpcomingScreen: View {
    @Environment(AppEnvironment.self) private var env
    @State private var sort: UpcomingSort = .next7               // sort and drive limit aren't saved, as on the web
    @State private var maxHours = 0.0
    @State private var planDay: DayKey?
    @State private var planShowsTen = false
    @State private var isChecking = true

    var body: some View {
        VStack(spacing: 0) {
            pinned
            Divider().overlay(SnowTheme.C.hairline)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(SnowTheme.C.canvas)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let page {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: page.webURL(), subject: Text(title), message: Text("\(title): ranked by the snow coming")) { Label("Share this page", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .task { await check(.ifStale) }
        .onChange(of: env.settings.drive == nil) { _, isGone in  // nothing to sort or limit by any more
            if isGone { maxHours = 0; if sort == .drive { sort = .next7 } }
        }
    }

    // MARK: Header

    private var pinned: some View {
        @Bindable var router = env.router
        return VStack(spacing: SnowTheme.Space.xs) {
            Picker("View", selection: $router.upcomingMode) {
                Text("Rankings").tag(UpcomingMode.rankings)
                Text("Plan a Day").tag(UpcomingMode.plan)
                Text("Storms").tag(UpcomingMode.storms)
                Text("Map").tag(UpcomingMode.map)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, SnowTheme.Space.l)
            .sensoryFeedback(.selection, trigger: router.upcomingMode)
            UpcomingFilterRow(maxHours: $maxHours, sort: $sort)
        }
        .padding(.vertical, SnowTheme.Space.xs)
    }
    /// The pass and state on show. Plan a Day ignores the state.
    private var page: DeepLink? {
        let pass = env.router.passFilter, region = env.router.upcomingMode == .plan ? nil : state?.code
        return pass == nil && region == nil ? nil : .rankings(pass: pass, region: region)
    }
    private var state: StateName? { env.catalog.states.first { $0.code == env.router.regionFilter } }
    private var title: String {
        let parts = [env.router.passFilter.map { "\($0.label) Pass" }, env.router.upcomingMode == .plan ? nil : state?.name].compactMap { $0 }
        return parts.isEmpty ? "Upcoming snow" : parts.joined(separator: " · ")
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if let feed = env.overview.upcoming {
            let entries = entries(feed)
            if env.router.upcomingMode == .map {
                VStack(spacing: 0) {
                    if let old = age(feed, over: 3) { staleNote(old).padding(SnowTheme.Space.s) }
                    SnowMapScreen(entries: entries, hasNext24: feed.resorts.values.contains { $0.next24 != nil },
                                  filterKey: "\(env.router.regionFilter ?? "")|\(env.router.passFilter?.rawValue ?? "")|\(maxHours)")
                }
            } else {
                scroll {
                    if let old = age(feed, over: 3) { staleNote(old) }
                    switch env.router.upcomingMode {
                    case .plan: UpcomingPlanView(feed: feed, pickedDay: $planDay, showsTen: $planShowsTen)
                    case .storms: UpcomingStormsView(storms: storms(entries, feed))
                    case .rankings, .map:
                        UpcomingRankingsView(entries: entries, storm: storms(entries, feed).first, sort: sort, missing: missing(feed), updated: age(feed, over: 0), onReset: reset)
                    }
                }
            }
        } else if isChecking {
            scroll { UpcomingPlaceholder() }
        } else {
            scroll {
                ContentUnavailableView {
                    Label("Can't reach the forecast", systemImage: "wifi.slash")
                } description: { Text("Check your connection and try again.") } actions: {
                    Button("Try again") { Task { await check(.force) } }.buttonStyle(.borderedProminent).foregroundStyle(SnowTheme.C.onAccent)
                }
            }
        }
    }
    private func scroll(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            VStack(spacing: SnowTheme.Space.m) { content() }.padding(SnowTheme.Space.l)
        }
        .refreshable { await env.overview.refresh(.force) }
    }
    private func staleNote(_ age: String) -> some View { NoticeRow(symbol: "clock.arrow.circlepath", "Forecast from \(age)") }

    // MARK: Data

    private var filter: UpcomingFilter {
        let region = env.router.regionFilter, isFavorites = region == UpcomingFilterRow.favorites
        return UpcomingFilter(state: isFavorites ? nil : region, favorites: isFavorites ? Set(env.settings.favorites) : nil, pass: env.router.passFilter,
                              maxDriveHours: env.settings.drive == nil || maxHours == 0 ? nil : maxHours)
    }
    private func entries(_ feed: UpcomingFeed) -> [UpcomingListEntry] {
        UpcomingListEntry.ranked(feed, catalog: env.catalog, filter: filter, sort: sort, drive: env.settings.drive, now: .now)
    }
    private func storms(_ entries: [UpcomingListEntry], _ feed: UpcomingFeed) -> [Storm] { ScoringEngine.storms(entries.filter { $0.entry != nil }.map(\.id), in: feed) }
    private func missing(_ feed: UpcomingFeed) -> Int {
        let f = filter, onPass = f.pass.map { Set(env.catalog.passes[$0]?.resorts ?? []) }
        return env.catalog.resorts.filter { r in
            feed.resorts[r.id]?.days == nil && f.state.map { $0 == r.state } ?? true && f.favorites?.contains(r.id) ?? true && onPass?.contains(r.id) ?? true
        }.count
    }
    private func age(_ feed: UpcomingFeed, over hours: Double) -> String? {
        guard let made = UpcomingText.made(feed), Date.now.timeIntervalSince(made) >= hours * 3600 else { return nil }
        return Format.age(made, now: .now)
    }
    private func reset() { env.router.passFilter = nil; env.router.regionFilter = nil; maxHours = 0 }
    private func check(_ policy: RefreshPolicy) async {
        isChecking = true
        await env.overview.refresh(policy)
        isChecking = false
    }
}

/// The list's shape while the first download runs.
private struct UpcomingPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
            Text("Loading every mountain…").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
            VStack(spacing: 0) {
                ForEach(1..<9) { i in
                    if i > 1 { Divider().overlay(SnowTheme.C.hairline) }
                    ResortRow(rank: i, name: "Mountain name", detail: "CO · 11,100′", value: "12\"", second: "4\" last 48h").frame(minHeight: 72)
                }
            }
            .padding(.horizontal, SnowTheme.Space.m).cardSurface()
            .redacted(reason: .placeholder).accessibilityHidden(true)
        }
    }
}
