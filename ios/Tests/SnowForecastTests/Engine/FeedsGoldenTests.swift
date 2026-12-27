import XCTest

/// logic-feeds.json: storms, Plan a day, sorts and filters, season dates, the snow map and station choices.
final class FeedsGoldenTests: XCTestCase {
    private let c = GoldenCheck(), catalog = BundledDataLoader.catalog
    private var file: [String: Any] = [:], upcoming: UpcomingFeed!, seasons: SeasonsFeed!, now = Date(timeIntervalSince1970: 0), denver = TimeZone.gmt

    override func setUpWithError() throws {
        file = try EngineGolden.file("logic-feeds")
        upcoming = try EngineGolden.decode(UpcomingFeed.self, file["upcoming"])
        seasons = try EngineGolden.decode(SeasonsFeed.self, file["seasons"])
        now = try EngineGolden.date(file["now"])
        denver = try XCTUnwrap(TimeZone(identifier: XCTUnwrap(file["viewerTimeZone"] as? String)))
        XCTAssertEqual(upcoming.resorts.count, 134); XCTAssertEqual(upcoming.stations?.count, 183)
    }
    private func drive() throws -> DriveTimes {
        let times = try XCTUnwrap((file["drive"] as? [String: Any])?["times"] as? [String: Any]).compactMapValues { $0 as? Double }
        XCTAssertLessThan(times.count, 135)                       // some mountains have no route
        return DriveTimes(lat: 39.74, lon: -104.99, label: nil, accuracy: nil, at: now, times: times)
    }

    func testEveryKeyIsRead() {
        XCTAssertEqual(Set(file.keys), ["now", "viewerTimeZone", "upcoming", "drive", "seasons", "storms", "planDays", "planDefault", "plan", "sorts", "filtered", "openOn", "seasonInfo", "stormMap", "stationPicks"])
    }

    func testStorms() throws {
        let want = try XCTUnwrap(file["storms"] as? [String: [[String: Any]]])
        for (key, ids) in [("all", catalog.resorts.map(\.id)), ("utah", catalog.resorts.filter { $0.state == "UT" }.map(\.id))] {
            let got = ScoringEngine.storms(ids, in: upcoming), storms = try XCTUnwrap(want[key])
            c.same(got.count, storms.count, "\(key) storms")
            for (s, w) in zip(got, storms) {
                let hits = try XCTUnwrap(w["hits"] as? [[String: Any]])
                c.same(s.start, w["start"], "\(key) start"); c.same(s.end, w["end"], "\(key) end"); c.same(s.today, w["today"], "\(key) today")
                c.same(s.hits.map(\.id), hits.map { $0["id"] as? String ?? "" }, "\(key) order")
                for (h, wh) in zip(s.hits, hits) { c.number(h.total, wh["total"], "\(h.id) total"); c.same(h.start, wh["start"], "\(h.id) start"); c.same(h.end, wh["end"], "\(h.id) end") }
            }
        }
        c.finish(atLeast: 150)
        XCTAssertTrue(ScoringEngine.storms(["vail", "snowbird", "nowhere"], in: upcoming).isEmpty)      // no entry, too few days, unknown
    }

