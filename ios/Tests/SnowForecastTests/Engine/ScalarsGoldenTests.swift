import XCTest

/// scalars.json: single rules, checked first because everything else is built on them.
final class ScalarsGoldenTests: XCTestCase {
    private let c = GoldenCheck()
    private func rows(_ key: String, _ count: Int, line: UInt = #line) throws -> [[Any]] {
        let rows = try XCTUnwrap(EngineGolden.file("scalars")[key] as? [[Any]], key, line: line)
        XCTAssertEqual(rows.count, count, key, line: line)
        return rows
    }
    private func number(_ x: Any) throws -> Double { try XCTUnwrap(x as? Double) }
    private func text(_ x: Any) throws -> String { try XCTUnwrap(x as? String) }

    func testEveryKeyIsRead() throws {
        XCTAssertEqual(Set(try EngineGolden.file("scalars").keys), ["snowRatio", "snowType", "snowWaterMm", "fmtIn", "ftLabel", "compass", "wetBulbF", "niceStep",
                                                                   "precipClass", "skiDate", "holidays", "search", "seasonOf"])
    }

    func testSnowPhysics() throws {
        for r in try rows("snowRatio", 498) { c.number(SnowPhysics.ratio(tMaxC: try number(r[0]), windMph: try number(r[1])), r[2], "snowRatio \(r)") }
        for r in try rows("snowWaterMm", 4) { c.number(SnowPhysics.waterMm(snowfallCm: try number(r[0]), precipMm: r[1] as? Double), r[2], "snowWaterMm \(r)") }
        for r in try rows("wetBulbF", 105) { c.number(SnowPhysics.wetBulbF(tempF: r[0] as? Double, rh: r[1] as? Double), r[2], "wetBulbF \(r)") }
        for r in try rows("snowType", 8) { c.same(SnowMath.snowType(try number(r[0])).rawValue, r[1], "snowType \(r)") }
        c.finish(atLeast: 615)
    }

    func testFormats() throws {
        for r in try rows("fmtIn", 16) { c.same(Format.inches(r[0] as? Double), r[1], "fmtIn \(r)") }
        for r in try rows("ftLabel", 6) { c.same(Format.feet(meters: try number(r[0])), r[1], "ftLabel \(r)") }
        for r in try rows("compass", 49) { c.same(Format.compass(try number(r[0])), r[1], "compass \(r)") }
        for r in try rows("skiDate", 4) { c.same(WebMath.skiDate(try text(r[0])), r[1], "skiDate \(r)") }
        for r in try rows("seasonOf", 3) { c.same(HistoryAnalyzer.seasonName(HistoryAnalyzer.skiSeason(of: try text(r[0]))), r[1], "seasonOf \(r)") }
        c.finish(atLeast: 78)
    }

    func testTables() throws {
        for r in try rows("niceStep", 11) { c.number(ModelTables.niceStep(try number(r[0])), r[1], "niceStep \(r)") }
        for r in try rows("precipClass", 6) { c.same(ModelTables.precipClass(snow: try number(r[0]), rain: try number(r[1])), r[2], "precipClass \(r)") }
        c.finish(atLeast: 17)
    }

    /// Every day from Oct 2025 for 1,501 days at a US, a BC and a Quebec mountain, ordinary days included.
    func testHolidays() throws {
        for r in try rows("holidays", 3) {
            let resort = try EngineGolden.resort(r[0])
            let want = Dictionary(uniqueKeysWithValues: try XCTUnwrap(r[1] as? [[Any]]).map { (try text($0[0]), try XCTUnwrap($0[1] as? [String: Any])) })
            var seen = 0
            for i in 0...1500 {
                let day = WebMath.addDays("2025-10-01", i), got = ScoringEngine.holidayPeriod(day, state: resort.state)
                c.same(got?.name, want[day]?["name"], "\(resort.id) \(day)"); c.same(got?.long, want[day]?["long"], "\(resort.id) \(day) long")
                XCTAssertEqual(ScoringEngine.holiday(day, resort), got?.name)
                if got != nil { seen += 1 }
            }
            XCTAssertEqual(seen, want.count, resort.id)
        }
        c.finish(atLeast: 9006)
    }

    func testSearch() throws {
        let catalog = BundledDataLoader.catalog
        for r in try rows("search", 8) {
            let query = try text(r[0]), words = ResortSearch.normalize(query).split(separator: " ").map(String.init)
            let want = Dictionary(uniqueKeysWithValues: try XCTUnwrap(r[1] as? [[Any]]).map { (try text($0[0]), $0[1]) })
            for resort in catalog.resorts { c.same(ResortSearch.score(resort, words: words, catalog: catalog), want[resort.id] ?? 0, "\(query): \(resort.id)") }
        }
        c.finish(atLeast: 1080)
        XCTAssertEqual(["Mt. Bachelor", "MT.BAKER", "mtn st", "  Petite-Rivière-Saint-François, QC ", "st. mt.st", "É_mt"].map(ResortSearch.normalize),
                       ["mount bachelor", "mountbaker", "mtn saint", "petite riviere saint francois qc", "saint mountst", "e mt"])
        XCTAssertEqual(ResortSearch.score(catalog.resorts[0], words: [], catalog: catalog), 4)
    }

    func testDates() {
        XCTAssertEqual(EngineDate.dayNumber("1970-01-01"), 0); XCTAssertEqual(EngineDate.dayNumber("2000-03-01"), 11017); XCTAssertEqual(EngineDate.dayNumber("1969-12-31"), -1)
        for i in 0...1500 {
            let day = WebMath.addDays("2025-10-01", i)
            XCTAssertEqual(EngineDate.dayNumber(day).map { Double($0) * 86_400 }, WebMath.date(day).timeIntervalSince1970, day)
        }
        XCTAssertEqual(EngineDate.seconds("2026-12-23 19:30"), 1_798_054_200)
        XCTAssertEqual(EngineDate.addHours("2026-12-31T22:00", 3), "2027-01-01T01:00"); XCTAssertEqual(EngineDate.addHours("2027-01-01T01:00", -2), "2026-12-31T23:00")
        for bad in ["", "2026-12", "2026-13-01", "26-12-01", "not a date", "2026-1a-01"] { XCTAssertNil(EngineDate.dayNumber(bad), bad); XCTAssertNil(EngineDate.seconds(bad), bad) }
    }
}
