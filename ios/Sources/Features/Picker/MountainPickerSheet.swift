import SwiftUI

/// Search and browse every mountain (app.js renderPickerList, 02 §4.1). Compare and Alerts reuse it with their own title
/// and the mountains they already have in `exclude`. It closes itself, then calls `onPick`.
struct MountainPickerSheet: View {
    var title = "Mountains"
    var exclude: Set<String> = []
    let onPick: (Resort) -> Void

    private struct Group: Identifiable { let id: String, title: String, resorts: [Resort] }

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var region = PickerRegion.all
    @State private var pass: PassID?
    @State private var chosenSort = PickerSort.name

    /// Opening a mountain, not choosing one for Compare or an alert: only then do stars, the checkmark and the Rankings link make sense.
    /// An alert list that is still empty excludes nothing, so its title has to tell it apart.
    private var isBrowsing: Bool { exclude.isEmpty && title == "Mountains" }
    private var words: [String] { ResortSearch.normalize(query).split(separator: " ").map(String.init) }
    private var sorts: [PickerSort] {
        PickerSort.allCases.filter { $0 == .name || ($0 == .snow && env.overview.upcoming != nil) || ($0 == .drive && env.settings.drive != nil) }
    }
    private var sort: PickerSort { sorts.contains(chosenSort) ? chosenSort : .name }

    var body: some View {
        let pool = env.catalog.resorts.filter { !exclude.contains($0.id) }, words = words
        let snow = NearbySnow(env.overview.upcoming, env.catalog), groups = groups(pool, words, snow)
        NavigationStack {
            VStack(spacing: 0) {
                PickerFilterBar(region: $region, pass: $pass, sort: Binding { sort } set: { chosenSort = $0 },
                                states: env.catalog.states.compactMap { s in
                                    let count = pool.filter { $0.state == s.code }.count
                                    return count > 0 ? (s, count) : nil
                                }, total: pool.count, sorts: sorts)
                if groups.isEmpty { empty } else { list(groups, words, snow) }
            }
            .background(SnowTheme.C.canvas)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search \(env.catalog.resorts.count) mountains, towns, states")
            .autocorrectionDisabled()
            .onSubmit(of: .search) { if !words.isEmpty, let top = groups.first?.resorts.first { pick(top) } }
        }
        .task { if env.overview.upcoming == nil { await env.overview.refresh(.ifStale) } }
    }

    private func pick(_ r: Resort) { dismiss(); onPick(r) }

    // MARK: List

    private func list(_ groups: [Group], _ words: [String], _ snow: NearbySnow) -> some View {
        List {
            if isBrowsing, words.isEmpty, let page = pageTitle {
                Button {
                    dismiss()
                    env.router.paths[.upcoming] = []             // Rankings is the root of Upcoming
                    env.router.open(.rankings(pass: pass, region: stateCode))
                } label: {
                    HStack(spacing: SnowTheme.Space.s) {
                        Text("\(page), ranked by the snow coming").multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                    }
                    .font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.accent)
                    .frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
                }
                .buttonStyle(.plain).listRowBackground(SnowTheme.C.surface)
            }
            ForEach(groups) { g in
                Section {
                    ForEach(g.resorts) { r in
                        PickerRow(resort: r, next7: snow.next7(r.id), showsStar: isBrowsing, isCurrent: isBrowsing && r.id == env.router.resortID) { pick(r) }
                            .listRowInsets(EdgeInsets(top: 0, leading: SnowTheme.Space.l, bottom: 0, trailing: isBrowsing ? SnowTheme.Space.xs : SnowTheme.Space.l))
                            .listRowBackground(SnowTheme.C.surface)
                    }
                } header: { Text(g.title).font(SnowTheme.F.label.weight(.semibold)).foregroundStyle(SnowTheme.C.ink2) }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .id(Scroll(region: region, pass: pass, sort: sort, isSearching: !words.isEmpty))     // a new filter starts at the top
    }
    private struct Scroll: Hashable { let region: PickerRegion, pass: PassID?, sort: PickerSort, isSearching: Bool }

    private var stateCode: String? { if case .state(let code) = region { code } else { nil } }
    /// "Ikon Pass · Colorado"
    private var pageTitle: String? {
        let parts = [pass.map { "\($0.label) Pass" }, stateCode.map { code in env.catalog.states.first { $0.code == code }?.name ?? code }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func groups(_ pool: [Resort], _ words: [String], _ snow: NearbySnow) -> [Group] {
        let onPass = pass.map { Set(env.catalog.passes[$0]?.resorts ?? []) }, favorites = env.settings.favorites
        let shown = pool.filter { r in
            if let onPass, !onPass.contains(r.id) { return false }
            return switch region { case .all: true; case .favorites: favorites.contains(r.id); case .state(let code): r.state == code }
        }
        let times = env.settings.drive?.times ?? [:]
        func before(_ a: Resort, _ b: Resort) -> Bool {
            switch sort {
            case .name: break
            case .snow: let x = snow.next7(a.id) ?? -1, y = snow.next7(b.id) ?? -1; if x != y { return x > y }
            case .drive: let x = times[a.id] ?? .infinity, y = times[b.id] ?? .infinity; if x != y { return x < y }
            }
            return ResortSearch.byName(a.name, b.name)
        }
        func one(_ title: String, _ resorts: [Resort]) -> [Group] { resorts.isEmpty ? [] : [Group(id: "flat", title: title, resorts: resorts)] }

        if !words.isEmpty {
            let hits = shown.map { ($0, ResortSearch.score($0, words: words, catalog: env.catalog)) }.filter { $0.1 > 0 }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : before($0.0, $1.0) }.map(\.0)
            return one("\(hits.count) match\(hits.count == 1 ? "" : "es")", hits)
        }
        if region == .favorites { return one("Favorites", shown.sorted(by: before)) }
        if sort != .name { return one(sort == .snow ? "Most snow, next 7 days" : "Closest drive", shown.sorted(by: before)) }
        var out: [Group] = []
        if region == .all, pass == nil {
            let byID = Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0) })
            out.append(Group(id: "favorites", title: "Favorites", resorts: favorites.compactMap { byID[$0] }))
            out.append(Group(id: "recent", title: "Recently viewed", resorts: Array(env.settings.recents.filter { !favorites.contains($0) }.compactMap { byID[$0] }.prefix(3))))
        }
        out += env.catalog.states.map { s in Group(id: s.code, title: s.name, resorts: shown.filter { $0.state == s.code }.sorted { ResortSearch.byName($0.name, $1.name) }) }
        return out.filter { !$0.resorts.isEmpty }
    }

    // MARK: Nothing to show

    @ViewBuilder private var empty: some View {
        let isFiltered = region != .all || pass != nil, noFavorites = words.isEmpty && region == .favorites && pass == nil
        ContentUnavailableView {
            Label(words.isEmpty ? noFavorites ? "No favorites yet" : "No mountains match these filters" : "No mountain matches “\(query.trimmingCharacters(in: .whitespaces))”",
                  systemImage: noFavorites ? "star" : "magnifyingglass")
        } description: {
            if noFavorites, isBrowsing { Text("Tap the star next to a mountain to add it.") }
        } actions: {
            if isFiltered { Button(noFavorites ? "Show all mountains" : "Search everywhere") { region = .all; pass = nil }.buttonStyle(.borderedProminent) }
        }
        .frame(maxHeight: .infinity)
    }
}

