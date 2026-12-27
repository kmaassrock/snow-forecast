import Charts
import SwiftUI

/// Snow before lifts open and while they run, 15 days fitted to the card (02 §4.3).
struct DailyLiftHoursChart: View {
    let context: MountainContext
    let rangePending: Bool
    let open: (DayKey) -> Void
    @State private var picked: Double?                           // position in `days`
    @State private var plotWidth: CGFloat = 277
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let gutter: CGFloat = 34, plotHeight: CGFloat = 220
    /// From the eighth day the forecast is much less sure.
    private static let far = 7

    var body: some View {
        let days = Array(context.upcoming.prefix(15))
        if !days.isEmpty {
            let index = min(days.count - 1, max(0, Int(picked ?? 0)))
            Card(title: "Before & during lift hours", hint: "Tap or slide across the bars") {
                VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
                    readout(days[index])
                    VStack(spacing: SnowTheme.Space.xs) {
                        plot(days, selected: index)
                        labels(days)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Snow before and during lift hours, chart")
                    .accessibilityValue(spoken(days[index]))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: picked = Double(min(days.count - 1, index + 1))
                        case .decrement: picked = Double(max(0, index - 1))
                        @unknown default: break
                        }
                    }
                    .accessibilityChartDescriptor(DailyLiftHoursDescriptor(days: days))
                    legend
                    if rangePending { note("Likely range loading…") } else if !context.forecast.hasEnsemble { note("Likely range unavailable right now.") }
                }
            }
        }
    }

    // MARK: Readout

    private func readout(_ d: DayForecast) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrubReadout(lead: Format.dayAndDate(d.date), detail: "\(Format.inches(d.snow)) total" + (likely(d).map { " · likely \($0)" } ?? "")) { open(d.date) }
            Text("\(Format.inches(d.overnight)) before lifts, \(Format.inches(d.lifts)) while open" + (ScoringEngine.todaySplit(d, context).map { " · \(Format.inches($0.fell)) already fell" } ?? ""))
                .font(SnowTheme.F.label).monospacedDigit().foregroundStyle(SnowTheme.C.ink2)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1, reservesSpace: true).minimumScaleFactor(0.75)
                .accessibilityHidden(true)                       // the chart's own value says it
        }
    }
    private func likely(_ d: DayForecast) -> String? { band(d).map { Format.range($0) } }
    private func band(_ d: DayForecast) -> SnowRange? { d.range.flatMap { $0.hi - $0.lo > 0.1 && d.snow >= 0.1 ? $0 : nil } }
    private func spoken(_ d: DayForecast) -> String {
        "\(DailyText.spokenDay(d.date, today: context.forecast.todayStr)). \(DailySpoken.amount(d, context)). "
            + "\(Format.spokenInches(d.overnight)) before lifts open, \(Format.spokenInches(d.lifts)) while open" + (likely(d).map { ". Likely \($0.spoken)" } ?? "")
    }

    // MARK: Plot

    private func plot(_ days: [DayForecast], selected: Int) -> some View {
        let biggest = days.map(\.snow).max() ?? 0, top = max(7.5, biggest * 1.3), step = Self.step(top)
        let lines = Array(stride(from: step, through: top, by: step)), bar = min(30, plotWidth / CGFloat(days.count) * 0.58)
        let gap = 1.5 * top / Self.plotHeight, end = Double(days.count) - 0.5
        return HStack(spacing: 0) {
            HourlyGutter(ticks: ([0] + lines.filter { $0 != SnowTheme.Stake.powder } + [SnowTheme.Stake.powder]).map { HourlyTick(value: $0, text: $0 == 0 ? "0" : "\(Int($0))\"") }, domain: 0...top)
            Chart {
                RectangleMark(xStart: .value("Day", Double(selected) - 0.5), xEnd: .value("Day", Double(selected) + 0.5), yStart: .value("Snow", 0), yEnd: .value("Snow", top))
                    .foregroundStyle(SnowTheme.C.surface2)
                ForEach(lines, id: \.self) { RuleMark(y: .value("Snow", $0)).foregroundStyle(SnowTheme.C.hairline).lineStyle(StrokeStyle(lineWidth: 0.5)) }
                RuleMark(y: .value("Snow", SnowTheme.Stake.powder)).foregroundStyle(SnowTheme.C.ink3.opacity(0.8)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                ForEach(Array(days.enumerated()), id: \.element.id) { i, d in
                    let x = Double(i), opacity = i >= Self.far ? 0.6 : 1
                    if let r = band(d) {
                        BarMark(x: .value("Day", x), yStart: .value("Low", r.lo), yEnd: .value("High", r.hi), width: .fixed(bar + 6))
                            .cornerRadius((bar + 6) / 2).foregroundStyle(SnowTheme.C.accent.opacity(0.14))
                    }
                    if d.snow >= 0.05 {
                        let both = d.overnight >= 0.05 && d.lifts >= 0.05
                        if d.overnight >= 0.05 {
                            BarMark(x: .value("Day", x), yStart: .value("Snow", 0), yEnd: .value("Snow", d.overnight), width: .fixed(bar))
                                .clipShape(Self.top(both ? 0 : 3)).foregroundStyle(SnowTheme.C.beforeLifts).opacity(opacity)
                        }
                        if d.lifts >= 0.05 {
                            BarMark(x: .value("Day", x), yStart: .value("Snow", both ? min(d.overnight + gap, d.snow - gap / 3) : 0), yEnd: .value("Snow", d.snow), width: .fixed(bar))
                                .clipShape(Self.top(3)).foregroundStyle(SnowTheme.C.whileOpen).opacity(opacity)
                        }
                    }
                }
                if days.count > Self.far {
                    RuleMark(x: .value("Day", Double(Self.far) - 0.5)).foregroundStyle(SnowTheme.C.ink3).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                RuleMark(y: .value("Snow", 0)).foregroundStyle(SnowTheme.C.ink3).lineStyle(StrokeStyle(lineWidth: 1))
            }
            .chartXScale(domain: -0.5...end, range: .plotDimension(padding: 0))
            .chartYScale(domain: 0...top, range: .plotDimension(padding: 0))
            .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
            .chartPlotStyle { $0.clipped() }                     // a tall likely range is cut off at the top
            .overlay { marks(days, top: top, bar: bar) }
            .chartScrub($picked) { x in Double(min(days.count - 1, max(0, Int(x.rounded())))) }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { plotWidth = $0 }
        }
        .frame(height: Self.plotHeight)
    }
    private static func top(_ radius: CGFloat) -> UnevenRoundedRectangle { UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous) }

    /// Values over the bars, stripes on what already fell, and the "Less certain" label. The plot fills its frame, so positions are plain fractions of it.
    private func marks(_ days: [DayForecast], top: Double, bar: CGFloat) -> some View {
        GeometryReader { geo in
            let size = geo.size, column = size.width / CGFloat(days.count)
            let y: (Double) -> CGFloat = { size.height * (1 - min($0, top) / top) }
            ForEach(Array(days.enumerated()), id: \.element.id) { i, d in
                let x = column * (CGFloat(i) + 0.5), split = ScoringEngine.todaySplit(d, context)
                if let split {
                    let tall = size.height - y(split.fell)
                    Hatch(period: 5, solid: 2).fill(SnowTheme.C.surface).frame(width: bar, height: tall).clipped().position(x: x, y: size.height - tall / 2)
                }
                let ahead = split?.ahead ?? d.snow
                if ahead >= (split == nil ? 0.95 : 0.5) {
                    Text((split == nil ? "" : "+") + Format.inches(ahead))
                        .font(.caption2.weight(SnowTheme.isPowder(ahead) ? .heavy : .semibold)).monospacedDigit()
                        .foregroundStyle(SnowTheme.C.amountText(ahead)).fixedSize().position(x: x, y: y(d.snow) - 9)
                }
            }
            if days.count > Self.far {
                Text("Less certain").font(.caption2).foregroundStyle(SnowTheme.C.ink3).fixedSize()
                    .padding(.leading, column * CGFloat(Self.far) + 5).padding(.top, 2)
            }
        }
        .allowsHitTesting(false)
    }

    private func labels(_ days: [DayForecast]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(days) { d in
                let weekend = DailyText.isWeekend(d.date), isToday = d.date == context.forecast.todayStr
                VStack(spacing: 1) {
                    Text(String(Format.weekday(d.date).prefix(weekend ? 2 : 1))).fontWeight(weekend ? .bold : .medium).foregroundStyle(weekend ? SnowTheme.C.ink : SnowTheme.C.ink2)
                    Text("\(Int(d.date.suffix(2)) ?? 0)").monospacedDigit().fontWeight(isToday ? .bold : .regular)
                        .foregroundStyle(isToday ? SnowTheme.C.onAccent : SnowTheme.C.ink3)
                        .padding(.horizontal, isToday ? 2 : 0).background { if isToday { Capsule().fill(SnowTheme.C.accent) } }
                }
                .font(.caption2).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
            }
        }
        .padding(.leading, Self.gutter)
    }

    private var legend: some View {
        FlowLayout(spacing: SnowTheme.Space.m) {
            HourlyLegendItem(text: "Before lifts open (4 pm–9 am)") { SnowTheme.C.beforeLifts }
            HourlyLegendItem(text: "While open (9 am–4 pm)") { SnowTheme.C.whileOpen }
            HourlyLegendItem(text: "Likely range") { SnowTheme.C.accent.opacity(0.2) }
            if let today = context.upcoming.first, ScoringEngine.todaySplit(today, context) != nil {
                HourlyLegendItem(text: "Already fell") { Hatch(period: 5, solid: 3).fill(SnowTheme.C.beforeLifts).clipped() }
            }
        }
        .accessibilityHidden(true)
    }
    private func note(_ text: String) -> some View { Text(text).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3) }

    /// niceStep: a round step with at most 6 lines.
    private static func step(_ top: Double) -> Double { [1, 2, 3, 4, 6, 12, 24, 36, 48, 60, 120, 240].first { top / $0 <= 6 } ?? (top / 6).rounded(.up) }
}

private struct DailyLiftHoursDescriptor: AXChartDescriptorRepresentable {
    let days: [DayForecast]
    func makeChartDescriptor() -> AXChartDescriptor {
        let names = days.map { Format.fullDay($0.date) }
        func series(_ name: String, _ value: (DayForecast) -> Double) -> AXDataSeriesDescriptor {
            AXDataSeriesDescriptor(name: name, isContinuous: false, dataPoints: zip(names, days).map { AXDataPoint(x: $0, y: value($1)) })
        }
        return AXChartDescriptor(
            title: "Snow before and during lift hours", summary: nil,
            xAxis: AXCategoricalDataAxisDescriptor(title: "Day", categoryOrder: names),
            yAxis: AXNumericDataAxisDescriptor(title: "Inches of snow", range: 0...max(6, days.map(\.snow).max() ?? 0), gridlinePositions: [6]) { Format.spokenInches($0) },
            additionalAxes: [], series: [series("Before lifts open", \.overnight), series("While lifts open", \.lifts)])
    }
}
