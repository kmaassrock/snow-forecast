import Foundation

struct RoadsFeed: Codable, Sendable {
    struct Road: Codable, Hashable, Sendable { let road: String, status: String, severity: Int?, at: String, checked: String, since: String?, where_: String?, detail: String?, source: String, url: String
        enum CodingKeys: String, CodingKey { case road, status, severity, at, checked, since, where_ = "where", detail, source, url } }
    let generated: String, mountains: [String: [Road]]
}
struct TrailMapsFeed: Codable, Sendable {
    struct Map: Codable, Hashable, Identifiable, Sendable { let id: Int, year: Int, img: String, w: Double, h: Double, artist: String?, area: Int }
    struct Entry: Codable, Sendable { let maps: [Map] }
    let updated: String, resorts: [String: Entry]
}
struct AboutFeed: Codable, Sendable {
    struct Fact<V: Codable & Hashable & Sendable>: Codable, Hashable, Sendable { let value: V, source: String, lifts: Double? }
    struct Terrain: Codable, Hashable, Sendable { let beginner: Double, intermediate: Double, advanced: Double, expert: Double }
    struct Airport: Codable, Hashable, Sendable { let name: String, iata: String, miles: Double }
    struct Facts: Codable, Sendable { let top: Fact<Double>?, base: Fact<Double>?, vertical: Fact<Double>?, runs: Fact<Double>?, lifts: Fact<Double>?, acres: Fact<Double>?
        let snowfall: Fact<Double>?, town: Fact<String>?, terrain: Fact<Terrain>?, airport: Fact<Airport>?, bigAirport: Fact<Airport>? }
    struct Wiki: Codable, Hashable, Sendable { let title: String, url: String }
    struct Entry: Codable, Sendable { let wiki: Wiki?, facts: Facts }
    let resorts: [String: Entry]
}
/// cdec.json (fixed PST) and stations-extra.json (UTC when `utc`). Readings are [time, inches or °F] pairs.
struct StationFeed: Decodable, Sendable {
    struct Reading: Decodable, Hashable, Sendable { let time: String, value: Double?
        init(from d: Decoder) throws { var c = try d.unkeyedContainer(); time = try c.decode(String.self); value = try c.decodeIfPresent(Double.self) } }
    struct Station: Decodable, Sendable { let hourly: [Reading]?, daily: [DayKey: Double]?, snowfall: [DayKey: Double]?, swe: Double?, temp: Reading?, down: Bool?, readAt: String?, season: Double?, utc: Bool? }
    let generated: String, stations: [String: Station]
}
struct StationHistoryFeed: Codable, Sendable { let generated: String, stations: [String: [DayKey: Double]] }

private let min10 = 600.0, hours6 = 21_600.0, week = 604_800.0
extension Feed where Value == ReportsFeed { static var reports: Self { .init(path: "data/reports.json", maxAge: min10, bundled: false) } }
extension Feed where Value == RoadsFeed { static var roads: Self { .init(path: "data/roads.json", maxAge: 1800, bundled: false, saved: false) } }
extension Feed where Value == StationFeed {
    static var cdec: Self { .init(path: "data/cdec.json", maxAge: min10, bundled: false) }
    static var extraStations: Self { .init(path: "data/stations-extra.json", maxAge: min10, bundled: false) }
}
extension Feed where Value == StationHistoryFeed {
    static var cdecHistory: Self { .init(path: "data/cdec-history.json", maxAge: week, bundled: true) }
    static var extraHistory: Self { .init(path: "data/stations-extra-history.json", maxAge: week, bundled: true) }
}
extension Feed where Value == ForecastTrendFeed { static var trend: Self { .init(path: "data/forecast-trend.json", maxAge: hours6, bundled: false) } }
extension Feed where Value == StormCheckFeed { static var stormCheck: Self { .init(path: "data/storm-check.json", maxAge: hours6, bundled: true) } }
extension Feed where Value == ScoreboardFeed { static var scoreboard: Self { .init(path: "data/scoreboard.json", maxAge: hours6, bundled: true) } }
extension Feed where Value == SeasonsFeed { static var seasons: Self { .init(path: "data/seasons.json", maxAge: hours6, bundled: true) } }
extension Feed where Value == SeasonNormalsFeed { static var seasonNormals: Self { .init(path: "data/season-normals.json", maxAge: week, bundled: true) } }
extension Feed where Value == TrailMapsFeed { static var trailMaps: Self { .init(path: "data/trail-maps.json", maxAge: week, bundled: true) } }
extension Feed where Value == AboutFeed { static var about: Self { .init(path: "data/about.json", maxAge: week, bundled: true) } }