    func testPlanDays() throws {
        let days = ScoringEngine.planDays(upcoming, now: now, viewer: denver)
        c.same(days, file["planDays"], "planDays"); c.same(ScoringEngine.planDefaultDay(days, now: now, viewer: denver), file["planDefault"], "planDefault")
        c.finish(atLeast: 2)
        // The phone's own calendar decides. Answers from the web app with its clock and zone set to each of these.
        let web: [(zone: String, clock: String, first: String, pick: String)] = [
            ("America/Denver", "2026-12-25T18:59:00Z", "2026-12-25", "2026-12-26"), ("America/Denver", "2026-12-25T19:00:00Z", "2026-12-26", "2026-12-26"),
            ("America/Denver", "2026-12-26T18:00:00Z", "2026-12-26", "2026-12-27"), ("America/Denver", "2026-12-27T12:00:00Z", "2026-12-27", "2026-12-29"),
            ("Asia/Tokyo", "2026-12-23T19:00:00Z", "2026-12-24", "2026-12-26"), ("Asia/Tokyo", "2026-12-25T18:59:00Z", "2026-12-26", "2026-12-27"),
            ("Asia/Tokyo", "2026-12-26T18:00:00Z", "2026-12-27", "2026-12-29"), ("Asia/Tokyo", "2026-12-27T12:00:00Z", "2026-12-28", "2026-12-29"),
            ("Pacific/Honolulu", "2026-12-23T19:00:00Z", "2026-12-24", "2026-12-26"), ("Pacific/Honolulu", "2026-12-25T19:00:00Z", "2026-12-25", "2026-12-26"),
            ("Pacific/Honolulu", "2026-12-27T12:00:00Z", "2026-12-27", "2026-12-29")]
        for w in web {
            let zone = try XCTUnwrap(TimeZone(identifier: w.zone)), at = try EngineGolden.date(w.clock), days = ScoringEngine.planDays(upcoming, now: at, viewer: zone)
            XCTAssertEqual(days.first, w.first, "\(w)"); XCTAssertEqual(days.last, "2026-12-29", "\(w)"); XCTAssertEqual(ScoringEngine.planDefaultDay(days, now: at, viewer: zone), w.pick, "\(w)")
        }
        XCTAssertNil(ScoringEngine.planDefaultDay([], now: now, viewer: denver))
    }

    func testPlanRows() throws {
        let plan = try XCTUnwrap(file["plan"] as? [String: [String: [[Any]]]]), drive = try drive()
        XCTAssertEqual(Set(plan.keys), ["any|none", "any|drive", "ikon|none", "ikon|drive"])
        for (key, days) in plan {
            XCTAssertEqual(days.count, 6)
            for (day, want) in days {
                let got = ScoringEngine.planRows(on: day, feed: upcoming, catalog: catalog, seasons: seasons, pass: key.hasPrefix("ikon") ? .ikon : nil, drive: key.hasSuffix("drive") ? drive : nil)
                c.same(got.map(\.resort.id), want.map { $0[0] as? String ?? "" }, "\(key) \(day) order")
                for (r, w) in zip(got, want) {
                    let p = "\(key) \(day) \(r.resort.id)"
                    c.number(r.by9, w[1], "\(p) by9"); c.number(r.day, w[2], "\(p) day"); c.same(r.wind?.short, w[3], "\(p) wind"); c.number(r.score, w[4], "\(p) score")
                }
            }
        }
        c.finish(atLeast: 8_000)
    }

    func testSortsAndFilters() throws {
        let sorts = try XCTUnwrap(file["sorts"] as? [String: [String]]), drive = try drive()
        XCTAssertEqual(Set(sorts.keys), Set(UpcomingSort.allCases.map(\.rawValue)))
        for sort in UpcomingSort.allCases {
            c.same(UpcomingAnalyzer.rows(upcoming, catalog: catalog, filter: UpcomingFilter(), sort: sort, drive: drive).map(\.resort.id), sorts[sort.rawValue], "\(sort)")
        }
        let near = UpcomingFilter(state: "CO", favorites: nil, pass: .epic, maxDriveHours: 3)
        c.same(UpcomingAnalyzer.rows(upcoming, catalog: catalog, filter: near, sort: .next7, drive: drive).map(\.resort.id), file["filtered"], "filtered")
        c.finish(atLeast: 8)
        let favorites = UpcomingAnalyzer.rows(upcoming, catalog: catalog, filter: UpcomingFilter(favorites: ["alta", "vail", "taos"], maxDriveHours: 0), sort: .next7, drive: nil)
        XCTAssertEqual(Set(favorites.map(\.resort.id)), ["alta", "taos"])                              // vail has no entry
        XCTAssertTrue(UpcomingAnalyzer.rows(upcoming, catalog: catalog, filter: UpcomingFilter(maxDriveHours: 8), sort: .next7, drive: nil).isEmpty)
    }

