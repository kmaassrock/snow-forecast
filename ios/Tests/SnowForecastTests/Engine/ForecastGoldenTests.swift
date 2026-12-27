import XCTest

/// The ten whole forecasts. Hours come first, then days, then text, so the first failure points at the cause.
final class ForecastGoldenTests: XCTestCase {
    static let names = ["cold-10am", "trim-3am", "after-close", "no-ensemble", "missing-group", "no-calibration", "hidden-model", "clocks-forward", "clocks-back", "rain"]

    struct Case {
        let name: String, context: MountainContext, expect: [String: Any], days: [[String: Any]]
        var forecast: Forecast { context.forecast }
    }
    private static func load(_ name: String) throws -> Case {
        let file = try EngineGolden.file("forecast-\(name)"), input = try XCTUnwrap(file["input"] as? [String: Any]), expect = try XCTUnwrap(file["expect"] as? [String: Any])
        func raw(_ key: String) throws -> OpenMeteoHourly? { try (input[key] as? [String: Any]).map { try EngineGolden.hourly($0["hourly"]) } }
        let resort = try EngineGolden.resort(input["resort"]), now = try EngineGolden.date(input["clock"])
        let elevation = try XCTUnwrap(Elevation(rawValue: XCTUnwrap(input["elevation"] as? String)))
        let calibration = input["calibration"] is NSNull ? nil : try EngineGolden.decode(ResortCalibration.self, input["calibration"])
        let forecast = ForecastEngine.build(resort: resort, elevation: elevation, deterministic: try XCTUnwrap(raw("det")), ensemble: try raw("ens"), calibration: calibration,
                                            leadBias: try EngineGolden.decode(LeadBiasFeed.self, input["leadBias"]), fetchedAt: now, now: now)
        return Case(name: name, context: MountainContext(resort: resort, forecast: forecast, now: now), expect: expect, days: try XCTUnwrap(expect["days"] as? [[String: Any]]))
    }
    private static var built: [String: Case] = [:]
    private func each(_ body: (Case) throws -> Void) throws {
        for name in Self.names {
            let c = try Self.built[name] ?? Self.load(name)
            Self.built[name] = c
            try body(c)
        }
    }

    // MARK: In the order that finds the cause

    func test1Hours() throws { try each { Self.hours($0).finish(atLeast: 7_000, $0.name) } }
    func test2Days() throws { try each { Self.days($0).finish(atLeast: 400, $0.name) } }
    func test3Ratings() throws { try each { Self.ratings($0).finish(atLeast: 500, $0.name) } }
    func test4Text() throws { try each { Self.text($0).finish(atLeast: 25, $0.name) } }
    func test5Totals() throws { try each { try Self.totals($0).finish(atLeast: 2_500, $0.name) } }

    /// The mountain's clock decides everything, so the phone's own zone must change nothing.
    func testPhoneInTokyo() throws { try everything(in: "Asia/Tokyo") }
    func testPhoneInHonolulu() throws { try everything(in: "Pacific/Honolulu") }
    private func everything(in zone: String) throws {
        try EngineGolden.withPhone(in: zone) {
            for name in Self.names {
                let c = try Self.load(name)                      // built again here, not taken from the other tests
                for (check, least) in [(Self.hours(c), 7_000), (Self.days(c), 400), (Self.ratings(c), 500), (Self.text(c), 25), (try Self.totals(c), 2_500)] {
                    check.finish(atLeast: least, "\(name) in \(zone)")
                }
            }
        }
    }

    // MARK: Checks

