import CoreLocation
import Foundation
import Observation

@MainActor @Observable final class OverviewStore {               // upcoming.json with station picks applied + seasons.json
    private(set) var upcoming: UpcomingFeed?
    private(set) var fetchedAt: Date?
    private(set) var seasons: SeasonsFeed?
    @ObservationIgnored private var published: UpcomingFeed?     // as downloaded; picks are always applied to this, never to `upcoming`
    @ObservationIgnored private let feeds: any FeedRepository
    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored private let settings: LocalSettingsStore
    init(feeds: any FeedRepository, catalog: Catalog, settings: LocalSettingsStore) { self.feeds = feeds; self.catalog = catalog; self.settings = settings }
    /// Draws the copy on the phone first, then whatever the network adds. A failed check leaves everything as it was.
    func refresh(_ policy: RefreshPolicy) async {
        if published == nil, let saved = await feeds.current(.upcoming), published == nil { publish(saved) }
        if seasons == nil { seasons = await feeds.current(.seasons)?.value }
        guard policy != .cacheOnly else { return }
        async let freshSeasons = feeds.load(.seasons, policy: policy)
        if let fresh = await feeds.load(.upcoming, policy: policy) { publish(fresh) }
        if let fresh = await freshSeasons { seasons = fresh.value }
    }
    private func publish(_ loaded: Loaded<UpcomingFeed>) {
        published = loaded.value; fetchedAt = loaded.fetchedAt
        reapplyStationPicks()
    }
    /// After "Measured at" changes: recomputes `upcoming` from the published feed. No network.
    func reapplyStationPicks() { upcoming = published.map { UpcomingAnalyzer.applying(stationPicks: settings.stationPicks, to: $0, catalog: catalog) } }
    func entry(_ id: String) -> ResortUpcoming? { upcoming?.resorts[id] }
}
@MainActor @Observable final class MountainExtrasStore {         // the open mountain's non-forecast data
    private(set) var station: StationReport?
    private(set) var report: ResortReport?                       // nil once 36 h old
    private(set) var trend: ForecastTrendFeed?
    private(set) var alerts: [WeatherAlert] = []
    private(set) var discussion: ForecastDiscussion?             // Summary shows its headline, Daily the whole text
    @ObservationIgnored private let feeds: any FeedRepository
    @ObservationIgnored private let settings: LocalSettingsStore
    @ObservationIgnored private let stations: any StationRepository
    @ObservationIgnored private let weather: any WeatherServiceRepository
    init(feeds: any FeedRepository, settings: LocalSettingsStore, stations: any StationRepository, weather: any WeatherServiceRepository) {
        self.feeds = feeds; self.settings = settings; self.stations = stations; self.weather = weather
    }

    private struct SeenAlerts { let at: Date, alerts: [WeatherAlert] }
    private var seenAlerts: [String: SeenAlerts] = [:]           // memory only: a warning is never shown from disk
    @ObservationIgnored private var resortID: String?            // answers for any other mountain are dropped
    @ObservationIgnored private var stationID: String?
    private static let alertLife: TimeInterval = 3600, reportLife: TimeInterval = 36 * 3600

    /// Each part lands on its own; one that fails is left out without touching the rest (02 §5).
    func load(_ r: Resort, policy: RefreshPolicy) async {
        if resortID != r.id {
            resortID = r.id; stationID = nil
            station = nil; report = nil; discussion = nil
            alerts = recentAlerts(r.id)
        }
        async let report: Void = loadReport(r, policy)
        async let trend: Void = loadTrend(policy)
        if policy == .cacheOnly { _ = await (report, trend); return }
        async let station: Void = reloadStation(r)
        async let alerts: Void = loadAlerts(r)
        async let discussion: Void = loadDiscussion(r)
        _ = await (report, trend, station, alerts, discussion)
    }

    /// After "Measured at" changes: refetches only `station`, from the newly picked station.
    func reloadStation(_ resort: Resort) async {
        guard resort.id == resortID else { return }
        let choices = resort.stationChoices, picked = settings.stationPicks[resort.id]
        guard let s = choices.first(where: { $0.id == picked }) ?? choices.first else { stationID = nil; station = nil; return }
        if stationID != s.id { stationID = s.id; station = nil }
        let answer = try? await stations.report(resort, station: s, now: .now)
        if let answer, resortID == resort.id, stationID == s.id { station = answer }
    }

