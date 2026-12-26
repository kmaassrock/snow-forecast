import SwiftUI
import UIKit

struct FavoritesScreen: View {
    private enum Mode: String, CaseIterable { case mountains = "Mountains", skiDays = "My ski days" }
    private enum Sheet: Identifiable, Hashable {
        case add, paste, share, compare(Resort)
        var id: Self { self }
    }

    @Environment(AppEnvironment.self) private var env
    @State private var mode = Mode.mountains
    @State private var cardElevation = Elevation.mid
    @State private var store = FavoritesForecastStore()
    @State private var sheet: Sheet?
    @State private var afterSheet: (() -> Void)?                 // navigation waits until the sheet is gone

    private var resorts: [Resort] { env.settings.favorites.compactMap { env.catalog.byID[$0] } }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
                .sensoryFeedback(.selection, trigger: mode)
                .padding(.horizontal, SnowTheme.Space.l).padding(.vertical, SnowTheme.Space.s)
            switch mode {
            case .mountains: if resorts.isEmpty { empty } else { cards }
            case .skiDays: SkiLogView()
            }
        }
        .background(SnowTheme.C.canvas)
        .navigationTitle("Favorites").navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(item: $sheet, onDismiss: { let next = afterSheet; afterSheet = nil; next?() }) { item in
            content(item).tint(SnowTheme.C.accent).preferredColorScheme(env.settings.appearance.colorScheme)
        }
        .onChange(of: env.router.favoritesShowSkiLog, initial: true) { _, show in
            guard show else { return }
            mode = .skiDays
            env.router.favoritesShowSkiLog = false
        }
    }

    // MARK: Mountains

    private var empty: some View {
        ContentUnavailableView {
            Label("No favorites yet", systemImage: "star")
        } description: {
            Text("No favorites yet. Open a mountain and tap the star next to its name.")
        } actions: {
            Button("Browse mountains") { env.router.sheet = .picker }.buttonStyle(.borderedProminent)
        }
        .frame(maxHeight: .infinity)
    }

    private struct Load: Hashable { let resorts: [Resort], elevation: Elevation }

    private var cards: some View {
        List {
            Group {
                FavoritesElevationPicker(elevation: $cardElevation)
                ForEach(FavoritesStorms.find(resorts, env, now: store.now), id: \.self) { storm in
                    StormNotice(storm: storm) { env.router.open(resort: $0) }.buttonStyle(.borderless)      // one tap target per button, not the whole row
                }
                ForEach(resorts) { card($0) }
                FavoritesLegend()
            }
            .listRowInsets(EdgeInsets(top: 6, leading: SnowTheme.Space.l, bottom: 6, trailing: SnowTheme.Space.l))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable {
            async let feed: Void = env.overview.refresh(.force)
            async let forecasts: Void = store.refresh(resorts, cardElevation, from: env.services.forecasts)
            _ = await (feed, forecasts)
        }
        .task { await env.overview.refresh(.ifStale) }
        .task(id: Load(resorts: resorts, elevation: cardElevation)) { await store.keepFresh(resorts, cardElevation, from: env.services.forecasts) }
    }

    private func card(_ r: Resort) -> some View {
        let context = store.context(r, cardElevation)
        return FavoritesCardView(resort: r, elevation: cardElevation, context: context, failed: store.hasFailed(r, cardElevation), now: store.now)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Remove", systemImage: "star.slash", role: .destructive) { remove(r) }
            }
            .contextMenu {
                Button("Open", systemImage: "arrow.up.forward.app") { env.router.open(resort: r.id) }
                ShareLink(item: DeepLink.resort(id: r.id, section: nil, day: nil).webURL(), subject: Text("\(r.name) Snow Forecast"),
                          message: Text(context.map(ScoringEngine.shareText) ?? "\(r.name) snow forecast"))
                Button("Compare with…", systemImage: "rectangle.split.3x1") { sheet = .compare(r) }
                Button("Remove", systemImage: "star.slash", role: .destructive) { remove(r) }
            }
            .accessibilityAction(named: "Compare with another mountain") { sheet = .compare(r) }
    }

    /// Same as tapping the star again, with a way back in case the swipe was a slip.
    private func remove(_ r: Resort) {
        guard let place = env.settings.favorites.firstIndex(of: r.id) else { return }
        let settings = env.settings
        withAnimation { settings.toggleFavorite(r.id) }
        env.router.showToast("Removed \(r.name) from your favorites.", actions: [ToastAction(title: "Undo") {
            guard !settings.isFavorite(r.id) else { return }
            withAnimation { settings.favorites.insert(r.id, at: min(place, settings.favorites.count)) }
        }])
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { Button("Compare") { env.router.push(.compare) } }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if mode == .mountains, !resorts.isEmpty { shareButton }
            Menu {
                Button("Add a mountain", systemImage: "plus") { sheet = .add }
                Button("Paste a shared link", systemImage: "doc.on.clipboard") { sheet = .paste }
            } label: { Label("Add", systemImage: "plus") }
        }
    }

    @ViewBuilder private var shareButton: some View {
        let list = FavoritesShareList(resorts)
        if resorts.count > DeepLink.maxShared {
            Button("Share list", systemImage: "square.and.arrow.up") {
                env.router.toast = "Sharing the first \(DeepLink.maxShared) mountains."
                Task { try? await Task.sleep(for: .seconds(1)); if sheet == nil { sheet = .share } }      // the share sheet covers the toast
            }
        } else {
            ShareLink(item: list.url, subject: Text(list.title), message: Text(list.text)) { Label("Share list", systemImage: "square.and.arrow.up") }
        }
    }

    // MARK: Sheets

    @ViewBuilder private func content(_ item: Sheet) -> some View {
        switch item {
        case .add:
            MountainPickerSheet(title: "Add favorite", exclude: Set(env.settings.favorites)) { r in
                if !env.settings.isFavorite(r.id) { env.settings.toggleFavorite(r.id) }
                mode = .mountains; sheet = nil
            }
        case .compare(let r):
            MountainPickerSheet(title: "Compare with", exclude: [r.id]) { other in
                env.settings.compare = [r.id, other.id]
                afterSheet = { env.router.push(.compare) }; sheet = nil
            }
        case .paste: FavoritesPasteSheet { text in afterSheet = { open(pasted: text) }; sheet = nil }.presentationDetents([.medium])
        case .share: FavoritesActivitySheet(list: FavoritesShareList(resorts)).presentationDetents([.medium, .large]).ignoresSafeArea()
        }
    }
    private func open(pasted text: String) {
        if let link = FavoritesPastedLink.link(in: text, catalog: env.catalog) { env.router.open(link) } else { env.router.toast = "That link doesn't match any mountains here." }
    }
}

