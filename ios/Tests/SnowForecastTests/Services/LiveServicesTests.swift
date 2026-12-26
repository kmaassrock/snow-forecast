import XCTest

/// One real request per service, to notice when a source changes shape. Skipped unless asked for:
/// TEST_RUNNER_LIVE_SERVICES=1 xcodebuild … -only-testing:SnowForecastTests/LiveServicesTests test
final class LiveServicesTests: XCTestCase {
    private let live = Services.live(), now = Date.now
    override func setUpWithError() throws { try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_SERVICES"] == "1", "needs the network") }
    private func note(_ s: String) { print("LIVE \(s)") }

    func testForecast() async throws {
        let r = try resort("purgatory"), repo = LiveForecastRepository(http: URLSessionHTTPClient(), feeds: live.feeds, cache: ForecastCache(folder: scratchFolder()))
        var seen: [String] = [], last: Forecast?
        for try await u in repo.updates(r, .mid, policy: .force) {
            switch u {
            case .saved: seen.append("saved")
            case .partial(let f): seen.append("partial"); last = f
            case .models(let f, _): seen.append("models"); last = f
            case .range(let f): seen.append("range"); last = f
            case .rangeUnavailable: seen.append("no range")
            }
        }
        let f = try XCTUnwrap(last)
        note("forecast: \(seen), \(f.days.count) days, missing \(f.missing.map(\.name)), range \(f.hasEnsemble)")
        XCTAssertGreaterThan(f.days.filter { !$0.past }.count, 10); XCTAssertEqual(f.missing, [])
        let past = try await repo.pastWeather(r, .mid), runs = try await repo.previousRuns(r, .mid)
        note("past weather \(past.time.count) h, previous runs \(runs.series.count) columns")
        XCTAssertGreaterThan(past.series["snowfall"]?.compactMap { $0 }.count ?? 0, 300); XCTAssertTrue(runs.series.keys.contains { $0.contains("previous_day1") })
    }
    func testFeeds() async throws {
        let up = await live.feeds.load(.upcoming, policy: .force), roads = await live.feeds.load(.roads, policy: .force), reports = await live.feeds.load(.reports, policy: .force), trend = await live.feeds.load(.trend, policy: .force)
        note("feeds: upcoming \(up?.value.resorts.count ?? -1) \(up.map { "\($0.origin)" } ?? ""), roads \(roads?.value.mountains.count ?? -1), reports \(reports?.value.resorts.count ?? -1), trend \(trend != nil)")
        XCTAssertEqual(up?.origin, .network); XCTAssertGreaterThan(up?.value.resorts.count ?? 0, 100); XCTAssertEqual(roads?.origin, .network); XCTAssertEqual(reports?.origin, .network); XCTAssertEqual(trend?.origin, .network)
    }
    func testStations() async throws {
        let r = try resort("purgatory"), s = try XCTUnwrap(r.stations.first { $0.source == .snotel }), report = try await live.stations.report(r, station: s, now: now)
        note("SNOTEL \(s.name): depth \(report?.depth ?? -1), 24 h \(report?.h24 ?? -1), season \(report?.season ?? -1), normal \(report?.pctNormal ?? -1)%")
        XCTAssertNotNil(report?.depth)
        let sierra = try XCTUnwrap(BundledDataLoader.resorts.first { $0.stationChoices.contains { $0.source == .cdec } }), rows = await live.stations.nearby(sierra, now: now)
        for row in rows { note("nearby \(sierra.id): \(row.station.source) \(row.kind) depth \(row.depth ?? -1), 24 h \(row.d24 ?? -99)") }
        XCTAssertTrue(rows.contains { $0.depth != nil })
        let canadian = try XCTUnwrap(BundledDataLoader.resorts.flatMap(\.stationChoices).first { $0.source == .eccc }), depths = try await live.stations.seasonDepths(canadian, from: "2024-09-30", to: "2025-06-30")
        note("Environment Canada \(canadian.name): \(depths.count) days"); XCTAssertGreaterThan(depths.count, 0)
    }
    func testWeatherService() async throws {
        let r = try resort("purgatory"), alerts = try await live.weather.alerts(r, now: now), notes = try await live.weather.discussion(r, now: now)
        note("NWS \(notes.cwa) \(notes.office): \(notes.sections.map(\.title)), \(alerts.count) alerts"); XCTAssertFalse(notes.sections.isEmpty)
    }
    func testAvalancheAndRadar() async throws {
        let zone = try await live.avalanche.zone(try resort("purgatory")), frames = try await live.radar.frames(now: now)
        note("avalanche: \(zone?.name ?? "none") level \(zone?.level ?? -9), advice \(zone?.advice != nil); radar \(frames.count) frames")
        XCTAssertNotNil(zone); XCTAssertEqual(frames.count, 5)
    }
    func testPlacesAndDriveTimes() async throws {
        let found = try await live.routing.places(matching: "Durango"), town = try XCTUnwrap(found.first), d = try await live.routing.driveTimes(from: town, accuracy: nil, resorts: BundledDataLoader.resorts, now: now)
        note("places: \(found.map(\.label)); \(d.times.count) drive times, Purgatory \((d.times["purgatory"] ?? 0) / 60) min"); XCTAssertGreaterThan(d.times.count, 50)
    }
}
