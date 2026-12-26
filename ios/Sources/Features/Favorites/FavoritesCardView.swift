import SwiftUI

/// One saved mountain (app.js favCard): three small tiles, badges, and 15 days of bars. The whole card opens the mountain.
struct FavoritesCardView: View {
    let resort: Resort
    let elevation: Elevation
    let context: MountainContext?
    let failed: Bool
    let now: Date
    var showsStar = false                                        // shared lists mark mountains already in favorites
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let numbers = context.map { FavoritesNumbers($0, entry: entry) }
        Button { env.router.open(resort: resort.id) } label: {
            VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
                header
                if numbers == nil, failed {
                    badges
                    Text("Couldn't load this forecast. Pull down to try again.").font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
                } else {
                    tiles(numbers)
                    badges
                    bars(numbers)
                }
            }
            .padding(SnowTheme.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            .contentShape(RoundedRectangle(cornerRadius: SnowTheme.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: SnowTheme.Radius.card, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(numbers))
        .accessibilityHint("Opens the forecast")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { env.router.open(resort: resort.id) }
    }

    // MARK: Pieces

    private var entry: ResortUpcoming? { env.overview.entry(resort.id).flatMap { UpcomingAnalyzer.isCurrent($0, resort, now: now) ? $0 : nil } }
    private var place: String { "\(Format.feet(meters: resort.elevations[elevation])) · \(resort.state)" }
    private var age: String {
        guard let context else { return failed ? "" : "Loading…" }
        return Format.age(context.forecast.fetchedAt, now: now) + (failed ? "\ncouldn't refresh" : "")
    }
    private var recent: String? {
        entry?.recent48.flatMap { r in r.inches.map { (r.est == true ? "~" : "") + Format.inches($0) + " last 48 hrs" } }
    }

    private var header: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: SnowTheme.Space.s))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if showsStar { Image(systemName: "star.fill").font(.caption).foregroundStyle(SnowTheme.C.star) }
                    Text(resort.name).font(SnowTheme.F.cardTitle).foregroundStyle(SnowTheme.C.ink).multilineTextAlignment(.leading)
                }
                Text(place).font(SnowTheme.F.label).monospacedDigit().foregroundStyle(SnowTheme.C.ink2)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Text(age).font(SnowTheme.F.caption).multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing).foregroundStyle(failed && context != nil ? SnowTheme.C.danger : SnowTheme.C.ink3)
        }
    }

    private func tiles(_ n: FavoritesNumbers?) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: SnowTheme.Space.s)) : AnyLayout(HStackLayout(spacing: SnowTheme.Space.s))
        return layout {
            tile("Next 5 days", n?.nextFive ?? "0\"", n?.isPowderAhead == true ? SnowTheme.C.powder : SnowTheme.C.ink)
            if n == nil || n?.night != nil { tile(n?.night?.label ?? "Overnight", n?.night?.shown ?? "0\"", n?.night?.isPowder == true ? SnowTheme.C.powder : SnowTheme.C.ink) }
            if n == nil || n?.bestDay != nil { tile("Best day", n?.bestDay ?? "Fri", SnowTheme.C.good) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .redacted(reason: n == nil ? .placeholder : [])
    }
    private func tile(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2)
            Text(value).font(SnowTheme.F.rowNumber).monospacedDigit().foregroundStyle(color).contentTransition(.numericText())
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(SnowTheme.Space.s)
        .background(SnowTheme.C.surface2, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
    }

    @ViewBuilder private var badges: some View {
        let warning = env.extras.warningBadge(resort.id)         // memory only; this never asks the network
        if warning != nil || recent != nil {
            FlowLayout {
                if let warning { FavoritesBadge(symbol: "exclamationmark.triangle.fill", text: warning.event, ink: SnowTheme.C.nwsWarning, fill: SnowTheme.C.nwsWarningFill) }
                if let recent { FavoritesBadge(symbol: "snowflake", text: recent, ink: (entry?.recent48?.inches ?? 0) >= 1 ? SnowTheme.C.ink : SnowTheme.C.ink2, fill: SnowTheme.C.surface2) }
            }
        }
    }

    private func bars(_ n: FavoritesNumbers?) -> some View {
        let today = context?.forecast.todayStr ?? String(WebMath.nowLocalHour(resort.tz, now: now).prefix(10))
        let empty = (0..<15).map { StakeBars.Bar(date: WebMath.addDays(today, $0), inches: 0, fell: 0, type: nil, flakes: 0, measured: false) }
        return VStack(spacing: SnowTheme.Space.s) {
            HStack(spacing: 0) {
                ForEach(Array(["Days 1–5", "Days 6–10", "Days 11–15"].enumerated()), id: \.offset) { i, label in
                    VStack(spacing: 0) {
                        Text(label).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                        Text(n?.periods[i].map { Format.inches($0) } ?? "–").font(SnowTheme.F.body.weight(.bold)).monospacedDigit().foregroundStyle(SnowTheme.C.ink)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 20)                               // over their own bars, past the stake labels
            StakeBars(bars: n?.bars ?? empty, today: today, height: 64)
        }
        .fixedSize(horizontal: false, vertical: true)
        .redacted(reason: n == nil ? .placeholder : [])
    }

    // MARK: VoiceOver

    private func spoken(_ n: FavoritesNumbers?) -> String {
        var parts = [resort.name]
        if showsStar { parts.append("In your favorites") }
        if let warning = env.extras.warningBadge(resort.id) { parts.append(warning.event) }
        parts.append(place)
        if let n {
            parts.append("Next 5 days, \(n.nextFive)")
            if let night = n.night { parts.append("\(night.label), \(night.shown)") }
            if let best = n.best { parts.append("Best day to ski, \(Format.fullDay(best.day.date)), \(best.why)") }
            if let recent { parts.append(recent.replacingOccurrences(of: "hrs", with: "hours")) }
            for (label, total) in zip(["Days 6 to 10", "Days 11 to 15"], n.periods.dropFirst()) { if let total { parts.append("\(label), \(Format.inches(total))") } }
            parts.append("Updated " + age.replacingOccurrences(of: "\n", with: ", "))
        } else { parts.append(failed ? "Couldn't load this forecast" : "Loading") }
        return parts.map(\.spoken).joined(separator: ". ")
    }
}

/// What a card prints, from its light forecast and the mountain's entry in the Upcoming feed (app.js favGlanceHTML, summaryHTML).
struct FavoritesNumbers {
    struct Night { let label: String, shown: String, isPowder: Bool }
    let nextFive: String, isPowderAhead: Bool, night: Night?, best: BestDay?, bestDay: String?
    let periods: [Double?], bars: [StakeBars.Bar]

    init(_ c: MountainContext, entry: ResortUpcoming?) {
        let days = Array(c.upcoming.prefix(15)), today = c.forecast.todayStr, fell = days.first.map { ScoringEngine.fallen($0, c) } ?? 0
        periods = [0, 5, 10].map { i in                          // still to come only; today's fallen part is on its bar
            let part = days.dropFirst(i).prefix(5)
            return part.isEmpty ? nil : max(0, SnowMath.sum(part, \.snow) - (i == 0 ? fell : 0))
        }
        nextFive = Format.inches(periods[0])
        isPowderAhead = days.prefix(5).contains { $0.snow >= SnowMath.powderDayInches || $0.overnight >= 4 }
        let since4 = UpcomingAnalyzer.overnightWindow(nowKey: c.nowKey).label == "since 4 pm"
        night = UpcomingAnalyzer.overnight(entry, forecast: c.forecast, nowKey: c.nowKey).map { n in
            Night(label: since4 ? "Since 4 pm" : "Overnight", shown: !n.estimated ? Format.inches(n.inches) : n.inches < 0.5 ? "0\"" : "~" + Format.inches(n.inches),
                  isPowder: n.inches >= SnowMath.powderDayInches)
        }
        best = ScoringEngine.bestDay(c)
        bestDay = best.map { $0.day.date == today ? "Today" : $0.day.date == WebMath.addDays(today, 1) ? "Tmrw" : Format.weekday($0.day.date) }
        bars = days.map { StakeBars.Bar.forecast($0, c) }
    }
}

struct FavoritesBadge: View {
    let symbol: String, text: String, ink: Color, fill: Color
    var body: some View {
        HStack(spacing: 4) { Image(systemName: symbol).imageScale(.small); Text(text) }
            .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(ink)
            .padding(.horizontal, 6).padding(.vertical, 2).frame(minHeight: 22)
            .background(fill, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.chip, style: .continuous))
    }
}

/// What the bar colors and flakes mean, once, under the cards.
struct FavoritesLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            FlowLayout(spacing: SnowTheme.Space.m) {
                ForEach(["t-wet", "t-med", "t-light", "t-dry"], id: \.self) { swatch(SnowTheme.C.snowType($0), SnowTheme.snowTypeName($0)?.label ?? "") }
                swatch(SnowTheme.C.powder, "Above 6\"")
                swatch(SnowTheme.C.powderDeep, "Above 12\"")
            }
            FlowLayout(spacing: SnowTheme.Space.m) {
                ForEach([3, 2, 1], id: \.self) { n in
                    HStack(spacing: 4) { Flakes(count: n).accessibilityHidden(true); Text(["Okay", "Good", "Excellent"][n - 1] + " powder") }
                }
            }
            Text("Each day runs from 4 pm the day before to 4 pm. Striped snow already fell. ~ means a forecast-model estimate, not a measurement.")
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func swatch(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(SnowTheme.C.ink3.opacity(0.5), lineWidth: 0.5) }
            Text(label)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(label.spoken)
    }
}

struct FavoritesElevationPicker: View {
    @Binding var elevation: Elevation
    var body: some View {
        Picker("Elevation", selection: $elevation) { ForEach(Elevation.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: elevation)
    }
}
