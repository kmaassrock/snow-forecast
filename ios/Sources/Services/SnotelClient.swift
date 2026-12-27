import Foundation

/// USDA SNOTEL readings: inches and °F, stamped in the station's standard time all year.
struct SnotelClient: Sendable {
    struct Reading: Decodable, Sendable { let date: String, value: Double?, median: Double? }
    private struct Answer: Decodable {
        struct Element: Decodable { struct Kind: Decodable { let elementCode: String }; let stationElement: Kind, values: [Reading] }
        let data: [Element]
    }
    let http: any HTTPClient

    /// Seconds from UTC: Pacific, Alaska, and Mountain for everyone else (history.js stationReport).
    static func offset(_ r: Resort) -> Int { ["America/Los_Angeles": -8, "America/Anchorage": -9][r.tz, default: -7] * 3600 }

    /// Readings by element code, oldest first, without the empty ones.
    private func readings(_ station: String, _ elements: String, _ duration: String, from: String, to: String, median: Bool = false) async throws -> [String: [Reading]] {
        var url = URL("https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1/data",
                      query: ["stationTriplets": station, "elements": elements, "duration": duration, "beginDate": from, "endDate": to])
        if median { url.append(queryItems: [URLQueryItem(name: "centralTendencyType", value: "MEDIAN")]) }
        let answer = try await http.json([Answer].self, url)
        return Dictionary((answer.first?.data ?? []).map { ($0.stationElement.elementCode, $0.values.filter { $0.value != nil }) }, uniquingKeysWith: { a, _ in a })
    }
    func daily(_ station: String, from: DayKey, to: DayKey) async throws -> [String: [Reading]] {
        try await readings(station, "SNWD,WTEQ", "DAILY", from: from, to: to, median: true)
    }
    func hourly(_ station: String, hours: Int, offset: Int, now: Date) async throws -> [String: [Reading]] {
        try await readings(station, "SNWD,TOBS", "HOURLY", from: StationClock.stamp(now.addingTimeInterval(-3600 * Double(hours)), offset), to: StationClock.stamp(now, offset))
    }
    func depths(_ station: String, from: DayKey, to: DayKey) async throws -> [DayKey: Double] {
        let r = try await readings(station, "SNWD", "DAILY", from: from, to: to)
        return Dictionary((r["SNWD"] ?? []).map { (String($0.date.prefix(10)), $0.value!) }, uniquingKeysWith: { _, b in b })
    }
}

/// "2026-12-23 09:00" in a fixed offset from UTC. Stations never switch to daylight time.
enum StationClock {
    static func stamp(_ t: Date, _ offset: Int) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = .gmt
        let p = c.dateComponents([.year, .month, .day, .hour, .minute], from: t.addingTimeInterval(Double(offset)))
        return String(format: "%04d-%02d-%02d %02d:%02d", p.year!, p.month!, p.day!, p.hour!, p.minute!)
    }
    static func date(_ stamp: String, _ offset: Int) -> Date? {
        ISOTime.date(stamp.replacingOccurrences(of: " ", with: "T") + ":00Z")?.addingTimeInterval(-Double(offset))
    }
    /// A daily value is the end-of-day reading: midnight standard time as the next day starts.
    static func endOfDay(_ day: DayKey, _ offset: Int) -> Date { WebMath.date(day).addingTimeInterval(86_400 - Double(offset)) }
    /// A zone's offset in January, when no northern zone is on daylight time.
    static func standardOffset(_ zone: TimeZone, now: Date) -> Int { zone.secondsFromGMT(for: WebMath.date(WebMath.text(now).prefix(4) + "-01-15")) }
}
