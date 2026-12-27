import Foundation

/// The storm tracker, and how a day's forecast has changed.
extension ScoringEngine {
    /// findStorms: mountains whose snowiest 3 days (6" or more) start within a day of each other, biggest first. Two storms at most.
    static func storms(_ ids: [String], in feed: UpcomingFeed) -> [Storm] {
        let hits = ids.compactMap { id -> (hit: Storm.Hit, today: DayKey)? in
            guard let days = feed.resorts[id]?.days, days.count >= 3 else { return nil }
            var best = (start: 0, total: -Double.infinity)       // the earliest window wins a tie
            for i in 0...(days.count - 3) {
                let total = SnowMath.sum(days[i..<i + 3], \.snow)
                if total > best.total { best = (i, total) }
            }
            let snowy = days[best.start..<best.start + 3].filter { $0.snow >= 0.5 }
            guard best.total >= 6, let first = snowy.first, let last = snowy.last else { return nil }
            return (Storm.Hit(id: id, total: best.total, start: first.date, end: last.date), days[0].date)
        }
        var groups: [(start: DayKey, end: DayKey, today: DayKey, hits: [Storm.Hit])] = []
        for (hit, today) in SnowMath.sorted(hits, { SnowMath.descending($0.hit.total, $1.hit.total) }) {
            if let i = groups.firstIndex(where: { near($0.start, hit.start) }) {
                groups[i].hits.append(hit); groups[i].end = max(groups[i].end, hit.end)
            } else { groups.append((hit.start, hit.end, today, [hit])) }
        }
        return groups.filter { $0.hits.count >= 2 || $0.hits[0].total >= 12 }.prefix(2).map { Storm(start: $0.start, end: $0.end, today: $0.today, hits: $0.hits) }
    }
    private static func near(_ a: DayKey, _ b: DayKey) -> Bool {
        guard let a = EngineDate.dayNumber(a), let b = EngineDate.dayNumber(b) else { return false }
        return abs(a - b) <= 1
    }

    /// trendOf: the newest log against one about 3 days older, always at the mountain's default station. Nil for a small amount or change.
    static func trend(_ d: DayForecast, _ r: Resort, _ feed: ForecastTrendFeed?) -> DayTrend? {
        // A ski day covers two calendar days of the log. Add both, for the logs that have both.
        guard let station = r.stations.first, let byDate = feed?.stations[station.id], let day = byDate[d.date],
              let before = byDate[WebMath.addDays(d.date, -1)] else { return nil }
        let earlier = Dictionary(before.map { ($0.made, $0.mm) }, uniquingKeysWith: { $1 })
        let series = day.compactMap { log in earlier[log.made].map { (made: log.made, mm: log.mm + $0) } }
        guard series.count >= 2, let latest = series.last, EngineDate.dayNumber(latest.made) != nil else { return nil }
        let cutoff = WebMath.addDays(latest.made, -3), older = series.last { $0.made <= cutoff } ?? series[0]
        guard older.made != latest.made, max(latest.mm, older.mm) >= 3, EngineDate.dayNumber(older.made) != nil else { return nil }     // 3 mm is an inch or two of snow
        let pct = older.mm > 0 ? latest.mm / older.mm - 1 : 1
        return abs(pct) < 0.25 ? nil : DayTrend(pct: pct, olderMade: older.made, isNew: older.mm < 1)
    }

    static func trendText(_ t: DayTrend) -> String {
        let since = Format.weekday(t.olderMade)
        if t.isNew { return "new since \(since)" }
        if t.pct >= 1 { return "\(times(t))× bigger than on \(since)" }
        return t.pct > 0 ? "up \(Int(WebMath.round(t.pct * 100)))% since \(since)" : "down \(Int(WebMath.round(-t.pct * 100)))% since \(since)"
    }
    /// "2.8", or "3" for an even 3.0.
    private static func times(_ t: DayTrend) -> String {
        let s = WebMath.fixed(t.pct + 1, 1)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }
}
