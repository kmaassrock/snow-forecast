import Foundation

enum RangeKind: String, CaseIterable, Sendable { case snow, temp = "t", wind = "w", gust = "g", snowLevel = "sl" }
struct PrecipBlock: Sendable { let day: DayKey, isNight: Bool, hours: [HourForecast] }
struct RangePoint: Hashable, Sendable { let time: HourKey, blend: Double?, perModel: [ModelID: Double], lo: Double?, hi: Double? }
enum ModelTables {
    /// Each ski day from today in two parts: night (4 pm to 4 am) and day (4 am to 4 pm). A model's cell needs 6 or more hours.
    static func blocks(_ c: MountainContext) -> [PrecipBlock] {
        c.upcoming.flatMap { d in
            let night = { (h: HourForecast) in h.date != d.date || h.hour < 4 }
            return [PrecipBlock(day: d.date, isNight: true, hours: d.hours.filter(night)), PrecipBlock(day: d.date, isNight: false, hours: d.hours.filter { !night($0) })]
        }.filter { !$0.hours.isEmpty }
    }

    /// p-rain, p-mix, p-snow, p-heavy (6" or more) or empty, by how much of the water fell as rain. Both amounts in inches.
    static func precipClass(snow: Double, rain: Double) -> String {
        if snow < 0.05, rain < 0.01 { return "" }
        let share = rain / (rain + snow / 10)
        return share > 0.7 ? "p-rain" : share > 0.25 ? "p-mix" : snow >= 6 ? "p-heavy" : "p-snow"
    }

    /// Snow: one point per ski day at 4 pm, when it ends, with running totals and the likely range. The rest: one point per 3 hours,
    /// from the start of the current 3 hours, averaged, except gusts, which take the strongest.
    static func range(_ c: MountainContext, _ kind: RangeKind) -> [RangePoint] { kind == .snow ? snowTotals(c) : weather(c, kind) }

    private static func snowTotals(_ c: MountainContext) -> [RangePoint] {
        let days = Array(c.upcoming.prefix(15))
        var blend = 0.0, running = Dictionary(uniqueKeysWithValues: ModelID.allCases.map { ($0, 0.0) })
        return days.enumerated().map { i, d in
            blend += d.snow
            // A model's line stops at its first missing day.
            running = running.reduce(into: [:]) { out, m in if let snow = d.perModel[m.key] { out[m.key] = m.value + snow } }
            // Only members that cover every day so far.
            let range = ForecastEngine.scaledRange(blend: blend, members: ForecastEngine.memberSums(days[...i].map(\.date), c.forecast.ens))
            return RangePoint(time: d.date + "T16:00", blend: blend, perModel: running, lo: range?.lo, hi: range?.hi)
        }
    }

    private static func weather(_ c: MountainContext, _ kind: RangeKind) -> [RangePoint] {
        let now = c.nowKey, block = (Int(now.dropFirst(11).prefix(2)) ?? 0) / 3 * 3
        let from = "\(now.prefix(11))\(block < 10 ? "0" : "")\(block):00"
        func blend(_ h: HourForecast) -> Double? {
            switch kind {
            case .snow: h.snow
            case .temp: h.tempF
            case .wind: h.wind
            case .gust: h.gust
            case .snowLevel: h.freezeFt.map { max(0, $0 - SnowMath.snowBelowFreezeFt) }
            }
        }
        func model(_ w: HourForecast.Weather) -> Double? {
            switch kind { case .snow: nil; case .temp: w.t; case .wind: w.w; case .gust: w.g; case .snowLevel: w.sl }
        }
        func together(_ values: [Double]) -> Double? { kind == .gust ? values.max() : SnowMath.mean(values) }
        var bins: [[HourForecast]] = []
        for h in c.upcoming.prefix(15).flatMap(\.hours) where h.time >= from {
            if let last = bins.last?.last, last.date == h.date, last.hour / 3 == h.hour / 3 { bins[bins.count - 1].append(h) } else { bins.append([h]) }
        }
        return bins.map { hours in
            var perModel: [ModelID: Double] = [:]
            for m in ModelID.allCases { perModel[m] = together(hours.compactMap { $0.perWeather[m].flatMap(model) }) }
            return RangePoint(time: hours[0].time, blend: together(hours.compactMap(blend)), perModel: perModel, lo: nil, hi: nil)
        }
    }

    /// A round axis step that gives 6 gridlines or fewer up to `maximum`.
    static func niceStep(_ maximum: Double) -> Double {
        [1, 2, 3, 4, 6, 12, 24, 36, 48, 60, 120, 240].first { maximum / $0 <= 6 } ?? (maximum / 6).rounded(.up)
    }
}
