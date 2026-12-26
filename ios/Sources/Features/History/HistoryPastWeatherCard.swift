import Charts
import SwiftUI

/// Freeze-thaw, rain and snow hour by hour (app.js showPastWeather). One request, made when the card is first opened.
struct HistoryPastWeatherCard: View {
    let resort: Resort, elevation: Elevation
    @Environment(AppEnvironment.self) private var env
    @State private var loaded: Loaded?
    @State private var attempt = 0

    private struct Loaded { let elevation: Elevation, data: HistoryPastWeather?, error: String? }

    var body: some View {
        DisclosureCard(title: "Last 15 days of weather", hint: "Freeze-thaw, rain and snow, hour by hour") {
            VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
                if let loaded, loaded.elevation == elevation, let error = loaded.error {
                    ModelsRetry(text: error) { attempt += 1 }
                } else if let loaded, let data = loaded.data {
                    HistoryPastWeatherView(data: data, elevation: Format.feet(meters: resort.elevations[loaded.elevation]))
                        .opacity(loaded.elevation == elevation ? 1 : 0.6)
                } else {
                    ModelsHint("Loading the last 15 days…").frame(minHeight: 480, alignment: .top)
                }
            }
            .task(id: "\(elevation)-\(attempt)") { await load(elevation) }      // built only while open, so a closed card asks for nothing
        }
    }

    private func load(_ wanted: Elevation) async {
        if loaded?.elevation == wanted {
            if loaded?.data != nil, attempt == 0 { return }
            if loaded?.error != nil { loaded = nil }
        }
        do {
            let raw = try await env.services.forecasts.pastWeather(resort, wanted)
            guard !Task.isCancelled else { return }
            let hours = HistoryAnalyzer.pastHours(raw, nowKey: WebMath.nowLocalHour(resort.tz, now: .now))
            loaded = Loaded(elevation: wanted, data: HistoryPastWeather(hours), error: hours.count < 48 ? "The weather service sent too little data for this spot." : nil)
        } catch {
            guard !Task.isCancelled else { return }
            loaded = Loaded(elevation: wanted, data: nil, error: "Couldn't load the last 15 days. \(error as? ServiceError == .offline ? "Check your connection and try again." : "The weather service may be busy.")")
        }
    }
}

/// The hours, and what they add up to (pastWxHTML).
struct HistoryPastWeather: Equatable {
    struct Tile: Equatable, Identifiable { let id: String, value: String, source: String }
    struct Shade: Equatable, Identifiable { let from: Double, to: Double; var id: Double { from } }
    static let wetMm = 0.1                                       // an hour counts as rainy or snowy from this much water
    let hours: [PastWeatherHour], tiles: [Tile], sentence: String, thaws: [Shade]

    /// Nil with less than 2 days of hours.
    init?(_ hours: [PastWeatherHour]) {
        guard hours.count >= 48 else { return nil }
        let thaws = HistoryAnalyzer.thaws(hours), cycles = thaws.filter { $0.to != nil }.count, above = hours.filter { $0.tempF > 32 }.count
        let rain = SnowMath.sum(hours, \.rainIn), snow = SnowMath.sum(hours, \.snowIn), warmest = hours.map(\.tempF).max() ?? 0
        func count(_ n: Int, _ kind: String) -> String { n > 0 ? "in \(n) hour\(n == 1 ? "" : "s")" : "no \(kind) hours" }
        func degrees(_ f: Double) -> String { "\(Int(WebMath.round(f)))°F" }
        tiles = [
            Tile(id: "Freeze-thaw cycles", value: "\(cycles)", source: "thawed, then refroze"),
            Tile(id: "Hours above 32°F", value: "\(above)", source: "warmest \(degrees(warmest))"),
            Tile(id: "Rain", value: rain < 0.005 ? "None" : "\(WebMath.fixed(rain, rain < 0.1 ? 2 : 1))\"", source: count(hours.filter { $0.rainMm >= Self.wetMm }.count, "rainy")),
            Tile(id: "Snow", value: Format.inches(snow), source: count(hours.filter { $0.sweMm >= Self.wetMm }.count, "snowy")),
        ]
        if let last = thaws.last {
            if let end = last.to {
                let since = SnowMath.sum(hours.filter { $0.time >= end.time }, \.snowIn)
                sentence = "Last thaw: \(last.startedEarlier ? "from before " : "")\(Self.when(last.from)) to \(end.date == last.from.date ? Format.hour(end.time) : Self.when(end)), high \(degrees(last.peakF)). "
                    + (since >= 0.5 ? "About \(Format.inches(since)) of snow has fallen since it refroze." : "Little or no snow since it refroze, so slopes that softened have likely set up firm or crusty.")
            } else if last.startedEarlier, thaws.count == 1 {
                sentence = "Above freezing the whole 15 days (high \(degrees(last.peakF)))."
            } else {
                sentence = "Above freezing now, since \(Self.when(last.from)) (high so far \(degrees(last.peakF)))."
            }
        } else {
            sentence = above > 0 ? "The air only just touched 32°F, never a real thaw." : "The air stayed below freezing the whole time. Sun can still soften and crust south-facing slopes."
        }
        let place = Dictionary(hours.enumerated().map { ($1.time, Double($0)) }, uniquingKeysWith: { a, _ in a })
        self.thaws = thaws.compactMap { t in place[t.from.time].map { Shade(from: $0, to: t.to.flatMap { place[$0.time] } ?? Double(hours.count)) } }
        self.hours = hours
    }
    /// "Fri, Dec 26, 6 AM"
    static func when(_ h: PastWeatherHour) -> String { "\(Format.weekday(h.date)), \(Format.shortDate(h.date)), \(Format.hour(h.time))" }
}

