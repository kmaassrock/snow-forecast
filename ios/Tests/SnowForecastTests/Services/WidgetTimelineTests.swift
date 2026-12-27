import XCTest

final class WidgetTimelineTests: XCTestCase {
    private func feed(_ days: [Double], today: DayKey = "2026-12-23", generated: String = "2026-12-23T17:00:00Z", stale: Bool? = nil) -> UpcomingFeed {
        var e = ResortUpcoming()
        e.todayStr = today; e.stale = stale; e.next7 = days.reduce(0, +); e.recent24 = MeasuredSnow(inches: 4)
        e.days = days.enumerated().map { upcomingDay(WebMath.addDays(today, $0.offset), $0.element) }
        return upcomingFeed(["vail": e], generated: generated)
    }

    func testNowAndTheMountainsMidnight() throws {
        let now = try time("2026-12-23T19:00:00Z"), e = WidgetTimeline.entries(try resort("vail"), feed: feed([1, 2, 6, 0, 0, 0, 3]), now: now)
        XCTAssertEqual(e.map(\.date), [now, try time("2026-12-24T07:00:00Z")])
        let (a, b) = (e[0].snapshot, e[1].snapshot)
        XCTAssertEqual(a.name, "Vail"); XCTAssertEqual(a.next7, 12); XCTAssertEqual(a.tomorrow, 2); XCTAssertEqual(a.last24, 4); XCTAssertEqual(a.dataAge, 7200); XCTAssertTrue(a.anyPowder)
        XCTAssertEqual(a.bars.map(\.date), (24...29).map { "2026-12-\($0)" })
        XCTAssertEqual(b.tomorrow, 6, "tomorrow moved on"); XCTAssertEqual(b.next7, 11, "without the day that ended"); XCTAssertEqual(b.bars.first?.date, "2026-12-25")
    }
    func testMidnightFollowsTheMountain() throws {
        let now = try time("2026-12-24T05:30:00Z"), f = feed([1, 2, 3])             // 12:30 am in Vermont, 10:30 pm in Colorado
        var east = f; east.resorts["stowe"] = f.resorts["vail"]
        XCTAssertEqual(WidgetTimeline.entries(try resort("vail"), feed: f, now: now)[0].snapshot.tomorrow, 2)
        XCTAssertEqual(WidgetTimeline.entries(try resort("stowe"), feed: east, now: now)[0].snapshot.tomorrow, 3)
    }
    func testClocksChange() throws {
        let e = WidgetTimeline.entries(try resort("vail"), feed: nil, now: try time("2027-03-14T18:00:00Z"))
        XCTAssertEqual(e[1].date, try time("2027-03-15T06:00:00Z"))
    }
    func testNoMatchingDay() throws {
        let vail = try resort("vail"), old = WidgetTimeline.entries(vail, feed: feed([9, 9, 9]), now: try time("2026-12-30T19:00:00Z"))[0].snapshot
        XCTAssertNil(old.next7); XCTAssertNil(old.tomorrow); XCTAssertNil(old.last24); XCTAssertTrue(old.bars.isEmpty); XCTAssertFalse(old.anyPowder); XCTAssertNotNil(old.dataAge)
        let last = WidgetTimeline.entries(vail, feed: feed([9, 9, 9]), now: try time("2026-12-25T19:00:00Z"))[0].snapshot
        XCTAssertNil(last.tomorrow); XCTAssertEqual(last.next7, 9); XCTAssertNil(last.last24, "two days old")
    }
    func testStaleOrNoData() throws {
        let vail = try resort("vail"), now = try time("2026-12-23T19:00:00Z")
        for f in [nil, feed([1, 9], stale: true), upcomingFeed([:])] {
            let s = WidgetTimeline.entries(vail, feed: f, now: now)[0].snapshot
            XCTAssertEqual(s.name, "Vail"); XCTAssertNil(s.next7); XCTAssertNil(s.tomorrow); XCTAssertFalse(s.anyPowder)
        }
        XCTAssertNil(WidgetTimeline.entries(vail, feed: nil, now: now)[0].snapshot.dataAge)
    }
    func testPowderFlag() throws {
        let vail = try resort("vail"), now = try time("2026-12-23T19:00:00Z")
        XCTAssertFalse(WidgetTimeline.entries(vail, feed: feed([5.9, 5.9]), now: now)[0].snapshot.anyPowder)
        XCTAssertTrue(WidgetTimeline.entries(vail, feed: feed([0, 0, 0, 0, 0, 0, 6]), now: now)[0].snapshot.anyPowder)
    }
}
