import XCTest

/// logic-runs.json: the last 3 runs, how a day's forecast changed, and thaws.
final class RunsGoldenTests: XCTestCase {
    private let c = GoldenCheck()
    private var file: [String: Any] = [:], now = Date(timeIntervalSince1970: 0)
    override func setUpWithError() throws { file = try EngineGolden.file("logic-runs"); now = try EngineGolden.date(file["now"]) }

    func testEveryKeyIsRead() { XCTAssertEqual(Set(file.keys), ["now", "nowKey", "runs", "trends", "pastWeather"]) }

    /// The file has our hours without days, so they go into one made-up day.
    private func context() throws -> MountainContext {
        let ours = try XCTUnwrap((file["runs"] as? [String: Any])?["ours"] as? [String: [String: [String: Double]]])
        let hours = try ours.keys.sorted().map { t in
            EngineGolden.hour(t, perModel: Dictionary(uniqueKeysWithValues: try XCTUnwrap(ours[t]?["perModel"]).map { (try XCTUnwrap(ModelID(rawValue: $0.key)), $0.value) }))
        }
        let forecast = Forecast(resortID: "alta", elevation: .mid, days: [EngineGolden.day("2026-12-23", hours: hours)], ens: [:], todayStr: "2026-12-23", hasEnsemble: false, missing: [], fetchedAt: now)
        let context = MountainContext(resort: try EngineGolden.resort("alta"), forecast: forecast, now: now)
        XCTAssertEqual(context.nowKey, file["nowKey"] as? String)
        return context
    }

    func testLastRuns() throws {
        let runs = try XCTUnwrap(file["runs"] as? [String: Any]), previous = try EngineGolden.hourly(runs["hourly"]), want = try XCTUnwrap(runs["expect"] as? [String: [String: Any]]), context = try context()
        let rows = RunTrendAnalyzer.rows(previous: previous, context)
        c.same(rows.map(\.model.rawValue), ModelID.allCases.map(\.rawValue).filter { want[$0] != nil }, "models")
        for r in rows {
            let w = want[r.model.rawValue] ?? [:]
            c.onlyKeys(["d2", "d1", "now", "hours", "word"], w, r.model.rawValue)
            c.number(r.d2, w["d2"], "\(r.model) d2"); c.number(r.d1, w["d1"], "\(r.model) d1"); c.number(r.now, w["now"], "\(r.model) now"); c.same(r.hours, w["hours"], "\(r.model) hours"); c.same(r.word, w["word"], "\(r.model) word")
        }
        c.finish(atLeast: 25)
        // "vs. yesterday" uses every hour the newest two runs share, so ICON covers 144 here, not 120. Answers from the web app's lastRuns with no third run.
        let delta = RunTrendAnalyzer.deltaVsYesterday(previous: previous, context)
        XCTAssertEqual(Set(delta.keys), [.hrrr, .ecmwf, .gfs, .icon])
        for (m, d) in [.hrrr: -2.519, .ecmwf: -6.490000000000004, .gfs: 0, .icon: -6.627500000000003] as [ModelID: Double] { XCTAssertEqual(try XCTUnwrap(delta[m]), d, accuracy: 1e-9, m.name) }
    }

    func testWords() {
        XCTAssertEqual([(0, 1), (0, 0.9), (10, 11.4), (10, 11.8), (10, 8.4), (10, 8.6), (3, 2)].map { RunTrendAnalyzer.word(oldest: $0.0, now: $0.1) },
                       ["rising", "steady", "steady", "rising", "falling", "steady", "falling"])
    }

    func testTrends() throws {
        let alta = try EngineGolden.resort("alta"), id = try XCTUnwrap(alta.stations.first?.id), cases = try XCTUnwrap(file["trends"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 7)
        for x in cases {
            let name = try XCTUnwrap(x["name"] as? String), date = try XCTUnwrap(x["date"] as? String), w = x["expect"] as? [String: Any]
            let feed = try EngineGolden.decode(ForecastTrendFeed.self, ["updated": "2026-12-23", "stations": [id: [date: x["day"], WebMath.addDays(date, -1): x["before"]]]])
            let t = ScoringEngine.trend(EngineGolden.day(date), alta, feed)
            c.number(t?.pct, w?["pct"], "\(name) pct"); c.same(t?.olderMade, w?["olderMade"], "\(name) olderMade"); c.same(t?.isNew, w?["isNew"], "\(name) isNew"); c.same(t.map(ScoringEngine.trendText), x["text"], "\(name) text")
        }
        c.finish(atLeast: 28)
        XCTAssertNil(ScoringEngine.trend(EngineGolden.day("2026-12-26"), alta, nil))
        XCTAssertEqual([1, 2.04, 0.5, -0.5].map { ScoringEngine.trendText(DayTrend(pct: $0, olderMade: "2026-12-20", isNew: false)) },
                       ["2× bigger than on Sun", "3× bigger than on Sun", "up 50% since Sun", "down 50% since Sun"])
    }

    func testPastWeather() throws {
        let cases = try XCTUnwrap(file["pastWeather"] as? [[String: Any]]), nowKey = try XCTUnwrap(file["nowKey"] as? String)
        XCTAssertEqual(cases.map { $0["name"] as? String }, ["cycles", "hover-at-32", "starts-warm", "always-warm", "always-cold"])
        for x in cases {
            let name = try XCTUnwrap(x["name"] as? String), raw = try EngineGolden.hourly(x["hourly"]), hours = HistoryAnalyzer.pastHours(raw, nowKey: nowKey), want = try XCTUnwrap(x["hours"] as? [[String: Any]])
            c.same(hours.count, want.count, "\(name) hours")
            for (h, w) in zip(hours, want) {
                c.same(h.time, w["time"], name); c.same(h.date, w["date"], "\(name) \(h.time) date"); c.same(h.hour, w["hour"], "\(name) \(h.time) hour"); c.number(h.tempF, w["tempF"], "\(name) \(h.time) tempF")
                c.number(h.sweMm, w["sweMm"], "\(name) \(h.time) swe"); c.number(h.rainMm, w["rainMm"], "\(name) \(h.time) rain"); c.number(h.snowIn, w["snowIn"], "\(name) \(h.time) snow"); c.number(h.rainIn, w["rainIn"], "\(name) \(h.time) rainIn")
            }
            let thaws = HistoryAnalyzer.thaws(hours), wantThaws = try XCTUnwrap(x["thaws"] as? [[String: Any]])
            c.same(thaws.count, wantThaws.count, "\(name) thaws")
            for (t, w) in zip(thaws, wantThaws) {
                c.same(t.from.time, w["from"], "\(name) from"); c.same(t.to?.time, w["to"], "\(name) to"); c.same(t.startedEarlier, w["early"], "\(name) early"); c.number(t.peakF, w["peak"], "\(name) peak")
            }
            // Open-Meteo names the columns after the model when asked for more than one.
            XCTAssertEqual(HistoryAnalyzer.pastHours(OpenMeteoHourly(time: raw.time, series: Dictionary(uniqueKeysWithValues: raw.series.map { ("\($0.key)_ecmwf_ifs", $0.value) })), nowKey: nowKey), hours)
        }
        c.finish(atLeast: 14_000)
        XCTAssertTrue(HistoryAnalyzer.thaws([]).isEmpty)
    }
}
