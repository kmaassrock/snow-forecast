import XCTest

final class AlertCheckerTests: XCTestCase {
    private let generated = "2026-12-23T17:00:00.000Z"                       // 10 am in Denver
    private let zones = ["vail": TimeZone(identifier: "America/Denver")!, "alta": TimeZone(identifier: "America/Denver")!]
    private func rule(_ inches: Int, chair: Bool = false, id: String = "vail") -> AlertRule { AlertRule(resortID: id, resortName: id.capitalized, inches: inches, byFirstChair: chair) }
    private func entry(_ snow: [Double], n: [Double?] = [], today: DayKey = "2026-12-23", stale: Bool? = nil) -> ResortUpcoming {
        var e = ResortUpcoming()
        e.todayStr = today; e.stale = stale
        e.days = snow.enumerated().map { upcomingDay(WebMath.addDays(today, $0.offset), $0.element, n: $0.offset < n.count ? n[$0.offset] : nil) }
        return e
    }
    private func check(_ rules: [AlertRule], _ e: ResortUpcoming, sent: Set<String> = [], after: TimeInterval = 3600) throws -> (post: [AlertChecker.Due], told: Int, checked: Int) {
        AlertChecker.due(rules: rules, feed: upcomingFeed(["vail": e], generated: generated), zones: zones, sent: sent, now: try time(generated).addingTimeInterval(after))
    }

    func testTwelveHourLimit() throws {
        let e = entry([0, 9])
        XCTAssertEqual(try check([rule(6)], e, after: 11 * 3600 + 59 * 60).post.count, 1)
        XCTAssertEqual(try check([rule(6)], e, after: 12 * 3600).checked, 1)
        let old = try check([rule(6)], e, after: 12 * 3600 + 60)
        XCTAssertEqual(old.post, []); XCTAssertEqual(old.checked, 0)
        XCTAssertEqual(AlertChecker.due(rules: [rule(6)], feed: upcomingFeed(["vail": e], generated: "soon"), zones: zones, sent: [], now: .now).checked, 0)
    }
    func testStaleOrMissingMountainIsNotChecked() throws {
        XCTAssertEqual(try check([rule(6)], entry([0, 9], stale: true)).checked, 0)
        XCTAssertEqual(try check([rule(6, id: "alta")], entry([0, 9])).checked, 0)
        XCTAssertEqual(try check([rule(6)], entry([0, 9], stale: false)).post.count, 1)
    }
    func testWords() throws {
        let day = try check([rule(6)], entry([20, 7.2, 0, 6])).post
        XCTAssertEqual(day.map(\.title), ["Powder at Vail", "Powder at Vail"])
        XCTAssertEqual(day.map(\.body), ["7\" forecast tomorrow. Tap for the full forecast.", "6\" forecast Sat. Tap for the full forecast."])
        XCTAssertEqual(day.map(\.key), ["vail|2026-12-24|6", "vail|2026-12-26|6"]); XCTAssertEqual(day[0].resortID, "vail")
        let chair = try check([rule(5, chair: true)], entry([0, 2, 0, 7], n: [0, 1, 0, 5])).post
        XCTAssertEqual(chair.map(\.body), ["5\" by first chair Sat (7\" for the day). Tap for the full forecast."])
        XCTAssertEqual(chair.map(\.key), ["vail|2026-12-26|5|9am"])
    }
    func testFirstChairSkipsDaysWithoutN() throws {
        let r = try check([rule(3, chair: true)], entry([0, 9, 9], n: [0, nil, 4]))
        XCTAssertEqual(r.post.map(\.key), ["vail|2026-12-25|3|9am"]); XCTAssertEqual(r.checked, 1)
    }
    func testChangingTheAmountArmsItAgain() throws {
        let e = entry([0, 9])
        var sent = Set(try check([rule(6)], e).post.map(\.key))
        XCTAssertEqual(try check([rule(6)], e, sent: sent).told, 1)
        let eight = try check([rule(8)], e, sent: sent).post
        XCTAssertEqual(eight.map(\.key), ["vail|2026-12-24|8"])
        sent.formUnion(eight.map(\.key))
        let back = try check([rule(6)], e, sent: sent)
        XCTAssertEqual(back.post, []); XCTAssertEqual(back.told, 1)
        XCTAssertEqual(try check([rule(6, chair: true)], entry([0, 9], n: [0, 6]), sent: sent).post.count, 1, "first-chair has its own key")
    }
    func testExactlyTheAmount() throws {
        XCTAssertEqual(try check([rule(6)], entry([0, 6])).post.count, 1)
        XCTAssertEqual(try check([rule(6)], entry([0, 5.9])).post.count, 0)
    }
    func testThreeDaysAheadAndNotToday() throws {
        XCTAssertEqual(try check([rule(6)], entry([0, 0, 0, 9])).post.map(\.key), ["vail|2026-12-26|6"])
        XCTAssertEqual(try check([rule(6)], entry([30, 0, 0, 0, 9])).post, [])
    }
    func testMountainPastMidnightWithAnOldFeed() throws {
        // Made 10 pm Denver on the 23rd; it is now 1 am on the 24th there.
        let feed = upcomingFeed(["vail": entry([0, 9, 0, 0, 8])], generated: "2026-12-24T05:00:00Z"), now = try time("2026-12-24T08:00:00Z")
        let r = AlertChecker.due(rules: [rule(6)], feed: feed, zones: zones, sent: [], now: now)
        XCTAssertEqual(r.post.map(\.key), ["vail|2026-12-27|6"], "the 24th is today now, and the 27th came into reach")
    }
    func testPruning() {
        var a = ResortUpcoming(), b = ResortUpcoming()
        a.todayStr = "2026-12-24"; b.todayStr = "2026-12-23"
        XCTAssertEqual(AlertChecker.pruned(["vail|2026-12-22|6", "vail|2026-12-23|6", "vail|2026-12-24|6|9am", "junk"], feed: upcomingFeed(["vail": a, "stowe": b])),
                       ["vail|2026-12-23|6", "vail|2026-12-24|6|9am"])
    }

