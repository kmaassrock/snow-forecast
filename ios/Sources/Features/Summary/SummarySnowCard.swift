import Charts
import SwiftUI

/// Next 5 days, last 24 hours, best day, 15 days of bars and the story (app.js renderSnowSummary).
struct SummarySnowCard: View {
    let c: MountainContext
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let last = ScoringEngine.last24(c, report: env.extras.report, station: env.extras.station), best = ScoringEngine.bestDay(c)
        Card(title: "") {
            VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
                SummaryHeadline(c: c)
                StatGrid {
                    StatTile(value: last.shown.map { (last.isEstimate ? "~" : "") + Format.inches($0) } ?? "–", label: "Last 24 hrs", source: last.shown == nil ? "no reading" : last.kind,
                             valueColor: SnowTheme.C.amountText(last.shown ?? 0))
                    if let best { SummaryBestDayTile(best: best, today: c.forecast.todayStr) { env.router.sheet = .dayDetail(best.day.date) } }
                }
                SummaryBarStrip(c: c, best: best?.day.date)
                SummaryStoryLine(text: ScoringEngine.summaryLine(c))
                SummaryHighlights(c: c)
                Divider().overlay(SnowTheme.C.hairline)
                SummaryLast24Strip(c: c, last: last)
                Divider().overlay(SnowTheme.C.hairline)
                SummaryStatusLine()
                SummarySkiTodayButton(c: c)
            }
        }
    }
}

// MARK: - Next 5 days

private struct SummaryHeadline: View {
    let c: MountainContext
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 64

    var body: some View {
        let next = Array(c.upcoming.prefix(5)), snow = SnowMath.sum(next, \.snow), swe = SnowMath.sum(next, \.swe)
        // Only snow still to come: what already fell today is on its bar.
        let ahead = max(0, snow - (next.first.map { ScoringEngine.fallen($0, c) } ?? 0))
        let type = ahead >= 2 && swe > 0.25 ? SnowTheme.snowTypeName(SnowMath.snowType(snow / SnowMath.mmToIn(swe)).rawValue) : nil
        let color = next.contains { $0.snow >= SnowTheme.Stake.deep } ? SnowTheme.C.powderDeep
            : next.contains { $0.snow >= SnowTheme.Stake.powder || $0.overnight >= 4 } ? SnowTheme.C.powder : SnowTheme.C.ink
        let through = next.last.map { "through \(Format.weekday($0.date))" }
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: SnowTheme.Space.s))
        VStack(alignment: .leading, spacing: 0) {
            layout {
                Text("Next 5 days").font(SnowTheme.F.cardTitle).foregroundStyle(SnowTheme.C.ink).accessibilityAddTraits(.isHeader)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                HStack(spacing: SnowTheme.Space.l) { radar; SummaryRefreshButton() }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(Format.inches(ahead)).font(.system(size: min(numberSize, 88), weight: .heavy, design: .rounded)).monospacedDigit()
                    .foregroundStyle(color).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                Text([type?.label, through].compactMap { $0 }.joined(separator: " · ")).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(["\(Format.spokenInches(ahead)) still to come", type?.spoken, next.last.map { "through \(Format.fullDay($0.date))" }].compactMap { $0 }.joined(separator: ", "))
        }
    }

    private var radar: some View {
        Button {
            env.settings.radarOn = true
            env.router.openRadar(for: c.resort.id)
        } label: {
            Label("Radar", systemImage: "dot.radiowaves.left.and.right").font(SnowTheme.F.body.weight(.semibold))
                .frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(SnowTheme.C.accent)
        .accessibilityHint("Opens the snow map here with radar on")
    }
}

private struct SummaryRefreshButton: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOn = env.mountain.isRefreshing
        Button { Task { await env.forecastRefresh() } } label: {
            Group {
                if isOn, reduceMotion { ProgressView() } else {
                    TimelineView(.animation(paused: !isOn)) { clock in
                        Image(systemName: "arrow.clockwise").font(.body.weight(.semibold))
                            .rotationEffect(.degrees(isOn ? clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360 : 0))
                    }
                }
            }
            .frame(width: SnowTheme.minTarget, height: SnowTheme.minTarget).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(SnowTheme.C.accent)
        .disabled(isOn)
        .accessibilityLabel(isOn ? "Refreshing" : "Refresh the forecast")
    }
}

// MARK: - Best day

/// Looks like a `StatTile`, with a wind warning and a chevron, and opens the day.
private struct SummaryBestDayTile: View {
    let best: BestDay, today: DayKey
    let open: () -> Void

