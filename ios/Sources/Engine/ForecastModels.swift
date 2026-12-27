import Foundation

enum ModelID: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable, Hashable {   // case order = web MODELS order
    case hrrr = "ncep_hrrr_conus", nbm = "ncep_nbm_conus", ecmwf = "ecmwf_ifs", gfs = "gfs_global"
    case gem = "gem_seamless", icon = "icon_seamless", ukmo = "ukmo_seamless"
    case aifs = "ecmwf_aifs025_single", aigfs = "ncep_aigfs025"
    var isReference: Bool { self == .aifs || self == .aigfs }        // shown, never blended
}

/// Raw Open-Meteo hourly block. Keys look like "snowfall_gfs_global" or "snowfall_member01_ncep_gefs_seamless".
struct OpenMeteoHourly: Sendable { var time: [HourKey]; var series: [String: [Double?]] }

struct HourForecast: Codable, Hashable, Sendable {
    struct Weather: Codable, Hashable, Sendable { var t: Double?, w: Double?, g: Double?, sl: Double? }   // °F, mph, mph, ft
    let time: HourKey, date: DayKey, skiDate: DayKey, hour: Int
    var isEmpty: Bool                                   // no blend model reached this hour
    var perModel: [ModelID: Double], perRain: [ModelID: Double], perWeather: [ModelID: Weather]
    var nModels: Int, feelsF: Double, rh: Double, snow: Double, swe: Double, rain: Double   // snow in; swe, rain mm
    var tempF: Double, wind: Double, gust: Double, cloud: Double, dir: Double, freezeFt: Double?, pop: Int?
}
struct SnowRange: Codable, Hashable, Sendable { let lo: Double, hi: Double, p50: Double, n: Int }
extension Format { static func range(_ r: SnowRange?) -> String { r.map { range(lo: $0.lo, hi: $0.hi) } ?? "–" } }   // here, not in Shared: the widget has no Engine

struct DayForecast: Codable, Hashable, Identifiable, Sendable {
    let date: DayKey; var hours: [HourForecast]; let past: Bool
    var snow: Double, swe: Double, rainIn: Double, slr: Double?, overnight: Double, lifts: Double, fallen: Double
    var hi: Double, lo: Double, feelsHi: Double, feelsLo: Double, rh: Double, wind: Double, gust: Double, liftGust: Double?
    var dir: Double?, cloud: Double, snowLevel: Double?
    var perModel: [ModelID: Double], nModels: Int, modelMin: Double?, modelMax: Double?
    var range: SnowRange?, pop: Int?, rawSnow: Double?, leadFactor: Double?
    var id: DayKey { date }
}
/// date -> member key -> ski-day inches.
typealias EnsembleTotals = [DayKey: [String: Double]]

struct Forecast: Codable, Sendable {
    static let schemaVersion = 1                        // bump to invalidate ForecastCache
    let resortID: String, elevation: Elevation
    var days: [DayForecast], ens: EnsembleTotals, todayStr: DayKey, hasEnsemble: Bool
    var missing: [ModelID]                              // blend models that failed or are still loading
    var fetchedAt: Date
}

/// What every scoring function needs besides the day itself. `now` is always injected.
struct MountainContext: Sendable {
    let resort: Resort, forecast: Forecast, now: Date
    var nowKey: HourKey { WebMath.nowLocalHour(resort.tz, now: now) }
    var todayIndex: Int? { forecast.days.firstIndex { $0.date == forecast.todayStr } }
    var upcoming: ArraySlice<DayForecast> { forecast.days[(todayIndex ?? 0)...] }
}