    private static func hours(_ x: Case) -> GoldenCheck {
        let c = GoldenCheck(), now = x.context.nowKey
        c.same(x.forecast.todayStr, x.expect["todayStr"], "todayStr"); c.same(now, x.expect["nowKey"], "nowKey")
        c.same(x.forecast.days.map(\.date), x.days.map { $0["date"] as? String ?? "" }, "dates")
        for (d, want) in zip(x.forecast.days, x.days) {
            let hours = want["hours"] as? [[String: Any]] ?? []
            c.same(d.hours.count, hours.count, "\(d.date) hours")
            for (h, w) in zip(d.hours, hours) {
                c.onlyKeys(["time", "date", "skiDate", "hour", "past", "perModel", "perRain", "nModels", "feelsF", "rh", "snow", "swe", "rain", "tempF", "wind", "gust", "cloud", "dir", "freezeFt", "pop"], w, h.time)
                c.same(h.time, w["time"], "time"); c.same(h.date, w["date"], "\(h.time) date"); c.same(h.skiDate, w["skiDate"], "\(h.time) skiDate"); c.same(h.hour, w["hour"], "\(h.time) hour")
                c.same(h.time <= now, w["past"], "\(h.time) past"); c.same(h.isEmpty, false, "\(h.time) empty")
                c.models(h.perModel, w["perModel"], "\(h.time) perModel"); c.models(h.perRain, w["perRain"], "\(h.time) perRain")
                c.same(h.nModels, w["nModels"], "\(h.time) nModels"); c.same(h.pop, w["pop"], "\(h.time) pop")
                c.number(h.swe, w["swe"], "\(h.time) swe"); c.number(h.snow, w["snow"], "\(h.time) snow"); c.number(h.rain, w["rain"], "\(h.time) rain")
                c.number(h.tempF, w["tempF"], "\(h.time) tempF"); c.number(h.feelsF, w["feelsF"], "\(h.time) feelsF"); c.number(h.rh, w["rh"], "\(h.time) rh")
                c.number(h.wind, w["wind"], "\(h.time) wind"); c.number(h.gust, w["gust"], "\(h.time) gust"); c.number(h.cloud, w["cloud"], "\(h.time) cloud")
                c.direction(h.dir, w["dir"], "\(h.time) dir"); c.number(h.freezeFt, w["freezeFt"], "\(h.time) freezeFt")
            }
        }
        return c
    }

    private static func days(_ x: Case) -> GoldenCheck {
        let c = GoldenCheck()
        c.same(x.forecast.days.count, x.days.count, "days")
        for (d, w) in zip(x.forecast.days, x.days) {
            let p = d.date
            c.onlyKeys(["date", "hours", "past", "snow", "swe", "rainIn", "slr", "overnight", "lifts", "fallen", "hi", "lo", "feelsHi", "feelsLo", "rh", "wind", "gust", "liftGust", "dir", "cloud",
                        "snowLevel", "perModel", "nModels", "modelMin", "modelMax", "range", "pop", "rawSnow", "leadFactor", "confidence", "quality", "times", "hold", "agreement", "crowd", "sky",
                        "rainLine", "flags", "summary", "snowmaking", "fallenNow", "aheadNow"], w, p)
            c.same(d.date, w["date"], "date"); c.same(d.past, w["past"], "\(p) past"); c.same(d.pop, w["pop"], "\(p) pop"); c.same(d.nModels, w["nModels"], "\(p) nModels")
            for (key, value) in [("rawSnow", d.rawSnow), ("leadFactor", d.leadFactor), ("snow", d.snow), ("swe", d.swe), ("rainIn", d.rainIn), ("slr", d.slr), ("overnight", d.overnight),
                                 ("lifts", d.lifts), ("fallen", d.fallen), ("hi", d.hi), ("lo", d.lo), ("feelsHi", d.feelsHi), ("feelsLo", d.feelsLo), ("rh", d.rh), ("wind", d.wind),
                                 ("gust", d.gust), ("liftGust", d.liftGust), ("cloud", d.cloud), ("snowLevel", d.snowLevel), ("modelMin", d.modelMin), ("modelMax", d.modelMax)] as [(String, Double?)] {
                c.number(value, w[key], "\(p) \(key)")
            }
            c.direction(d.dir, w["dir"], "\(p) dir"); c.models(d.perModel, w["perModel"], "\(p) perModel"); c.range(d.range, w["range"], "\(p) range")
            c.number(ScoringEngine.fallen(d, x.context), w["fallenNow"], "\(p) fallenNow"); c.number(ScoringEngine.ahead(d, x.context), w["aheadNow"], "\(p) aheadNow")
        }
        return c
    }

