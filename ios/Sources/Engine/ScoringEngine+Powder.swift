import Foundation

/// Powder ratings, by day and by time of day.
extension ScoringEngine {
    private static let levels: [PowderRating?] = [nil, .init(key: "okay", label: "Okay", flakes: 1), .init(key: "good", label: "Good", flakes: 2),
                                                  .init(key: "excellent", label: "Excellent", flakes: 3)]
    private static func level(_ score: Double) -> Int { score >= 6 ? 3 : score >= 3 ? 2 : score >= 1 ? 1 : 0 }
    /// Best day uses its own value for wet snow (0.75). The web does too, so both stay.
    static func dryFactor(_ slr: Double?, wet: Double = 0.7) -> Double {
        guard let slr, slr != 0 else { return 1 }
        return slr >= 15 ? 1.25 : slr >= 11.5 ? 1.1 : slr >= 8 ? 1 : wet
    }
    private static func windFactor(_ gust: Double) -> Double { gust >= 40 ? 0.7 : gust >= 30 ? 0.85 : 1 }

    /// Snow by first chair counts most. Drier snow scores higher, wind-packed snow lower. Nil under 1".
    static func powderQuality(_ d: DayForecast) -> PowderRating? {
        guard d.snow >= 1 else { return nil }
        return levels[level((d.overnight + 0.5 * d.lifts) * dryFactor(d.slr) * windFactor(d.gust))]
    }

    /// A ski day's hours by when they fall: before lifts open, 9 to noon, noon to 3, and 3 until lifts close.
    struct DayParts {
        var night: [HourForecast] = [], morning: [HourForecast] = [], afternoon: [HourForecast] = [], late: [HourForecast] = []
        var whileOpen: [HourForecast] { morning + afternoon + late }
        init(_ d: DayForecast) {
            for h in d.hours where !h.isEmpty {
                if h.date != d.date || h.hour < SnowMath.liftsOpen { night.append(h) } else if h.hour < 12 { morning.append(h) }
                else if h.hour < 15 { afternoon.append(h) } else { late.append(h) }
            }
        }
    }

    /// First chair, midday and afternoon. Snow since the period before counts in full, earlier snow in part, since it gets skied off.
    static func powderTimes(_ d: DayForecast) -> [PowderPeriod] {
        let p = DayParts(d)
        return [period("first", "First chair", at: "9 am", since: "4 pm", d, [(p.night, 1)]),
                period("midday", "Midday", at: "noon", since: "9 am", d, [(p.night, 0.5), (p.morning, 1)]),
                period("afternoon", "Afternoon", at: "3 pm", since: "noon", d, [(p.night, 0.25), (p.morning, 0.5), (p.afternoon, 1)])]
    }
    private static func period(_ key: String, _ label: String, at: String, since: String, _ d: DayForecast, _ parts: [([HourForecast], Double)]) -> PowderPeriod {
        var snow = 0.0, swe = 0.0, rain = 0.0, gust = 0.0, fresh = 0.0
        for (hours, w) in parts {
            for h in hours {
                snow += w * h.snow; swe += w * h.swe; rain += w * h.rain
                gust = max(gust, h.gust)                         // wind since 4 pm packs every layer still lying there
                if w == 1 { fresh += h.snow }
            }
        }
        let score = snow * dryFactor(swe > 0.25 ? snow / SnowMath.mmToIn(swe) : d.slr) * windFactor(gust)
        // Rain on the snow: mostly rain drops two levels, a mix or more than a trace of rain (0.05") drops one.
        let share = swe + rain > 0 ? rain / (swe + rain) : 0
        let wet = rain < 0.25 ? 0 : share > 0.7 ? 2 : share >= 0.25 || rain >= 1.27 ? 1 : 0
        return PowderPeriod(key: key, label: label, at: at, since: since, rating: levels[max(0, level(score) - wet)], fresh: fresh, gust: gust, wet: wet, score: score)
    }
}
