import XCTest

final class ForecastLoadingTests: XCTestCase {
    private let clock = ISOTime.date("2026-12-23T19:00:00Z")!                // noon in Denver
    private struct NoFeeds: FeedRepository {
        func current<V>(_ feed: Feed<V>) async -> Loaded<V>? { nil }
        func load<V>(_ feed: Feed<V>, policy: RefreshPolicy) async -> Loaded<V>? { nil }
    }
    private enum Ask: Hashable { case group(Int), ensemble, other }
    private static func ask(_ url: URL) -> Ask {
        if url.host() == "ensemble-api.open-meteo.com" { return .ensemble }
        let models = models(url)
        return OpenMeteoClient.groups.firstIndex { models.contains($0.last!.rawValue) || models.contains($0[0].rawValue) }.map(Ask.group) ?? .other
    }
    private static func models(_ url: URL) -> [String] { value(url, "models")?.components(separatedBy: ",") ?? [] }
    private static func value(_ url: URL, _ name: String) -> String? { URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value }

    /// A steady cold snowfall in Open-Meteo's own shape, single-model keys included.
    private static func answer(_ url: URL) -> Data {
        let time = (0..<432).map { WebMath.addDays("2026-12-20", $0 / 24) + String(format: "T%02d:00", $0 % 24) }
        var hourly: [String: Any] = ["time": time]
        let suffixes: [String] = ask(url) == .ensemble
            ? ["ncep_gefs_seamless", "ecmwf_ifs025_ensemble"].flatMap { m in (0..<10).map { ($0 == 0 ? "" : String(format: "_member%02d", $0)) + "_" + m } }
            : models(url).count == 1 ? [""] : models(url).map { "_" + $0 }
        for (i, s) in suffixes.enumerated() {
            for name in value(url, "hourly")!.components(separatedBy: ",") {
                let v: Double = name == "temperature_2m" ? -8 : name == "precipitation" ? 0.5 + 0.02 * Double(i) : name == "snowfall" ? 0.35 + 0.014 * Double(i) : 5
                hourly[name + s] = Array(repeating: v, count: 432)
            }
        }
        return json(["hourly": hourly])
    }
    private func repository(_ http: any HTTPClient, _ cache: ForecastCache? = nil, partial: TimeInterval = 0.25, range: TimeInterval = 0.25, builds: Counter = Counter()) -> LiveForecastRepository {
        let clock = clock
        return LiveForecastRepository(http: http, feeds: NoFeeds(), cache: cache ?? ForecastCache(folder: scratchFolder()), waits: .init(partial: partial, range: range), now: { clock }) {
            builds.next()
            return ForecastEngine.build(resort: $0, elevation: $1, deterministic: $2, ensemble: $3, calibration: $4, leadBias: $5, missing: $6, fetchedAt: $7, now: $7)
        }
    }
    private func names(_ list: [ForecastUpdate]) -> [String] {
        list.map { switch $0 {
            case .saved: "saved"; case .partial(let f): "partial-" + f.missing.map(\.name).joined(separator: ","); case .models(_, let pending): pending ? "models…" : "models"
            case .range: "range"; case .rangeUnavailable: "no range" } }
    }
    private func forecast(_ u: ForecastUpdate) -> Forecast? { switch u { case .saved(let f), .partial(let f), .models(let f, _), .range(let f): f; case .rangeUnavailable: nil } }
    private func collect(_ repo: LiveForecastRepository, _ id: String = "vail", _ policy: RefreshPolicy = .ifStale) async throws -> [ForecastUpdate] {
        var out: [ForecastUpdate] = []
        for try await u in repo.updates(try resort(id), .mid, policy: policy) { out.append(u) }
        return out
    }
    private func numbers(_ f: Forecast?) -> [Double] { f?.days.flatMap { [$0.snow, $0.swe, $0.overnight, $0.leadFactor ?? 0, $0.range?.lo ?? -1, $0.range?.hi ?? -1] } ?? [] }

    // MARK: Order of events