    private static func ratings(_ x: Case) -> GoldenCheck {
        let c = GoldenCheck(), r = x.context.resort, today = x.context.todayIndex ?? 0
        for (i, (d, w)) in zip(x.forecast.days, x.days).enumerated() {
            let p = d.date
            func object(_ key: String) -> [String: Any]? { w[key] as? [String: Any] }
            c.same(ForecastEngine.confidence(d, leadDays: i - today), w["confidence"], "\(p) confidence")
            c.same(ScoringEngine.powderQuality(d)?.key, w["quality"], "\(p) quality")
            let times = ScoringEngine.powderTimes(d), wantTimes = w["times"] as? [[String: Any]] ?? []
            c.same(times.count, wantTimes.count, "\(p) times")
            for (t, wt) in zip(times, wantTimes) {
                c.onlyKeys(["key", "level", "fresh", "gust", "wet", "score"], wt, "\(p) \(t.key)")
                c.same(t.key, wt["key"], "\(p) time"); c.same(t.rating?.flakes ?? 0, wt["level"], "\(p) \(t.key) level"); c.same(t.wet, wt["wet"], "\(p) \(t.key) wet")
                c.number(t.fresh, wt["fresh"], "\(p) \(t.key) fresh"); c.number(t.gust, wt["gust"], "\(p) \(t.key) gust"); c.number(t.score, wt["score"], "\(p) \(t.key) score")
            }
            let hold = ScoringEngine.windHold(liftGust: d.liftGust ?? d.gust), wantHold = object("hold")
            c.same(hold?.likely, wantHold?["likely"], "\(p) hold.likely"); c.number(hold?.gust, wantHold?["gust"], "\(p) hold.gust")
            c.same(hold?.short, wantHold?["short"], "\(p) hold.short"); c.same(hold?.label, wantHold?["label"], "\(p) hold.label")
            let agreement = ScoringEngine.agreement(d)
            c.same(agreement?.agree, object("agreement")?["agree"], "\(p) agree"); c.same(agreement?.total, object("agreement")?["total"], "\(p) agree total")
            let crowd = ScoringEngine.crowd(d, r)
            c.same(crowd.level, object("crowd")?["level"], "\(p) crowd"); c.same(crowd.label, object("crowd")?["label"], "\(p) crowd label"); c.same(crowd.why, object("crowd")?["why"], "\(p) crowd why")
            c.same(ScoringEngine.sky(d, in: x.forecast.days)?.key, w["sky"], "\(p) sky")
            let line = ScoringEngine.rainLine(d, r)
            c.same(line?.toTop, object("rainLine")?["toTop"], "\(p) rainLine"); c.same(line?.text, object("rainLine")?["text"], "\(p) rainLine text")
            let flags = ScoringEngine.flags(d), wantFlags = w["flags"] as? [[String: Any]] ?? []
            c.same(flags.count, wantFlags.count, "\(p) flags")
            for (f, wf) in zip(flags, wantFlags) {
                c.onlyKeys(["key", "label", "kind", "say"], wf, "\(p) flag")
                c.same(f.key, wf["key"], "\(p) flag"); c.same(f.label, wf["label"], "\(p) flag label"); c.same(f.kind, wf["kind"], "\(p) flag kind"); c.same(f.say, wf["say"], "\(p) flag say")
            }
            let making = ScoringEngine.snowmaking(d), wantMaking = object("snowmaking")
            c.same(making?.key, wantMaking?["key"], "\(p) snowmaking"); c.same(making?.label, wantMaking?["label"], "\(p) snowmaking label")
            c.same(making?.hours, wantMaking?["hours"], "\(p) snowmaking hours"); c.number(making?.coldest, wantMaking?["coldest"], "\(p) snowmaking coldest")
        }
        return c
    }

    private static func text(_ x: Case) -> GoldenCheck {
        let c = GoldenCheck(), best = ScoringEngine.bestDay(x.context), want = x.expect["best"] as? [String: Any]
        for (d, w) in zip(x.forecast.days, x.days) { c.same(ScoringEngine.daySummary(d, x.context), w["summary"], "\(d.date) summary") }
        c.same(best?.day.date, want?["date"], "best day"); c.same(best?.why, want?["why"], "best why"); c.same(best?.short, want?["short"], "best short")
        c.same(ScoringEngine.summaryLine(x.context), x.expect["summaryLine"], "summaryLine"); c.same(ScoringEngine.shareText(x.context), x.expect["shareText"], "shareText")
        // Text a person sees has no narrow or fixed-width spaces, which system styles would put in.
        let all = [ScoringEngine.summaryLine(x.context), ScoringEngine.shareText(x.context)] + x.forecast.days.map { ScoringEngine.daySummary($0, x.context) }
        for t in all { c.same(t.unicodeScalars.contains { $0.value == 0x202F || $0.value == 0xA0 }, false, "spaces in \(t)") }
        return c
    }

