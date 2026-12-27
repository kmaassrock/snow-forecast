import Charts
import SwiftUI

extension RangeKind {
    var modelsTitle: String { switch self { case .snow: "Snow"; case .temp: "Temp"; case .wind: "Wind"; case .gust: "Gusts"; case .snowLevel: "Snow level" } }
    var modelsHint: String {
        switch self {
        case .snow: "Running snow total by model. Shaded is the likely range."
        case .temp: "Temperature by model, every 3 hours. Thick line is the blend, dashed is 32°F."
        case .wind: "Average wind by model, every 3 hours, in mph. Thick line is the blend."
        case .gust: "Strongest gust by model in each 3 hours, in mph. Thick line is the blend."
        case .snowLevel: "Snow level by model, every 3 hours: rain below the line, snow above. Dashed is base and summit."
        }
    }
    /// fmtKind: 7" · 18° · 41 mph · 9.5k′
    func modelsValue(_ v: Double) -> String {
        switch self {
        case .snow: Format.inches(v)
        case .temp: "\(Int(WebMath.round(v)))°"
        case .wind, .gust: "\(Int(WebMath.round(v))) mph"
        case .snowLevel: Self.modelsFeet(v)
        }
    }
    /// fmtFt: 800′ · 9.5k′ · 10k′
    static func modelsFeet(_ ft: Double) -> String {
        let hundreds = Int(WebMath.round(ft / 100))
        return hundreds < 10 ? "\(hundreds * 100)′" : "\(hundreds / 10)\(hundreds % 10 == 0 ? "" : ".\(hundreds % 10)")k′"
    }
}

/// One measure, ready to draw. Points sit at 0, 1, 2… across: ski days for snow, 3-hour steps for the rest.
struct ModelsRangeData: Equatable {
    struct Line: Equatable, Identifiable { let model: ModelID?, values: [Double?], label: String, total: Double; var id: String { model?.rawValue ?? "blend" }; var name: String { model?.name ?? "Blend" } }
    struct Reference: Equatable, Identifiable { let id: String, value: Double, isChosen: Bool }
    struct Tick: Equatable, Identifiable { let x: Double, label: String; var id: Double { x } }
    let kind: RangeKind, times: [HourKey], today: DayKey, lines: [Line], band: [[Double]], references: [Reference]   // band: [x, lo, hi]
    let ticks: [Tick], midnights: [Double], low: Double, high: Double, step: Double

    var blend: Line? { lines.first { $0.model == nil } }
    var models: [Line] { lines.filter { $0.model != nil } }
    var domain: ClosedRange<Double> { -0.5...(Double(times.count) - 0.5) }

    /// A forecast saved on the phone has no per-model weather.
    static func hasDetail(_ c: MountainContext, _ kind: RangeKind) -> Bool {
        kind == .snow || c.upcoming.prefix(15).contains { $0.hours.contains { !$0.perWeather.isEmpty } }
    }

