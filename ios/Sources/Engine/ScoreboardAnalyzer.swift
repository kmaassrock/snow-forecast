import Foundation

struct LeadStats: Hashable, Sendable { let n: Int, close: Int, miss: Double?, forecast: Double, measured: Double }
struct StationScore: Hashable, Sendable { let storms: Int, skipped: Int, oneDay: LeadStats, threeDay: LeadStats, share: Double?, lean: Double?, grade: String? }
struct ScoreboardRow: Sendable, Identifiable { enum Kind: Sendable { case ranked, tooFew, notScored }; let resort: Resort, kind: Kind, sharedWith: [String], score: StationScore?, storms: [StormRecord]; var id: String { resort.id } }
/// Every station together, each counted once however many mountains share it.
struct ScoreboardOverall: Sendable {
    let score: StationScore
    /// Snowy days by days ahead (1 and 3). Empty with storm-check.json, which doesn't have them.
    let days: [Int: ScoreboardFeed.Lead]
    let stations: Int                                            // stations with a storm that could be scored
    let isPartial: Bool                                          // true when it stands on storm-check.json: each station's last 5 storms
}
extension StationScore {
    var forecasts: Int { oneDay.n + threeDay.n }
    var close: Int { oneDay.close + threeDay.close }
}

enum ScoreboardAnalyzer {                                        // scoreboard.js; "How did we do?" uses the same isClose
    static let minStorms = 3                                     // fewer: listed, but not graded or ranked
    private static let networks: Set<Station.Source> = [.snotel, .asws, .acis, .eccc]
    static func isClose(forecast: Double, measured: Double) -> Bool { abs(forecast - measured) <= max(2, 0.25 * measured) }

    /// Ranked mountains first, best first; then too few storms, most storms first; then not scored, A to Z. To show one state, filter these rows:
    /// `sharedWith` needs every mountain. Storms are oldest first. Falls back to storm-check.json when there is no scoreboard.
    static func rows(_ resorts: [Resort], board: ScoreboardFeed?, stormCheck: StormCheckFeed?) -> [ScoreboardRow] {
        let records = records(board, stormCheck), scored = resorts.filter { station($0) != nil }
        let names = Dictionary(grouping: scored) { station($0) ?? "" }.mapValues { $0.map(\.name) }
        let rows = resorts.map { r -> ScoreboardRow in
            guard let id = station(r) else { return ScoreboardRow(resort: r, kind: .notScored, sharedWith: [], score: nil, storms: []) }
            let storms = records[id], score = storms.map(score)
            return ScoreboardRow(resort: r, kind: score?.grade != nil ? .ranked : .tooFew, sharedWith: (names[id] ?? []).filter { $0 != r.name }, score: score, storms: storms ?? [])
        }
        func group(_ kind: ScoreboardRow.Kind) -> Int { switch kind { case .ranked: 0; case .tooFew: 1; case .notScored: 2 } }
        return SnowMath.sorted(rows) { a, b in
            let kind = SnowMath.ascending(group(a.kind), group(b.kind))
            if kind != 0 { return kind }
            if a.kind == .ranked {
                let share = SnowMath.descending(a.score?.share ?? 0, b.score?.share ?? 0)
                if share != 0 { return share }
                let miss = SnowMath.ascending(a.score?.oneDay.miss ?? 99, b.score?.oneDay.miss ?? 99)
                if miss != 0 { return miss }
            }
            let storms = SnowMath.descending(a.score?.storms ?? 0, b.score?.storms ?? 0)
            return storms != 0 ? storms : ResortSearch.nameOrder(a.resort.name, b.resort.name)
        }
    }

    /// The summary tiles. Pass one state's mountains to sum up that state.
    static func overall(_ resorts: [Resort], board: ScoreboardFeed?, stormCheck: StormCheckFeed?) -> ScoreboardOverall {
        let records = records(board, stormCheck)
        var seen = Set<String>()
        let ids = resorts.compactMap(station).filter { seen.insert($0).inserted }
        var days: [Int: ScoreboardFeed.Lead] = [:]
        for id in ids {
            for lead in [1, 3] {
                guard let d = board?.stations[id]?.days[String(lead)] else { continue }
                let t = days[lead] ?? .init(scored: 0, snowyDays: 0, caught: 0, falseAlarms: 0)
                days[lead] = .init(scored: t.scored + d.scored, snowyDays: t.snowyDays + d.snowyDays, caught: t.caught + d.caught, falseAlarms: t.falseAlarms + d.falseAlarms)
            }
        }
        return ScoreboardOverall(score: score(ids.flatMap { records[$0] ?? [] }), days: days,
                                 stations: ids.filter { records[$0]?.contains(where: isUsable) ?? false }.count, isPartial: board == nil)
    }

    /// Scores for one station, or for several pooled. `share`: close ÷ forecasts, 1 and 3 days out together.
    static func score(_ storms: [StormRecord]) -> StationScore {
        let used = storms.filter(isUsable), one = lead(used, \.ahead1In), three = lead(used, \.ahead3In)
        let measured = one.measured + three.measured, forecasts = one.n + three.n
        let share = forecasts > 0 ? Double(one.close + three.close) / Double(forecasts) : nil
        let grades: [(Double, String)] = [(0.8, "A"), (0.65, "B"), (0.5, "C"), (0.35, "D"), (0, "F")]
        return StationScore(storms: used.count, skipped: storms.count - used.count, oneDay: one, threeDay: three, share: share,
                            lean: measured >= 2 ? (one.forecast + three.forecast) / measured - 1 : nil,
                            grade: used.count >= minStorms ? grades.first { (share ?? 0) >= $0.0 }?.1 : nil)
    }

    /// A storm that didn't raise the snow depth by an inch (rain, or snow that settled) can't be scored in inches of snow.
    static func isUsable(_ s: StormRecord) -> Bool { s.measuredIn >= 1 }

    private static func lead(_ storms: [StormRecord], _ forecast: (StormRecord) -> Double?) -> LeadStats {
        let pairs = storms.compactMap { s in forecast(s).map { (forecast: $0, measured: s.measuredIn) } }
        return LeadStats(n: pairs.count, close: pairs.filter { isClose(forecast: $0.forecast, measured: $0.measured) }.count,
                         miss: SnowMath.percentile(pairs.map { abs($0.forecast - $0.measured) }.sorted(), 0.5),
                         forecast: SnowMath.sum(pairs, \.forecast), measured: SnowMath.sum(pairs, \.measured))
    }
    /// A mountain is scored at its default station, on the networks the daily check covers.
    private static func station(_ r: Resort) -> String? { r.stations.first.flatMap { networks.contains($0.source) ? $0.id : nil } }
    private static func records(_ board: ScoreboardFeed?, _ stormCheck: StormCheckFeed?) -> [String: [StormRecord]] {
        board?.stations.mapValues(\.storms) ?? stormCheck?.stations.mapValues { $0.reversed() } ?? [:]
    }
}