    private static func totals(_ x: Case) throws -> GoldenCheck {
        let c = GoldenCheck(), today = try XCTUnwrap(x.context.todayIndex)
        c.onlyKeys(["todayStr", "nowKey", "days", "periods", "best", "summaryLine", "shareText", "blocks", "rangeWeather", "ensembleSample"], x.expect, x.name)
        let periods = try XCTUnwrap(x.expect["periods"] as? [Any])
        XCTAssertEqual(periods.count, 3)
        for (from, json) in zip([0, 5, 10], periods) {
            let got = ForecastEngine.periodTotal(x.forecast, from: today + from, through: today + from + 4), w = json as? [String: Any], p = "days \(from + 1)–\(from + 5)"
            c.number(got?.snow, w?["snow"], "\(p) snow"); c.range(got?.range, w?["range"], "\(p) range"); c.same(got?.first, w?["first"], "\(p) first"); c.same(got?.last, w?["last"], "\(p) last")
        }
        let blocks = ModelTables.blocks(x.context), wantBlocks = try XCTUnwrap(x.expect["blocks"] as? [[Any]])
        c.same(blocks.count, wantBlocks.count, "blocks")
        for (i, (b, w)) in zip(blocks, wantBlocks).enumerated() {
            c.same(b.isNight ? "Night" : "Day", w[0], "block \(i)"); c.same(b.hours.count, w[1], "block \(i) hours"); c.number(SnowMath.sum(b.hours, \.snow), w[2], "block \(i) snow")
        }
        let weather = try XCTUnwrap(x.expect["rangeWeather"] as? [String: [[String: Any]]])
        XCTAssertEqual(Set(weather.keys), ["t", "w", "g", "sl"])
        for kind in RangeKind.allCases where kind != .snow {
            let points = ModelTables.range(x.context, kind), want = weather[kind.rawValue] ?? []
            c.same(points.count, want.count, "\(kind) points")
            for (pt, w) in zip(points, want) {
                c.onlyKeys(["time", "date", "hour", "blend", "models"], w, "\(kind) \(pt.time)")
                c.same(pt.time, w["time"], "\(kind) time"); c.number(pt.blend, w["blend"], "\(kind) \(pt.time) blend"); c.models(pt.perModel, w["models"], "\(kind) \(pt.time)")
            }
        }
        let sample = try XCTUnwrap(x.expect["ensembleSample"] as? [String: Any])
        c.same(Set(x.forecast.ens.keys), Set(sample.keys), "ensemble days")
        for (day, members) in x.forecast.ens { c.same(members.count, sample[day], "\(day) members") }
        return c
    }

    // MARK: Rules the files can't show

    func testCasesCoverWhatTheyAreFor() throws {
        try each { x in
            switch x.name {
            case "no-ensemble":
                XCTAssertFalse(x.forecast.hasEnsemble)
                XCTAssertTrue(x.forecast.days.allSatisfy { $0.range == nil && $0.pop == nil })
                XCTAssertTrue(x.forecast.days.compactMap(\.leadFactor).allSatisfy { $0 <= 1 })
            case "clocks-forward", "clocks-back": XCTAssertTrue(x.forecast.days.allSatisfy { $0.hours.count == 24 || $0 == x.forecast.days.first || $0 == x.forecast.days.last })
            case "hidden-model": XCTAssertTrue(x.forecast.days.allSatisfy { $0.perModel[.hrrr] == nil })
            case "trim-3am": XCTAssertTrue(x.forecast.days.allSatisfy { $0.perModel[.aigfs] == nil })
            default: XCTAssertTrue(x.forecast.hasEnsemble)
            }
        }
        // The median can lift a day above the blend, by 1.306 at most in these files. Limiting this to 1 would be wrong.
        XCTAssertEqual(try XCTUnwrap(Self.built["missing-group"]).forecast.days.compactMap(\.leadFactor).max() ?? 0, 1.306495933698477, accuracy: 1e-9)
    }

