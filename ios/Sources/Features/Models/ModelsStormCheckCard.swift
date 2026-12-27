import SwiftUI

/// The default station's last storms: what the site forecast against what the station measured (app.js renderStormCheck).
struct ModelsStormCheckCard: View {
    let storms: [StormRecord], station: Station
    let openScoreboard: () -> Void

    /// Nil unless the mountain's default station is on a network the daily check scores and has a storm.
    init?(_ resort: Resort, _ feed: StormCheckFeed?, openScoreboard: @escaping () -> Void) {
        guard let station = resort.stations.first, [.snotel, .asws, .acis, .eccc].contains(station.source),
              let storms = feed?.stations[station.id], !storms.isEmpty else { return nil }
        self.storms = Array(storms.prefix(5)); self.station = station; self.openScoreboard = openScoreboard
    }

    var body: some View {
        Card(title: "How did we do?", hint: "Recent storms: what was forecast and what the station measured") {
            Text(summary).font(.subheadline.weight(.semibold)).foregroundStyle(SnowTheme.C.ink).fixedSize(horizontal: false, vertical: true).accessibilityLabel(summary.spoken)
            ModelsStormTable(storms: storms)
            SourceNote(text: "Measured at \(station.name) station from daily snow-depth gains. Forecasts are what was shown (after the over-forecast correction) at the station, turned from snow water into inches with each storm's measured snow-to-water ratio, so this scores how much fell, not how fluffy it was. \"Close\" is within 25% or 2 inches.")
            VStack(spacing: 0) {
                SnowTheme.C.hairline.frame(height: 0.5)
                Button(action: openScoreboard) {
                    HStack {
                        Text("Every mountain's scoreboard").font(.subheadline.weight(.semibold)).foregroundStyle(SnowTheme.C.accent)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3).accessibilityHidden(true)
                    }
                    .frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, -SnowTheme.Space.s)
        }
    }

    private var summary: String {
        let one = Self.averageMiss(storms, \.ahead1In), three = Self.averageMiss(storms, \.ahead3In), n = storms.count
        guard one != nil || three != nil else { return "\(n == 1 ? "One storm" : "\(n) storms") scored so far; an average needs a few more." }
        return "Last \(n) storm\(n > 1 ? "s" : ""): " + [one.map { "1-day forecasts averaged \($0)" }, three.map { one == nil ? "3-day forecasts averaged \($0)" : "3-day \($0)" }].compactMap { $0 }.joined(separator: ", ") + "."
    }
    /// avgMiss: all forecast snow against all measured snow. Needs 2 storms and 2" measured; under 5% is "about right".
    static func averageMiss(_ storms: [StormRecord], _ forecast: (StormRecord) -> Double?) -> String? {
        let pairs = storms.compactMap { s in forecast(s).map { ($0, s.measuredIn) } }, measured = SnowMath.sum(pairs, \.1)
        guard pairs.count >= 2, measured >= 2 else { return nil }
        let percent = Int(WebMath.round((SnowMath.sum(pairs, \.0) / measured - 1) * 100))
        return abs(percent) < 5 ? "about right" : "\(abs(percent))% \(percent < 0 ? "low" : "high")"
    }
}

/// Storm by storm, in the order given. `marksUnscored`: the scoreboard says why a storm with no depth gain has no score.
struct ModelsStormTable: View {
    let storms: [StormRecord]
    var marksUnscored = false

    var body: some View {
        ModelsTable(columns: [("Storm", 1.5), ("Forecast 1 day out", 1), ("Forecast 3 days out", 1), ("Measured", 1)], rows: storms.map(row))
    }
    private func row(_ s: StormRecord) -> ModelsTableRow {
        let name = ModelsTableCell(text: ModelsText.storm(s), color: marksUnscored && !ScoreboardAnalyzer.isUsable(s) ? SnowTheme.C.ink2 : SnowTheme.C.ink, spoken: ModelsText.stormSpoken(s))
        if marksUnscored, !ScoreboardAnalyzer.isUsable(s) {
            let water = s.waterIn == s.waterIn.rounded() ? "\(Int(s.waterIn))" : "\(s.waterIn)"
            return ModelsTableRow(id: s.from + s.to, cells: [name], spanning: "\(water)\" of water, no snow-depth gain: not scored")
        }
        func forecast(_ v: Double?) -> ModelsTableCell {
            let miss = ModelsText.miss(v, s.measuredIn)
            return ModelsTableCell(text: Format.inches(v), note: miss, isBold: v != nil, color: v == nil ? SnowTheme.C.ink3 : SnowTheme.C.ink, noteColor: miss == "close" ? SnowTheme.C.good : SnowTheme.C.ink2)
        }
        return ModelsTableRow(id: s.from + s.to, cells: [name, forecast(s.ahead1In), forecast(s.ahead3In), ModelsTableCell(text: Format.inches(s.measuredIn), isBold: true)])
    }
}
