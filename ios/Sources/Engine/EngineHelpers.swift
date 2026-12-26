import Foundation

/// Units and sums, added in the web's order so totals agree to the last digits.
extension SnowMath {
    static func cToF(_ c: Double) -> Double { c * 9 / 5 + 32 }
    static func mToFt(_ m: Double) -> Double { m * 3.28084 }
    static func ftToM(_ ft: Double) -> Double { ft / 3.28084 }
    static func mmToIn(_ mm: Double) -> Double { mm / 25.4 }
    static func sum(_ values: [Double]) -> Double { values.reduce(0, +) }
    static func sum<T>(_ items: some Sequence<T>, _ value: (T) -> Double) -> Double { items.reduce(0) { $0 + value($1) } }
    static func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : sum(values) / Double(values.count) }

    /// JavaScript's sort: `compare` below zero puts the first item first, and equal items keep their order.
    static func sorted<T>(_ items: [T], _ compare: (T, T) -> Int) -> [T] {
        items.enumerated().sorted { a, b in
            let c = compare(a.element, b.element)
            return c != 0 ? c < 0 : a.offset < b.offset
        }.map(\.element)
    }
    static func ascending<T: Comparable>(_ a: T, _ b: T) -> Int { a < b ? -1 : a > b ? 1 : 0 }
    static func descending<T: Comparable>(_ a: T, _ b: T) -> Int { ascending(b, a) }
}

/// Date text from hosted files. A damaged date gives nil here, where `WebMath.date` would crash.
enum EngineDate {
    /// Days since 1970-01-01 for "yyyy-MM-dd".
    static func dayNumber(_ day: some StringProtocol) -> Int? {
        guard let p = numbers(day, separator: "-", widths: [4, 2, 2]), (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        let y = p[1] <= 2 ? p[0] - 1 : p[0], era = (y >= 0 ? y : y - 399) / 400, yoe = y - era * 400
        let doy = (153 * (p[1] + (p[1] > 2 ? -3 : 9)) + 2) / 5 + p[2] - 1
        return era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
    }
    /// Seconds since 1970 for "yyyy-MM-dd HH:mm" (or with a T), reading the clock as UTC.
    static func seconds(_ stamp: String) -> Double? {
        guard let day = dayNumber(stamp.prefix(10)), let t = numbers(stamp.dropFirst(11).prefix(5), separator: ":", widths: [2, 2]) else { return nil }
        return Double(day * 86_400 + t[0] * 3600 + t[1] * 60)
    }
    /// The hour `n` hours after `time`. Mountain days always have 24 of them.
    static func addHours(_ time: HourKey, _ n: Int) -> HourKey? {
        guard dayNumber(time.prefix(10)) != nil, let hour = Int(time.dropFirst(11).prefix(2)) else { return nil }
        let total = hour + n, days = total >= 0 ? total / 24 : (total - 23) / 24, h = total - days * 24
        return WebMath.addDays(String(time.prefix(10)), days) + "T" + (h < 10 ? "0\(h)" : "\(h)") + ":00"
    }
    private static func numbers(_ s: some StringProtocol, separator: Character, widths: [Int]) -> [Int]? {
        let parts = s.split(separator: separator, omittingEmptySubsequences: false)
        guard parts.count == widths.count else { return nil }
        var out: [Int] = []
        for (p, w) in zip(parts, widths) {
            guard p.count == w, p.utf8.allSatisfy({ (48...57).contains($0) }), let n = Int(p) else { return nil }
            out.append(n)
        }
        return out
    }
}
