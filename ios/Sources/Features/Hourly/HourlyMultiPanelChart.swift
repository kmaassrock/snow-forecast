import Charts
import SwiftUI

/// Snow and rain, snow level, temperature and wind over the same hours, with one cursor (app.js hourlyChart).
/// Hours are placed by their position in the list, never by Date, so clock changes can't shift them.
struct HourlyMultiPanelChart: View {
    /// How far below the scroll view's top the readout stops: the pinned section tabs' height on the Forecast screen, 0 in a sheet.
    private let stickyInset: CGFloat
    private let model: HourlyChartModel                          // a reference, so scrubbing never redraws the charts
    @State private var picked: HourKey?
    @State private var size: CGSize = .zero
    @Environment(\.dynamicTypeSize) private var typeSize

    init(hours: [HourForecast], context: MountainContext, stickyInset: CGFloat = 44) {
        model = HourlyChartModel(hours, context); self.stickyInset = stickyInset
    }

    private var index: Int {
        picked.flatMap { t in model.hours.firstIndex { $0.time == t } } ?? model.hours.firstIndex { $0.time == model.now } ?? 0
    }

    var body: some View {
        if !model.hours.isEmpty {
            let i = index
            VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
                readout(i).zIndex(1)
                VStack(spacing: SnowTheme.Space.xs) {
                    HourlyDayHeaders(model: model)
                    HourlyPanels(model: model).overlay { HourlyCursor(index: i, count: model.hours.count) }
                    HourlyTimeAxis(model: model)
                }
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)    // the readout has the same values at full size
                .contentShape(Rectangle())
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .modifier(HorizontalScrub(onX: pick))            // one gesture for all four charts, so one tick per hour, not four
                .sensoryFeedback(.selection, trigger: picked)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Hour by hour chart of snow and rain, snow level, temperature and wind")
                .accessibilityValue(HourlyText.spoken(model.hours[i], today: model.today))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: move(to: i + 1)
                    case .decrement: move(to: i - 1)
                    @unknown default: break
                    }
                }
                .accessibilityChartDescriptor(HourlyDescriptor(model: model))
                HourlyLegend(model: model)
            }
        }
    }

    private func readout(_ i: Int) -> some View {
        let h = model.hours[i], inset = stickyInset, travel = max(0, size.height - 40)
        return VStack(alignment: .leading, spacing: 0) {
            ScrubReadout(lead: HourlyText.when(h, today: model.today), detail: HourlyText.precipitation(h))
            Text(HourlyText.weather(h)).font(SnowTheme.F.label).monospacedDigit().foregroundStyle(SnowTheme.C.ink2)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1, reservesSpace: true).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityHidden(true)                               // the chart below says the same hour
        .padding(.bottom, SnowTheme.Space.s)
        .background(SnowTheme.C.surface)
        .visualEffect { content, proxy in content.offset(y: min(max(0, inset - proxy.frame(in: .scrollView).minY), travel)) }
    }

    private func pick(_ x: CGFloat) {
        let plot = size.width - HourlyGutter.width
        guard plot > 0 else { return }
        move(to: Int((x - HourlyGutter.width) / plot * CGFloat(model.hours.count)))
    }
    private func move(to i: Int) {
        let time = model.hours[min(model.hours.count - 1, max(0, i))].time
        if picked != time { picked = time }
    }
}

// MARK: - Numbers behind the charts

/// Worked out once per forecast.
final class HourlyChartModel {
    struct Span: Identifiable { let start: Int, end: Int; var id: Int { start } }            // end is one past the last hour
    struct Day: Identifiable { let date: DayKey, span: Span, snow: Double; var id: DayKey { date } }
    struct Reference: Identifiable { let name: String, feet: Double, isChosen: Bool; var id: String { name } }
    struct Point: Identifiable { let id: String, line: String, x: Double, y: Double }

    let hours: [HourForecast], today: DayKey, now: HourKey
    let liftRuns: [Span], days: [Day], hasRain: Bool, snowTop: Double
    let levelDomain: ClosedRange<Double>?, references: [Reference], dryLevel: [Point], wetLevel: [Point]
    let tempDomain: ClosedRange<Double>, windTop: Double, strongGusts: Bool
    var count: Double { Double(hours.count) }

