import Charts
import SwiftUI

// Pieces shared by the Models, History and Scoreboard screens.

enum ModelsText {
    /// "Today", "Tomorrow", "Fri 12/26" (dayLabel's long form).
    static func day(_ day: DayKey, today: DayKey) -> String {
        if day == today { return "Today" }
        if day == WebMath.addDays(today, 1) { return "Tomorrow" }
        return "\(Format.weekday(day)) \(monthDay(day))"
    }
    /// "Today", "Tmw", "Fri"
    static func dayShort(_ day: DayKey, today: DayKey) -> String {
        day == today ? "Today" : day == WebMath.addDays(today, 1) ? "Tmw" : Format.weekday(day)
    }
    /// "12/26"
    static func monthDay(_ day: DayKey) -> String { "\(Int(day.dropFirst(5).prefix(2)) ?? 0)/\(Int(day.suffix(2)) ?? 0)" }
    /// +1.2" · −0.8" · 0.0"
    static func signedInches(_ d: Double) -> String {
        let n = WebMath.fixed(abs(d), 1)
        return n == "0.0" ? "0.0\"" : "\(d > 0 ? "+" : "−")\(n)\""
    }
    /// −15% · +3%, for a factor of 0.85 or 1.03.
    static func correction(_ factor: Double) -> String { "\(factor < 1 ? "−" : "+")\(Int(abs(WebMath.round((1 - factor) * 100))))%" }
    /// "Dec 3" · "Nov 18–20" · "Nov 29–Dec 1" (stormDates)
    static func storm(_ s: StormRecord) -> String {
        if s.from == s.to { return Format.shortDate(s.from) }
        return s.from.dropFirst(5).prefix(2) == s.to.dropFirst(5).prefix(2) ? "\(Format.shortDate(s.from))–\(Int(s.to.suffix(2)) ?? 0)" : "\(Format.shortDate(s.from))–\(Format.shortDate(s.to))"
    }
    static func stormSpoken(_ s: StormRecord) -> String { s.from == s.to ? Format.shortDate(s.from) : "\(Format.shortDate(s.from)) to \(Format.shortDate(s.to))" }
    /// close, too low, too high (missText)
    static func miss(_ forecast: Double?, _ measured: Double) -> String? {
        forecast.map { ScoreboardAnalyzer.isClose(forecast: $0, measured: measured) ? "close" : $0 < measured ? "too low" : "too high" }
    }
}

