import Foundation
import CoreLocation

enum RefreshPolicy: Sendable { case cacheOnly, ifStale, force }

enum ForecastUpdate: Sendable {
    case saved(Forecast)                 // from disk, drawn at once
    case partial(Forecast)               // some model groups in after 6 s; .missing names the rest
    case models(Forecast, rangePending: Bool)
    case range(Forecast)                 // ensemble landed; terminal
    case rangeUnavailable                // ensemble failed or took over 15 s; terminal
}

protocol ForecastRepository: Sendable {
    func saved(_ resort: Resort, _ elevation: Elevation) async -> Forecast?
    /// Mountain page: three model groups + ensemble. Finishes after a terminal event; throws only if no model loaded.
    func updates(_ resort: Resort, _ elevation: Elevation, policy: RefreshPolicy) -> AsyncThrowingStream<ForecastUpdate, Error>
    /// Favorites, Compare: one request, no ensemble.
    func light(_ resort: Resort, _ elevation: Elevation, policy: RefreshPolicy) async throws -> Forecast
    func pastWeather(_ resort: Resort, _ elevation: Elevation) async throws -> OpenMeteoHourly
    func previousRuns(_ resort: Resort, _ elevation: Elevation) async throws -> OpenMeteoHourly
}

/// One hosted JSON file: where it lives, how long before asking again, whether a copy ships in the app, whether it may be kept on disk.
struct Feed<Value: Decodable & Sendable>: Sendable { let path: String, maxAge: TimeInterval, bundled: Bool; var saved = true }
struct Loaded<Value: Sendable>: Sendable {
    enum Origin: Sendable { case network, disk, bundle }
    let value: Value, fetchedAt: Date?, origin: Origin          // fetchedAt nil for the bundled seed
}
extension Feed where Value == UpcomingFeed { static var upcoming: Self { .init(path: "data/upcoming.json", maxAge: 600, bundled: false) } }
extension Feed where Value == CalibrationFeed { static var calibration: Self { .init(path: "data/calibration.json", maxAge: 6 * 3600, bundled: true) } }
extension Feed where Value == LeadBiasFeed { static var leadBias: Self { .init(path: "data/lead-bias.json", maxAge: 6 * 3600, bundled: true) } }

protocol FeedRepository: Sendable {
    /// Best copy on the phone: the newer of disk and bundle by `generated` or `updated`. Never touches the network.
    func current<V>(_ feed: Feed<V>) async -> Loaded<V>?
    /// .ifStale revalidates with If-None-Match once past maxAge; falls back to current() on any failure.
    func load<V>(_ feed: Feed<V>, policy: RefreshPolicy) async -> Loaded<V>?
}

enum ServiceError: Error, Equatable, Sendable { case offline, timeout, http(Int), badData, noStation, noOffice }

protocol HTTPClient: Sendable { func data(_ url: URL, headers: [String: String], timeout: TimeInterval, tries: Int) async throws -> (Data, HTTPURLResponse) }

struct WeatherAlert: Hashable, Identifiable, Sendable {
    enum Kind: Int, Sendable { case statement, advisory, watch, warning }
    let id: String, event: String, kind: Kind, severity: String, onset: Date?, ends: Date?
    let headline: String, description: String, instruction: String, sender: String, web: String
}
struct ForecastDiscussion: Hashable, Sendable {                  // nws.js parseAfd
    enum Block: Hashable, Sendable { case paragraph(String), heading(String), preformatted(String), list([String]) }
    struct Section: Hashable, Sendable { let key: String, title: String, sub: String, issued: String, blocks: [Block] }
    let cwa: String, office: String, issued: Date?, sections: [Section], watches: [String]?, isStale: Bool
}
struct AvalancheZone: Sendable { let name: String, center: String, level: Int, offSeason: Bool, colorHex: String?, advice: AttributedString?, link: URL? }
struct RadarFrame: Hashable, Sendable { let time: Date, urlTemplate: String }
struct Place: Hashable, Sendable { let lat: Double, lon: Double, label: String }
struct NearbyStationRow: Sendable, Identifiable {                // Kind.missing carries the reason text
    enum Kind: Sendable { case hourly, mixed, daily, missing(String) }
    let station: Station, kind: Kind, points: [StationReport.Depth], depth: Double?, d24: Double?, d48: Double?, approx24: Bool, approx48: Bool, tempF: Double?
    var id: String { station.id }
}
protocol StationRepository: Sendable {                           // SnotelClient + cdec/extra feeds + Environment Canada
    func report(_ r: Resort, station: Station, now: Date) async throws -> StationReport?
    func seasonDepths(_ s: Station, from: DayKey, to: DayKey) async throws -> [DayKey: Double]
    func nearby(_ r: Resort, now: Date) async -> [NearbyStationRow]
}
protocol WeatherServiceRepository: Sendable {                    // NWSClient; US resorts only
    func alerts(_ r: Resort, now: Date) async throws -> [WeatherAlert]
    func discussion(_ r: Resort, now: Date) async throws -> ForecastDiscussion
}
protocol AvalancheRepository: Sendable { func zone(_ r: Resort) async throws -> AvalancheZone? }
protocol RadarRepository: Sendable { func frames(now: Date) async throws -> [RadarFrame] }
protocol RoutingRepository: Sendable {                           // OSRMClient
    func driveTimes(from p: Place, accuracy: Double?, resorts: [Resort], now: Date) async throws -> DriveTimes
    func places(matching query: String) async throws -> [Place]
}
@MainActor protocol LocationProviding: AnyObject { var status: CLAuthorizationStatus { get }; func current() async throws -> CLLocation }

struct Services: Sendable {
    let forecasts: any ForecastRepository, feeds: any FeedRepository, stations: any StationRepository
    let weather: any WeatherServiceRepository, avalanche: any AvalancheRepository, radar: any RadarRepository, routing: any RoutingRepository
}