    // MARK: The whole run

    private actor Poster: AlertPoster {
        let allowed: Bool, failing: Bool
        private(set) var posted: [String] = []
        init(allowed: Bool = true, failing: Bool = false) { self.allowed = allowed; self.failing = failing }
        func isAllowed() -> Bool { allowed }
        func post(_ due: AlertChecker.Due) throws { if failing { throw CancellationError() }; posted.append(due.key) }
    }
    private func run(_ d: UserDefaults, _ poster: Poster, _ feed: UpcomingFeed?) async throws -> AlertChecker.Outcome {
        await AlertChecker.run(now: try time(generated).addingTimeInterval(3600), defaults: d, zones: zones, poster: poster) { feed }
    }
    func testRunOutcomesAndSentKeys() async throws {
        let d = try scratchDefaults(), feed = upcomingFeed(["vail": entry([0, 9])], generated: generated)
        var out = try await run(d, Poster(), feed)
        XCTAssertEqual(out, .nothingNew, "no rules")
        d.set(Data(#"[{"resortID":"vail","resortName":"Vail","inches":6}]"#.utf8), forKey: "alertRules")      // saved by the old app
        d.set(["vail|2026-12-20|6"], forKey: "alertsSent")
        out = try await run(d, Poster(), nil); XCTAssertEqual(out, .noForecast)
        out = try await run(d, Poster(allowed: false), feed); XCTAssertEqual(out, .notificationsOff)
        out = try await run(d, Poster(failing: true), feed); XCTAssertEqual(out, .nothingNew)
        XCTAssertEqual(d.stringArray(forKey: "alertsSent"), [], "a failed post leaves no key, and the past one is dropped")
        let poster = Poster()
        out = try await run(d, poster, feed); XCTAssertEqual(out, .posted(1))
        XCTAssertEqual(d.stringArray(forKey: "alertsSent"), ["vail|2026-12-24|6"])
        out = try await run(d, poster, feed); XCTAssertEqual(out, .alreadyTold)
        let posted = await poster.posted
        XCTAssertEqual(posted, ["vail|2026-12-24|6"])
        out = try await run(d, poster, upcomingFeed(["vail": entry([0, 9])], generated: "2026-12-23T05:59:00Z")); XCTAssertEqual(out, .noForecast, "12 h 1 min old")
        out = try await run(d, poster, upcomingFeed(["vail": entry([0, 1])], generated: generated)); XCTAssertEqual(out, .nothingNew)
    }
    func testNoBundledForecast() { XCTAssertNil(BundledDataLoader.url("upcoming")); XCTAssertFalse(Feed.upcoming.bundled) }
}