    init?(_ c: MountainContext, _ kind: RangeKind) {
        let points = ModelTables.range(c, kind)
        guard points.count > 1 || (kind == .snow && !points.isEmpty) else { return nil }
        let today = c.forecast.todayStr
        func line(_ model: ModelID?, _ values: [Double?]) -> Line? {
            let known = values.compactMap { $0 }
            guard let low = known.min(), let high = known.max(), let last = known.last else { return nil }
            let from = kind.modelsValue(low), to = kind.modelsValue(high), label: String
            switch kind {
            case .snow: label = kind.modelsValue(last)
            case .wind, .gust: label = "peak \(to)"
            case .temp, .snowLevel: label = from == to ? from : "\(from) to \(to)"
            }
            return Line(model: model, values: values, label: label, total: last)
        }
        var lines = [line(nil, points.map(\.blend))].compactMap { $0 } + ModelID.allCases.compactMap { m in line(m, points.map { $0.perModel[m] }) }
        if kind == .snow { lines = SnowMath.sorted(lines) { SnowMath.descending($0.total, $1.total) } }   // biggest total first
        let all = lines.flatMap { $0.values.compactMap { $0 } } + points.compactMap(\.hi)
        let e = c.resort.elevations, chosen = c.forecast.elevation

        var low = 0.0, high: Double, step: Double
        switch kind {
        case .snow:
            high = max(4, all.max() ?? 0); step = ModelTables.niceStep(high)
        case .temp:
            low = min(32, all.min() ?? 32); high = max(32, all.max() ?? 32); step = high - low > 60 ? 20 : 10
        case .wind, .gust:
            high = max(10, all.max() ?? 0); step = [5, 10, 20, 25, 50].first { high / $0 <= 5 } ?? 50
        case .snowLevel:
            low = max(0, min(SnowMath.mToFt(e.base), all.min() ?? .infinity)); high = max(SnowMath.mToFt(e.summit), all.max() ?? 0)
            step = [500, 1000, 2000, 2500, 5000].first { (high - low) / $0 <= 6 } ?? 5000
        }
        low = (low / step).rounded(.down) * step
        high = (high / step).rounded(.up) * step
        if high == low { high = low + step }

        let days = points.map { String($0.time.prefix(10)) }
        var ticks: [Tick] = [], midnights: [Double] = []
        if kind == .snow {
            ticks = days.indices.filter { $0 % 2 == 0 }.map { Tick(x: Double($0), label: ModelsText.dayShort(days[$0], today: today)) }
        } else {
            let starts = days.indices.filter { $0 == 0 || days[$0] != days[$0 - 1] }
            midnights = starts.dropFirst().map { Double($0) - 0.5 }
            for (n, a) in starts.enumerated() where n % 2 == 0 {     // every other day's name fits a phone
                let b = (n + 1 < starts.count ? starts[n + 1] : days.count) - 1
                if b - a >= 3 { ticks.append(Tick(x: Double(a + b) / 2, label: ModelsText.dayShort(days[a], today: today))) }
            }
        }
        var references: [Reference] = []
        if kind == .temp { references = [Reference(id: "32°", value: 32, isChosen: false)] }
        if kind == .snowLevel {
            for (name, level) in [("Base", Elevation.base), ("Mid", .mid), ("Summit", .summit)] where level != .mid || chosen == .mid {
                let ft = SnowMath.mToFt(e[level])
                references.append(Reference(id: "\(name) \(WebMath.grouped(WebMath.round(ft / 100) * 100))′", value: ft, isChosen: level == chosen))
            }
        }
        self.kind = kind; self.today = today; self.lines = lines; self.references = references; self.ticks = ticks; self.midnights = midnights
        self.low = low; self.high = high; self.step = step
        times = points.map(\.time)
        band = points.enumerated().compactMap { i, p in p.lo.flatMap { lo in p.hi.map { [Double(i), lo, $0] } } }
    }
}

struct ModelsRangeCard: View {
    let context: MountainContext
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let kind = env.settings.rangeKind
        Card(title: "Forecast range", hint: kind.modelsHint) {
            picker(kind)
            if !ModelsRangeData.hasDetail(context, kind) {
                VStack(spacing: SnowTheme.Space.s) {
                    if env.mountain.isRefreshing {
                        ProgressView()
                        Text("Loading model details…")
                    } else {
                        Text("Model details come with a fresh forecast. Tap refresh to load them.").multilineTextAlignment(.center)
                        Button("Refresh", systemImage: "arrow.clockwise") { env.mountain.refresh(.force) }
                            .font(.subheadline.weight(.semibold)).buttonStyle(.borderless).frame(minHeight: SnowTheme.minTarget)
                    }
                }
                .font(SnowTheme.F.body).foregroundStyle(SnowTheme.C.ink2)
                .frame(maxWidth: .infinity, minHeight: 240)
            } else if let data = ModelsRangeData(context, kind) {
                if kind == .snow, env.mountain.rangePending { ModelsHint("Likely range loading…") }
                ModelsRangeChart(data: data).id(kind)            // a new measure starts with nothing picked
            } else {
                ModelsHint("No forecast hours to draw yet.")
            }
        }
    }
    private func picker(_ kind: RangeKind) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SnowTheme.Space.s) {
                ForEach(RangeKind.allCases, id: \.self) { k in FilterChip(title: k.modelsTitle, isOn: k == kind) { env.settings.rangeKind = k } }
            }
        }
        .contentMargins(.horizontal, SnowTheme.Space.l, for: .scrollContent)
        .padding(.horizontal, -SnowTheme.Space.l)
        .accessibilityElement(children: .contain).accessibilityLabel("Chart shows")
        .sensoryFeedback(.selection, trigger: kind)
    }
}