    init(_ hours: [HourForecast], _ c: MountainContext) {
        self.hours = hours; today = c.forecast.todayStr; now = c.nowKey
        liftRuns = Self.runs(hours.count) { hours[$0].hour >= SnowMath.liftsOpen && hours[$0].hour < SnowMath.liftsClose }
        var days: [Day] = [], start = 0
        for i in hours.indices where i + 1 == hours.count || hours[i + 1].date != hours[i].date {
            days.append(Day(date: hours[i].date, span: Span(start: start, end: i + 1), snow: SnowMath.sum(hours[start...i], \.snow)))
            start = i + 1
        }
        self.days = days
        hasRain = hours.contains { [.rain, .mix].contains(HourlyText.kind($0)) }
        let tallest = hours.map(HourlyText.barInches).max() ?? 0
        snowTop = [0.1, 0.2, 0.3, 0.5, 0.75, 1, 1.5, 2, 3].first { $0 >= tallest } ?? tallest.rounded(.up)

        // Base to summit plus room around them; a far-off snow level pins to the edge.
        let e = c.resort.elevations, chosen = c.forecast.elevation, base = SnowMath.mToFt(e.base), summit = SnowMath.mToFt(e.summit)
        let levels = hours.map(HourlyText.snowLevel), known = levels.compactMap { $0 }
        references = Elevation.allCases.filter { $0 != .mid || chosen == .mid }
            .map { Reference(name: $0.rawValue.prefix(1).uppercased() + $0.rawValue.dropFirst(), feet: SnowMath.mToFt(e[$0]), isChosen: $0 == chosen) }
        if known.isEmpty { levelDomain = nil; dryLevel = []; wetLevel = [] } else {
            func down(_ v: Double) -> Double { (v / 1000).rounded(.down) * 1000 }
            func up(_ v: Double) -> Double { (v / 1000).rounded(.up) * 1000 }
            let lo = max(0, down(min(base, known.min() ?? base) - 500), down(base - 4000))
            let hi = min(up(max(summit, known.max() ?? summit) + 500), up(summit + 4000))
            levelDomain = lo...max(hi, lo + 1000)
            func pinned(_ v: Double) -> Double { min(hi, max(lo, v)) }
            func between(_ a: Int, _ b: Int) -> Double? {
                let pair = [a, b].compactMap { levels.indices.contains($0) ? levels[$0] : nil }
                return SnowMath.mean(pair)
            }
            dryLevel = Self.runs(hours.count) { levels[$0] != nil }.flatMap { run in
                (run.start..<run.end).map { i in Point(id: "dry \(i)", line: "dry \(run.start)", x: Double(i) + 0.5, y: pinned(levels[i] ?? lo)) }
            }
            // Bold where something is falling, from half an hour before to half an hour after.
            wetLevel = Self.runs(hours.count) { levels[$0] != nil && hours[$0].swe + hours[$0].rain > 0.1 }.flatMap { run -> [Point] in
                let line = "wet \(run.start)", first = between(run.start - 1, run.start) ?? lo, last = between(run.end - 1, run.end) ?? lo
                return [Point(id: line + " in", line: line, x: Double(run.start), y: pinned(first))]
                    + (run.start..<run.end).map { Point(id: "wet at \($0)", line: line, x: Double($0) + 0.5, y: pinned(levels[$0] ?? lo)) }
                    + [Point(id: line + " out", line: line, x: Double(run.end), y: pinned(last))]
            }
        }
        let temps = hours.map(\.tempF), cold = ((temps.min() ?? 0) / 10).rounded(.down) * 10, warm = ((temps.max() ?? 0) / 10).rounded(.up) * 10
        tempDomain = cold...max(warm, cold + 20)
        let gust = hours.map(\.gust).max() ?? 0
        windTop = (max(10, gust) / 10).rounded(.up) * 10; strongGusts = gust >= 40
    }

    /// Stretches of neighboring hours that pass, so shading is one rectangle per stretch.
    private static func runs(_ count: Int, _ passes: (Int) -> Bool) -> [Span] {
        var out: [Span] = [], start: Int?
        for i in 0...count {
            if i < count, passes(i) { start = start ?? i } else if let s = start { out.append(Span(start: s, end: i)); start = nil }
        }
        return out
    }
}