    func testEverythingOnTime() async throws {
        let http = MockHTTP { url, _ in .init(body: Self.answer(url)) }, folder = scratchFolder(), cache = ForecastCache(folder: folder), got = try await collect(repository(http, cache))
        XCTAssertTrue([["models", "range"], ["models…", "range"]].contains(names(got)), "\(names(got))")
        let f = try XCTUnwrap(got.last.flatMap(forecast))
        XCTAssertTrue(f.hasEnsemble); XCTAssertEqual(f.missing, []); XCTAssertEqual(f.todayStr, "2026-12-23"); XCTAssertEqual(f.fetchedAt, clock)
        let asked = await http.asked
        XCTAssertEqual(asked.count, 4); XCTAssertEqual(Set(asked.compactMap { Self.value($0, "models") }), ["ncep_hrrr_conus,ncep_nbm_conus", "ecmwf_ifs,gfs_global", "gem_seamless,icon_seamless,ukmo_seamless,ecmwf_aifs025_single,ncep_aigfs025", "gfs_seamless,ecmwf_ifs025"])
        for url in asked {
            XCTAssertEqual([Self.value(url, "forecast_days"), Self.value(url, "past_days"), Self.value(url, "timezone"), Self.value(url, "wind_speed_unit")], ["15", "3", "America/Denver", "mph"])
            XCTAssertEqual(Self.value(url, "elevation").flatMap(Double.init), try resort("vail").elevations.mid)
        }
        let again = try await collect(repository(http, cache)), more = await http.asked.count
        XCTAssertEqual(names(again), ["saved"]); XCTAssertEqual(more, 4, "under 30 minutes old: no request")
        XCTAssertEqual(numbers(again.first.flatMap(forecast)), numbers(f))
        let forced = try await collect(repository(http, cache), "vail", .force)
        XCTAssertEqual(names(forced).first, "saved"); XCTAssertEqual(names(forced).last, "range")
    }
    func testOneSlowGroupShowsAPartial() async throws {
        let http = MockHTTP { url, _ in .init(body: Self.answer(url), delay: Self.ask(url) == .group(1) ? 0.6 : 0) }, got = try await collect(repository(http))
        XCTAssertEqual(names(got), ["partial-ECMWF,GFS", "models", "range"])
        XCTAssertEqual(got.first.flatMap(forecast)?.days.first { $0.date == "2026-12-24" }?.nModels, 5)
        XCTAssertEqual(got.last.flatMap(forecast)?.days.first { $0.date == "2026-12-24" }?.nModels, 7)
    }
    func testFirstGroupAfterTheDeadline() async throws {
        let http = MockHTTP { url, _ in .init(body: Self.answer(url), delay: [.group(0): 0.5, .group(1): 0.9, .group(2): 1.3][Self.ask(url)] ?? 0) }, got = try await collect(repository(http))
        XCTAssertEqual(names(got), ["partial-ECMWF,GFS,Canadian,ICON,UKMO", "partial-Canadian,ICON,UKMO", "models", "range"], "each later group fills in more")
    }
    func testAFailedGroupIsNamedAndNotSaved() async throws {
        let cache = ForecastCache(folder: scratchFolder()), http = MockHTTP { url, _ in Self.ask(url) == .group(1) ? .init(error: .http(503)) : .init(body: Self.answer(url)) }
        let got = try await collect(repository(http, cache)), saved = await cache.load(try resort("vail"), .mid, now: clock)
        XCTAssertEqual(names(got).last, "range"); XCTAssertEqual(got.last.flatMap(forecast)?.missing, [.ecmwf, .gfs]); XCTAssertNil(saved)
    }
    func testAllFailed() async throws {
        let http = MockHTTP { url, _ in Self.ask(url) == .ensemble ? .init(body: Self.answer(url)) : .init(error: .timeout, delay: Self.ask(url) == .group(2) ? 0 : 0.1) }
        do { _ = try await collect(repository(http)); XCTFail("must throw") } catch { XCTAssertEqual(error as? ServiceError, .timeout) }
    }
    func testNoPartialOverARecentSave() async throws {
        let cache = ForecastCache(folder: scratchFolder()), vail = try resort("vail")
        let http = MockHTTP { url, _ in .init(body: Self.answer(url), delay: Self.ask(url) == .group(1) ? 0.6 : 0) }
        await cache.save(smallForecast("vail", first: "2026-12-23", fetchedAt: clock.addingTimeInterval(-5 * 3600)), vail, now: clock)
        let recent = try await collect(repository(http, cache)); XCTAssertEqual(names(recent), ["saved", "models", "range"])
        let other = ForecastCache(folder: scratchFolder())
        await other.save(smallForecast("vail", first: "2026-12-23", fetchedAt: clock.addingTimeInterval(-7 * 3600)), vail, now: clock)
        let older = try await collect(repository(http, other)); XCTAssertEqual(names(older), ["saved", "partial-ECMWF,GFS", "models", "range"])
    }
    func testRangeLateOrMissing() async throws {
        let builds = Counter(), late = MockHTTP { url, _ in .init(body: Self.answer(url), delay: Self.ask(url) == .ensemble ? 0.3 : 0) }
        let got = try await collect(repository(late, partial: 5, range: 5, builds: builds))
        XCTAssertEqual(names(got), ["models…", "range"]); XCTAssertEqual(builds.value, 2)
        let onTime = try await collect(repository(MockHTTP { url, _ in .init(body: Self.answer(url), delay: Self.ask(url) == .ensemble ? 0 : 0.2) }, partial: 5, range: 5))
        XCTAssertEqual(names(onTime), ["models", "range"])
        XCTAssertEqual(numbers(got.last.flatMap(forecast)), numbers(onTime.last.flatMap(forecast)), "corrected once, however late the range came")
        XCTAssertNotEqual(numbers(got.first.flatMap(forecast)), numbers(got.last.flatMap(forecast)))
        XCTAssertNotNil(got.last.flatMap(forecast)?.days.last?.range)

        let tooLate = try await collect(repository(MockHTTP { url, _ in .init(body: Self.answer(url), delay: Self.ask(url) == .ensemble ? 5 : 0) }, partial: 5))
        XCTAssertEqual(names(tooLate), ["models…", "no range"])
        let failed = try await collect(repository(MockHTTP { url, _ in Self.ask(url) == .ensemble ? .init(error: .http(500), delay: 0.1) : .init(body: Self.answer(url)) }, partial: 5, range: 5))
        XCTAssertEqual(names(failed), ["models…", "no range"])
    }
    func testLeavingStopsTheRequests() async throws {
        let builds = Counter(), repo = repository(MockHTTP { url, _ in .init(body: Self.answer(url), delay: 0.4) }, builds: builds), vail = try resort("vail")
        let task = Task { for try await _ in repo.updates(vail, .mid, policy: .ifStale) {} }
        try await Task.sleep(for: .seconds(0.1)); task.cancel()
        try await Task.sleep(for: .seconds(0.6))
        XCTAssertEqual(builds.value, 0)
    }
    func testCacheOnlyAndACardsSave() async throws {
        let cache = ForecastCache(folder: scratchFolder()), http = MockHTTP { url, _ in .init(body: Self.answer(url)) }, repo = repository(http, cache), vail = try resort("vail")
        do { _ = try await collect(repo, "vail", .cacheOnly); XCTFail() } catch { XCTAssertEqual(error as? ServiceError, .offline) }
        let card = try await repo.light(vail, .mid, policy: .ifStale); XCTAssertFalse(card.hasEnsemble)
        _ = try await repo.light(vail, .mid, policy: .ifStale)
        var asked = await http.asked; XCTAssertEqual(asked.count, 1); XCTAssertEqual(asked.first.map(Self.models)?.count, 9)
        let page = try await collect(repo); XCTAssertEqual(names(page).first, "saved"); XCTAssertEqual(names(page).last, "range", "a card's save has no range, so the page still asks")
        _ = try await repo.light(vail, .mid, policy: .ifStale)
        asked = await http.asked; XCTAssertEqual(asked.count, 5, "the page's save serves the card")
        let only = try await collect(repo, "vail", .cacheOnly); XCTAssertEqual(names(only), ["saved"])
    }