private struct HistoryPastWeatherView: View {
    let data: HistoryPastWeather, elevation: String

    var body: some View {
        ModelsHint("Model estimates for \(elevation), \(HistoryPastWeather.when(data.hours[0])) to now. Not measured: the station's measured snow is in Snowfall history above.")
        StatGrid { ForEach(data.tiles) { StatTile(value: $0.value, label: $0.id, source: $0.source) } }
        Text(data.sentence).font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink).fixedSize(horizontal: false, vertical: true).accessibilityLabel(data.sentence.spoken)
        HistoryPastWeatherChart(data: data)
        SourceNote(text: "A thaw counts once the air reaches 33°F and ends when it drops back to 31°F, so temperatures hovering at 32° don't count as many cycles. Snow is the model's snow water turned into inches with the same temperature-based ratio as the forecast, without the station tuning. Data: the European model (ECMWF), from Open-Meteo.")
    }
}

/// Temperature above, each hour's rain and snow water below. One scrolling chart, so both always show the same hours;
/// its y scale is points from the bottom, with the two panels at fixed heights.
struct HistoryPastWeatherChart: View {
    let data: HistoryPastWeather
    private let barHeight = 40.0, gap = 26.0, lineHeight = 130.0
    private let low: Double, high: Double, step: Double, wettest: Double
    @State private var x: Double?

    init(data: HistoryPastWeather) {
        self.data = data
        let temps = data.hours.map(\.tempF)
        low = min(20, ((temps.min() ?? 20) / 10).rounded(.down) * 10); high = max(40, ((temps.max() ?? 40) / 10).rounded(.up) * 10)
        step = high - low > 50 ? 20 : 10
        wettest = max(1, data.hours.map { $0.sweMm + $0.rainMm }.max() ?? 1)
    }

    private var count: Double { Double(data.hours.count) }
    private var index: Int { min(max(0, x.map { Int($0.rounded(.down)) } ?? data.hours.count - 1), data.hours.count - 1) }
    private var top: Double { barHeight + gap + lineHeight }
    private func y(_ f: Double) -> Double { barHeight + gap + lineHeight * (f - low) / (high - low) }
    private func bar(_ mm: Double) -> Double { mm < HistoryPastWeather.wetMm ? 0 : max(1.5, barHeight * mm / wettest) }

