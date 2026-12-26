import SwiftUI

/// Region, pass, drive and sort. Region and pass live in the router, where links also set them.
struct UpcomingFilterRow: View {
    static let favorites = "fav"                                 // the web's upFilter value; any other region is a state code
    static let driveLimits: [Double] = [1, 2, 3, 5, 8]
    @Binding var maxHours: Double                                // 0 is any distance
    @Binding var sort: UpcomingSort
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let mode = env.router.upcomingMode
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SnowTheme.Space.s) {
                if canReset(mode) { FilterChip(title: "Reset", symbol: "xmark") { reset() }.accessibilityLabel("Reset filters") }
                if mode != .plan { region }                      // Plan a day scores the drive itself and looks at every state
                pass
                if mode != .plan { drive }
                if mode == .rankings { order }
            }
            .padding(.horizontal, SnowTheme.Space.l)
        }
    }

    private func canReset(_ mode: UpcomingMode) -> Bool {
        env.router.passFilter != nil || (mode != .plan && (env.router.regionFilter != nil || (maxHours > 0 && env.settings.drive != nil)))
    }
    private func reset() {
        env.router.passFilter = nil
        if env.router.upcomingMode != .plan { env.router.regionFilter = nil; maxHours = 0 }
    }

    // MARK: Chips

    private var region: some View {
        let router = env.router, catalog = env.catalog, picked = router.regionFilter
        let onPass = router.passFilter.map { Set(catalog.passes[$0]?.resorts ?? []) }
        let shown = catalog.resorts.filter { onPass?.contains($0.id) ?? true }, counts = Dictionary(grouping: shown, by: \.state).mapValues(\.count)
        let saved = shown.filter { env.settings.isFavorite($0.id) }.count
        let title = picked == Self.favorites ? "Favorites" : catalog.states.first { $0.code == picked }?.name ?? "All regions"
        return FilterMenu(title: title, isOn: picked != nil) {
            choice("All (\(shown.count))", picked == nil) { router.regionFilter = nil }
            choice("★ Favorites (\(saved))", picked == Self.favorites) { router.regionFilter = Self.favorites }
            Section {
                ForEach(catalog.states.filter { counts[$0.code] != nil || $0.code == picked }) { s in
                    choice("\(s.name) (\(counts[s.code] ?? 0))", picked == s.code) { router.regionFilter = s.code }
                }
            }
        }
        .accessibilityLabel("Region: \(title)")
    }
    private var pass: some View {
        let router = env.router, picked = router.passFilter, title = picked.map { "\($0.label) Pass" } ?? "Any pass"
        return FilterMenu(title: title, isOn: picked != nil) {
            choice("Any pass", picked == nil) { router.passFilter = nil }
            ForEach(PassID.allCases, id: \.self) { p in choice("\(p.label) Pass", picked == p) { router.passFilter = p } }
        }
        .accessibilityLabel("Pass: \(title)")
    }
    @ViewBuilder private var drive: some View {
        if let from = env.settings.drive {
            let title = maxHours > 0 ? "Within \(hours(maxHours))" : "Any drive time"
            FilterMenu(title: title, symbol: "car.fill", isOn: maxHours > 0) {
                choice("Any time", maxHours == 0) { maxHours = 0 }
                ForEach(Self.driveLimits, id: \.self) { h in choice("Within \(hours(h))", maxHours == h) { maxHours = h } }
                Section { Button("From \(from.label ?? "your location") · Change", systemImage: "location") { env.router.sheet = .location } }
            }
            .accessibilityLabel("Drive: \(title)")
        } else {
            FilterChip(title: "Use my location", symbol: "location.fill") { env.router.sheet = .location }
                .accessibilityHint("Adds drive times")
        }
    }
    private var order: some View {
        FilterMenu(title: UpcomingText.title(sort), isOn: sort != .next7, trailing: "arrow.up.arrow.down") {
            ForEach(UpcomingText.sortGroups, id: \.title) { group in
                let sorts = group.sorts.filter { $0 != .drive || env.settings.drive != nil }
                if !sorts.isEmpty { Section(group.title) { ForEach(sorts, id: \.self) { s in choice(UpcomingText.title(s), sort == s) { sort = s } } } }
            }
        }
        .accessibilityLabel("Sorted by \(UpcomingText.title(sort))")
    }

    private func hours(_ h: Double) -> String { h == 1 ? "1 hour" : "\(Int(h)) hours" }
    /// A menu row with a check mark.
    private func choice(_ title: String, _ isOn: Bool, _ pick: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding { isOn } set: { _ in pick() })
    }
}