/// Name, passes and checkmark; town, summit and drive; next 7 days; and a star of its own.
private struct PickerRow: View {
    let resort: Resort, next7: Double?, showsStar: Bool, isCurrent: Bool, action: () -> Void
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let passes = env.catalog.passes(for: resort.id), isBig = typeSize.isAccessibilitySize
        HStack(spacing: 0) {
            Button(action: action) {
                let layout = isBig ? AnyLayout(VStackLayout(alignment: .leading, spacing: SnowTheme.Space.xs)) : AnyLayout(HStackLayout(spacing: SnowTheme.Space.s))
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        FlowLayout(spacing: 5) {
                            Text(resort.name).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
                            ForEach(passes, id: \.self) { PassBadge(pass: $0) }
                            if isCurrent { Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(SnowTheme.C.accent) }
                        }
                        Text(detail).font(SnowTheme.F.caption).monospacedDigit().foregroundStyle(SnowTheme.C.ink3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let next7 {
                        VStack(alignment: isBig ? .leading : .trailing, spacing: 0) {
                            Text(Format.inches(next7)).font(SnowTheme.F.rowNumber).monospacedDigit().foregroundStyle(SnowTheme.C.amountText(next7))
                            Text("next 7 days").font(.caption2).foregroundStyle(SnowTheme.C.ink3)
                        }
                        .fixedSize()
                    }
                }
                .padding(.vertical, SnowTheme.Space.s).frame(minHeight: 60).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(([resort.name] + passes.map { "\($0.label) Pass" } + [detail.spoken] + (next7.map { ["\(Format.spokenInches($0)) in the next 7 days"] } ?? [])).joined(separator: ". "))
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
            if showsStar { star }
        }
    }
    private var star: some View {
        let isFavorite = env.settings.isFavorite(resort.id)
        return Button { env.settings.toggleFavorite(resort.id) } label: {
            Image(systemName: isFavorite ? "star.fill" : "star").foregroundStyle(isFavorite ? SnowTheme.C.star : SnowTheme.C.ink3)
                .frame(width: SnowTheme.minTarget).frame(minHeight: SnowTheme.minTarget, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isFavorite)
        .accessibilityLabel("\(isFavorite ? "Remove" : "Add") \(resort.name) \(isFavorite ? "from" : "to") favorites")
    }
    /// "Pagosa Springs, CO · 11,900′ summit · 1h 42m drive". "Alberta, AB" is only a state, so it reads "Alberta".
    private var detail: String {
        let state = env.catalog.states.first { $0.code == resort.state }?.name, place = resort.region.replacing(/, [A-Z]{2}$/) { _ in "" }
        return [place == state ? place : resort.region, "\(Format.feet(meters: resort.elevations.summit)) summit", env.settings.drive?.times[resort.id].map { "\(Format.drive($0)) drive" }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