    func testSeasonDates() throws {
        let days = ["2026-12-23", "2027-04-20", "2027-06-01"]
        let closed = Set(try XCTUnwrap(file["openOn"] as? [[Any]]).map { "\($0[0]) \($0[1])" })
        for r in catalog.resorts { for d in days { c.same(ScoringEngine.isOpen(r.id, on: d, seasons), !closed.contains("\(r.id) \(d)"), "\(r.id) open on \(d)") } }
        let lines = Dictionary(uniqueKeysWithValues: try XCTUnwrap(file["seasonInfo"] as? [[Any]]).map { ("\($0[0]) \($0[1])", try XCTUnwrap($0[2] as? [String: String])) })
        for r in catalog.resorts { for d in days.prefix(2) {
            let got = ScoringEngine.season(r.id, today: d, seasons), want = lines["\(r.id) \(d)"]
            c.same(got?.long, want?["long"], "\(r.id) \(d) long"); c.same(got?.short, want?["short"], "\(r.id) \(d) short")
        } }
        c.finish(atLeast: 945)
    }

    /// Every line of the season table, because the live file has only some of them.
    func testEverySeasonLine() throws {
        func line(_ status: String, opened: String? = nil, open: String? = nil, close: String? = nil, why: String? = nil, today: String = "2026-12-12") -> [String]? {
            let feed = SeasonsFeed(season: "2026-27", updated: "", resorts: ["x": .init(status: status, opened: opened, open: open, close: close, why: why)])
            return ScoringEngine.season("x", today: today, feed).map { [$0.long, $0.short] }
        }
        XCTAssertEqual(line("closed", why: "lift work"), ["Closed for the 2026–27 season (lift work)", "Not opening"]); XCTAssertEqual(line("closed"), ["Closed for the 2026–27 season", "Not opening"])
        XCTAssertEqual(line("open", close: "2026-12-11"), ["Season ended Dec 11", "Season over"])
        XCTAssertEqual(line("open", opened: "2026-10-28", close: "2027-04-11"), ["Open since Oct 28 · last day Sun, Apr 11", "Last day Apr 11"]); XCTAssertEqual(line("open"), ["Open for the season", ""])
        XCTAssertEqual(line("tba"), ["Opening day not announced yet", "Opening TBA"])
        XCTAssertEqual(line("planned", open: "2026-12-12"), ["Opening day today", "Opens today"]); XCTAssertEqual(line("estimate", open: "2026-12-12"), ["Opening day today (estimate)", "Opens today"])
        XCTAssertEqual(line("planned", open: "2026-12-10"), ["Planned to open Dec 10; check the resort to confirm", ""])
        XCTAssertEqual(line("estimate", open: "2026-12-10", close: "2027-04-11"), ["Expected to open Dec 10; check the resort to confirm · last day Sun, Apr 11", "Last day Apr 11"])
        XCTAssertEqual(line("estimate", open: "2026-12-31"), ["Expected to open around Dec 31 (not announced)", "Opens ~Dec 31"]); XCTAssertEqual(line("planned", open: "2026-12-19"), ["Opens Sat, Dec 19", "Opens Dec 19"])
        XCTAssertNil(line("planned", open: "soon")); XCTAssertNil(ScoringEngine.season("x", today: "2026-12-12", nil)); XCTAssertTrue(ScoringEngine.isOpen("x", on: "2026-12-12", nil))
    }

    func testSnowMap() throws {
        let colors = [12: "#db2777", 6: "#7c3aed", 3: "#2563eb", 1: "#60a5fa", 0: "#a3acb9"]             // the web's color for each band
        for r in try XCTUnwrap(file["stormMap"] as? [[Any]]) {
            c.same(colors[UpcomingAnalyzer.dotBand(r[0] as? Double)], r[1], "color \(r)"); c.number(UpcomingAnalyzer.dotRadius(r[0] as? Double), r[2], "radius \(r)")
        }
        c.finish(atLeast: 20)
        let alta = try XCTUnwrap(upcoming.resorts["alta"])
        let last24 = try XCTUnwrap(alta.recent24?.inches)
        XCTAssertEqual(StormWindow.allCases.map { UpcomingAnalyzer.amount(alta, $0) ?? -1 }, [last24, -1, 0.8 + 0.6 + 6.1, 15])
        XCTAssertTrue(UpcomingAnalyzer.isCurrent(alta, try EngineGolden.resort("alta"), now: now))
        XCTAssertFalse(UpcomingAnalyzer.isCurrent(alta, try EngineGolden.resort("alta"), now: now.addingTimeInterval(8 * 86_400)))
        XCTAssertFalse(UpcomingAnalyzer.isCurrent(ResortUpcoming(), try EngineGolden.resort("alta"), now: now))
    }

