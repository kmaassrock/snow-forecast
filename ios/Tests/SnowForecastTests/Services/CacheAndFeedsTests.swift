import XCTest

final class CacheAndFeedsTests: XCTestCase {
    private let noon = ISOTime.date("2026-12-23T19:00:00Z")!                 // noon in Denver
    private func files(_ folder: URL) throws -> Set<String> { Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)).subtracting(["index.json"]) }

    // MARK: Forecast cache

    func testTwentyFifthForecastRemovesTheOneUsedLongestAgo() async throws {
        let folder = scratchFolder(), cache = ForecastCache(folder: folder), list = Array(BundledDataLoader.resorts.filter { $0.tz == "America/Denver" }.prefix(25))
        XCTAssertEqual(list.count, 25)
        for (i, r) in list.prefix(24).enumerated() { await cache.save(smallForecast(r.id, first: "2026-12-23", fetchedAt: noon), r, now: noon.addingTimeInterval(Double(i))) }
        let used = await cache.load(list[0], .mid, now: noon.addingTimeInterval(100))         // opened again, so no longer the oldest
        XCTAssertNotNil(used)
        await cache.save(smallForecast(list[24].id, first: "2026-12-23", fetchedAt: noon), list[24], now: noon.addingTimeInterval(200))
        XCTAssertEqual(try files(folder).count, 24)
        let kept = await cache.load(list[0], .mid, now: noon.addingTimeInterval(201)), gone = await cache.load(list[1], .mid, now: noon.addingTimeInterval(201))
        XCTAssertNotNil(kept); XCTAssertNil(gone)
        let next = await ForecastCache(folder: folder).load(list[24], .mid, now: noon.addingTimeInterval(300))
        XCTAssertNotNil(next, "survives a relaunch")
    }
    func testOnlyForecastsThatCoverToday() async throws {
        let cache = ForecastCache(folder: scratchFolder()), vail = try resort("vail"), old = smallForecast("vail", first: "2026-12-20", fetchedAt: noon)     // 20th to 22nd
        var ok = await cache.save(old, vail, now: noon); XCTAssertFalse(ok)
        ok = await cache.save(old, vail, now: noon.addingTimeInterval(-86_400)); XCTAssertTrue(ok)
        let next = await cache.load(vail, .mid, now: noon); XCTAssertNil(next, "yesterday's save isn't used today")
        ok = await cache.save(smallForecast("vail", first: "2026-12-22", fetchedAt: noon), vail, now: noon); XCTAssertTrue(ok)
        let today = await cache.load(vail, .mid, now: noon); XCTAssertEqual(today?.todayStr, "2026-12-23")
        let summit = await cache.load(vail, .summit, now: noon); XCTAssertNil(summit)
        ok = await cache.save(smallForecast("vail", first: "2026-12-23", missing: [.gfs], fetchedAt: noon), vail, now: noon); XCTAssertFalse(ok, "a model group is missing")
    }
    func testCardNeverReplacesAFreshFullForecast() async throws {
        let cache = ForecastCache(folder: scratchFolder()), vail = try resort("vail")
        func save(_ ensemble: Bool, _ minutes: Double) async -> Bool { let t = noon.addingTimeInterval(60 * minutes); return await cache.save(smallForecast("vail", first: "2026-12-23", ensemble: ensemble, fetchedAt: t), vail, now: t) }
        var ok = await save(false, 0); XCTAssertTrue(ok)
        ok = await save(true, 1); XCTAssertTrue(ok)
        ok = await save(false, 30); XCTAssertFalse(ok, "29 minutes old")
        let full = await cache.load(vail, .mid, now: noon.addingTimeInterval(1800)); XCTAssertEqual(full?.hasEnsemble, true)
        ok = await save(true, 30); XCTAssertTrue(ok, "another full one is fine")
        ok = await save(false, 60); XCTAssertTrue(ok, "30 minutes old")
    }
    func testNoModelWeatherAndNoOldVersionsOnDisk() async throws {
        let folder = scratchFolder(), vail = try resort("vail")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appending(path: "v0_vail_mid.json"))
        let cache = ForecastCache(folder: folder)
        await cache.save(smallForecast("vail", first: "2026-12-23", fetchedAt: noon), vail, now: noon)
        XCTAssertEqual(try files(folder), ["v\(Forecast.schemaVersion)_vail_mid.json"])
        let f = await cache.load(vail, .mid, now: noon)
        XCTAssertEqual(f?.days[0].hours[0].perWeather, [:]); XCTAssertEqual(f?.days[0].hours[0].perModel, [.gfs: 1])
    }

    // MARK: Hosted feeds

    private struct Item: Decodable, Sendable, Equatable { let n: Int }
    private struct Doc: Decodable, Sendable { let generated: String, resorts: [String: Item] }
    private func body(_ generated: String, _ resorts: [String: Any]) -> Data { json(["generated": generated, "resorts": resorts, "new field": [1]] as [String: Any]) }
    /// A feed with an address of its own, removed from disk afterwards.
    private func feed(maxAge: TimeInterval = 600, saved: Bool = true) -> Feed<Doc> {
        let path = "data/test-\(UUID().uuidString).json"
        addTeardownBlock { try? FileManager.default.removeItem(at: DataStore.folder(for: path).appending(path: path.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ".json", with: ".plist"))) }
        return Feed(path: path, maxAge: maxAge, bundled: false, saved: saved)
    }
    private final class Clock: @unchecked Sendable { var offset: TimeInterval = 0; var now: Date { Date.now.addingTimeInterval(offset) } }

    func testETagAnd304() async throws {
        let feed = feed(), asked = Counter(), clock = Clock(), body = body("2026-12-23T01:00:00Z", ["vail": ["n": 1]])
        StubProtocol.on(feed.path) { r in
            XCTAssertEqual(r.value(forHTTPHeaderField: "User-Agent"), AppConfig.userAgent)
            asked.next()
            return r.value(forHTTPHeaderField: "If-None-Match") == "\"a1\"" ? .init(status: 304) : .init(headers: ["Etag": "\"a1\""], body: body)
        }
        let client = HostedFeedsClient(session: StubProtocol.session, now: { clock.now })
        let nothing = await client.load(feed, policy: .cacheOnly)
        XCTAssertNil(nothing); XCTAssertEqual(asked.value, 0)
        let a = await client.load(feed, policy: .ifStale)
        XCTAssertEqual(a?.value.resorts["vail"], Item(n: 1)); XCTAssertEqual(a?.origin, .network)
        let b = await client.load(feed, policy: .ifStale)
        XCTAssertEqual(asked.value, 1, "still fresh"); XCTAssertEqual(b?.origin, .disk)
        let first = try XCTUnwrap(DataStore.saved(feed.path))
        clock.offset = 601
        let c = await client.load(feed, policy: .ifStale), second = try XCTUnwrap(DataStore.saved(feed.path))
        XCTAssertEqual(asked.value, 2); XCTAssertEqual(c?.origin, .network); XCTAssertEqual(c?.fetchedAt, a?.fetchedAt)
        XCTAssertEqual(second.fetchedAt, first.fetchedAt); XCTAssertGreaterThan(second.checkedAt, first.checkedAt, "304 moves only the check time")
        clock.offset = 0
        _ = await client.load(feed, policy: .force)
        XCTAssertEqual(asked.value, 3)
        let relaunched = await HostedFeedsClient(session: StubProtocol.session).current(feed)
        XCTAssertEqual(relaunched?.value.resorts["vail"], Item(n: 1)); XCTAssertEqual(asked.value, 3)
    }
    func testBadAnswersKeepTheSavedCopy() async throws {
        let feed = feed(), turn = Counter(), good = body("2026-12-23T01:00:00Z", ["vail": ["n": 1]])
        let replies: [StubProtocol.Reply] = [.init(body: good), .init(body: Data("<html>Sorry</html>".utf8)), .init(), .init(body: Data("{}".utf8)), .init(status: 500), .init(error: .notConnectedToInternet), .init(body: json(["generated": "2027", "resorts": ["vail": 7]]))]
        StubProtocol.on(feed.path) { _ in replies[turn.next() - 1] }
        let client = HostedFeedsClient(session: StubProtocol.session)
        for i in replies.indices {
            let got = await client.load(feed, policy: .force)
            XCTAssertEqual(got?.value.resorts["vail"], Item(n: 1), "reply \(i)"); XCTAssertEqual(got?.origin, i == 0 ? .network : .disk, "reply \(i)")
        }
        XCTAssertEqual(turn.value, replies.count); XCTAssertEqual(DataStore.saved(feed.path)?.body, good)
    }
    func testOneBadResortDoesNotLoseTheFile() async throws {
        let feed = feed(), body = body("2026-12-23T01:00:00Z", ["vail": ["n": 1], "alta": ["n": "many"], "taos": ["n": 3, "extra": true]])
        StubProtocol.on(feed.path) { _ in .init(body: body) }
        let got = await HostedFeedsClient(session: StubProtocol.session).load(feed, policy: .ifStale)
        XCTAssertEqual(got?.value.resorts, ["vail": Item(n: 1), "taos": Item(n: 3)])
    }
    func testOneBadRoadAndOneBadDay() throws {
        let road: [String: Any] = ["road": "US-550", "status": "Open", "at": "x", "checked": "x", "source": "s", "url": "u"]
        let roads = try LenientJSON.decode(RoadsFeed.self, from: json(["generated": "x", "mountains": ["purgatory": [road, ["road": 4]], "alta": [["road": 4]], "taos": [road]]] as [String: Any]))
        XCTAssertEqual(roads.mountains.mapValues(\.count), ["purgatory": 1, "taos": 1])
        let day: [String: Any] = ["date": "2026-12-23", "snow": 1]
        let up = try LenientJSON.decode(UpcomingFeed.self, from: json(["generated": "x", "resorts": ["vail": ["days": [day]], "alta": ["days": [["date": 5]]]], "stations": ["s": ["g24": "?"], "t": ["g24": 2]]] as [String: Any]))
        XCTAssertEqual(Set(up.resorts.keys), ["vail"]); XCTAssertEqual(up.stations.map { Set($0.keys) }, ["t"])
    }
    func testNewerOfSavedAndBundled() async throws {
        let path = Feed.seasons.path, before = DataStore.saved(path)
        defer { if let before { DataStore.save(before, path) } else { try? FileManager.default.removeItem(at: DataStore.folder(for: path).appending(path: "data_seasons.plist")) } }
        func save(_ updated: String) { DataStore.save(.init(fetchedAt: Date(timeIntervalSince1970: Double(updated.hashValue & 0xFFFFFF)), checkedAt: .now, etag: nil, body: json(["season": "test", "updated": updated, "resorts": ["vail": ["status": "open"]]] as [String: Any])), path) }
        let client = HostedFeedsClient(session: StubProtocol.session)
        save("2099-01-01"); var got = await client.current(.seasons)
        XCTAssertEqual(got?.origin, .disk); XCTAssertEqual(got?.value.season, "test")
        save("2001-01-01"); got = await client.current(.seasons)
        XCTAssertEqual(got?.origin, .bundle); XCTAssertNil(got?.fetchedAt); XCTAssertGreaterThan(got?.value.resorts.count ?? 0, 1); XCTAssertNotEqual(got?.value.season, "test")
    }
    func testRoadsStayInMemory() async throws {
        XCTAssertFalse(Feed.roads.saved)
        let feed = feed(saved: false), body = body("2026-12-23T01:00:00Z", ["vail": ["n": 1]]), asked = Counter()
        StubProtocol.on(feed.path) { _ in asked.next() == 1 ? .init(headers: ["Etag": "x"], body: body) : .init(error: .timedOut) }
        let client = HostedFeedsClient(session: StubProtocol.session), got = await client.load(feed, policy: .ifStale), again = await client.load(feed, policy: .ifStale)
        XCTAssertNotNil(got); XCTAssertNotNil(again); XCTAssertEqual(asked.value, 1)
        XCTAssertNil(DataStore.saved(feed.path))
        let relaunched = await HostedFeedsClient(session: StubProtocol.session).load(feed, policy: .ifStale)
        XCTAssertNil(relaunched, "nothing to show from an earlier visit")
    }
    func testTwoScreensShareOneDownload() async throws {
        let feed = feed(), asked = Counter(), body = body("2026-12-23T01:00:00Z", ["vail": ["n": 1]])
        StubProtocol.on(feed.path) { _ in asked.next(); Thread.sleep(forTimeInterval: 0.15); return .init(body: body) }
        let client = HostedFeedsClient(session: StubProtocol.session)
        await withTaskGroup(of: Bool.self) { g in
            for _ in 0..<5 { g.addTask { await client.load(feed, policy: .force) != nil } }
            for await ok in g { XCTAssertTrue(ok) }
        }
        XCTAssertEqual(asked.value, 1)
    }

    // MARK: Fixtures

    func testFixturesDecodeAndMoveToToday() async throws {
        let today = String(WebMath.nowLocalHour("America/Denver", now: .now).prefix(10))
        for name in ["powder", "dry", "rain", "offline", "partial"] {
            let feeds = Services.fixture(name).feeds, up = await feeds.load(.upcoming, policy: .ifStale)
            let made = try XCTUnwrap(ISOTime.date(up?.value.generated), name), hours = Date.now.timeIntervalSince(made) / 3600
            XCTAssertEqual(up?.value.resorts.count, 135, name); XCTAssertEqual(hours, name == "offline" ? 5.67 : 0.67, accuracy: 0.1, name)
            if name != "offline" { XCTAssertEqual(up?.value.resorts["purgatory"]?.days?.first?.date, today, name) }
            let roads = await feeds.load(.roads, policy: .ifStale), trend = await feeds.load(.trend, policy: .ifStale), reports = await feeds.load(.reports, policy: .ifStale), about = await feeds.current(.about)
            XCTAssertEqual(roads == nil, name == "offline"); XCTAssertNotNil(trend); XCTAssertEqual(reports?.value.resorts.count, 4); XCTAssertEqual(about?.origin, .bundle)
        }
    }
    func testFixtureServices() async throws {
        let s = Services.fixture("powder"), r = try resort("purgatory"), now = Date.now
        let report = try await s.stations.report(r, station: r.stations[0], now: now), alerts = try await s.weather.alerts(r, now: now), notes = try await s.weather.discussion(r, now: now)
        XCTAssertEqual(report?.past.count, 15); XCTAssertGreaterThan(report?.depth ?? 0, 30)
        XCTAssertEqual(alerts.map(\.event), ["Winter Storm Warning", "Wind Advisory"]); XCTAssertEqual(notes.sections.map(\.key), ["KEY MESSAGES", "SHORT TERM", "LONG TERM"]); XCTAssertNotNil(notes.watches)
        let zone = try await s.avalanche.zone(r), rows = await s.stations.nearby(r, now: now), depths = try await s.stations.seasonDepths(r.stations[0], from: "2025-09-30", to: "2026-06-30")
        XCTAssertEqual(zone?.level, 4); XCTAssertNotNil(zone?.advice); XCTAssertEqual(rows.count, r.stationChoices.count); XCTAssertGreaterThan(depths.values.max() ?? 0, 20)
        do { _ = try await Services.fixture("offline").radar.frames(now: now); XCTFail() } catch { XCTAssertEqual(error as? ServiceError, .offline) }
    }
}