struct ModelsRangeChart: View {
    let data: ModelsRangeData
    @State private var x: Double?
    @State private var isolated: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var index: Int { min(max(0, x.map { Int($0) } ?? (data.kind == .snow ? data.times.count - 1 : 0)), data.times.count - 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            let reading = reading(index)
            ScrubReadout(lead: reading.lead, detail: reading.detail)
            ModelsRangePlot(data: data, isolated: isolated).equatable()
                .modelsCursor(x)
                .chartScrub($x) { min(max(0, $0.rounded()), Double(data.times.count - 1)) }
                .frame(height: 240)
                .modelsChartAccessibility("\(data.kind.modelsTitle) by model", value: "\(reading.lead). \(reading.detail)", graph: graph) { by in
                    x = Double(min(max(0, index + by), data.times.count - 1))
                }
            legend
        }
        .onChange(of: data.times) { x = nil }
    }

    private func reading(_ i: Int) -> (lead: String, detail: String) {
        let time = data.times[i], day = String(time.prefix(10)), focus = data.lines.first { $0.id == isolated && $0.model != nil }
        let date = Format.dayAndDate(day), lead = data.kind == .snow ? "Through \(date)" : "\(date), \(Format.hour(time))"
        var parts = [data.blend?.values[i].map { "Blend \(data.kind.modelsValue($0))" }].compactMap { $0 }
        if let focus {
            parts.append("\(focus.name) \(focus.values[i].map(data.kind.modelsValue) ?? "–")")
        } else if data.kind == .snow {
            if let b = data.band.first(where: { $0[0] == Double(i) }) { parts.append("likely \(Format.range(lo: b[1], hi: b[2]))") }
        } else {
            let now = data.models.compactMap { $0.values[i] }
            if let low = now.min(), let high = now.max(), now.count > 1 { parts.append("models \(data.kind.modelsValue(low).replacingOccurrences(of: " mph", with: "")) to \(data.kind.modelsValue(high))") }
        }
        return (lead, parts.isEmpty ? "–" : parts.joined(separator: " · "))
    }
    private var graph: ModelsAudioGraph {
        let labels = data.times.map { data.kind == .snow ? Format.fullDay(String($0.prefix(10))) : "\(Format.fullDay(String($0.prefix(10)))), \(Format.hour($0))" }
        let unit = switch data.kind { case .snow: "inches"; case .temp: "degrees"; case .wind, .gust: "miles per hour"; case .snowLevel: "feet" }
        return ModelsAudioGraph(title: "\(data.kind.modelsTitle) by model", unit: unit, x: labels, series: data.lines.map { .init(name: $0.name, values: $0.values) })
    }

    private var legend: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SnowTheme.Space.s), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 0) {
            ForEach(data.lines) { line in
                Button { isolated = isolated == line.id ? nil : line.id } label: {
                    HStack(spacing: SnowTheme.Space.s) {
                        ModelsLineSample(color: line.model.map { SnowTheme.C.model($0) } ?? SnowTheme.C.ink, style: line.model?.lineStyle ?? StrokeStyle(lineWidth: 3, lineCap: .round))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(line.name).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2)
                            Text(line.label).font(.system(.footnote, design: .rounded, weight: .bold)).monospacedDigit()
                                .foregroundStyle(line.model?.isReference == true ? SnowTheme.C.ink2 : SnowTheme.C.ink)
                        }
                        .lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .frame(minHeight: SnowTheme.minTarget)
                    .background(isolated == line.id ? SnowTheme.C.surface2 : .clear, in: RoundedRectangle(cornerRadius: SnowTheme.Radius.chip, style: .continuous))
                    .opacity(isolated == nil || isolated == line.id ? 1 : 0.55)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(line.name), \(line.label.spoken)\(line.model?.isReference == true ? ", for reference only" : "")")
                .accessibilityHint(isolated == line.id ? "Shows every line" : "Shows only this line")
                .accessibilityAddTraits(isolated == line.id ? [.isButton, .isSelected] : .isButton)
            }
        }
        .sensoryFeedback(.selection, trigger: isolated)
    }
}