/// One hour in words, and the rules for its bar.
enum HourlyText {
    enum Kind { case none, snow, mix, rain }
    /// hourPrecipType: over 70% rain is rain, over 25% is a mix, and under 0.1 mm of water is nothing.
    static func kind(_ h: HourForecast) -> Kind {
        let water = h.swe + h.rain
        guard water >= 0.1 else { return .none }
        let share = h.rain / water
        return share > 0.7 ? .rain : share > 0.25 ? .mix : .snow
    }
    /// Rain shares the snow axis at 10:1, so 1 mm draws like 0.4" of snow.
    static func barInches(_ h: HourForecast) -> Double { [.rain, .mix].contains(kind(h)) ? h.snow + SnowMath.mmToIn(h.rain) * 10 : h.snow }
    static func snowLevel(_ h: HourForecast) -> Double? { h.freezeFt.map { $0 - SnowMath.snowBelowFreezeFt } }
    private static func hundredths(_ x: Double) -> String { WebMath.fixed(x, 2) + "\"" }

    /// "Fri 6 AM"
    static func when(_ h: HourForecast, today: DayKey) -> String { DailyText.short(h.date, today: today) + " " + Format.hour(h.time) }
    static func precipitation(_ h: HourForecast) -> String {
        let rain = hundredths(SnowMath.mmToIn(h.rain)), snow = hundredths(h.snow), fell: String
        switch kind(h) {
        case .rain: fell = "Rain \(rain)/hr" + (h.snow >= 0.01 ? ", snow \(snow)" : "")
        case .mix: fell = "Mix: snow \(snow), rain \(rain)/hr"
        default: fell = h.snow >= 0.01 ? "Snow \(snow)/hr" : "No snow"
        }
        return fell + (h.pop.map { " · \($0)% chance" } ?? "")
    }
    static func weather(_ h: HourForecast) -> String {
        "\(DailyText.whole(h.tempF))°F, feels \(DailyText.whole(h.feelsF))° · \(DailyText.wind(h.dir, h.wind)), gusts \(DailyText.whole(h.gust)) mph"
            + (snowLevel(h).map { " · Snow level \(ScoringEngine.levelLabel($0))" } ?? "")
    }
    static func spoken(_ h: HourForecast, today: DayKey) -> String {
        let day = h.date == today ? "Today" : String(Format.fullDay(h.date).prefix { $0 != "," })
        return "\(day) \(Format.hour(h.time)). \(precipitation(h).replacingOccurrences(of: "/hr", with: " an hour").spoken). \(DailyText.whole(h.tempF)) degrees, feels like \(DailyText.whole(h.feelsF)). "
            + "\(DailyText.spokenWind(h.dir, h.wind)), gusts \(DailyText.whole(h.gust))" + (snowLevel(h).map { ". Snow level \(ScoringEngine.levelLabel($0).spoken)" } ?? "")
    }
}

// MARK: - Panels

struct HourlyTick: Hashable { let value: Double, text: String }

/// Axis labels in a fixed 34pt column, so stacked charts line up exactly.
struct HourlyGutter: View {
    static let width: CGFloat = 34
    let ticks: [HourlyTick], domain: ClosedRange<Double>
    var body: some View {
        GeometryReader { geo in
            ForEach(ticks, id: \.self) { t in
                Text(t.text).font(.caption2).monospacedDigit().foregroundStyle(SnowTheme.C.ink3).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: Self.width - 5, alignment: .trailing)
                    .position(x: (Self.width - 5) / 2, y: geo.size.height * (1 - (t.value - domain.lowerBound) / (domain.upperBound - domain.lowerBound)))
            }
        }
        .frame(width: Self.width)
        .accessibilityHidden(true)
    }
}

/// One chart with the shared x-axis, lift-hours shading, grid and midnight lines.
private struct HourlyPlot<Marks: ChartContent>: View {
    let model: HourlyChartModel, title: String, note: String?, height: CGFloat, domain: ClosedRange<Double>, ticks: [HourlyTick]
    @ChartContentBuilder let marks: () -> Marks

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: SnowTheme.Space.s) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(SnowTheme.C.ink2).layoutPriority(1)
                Spacer(minLength: 0)
                if let note { Text(note).font(.caption2).foregroundStyle(SnowTheme.C.ink3).minimumScaleFactor(0.75) }
            }
            .lineLimit(1)
            .padding(.leading, HourlyGutter.width + 9)           // clear of the cursor at rest on the first hour
            HStack(spacing: 0) {
                HourlyGutter(ticks: ticks, domain: domain)
                Chart {
                    ForEach(model.liftRuns) { run in
                        RectangleMark(xStart: .value("Hour", Double(run.start)), xEnd: .value("Hour", Double(run.end)), yStart: .value(title, domain.lowerBound), yEnd: .value(title, domain.upperBound))
                            .foregroundStyle(SnowTheme.C.liftHours)
                    }
                    ForEach(ticks, id: \.self) { RuleMark(y: .value(title, $0.value)).foregroundStyle(SnowTheme.C.hairline).lineStyle(StrokeStyle(lineWidth: 0.5)) }
                    ForEach(model.days.dropFirst()) { RuleMark(x: .value("Hour", Double($0.span.start))).foregroundStyle(SnowTheme.C.ink3.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 0.75)) }
                    marks()
                }
                .chartXScale(domain: 0...model.count, range: .plotDimension(padding: 0))
                .chartYScale(domain: domain, range: .plotDimension(padding: 0))
                .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
            }
            .frame(height: height)
        }
    }
}