    func testStationPicks() throws {
        let json = try XCTUnwrap(file["stationPicks"] as? [String: Any]), picks = try XCTUnwrap(json["picks"] as? [String: String]), want = try XCTUnwrap(json["resorts"] as? [String: Any])
        XCTAssertEqual(picks.count, 85); XCTAssertEqual(Set(picks.keys), Set(catalog.resorts.filter { $0.stationChoices.count > 1 }.map(\.id)))
        let got = UpcomingAnalyzer.applying(stationPicks: picks, to: upcoming, catalog: catalog)
        for id in picks.keys {
            guard let e = got.resorts[id] else { c.same(nil as Int?, want[id], id); continue }
            let w = try XCTUnwrap(want[id] as? [String: Any], id)
            c.onlyKeys(["season", "todayStr", "next7", "depth", "days", "recent7", "pctNormal", "tomorrowBy9", "recent24", "recent48"], w, id)
            for (key, m) in [("recent24", e.recent24), ("recent48", e.recent48), ("recent7", e.recent7), ("season", e.season), ("depth", e.depth)] {
                let wm = w[key] as? [String: Any]
                c.number(m?.inches, wm?["inches"], "\(id) \(key)"); c.same(m?.source, wm?["source"], "\(id) \(key) source"); c.same(m?.est, wm?["est"], "\(id) \(key) est")
            }
            c.number(e.pctNormal, w["pctNormal"], "\(id) pctNormal"); c.number(e.next7, w["next7"], "\(id) next7"); c.number(e.tomorrowBy9, w["tomorrowBy9"], "\(id) tomorrowBy9")
            c.same(e.todayStr, w["todayStr"], "\(id) todayStr"); c.same(e.days, try EngineGolden.decode([UpcomingDay].self, w["days"]), "\(id) days")
        }
        c.finish(atLeast: 1_700)
        // Mountains nobody changed keep every number, and so does one set back to its default.
        for (id, e) in upcoming.resorts where picks[id] == nil { XCTAssertEqual(got.resorts[id], e, id) }
        let defaults = Dictionary(uniqueKeysWithValues: catalog.resorts.compactMap { r in r.stations.first.map { (r.id, $0.id) } })
        XCTAssertEqual(UpcomingAnalyzer.applying(stationPicks: defaults, to: upcoming, catalog: catalog).resorts, upcoming.resorts)
        XCTAssertEqual(UpcomingAnalyzer.applying(stationPicks: ["alta": "gone", "nowhere": "x"], to: upcoming, catalog: catalog).resorts, upcoming.resorts)
    }

    func testStationPicksForOvernightAndEstimates() throws {
        let r = try XCTUnwrap(catalog.resorts.first { $0.stationChoices.count > 1 && !$0.stations.isEmpty }), pick = try XCTUnwrap(r.stationChoices.last)
        let night = OvernightSnow(inches: 2, start: "2026-12-22T16:00", done: true, asOf: "2026-12-23T09:00", source: nil)
        let old = ResortUpcoming(recent24: .init(inches: 1, source: "forecast models (no station)", est: true), recent48: .init(inches: 5, source: "\(r.stations[0].name) station"),
                                 recent7: .init(inches: 9, source: "resort report"), overnight: .init(inches: 7, start: night.start, done: true, asOf: night.asOf, source: "\(r.stations[0].name) station"))
        func apply(_ s: StationSnow?) throws -> ResortUpcoming {
            let feed = UpcomingFeed(generated: "", resorts: [r.id: old], stations: s.map { [pick.id: $0] })
            return try XCTUnwrap(UpcomingAnalyzer.applying(stationPicks: [r.id: pick.id], to: feed, catalog: catalog).resorts[r.id])
        }
        let silent = try apply(nil)
        XCTAssertEqual(silent.recent24, old.recent24); XCTAssertNil(silent.recent48); XCTAssertEqual(silent.recent7, old.recent7); XCTAssertNil(silent.overnight)
        let reading = try apply(StationSnow(g24: 0, g48: 3, g7: 4, night: night, season: nil, depth: nil, pctNormal: nil))
        XCTAssertEqual(reading.recent24?.inches, 0); XCTAssertNil(reading.recent24?.est); XCTAssertEqual(reading.recent7, old.recent7)
        XCTAssertEqual(reading.overnight?.inches, 2); XCTAssertEqual(reading.overnight?.source, "\(pick.name) station")
    }