    var body: some View {
        let date = best.day.date
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Best day").font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3)
                }
                Text(date == today ? "Today" : date == WebMath.addDays(today, 1) ? "Tmrw" : Format.weekday(date))
                    .font(SnowTheme.F.tileNumber).foregroundStyle(SnowTheme.C.good).lineLimit(1).minimumScaleFactor(0.6)
                Text(best.short).font(SnowTheme.F.caption).monospacedDigit().foregroundStyle(SnowTheme.C.ink3)
                if let hold = best.hold {
                    Label(hold.likely ? "Wind holds" : "Windy", systemImage: "wind").font(.caption.weight(.semibold))
                        .foregroundStyle(hold.likely ? SnowTheme.C.danger : SnowTheme.C.warn)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(SnowTheme.Space.m)
            .background(SnowTheme.C.surface2, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.tile, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Best day to ski: \(Format.fullDay(date)), \(best.why.spoken)")
        .accessibilityHint("Opens day details")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Bars

/// 15 forecast days fit the width; the past 5 measured days are a swipe to the right, behind "Now".
private struct SummaryBarStrip: View {
    let c: MountainContext, best: DayKey?
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picked: DayKey?
    @State private var width: CGFloat = 0
    private static let gutter: CGFloat = 20, nowWidth: CGFloat = 26      // `StakeBars` keeps the first 20pt for its 6" and 12" labels

    var body: some View {
        let up = Array(c.upcoming.prefix(15)), today = c.forecast.todayStr, bars = up.map { StakeBars.Bar.forecast($0, c) }, past = measured
        // One scale for both halves. Today's extra lines ("+3"", "2" fell") need room above its bar.
        let split = up.first.flatMap { ScoringEngine.todaySplit($0, c) } != nil ? (up.first?.snow ?? 0) * 1.5 : 0
        let top = max(StakeBars.domain(for: past + bars), split), later = Array(up.dropFirst(5))
        VStack(alignment: .leading, spacing: SnowTheme.Space.xs) {
            if let d = up.first(where: { $0.date == picked }) ?? up.first(where: { $0.date == best }) ?? up.first {
                ScrubReadout(lead: d.date == today ? "Today" : "\(Format.weekday(d.date)), \(Format.shortDate(d.date))", detail: detail(d)) { env.router.sheet = .dayDetail(d.date) }
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    if !past.isEmpty {
                        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
                            period("Past 5 days", SnowMath.sum(past, \.inches), SnowTheme.C.measured)
                            StakeBars(bars: past, today: today, showStakeMarks: false, maxOverride: top)
                        }
                        .containerRelativeFrame(.horizontal) { w, _ in w * 0.36 }
                        now
                    }
                    VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
                        HStack(alignment: .top, spacing: 0) {    // each total sits over its own bars
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                            slot("Days 6–10", later.prefix(5))
                            slot("Days 11–15", later.dropFirst(5))
                        }
                        .padding(.leading, Self.gutter)
                        StakeBars(bars: bars, today: today, selection: selection, maxOverride: top, scrubs: false, animatesIn: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                            .simultaneousGesture(SpatialTapGesture().onEnded { tap(x: $0.location.x, up) })
                    }
                    .containerRelativeFrame(.horizontal) { w, _ in past.isEmpty ? w : w - Self.nowWidth }
                }
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.trailing)                      // opens at the forecast, and stays there when the measured days land
        }
    }

    /// Only when the station has a reading for at least one of its past days.
    private var measured: [StakeBars.Bar] {
        guard let past = env.extras.station?.past, past.contains(where: \.known) else { return [] }
        return past.suffix(5).filter { $0.date < c.forecast.todayStr }.map { StakeBars.Bar(date: $0.date, inches: $0.newSnow, fell: 0, type: nil, flakes: 0, measured: true) }
    }

    private var now: some View {
        VStack(spacing: 2) {
            Text("Now").font(.caption2.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3).fixedSize()
            Rectangle().fill(SnowTheme.C.ink3).frame(width: 1)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .frame(width: Self.nowWidth)
        .accessibilityHidden(true)
    }
    @ViewBuilder private func slot(_ label: String, _ days: ArraySlice<DayForecast>) -> some View {
        period(label, days.isEmpty ? nil : SnowMath.sum(days, \.snow), SnowTheme.C.ink).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func period(_ label: String, _ inches: Double?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
            Text(Format.inches(inches)).font(SnowTheme.F.rowNumber).monospacedDigit().foregroundStyle(color)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label.spoken), \(inches.map { Format.spokenInches($0) } ?? "no forecast")")
    }

    /// "9" light · 6" by 9 am"
    private func detail(_ d: DayForecast) -> String {
        if let s = d.date == c.forecast.todayStr ? ScoringEngine.todaySplit(d, c) : nil {
            return "\(Format.inches(s.fell)) fell · " + (s.ahead >= 0.5 ? "\(Format.inches(s.ahead)) more by 4 pm" : "little or no more")
        }
        guard d.snow >= 0.05 else { return "No snow" }
        let type = d.snow >= 0.5 ? d.slr.flatMap { SnowTheme.snowTypeName(SnowMath.snowType($0).rawValue)?.label.lowercased() } : nil
        return [Format.inches(d.snow), type].compactMap { $0 }.joined(separator: " ") + (d.overnight >= 0.5 ? " · \(Format.inches(d.overnight)) by 9 am" : "")
    }

    // Picking a day marks it and opens it. `StakeBars` stays quiet when the marked day is tapped again, so the strip listens too;
    // both set the same sheet.
    private var selection: Binding<DayKey?> { Binding { picked } set: { if let day = $0 { open(day) } } }
    private func open(_ day: DayKey) { picked = day; env.router.sheet = .dayDetail(day) }
    private func tap(x: CGFloat, _ up: [DayForecast]) {
        guard width > Self.gutter, !up.isEmpty else { return }
        open(up[min(up.count - 1, max(0, Int((x - Self.gutter) / ((width - Self.gutter) / CGFloat(up.count)))))].date)
    }
}

// MARK: - Story and highlights

private struct SummaryStoryLine: View {
    let text: String                                             // summaryLine marks the best day with the web's skier
    var body: some View {
        let parts = text.components(separatedBy: "⛷️ ")
        VStack(alignment: .leading, spacing: SnowTheme.Space.xs) {
            if let story = parts.first?.trimmingCharacters(in: .whitespaces), !story.isEmpty {
                Text(story).foregroundStyle(SnowTheme.C.ink).accessibilityLabel(story.spoken)
            }
            if parts.count > 1 {
                Label(parts[1], systemImage: "figure.skiing.downhill").fontWeight(.semibold).foregroundStyle(SnowTheme.C.good).accessibilityLabel(parts[1].spoken)
            }
        }
        .font(SnowTheme.F.body)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The next day with powder, today or tomorrow in a sentence, and the forecasters' first message (app.js renderHighlights).
private struct SummaryHighlights: View {
    let c: MountainContext
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dynamicTypeSize) private var typeSize
    private static let startsAt = ["first": 9, "midday": 12, "afternoon": 15]

    var body: some View {
        let up = Array(c.upcoming.prefix(10)), today = c.forecast.todayStr, hour = Int(c.nowKey.dropFirst(11).prefix(2)) ?? 0
        // Today counts only while one of its rated times is still ahead.
        let powder = up.first { d in ScoringEngine.powderTimes(d).contains { $0.rating != nil && (d.date != today || hour < Self.startsAt[$0.key] ?? 0) } }
        let day = hour >= SnowMath.liftsClose && up.first?.date == today && up.count > 1 ? up[1] : up.first
        let notes = env.extras.discussion.map { AFDParser.headline($0.sections) } ?? ""
        VStack(spacing: 0) {
            if let powder {
                let times = ScoringEngine.powderTimes(powder)
                row("Next powder: \(name(powder.date))", spoken: times.map { "\($0.label) \($0.rating?.label.lowercased() ?? "none")" }.joined(separator: ", ")) {
                    env.router.sheet = .dayDetail(powder.date)
                } content: { ratings(times) }
            } else if !up.isEmpty {
                row("Next powder", spoken: "None in the next \(up.count) days.") { env.router.section = .daily } content: { Text("None in the next \(up.count) days.") }
            }
            if let day {
                let sentence = ScoringEngine.daySummary(day, c)
                Divider().overlay(SnowTheme.C.hairline)
                row(name(day.date), spoken: sentence.spoken) { env.router.sheet = .dayDetail(day.date) } content: { Text(sentence) }
            }
            if !notes.isEmpty {
                Divider().overlay(SnowTheme.C.hairline)
                row("Forecaster notes", spoken: notes.spoken) { env.router.section = .daily } content: { Text(notes).lineLimit(typeSize.isAccessibilitySize ? 6 : 3) }
            }
        }
    }

    private func name(_ day: DayKey) -> String {
        let today = c.forecast.todayStr
        return day == today ? "Today" : day == WebMath.addDays(today, 1) ? "Tomorrow" : Format.dayAndDate(day)
    }
    private func ratings(_ times: [PowderPeriod]) -> some View {
        let big = typeSize.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: SnowTheme.Space.xs)) : AnyLayout(HStackLayout(alignment: .top, spacing: SnowTheme.Space.s))
        return layout {
            ForEach(times, id: \.key) { t in
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.label).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                    HStack(spacing: 4) {
                        if let q = t.rating { Flakes(count: q.flakes); Text(q.label).foregroundStyle(SnowTheme.C.ink) } else { Text("None").foregroundStyle(SnowTheme.C.ink3) }
                    }
                    .font(SnowTheme.F.label).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private func row(_ title: String, spoken: String, _ action: @escaping () -> Void, @ViewBuilder content: () -> some View) -> some View {
        let content = content()
        return Button(action: action) {
            HStack(spacing: SnowTheme.Space.s) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
                    content.font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2).fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3)
            }
            .padding(.vertical, SnowTheme.Space.s).frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(spoken)")
        .accessibilityHint("Opens it on Daily")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Last 24 hours

/// The measured number, when it fell, and what the station reads now (app.js last24HTML).
private struct SummaryLast24Strip: View {
    let c: MountainContext, last: Last24
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let station = env.extras.station, depth = smoothed(station), hasBars = last.hours.count >= 12
        let source = last.shown == nil ? "No recent measurement" : last.isEstimate ? "Estimated from the forecast models; no station reading"
            : [last.source, last.when].filter { !$0.isEmpty }.joined(separator: " · ")
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: SnowTheme.Space.s)) : AnyLayout(HStackLayout(alignment: .top, spacing: SnowTheme.Space.l))
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last 24 hours").font(SnowTheme.F.body.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
                    Text(last.shown.map { (last.isEstimate ? "~" : "") + Format.inches($0) } ?? "–").font(SnowTheme.F.tileNumber).monospacedDigit()
                        .foregroundStyle(SnowTheme.C.amountText(last.shown ?? 0))
                    Text(source).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                HStack(alignment: .top, spacing: SnowTheme.Space.l) {
                    if let inches = station?.depth { fact(Format.inches(inches), "snow depth") }
                    if let f = station?.tempF { fact("\(Int(WebMath.round(f)))°F", "at the station") }
                }
            }
            if let station, let first = station.hourlyDepth?.first, let latest = station.hourlyDepth?.last, !depth.isEmpty {
                depthChart(depth)
                caption("Snow depth at \(station.station.name) station: \(Format.inches(first.inches)) → \(Format.inches(latest.inches))")
            } else if hasBars {
                hourBars
                caption("When it fell" + (last.shown != nil && !last.isEstimate ? " · models had \(Format.inches(SnowMath.sum(last.hours, \.snow)))" : " (model estimate)"))
            }
        }
    }

    private func fact(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(SnowTheme.F.rowNumber).monospacedDigit().foregroundStyle(SnowTheme.C.ink)
            Text(label).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore).accessibilityLabel("\(value.spoken) \(label)")
    }
    private func caption(_ text: String) -> some View {
        Text(text).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
            .accessibilityLabel(text.replacingOccurrences(of: "→", with: "to").spoken)
    }

    /// Depth sensors wobble by an inch or so, so each reading is averaged with its neighbors. Empty with fewer than 8.
    private func smoothed(_ s: StationReport?) -> [StationReport.Depth] {
        guard let all = s?.hourlyDepth, all.count >= 8 else { return [] }
        return all.indices.map { i in
            let near = all[max(0, i - 1)..<min(all.count, i + 2)]
            return StationReport.Depth(at: all[i].at, inches: SnowMath.sum(near, \.inches) / Double(near.count))
        }
    }
    private func depthChart(_ points: [StationReport.Depth]) -> some View {
        let lo = points.map(\.inches).min() ?? 0, hi = max(lo + 4, points.map(\.inches).max() ?? 0), end = points.last?.at ?? c.now, start = end.addingTimeInterval(-24 * 3600)
        return Chart(points, id: \.at) { p in
            AreaMark(x: .value("Time", p.at), yStart: .value("Depth", lo), yEnd: .value("Depth", p.inches)).foregroundStyle(SnowTheme.C.measured.opacity(0.22))
            LineMark(x: .value("Time", p.at), y: .value("Depth", p.inches)).foregroundStyle(SnowTheme.C.measured).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .chartXScale(domain: start...end).chartYScale(domain: lo...hi)
        .chartXAxis {
            AxisMarks(values: [start, start.addingTimeInterval(12 * 3600), end]) { v in
                AxisValueLabel(anchor: v.index == 0 ? .topLeading : v.index == 1 ? .top : .topTrailing) {
                    if let d = v.as(Date.self) { Text(SummaryClock.hour(d, c.resort)).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3) }
                }
            }
        }
        .chartYAxis(.hidden)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: 76)
        .accessibilityHidden(true)                               // the caption says it
    }
    private var hourBars: some View {
        let hours = last.hours, ticks = [0, hours.count / 2, hours.count - 1]
        return Chart(Array(hours.enumerated()), id: \.offset) { i, h in
            BarMark(x: .value("Hour", i), y: .value("Snow", h.snow < 0.02 ? 0 : h.snow), width: .ratio(0.7))
                .foregroundStyle(h.hour < SnowMath.liftsOpen || h.hour >= SnowMath.liftsClose ? SnowTheme.C.beforeLifts : SnowTheme.C.whileOpen)
        }
        .chartXScale(domain: -0.5...(Double(hours.count) - 0.5)).chartYScale(domain: 0...max(0.4, hours.map(\.snow).max() ?? 0))
        .chartXAxis {
            AxisMarks(values: ticks) { v in
                AxisValueLabel(anchor: v.index == 0 ? .topLeading : v.index == 1 ? .top : .topTrailing) {
                    if let i = v.as(Int.self), hours.indices.contains(i) {
                        Text(i == hours.count - 1 ? "now" : Format.hour(hours[i].time).replacingOccurrences(of: " ", with: "").lowercased()).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                    }
                }
            }
        }
        .chartYAxis(.hidden)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: 64)
        .accessibilityHidden(true)
    }
}

