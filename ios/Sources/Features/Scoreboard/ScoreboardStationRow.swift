import SwiftUI

enum ScoreboardText {
    static func percent(_ part: Int, of whole: Int) -> String { whole > 0 ? "\(Int(WebMath.round(Double(part) / Double(whole) * 100)))%" : "–" }
    /// 1.2" · 12"
    static func miss(_ x: Double?) -> String { x.map { $0 < 9.95 ? "\(WebMath.fixed($0, 1))\"" : "\(Int(WebMath.round($0)))\"" } ?? "–" }
    /// Within 5% either way is about right.
    static func lean(_ x: Double?) -> String { x.map { abs($0) < 0.05 ? "About right" : "\(Int(WebMath.round(abs($0) * 100)))% \($0 > 0 ? "high" : "low")" } ?? "–" }
    static func falseAlarms(_ n: Int) -> String { "\(n) false alarm\(n == 1 ? "" : "s")" }
}

/// The letter on its own 14% tint: A and B good, C caution, D and F poor.
struct ScoreboardGrade: View {
    let grade: String
    @ScaledMetric(relativeTo: .headline) private var size: CGFloat = 32
    var body: some View {
        let color = switch grade { case "A", "B": SnowTheme.C.good; case "C": SnowTheme.C.warn; default: SnowTheme.C.danger }
        Text(grade).font(.system(.headline, design: .rounded, weight: .heavy)).foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: SnowTheme.Radius.chip + 2, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// One ranked mountain. Tap for its storms.
struct ScoreboardStationRow: View {
    let rank: Int, row: ScoreboardRow, score: StationScore, days: [String: ScoreboardFeed.Lead]?
    let isExpanded: Bool
    let toggle: () -> Void, open: () -> Void
    @ScaledMetric(relativeTo: .footnote) private var rankWidth: CGFloat = 20
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) { summary }.buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken).accessibilityValue(isExpanded ? "Expanded" : "Collapsed").accessibilityAddTraits(.isButton)
                .accessibilityHint("Shows its storms")
            if isExpanded { details.padding(.bottom, SnowTheme.Space.m).transition(.opacity) }
        }
        .clipped()
    }

    private var summary: some View {
        HStack(alignment: .top, spacing: SnowTheme.Space.s) {
            Text("\(rank)").font(.system(.footnote, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(SnowTheme.C.ink3)
                .lineLimit(1).minimumScaleFactor(0.7).frame(width: rankWidth, alignment: .trailing).padding(.top, 7)
            ScoreboardGrade(grade: score.grade ?? "–")
            VStack(alignment: .leading, spacing: 2) {
                Text(row.resort.name).font(.subheadline.weight(.semibold)).foregroundStyle(SnowTheme.C.ink)
                Text(place).font(SnowTheme.F.caption).foregroundStyle(SnowTheme.C.ink3)
                stats.padding(.top, 4)
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(SnowTheme.C.ink3)
                .rotationEffect(.degrees(isExpanded ? 180 : 0)).padding(.top, 9)
        }
        .padding(.vertical, SnowTheme.Space.m).frame(minHeight: SnowTheme.minTarget).contentShape(Rectangle())
    }
    private var station: String { row.resort.stations.first?.name ?? "" }
    private var place: String { "\(row.resort.state) · \(station) station" + (row.sharedWith.isEmpty ? "" : " (also \(row.sharedWith.joined(separator: ", ")))") }
    @ViewBuilder private var stats: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: SnowTheme.Space.s)) : AnyLayout(HStackLayout(alignment: .top, spacing: SnowTheme.Space.s))
        layout {
            lead(score.oneDay, "1 day out")
            lead(score.threeDay, "3 days out")
            stat("Lean", ScoreboardText.lean(score.lean), "\(score.storms) storms")
        }
    }
    private func lead(_ s: LeadStats, _ name: String) -> some View {
        stat(name, s.n == 0 ? "–" : "\(s.close) of \(s.n) close", s.n == 0 ? "not scored" : "miss \(ScoreboardText.miss(s.miss))")
    }
    private func stat(_ name: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.caption2).foregroundStyle(SnowTheme.C.ink3)
            Text(value).font(.system(.caption, design: .rounded, weight: .bold)).foregroundStyle(SnowTheme.C.ink)
            Text(note).font(.caption2).foregroundStyle(SnowTheme.C.ink3)
        }
        .monospacedDigit().lineLimit(typeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var spoken: String {
        func lead(_ s: LeadStats, _ name: String) -> String { s.n == 0 ? "\(name) not scored" : "\(name), \(s.close) of \(s.n) close, typical miss \(ScoreboardText.miss(s.miss))" }
        return "Number \(rank), \(row.resort.name). Grade \(score.grade ?? "none"). \(place). \(lead(score.oneDay, "1 day out")). \(lead(score.threeDay, "3 days out")). Lean \(ScoreboardText.lean(score.lean)). \(score.storms) storms".spoken
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: SnowTheme.Space.s) {
            ModelsStormTable(storms: row.storms.reversed(), marksUnscored: true)
            if let line = dayByDay { ModelsHint(line) }
            Button("Open the forecast", systemImage: "snowflake", action: open)
                .font(.subheadline.weight(.semibold)).buttonStyle(.borderless).frame(minHeight: SnowTheme.minTarget)
                .accessibilityLabel("Open the \(row.resort.name) forecast")
        }
    }
    /// daysLine: snowy days caught and false alarms.
    private var dayByDay: String? {
        guard let one = days?["1"], one.snowyDays > 0 || one.falseAlarms > 0 else { return nil }
        let three = days?["3"].flatMap { $0.snowyDays > 0 ? " (3 days out: \($0.caught) of \($0.snowyDays))" : nil } ?? ""
        return "Day by day, 1 day out: caught \(one.caught) of \(one.snowyDays) snowy day\(one.snowyDays == 1 ? "" : "s")\(three); \(ScoreboardText.falseAlarms(one.falseAlarms))."
    }
}