/// The marks alone. Equatable, so moving the cursor doesn't rebuild a thousand of them.
private struct ModelsRangePlot: View, Equatable {
    let data: ModelsRangeData, isolated: String?

    nonisolated static func == (a: Self, b: Self) -> Bool { a.isolated == b.isolated && a.data == b.data }

    var body: some View {
        Chart {
            ForEach(data.band, id: \.first) { b in
                AreaMark(x: .value("Day", b[0]), yStart: .value("Low", b[1]), yEnd: .value("High", b[2]), series: .value("Line", "band"))
                    .foregroundStyle(SnowTheme.C.accent.opacity(0.14))
            }
            ForEach(data.references) { r in
                RuleMark(y: .value(r.id, r.value))
                    .foregroundStyle(data.kind == .temp ? SnowTheme.C.cold : r.isChosen ? SnowTheme.C.accent : SnowTheme.C.ink3.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: r.isChosen ? 1.5 : 1, dash: r.isChosen ? [] : [5, 4]))
                    .annotation(position: .top, alignment: .trailing, spacing: 1) {
                        Text(r.id).font(.caption2.weight(.medium)).foregroundStyle(data.kind == .temp ? SnowTheme.C.cold : r.isChosen ? SnowTheme.C.accent : SnowTheme.C.ink3)
                    }
            }
            ForEach(data.models) { line in marks(line, SnowTheme.C.model(line.model ?? .gfs), style(line)) }
            if let blend = data.blend { marks(blend, SnowTheme.C.ink, StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)) }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: data.domain).chartYScale(domain: data.low...data.high)
        .chartYAxis {
            ModelsAxis.leading(ModelsAxis.ticks(data.low, data.high, data.step)) { v in
                switch data.kind { case .snow: "\(Int(v))\""; case .temp: "\(Int(v))°"; case .wind, .gust: "\(Int(v))"; case .snowLevel: RangeKind.modelsFeet(v) }
            }
        }
        .chartXAxis {
            AxisMarks(values: data.midnights) { _ in AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(SnowTheme.C.hairline) }
            AxisMarks(values: data.ticks.map(\.x)) { v in
                // Charts starts these labels at their value even with a .top anchor, so step back half a label to center it on the day.
                AxisValueLabel(anchor: .topLeading, collisionResolution: .disabled, horizontalSpacing: 0) {
                    if data.ticks.indices.contains(v.index) {
                        Text(data.ticks[v.index].label).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3).fixedSize().frame(width: 48).offset(x: -24)
                    }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func style(_ line: ModelsRangeData.Line) -> StrokeStyle {
        var s = line.model?.lineStyle ?? StrokeStyle(lineWidth: 1.75)
        if isolated == line.id { s.lineWidth = 2.75 }
        return s
    }
    /// A gap in the data ends one piece of the line and starts another.
    private func marks(_ line: ModelsRangeData.Line, _ color: Color, _ style: StrokeStyle) -> some ChartContent {
        ForEach(ModelsPiece.split(line.values, name: line.id)) { piece in
            ForEach(piece.points, id: \.x) { p in
                LineMark(x: .value("Time", p.x), y: .value(line.name, p.y), series: .value("Line", piece.id))
            }
            .foregroundStyle(color.opacity(isolated == nil || isolated == line.id ? 1 : line.model == nil ? 0.45 : 0.12))
            .lineStyle(style)
        }
    }
}

/// An unbroken run of values.
struct ModelsPiece: Identifiable {
    let id: String, points: [(x: Double, y: Double)]
    static func split(_ values: [Double?], name: String) -> [ModelsPiece] {
        var out: [ModelsPiece] = [], run: [(x: Double, y: Double)] = []
        func close() { if !run.isEmpty { out.append(ModelsPiece(id: "\(name)-\(out.count)", points: run)); run = [] } }
        for (i, v) in values.enumerated() { if let v { run.append((Double(i), v)) } else { close() } }
        close()
        return out
    }
}