// MARK: - Help

/// What the colors, flakes and marks mean, and how the numbers work.
struct SummaryHelpCard: View {
    let c: MountainContext
    @Environment(AppEnvironment.self) private var env
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        DisclosureCard(title: "Bar colors and how these numbers work") {
            VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
                group("Bar color is the kind of snow") {
                    swatch(SnowTheme.C.typeWet, "Heavy, wet"); swatch(SnowTheme.C.typeMedium, "Medium"); swatch(SnowTheme.C.typeLight, "Light")
                    swatch(SnowTheme.C.typeDry, "Dry powder", outlined: scheme == .light)
                    swatch(SnowTheme.C.powder, "The part above 6\""); swatch(SnowTheme.C.powderDeep, "The part above 12\"")
                }
                group("Powder quality") {
                    ForEach([(3, "Excellent"), (2, "Good"), (1, "Okay")], id: \.0) { n, label in
                        HStack(spacing: 4) { Flakes(count: n).accessibilityHidden(true); Text(label) }.accessibilityLabel("\(n) flake\(n == 1 ? "" : "s"): \(label)")
                    }
                }
                group("Under the bars") {
                    mark("drop.fill", "Rain"); mark("cloud.sleet.fill", "Rain/snow mix or changeover"); mark("wind", "Gusts 45+ mph, or wind holds possible")
                }
                Text(note).foregroundStyle(SnowTheme.C.ink2).fixedSize(horizontal: false, vertical: true).accessibilityLabel(note.spoken)
            }
            .font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink)
        }
    }

    private var note: String {
        let station = env.extras.station.flatMap { s in s.past.contains(where: \.known) ? s.station.name : nil }
        let striped = c.upcoming.first.map { ScoringEngine.fallen($0, c) >= 0.5 } ?? false
        return (station.map { "Swipe the bars right for the past 5 days, measured at \($0) station. " } ?? "")
            + "Each forecast day runs 4 pm the day before to 4 pm" + (striped ? "; today's striped part already fell, and its number is what's still coming" : "")
            + ". Snowy days are adjusted down for typical over-forecasting, more so further out (Models, Forecast check). Tap a bar for that day's details."
    }
    private func group(_ title: String, @ViewBuilder _ items: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).fontWeight(.semibold)
            FlowLayout(spacing: SnowTheme.Space.m) { items() }
        }
    }
    private func swatch(_ color: Color, _ label: String, outlined: Bool = false) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color).frame(width: 14, height: 14)
                .overlay { if outlined { RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(SnowTheme.C.typeLight, lineWidth: 1) } }
                .accessibilityHidden(true)
            Text(label).accessibilityLabel(label.spoken)
        }
    }
    private func mark(_ symbol: String, _ label: String) -> some View {
        HStack(spacing: 5) { Image(systemName: symbol).imageScale(.small).foregroundStyle(SnowTheme.C.ink2).accessibilityHidden(true); Text(label).accessibilityLabel(label.spoken) }
    }
}
