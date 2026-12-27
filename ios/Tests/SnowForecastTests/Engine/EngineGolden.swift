import XCTest

/// Reads the golden files and compares by the rules in 01 §5.3: numbers within 1e-9 × max(1, |b|), directions around 360, everything else exactly.
enum EngineGolden {
    private final class Token {}
    private static var cache: [String: [String: Any]] = [:]

    static func file(_ name: String) throws -> [String: Any] {
        if let hit = cache[name] { return hit }
        let url = try XCTUnwrap(Bundle(for: Token.self).url(forResource: name, withExtension: "json", subdirectory: "Golden"), name)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any], name)
        cache[name] = json
        return json
    }
    /// A piece of a golden file through the app's own decoder.
    static func decode<T: Decodable>(_ type: T.Type, _ json: Any?) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: XCTUnwrap(json)))
    }
    static func hourly(_ json: Any?) throws -> OpenMeteoHourly {
        var columns = try XCTUnwrap(json as? [String: [Any]])
        let time = try XCTUnwrap(columns.removeValue(forKey: "time") as? [String])
        return OpenMeteoHourly(time: time, series: columns.mapValues { $0.map { $0 as? Double } })
    }
    static func date(_ iso: Any?) throws -> Date {
        let s = try XCTUnwrap(iso as? String)
        return try Date(s, strategy: .iso8601)
    }
    static func resort(_ id: Any?) throws -> Resort { try XCTUnwrap(BundledDataLoader.catalog.byID[XCTUnwrap(id as? String)]) }

    /// Runs `body` as if the phone were set to another zone. `TimeZone.current` ignores `NSTimeZone.default`, so this changes TZ, which it reads.
    static func withPhone(in zone: String, _ body: () throws -> Void) throws {
        func set(_ tz: String?) { if let tz { setenv("TZ", tz, 1) } else { unsetenv("TZ") }; tzset(); NSTimeZone.resetSystemTimeZone() }
        let old = ProcessInfo.processInfo.environment["TZ"]
        set(zone)
        defer { set(old) }
        // Every way code could pick up the phone's zone has to have moved, or the run proves nothing.
        XCTAssertEqual([TimeZone.current, .autoupdatingCurrent, NSTimeZone.default, Calendar.current.timeZone, DateFormatter().timeZone].map(\.identifier), Array(repeating: zone, count: 5))
        try body()
    }

    static func day(_ date: DayKey, hours: [HourForecast] = [], snow: Double = 0) -> DayForecast {
        DayForecast(date: date, hours: hours, past: false, snow: snow, swe: 0, rainIn: 0, slr: nil, overnight: 0, lifts: 0, fallen: 0, hi: 0, lo: 0, feelsHi: 0, feelsLo: 0,
                    rh: 0, wind: 0, gust: 0, liftGust: nil, dir: nil, cloud: 0, snowLevel: nil, perModel: [:], nModels: 0, modelMin: nil, modelMax: nil, range: nil, pop: nil,
                    rawSnow: nil, leadFactor: nil)
    }
    static func hour(_ time: HourKey, snow: Double = 0, perModel: [ModelID: Double] = [:]) -> HourForecast {
        HourForecast(time: time, date: String(time.prefix(10)), skiDate: WebMath.skiDate(time), hour: Int(time.dropFirst(11).prefix(2)) ?? 0, isEmpty: false, perModel: perModel,
                     perRain: [:], perWeather: [:], nModels: perModel.count, feelsF: 0, rh: 0, snow: snow, swe: 0, rain: 0, tempF: 0, wind: 0, gust: 0, cloud: 0, dir: 0, freezeFt: nil, pop: nil)
    }
}

/// Counts comparisons and keeps the first differences, so one wrong constant doesn't print ten thousand lines.
final class GoldenCheck {
    private(set) var count = 0, misses: [String] = [], missed = 0

    private func miss(_ path: @autoclosure () -> String, _ got: Any?, _ want: Any?) {
        missed += 1
        if misses.count < 12 { misses.append("\(path()): got \(got.map { "\($0)" } ?? "nil"), the web says \(want.map { "\($0)" } ?? "nil")") }
    }
    private func plain(_ json: Any?) -> Any? { json is NSNull ? nil : json }

    func number(_ got: Double?, _ json: Any?, _ path: @autoclosure () -> String) {
        count += 1
        guard let want = plain(json) else { if got != nil { miss(path(), got, nil) }; return }
        guard let got, let b = want as? Double, abs(got - b) <= 1e-9 * max(1, abs(b)) else { return miss(path(), got, want) }
    }
    func direction(_ got: Double?, _ json: Any?, _ path: @autoclosure () -> String) {
        count += 1
        guard let want = plain(json) else { if got != nil { miss(path(), got, nil) }; return }
        guard let got, let b = want as? Double else { return miss(path(), got, want) }
        let gap = abs(got - b).truncatingRemainder(dividingBy: 360)
        if min(gap, 360 - gap) > 1e-9 * max(1, abs(b)) { miss(path(), got, want) }
    }
    /// Text, dates, ids, counts and flags. No tolerance.
    func same<T: Equatable>(_ got: T?, _ json: Any?, _ path: @autoclosure () -> String) {
        count += 1
        let want = plain(json)
        if let want, let typed = want as? T { if got != typed { miss(path(), got, want) } } else if got != nil || want != nil { miss(path(), got, want) }
    }
    func models(_ got: [ModelID: Double], _ json: Any?, _ path: @autoclosure () -> String) {
        let want = json as? [String: Any] ?? [:]
        same(Set(got.keys.map(\.rawValue)), Set(want.keys), "\(path()) models")
        for (m, v) in got { number(v, want[m.rawValue], "\(path()).\(m.rawValue)") }
    }
    func range(_ got: SnowRange?, _ json: Any?, _ path: @autoclosure () -> String) {
        let want = plain(json) as? [String: Any]
        number(got?.lo, want?["lo"], "\(path()).lo"); number(got?.hi, want?["hi"], "\(path()).hi"); number(got?.p50, want?["p50"], "\(path()).p50"); same(got?.n, want?["n"], "\(path()).n")
    }
    /// Fails when the file has a key this test doesn't read.
    func onlyKeys(_ known: Set<String>, _ json: [String: Any], _ path: @autoclosure () -> String) {
        count += 1
        let extra = Set(json.keys).subtracting(known)
        if !extra.isEmpty { miss("\(path()) has unread keys", nil, extra.sorted()) }
    }

    func finish(atLeast n: Int, _ what: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(count, n, "\(what): too few comparisons, so the test isn't reading its file", file: file, line: line)
        if missed > 0 { XCTFail("\(what): \(missed) of \(count) differ\n" + misses.joined(separator: "\n"), file: file, line: line) }
    }
}
