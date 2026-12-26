import Charts
import SwiftUI

/// Depth above, new snow per day below, Oct 1 to Jun 30, on one cursor and one 34pt gutter (history.js renderHistoryChart).
struct HistorySeasonChart: View {
    let data: HistorySeasonData
    @State private var x: Double?

    private var index: Int? { x.map { min(max(0, Int($0)), data.days.count - 1) } ?? data.lastIndex }

    var body: some View {
        let reading = reading
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            ScrubReadout(lead: reading.lead, detail: reading.detail)
            key
            VStack(alignment: .leading, spacing: SnowTheme.Space.xs) {
                title("Snow depth")
                HistoryDepthPlot(data: data).equatable().modelsCursor(x).chartScrub($x, snap: snap).frame(height: 170)
                title("New snow per day").padding(.top, SnowTheme.Space.s)
                HistoryNewSnowPlot(data: data).equatable().modelsCursor(x).chartScrub($x, snap: snap).frame(height: 76 + 18)   // 18: the month names
            }
            .modelsChartAccessibility("Season snow depth and new snow", value: "\(reading.lead). \(reading.detail)", graph: graph) { by in
                x = Double(min(max(0, (index ?? 0) + by), data.days.count - 1))
            }
        }
        .onChange(of: data) { x = nil }
    }

    private func title(_ text: String) -> some View { Text(text).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink2).padding(.leading, ModelsAxis.gutter) }
    private func snap(_ raw: Double) -> Double? { min(max(0, raw.rounded()), Double(data.days.count - 1)) }

    private var key: some View {
        FlowLayout(spacing: SnowTheme.Space.m) {
            ModelsKey(mark: .line(SnowTheme.C.accent, StrokeStyle(lineWidth: 2.5, lineCap: .round)), label: data.isCurrent ? "This season" : HistoryAnalyzer.seasonName(data.startYear))
            ModelsKey(mark: .line(SnowTheme.C.ink3, HistoryDepthPlot.dashed), label: data.isCurrent ? "Last season" : HistoryAnalyzer.seasonName(data.startYear - 1))
            if data.average.isEmpty { Text(data.averageLabel).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3) } else {
                ModelsKey(mark: .line(SnowTheme.C.good, HistoryDepthPlot.dotted), label: data.averageLabel)
            }
            ModelsKey(mark: .box(SnowTheme.C.powder), label: "6\"+ day")
        }
    }

    private var reading: (lead: String, detail: String) {
        guard let i = index else { return ("No readings yet", "") }
        let day = data.days[i]
        func whole(_ v: Double) -> String { "\(Int(WebMath.round(v)))\"" }
        let parts = [day.depth.map { "depth \(whole($0))" },
                     (data.previous.indices.contains(i) ? data.previous[i].depth : nil).map { "\(data.isCurrent ? "last season" : "season before") \(whole($0))" },
                     (data.average.indices.contains(i) ? data.average[i] : nil).map { "avg \(whole($0))" },
                     day.depth == nil ? nil : "new \(whole(day.newSnow))"].compactMap { $0 }
        return (Format.shortDate(day.date), parts.isEmpty ? "no reading" : parts.joined(separator: " · "))
    }
    private var graph: ModelsAudioGraph {
        ModelsAudioGraph(title: "Season snow depth", unit: "inches", x: data.days.map { Format.shortDate($0.date) }, series: [
            .init(name: data.isCurrent ? "This season" : HistoryAnalyzer.seasonName(data.startYear), values: data.days.map(\.depth)),
            .init(name: data.isCurrent ? "Last season" : HistoryAnalyzer.seasonName(data.startYear - 1), values: data.previous.map(\.depth)),
            .init(name: "Average", values: data.average),
            .init(name: "New snow", values: data.days.map { $0.depth == nil ? nil : $0.newSnow }),
        ].filter { $0.values.contains { $0 != nil } })
    }
}

private struct HistoryDepthPlot: View, Equatable {
    let data: HistorySeasonData
    static let dashed = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 4]), dotted = StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.5, 4])

    nonisolated static func == (a: Self, b: Self) -> Bool { a.data == b.data }

    var body: some View {
        let depths = (data.days + data.previous).compactMap(\.depth) + data.average.compactMap { $0 }
        let most = max(24, depths.max() ?? 0), step = most > 120 ? 40.0 : most > 60 ? 20 : 12, top = (most / step).rounded(.up) * step
        Chart {
            line(data.average, "average", SnowTheme.C.good, Self.dotted)
            line(data.previous.map(\.depth), "last", SnowTheme.C.ink3, Self.dashed)
            ForEach(ModelsPiece.split(data.days.map(\.depth), name: "area")) { piece in
                ForEach(piece.points, id: \.x) { AreaMark(x: .value("Day", $0.x), y: .value("Depth", $0.y), series: .value("Line", piece.id)) }
                    .foregroundStyle(SnowTheme.C.accent.opacity(0.10))
            }
            line(data.days.map(\.depth), "this", SnowTheme.C.accent, StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .chartLegend(.hidden)
        .chartXScale(domain: 0...Double(data.days.count - 1)).chartYScale(domain: 0...top)
        .chartYAxis { ModelsAxis.leading(ModelsAxis.ticks(0, top, step)) { "\(Int($0))\"" } }
        .chartXAxis { HistoryMonths.axis(data, labels: false) }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    /// Days without a reading break the line.
    private func line(_ values: [Double?], _ name: String, _ color: Color, _ style: StrokeStyle) -> some ChartContent {
        ForEach(ModelsPiece.split(values, name: name)) { piece in
            ForEach(piece.points, id: \.x) { LineMark(x: .value("Day", $0.x), y: .value("Depth", $0.y), series: .value("Line", piece.id)) }
                .foregroundStyle(color).lineStyle(style)
        }
    }
}

private struct HistoryNewSnowPlot: View, Equatable {
    let data: HistorySeasonData

    nonisolated static func == (a: Self, b: Self) -> Bool { a.data == b.data }

    var body: some View {
        let most = max(6, data.days.map(\.newSnow).max() ?? 0), top = (most / 6).rounded(.up) * 6
        let snowy = data.days.enumerated().filter { $0.element.newSnow > 0 }
        Chart(snowy, id: \.offset) { i, day in
            BarMark(x: .value("Day", Double(i)), y: .value("New snow", day.newSnow), width: .fixed(2))
                .foregroundStyle(SnowTheme.isPowder(day.newSnow) ? SnowTheme.C.powder : SnowTheme.C.measured)
        }
        .chartXScale(domain: 0...Double(data.days.count - 1)).chartYScale(domain: 0...top)
        .chartYAxis { ModelsAxis.leading([0, top / 2, top]) { "\(Int($0))\"" } }
        .chartXAxis { HistoryMonths.axis(data, labels: true) }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

enum HistoryMonths {
    @AxisContentBuilder static func axis(_ data: HistorySeasonData, labels: Bool) -> some AxisContent {
        let firsts = data.days.indices.filter { data.days[$0].date.hasSuffix("-01") }
        AxisMarks(values: firsts.map(Double.init)) { v in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 4])).foregroundStyle(SnowTheme.C.hairline)
            if labels, firsts.indices.contains(v.index) {
                AxisValueLabel(anchor: .topLeading, horizontalSpacing: 2) {
                    Text(Format.shortDate(data.days[firsts[v.index]].date).prefix(3)).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                }
            }
        }
    }
}
