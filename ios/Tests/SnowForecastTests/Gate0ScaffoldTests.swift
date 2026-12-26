import XCTest

/// Gate 0: the bundled data, DTOs and finished contract files work. Unhosted, so no `@testable import`.
final class Gate0ScaffoldTests: XCTestCase {
    // MARK: Bundled data

    func testCatalog() {
        let c = BundledDataLoader.catalog
        XCTAssertEqual(c.resorts.count, 135)
        XCTAssertEqual(c.byID.count, 135)
        XCTAssertEqual(c.states.count, 20)
        XCTAssertNotNil(c.byID[Catalog.defaultResortID])
        XCTAssertEqual(Set(c.passes.keys), Set(PassID.allCases))
        XCTAssertFalse(c.cams.isEmpty); XCTAssertFalse(c.camPages.isEmpty); XCTAssertFalse(c.reportLinks.isEmpty)
        XCTAssertFalse(c.roadSites.isEmpty); XCTAssertFalse(c.cottonwoods.isEmpty)
        XCTAssertFalse(c.alertTopicPrefix.isEmpty); XCTAssertFalse(c.alertTiers.isEmpty); XCTAssertFalse(c.weekendRegions.isEmpty)
        for r in c.resorts {
            XCTAssertNotNil(TimeZone(identifier: r.tz), r.id)
            XCTAssertEqual(r.base.count, 2, r.id)
            XCTAssertTrue(r.elevations[.base] <= r.elevations[.mid] && r.elevations[.mid] <= r.elevations[.summit], r.id)
        }
    }

