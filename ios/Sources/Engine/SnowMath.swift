import Foundation

enum SnowPhysics {
    static func ratio(tMaxC: Double, windMph: Double) -> Double {
        var slr = 12 + (271.16 - (tMaxC + 273.15))
        slr = min(18, max(4, slr))
        if windMph > 15 { slr *= max(0.75, 1 - (windMph - 15) * 0.01) } // after the clamp, so this can go under 4
        return slr
    }
    static func waterMm(snowfallCm: Double, precipMm: Double?) -> Double { min(snowfallCm / 0.7, precipMm ?? .infinity) }
    static func wetBulbF(tempF: Double?, rh: Double?) -> Double? {
        guard let tempF, let rh, rh > 0 else { return nil }
        let T = (tempF - 32) * 5 / 9, RH = min(99, max(5, rh)), t = max(-20, T)
        let stull = t * atan(0.151977 * (RH + 8.313659).squareRoot()) + atan(t + RH) - atan(RH - 1.676331)
            + 0.00391838 * pow(RH, 1.5) * atan(0.023101 * RH) - 4.686035
        return min(T, T - (t - stull)) * 9 / 5 + 32
    }
}

enum SnowMath {
    static let liftsOpen = 9, liftsClose = 16, powderDayInches = 6.0, snowBelowFreezeFt = 1000.0
    enum SnowType: String, Codable, Sendable { case wet = "t-wet", med = "t-med", light = "t-light", dry = "t-dry" }
    static func snowType(_ slr: Double) -> SnowType { slr < 8 ? .wet : slr < 11.5 ? .med : slr < 15 ? .light : .dry }
    /// Straight line between the two nearest values. `sorted` must be in ascending order.
    static func percentile(_ sorted: [Double], _ p: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let i = Double(sorted.count - 1) * p, lo = i.rounded(.down), hi = i.rounded(.up)
        return sorted[Int(lo)] + (sorted[Int(hi)] - sorted[Int(lo)]) * (i - lo)
    }
    /// Each hour counts by its wind speed, so 350° and 10° average to north, not south. A calm hour still counts a little.
    static func averageDirection(_ hours: [HourForecast]) -> Double? {
        guard !hours.isEmpty else { return nil }
        func part(_ f: (Double) -> Double) -> Double { sum(hours) { ($0.wind == 0 ? 0.01 : $0.wind) * f($0.dir * .pi / 180) } }
        return (atan2(part(sin), part(cos)) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
    /// kmBetween: great-circle distance.
    static func distanceKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let p = Double.pi / 180, a = sin((lat2 - lat1) * p / 2), b = sin((lon2 - lon1) * p / 2)
        return 12742 * asin((a * a + cos(lat1 * p) * cos(lat2 * p) * b * b).squareRoot())
    }
}

extension SnowMath.SnowType {
    var label: String {
        switch self { case .wet: "Heavy, wet"; case .med: "Medium density"; case .light: "Light"; case .dry: "Light & dry powder" }
    }
}