    // MARK: The client

    func testHiddenModelsAndSingleModelKeys() async throws {
        let http = MockHTTP { url, _ in .init(body: Self.answer(url)) }, client = OpenMeteoClient(http: http)
        XCTAssertEqual(OpenMeteoClient.groups(for: try resort("sun-peaks"))[0], [.nbm]); XCTAssertEqual(OpenMeteoClient.groups(for: try resort("whistler"))[2], [.gem, .icon, .ukmo, .aifs])
        XCTAssertEqual(OpenMeteoClient.groups(for: try resort("vail")), OpenMeteoClient.groups)
        let one = try await client.forecast(try resort("sun-peaks"), .mid, models: [.nbm])
        XCTAssertNotNil(one.series["snowfall_ncep_nbm_conus"]); XCTAssertNil(one.series["snowfall"])
        let past = try await client.pastWeather(try resort("vail"), .base), runs = try await client.previousRuns(try resort("whistler"), .mid), asked = await http.asked
        XCTAssertNotNil(past.series["snowfall"], "past weather keeps its plain keys"); XCTAssertNotNil(runs.series["snowfall_previous_day2_ncep_aigfs025"])
        XCTAssertEqual([Self.value(asked[1], "past_days"), Self.value(asked[1], "forecast_days"), Self.value(asked[1], "models")], ["15", "1", "ecmwf_ifs"])
        XCTAssertEqual(asked[2].host(), "previous-runs-api.open-meteo.com"); XCTAssertEqual(Self.value(asked[2], "forecast_days"), "7"); XCTAssertNil(Self.value(asked[2], "past_days"))
    }
    func testGroupsLineUpByHour() {
        let a = OpenMeteoHourly(time: ["a", "b", "c"], series: ["x": [1, 2, 3]]), b = OpenMeteoHourly(time: ["b", "c", "d"], series: ["y": [20, nil, 40]])
        let m = OpenMeteoHourly.merged([a, b])
        XCTAssertEqual(m?.time, ["a", "b", "c"]); XCTAssertEqual(m?.series["x"], [1, 2, 3]); XCTAssertEqual(m?.series["y"], [nil, 20, nil]); XCTAssertNil(OpenMeteoHourly.merged([]))
    }
    func testBadAnswer() async throws {
        for body in [Data("<html>".utf8), json(["error": true]), json(["hourly": ["time": ["a"], "x": [1, 2]] as [String: Any]])] {
            do { _ = try await OpenMeteoClient(http: MockHTTP { _, _ in .init(body: body) }).ensemble(try resort("vail"), .mid); XCTFail() } catch { XCTAssertEqual(error as? ServiceError, .badData) }
        }
    }

