import XCTest

final class FormatterTests: XCTestCase {
    func testDrive() {
        let cases: [(Double, String)] = [(0, "0m"), (29, "0m"), (30, "1m"), (2700, "45m"), (3569, "59m"), (3570, "1h 00m"), (3720, "1h 02m"), (6120, "1h 42m"), (36_000, "10h 00m"), (90_000, "25h 00m")]
        for (s, text) in cases { XCTAssertEqual(Format.drive(s), text) }
    }
    func testDayNames() {
        XCTAssertEqual((20...26).map { Format.weekday("2026-12-\($0)") }, ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"])
        XCTAssertEqual(Format.shortDate("2026-12-26"), "Dec 26"); XCTAssertEqual(Format.shortDate("2027-01-03"), "Jan 3"); XCTAssertEqual(Format.shortDate("2028-02-29"), "Feb 29")
        XCTAssertEqual(Format.fullDay("2026-12-26"), "Saturday, December 26"); XCTAssertEqual(Format.fullDay("2027-01-01"), "Friday, January 1")
        for clockChange in ["2027-03-14", "2026-11-01"] { XCTAssertEqual(Format.weekday(clockChange), "Sun") }
    }
    /// Day names come from the key, so a phone in Tokyo or Honolulu prints the mountain's day.
    func testDayNamesIgnoreThePhonesZone() throws {
        let before = NSTimeZone.default
        defer { NSTimeZone.default = before }
        for zone in ["Asia/Tokyo", "Pacific/Honolulu", "Pacific/Kiritimati"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
            XCTAssertEqual(Format.weekday("2026-12-26"), "Sat", zone); XCTAssertEqual(Format.shortDate("2026-12-26"), "Dec 26", zone)
        }
    }
    func testHour() {
        XCTAssertEqual((0..<24).map { Format.hour(String(format: "2026-12-26T%02d:00", $0)) },
                       ["12 AM"] + (1...11).map { "\($0) AM" } + ["12 PM"] + (1...11).map { "\($0) PM" })
    }
    /// ICU puts U+202F before AM/PM; the web app and VoiceOver want a plain space.
    func testNoNarrowOrNonBreakingSpaces() {
        let printed = (0..<24).map { Format.hour(String(format: "2026-12-26T%02d:00", $0)) }
            + [Format.fullDay("2026-12-26"), Format.shortDate("2026-12-26"), Format.weekday("2026-12-26"), Format.drive(6120), Format.spokenInches(6, estimated: true), Format.range(lo: 3, hi: 7)]
        for s in printed { XCTAssertFalse(s.unicodeScalars.contains { ["\u{202F}", "\u{00A0}", "\u{2009}"].contains($0) }, s) }
    }
    func testInchesAndRange() {
        XCTAssertEqual(Format.inches(nil), "–")
        let cases: [(Double, String)] = [(0, "0\""), (0.049, "0\""), (0.05, "0.1\""), (0.4, "0.4\""), (0.96, "1.0\""), (1, "1\""), (6.49, "6\""), (6.5, "7\""), (12.2, "12\"")]
        for (v, text) in cases { XCTAssertEqual(Format.inches(v), text) }
        XCTAssertEqual(Format.range(lo: 3, hi: 7), "3–7\""); XCTAssertEqual(Format.range(lo: 0, hi: 0.5), "0–0.5\""); XCTAssertEqual(Format.range(lo: 5.6, hi: 13.4), "6–13\"")
        XCTAssertEqual(Format.range(SnowRange(lo: 2.5, hi: 9.4, p50: 5, n: 82)), "3–9\""); XCTAssertEqual(Format.range(nil), "–")
    }
    func testAge() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cases: [(Double, String)] = [(-5, "just now"), (0.4, "just now"), (1, "1 min ago"), (12, "12 min ago"), (59.4, "59 min ago"), (60, "1 hr ago"), (89, "1 hr ago"), (90, "2 hr ago"),
                                         (300, "5 hr ago"), (2879, "48 hr ago"), (2880, "2 days ago"), (7200, "5 days ago")]
        for (minutes, text) in cases { XCTAssertEqual(Format.age(now.addingTimeInterval(-minutes * 60), now: now), text, "\(minutes)") }
    }
    func testSpokenInches() {
        XCTAssertEqual([0, 0.4, 1, 1.4, 6.5].map { Format.spokenInches($0) }, ["0 inches", "0.4 inches", "1 inch", "1 inch", "7 inches"])
        XCTAssertEqual(Format.spokenInches(6, estimated: true), "about 6 inches")
        XCTAssertFalse(Format.spokenInches(6).contains("\""))
    }
    func testFeetInt() {
        XCTAssertEqual([0, 100, 3048, 3527].map(Format.feetInt), [0, 330, 10_000, 11_570])
        XCTAssertEqual(Format.feet(meters: 3527), "11,570′")
    }
}
