import XCTest

/// logic-stations.json: live reports, seasons, nearby stations and distances.
final class StationsGoldenTests: XCTestCase {
    private let c = GoldenCheck(), station = Station(source: .snotel, id: "x", name: "Test", lat: 0, lon: 0, elev: 0)
    private var file: [String: Any] = [:], now = Date(timeIntervalSince1970: 0)
    override func setUpWithError() throws { file = try EngineGolden.file("logic-stations"); now = try EngineGolden.date(file["now"]) }
    private func ms(_ d: Date?) -> Double? { d.map { $0.timeIntervalSince1970 * 1000 } }

    func testEveryKeyIsRead() { XCTAssertEqual(Set(file.keys), ["now", "report", "season", "nearby", "distanceKm"]) }

    func testReport() throws {
        let cases = try XCTUnwrap(file["report"] as? [[String: Any]])
        XCTAssertEqual(cases.map { $0["name"] as? String }, ["fresh", "old-hourly", "none"])
        for x in cases {
            let name = try XCTUnwrap(x["name"] as? String), w = try XCTUnwrap(x["expect"] as? [String: Any]), temp = try XCTUnwrap(x["temp"] as? [String: Any])
            let hours = try XCTUnwrap(x["hours"] as? [[String: Any]]).map { (time: try XCTUnwrap($0["date"] as? String), inches: try XCTUnwrap($0["value"] as? Double)) }
            let r = HistoryAnalyzer.report(station, depthByDate: try XCTUnwrap(x["depthByDate"] as? [String: Double]), hours: hours,
                                           temp: (try XCTUnwrap(temp["date"] as? String), try XCTUnwrap(temp["value"] as? Double)), offset: try XCTUnwrap(x["utcOffsetHours"] as? Int) * 3600,
                                           today: try XCTUnwrap(x["today"] as? String), pctNormal: 88, now: now)
            c.onlyKeys(["station", "past", "h24", "hourlyDepth", "asOf", "depth", "season", "pctNormal", "tempF"], w, name)
            c.same(r.station.name, w["station"], "\(name) station"); c.number(r.h24, w["h24"], "\(name) h24"); c.number(ms(r.asOf), w["asOf"], "\(name) asOf"); c.number(r.depth, w["depth"], "\(name) depth")
            c.number(r.season, w["season"], "\(name) season"); c.number(r.pctNormal, w["pctNormal"], "\(name) pctNormal"); c.number(r.tempF, w["tempF"], "\(name) tempF")
            let past = try XCTUnwrap(w["past"] as? [[String: Any]]), depths = w["hourlyDepth"] as? [[String: Any]]
            c.same(r.past.count, past.count, "\(name) past"); c.same(r.hourlyDepth?.count, depths?.count, "\(name) hourlyDepth")
            for (p, wp) in zip(r.past, past) { c.same(p.date, wp["date"], "\(name) past"); c.number(p.newSnow, wp["newSnow"], "\(name) \(p.date)"); c.same(p.known, wp["known"], "\(name) \(p.date) known") }
            for (d, wd) in zip(r.hourlyDepth ?? [], depths ?? []) { c.number(ms(d.at), wd["t"], "\(name) depth time"); c.number(d.inches, wd["depth"], "\(name) depth") }
        }
        c.finish(atLeast: 200)
    }

    /// Damaged stamps are skipped, and Aug and Sep belong to the season that hasn't started.
    func testReportEdges() {
        let r = HistoryAnalyzer.report(station, depthByDate: ["2026-09-14": 0, "2026-09-15": 5], hours: [("bad", 3), ("2026-09-15 12:00", 40), ("", 9)], temp: ("??", 20), offset: -7 * 3600,
                                       today: "2026-09-15", pctNormal: nil, now: Date(timeIntervalSince1970: 1_789_502_400))
        XCTAssertEqual(r.season, 0); XCTAssertEqual(r.depth, 40); XCTAssertEqual(r.h24, 0); XCTAssertNil(r.tempF)
    }

    func testSeason() throws {
        let x = try XCTUnwrap(file["season"] as? [String: Any]), depths = try XCTUnwrap(x["depths"] as? [String: Double]), json = try XCTUnwrap(x["station"] as? [String: Any])
        c.onlyKeys(["depths", "station", "current", "previous", "average", "powder6", "powder12", "normal6", "normal12"], x, "season")
        let normals = try EngineGolden.decode(SeasonNormalsFeed.Station.self, json), current = HistoryAnalyzer.series(depths, startYear: 2026, today: "2026-12-23")
        for (key, got) in [("current", current), ("previous", HistoryAnalyzer.series(depths, startYear: 2025, today: "2026-12-23"))] {
            let want = try XCTUnwrap(x[key] as? [[String: Any]])
            c.same(got.count, want.count, key)
            for (d, w) in zip(got, want) { c.same(d.date, w["date"], key); c.number(d.depth, w["depth"], "\(key) \(d.date) depth"); c.number(d.newSnow, w["newSnow"], "\(key) \(d.date) new") }
        }
        let average = HistoryAnalyzer.average(try XCTUnwrap(normals.avg), for: current), want = try XCTUnwrap(x["average"] as? [[String: Any]])
        c.same(average.count, want.count, "average")
        for (i, (a, w)) in zip(average, want).enumerated() { c.same(current[i].date, w["date"], "average date"); c.number(a, w["depth"], "average \(current[i].date)") }
        c.same(HistoryAnalyzer.powderDays(current, atLeast: 6), x["powder6"], "powder6"); c.same(HistoryAnalyzer.powderDays(current, atLeast: 12), x["powder12"], "powder12")
        for (key, p) in [("normal6", normals.p6), ("normal12", normals.p12)] {
            let want = try XCTUnwrap(x[key] as? [Any])
            XCTAssertEqual(want.count, current.count)
            for (d, w) in zip(current, want) { c.number(HistoryAnalyzer.powderNormal(p, on: d.date), w, "\(key) \(d.date)") }
        }
        c.finish(atLeast: 2_700)
        XCTAssertNil(HistoryAnalyzer.powderNormal(nil, on: "2026-12-23")); XCTAssertNil(HistoryAnalyzer.powderNormal([1], on: "2026-07-04"))
        XCTAssertEqual(HistoryAnalyzer.series([:], startYear: 2027, today: "2026-12-23").count, 274)              // a season with Feb 29
        XCTAssertEqual(HistoryAnalyzer.seasonName(2099), "2099–00")
    }

