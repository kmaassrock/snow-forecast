import XCTest

/// logic-scoreboard.json: the bundled scoreboard, and the bundled storm check that stands in for it.
final class ScoreboardGoldenTests: XCTestCase {
    private let c = GoldenCheck(), resorts = BundledDataLoader.catalog.resorts

    func testScoreboard() throws { try check("full", board: XCTUnwrap(BundledDataLoader.decode(ScoreboardFeed.self, "scoreboard")), stormCheck: nil) }
    func testFallback() throws { try check("fallback", board: nil, stormCheck: XCTUnwrap(BundledDataLoader.decode(StormCheckFeed.self, "storm-check"))) }

    private func check(_ key: String, board: ScoreboardFeed?, stormCheck: StormCheckFeed?) throws {
        let file = try EngineGolden.file("logic-scoreboard"), x = try XCTUnwrap(file[key] as? [String: Any])
        XCTAssertEqual(Set(file.keys), ["inputs", "full", "fallback"])
        c.onlyKeys(["partial", "kinds", "sharedWith", "ranked", "overall"], x, key)
        let rows = ScoreboardAnalyzer.rows(resorts, board: board, stormCheck: stormCheck), kinds = try XCTUnwrap(x["kinds"] as? [String: String]), shared = try XCTUnwrap(x["sharedWith"] as? [String: [String]])
        c.same(rows.count, 135, "rows")
        for r in rows {
            c.same(r.kind == .ranked ? "graded" : r.kind == .tooFew ? "few" : "none", kinds[r.id], "\(r.id) kind"); c.same(r.sharedWith, shared[r.id] ?? [], "\(r.id) sharedWith")
            c.same(r.storms.count, (r.score?.storms ?? 0) + (r.score?.skipped ?? 0), "\(r.id) storms"); c.same(r.storms.map(\.from), r.storms.map(\.from).sorted(), "\(r.id) oldest first")
        }
        let ranked = rows.filter { $0.kind == .ranked }, want = try XCTUnwrap(x["ranked"] as? [[Any]])
        c.same(ranked.map(\.id), want.map { $0[0] as? String ?? "" }, "rank")
        for (r, w) in zip(ranked, want) { score(r.score, grade: w[1], share: w[2], lean: w[3], one: w[4], three: w[5], storms: w[6], skipped: w[7], r.id) }
        XCTAssertEqual(rows.prefix(ranked.count).map(\.id), ranked.map(\.id))
        XCTAssertEqual(rows.dropFirst(ranked.count).map { $0.kind == .notScored }, rows.dropFirst(ranked.count).map { $0.kind == .notScored }.sorted { !$0 && $1 })

        let o = ScoreboardAnalyzer.overall(resorts, board: board, stormCheck: stormCheck), w = try XCTUnwrap(x["overall"] as? [String: Any])
        c.onlyKeys(["storms", "skipped", "a1", "a3", "forecasts", "close", "share", "lean", "grade", "days", "stations"], w, "overall")
        score(o.score, grade: w["grade"], share: w["share"], lean: w["lean"], one: w["a1"], three: w["a3"], storms: w["storms"], skipped: w["skipped"], "overall")
        c.same(o.score.forecasts, w["forecasts"], "forecasts"); c.same(o.score.close, w["close"], "close"); c.same(o.stations, w["stations"], "stations"); c.same(o.isPartial, x["partial"], "partial")
        let days = w["days"] as? [String: [String: Any]] ?? [:]
        c.same(Set(o.days.keys.map(String.init)), Set(days.keys), "days")
        for (lead, d) in o.days {
            let wd = days[String(lead)] ?? [:]
            c.same(d.scored, wd["scored"], "scored"); c.same(d.snowyDays, wd["snowyDays"], "snowyDays"); c.same(d.caught, wd["caught"], "caught"); c.same(d.falseAlarms, wd["falseAlarms"], "falseAlarms")
        }
        c.finish(atLeast: 1_000, key)
    }
    private func score(_ s: StationScore?, grade: Any?, share: Any?, lean: Any?, one: Any?, three: Any?, storms: Any?, skipped: Any?, _ p: String) {
        c.same(s?.grade, grade, "\(p) grade"); c.number(s?.share, share, "\(p) share"); c.number(s?.lean, lean, "\(p) lean"); c.same(s?.storms, storms, "\(p) storms"); c.same(s?.skipped, skipped, "\(p) skipped")
        for (name, got, json) in [("1 day", s?.oneDay, one), ("3 days", s?.threeDay, three)] {
            let w = json as? [String: Any]
            c.same(got?.n, w?["n"], "\(p) \(name) n"); c.same(got?.close, w?["close"], "\(p) \(name) close"); c.number(got?.miss, w?["miss"], "\(p) \(name) miss")
            c.number(got?.forecast, w?["fc"], "\(p) \(name) forecast"); c.number(got?.measured, w?["measured"], "\(p) \(name) measured")
        }
    }

    func testClose() {
        XCTAssertTrue(ScoreboardAnalyzer.isClose(forecast: 3, measured: 1)); XCTAssertFalse(ScoreboardAnalyzer.isClose(forecast: 3.1, measured: 1))
        XCTAssertTrue(ScoreboardAnalyzer.isClose(forecast: 15, measured: 20)); XCTAssertFalse(ScoreboardAnalyzer.isClose(forecast: 14.9, measured: 20))
        let none = ScoreboardAnalyzer.score([])
        XCTAssertNil(none.grade); XCTAssertNil(none.share); XCTAssertNil(none.lean); XCTAssertNil(none.oneDay.miss)
        XCTAssertTrue(ScoreboardAnalyzer.rows(resorts, board: nil, stormCheck: nil).allSatisfy { $0.kind != .ranked })
    }
}