/// Model color key: solid for the blend and its models, a dashed ring for the AI reference models.
struct ModelsDot: View {
    let model: ModelID?
    @ScaledMetric(relativeTo: .caption) private var size: CGFloat = 9
    var body: some View {
        Group {
            if let model, model.isReference {
                Circle().strokeBorder(SnowTheme.C.model(model), style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 2]))
            } else { Circle().fill(model.map { SnowTheme.C.model($0) } ?? SnowTheme.C.ink) }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

// MARK: - Table

struct ModelsTableCell {
    var text: String
    var note: String?                                            // smaller line underneath
    var isBold = false
    var color = SnowTheme.C.ink
    var noteColor = SnowTheme.C.ink2
    var symbol: String?
    var dot: ModelID?
    var spoken: String?
}
struct ModelsTableRow: Identifiable {
    let id: String
    let cells: [ModelsTableCell]
    var spanning: String?                                        // one sentence in place of every cell after the first
}

/// Small read-only table. Column widths are shares of the card, so rows line up; at accessibility sizes each row becomes a labeled list.
struct ModelsTable: View {
    let columns: [(title: String, weight: CGFloat)]
    let rows: [ModelsTableRow]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !typeSize.isAccessibilitySize {
                ModelsColumns(weights: columns.map(\.weight), alignment: .bottom) {
                    ForEach(columns.indices, id: \.self) { i in
                        Text(columns[i].title).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                            .multilineTextAlignment(i == 0 ? .leading : .trailing).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, alignment: i == 0 ? .leading : .trailing)
                    }
                }
                .padding(.bottom, SnowTheme.Space.xs).accessibilityHidden(true)
            }
            ForEach(rows) { row in
                SnowTheme.C.hairline.frame(height: 0.5)
                line(row).padding(.vertical, SnowTheme.Space.s)
                    .accessibilityElement(children: .ignore).accessibilityLabel(spoken(row))
            }
        }
    }

    @ViewBuilder private func line(_ row: ModelsTableRow) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: SnowTheme.Space.xs) {
                if let first = row.cells.first { cell(first, leading: true).fontWeight(.semibold) }
                if let text = row.spanning { Text(text).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2) }
                ForEach(Array(zip(columns, row.cells).enumerated().dropFirst()), id: \.offset) { _, pair in
                    Text(pair.0.title).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                    cell(pair.1, leading: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let text = row.spanning, let first = row.cells.first {
            ModelsColumns(weights: [columns[0].weight, columns.dropFirst().map(\.weight).reduce(0, +)]) {
                cell(first, leading: true)
                Text(text).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3).multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else {
            ModelsColumns(weights: columns.map(\.weight)) {
                ForEach(row.cells.indices, id: \.self) { cell(row.cells[$0], leading: $0 == 0) }
            }
        }
    }
    private func cell(_ c: ModelsTableCell, leading: Bool) -> some View {
        VStack(alignment: leading ? .leading : .trailing, spacing: 0) {
            HStack(spacing: 5) {
                if let dot = c.dot { ModelsDot(model: dot) }
                if let symbol = c.symbol { Image(systemName: symbol).imageScale(.small).fontWeight(.semibold) }
                Text(c.text).fontWeight(c.isBold ? .bold : nil).monospacedDigit()
            }
            .font(SnowTheme.F.label).foregroundStyle(c.color)
            if let note = c.note { Text(note).font(SnowTheme.F.caption).foregroundStyle(c.noteColor) }
        }
        .multilineTextAlignment(leading ? .leading : .trailing).minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: leading ? .leading : .trailing)
    }
    private func spoken(_ row: ModelsTableRow) -> String {
        func say(_ c: ModelsTableCell) -> String { c.spoken ?? [c.text == "–" ? "no data" : c.text, c.note].compactMap { $0 }.joined(separator: ", ").spoken }
        guard let first = row.cells.first else { return "" }
        if let text = row.spanning { return "\(say(first)). \(text.spoken)" }
        return ([say(first)] + zip(columns, row.cells).dropFirst().map { "\($0.title): \(say($1))" }).joined(separator: ". ")
    }
}

/// Columns at fixed shares of the width.
struct ModelsColumns: Layout {
    let weights: [CGFloat]
    var spacing: CGFloat = 6
    var alignment: VerticalAlignment = .center

    private func widths(_ total: CGFloat) -> [CGFloat] {
        let free = max(0, total - spacing * CGFloat(max(0, weights.count - 1))), sum = max(1, weights.reduce(0, +) * 1000) / 1000
        return weights.map { free * $0 / sum }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        let heights = zip(subviews, widths(width)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        return CGSize(width: width, height: heights.max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, widths(bounds.width)) {
            let height = view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            let y = alignment == .bottom ? bounds.maxY - height : alignment == .top ? bounds.minY : bounds.midY - height / 2
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: height))
            x += width + spacing
        }
    }
}

// MARK: - Text

/// "**Lead** rest of the sentence", one paragraph per point.
struct ModelsBullets: View {
    let points: [(lead: String, text: String)]
    var body: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.m) {
            ForEach(points.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: SnowTheme.Space.s) {
                    Circle().fill(SnowTheme.C.ink3).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }.accessibilityHidden(true)
                    (Text(points[i].lead).fontWeight(.semibold).foregroundColor(SnowTheme.C.ink) + Text(" " + points[i].text).foregroundColor(SnowTheme.C.ink2))
                        .font(SnowTheme.F.body).fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("\(points[i].lead) \(points[i].text)".spoken)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Explanatory text inside a card.
struct ModelsHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(SnowTheme.F.label).foregroundStyle(SnowTheme.C.ink2).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel(text.spoken)
    }
}

/// One sentence and a way to try again, for a card that couldn't load.
struct ModelsRetry: View {
    let text: String
    var button = "Try again"
    let action: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ModelsHint(text)
            Button(button, action: action).font(.subheadline.weight(.semibold)).buttonStyle(.borderless).frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
        }
    }
}

