import SwiftUI

/// Every mountain that passes the filters, most snow first.
struct UpcomingRankingsView: View {
    let entries: [UpcomingListEntry], storm: Storm?, sort: UpcomingSort
    let missing: Int                                             // pass every other filter but have no forecast in the feed
    let updated: String?
    let onReset: () -> Void
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let bars = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, ($0.entry?.days ?? []).map(StakeBars.Bar.upcoming)) })
        let most = bars.values.joined().map(\.inches).max() ?? 0
        VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
            if let storm { StormBanner(storm: storm) { env.router.upcomingMode = .storms }.accessibilityHint("Shows the storm tracker") }
            if entries.isEmpty { UpcomingNoMatch(onReset: onReset) } else {
                header
                LazyVStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                        if i > 0 { Divider().overlay(SnowTheme.C.hairline) }
                        row(i + 1, e, bars[e.id] ?? [], most)
                    }
                }
                .padding(.horizontal, SnowTheme.Space.m)
                .cardSurface()
            }
            NoticeRow(symbol: "rectangle.split.3x1", "Compare mountains") { env.router.push(.compare) }
            SourceNote(text: note, explainsEstimates: true)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(entries.count == 1 ? "1 mountain" : "\(entries.count) mountains").fontWeight(.semibold).foregroundStyle(SnowTheme.C.ink)
            Spacer()
            Text("Next 7 days")
        }
        .font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
        .padding(.horizontal, SnowTheme.Space.m)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private func row(_ rank: Int, _ e: UpcomingListEntry, _ bars: [StakeBars.Bar], _ most: Double) -> some View {
        let r = e.resort, today = String(WebMath.nowLocalHour(r.tz, now: .now).prefix(10)), next7 = e.entry?.next7
        let detail = [r.state, Format.feet(meters: r.elevations.mid), e.driveSeconds.map(Format.drive)].compactMap { $0 }.joined(separator: " · ")
        let season = ScoringEngine.season(r.id, today: today, env.overview.seasons)?.short, second = UpcomingText.second(e, sort)
        let passes = env.catalog.passes(for: r.id), isFavorite = env.settings.isFavorite(r.id)
        let spoken: [String?] = [
            "\(rank). \(r.name)", isFavorite ? "Favorite" : nil,
            next7.map { Format.spokenInches($0) + " in the next 7 days" } ?? "No current forecast",
            second.hasPrefix("–") ? nil : second.replacingOccurrences(of: "\n", with: ", ").spoken, detail.spoken,
            season.flatMap { $0.isEmpty ? nil : $0.spoken }, passes.isEmpty ? nil : passes.map { "\($0.label) Pass" }.joined(separator: ", ")]
        return Button { env.router.open(resort: r.id) } label: {
            ResortRow(rank: rank, name: r.name, detail: detail, value: Format.inches(next7), second: second, valueColor: SnowTheme.C.amountText(next7 ?? 0),
                      isFavorite: isFavorite, passes: passes, note: season.flatMap { $0.isEmpty ? nil : $0 },
                      bars: bars.isEmpty ? nil : StakeBars(bars: bars, today: today, height: 32, showLabels: false, compact: true, maxOverride: most))
                .frame(minHeight: 72)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken.compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint("Opens the forecast").accessibilityAddTraits(.isButton)
        .accessibilityAction { env.router.open(resort: r.id) }
    }

    private var note: String {
        var parts: [String] = []
        if missing > 0 { parts.append("\(missing) more \(missing == 1 ? "mountain has" : "mountains have") no forecast in this update.") }
        parts.append("Forecasts are the model blend at each resort's mid-mountain\(updated.map { ", updated \($0)" } ?? "").")
        parts.append("Snow that already fell is measured: the resort's own report where available, otherwise the nearest snow station (station season totals count early snow that has since melted).")
        parts.append("Passes are 2025–26 lineups; check the pass site before you go. Drive times are estimates that ignore winter road closures.")
        return parts.joined(separator: " ")
    }
}

/// Nothing passes the filters: says so and offers the way out.
struct UpcomingNoMatch: View {
    let onReset: () -> Void
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        let noStars = env.router.regionFilter == UpcomingFilterRow.favorites && env.settings.favorites.isEmpty
        ContentUnavailableView {
            Label(noStars ? "No favorites yet" : "No mountains match", systemImage: noStars ? "star" : "line.3.horizontal.decrease.circle")
        } description: {
            Text(noStars ? "Tap the star on a mountain to save it." : "Try another region, pass or drive time.")
        } actions: { Button("Reset filters", action: onReset).buttonStyle(.bordered) }
    }
}