enum FavoritesStorms {
    /// Storms among these mountains, leaving out any whose numbers in the feed are too old to include today.
    @MainActor static func find(_ resorts: [Resort], _ env: AppEnvironment, now: Date) -> [Storm] {
        guard let feed = env.overview.upcoming else { return [] }
        return ScoringEngine.storms(resorts.filter { r in feed.resorts[r.id].map { UpcomingAnalyzer.isCurrent($0, r, now: now) } ?? false }.map(\.id), in: feed)
    }
}

/// app.js listShareData: the '#favs=' link and up to five names.
struct FavoritesShareList {
    let title = "Ski mountains · Snow Forecast", text: String, url: URL
    init(_ resorts: [Resort]) {
        let shared = resorts.prefix(DeepLink.maxShared), n = shared.count
        text = "\(n) mountain\(n == 1 ? "" : "s"): " + shared.prefix(5).map(\.name).joined(separator: ", ") + (n > 5 ? " and \(n - 5) more" : "")
        url = DeepLink.route(.sharedList(shared.map(\.id))).webURL()
    }
}

/// ShareLink can't say when it opens, and a list over 20 needs its notice first.
private struct FavoritesActivitySheet: UIViewControllerRepresentable {
    let list: FavoritesShareList
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [list.text, list.url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// A copied link, whether the clipboard holds it as a URL or as text.
struct FavoritesPastedLink: Transferable {
    let text: String
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (url: URL) in FavoritesPastedLink(text: url.absoluteString) })
        ProxyRepresentation(importing: { (text: String) in FavoritesPastedLink(text: text) })
    }

    /// The first link in the text that leads somewhere here: a web address, snowforecast://, or a bare "#favs=…".
    static func link(in text: String, catalog: Catalog) -> DeepLink? {
        let trim = CharacterSet(charactersIn: "<>()[]\"'“”.,;")
        for piece in text.components(separatedBy: .whitespacesAndNewlines).map({ $0.trimmingCharacters(in: trim) }) where !piece.isEmpty {
            if piece.hasPrefix("#") {
                if let link = DeepLink.parse(hash: piece, catalog: catalog) { return link }
            } else if let url = URL(string: piece.contains("://") ? piece : "https://" + piece), let link = DeepLink.parse(url, catalog: catalog) { return link }
        }
        return nil
    }
}

/// The system paste button can't sit inside a menu, so the menu opens this.
private struct FavoritesPasteSheet: View {
    let onPaste: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack(spacing: SnowTheme.Space.xl) {
                Text("Copy a mountain or list link someone shared from Snow Forecast, then tap Paste.")
                    .font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2).multilineTextAlignment(.center)
                PasteButton(payloadType: FavoritesPastedLink.self) { items in
                    let text = items.map(\.text).joined(separator: "\n")
                    Task { @MainActor in onPaste(text) }
                }
                .buttonBorderShape(.capsule).controlSize(.large)
            }
            .padding(SnowTheme.Space.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SnowTheme.C.canvas)
            .navigationTitle("Paste a shared link").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
