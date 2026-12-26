import SwiftUI

/// One mountain's column: the next days from its forecast, plus measured numbers from the Upcoming feed.
struct CompareInfo {
    let resort: Resort, context: MountainContext?, entry: ResortUpcoming?, drive: Double?, passes: [PassID]
    let days: [DayForecast]                                      // today and the 14 after it
    let snow7: Double, snow15: Double, best: DayForecast?

    init(_ r: Resort, _ c: MountainContext?, entry: ResortUpcoming?, drive: Double?, passes: [PassID], now: Date) {
        resort = r; context = c; self.drive = drive; self.passes = passes
        self.entry = entry.flatMap { UpcomingAnalyzer.isCurrent($0, r, now: now) ? $0 : nil }
        let days = c.map { Array($0.upcoming.prefix(15)) } ?? []
        func ahead(_ part: some Sequence<DayForecast>) -> Double { c.map { c in SnowMath.sum(part) { ScoringEngine.ahead($0, c) } } ?? 0 }
        self.days = days; snow7 = ahead(days.prefix(7)); snow15 = ahead(days)
        func powder(_ d: DayForecast) -> Double { d.overnight + 0.5 * d.lifts }
        best = days.prefix(7).dropFirst().reduce(nil as DayForecast?) { a, d in a.map { powder(d) > powder($0) } ?? true ? d : a }     // the earlier day wins a tie
            .flatMap { $0.overnight + $0.lifts >= 1 ? $0 : nil }
    }
    var isLoaded: Bool { !days.isEmpty }
    var today: DayKey { context?.forecast.todayStr ?? "" }
}

/// The sentence on top: an inch or more names a winner, and 20 minutes or more of driving adds the closer mountain.
struct CompareVerdict {
    let text: AttributedString, hasWinner: Bool
    init(_ info: [CompareInfo]) {
        func bold(_ s: String) -> AttributedString { var a = AttributedString(s); a.inlinePresentationIntent = .stronglyEmphasized; return a }
        let ranked = SnowMath.sorted(info) { SnowMath.descending($0.snow7, $1.snow7) }
        hasWinner = ranked.count > 1 && ranked[0].snow7 - ranked[1].snow7 >= 1
        var out: AttributedString
        if hasWinner {
            let rest = ranked.dropFirst().map { "\(Format.inches($0.snow7)) at \($0.resort.name)" }.joined(separator: ", ")
            out = bold(ranked[0].resort.name) + AttributedString(" gets the most snow over the next 7 days (\(Format.inches(ranked[0].snow7)) vs \(rest)).")
        } else {
            out = AttributedString("Snow over the next 7 days is about even (\(info.map { "\($0.resort.name) \(Format.inches($0.snow7))" }.joined(separator: ", "))).")
        }
        let near = SnowMath.sorted(info.compactMap { x in x.drive.map { (name: x.resort.name, seconds: $0) } }) { SnowMath.ascending($0.seconds, $1.seconds) }
        if near.count > 1, near[1].seconds - near[0].seconds >= 20 * 60 {
            out += AttributedString(" \(near[0].name) is \(Format.drive(near[1].seconds - near[0].seconds)) closer than \(near[1].name).")
        }
        text = out
    }
}

struct CompareValue {
    var text = "–"
    var number: Double?                                          // what the row is judged on
    var note: String?
    var flakes = 0
    var passes: [PassID] = []
    var symbol: String?

    /// Every value tied for best, once two or more differ.
    static func winners(_ values: [CompareValue], lowest: Bool) -> Set<Int> {
        let numbers = values.compactMap(\.number)
        guard Set(numbers).count > 1, let best = lowest ? numbers.min() : numbers.max() else { return [] }
        return Set(values.indices.filter { values[$0].number == best })
    }
    var spoken: String {
        let powder = flakes > 0 ? ["okay", "good", "excellent"][min(3, flakes) - 1] + " powder" : nil
        return [passes.isEmpty ? (text == "–" ? "no data" : text == "…" ? "loading" : text) : passes.map(\.label).joined(separator: ", "), note?.replacingOccurrences(of: "\n", with: ", "), powder].compactMap { $0?.spoken }.joined(separator: ", ")
    }
}