    /// Decodes through the real DTO and checks that no entry was lost against the raw JSON.
    private func check<V>(_ feed: Feed<V>, _ key: String, _ count: (V) -> Int, line: UInt = #line) throws {
        XCTAssertTrue(feed.bundled, feed.path, line: line)
        let name = URL(fileURLWithPath: feed.path).deletingPathExtension().lastPathComponent
        let data = try Data(contentsOf: XCTUnwrap(BundledDataLoader.url(name), "\(name).json is not in the bundle", line: line))
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any], line: line)
        let expected = try XCTUnwrap(raw[key] as? [String: Any], line: line).count
        let decoded: V
        do { decoded = try JSONDecoder().decode(V.self, from: data) } catch { return XCTFail("\(name): \(error)", line: line) }
        XCTAssertGreaterThan(expected, 0, name, line: line)
        XCTAssertEqual(count(decoded), expected, name, line: line)
    }

    func testEveryBundledFeedDecodes() throws {
        try check(.calibration, "resorts") { $0.resorts.count }
        try check(.leadBias, "factors") { $0.factors.count }
        try check(.seasonNormals, "stations") { $0.stations.count }
        try check(.seasons, "resorts") { $0.resorts.count }
        try check(.trailMaps, "resorts") { $0.resorts.count }
        try check(.about, "resorts") { $0.resorts.count }
        try check(.scoreboard, "stations") { $0.stations.count }
        try check(.stormCheck, "stations") { $0.stations.count }
        try check(.cdecHistory, "stations") { $0.stations.count }
        try check(.extraHistory, "stations") { $0.stations.count }
    }

    func testUnbundledFeedsStayOut() {
        for name in ["upcoming", "forecast-trend", "reports", "roads", "cdec", "stations-extra"] { XCTAssertNil(BundledDataLoader.url(name), name) }
    }

    func testAllGoldenFilesAreInTheBundle() {
        XCTAssertEqual(Bundle(for: Self.self).urls(forResourcesWithExtension: "json", subdirectory: "Golden")?.count, 16)
    }

    // MARK: WebMath, Format and SnowPhysics against the web app's answers

    private func scalars() throws -> [String: [[Any]]] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "scalars", withExtension: "json", subdirectory: "Golden"))
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return all.compactMapValues { $0 as? [[Any]] }
    }
    private func rows(_ key: String, atLeast n: Int) throws -> [[Any]] {
        let r = try XCTUnwrap(scalars()[key], key)
        XCTAssertGreaterThanOrEqual(r.count, n, key)
        return r
    }
    private func close(_ a: Double?, _ b: Double?, _ what: String) {
        guard let a, let b else { return XCTAssertTrue(a == nil && b == nil, "\(what): \(String(describing: a)) vs \(String(describing: b))") }
        XCTAssertEqual(a, b, accuracy: 1e-9 * max(1, abs(b)), what)
    }

    func testFormatsMatchTheWeb() throws {
        for r in try rows("fmtIn", atLeast: 16) { XCTAssertEqual(Format.inches(r[0] as? Double), r[1] as? String, "\(r)") }
        for r in try rows("ftLabel", atLeast: 6) { XCTAssertEqual(Format.feet(meters: try XCTUnwrap(r[0] as? Double)), r[1] as? String, "\(r)") }
        for r in try rows("compass", atLeast: 49) { XCTAssertEqual(Format.compass(try XCTUnwrap(r[0] as? Double)), r[1] as? String, "\(r)") }
        for r in try rows("skiDate", atLeast: 4) { XCTAssertEqual(WebMath.skiDate(try XCTUnwrap(r[0] as? String)), r[1] as? String, "\(r)") }
    }

    func testSnowPhysicsMatchesTheWeb() throws {
        for r in try rows("snowRatio", atLeast: 498) {
            close(SnowPhysics.ratio(tMaxC: try XCTUnwrap(r[0] as? Double), windMph: try XCTUnwrap(r[1] as? Double)), r[2] as? Double, "snowRatio \(r)")
        }
        for r in try rows("snowWaterMm", atLeast: 4) { close(SnowPhysics.waterMm(snowfallCm: try XCTUnwrap(r[0] as? Double), precipMm: r[1] as? Double), r[2] as? Double, "snowWaterMm \(r)") }
        for r in try rows("wetBulbF", atLeast: 105) { close(SnowPhysics.wetBulbF(tempF: r[0] as? Double, rh: r[1] as? Double), r[2] as? Double, "wetBulbF \(r)") }
        XCTAssertNil(SnowPhysics.wetBulbF(tempF: nil, rh: 50))
    }

    func testWebMath() throws {
        XCTAssertEqual([-2.5, -0.5, 0.5, 2.5, 2.4].map(WebMath.round), [-2, 0, 1, 3, 2])
        XCTAssertEqual(WebMath.round(0.49999999999999994), 0)             // floor(x + 0.5) would say 1
        XCTAssertEqual(WebMath.fixed(0.25, 1), "0.3"); XCTAssertEqual(WebMath.fixed(1.005, 2), "1.00")
        XCTAssertEqual(WebMath.fixed(9.96, 1), "10.0"); XCTAssertEqual(WebMath.fixed(-1.25, 1), "-1.3"); XCTAssertEqual(WebMath.fixed(2.5, 0), "3")
        XCTAssertEqual([0, 999, 1000, 11482, 1234567].map(WebMath.grouped), ["0", "999", "1,000", "11,482", "1,234,567"])
        XCTAssertEqual(WebMath.addDays("2026-12-31", 1), "2027-01-01"); XCTAssertEqual(WebMath.addDays("2028-03-01", -1), "2028-02-29")
        XCTAssertEqual(WebMath.addDays("2027-03-14", 1), "2027-03-15")    // clocks change
        XCTAssertEqual(WebMath.weekday("2026-12-27"), 0)                  // a Sunday
        let now = try Date("2026-12-24T06:30:00Z", strategy: .iso8601)
        XCTAssertEqual(WebMath.nowLocalHour("America/Denver", now: now), "2026-12-23T23:00")
        XCTAssertEqual(WebMath.nowLocalHour("America/New_York", now: now), "2026-12-24T01:00")
    }

    func testFormatExtension() {
        XCTAssertEqual([0, 2700, 3570, 3600, 3720, 6120].map(Format.drive), ["0m", "45m", "1h 00m", "1h 00m", "1h 02m", "1h 42m"])
        XCTAssertEqual(Format.weekday("2026-12-25"), "Fri")
        XCTAssertEqual(Format.shortDate("2026-12-26"), "Dec 26"); XCTAssertEqual(Format.shortDate("2027-01-03"), "Jan 3")
        XCTAssertEqual(Format.fullDay("2026-12-25"), "Friday, December 25")
        XCTAssertEqual(["00", "07", "12", "16", "23"].map { Format.hour("2026-12-26T\($0):00") }, ["12 AM", "7 AM", "12 PM", "4 PM", "11 PM"])
        XCTAssertEqual(Format.range(lo: 3, hi: 7), "3–7\""); XCTAssertEqual(Format.range(lo: 0, hi: 0.25), "0–0.3\"")
        XCTAssertEqual(Format.range(SnowRange(lo: 2.5, hi: 9.4, p50: 5, n: 82)), "3–9\""); XCTAssertEqual(Format.range(nil), "–")
        XCTAssertEqual([0, 0.4, 1, 6.5].map { Format.spokenInches($0) }, ["0 inches", "0.4 inches", "1 inch", "7 inches"])
        XCTAssertEqual(Format.spokenInches(6, estimated: true), "about 6 inches")
        XCTAssertEqual(Format.feetInt(3527), 11570)
        for m in [0, 100, 2466, 2997, 3527, 3803] as [Double] { XCTAssertEqual(WebMath.grouped(Double(Format.feetInt(m))) + "′", Format.feet(meters: m)) }
    }

    func testAge() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func age(_ minutes: Double) -> String { Format.age(now.addingTimeInterval(-minutes * 60), now: now) }
        XCTAssertEqual([0, 0.4, 0.5, 59, 60, 300, 2879, 2880, 4320].map(age),
                       ["just now", "just now", "1 min ago", "59 min ago", "1 hr ago", "5 hr ago", "48 hr ago", "2 days ago", "3 days ago"])
    }

    func testNoNarrowSpaces() {
        let printed = [Format.hour("2026-12-26T07:00"), Format.fullDay("2026-12-26"), Format.shortDate("2026-12-26"), Format.drive(6120)].joined()
        XCTAssertFalse(printed.unicodeScalars.contains("\u{202F}") || printed.unicodeScalars.contains("\u{00A0}"))
    }

    // MARK: RadarTiles

    func testRadarTiles() {
        let same = RadarTiles.source(z: 6, x: 13, y: 24)
        XCTAssertEqual([same.z, same.x, same.y], [6, 13, 24]); XCTAssertEqual(same.crop, CGRect(x: 0, y: 0, width: 256, height: 256))
        let deep = RadarTiles.source(z: 9, x: 107, y: 194)                // 107 = 26 * 4 + 3, 194 = 48 * 4 + 2
        XCTAssertEqual([deep.z, deep.x, deep.y], [7, 26, 48]); XCTAssertEqual(deep.crop, CGRect(x: 192, y: 128, width: 64, height: 64))
        XCTAssertEqual(RadarTiles.pick(Array(1...13)), [1, 4, 7, 10, 13])
        XCTAssertEqual(RadarTiles.pick([1]), [1]); XCTAssertEqual(RadarTiles.pick([Int]()), [])
    }

    // MARK: Settings and saved alert rules

    /// Throwaway suites, so tests never touch real settings.
    private func suite(_ name: String) throws -> UserDefaults {
        let id = "gate0.\(name).\(UUID().uuidString)", d = try XCTUnwrap(UserDefaults(suiteName: id))
        addTeardownBlock { UserDefaults(suiteName: id)?.removePersistentDomain(forName: id) }
        return d
    }

    @MainActor func testSettingsDefaults() throws {
        let s = LocalSettingsStore(standard: try suite("standard"), group: try suite("group"), known: Set(BundledDataLoader.catalog.byID.keys))
        XCTAssertEqual(s.favorites, ["purgatory"]); XCTAssertEqual(s.compare, ["purgatory", "wolf-creek"])
        XCTAssertEqual(s.lastResortID, "purgatory"); XCTAssertEqual(s.elevation, .mid); XCTAssertEqual(s.section, .summary)
        XCTAssertEqual(s.appearance, .system); XCTAssertNil(s.appearance.colorScheme)
        XCTAssertEqual(s.stormWindow, .next3); XCTAssertEqual(s.rangeKind, .snow)
        XCTAssertTrue(s.recents.isEmpty && s.alertRules.isEmpty && s.stationPicks.isEmpty); XCTAssertNil(s.drive)
    }

    @MainActor func testSettingsPersist() throws {
        let d = try suite("standard"), g = try suite("group"), known = Set(BundledDataLoader.catalog.byID.keys), now = Date(timeIntervalSince1970: 1_800_000_000)
        let a = LocalSettingsStore(standard: d, group: g, known: known, now: now)
        a.toggleFavorite("purgatory")                                      // emptied, and must stay empty
        for id in ["vail", "alta", "taos", "vail", "snowbird", "big-sky", "wolf-creek"] { a.noteRecent(id) }
        a.lastResortID = "alta"; a.elevation = .summit; a.section = .models; a.appearance = .dark; a.stationPicks = ["alta": "x"]
        a.alertRules = [AlertRule(resortID: "alta", resortName: "Alta", inches: 8, byFirstChair: true)]
        a.drive = DriveTimes(lat: 39.74, lon: -104.99, label: "Denver, CO", accuracy: nil, at: now, times: ["vail": 6120])

        let b = LocalSettingsStore(standard: d, group: g, known: known, now: now.addingTimeInterval(29 * 86_400))
        XCTAssertEqual(b.favorites, []); XCTAssertEqual(b.recents, ["wolf-creek", "big-sky", "snowbird", "vail", "taos"])
        XCTAssertEqual(b.lastResortID, "alta"); XCTAssertEqual(b.elevation, .summit); XCTAssertEqual(b.section, .models); XCTAssertEqual(b.appearance, .dark)
        XCTAssertEqual(b.stationPicks, ["alta": "x"]); XCTAssertEqual(b.alertRules, a.alertRules); XCTAssertEqual(b.drive?.times["vail"], 6120)
        XCTAssertNil(d.data(forKey: "alertRules"), "alert rules belong in the App Group")

        d.set("no-such-mountain", forKey: "lastResort"); d.set(["vail", "no-such-mountain"], forKey: "favorites")
        let c = LocalSettingsStore(standard: d, group: g, known: known, now: now.addingTimeInterval(31 * 86_400))
        XCTAssertEqual(c.lastResortID, "purgatory"); XCTAssertEqual(c.favorites, ["vail"]); XCTAssertNil(c.drive, "drive times expire after 30 days")
    }

    func testAlertRulesFromTheOldApp() throws {
        let old = #"[{"resortID":"vail","resortName":"Vail","inches":8},{"resortID":"alta","resortName":"Alta"},{"resortID":"taos","resortName":"Taos","inches":90,"byFirstChair":true},{"resortID":"stowe","resortName":"Stowe","inches":0}]"#
        let rules = try JSONDecoder().decode([AlertRule].self, from: Data(old.utf8))
        XCTAssertEqual(rules.map(\.inches), [8, 6, 36, 1]); XCTAssertEqual(rules.map(\.byFirstChair), [false, false, true, false])
        XCTAssertEqual(try JSONDecoder().decode([AlertRule].self, from: JSONEncoder().encode(rules)), rules)
    }
}