private struct HourlyPanels: View {
    let model: HourlyChartModel
    var body: some View {
        VStack(spacing: SnowTheme.Space.m) {
            snow
            if let domain = model.levelDomain { level(domain) }
            temperature
            wind
        }
    }

    private var hours: [(offset: Int, element: HourForecast)] { Array(model.hours.enumerated()) }

    private var snow: some View {
        let top = model.snowTop
        func text(_ v: Double) -> String { v == 0 ? "0" : WebMath.fixed(v, 2).replacing(/\.?0+$/) { _ in "" } + "\"" }
        return HourlyPlot(model: model, title: model.hasRain ? "Snow and rain per hour" : "Snow per hour", note: model.hasRain ? "rain drawn as snow at 10:1" : nil,
                          height: 110, domain: 0...top, ticks: [0, top / 2, top].map { HourlyTick(value: $0, text: text($0)) }) {
            ForEach(hours, id: \.offset) { i, h in
                let kind = HourlyText.kind(h), inches = HourlyText.barInches(h)
                if inches >= 0.01 {
                    RectangleMark(xStart: .value("Hour", Double(i) + 0.08), xEnd: .value("Hour", Double(i) + 0.92), yStart: .value("Inches", 0), yEnd: .value("Inches", inches))
                        .foregroundStyle(kind == .rain || kind == .mix ? SnowTheme.C.rain : SnowTheme.C.typeMedium)
                }
            }
        }
        .overlay(alignment: .bottom) { mixStripes(top).frame(height: 110).padding(.leading, HourlyGutter.width) }
    }
    /// Snow-colored stripes over the rain color in mixed hours.
    private func mixStripes(_ top: Double) -> some View {
        Canvas { canvas, size in
            let step = size.width / CGFloat(max(1, model.hours.count))
            for (i, h) in model.hours.enumerated() where HourlyText.kind(h) == .mix {
                let tall = size.height * min(1, HourlyText.barInches(h) / top), bar = CGRect(x: step * (CGFloat(i) + 0.08), y: size.height - tall, width: step * 0.84, height: tall)
                canvas.drawLayer { layer in
                    layer.clip(to: Path(bar))
                    layer.fill(Hatch(period: 6, solid: 3).path(in: CGRect(origin: .zero, size: size)), with: .color(SnowTheme.C.typeMedium))
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func level(_ domain: ClosedRange<Double>) -> some View {
        let middle = (domain.lowerBound + domain.upperBound) / 2
        func text(_ ft: Double) -> String {
            let hundreds = WebMath.round(ft / 100)
            return hundreds >= 10 ? WebMath.fixed(hundreds / 10, 1).replacingOccurrences(of: ".0", with: "") + "k′" : "\(Int(hundreds * 100))′"
        }
        return HourlyPlot(model: model, title: "Snow level", note: "rain below, snow above · bold while falling", height: 84, domain: domain,
                          ticks: [domain.lowerBound, middle, domain.upperBound].map { HourlyTick(value: $0, text: text($0)) }) {
            ForEach(model.references) { r in
                RuleMark(y: .value("Feet", r.feet)).foregroundStyle(r.isChosen ? SnowTheme.C.ink2 : SnowTheme.C.ink3)
                    .lineStyle(StrokeStyle(lineWidth: r.isChosen ? 1 : 0.75, dash: r.isChosen ? [] : [4, 3]))
                    .annotation(position: r.name == "Mid" ? .overlay : r.name == "Base" ? .bottom : .top, alignment: r.name == "Mid" ? .trailing : .leading, spacing: 1) {
                        Text("\(r.name) \(ScoringEngine.levelLabel(r.feet))").font(.caption2.weight(r.isChosen ? .semibold : .regular)).foregroundStyle(r.isChosen ? SnowTheme.C.ink2 : SnowTheme.C.ink3)
                            .padding(.horizontal, 3).background(SnowTheme.C.surface.opacity(r.name == "Mid" ? 0.85 : 0), in: RoundedRectangle(cornerRadius: 3))
                            .padding(.leading, r.name == "Mid" ? 0 : 6)
                    }
            }
            ForEach(model.dryLevel) { p in
                LineMark(x: .value("Hour", p.x), y: .value("Feet", p.y), series: .value("Line", p.line)).foregroundStyle(SnowTheme.C.typeLight).lineStyle(StrokeStyle(lineWidth: 1))
            }
            ForEach(model.wetLevel) { p in
                LineMark(x: .value("Hour", p.x), y: .value("Feet", p.y), series: .value("Line", p.line)).foregroundStyle(SnowTheme.C.typeLight).lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private var temperature: some View {
        let domain = model.tempDomain, showsFreezing = domain.lowerBound < 32 && domain.upperBound > 32
        return HourlyPlot(model: model, title: "Temperature", note: nil, height: 96, domain: domain,
                          ticks: [domain.lowerBound, (domain.lowerBound + domain.upperBound) / 2, domain.upperBound].map { HourlyTick(value: $0, text: "\(DailyText.whole($0))°") }) {
            if showsFreezing {
                RuleMark(y: .value("Degrees", 32)).foregroundStyle(SnowTheme.C.cold).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .trailing, spacing: 1) { Text("32° freezing").font(.caption2).foregroundStyle(SnowTheme.C.cold).padding(.horizontal, 3) }
            }
            ForEach(hours, id: \.offset) { i, h in
                LineMark(x: .value("Hour", Double(i) + 0.5), y: .value("Degrees", h.tempF)).foregroundStyle(SnowTheme.C.temp).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private var wind: some View {
        let top = model.windTop
        return HourlyPlot(model: model, title: "Wind", note: "mph · solid = wind, dashed = gusts", height: 84, domain: 0...top,
                          ticks: [0, top / 2, top].map { HourlyTick(value: $0, text: "\(Int($0))") }) {
            if model.strongGusts {
                RuleMark(y: .value("mph", 40)).foregroundStyle(SnowTheme.C.warn.opacity(0.55)).lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, alignment: .leading, spacing: 1) { Text("40 mph, holds possible").font(.caption2).foregroundStyle(SnowTheme.C.warn).padding(.leading, 9) }
            }
            ForEach(hours, id: \.offset) { i, h in
                LineMark(x: .value("Hour", Double(i) + 0.5), y: .value("mph", h.gust), series: .value("Line", "Gusts")).foregroundStyle(SnowTheme.C.windLine).lineStyle(StrokeStyle(lineWidth: 1.25, dash: [3, 3]))
            }
            ForEach(hours, id: \.offset) { i, h in
                LineMark(x: .value("Hour", Double(i) + 0.5), y: .value("mph", h.wind), series: .value("Line", "Wind")).foregroundStyle(SnowTheme.C.windLine).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

// MARK: - Around the panels

private struct HourlyCursor: View {
    let index: Int, count: Int
    var body: some View {
        GeometryReader { geo in
            let plot = geo.size.width - HourlyGutter.width
            Rectangle().fill(SnowTheme.C.ink).frame(width: 1.5, height: geo.size.height)
                .position(x: HourlyGutter.width + plot * (CGFloat(index) + 0.5) / CGFloat(max(1, count)), y: geo.size.height / 2)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// "Tomorrow 12/24" over that day's snow. Narrow slices get a shorter name, slivers none.
private struct HourlyDayHeaders: View {
    let model: HourlyChartModel
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 32
    var body: some View {
        GeometryReader { geo in
            let step = (geo.size.width - HourlyGutter.width) / CGFloat(max(1, model.hours.count))
            ForEach(model.days) { day in
                let width = step * CGFloat(day.span.end - day.span.start), wide = width >= 84
                if width >= 28 {
                    VStack(spacing: 0) {
                        Text(wide ? DailyText.long(day.date, today: model.today) : DailyText.short(day.date, today: model.today)).fontWeight(.semibold).foregroundStyle(SnowTheme.C.ink)
                        Text(day.snow >= 0.1 ? Format.inches(day.snow) : wide ? "no snow" : "0\"").monospacedDigit().fontWeight(SnowTheme.isPowder(day.snow) ? .bold : .regular)
                            .foregroundStyle(day.snow >= 0.1 ? SnowTheme.C.amountText(day.snow) : SnowTheme.C.ink3)
                    }
                    .font(SnowTheme.F.caption).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: width - 4, height: geo.size.height)
                    .position(x: HourlyGutter.width + step * CGFloat(day.span.start) + width / 2, y: geo.size.height / 2)
                }
            }
        }
        .frame(height: height)
    }
}

private struct HourlyTimeAxis: View {
    let model: HourlyChartModel
    @ScaledMetric(relativeTo: .caption2) private var labelWidth: CGFloat = 24
    @ScaledMetric(relativeTo: .caption2) private var height: CGFloat = 20
    var body: some View {
        GeometryReader { geo in
            let step = (geo.size.width - HourlyGutter.width) / CGFloat(max(1, model.hours.count)), every = step * 6 >= labelWidth ? 6 : 12
            ForEach(Array(model.hours.enumerated()).filter { $0.element.hour % 6 == 0 }, id: \.offset) { i, h in
                let x = HourlyGutter.width + step * (CGFloat(i) + 0.5)
                Rectangle().fill(SnowTheme.C.ink3).frame(width: 0.75, height: 4).position(x: x, y: 2)
                if h.hour % every == 0 {
                    Text("\(h.hour % 12 == 0 ? 12 : h.hour % 12)\(h.hour < 12 ? "a" : "p")").font(.caption2).foregroundStyle(SnowTheme.C.ink3).fixedSize()
                        .position(x: x, y: geo.size.height / 2 + 3)
                }
            }
        }
        .frame(height: height)
    }
}

struct HourlyLegendItem<Swatch: View>: View {
    let text: String
    @ViewBuilder var swatch: () -> Swatch
    var body: some View {
        HStack(spacing: 5) {
            swatch().frame(width: 12, height: 12).clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            Text(text).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2)
        }
    }
}

private struct HourlyLegend: View {
    let model: HourlyChartModel
    var body: some View {
        FlowLayout(spacing: 10) {
            HourlyLegendItem(text: "Snow") { SnowTheme.C.typeMedium }
            if model.hasRain {
                HourlyLegendItem(text: "Mix") { ZStack { SnowTheme.C.rain; Hatch(period: 6, solid: 3).fill(SnowTheme.C.typeMedium).clipped() } }
                HourlyLegendItem(text: "Rain") { SnowTheme.C.rain }
            }
            if model.levelDomain != nil { line("Snow level", SnowTheme.C.typeLight) }
            line("Temperature", SnowTheme.C.temp)
            line("Wind", SnowTheme.C.windLine)
            line("Gusts", SnowTheme.C.windLine, dash: [3, 2])
            HourlyLegendItem(text: "Lifts open (9 am–4 pm)") { SnowTheme.C.liftHours }
        }
        .accessibilityHidden(true)
    }
    private func line(_ text: String, _ color: Color, dash: [CGFloat] = []) -> some View {
        HourlyLegendItem(text: text) {
            Path { $0.move(to: CGPoint(x: 0, y: 6)); $0.addLine(to: CGPoint(x: 12, y: 6)) }.stroke(color, style: StrokeStyle(lineWidth: 2, dash: dash))
        }
    }
}

private struct HourlyDescriptor: AXChartDescriptorRepresentable {
    let model: HourlyChartModel
    func makeChartDescriptor() -> AXChartDescriptor {
        let hours = model.hours, names = hours.map { "\(Format.weekday($0.date)) \(Format.hour($0.time))" }
        func axis(_ title: String, _ range: ClosedRange<Double>, _ say: @escaping (Double) -> String) -> AXNumericDataAxisDescriptor {
            AXNumericDataAxisDescriptor(title: title, range: range, gridlinePositions: [], valueDescriptionProvider: say)
        }
        return AXChartDescriptor(
            title: "Hour by hour", summary: nil,
            xAxis: AXCategoricalDataAxisDescriptor(title: "Hour", categoryOrder: names),
            yAxis: axis("Inches of snow an hour", 0...max(0.1, model.snowTop)) { WebMath.fixed($0, 2) + " inches" },
            additionalAxes: [axis("Temperature", model.tempDomain) { "\(DailyText.whole($0)) degrees" }, axis("Wind", 0...model.windTop) { "\(DailyText.whole($0)) miles per hour" },
                             axis("Gusts", 0...model.windTop) { "\(DailyText.whole($0)) miles per hour" }],
            series: [AXDataSeriesDescriptor(name: "Hours", isContinuous: false, dataPoints: zip(names, hours).map { name, h in
                AXDataPoint(x: name, y: h.snow, additionalValues: [.number(h.tempF), .number(h.wind), .number(h.gust)], label: HourlyText.precipitation(h).spoken)
            })])
    }
}
