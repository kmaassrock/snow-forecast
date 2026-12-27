import SwiftUI

extension StakeBars.Bar {
    /// `inches` is the whole day; `fell` is set for today only.
    static func forecast(_ d: DayForecast, _ c: MountainContext) -> Self {
        let kinds = Set(ScoringEngine.flags(d).map(\.key))
        var flags = ["rain", "mix"].filter(kinds.contains)
        if kinds.contains("gust") || ScoringEngine.windHold(liftGust: d.liftGust ?? d.gust) != nil { flags.append("wind") }
        return Self(date: d.date, inches: d.snow, fell: d.date == c.forecast.todayStr ? ScoringEngine.fallen(d, c) : 0,
                    type: d.slr.map { SnowMath.snowType($0).rawValue }, flakes: ScoringEngine.powderQuality(d)?.flakes ?? 0, measured: false, flags: flags)
    }
    /// upcoming.json's `snow` is only what's still to come, so the fallen part is added back.
    static func upcoming(_ d: UpcomingDay) -> Self {
        let fell = d.fell ?? 0
        return Self(date: d.date, inches: d.snow + fell, fell: fell, type: d.q, flakes: 0, measured: false)
    }
}

extension SnowTheme.C {
    static func model(_ id: ModelID) -> Color { model(id.rawValue) }
    static func snowType(slr: Double?) -> Color { snowType(slr.map { SnowMath.snowType($0).rawValue }) }
    static func alert(_ kind: WeatherAlert.Kind) -> (ink: Color, fill: Color) {
        switch kind {
        case .warning: (nwsWarning, nwsWarningFill)
        case .watch: (nwsWatch, nwsWatchFill)
        case .advisory: (nwsAdvisory, nwsAdvisoryFill)
        case .statement: (nwsStatement, nwsStatementFill)
        }
    }
}

extension ModelID {
    /// Reference models are told apart by dash, not color (02 §1.2). The blend line is `ink` at 3pt.
    var lineStyle: StrokeStyle {
        switch self {
        case .aifs: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 3])
        case .aigfs: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 3])
        default: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
        }
    }
}