    // MARK: Overnight and the last 24 hours. Answers from the web app's own functions, run on the forecast golden files.

    private func context(_ name: String) throws -> MountainContext {
        let input = try XCTUnwrap(EngineGolden.file("forecast-\(name)")["input"] as? [String: Any]), r = try EngineGolden.resort(input["resort"]), now = try EngineGolden.date(input["clock"])
        func raw(_ key: String) throws -> OpenMeteoHourly { try EngineGolden.hourly((input[key] as? [String: Any])?["hourly"]) }
        return MountainContext(resort: r, forecast: ForecastEngine.build(resort: r, elevation: .mid, deterministic: try raw("det"), ensemble: try raw("ens"),
                               calibration: try EngineGolden.decode(ResortCalibration.self, input["calibration"]), leadBias: try EngineGolden.decode(LeadBiasFeed.self, input["leadBias"]), fetchedAt: now, now: now), now: now)
    }

    func testOvernight() throws {
        func night(_ start: String, _ asOf: String) -> ResortUpcoming { ResortUpcoming(overnight: OvernightSnow(inches: 3, start: start, done: nil, asOf: asOf, source: "X station")) }
        let day = try context("cold-10am"), late = try context("after-close"), early = try context("trim-3am")
        func forecast(_ e: ResortUpcoming?, _ c: MountainContext) -> (inches: Double, estimated: Bool, done: Bool)? { UpcomingAnalyzer.overnight(e, forecast: c.forecast, nowKey: c.nowKey) }
        let none = try XCTUnwrap(forecast(nil, day)); XCTAssertEqual(none.inches, 6.280300655609804, accuracy: 1e-9); XCTAssertTrue(none.estimated && none.done)
        let gap = try XCTUnwrap(forecast(night("2026-12-22T16:00", "2026-12-22T22:00"), day)); XCTAssertEqual(gap.inches, 5.282791617302204, accuracy: 1e-9); XCTAssertTrue(gap.estimated)
        let whole = try XCTUnwrap(forecast(night("2026-12-22T16:00", "2026-12-23T09:00"), day)); XCTAssertEqual(whole.inches, 3); XCTAssertFalse(whole.estimated)
        let old = try XCTUnwrap(forecast(night("2026-01-01T16:00", "2026-12-23T09:00"), day)); XCTAssertEqual(old.inches, none.inches); XCTAssertTrue(old.estimated)
        XCTAssertNil(forecast(nil, late)); XCTAssertEqual(forecast(night("2027-01-15T16:00", "2027-01-15T16:00"), late)?.done, false)      // just past 4 pm, so tonight has no hours yet
        let dark = try XCTUnwrap(forecast(nil, early)); XCTAssertEqual(dark.inches, 0); XCTAssertFalse(dark.done)
        XCTAssertEqual(["2026-12-23T08:00", "2026-12-23T09:00", "2026-12-23T15:00", "2026-12-23T16:00", "2026-12-23T23:00"].map { UpcomingAnalyzer.overnightWindow(nowKey: $0).label },
                       ["overnight so far", "overnight", "overnight", "since 4 pm", "since 4 pm"])
    }