    /// Favorites; already-fetched alerts only, at most an hour old. Never asks the network.
    func warningBadge(_ resortID: String) -> WeatherAlert? { recentAlerts(resortID).first { $0.kind == .warning } }

    private func recentAlerts(_ id: String, now: Date = .now) -> [WeatherAlert] {
        guard let seen = seenAlerts[id], now.timeIntervalSince(seen.at) < Self.alertLife else { return [] }
        return seen.alerts.filter { ($0.ends ?? .distantFuture) > now }
    }
    private func loadReport(_ r: Resort, _ policy: RefreshPolicy) async {
        let loaded = policy == .cacheOnly ? await feeds.current(.reports) : await feeds.load(.reports, policy: policy)
        guard resortID == r.id, let loaded else { return }
        report = loaded.value.resorts[r.id].flatMap { e in
            Self.date(e.fetchedAt).map { Date.now.timeIntervalSince($0) < Self.reportLife } == true ? e : nil
        }
    }
    private func loadTrend(_ policy: RefreshPolicy) async {
        if let loaded = policy == .cacheOnly ? await feeds.current(.trend) : await feeds.load(.trend, policy: policy) { trend = loaded.value }
    }
    private func loadAlerts(_ r: Resort) async {
        guard Self.hasNWS(r) else { return }
        if let found = try? await weather.alerts(r, now: .now) { seenAlerts[r.id] = SeenAlerts(at: .now, alerts: found) }
        if resortID == r.id { alerts = recentAlerts(r.id) }
    }
    private func loadDiscussion(_ r: Resort) async {
        guard Self.hasNWS(r), let found = try? await weather.discussion(r, now: .now), resortID == r.id else { return }
        discussion = found
    }
    private static func hasNWS(_ r: Resort) -> Bool { !["BC", "AB", "QC"].contains(r.state) }
    private static func date(_ s: String) -> Date? {
        (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(s, strategy: .iso8601))
    }
}
@MainActor @Observable final class DriveStore {
    private(set) var isWorking = false
    private(set) var error: String?
    @ObservationIgnored private let routing: any RoutingRepository
    @ObservationIgnored private let location: any LocationProviding
    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored private let settings: LocalSettingsStore // results land in settings.drive
    init(routing: any RoutingRepository, location: any LocationProviding, catalog: Catalog, settings: LocalSettingsStore) {
        self.routing = routing; self.location = location; self.catalog = catalog; self.settings = settings
    }

    /// Keeps the times even from a rough fix, but says so in `error` (02 §4.9), so the sheet can offer a town instead.
    func useCurrentLocation() async {
        await work {
            let fix = try await location.current(), accuracy = fix.horizontalAccuracy >= 0 ? fix.horizontalAccuracy : nil
            let lat = Self.rounded(fix.coordinate.latitude), lon = Self.rounded(fix.coordinate.longitude)
            let here = Place(lat: lat, lon: lon, label: "\(WebMath.fixed(lat, 2)), \(WebMath.fixed(lon, 2))")
            settings.drive = try await routing.driveTimes(from: here, accuracy: accuracy, resorts: catalog.resorts, now: .now)
            if let accuracy, accuracy > 3000 { error = "Your iPhone only knows your location roughly, so type your town for better times." }
        }
    }
    func use(_ place: Place) async {
        await work {
            let near = Place(lat: Self.rounded(place.lat), lon: Self.rounded(place.lon), label: place.label)
            settings.drive = try await routing.driveTimes(from: near, accuracy: nil, resorts: catalog.resorts, now: .now)
        }
    }
    func clear() { settings.drive = nil; error = nil }

    /// About 1 km, and always before anything leaves the phone.
    private static func rounded(_ degrees: Double) -> Double { WebMath.round(degrees * 100) / 100 }
    private func work(_ job: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true; error = nil
        defer { isWorking = false }
        do { try await job() } catch is CancellationError {} catch let e { error = message(e) }
    }
    private func message(_ e: Error) -> String {
        if (e as? CLError)?.code == .denied { return "Location permission was denied. You can type your town or ZIP code instead." }
        if e is CLError { return "Couldn't find your location. You can type your town or ZIP code instead." }
        return e as? ServiceError == .offline ? "Couldn't get drive times. Check your connection and try again." : "Couldn't get drive times. Try again in a minute."
    }
}
