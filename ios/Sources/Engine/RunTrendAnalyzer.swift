import Foundation

struct ModelRunRow: Hashable, Sendable { let model: ModelID, d2: Double?, d1: Double, now: Double, hours: Int; let word: String }   // rising | falling | steady
/// app.js loadRunTrend, lastRuns and runTrendWord. Earlier runs come as raw centimeters. The same model's calibrated total ÷ raw total
/// turns them into our inches.
enum RunTrendAnalyzer {
    /// Each model's next 7 days as its run now, yesterday's and the one before saw them, over the same hours.
    /// `d2` is nil when the run from 2 days ago doesn't reach 24 of them (HRRR, or the end of a 7-day model).
    static func rows(previous: OpenMeteoHourly, _ c: MountainContext) -> [ModelRunRow] {
        let ours = hours(c), now = c.nowKey
        return ModelID.allCases.compactMap { id in
            guard let runs = Runs(id, previous) else { return nil }
            let three = runs.dayBefore == nil ? nil : tally(runs, previous.time, ours, from: now, withDayBefore: true)
            let row = three.flatMap { $0.hours >= 24 ? $0 : nil } ?? tally(runs, previous.time, ours, from: now, withDayBefore: false)
            guard row.hours >= 24 else { return nil }
            return ModelRunRow(model: id, d2: row.d2, d1: row.d1, now: row.now, hours: row.hours, word: word(oldest: row.d2 ?? row.d1, now: row.now))
        }
    }

    /// "vs. yesterday": the change since each model's run 24 hours earlier, over the hours both cover (24 or more).
    static func deltaVsYesterday(previous: OpenMeteoHourly, _ c: MountainContext) -> [ModelID: Double] {
        let ours = hours(c), now = c.nowKey
        return ModelID.allCases.reduce(into: [:]) { out, id in
            guard let runs = Runs(id, previous) else { return }
            let row = tally(runs, previous.time, ours, from: now, withDayBefore: false)
            if row.hours >= 24 { out[id] = row.now - row.d1 }
        }
    }

    /// A change of 1" and 15% or more since the oldest run shown.
    static func word(oldest: Double, now: Double) -> String {
        let change = now - oldest, big = max(1, 0.15 * max(oldest, now))
        return change >= big ? "rising" : change <= -big ? "falling" : "steady"
    }

    private struct Runs {
        let id: ModelID, current: [Double?], yesterday: [Double?], dayBefore: [Double?]?
        init?(_ id: ModelID, _ raw: OpenMeteoHourly) {
            guard let current = raw.series["snowfall_\(id.rawValue)"], let yesterday = raw.series["snowfall_previous_day1_\(id.rawValue)"] else { return nil }
            self.id = id; self.current = current; self.yesterday = yesterday; dayBefore = raw.series["snowfall_previous_day2_\(id.rawValue)"]
        }
    }
    private static func hours(_ c: MountainContext) -> [HourKey: [ModelID: Double]] {
        Dictionary(c.upcoming.flatMap(\.hours).map { ($0.time, $0.perModel) }, uniquingKeysWith: { $1 })
    }
    private static func tally(_ runs: Runs, _ time: [HourKey], _ ours: [HourKey: [ModelID: Double]], from now: HourKey, withDayBefore: Bool)
        -> (d2: Double?, d1: Double, now: Double, hours: Int) {
        var current = 0.0, yesterday = 0.0, dayBefore = 0.0, calibrated = 0.0, hours = 0
        func at(_ column: [Double?]?, _ i: Int) -> Double? { column.flatMap { i < $0.count ? $0[i] : nil } }
        for (i, t) in time.enumerated() where t >= now {
            guard let c = at(runs.current, i), let y = at(runs.yesterday, i) else { continue }
            if withDayBefore { guard let b = at(runs.dayBefore, i) else { continue }; dayBefore += b }
            current += c; yesterday += y; calibrated += ours[t]?[runs.id] ?? 0; hours += 1
        }
        // With next to no snow of its own, Open-Meteo's 7:1 becomes about 10:1.
        let toInches = current >= 0.5 ? calibrated / current : (10.0 / 7) / 2.54
        return (withDayBefore ? dayBefore * toInches : nil, yesterday * toInches, calibrated, hours)
    }
}
