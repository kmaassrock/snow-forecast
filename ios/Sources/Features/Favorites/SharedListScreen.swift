import SwiftUI

/// A list from a '#favs=' link (app.js sharedActionsHTML). Nothing is saved until one of its buttons is tapped.
struct SharedListScreen: View {
    let ids: [String]
    @Environment(AppEnvironment.self) private var env
    @State private var elevation = Elevation.mid
    @State private var store = FavoritesForecastStore()
    @State private var confirmsReplace = false

    private struct Load: Hashable { let ids: [String], elevation: Elevation }
    private var resorts: [Resort] { ids.compactMap { env.catalog.byID[$0] } }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: SnowTheme.Space.m) {
                if resorts.isEmpty {
                    ContentUnavailableView("None of the mountains in this link are in this app", systemImage: "mountain.2")
                } else {
                    actions
                    FavoritesElevationPicker(elevation: $elevation)
                    ForEach(FavoritesStorms.find(resorts, env, now: store.now), id: \.self) { storm in StormNotice(storm: storm) { env.router.open(resort: $0) } }
                    ForEach(resorts) { r in
                        FavoritesCardView(resort: r, elevation: elevation, context: store.context(r, elevation), failed: store.hasFailed(r, elevation), now: store.now,
                                          showsStar: env.settings.isFavorite(r.id))
                    }
                    FavoritesLegend()
                }
            }
            .padding(SnowTheme.Space.l)
        }
        .background(SnowTheme.C.canvas)
        .navigationTitle("Shared list").navigationBarTitleDisplayMode(.inline)
        .refreshable {
            async let feed: Void = env.overview.refresh(.force)
            async let forecasts: Void = store.refresh(resorts, elevation, from: env.services.forecasts)
            _ = await (feed, forecasts)
        }
        .task { await env.overview.refresh(.ifStale) }
        .task(id: Load(ids: ids, elevation: elevation)) { await store.keepFresh(resorts, elevation, from: env.services.forecasts) }
    }

    // MARK: Banner

    private var fresh: [String] { resorts.map(\.id).filter { !env.settings.isFavorite($0) } }
    private var banner: String {
        let n = resorts.count, have = env.settings.favorites.count
        let status = have == 0 ? "You don't have any favorites yet."
            : fresh.isEmpty ? "All of these are already in your favorites."
            : "\(fresh.count) of these \(fresh.count == 1 ? "isn't" : "aren't") in your favorites yet."
        return "Someone shared a list of \(mountains(n)) with you. \(status)"
    }
    private func mountains(_ n: Int) -> String { "\(n) mountain\(n == 1 ? "" : "s")" }

    private var actions: some View {
        let have = env.settings.favorites.count
        return Card(title: "") {
            Text(banner).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink).fixedSize(horizontal: false, vertical: true)
            Button { addAll() } label: { Text("Add all to my favorites").frame(maxWidth: .infinity, minHeight: 32) }
                .buttonStyle(.borderedProminent).disabled(fresh.isEmpty)
            Button { if have == 0 { replaceAll() } else { confirmsReplace = true } } label: { Text("Replace my favorites").frame(maxWidth: .infinity, minHeight: 32) }
                .buttonStyle(.bordered).disabled(env.settings.favorites == resorts.map(\.id))
                .confirmationDialog("Replace your \(have) favorite\(have == 1 ? "" : "s") with \(resorts.count == 1 ? "this mountain" : "these \(mountains(resorts.count))")?",
                                    isPresented: $confirmsReplace, titleVisibility: .visible) {
                    Button("Replace my favorites", role: .destructive) { replaceAll() }
                } message: { Text("Your current list will be gone.") }
        }
        .buttonBorderShape(.capsule).font(SnowTheme.F.body.weight(.semibold))
    }

    private func addAll() {
        let new = fresh
        guard !new.isEmpty else { return }
        env.settings.favorites += new
        confirm("Added \(mountains(new.count)) to your favorites.")
    }
    private func replaceAll() {
        env.settings.favorites = resorts.map(\.id)
        confirm("Your favorites are now this list.")
    }
    private func confirm(_ text: String) {
        let router = env.router
        router.showToast(text, actions: [ToastAction(title: "View") { router.paths[.favorites] = []; router.tab = .favorites }])
    }
}
