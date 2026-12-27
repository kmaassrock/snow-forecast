import Foundation

/// Snowmaking weather over the night before a ski day, 4 pm to 9 am, when most resorts make snow.
extension ScoringEngine {
    /// Nil with fewer than 12 night hours. `hours` is always the count at 27°F wet bulb or colder.
    static func snowmaking(_ d: DayForecast) -> Snowmaking? {
        let wetBulbs = DayParts(d).night.compactMap { SnowPhysics.wetBulbF(tempF: $0.tempF, rh: $0.rh) }
        guard wetBulbs.count >= 12, let coldest = wetBulbs.min() else { return nil }
        func hours(_ atMost: Double) -> Int { wetBulbs.filter { $0 <= atMost }.count }
        let (key, label) = hours(20) >= 8 ? ("prime", "Prime") : hours(24) >= 6 ? ("good", "Good") : hours(27) >= 4 ? ("marginal", "Marginal") : ("none", "None")
        return Snowmaking(key: key, label: label, hours: hours(27), coldest: coldest)
    }
}