/// A line sample and its label, for chart keys.
struct ModelsKey: View {
    enum Mark { case line(Color, StrokeStyle), box(Color) }
    let mark: Mark, label: String
    var body: some View {
        HStack(spacing: 5) {
            switch mark {
            case .line(let color, let style): ModelsLineSample(color: color, style: style)
            case .box(let color): RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 12, height: 10).accessibilityHidden(true)
            }
            Text(label).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2)
        }
        .accessibilityElement(children: .combine)
    }
}
struct ModelsLineSample: View {
    let color: Color, style: StrokeStyle
    var body: some View {
        Path { $0.move(to: CGPoint(x: 1.5, y: 4)); $0.addLine(to: CGPoint(x: 20.5, y: 4)) }.stroke(color, style: style)
            .frame(width: 22, height: 8).accessibilityHidden(true)
    }
}

// MARK: - Charts

enum ModelsAxis {
    static let gutter: CGFloat = 34

    /// Labels fill a fixed 34pt gutter, so charts stacked in a column line up (02 §3.4).
    @AxisContentBuilder static func leading(_ values: [Double], _ label: @escaping (Double) -> String) -> some AxisContent {
        AxisMarks(position: .leading, values: values) { v in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(SnowTheme.C.hairline)
            AxisValueLabel(horizontalSpacing: 4) {
                if let y = v.as(Double.self) {
                    Text(label(y)).font(SnowTheme.F.caption).monospacedDigit().foregroundStyle(SnowTheme.C.ink3)
                        .lineLimit(1).minimumScaleFactor(0.7).frame(width: gutter - 4, alignment: .trailing)
                }
            }
        }
    }
    static func ticks(_ low: Double, _ high: Double, _ step: Double) -> [Double] { Array(stride(from: low, through: high + step * 0.001, by: step)) }
}

extension View {
    /// A vertical line at the chosen x. Drawn outside the marks, so scrubbing never rebuilds them.
    func modelsCursor(_ x: Double?) -> some View {
        chartBackground { proxy in
            GeometryReader { geo in
                if let x, let anchor = proxy.plotFrame, let at = proxy.position(forX: x) {
                    let plot = geo[anchor]
                    Rectangle().fill(SnowTheme.C.ink3).frame(width: 1, height: plot.height).position(x: plot.minX + at, y: plot.midY)
                }
            }
            .accessibilityHidden(true)
        }
    }
    /// One element for VoiceOver: a summary, the reading under the cursor, swipe up or down to move it, and an audio graph.
    func modelsChartAccessibility(_ label: String, value: String, graph: ModelsAudioGraph, step: @escaping (Int) -> Void) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(label).accessibilityValue(value.spoken)
            .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
            .accessibilityChartDescriptor(graph)
    }
}

struct ModelsAudioGraph: AXChartDescriptorRepresentable {
    struct Series { let name: String, values: [Double?] }
    let title: String, unit: String, x: [String], series: [Series]

    func makeChartDescriptor() -> AXChartDescriptor {
        let all = series.flatMap(\.values).compactMap { $0 }, low = min(0, all.min() ?? 0), high = max(low + 1, all.max() ?? 1), unit = unit
        return AXChartDescriptor(
            title: title, summary: nil,
            xAxis: AXCategoricalDataAxisDescriptor(title: "Time", categoryOrder: x),
            yAxis: AXNumericDataAxisDescriptor(title: unit, range: low...high, gridlinePositions: []) { "\(WebMath.fixed($0, abs($0) < 10 ? 1 : 0)) \(unit)" },
            additionalAxes: [],
            series: series.map { s in
                AXDataSeriesDescriptor(name: s.name, isContinuous: true, dataPoints: zip(x, s.values).compactMap { x, y in y.map { AXDataPoint(x: x, y: $0) } })
            })
    }
    func updateChartDescriptor(_ d: AXChartDescriptor) {
        let new = makeChartDescriptor()
        d.title = new.title; d.xAxis = new.xAxis; d.yAxis = new.yAxis; d.series = new.series
    }
}