    /// With the feed alone, the hours come from its strip, which begins when the feed was made.
    func testOvernightFromTheFeed() throws {
        var e = ResortUpcoming(overnight: OvernightSnow(inches: 3, start: "2026-12-22T16:00", done: nil, asOf: "2026-12-23T05:00", source: "X station"),
                               hrs: HourStrip(from: "2026-12-23T05:00", snow: [0.25, 0.25, 0.25, 0.25, 9]))
        let morning = try XCTUnwrap(UpcomingAnalyzer.overnight(e, nowKey: "2026-12-23T07:00")); XCTAssertEqual(morning.inches, 3.5); XCTAssertTrue(morning.estimated); XCTAssertFalse(morning.done)
        XCTAssertEqual(UpcomingAnalyzer.overnight(e, nowKey: "2026-12-23T06:00")?.estimated, false)                                          // under half an inch added
        let noon = try XCTUnwrap(UpcomingAnalyzer.overnight(e, nowKey: "2026-12-23T12:00")); XCTAssertEqual(noon.inches, 4); XCTAssertTrue(noon.done)     // the 9 to 10 am hour isn't overnight
        e.overnight = nil
        XCTAssertNil(UpcomingAnalyzer.overnight(e, nowKey: "2026-12-23T07:00"))                                                              // the strip misses the evening
        e.hrs = HourStrip(from: "2026-12-22T16:00", snow: [1, 1, 1])
        XCTAssertEqual(UpcomingAnalyzer.overnight(e, nowKey: "2026-12-22T18:00")?.inches, 2); XCTAssertEqual(UpcomingAnalyzer.overnight(e, nowKey: "2026-12-23T12:00")?.inches, 3)
        XCTAssertNil(UpcomingAnalyzer.overnight(ResortUpcoming(), nowKey: "2026-12-23T07:00"))
    }

    func testLast24() throws {
        func report(_ inches: Double, hoursAgo: Double, reported: Double?, _ c: MountainContext) -> ResortReport {
            func iso(_ h: Double) -> String { c.now.addingTimeInterval(-h * 3600).ISO8601Format(.init(includingFractionalSeconds: true)) }
            return ResortReport(new24: inches, new48: nil, new72: nil, stormTotal: nil, overnight: nil, season: nil, baseDepth: nil, summitDepth: nil, pctOpen: nil, liftsOpen: nil, depthSrc: nil,
                                reportedAt: reported.map(iso), source: "", fetchedAt: iso(hoursAgo))
        }
        for (name, inches, first, last, checked, reported, asOf) in [
            ("cold-10am", 12.769636568371045, "2026-12-22T10:00", "2026-12-23T09:00", "checked Mon 10:26 PM", "reported Wed 7:20 AM", "as of Wed 9:20 AM"),
            ("trim-3am", 0.8435335672025132, "2026-12-23T04:00", "2026-12-24T03:00", "checked Tue 4:11 PM", "reported Thu 1:05 AM", "as of Thu 3:05 AM"),
            ("after-close", 0, "2027-01-14T16:00", "2027-01-15T15:00", "checked Thu 4:36 AM", "reported Fri 1:30 PM", "as of Fri 3:30 PM")] {
            let c = try context(name), station = Station(source: .snotel, id: "x", name: "Test", lat: 0, lon: 0, elev: 0)
            let model = ScoringEngine.last24(c, report: nil, station: nil)
            // trim-3am runs at the base in the golden file; snow doesn't depend on the elevation label.
            XCTAssertEqual(try XCTUnwrap(model.shown), inches, accuracy: 1e-9, name); XCTAssertTrue(model.isEstimate); XCTAssertEqual(model.kind, "model estimate"); XCTAssertEqual(model.hours.count, 24)
            XCTAssertEqual(model.hours.first?.time, first); XCTAssertEqual(model.hours.last?.time, last)
            let read = ScoringEngine.last24(c, report: report(4, hoursAgo: 35.9, reported: nil, c), station: nil)
            XCTAssertEqual(read.shown, 4); XCTAssertEqual(read.when, checked); XCTAssertEqual(read.kind, "resort report"); XCTAssertEqual(read.source, "Resort report"); XCTAssertFalse(read.isEstimate)
            let zero = ScoringEngine.last24(c, report: report(0, hoursAgo: 1, reported: 3, c), station: nil)
            XCTAssertEqual(zero.shown, 0); XCTAssertEqual(zero.when, reported)                                    // a measured 0 is a number, not a gap
            let measured = StationReport(station: station, past: [], h24: 0, hourlyDepth: nil, asOf: c.now.addingTimeInterval(-3600), depth: nil, season: nil, pctNormal: nil, tempF: nil)
            let old = ScoringEngine.last24(c, report: report(4, hoursAgo: 36.1, reported: nil, c), station: measured)
            XCTAssertEqual(old.shown, 0); XCTAssertEqual(old.kind, "snow station"); XCTAssertEqual(old.source, "Test snow station"); XCTAssertEqual(old.when, asOf)
        }
    }
}