    // MARK: Retries and shared requests

    private final class Waits: @unchecked Sendable { private let lock = NSLock(); private var list: [Double] = []; func add(_ s: Double) { lock.withLock { list.append(s) } }; var all: [Double] { lock.withLock { list } } }
    private func attempt(_ replies: [StubProtocol.Reply], tries: Int = 3) async -> (result: Result<Data, Error>, waits: [Double], asked: Int) {
        let path = "/retry/\(UUID().uuidString)", turn = Counter(), waits = Waits()
        StubProtocol.on(path) { _ in replies[min(turn.next(), replies.count) - 1] }
        let http = URLSessionHTTPClient(session: StubProtocol.session, pause: { waits.add($0) })
        do { return (.success(try await http.data(URL(string: "https://x.example" + path)!, tries: tries).0), waits.all, turn.value) } catch { return (.failure(error), waits.all, turn.value) }
    }
    func testRetries() async throws {
        let ok = StubProtocol.Reply(body: Data([7])), busy = StubProtocol.Reply(status: 429), down = StubProtocol.Reply(status: 502), slow = StubProtocol.Reply(error: .timedOut)
        var r = await attempt([busy, ok]); XCTAssertEqual(try r.result.get(), Data([7])); XCTAssertEqual(r.waits, [2])
        r = await attempt([down, busy, ok]); XCTAssertEqual(try r.result.get(), Data([7])); XCTAssertEqual(r.waits, [2, 4])
        r = await attempt([slow, slow, ok]); XCTAssertEqual(try r.result.get(), Data([7])); XCTAssertEqual(r.waits, [1.5, 3])
        r = await attempt([slow]); XCTAssertEqual(r.asked, 3); XCTAssertThrowsError(try r.result.get()) { XCTAssertEqual($0 as? ServiceError, .timeout) }
        r = await attempt([busy]); XCTAssertEqual(r.asked, 3); XCTAssertThrowsError(try r.result.get()) { XCTAssertEqual($0 as? ServiceError, .http(429)) }
        r = await attempt([.init(status: 400), ok]); XCTAssertEqual(r.asked, 1); XCTAssertThrowsError(try r.result.get()) { XCTAssertEqual($0 as? ServiceError, .http(400)) }
        r = await attempt([.init(error: .notConnectedToInternet)], tries: 1); XCTAssertEqual(r.waits, []); XCTAssertThrowsError(try r.result.get()) { XCTAssertEqual($0 as? ServiceError, .offline) }
    }
    func testSameAddressIsAskedOnce() async throws {
        let path = "/shared/\(UUID().uuidString)", asked = Counter()
        StubProtocol.on(path) { r in asked.next(); XCTAssertEqual(r.value(forHTTPHeaderField: "User-Agent"), AppConfig.userAgent); Thread.sleep(forTimeInterval: 0.3); return .init(body: Data([1])) }
        let http = URLSessionHTTPClient(session: StubProtocol.session), url = URL(string: "https://x.example" + path)!
        let leaver = Task { try await http.data(url) }, stayers = (0..<4).map { _ in Task { try await http.data(url).0 } }
        try await Task.sleep(for: .seconds(0.05)); leaver.cancel()                 // one screen closing doesn't take the answer from the others
        for t in stayers { let d = try await t.value; XCTAssertEqual(d, Data([1])) }
        XCTAssertEqual(asked.value, 1)
        do { _ = try await leaver.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError) }
    }

    // MARK: Places, drive times and stations

    func testPlaceRankingAndPicks() async throws {
        func hit(_ n: String, _ c: String, _ a: String?) -> [String: Any] { ["name": n, "latitude": 1, "longitude": 2, "country_code": c].merging(a.map { ["admin1": $0] } ?? [:]) { a, _ in a } }
        func search(_ q: String, _ hits: [[String: Any]]?) async throws -> [String] {
            let body = json(hits.map { ["results": $0] } ?? ["generationtime_ms": 1])
            return try await PlaceSearchClient(http: MockHTTP { _, _ in .init(body: body) }).search(q).map(\.label)
        }
        let many = [hit("A", "FR", "Alps"), hit("B", "CA", "Alberta"), hit("C", "US", "Ohio"), hit("D", "US", "Utah"), hit("E", "US", "Idaho"), hit("F", "US", "Texas"), hit("G", "US", "Iowa")]
        var got = try await search("Springfield", many); XCTAssertEqual(got, ["D, Utah", "E, Idaho", "C, Ohio", "F, Texas", "G, Iowa", "B, Alberta (CA)"])
        got = try await search(" 80202 ", many); XCTAssertEqual(got, ["D, Utah"], "a ZIP takes the first US match")
        got = try await search("80202", [hit("A", "FR", nil), hit("B", "DE", nil)]); XCTAssertEqual(got, ["A (FR)", "B (DE)"])
        got = try await search("Durango", [hit("X", "MX", "Durango"), hit("<b>D", "US", "Colorado"), hit("Y", "US", "Iowa")]); XCTAssertEqual(got, ["bD, Colorado"], "one western match")
        got = try await search("nowhere", nil); XCTAssertEqual(got, [])
    }
    func testDriveTimesRoundTheLocationFirst() async throws {
        let list = Array(BundledDataLoader.resorts.prefix(3))
        let http = MockHTTP { url, _ in
            url.host() == "nominatim.openstreetmap.org" ? .init(body: json(["address": ["town": "Durango", "ISO3166-2-lvl4": "US-CO"]])) : .init(body: json(["code": "Ok", "durations": [[0, 100.5, NSNull(), 300]]]))
        }
        let place = Place(lat: 37.27541, lon: -107.88012, label: ""), d = try await OSRMClient(http: http).driveTimes(from: place, accuracy: 65, resorts: list, now: clock), asked = await http.asked
        XCTAssertEqual([d.lat, d.lon], [37.28, -107.88]); XCTAssertEqual(d.label, "Durango, CO"); XCTAssertEqual(d.accuracy, 65); XCTAssertEqual(d.times, [list[0].id: 100.5, list[2].id: 300])
        XCTAssertFalse(asked.contains { $0.absoluteString.contains("2754") || $0.absoluteString.contains("88012") }, "only the rounded spot leaves the phone")
        let route = try XCTUnwrap(asked.first { $0.host() == "router.project-osrm.org" }?.absoluteString)
        XCTAssertTrue(route.contains("/driving/-107.88,37.28;\(list[0].base[1]),\(list[0].base[0]);"), route); XCTAssertTrue(route.hasSuffix("?sources=0&annotations=duration"), route)
        do { _ = try await OSRMClient(http: MockHTTP { _, _ in .init(body: json(["code": "NoTable"])) }).driveTimes(from: place, accuracy: nil, resorts: list, now: clock); XCTFail() } catch { XCTAssertEqual(error as? ServiceError, .badData) }
        let typed = try await OSRMClient(http: http).driveTimes(from: Place(lat: 1, lon: 2, label: "Denver, Colorado"), accuracy: nil, resorts: list, now: clock); XCTAssertEqual(typed.label, "Denver, Colorado")
    }
    func testStationClocks() throws {
        XCTAssertEqual(SnotelClient.offset(try resort("mammoth-mountain")), -8 * 3600); XCTAssertEqual(SnotelClient.offset(try resort("alta")), -7 * 3600)
        let july = try time("2026-07-01T12:30:00Z")
        XCTAssertEqual(StationClock.stamp(july, -7 * 3600), "2026-07-01 05:30", "no daylight time"); XCTAssertEqual(StationClock.date("2026-07-01 05:30", -7 * 3600), july)
        XCTAssertEqual(StationClock.standardOffset(try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")), now: july), -8 * 3600)
        XCTAssertEqual(StationClock.endOfDay("2026-12-22", -7 * 3600), try time("2026-12-23T07:00:00Z"))
    }
    func testHistorySources() async throws {
        let http = MockHTTP { url, _ in
            url.host() == "api.weather.gc.ca" ? .init(body: json(["features": [["properties": ["LOCAL_DATE": "2026-12-15 00:00:00", "SNOW_ON_GROUND": 127]], ["properties": ["LOCAL_DATE": "2026-12-16 00:00:00", "SNOW_ON_GROUND": NSNull()]]]]))
                : .init(body: json([["data": [["stationElement": ["elementCode": "SNWD"], "values": [["date": "2026-12-15", "value": 40], ["date": "2026-12-16", "value": NSNull()]]]]]]))
        }
        let repo = LiveStationRepository(http: http, feeds: HostedFeedsClient(session: StubProtocol.session))
        func station(_ s: Station.Source, _ id: String) -> Station { Station(source: s, id: id, name: "", lat: 0, lon: 0, elev: 0) }
        var d = try await repo.seasonDepths(station(.eccc, "1108906"), from: "2026-09-30", to: "2027-06-30"); XCTAssertEqual(d, ["2026-12-15": 50])
        d = try await repo.seasonDepths(station(.snotel, "505:CO:SNTL"), from: "2026-09-30", to: "2027-06-30"); XCTAssertEqual(d, ["2026-12-15": 40])
        let sensor = try XCTUnwrap(BundledDataLoader.resorts.flatMap(\.stationChoices).first { $0.source == .cdec })
        d = try await repo.seasonDepths(sensor, from: "2024-09-30", to: "2025-06-30")                    // the bundled history, with no network
        XCTAssertGreaterThan(d.count, 50); XCTAssertTrue(d.keys.allSatisfy { $0 >= "2024-09-30" && $0 <= "2025-06-30" })
    }
    func testFixtureForecasts() async throws {
        let r = try resort("purgatory")
        func run(_ name: String) async -> ([ForecastUpdate], Error?) {
            var out: [ForecastUpdate] = []
            do { for try await u in Services.fixture(name).forecasts.updates(r, .mid, policy: .ifStale) { out.append(u) } } catch { return (out, error) }
            return (out, nil)
        }
        func ahead(_ u: [ForecastUpdate]) -> Double { u.first.flatMap(forecast)?.days.filter { !$0.past }.prefix(6).reduce(0) { $0 + $1.snow } ?? -1 }
        let powder = await run("powder"), dry = await run("dry"), rain = await run("rain"), offline = await run("offline"), partial = await run("partial")
        XCTAssertEqual(names(powder.0), ["models", "range"]); XCTAssertGreaterThan(ahead(powder.0), 10); XCTAssertLessThan(ahead(dry.0), 2)
        XCTAssertGreaterThan(rain.0.first.flatMap(forecast)?.days.reduce(0) { $0 + $1.rainIn } ?? 0, 0.5)
        XCTAssertEqual(names(offline.0), ["saved"]); XCTAssertEqual(offline.1 as? ServiceError, .offline)
        XCTAssertEqual(names(partial.0), ["partial-ECMWF,GFS", "models…", "no range"]); XCTAssertNil(partial.1)
        XCTAssertNotNil(powder.0.last.flatMap(forecast)?.days.last { !$0.past }?.range)
        let past = try await Services.fixture("rain").forecasts.pastWeather(r, .mid)
        XCTAssertEqual(past.time.count, 384); XCTAssertEqual(past.series["snowfall"]?.count, 384)
    }
}