    /// The running totals behind the snow chart have no golden file, so they're held to the day values and period ranges that do.
    func testSnowRange() throws {
        try each { x in
            let points = ModelTables.range(x.context, .snow), days = Array(x.context.upcoming.prefix(15)), today = try XCTUnwrap(x.context.todayIndex)
            XCTAssertEqual(points.map { String($0.time.prefix(10)) }, days.map(\.date))
            for (i, p) in points.enumerated() {
                let total = try XCTUnwrap(ForecastEngine.periodTotal(x.forecast, from: today, through: today + i))
                XCTAssertEqual(try XCTUnwrap(p.blend), total.snow, accuracy: 1e-9); XCTAssertEqual(p.lo, total.range?.lo); XCTAssertEqual(p.hi, total.range?.hi)
                for m in ModelID.allCases {
                    let through = days[...i].map { $0.perModel[m] }
                    if through.contains(nil) { XCTAssertNil(p.perModel[m]) } else { XCTAssertEqual(try XCTUnwrap(p.perModel[m]), through.compactMap { $0 }.reduce(0, +), accuracy: 1e-9) }
                }
            }
        }
    }

    func testRawBlendAndSavedCopy() throws {
        let x = try Self.load("cold-10am"), input = try XCTUnwrap(EngineGolden.file("forecast-cold-10am")["input"] as? [String: Any])
        let raw = ForecastEngine.build(resort: x.context.resort, elevation: .mid, deterministic: try EngineGolden.hourly((input["det"] as? [String: Any])?["hourly"]), ensemble: nil,
                                       calibration: try EngineGolden.decode(ResortCalibration.self, input["calibration"]), leadBias: nil, correct: false, missing: [.ukmo], fetchedAt: x.context.now, now: x.context.now)
        XCTAssertEqual(raw.missing, [.ukmo]); XCTAssertTrue(raw.days.allSatisfy { $0.leadFactor == nil && $0.rawSnow == nil })
        for (a, b) in zip(raw.days, x.forecast.days) { XCTAssertEqual(a.snow, b.rawSnow ?? b.snow, accuracy: 1e-9) }
        let saved = try JSONDecoder().decode(Forecast.self, from: JSONEncoder().encode(x.forecast))
        XCTAssertEqual(saved.days, x.forecast.days); XCTAssertEqual(saved.ens, x.forecast.ens)
    }

    func testNothingLoaded() {
        let r = BundledDataLoader.catalog.resorts[0], now = Date(timeIntervalSince1970: 1_798_054_200)
        let f = ForecastEngine.build(resort: r, elevation: .mid, deterministic: OpenMeteoHourly(time: [], series: [:]), ensemble: nil, calibration: nil, leadBias: nil, fetchedAt: now, now: now)
        let c = MountainContext(resort: r, forecast: f, now: now)
        XCTAssertTrue(f.days.isEmpty); XCTAssertNil(ScoringEngine.bestDay(c)); XCTAssertEqual(ScoringEngine.summaryLine(c), ""); XCTAssertEqual(ScoringEngine.shareText(c), "\(r.name) snow forecast")
        XCTAssertNil(ForecastEngine.periodTotal(f, from: 0, through: 4)); XCTAssertTrue(ModelTables.blocks(c).isEmpty)
        for kind in RangeKind.allCases { XCTAssertTrue(ModelTables.range(c, kind).isEmpty) }
        XCTAssertNil(ScoringEngine.last24(c, report: nil, station: nil).shown)
    }

    func testModelCatalog() {
        XCTAssertEqual(ModelID.allCases.map(\.name), ["HRRR", "NBM", "ECMWF", "GFS", "Canadian", "ICON", "UKMO", "ECMWF AI", "NOAA AI"])
        XCTAssertEqual(ModelID.allCases.map { $0.priorWeight(leadHours: 0) }, [2, 1.5, 1.5, 1, 1, 1, 1, 0, 0])
        XCTAssertEqual(ModelID.hrrr.priorWeight(leadHours: 23), 2); XCTAssertEqual(ModelID.hrrr.priorWeight(leadHours: 24), 1.5)
        XCTAssertFalse(ModelID.available(at: "sun-peaks").contains(.hrrr)); XCTAssertFalse(ModelID.available(at: "lake-louise").contains(.hrrr))
        XCTAssertFalse(ModelID.available(at: "whistler").contains(.aigfs)); XCTAssertEqual(ModelID.available(at: "alta"), ModelID.allCases)
        XCTAssertEqual(ForecastEngine.pastDays, 3); XCTAssertEqual(ForecastEngine.forecastDays, 15); XCTAssertEqual(ForecastEngine.seasonTrim, ["whistler": 0.7])
    }
}