    var body: some View {
        let h = data.hours[index], detail = detail(h)
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            ScrubReadout(lead: HistoryPastWeather.when(h), detail: detail)
            chart.frame(height: top + 22)                        // 22: the dates
                .modelsChartAccessibility("Temperature, rain and snow for each hour of the last 15 days", value: "\(HistoryPastWeather.when(h)). \(detail)", graph: graph) { by in
                    x = Double(min(max(0, index + by * 3), data.hours.count - 1)) + 0.5
                }
            FlowLayout(spacing: SnowTheme.Space.m) {
                ModelsKey(mark: .line(SnowTheme.C.temp, StrokeStyle(lineWidth: 2, lineCap: .round)), label: "Temperature")
                ModelsKey(mark: .box(SnowTheme.C.thaw), label: "Above freezing")
                ModelsKey(mark: .box(SnowTheme.C.typeMedium), label: "Snow")
                ModelsKey(mark: .box(SnowTheme.C.rain), label: "Rain")
            }
            Text("Swipe for older days, tap for an hour. Bar height is water, so rain and snow compare fairly.").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                .accessibilityHidden(true)
        }
        .onChange(of: data) { x = nil }
    }

    private var chart: some View {
        Chart {
            ForEach(data.thaws) { t in
                RectangleMark(xStart: .value("From", t.from), xEnd: .value("To", t.to), yStart: .value("Low", y(low)), yEnd: .value("High", y(high))).foregroundStyle(SnowTheme.C.thaw)
            }
            RuleMark(y: .value("Freezing", y(32))).foregroundStyle(SnowTheme.C.cold).lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .annotation(position: .top, alignment: .trailing, spacing: 1) { Text("32° freezing").font(.caption2.weight(.medium)).foregroundStyle(SnowTheme.C.cold) }
            ForEach(Array(data.hours.enumerated()), id: \.offset) { i, h in
                let snow = bar(h.sweMm), rain = bar(h.rainMm), at = Double(i)
                if snow > 0 {
                    RectangleMark(xStart: .value("From", at), xEnd: .value("To", at + 1), yStart: .value("Low", 0), yEnd: .value("High", snow)).foregroundStyle(SnowTheme.C.typeMedium)
                }
                if rain > 0 {
                    RectangleMark(xStart: .value("From", at), xEnd: .value("To", at + 1), yStart: .value("Low", snow), yEnd: .value("High", snow + rain)).foregroundStyle(SnowTheme.C.rain)
                }
                LineMark(x: .value("Hour", at + 0.5), y: .value("Temperature", y(h.tempF))).foregroundStyle(SnowTheme.C.temp).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if x != nil { RuleMark(x: .value("Hour", Double(index) + 0.5)).foregroundStyle(SnowTheme.C.ink3).lineStyle(StrokeStyle(lineWidth: 1)) }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: 0...count).chartYScale(domain: 0...top)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0]) { _ in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(SnowTheme.C.hairline) }
            let ticks = ModelsAxis.ticks(low, high, step)
            ModelsAxis.leading(ticks.map(y)) { at in "\(Int(ticks.min { abs(y($0) - at) < abs(y($1) - at) } ?? 0))°" }
        }
        .chartXAxis {
            let starts = data.hours.indices.filter { data.hours[$0].hour == 0 }
            AxisMarks(values: starts.map(Double.init)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(SnowTheme.C.hairline)
                if starts.indices.contains(v.index), data.hours.count - starts[v.index] >= 15 {     // a day just begun has no room for its name
                    let day = data.hours[starts[v.index]].date
                    AxisValueLabel(anchor: .topLeading, horizontalSpacing: 3) {
                        Text("\(Format.weekday(day)) \(Int(day.suffix(2)) ?? 0)").font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                    }
                }
            }
        }
        // A drag scrolls here, so a tap picks the hour. chartGesture leaves the scrolling alone, where an overlay would swallow it.
        .chartScrollableAxes(.horizontal)
        .chartXVisibleDomain(length: min(96, count))
        .chartScrollPosition(initialX: max(0, count - 96))
        .chartXSelection(value: $x)
        .chartGesture { proxy in SpatialTapGesture().onEnded { proxy.selectXValue(at: $0.location.x) } }
        .sensoryFeedback(.selection, trigger: index)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func detail(_ h: PastWeatherHour) -> String {
        let wet = [h.sweMm >= HistoryPastWeather.wetMm ? "snow \(WebMath.fixed(h.snowIn, 1))\"" : nil, h.rainMm >= HistoryPastWeather.wetMm ? "rain \(WebMath.fixed(h.rainIn, 2))\"" : nil].compactMap { $0 }
        return (["\(Int(WebMath.round(h.tempF)))°F"] + (wet.isEmpty ? [h.tempF > 32 ? "above freezing, dry" : "dry"] : wet)).joined(separator: " · ")
    }
    private var graph: ModelsAudioGraph {
        ModelsAudioGraph(title: "Last 15 days", unit: "degrees", x: data.hours.map(HistoryPastWeather.when), series: [.init(name: "Temperature", values: data.hours.map(\.tempF))])
    }
}