    func testNearby() throws {
        let cases = try XCTUnwrap(file["nearby"] as? [[String: Any]])
        XCTAssertEqual(cases.map { $0["name"] as? String }, ["hourly", "mixed", "daily", "too-old", "empty"])
        for marked in [true, false] {                             // with the daily readings marked, and worked out from their spacing
            for x in cases {
                let name = "\(x["name"] ?? "") \(marked)", w = try XCTUnwrap(x["expect"] as? [String: Any])
                let points = try XCTUnwrap(x["raw"] as? [[String: Any]]).map {
                    StationReport.Depth(at: Date(timeIntervalSince1970: try XCTUnwrap($0["t"] as? Double) / 1000), inches: try XCTUnwrap($0["depth"] as? Double), isDaily: marked && $0["day"] as? Bool == true)
                }
                let kind: NearbyStationRow.Kind = switch x["kind"] as? String { case "mixed": .mixed; case "daily": .daily; default: .hourly }
                let r = HistoryAnalyzer.nearbyStats(station, kind, points, tempF: x["tempF"] as? Double, now: now)
                c.onlyKeys(["kind", "pts", "last", "depth", "tempF", "d24", "d48", "approx24", "approx48", "missing"], w, name)
                if case .missing(let reason) = r.kind { c.same(reason, w["missing"], name) } else { c.same(nil as String?, w["missing"], name); c.same(Self.word(r.kind), w["kind"], "\(name) kind") }
                c.number(r.depth, w["depth"], "\(name) depth"); c.number(r.d24, w["d24"], "\(name) d24"); c.number(r.d48, w["d48"], "\(name) d48"); c.number(r.tempF, w["tempF"], "\(name) tempF")
                c.same(r.approx24, w["approx24"] ?? false, "\(name) approx24"); c.same(r.approx48, w["approx48"] ?? false, "\(name) approx48")
                let want = w["pts"] as? [[String: Any]] ?? []
                c.same(r.points.count, want.count, "\(name) points"); c.number(ms(r.points.last?.at), w["last"], "\(name) last")
                for (p, wp) in zip(r.points, want) { c.number(ms(p.at), wp["t"], "\(name) time"); c.number(p.inches, wp["depth"], "\(name) smoothed"); c.same(p.isDaily, wp["day"] ?? false, "\(name) daily") }
            }
        }
        c.finish(atLeast: 700)
    }
    /// Unmarked lists where the first hourly reading comes at other times, and lists of one kind only.
    func testMixedWithoutMarks() {
        func daily(_ hours: [Double]) -> [Bool] {
            let points = hours.map { StationReport.Depth(at: now.addingTimeInterval($0 * 3600), inches: 10) }
            return HistoryAnalyzer.nearbyStats(station, .mixed, points, tempF: nil, now: now).points.map(\.isDaily)
        }
        XCTAssertEqual(daily([-80, -56, -32, -30, -29, 0]), [true, true, true, false, false, false])
        XCTAssertEqual(daily([-80, -56, -30, -29, 0]), [true, true, false, false, false])
        XCTAssertEqual(daily([-80, -32, -30, 0]), [true, true, false, false])                  // a day missing
        XCTAssertEqual(daily([-72, -48, -24]), [true, true, true]); XCTAssertEqual(daily([-3, -2, -1]), [false, false, false]); XCTAssertEqual(daily([-1]), [false])
    }
    private static func word(_ k: NearbyStationRow.Kind) -> String { switch k { case .hourly: "hourly"; case .mixed: "mixed"; case .daily: "daily"; case .missing: "missing" } }

    func testDistances() throws {
        for r in try XCTUnwrap(file["distanceKm"] as? [[Any]]) {
            let resort = try EngineGolden.resort(r[0]), s = try XCTUnwrap(resort.stations.first { $0.id == r[1] as? String })
            c.number(SnowMath.distanceKm(resort.base[0], resort.base[1], s.lat, s.lon), r[2], "\(r)")
        }
        c.finish(atLeast: 40)
    }
}
