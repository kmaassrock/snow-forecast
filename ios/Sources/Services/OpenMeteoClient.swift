import Foundation

extension OpenMeteoHourly: Decodable {
    private struct Key: CodingKey { let stringValue: String; var intValue: Int? { nil }; init(stringValue: String) { self.stringValue = stringValue }; init?(intValue: Int) { nil } }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        var time: [HourKey] = [], series: [String: [Double?]] = [:]
        for key in c.allKeys { if key.stringValue == "time" { time = try c.decode([String].self, forKey: key) } else { series[key.stringValue] = try c.decode([Double?].self, forKey: key) } }
        guard !time.isEmpty, series.allSatisfy({ $0.value.count == time.count }) else { throw ServiceError.badData }
        self.init(time: time, series: series)
    }
    /// Model groups side by side. Lined up by hour, so an answer that started a day later (asked just after midnight) still fits.
    static func merged(_ parts: [OpenMeteoHourly]) -> OpenMeteoHourly? {
        guard var all = parts.first else { return nil }
        for part in parts.dropFirst() {
            if part.time == all.time { all.series.merge(part.series) { _, new in new }; continue }
            let at = Dictionary(part.time.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            for (key, values) in part.series { all.series[key] = all.time.map { at[$0].flatMap { values[$0] } } }
        }
        return all
    }
}

/// Every Open-Meteo weather request. 30 s and 3 tries each; answers are decoded off the main actor.
struct OpenMeteoClient: Sendable {
    let http: any HTTPClient
    private struct Answer: Decodable { let hourly: OpenMeteoHourly }

    /// Asked for side by side, so a slow or broken model only holds up its own group (core.js MODEL_GROUPS).
    static let groups: [[ModelID]] = [[.hrrr, .nbm], [.ecmwf, .gfs], [.gem, .icon, .ukmo, .aifs, .aigfs]]
    private static let forecastHours = "temperature_2m,precipitation,snowfall,temperature_700hPa,freezing_level_height,cloud_cover,wind_speed_10m,wind_gusts_10m,wind_direction_10m,apparent_temperature,relative_humidity_2m"
    private static let snowHours = "temperature_2m,precipitation,snowfall,wind_speed_10m"

    /// Without the models left out at this mountain.
    static func groups(for r: Resort) -> [[ModelID]] { groups.map { $0.filter { !$0.hideAt.contains(r.id) } }.filter { !$0.isEmpty } }

    /// The 15-day forecast for these models. Keys always end in the model's name, even when only one was asked for.
    func forecast(_ r: Resort, _ e: Elevation, models: [ModelID]) async throws -> OpenMeteoHourly {
        var hourly = try await get("https://api.open-meteo.com/v1/forecast", r, e, hourly: Self.forecastHours, models: models.map(\.rawValue), days: 15, past: 3)
        if models.count == 1 {                                   // Open-Meteo leaves the name off then
            hourly.series = Dictionary(uniqueKeysWithValues: hourly.series.map { ("\($0.key)_\(models[0].rawValue)", $0.value) })
        }
        return hourly
    }
    func ensemble(_ r: Resort, _ e: Elevation) async throws -> OpenMeteoHourly {
        try await get("https://ensemble-api.open-meteo.com/v1/ensemble", r, e, hourly: Self.snowHours, models: ["gfs_seamless", "ecmwf_ifs025"], days: 15, past: 3)
    }
    /// ECMWF only; its keys carry no model name. Open-Meteo's own pick leans on HRRR, whose past hours hold almost no precipitation.
    func pastWeather(_ r: Resort, _ e: Elevation) async throws -> OpenMeteoHourly {
        try await get("https://api.open-meteo.com/v1/forecast", r, e, hourly: Self.snowHours, models: [ModelID.ecmwf.rawValue], days: 1, past: 15)
    }
    /// All nine models, hidden ones too, as on the web.
    func previousRuns(_ r: Resort, _ e: Elevation) async throws -> OpenMeteoHourly {
        try await get("https://previous-runs-api.open-meteo.com/v1/forecast", r, e, hourly: "snowfall,snowfall_previous_day1,snowfall_previous_day2",
                      models: ModelID.allCases.map(\.rawValue), days: 7, past: nil)
    }

    private func get(_ base: String, _ r: Resort, _ e: Elevation, hourly: String, models: [String], days: Int, past: Int?) async throws -> OpenMeteoHourly {
        var url = URL(base, query: ["latitude": "\(r.lat)", "longitude": "\(r.lon)", "elevation": "\(r.elevations[e])", "hourly": hourly,
                                    "models": models.joined(separator: ","), "forecast_days": "\(days)", "timezone": r.tz])
        if let past { url.append(queryItems: [URLQueryItem(name: "past_days", value: "\(past)"), URLQueryItem(name: "wind_speed_unit", value: "mph")]) }
        return try await http.json(Answer.self, url, timeout: 30, tries: 3).hourly
    }
}