/// Side by side. The mountains' names are the pinned slots above.
struct CompareTable: View {
    let info: [CompareInfo]
    private struct Metric: Identifiable { let id: String, values: [CompareValue], winners: Set<Int> }

    var body: some View {
        VStack(spacing: SnowTheme.Space.m) {
            ForEach(metrics) { m in CompareMetricRow(label: m.id, names: info.map(\.resort.name), values: m.values, winners: m.winners) }
        }
    }

    private enum Best { case most, least }
    private func metric(_ label: String, _ best: Best? = nil, _ value: (CompareInfo) -> CompareValue?) -> Metric {
        let values = info.map { value($0) ?? CompareValue(text: $0.isLoaded ? "–" : "…") }
        return Metric(id: label, values: values, winners: best.map { CompareValue.winners(values, lowest: $0 == .least) } ?? [])
    }
    private func measured(_ m: MeasuredSnow?) -> CompareValue {
        m?.inches.map { CompareValue(text: (m?.est == true ? "~" : "") + Format.inches($0), number: $0) } ?? CompareValue()
    }
    private func whole(_ x: Double) -> Int { Int(WebMath.round(x)) }

    private var metrics: [Metric] {
        [metric("Next 7 days", .most) { $0.isLoaded ? CompareValue(text: Format.inches($0.snow7), number: $0.snow7) : nil },
         metric("Next 15 days", .most) { $0.isLoaded ? CompareValue(text: Format.inches($0.snow15), number: $0.snow15) : nil },
         metric("By 9 am tomorrow", .most) { x in x.days.dropFirst().first.map { CompareValue(text: Format.inches($0.overnight), number: $0.overnight) } },
         metric("Best powder day") { x in
             guard x.isLoaded else { return nil }
             guard let d = x.best else { return CompareValue(text: "None this week") }
             let name = d.date == WebMath.addDays(x.today, 1) ? "Tomorrow" : Format.weekday(d.date)
             return CompareValue(text: "\(name): \(Format.inches(d.overnight)) by 9 am", note: d.slr.map { SnowMath.snowType($0).label }, flakes: ScoringEngine.powderQuality(d)?.flakes ?? 0)
         },
         metric("Last 48 hours", .most) { measured($0.entry?.recent48) },
         metric("Season so far", .most) { measured($0.entry?.season) },
         metric("Snow depth", .most) { measured($0.entry?.depth) },
         metric("Wind, next 3 days", .least) { x in
             let next = x.days.prefix(3)
             guard let wind = SnowMath.mean(next.map(\.wind)), let gust = next.map(\.gust).max() else { return nil }
             return CompareValue(text: "\(whole(wind)) mph", number: WebMath.round(gust), note: "gusts \(whole(gust)) mph")     // equal as printed is a tie
         },
         metric("Temps, next 3 days") { x in
             let next = x.days.prefix(3)
             guard let lo = next.map(\.lo).min(), let hi = next.map(\.hi).max() else { return nil }
             return CompareValue(text: "\(whole(lo))° to \(whole(hi))°F")
         },
         metric("Drive time", .least) { $0.drive.map { CompareValue(text: Format.drive($0), number: $0) } ?? CompareValue() },
         metric("Summit / vertical") { x in
             let e = x.resort.elevations
             return CompareValue(text: "\(Format.feet(meters: e.summit)) / \(Format.feet(meters: e.summit - e.base))")
         },
         metric("Passes") { $0.passes.isEmpty ? CompareValue(text: "None") : CompareValue(text: "", passes: $0.passes) }]
    }
}

