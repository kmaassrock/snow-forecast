import SwiftUI

/// The dark glacial header: mountain, place, season and elevation over the ridge (02 §2.4).
/// The bar above it is `heroTop` too, so the two read as one surface under the status bar.
struct ForecastHero: View {
    /// Where the name's bottom edge is in this space tells the screen when to show it in the bar.
    static let space = "forecast"
    let onNameHidden: (Bool) -> Void
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let m = env.mountain, r = m.resort
        VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                ForecastMountainMenu {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(r.name).font(SnowTheme.F.resortName).lineLimit(2).minimumScaleFactor(0.75).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.down").font(.headline).foregroundStyle(SnowTheme.C.heroInk2)
                    }
                    .foregroundStyle(SnowTheme.C.heroInk)
                    .frame(maxWidth: .infinity, minHeight: SnowTheme.minTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .onGeometryChange(for: Bool.self) { $0.frame(in: .named(Self.space)).maxY < 8 } action: { onNameHidden($0) }

                Text(place(r)).font(.subheadline).foregroundStyle(SnowTheme.C.heroInk2)
                    .accessibilityLabel(place(r).spoken)
                if let season = ScoringEngine.season(r.id, today: String(WebMath.nowLocalHour(r.tz, now: .now).prefix(10)), env.overview.seasons), !season.long.isEmpty {
                    Label(season.long, systemImage: "calendar").labelStyle(ForecastTightLabel())
                        .font(.footnote.weight(.medium)).foregroundStyle(SnowTheme.C.heroInk2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            ForecastElevationControl(elevations: r.elevations, selected: m.elevation) { m.select($0) }
        }
        .padding(.horizontal, SnowTheme.Space.l)
        .padding(.bottom, 60)                                    // keeps the marker on the mid ridge clear of the control
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { MountainHeroBackground(elevation: m.elevation) }
        .background(alignment: .top) { SnowTheme.C.heroTop.frame(height: 900).offset(y: -899).accessibilityHidden(true) }   // under the bar and when pulled down
    }

    private func place(_ r: Resort) -> String {
        [r.region, env.settings.drive?.times[r.id].map { "\(Format.drive($0)) drive" }].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct ForecastTightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) { configuration.icon.imageScale(.small).accessibilityHidden(true); configuration.title }
    }
}

/// Tap for the picker; touch and hold for favorites and recent mountains. The hero's name and the bar's title both use it.
struct ForecastMountainMenu<Label: View>: View {
    @ViewBuilder let label: () -> Label
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let here = env.mountain.resort.id, favorites = env.settings.favorites.filter { $0 != here }
        let recents = env.settings.recents.filter { $0 != here && !favorites.contains($0) }.prefix(3)
        Menu {
            if !favorites.isEmpty { Section("Favorites") { ForEach(favorites, id: \.self) { row($0, "star.fill") } } }
            if !recents.isEmpty { Section("Recently viewed") { ForEach(Array(recents), id: \.self) { row($0, "clock") } } }
            Button("All mountains", systemImage: "list.bullet") { env.router.sheet = .picker }
        } label: { label() } primaryAction: { env.router.sheet = .picker }
            .buttonStyle(.plain)
            .accessibilityLabel(env.mountain.resort.name)
            .accessibilityHint("Chooses another mountain. Touch and hold for favorites.")
    }
    @ViewBuilder private func row(_ id: String, _ symbol: String) -> some View {
        if let r = env.catalog.byID[id] { Button(r.name, systemImage: symbol) { env.router.open(resort: id) } }
    }
}
