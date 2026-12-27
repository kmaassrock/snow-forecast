import Foundation

/// core.js correctForLead. Past forecasts promised too much on snowy days, so snow is scaled by how many days ahead it is.
/// From day 5 it also leans on the ensemble median: a tenth more each day, up to 80% from day 12.
enum LeadCorrection {                                            // mutates days AND their hours
    static let defaultFactors: [Int: Double] = [1: 0.85, 2: 0.87, 3: 0.91, 4: 0.89, 5: 0.89, 6: 0.87, 7: 0.84]

    static func apply(to days: inout [DayForecast], ens: EnsembleTotals, todayStr: DayKey, leadBias: LeadBiasFeed?) {
        guard let today = days.firstIndex(where: { $0.date == todayStr }) else { return }
        var factors = defaultFactors
        for (lead, f) in leadBias?.factors ?? [:] { if let lead = Int(lead) { factors[lead] = f } }
        for i in today..<days.count where days[i].snow >= 0.05 {
            let day = days[i], lead = max(1, i - today)          // today counts as 1
            let factor = factors[lead] ?? factors[7] ?? 1
            let strength = min(1, max(0, (day.swe - 1) / 3))     // none at 1 mm of water, full at 4 mm
            var target = day.snow * (1 - (1 - factor) * strength)
            let members = (ens[day.date].map { Array($0.values) } ?? []).sorted()
            if lead >= 5, members.count >= 10, let median = SnowMath.percentile(members, 0.5) {
                let blendShare = max(0.2, 1 - 0.1 * Double(lead - 4))
                target = blendShare * target + (1 - blendShare) * median
            }
            let k = target / day.snow                            // above 1 when the median is higher than the blend; not limited
            days[i].rawSnow = day.snow
            days[i].leadFactor = k
            days[i].snow *= k; days[i].overnight *= k; days[i].lifts *= k; days[i].swe *= k; days[i].fallen *= k
            for h in days[i].hours.indices { days[i].hours[h].snow *= k; days[i].hours[h].swe *= k }
            days[i].range = ForecastEngine.scaledRange(blend: days[i].snow, members: members)
        }
    }
}