/// A label, then one equal column per mountain. At accessibility sizes the mountains are listed under it by name.
struct CompareMetricRow: View {
    let label: String, names: [String], values: [CompareValue], winners: Set<Int>
    var winnerWord = "best"
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(spacing: SnowTheme.Space.xs)) : AnyLayout(HStackLayout(spacing: SnowTheme.Space.s))
        VStack(alignment: .leading, spacing: SnowTheme.Space.xs) {
            Text(label).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
            layout { ForEach(Array(values.enumerated()), id: \.offset) { i, v in cell(v, name: stacked && i < names.count ? names[i] : nil, wins: winners.contains(i)) } }
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.spoken)
        .accessibilityValue(zip(names, values).enumerated().map { i, x in "\(x.0), \(x.1.spoken)\(winners.contains(i) ? ", \(winnerWord)" : "")" }.joined(separator: ". "))
    }

    private func cell(_ v: CompareValue, name: String?, wins: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous)
        return VStack(alignment: .leading, spacing: 2) {
            if let name { Text(name).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2) }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let symbol = v.symbol { Image(systemName: symbol).symbolRenderingMode(.hierarchical).foregroundStyle(SnowTheme.C.ink2) }
                if !v.passes.isEmpty { FlowLayout(spacing: 4) { ForEach(v.passes, id: \.self) { PassBadge(pass: $0) } } } else {
                    Text(v.text).font(SnowTheme.F.body.weight(wins ? .bold : .regular)).monospacedDigit().foregroundStyle(SnowTheme.C.ink)
                }
                if wins { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(SnowTheme.C.good) }
            }
            if let note = v.note { Text(note).font(SnowTheme.F.caption).monospacedDigit().foregroundStyle(SnowTheme.C.ink2) }
            if v.flakes > 0 { Flakes(count: v.flakes) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, SnowTheme.Space.s).padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(wins ? SnowTheme.C.good.opacity(0.10) : SnowTheme.C.surface2, in: shape)
    }
}

/// Stacked 15-day bars on one scale, so the same inches are the same height on every mountain.
struct CompareBars: View {
    let info: [CompareInfo]
    var body: some View {
        let top = 1.12 * (info.flatMap(\.days).map(\.snow).max() ?? 0)
        VStack(alignment: .leading, spacing: SnowTheme.Space.l) {
            ForEach(info, id: \.resort.id) { x in
                VStack(alignment: .leading, spacing: SnowTheme.Space.xs) {
                    Text(x.resort.name).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink).accessibilityAddTraits(.isHeader)
                    if let c = x.context, x.isLoaded {
                        StakeBars(bars: x.days.map { .forecast($0, c) }, today: x.today, height: 72, maxOverride: top).fixedSize(horizontal: false, vertical: true)
                    } else { Text("No forecast yet").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink3) }
                }
            }
        }
    }
}

/// The next 7 days: sky, snow still to come, gusts and high, with the snowiest mountain marked from 1" up.
struct CompareDayGrid: View {
    let info: [CompareInfo]
    var body: some View {
        if let first = info.first(where: \.isLoaded) {
            VStack(spacing: SnowTheme.Space.m) {
                ForEach(first.days.prefix(7)) { day in
                    let values = info.map { Self.value($0, on: day.date) }, most = values.compactMap(\.number).max() ?? 0
                    CompareMetricRow(label: Self.label(day.date, today: first.today), names: info.map(\.resort.name), values: values,
                                     winners: most >= 1 ? Set(values.indices.filter { values[$0].number == most }) : [], winnerWord: "most snow")
                }
            }
        }
    }

    private static func label(_ day: DayKey, today: DayKey) -> String {
        let name = day == today ? "Today" : day == WebMath.addDays(today, 1) ? "Tomorrow" : Format.weekday(day)
        return "\(name), \(Format.shortDate(day))"
    }
    private static func value(_ x: CompareInfo, on date: DayKey) -> CompareValue {
        guard let c = x.context, let d = x.days.first(where: { $0.date == date }) else { return CompareValue(text: x.isLoaded ? "–" : "…") }
        let ahead = ScoringEngine.ahead(d, c), fell = ScoringEngine.todaySplit(d, c)?.fell
        return CompareValue(text: Format.inches(ahead), number: ahead,
                            note: (fell.map { "more, \(Format.inches($0)) fell\n" } ?? "") + "gusts \(Int(WebMath.round(d.gust)))\nhigh \(Int(WebMath.round(d.hi)))°", symbol: symbol(d, snow: ahead))
    }
    /// app.js icon().
    private static func symbol(_ d: DayForecast, snow: Double) -> String {
        if ScoringEngine.flags(d).contains(where: { $0.key == "mix" }) { return "cloud.sleet.fill" }
        if snow >= 0.5 { return "cloud.snow.fill" }
        if d.rainIn >= 0.05 { return "cloud.rain.fill" }
        if snow >= 0.1 { return "cloud.snow.fill" }
        return d.cloud < 20 ? "sun.max.fill" : d.cloud < 75 ? "cloud.sun.fill" : "cloud.fill"
    }
}
