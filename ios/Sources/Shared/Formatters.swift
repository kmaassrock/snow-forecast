import Foundation

/// JavaScript's number and date behavior, so the Swift engine rounds and prints exactly like the web app.
enum WebMath {
    /// Math.round: halves go up, toward +infinity (-2.5 → -2).
    static func round(_ x: Double) -> Double { let f = x.rounded(.down); return x - f >= 0.5 ? f + 1 : f }

    /// Number.toFixed: the exact binary value, and an exact tie goes away from zero (0.25 → "0.3"; C's %.1f says "0.2").
    static func fixed(_ x: Double, _ digits: Int) -> String {
        let s = String(format: "%.60f", abs(x)), dot = s.firstIndex(of: ".")!
        let cut = s.index(dot, offsetBy: 1 + digits)
        var d = s[..<cut].filter { $0 != "." }.map { Int(String($0))! }
        if s[cut] >= "5" {
            var i = d.count - 1
            while i >= 0 { d[i] += 1; if d[i] < 10 { break }; d[i] = 0; i -= 1 }
            if i < 0 { d.insert(1, at: 0) }
        }
        var t = d.map(String.init).joined()
        if digits > 0 { t.insert(".", at: t.index(t.endIndex, offsetBy: -digits)) }
        return (x < 0 ? "-" : "") + t
    }

    /// 11482 → "11,482", the way toLocaleString() prints it for en-US.
    static func grouped(_ x: Double) -> String {
        let s = String(Int(abs(x))); var out = ""
        for (i, c) in s.enumerated() { if i > 0, (s.count - i) % 3 == 0 { out.append(",") }; out.append(c) }
        return (x < 0 ? "-" : "") + out
    }

    // Dates are plain "YYYY-MM-DD" text and hours are "YYYY-MM-DDTHH:00", compared as text. UTC keeps them clear of clock changes.
    private static let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    static func date(_ day: String) -> Date {
        let p = day.split(separator: "-").map { Int($0)! }
        return utc.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))!
    }
    static func text(_ d: Date) -> String { let c = utc.dateComponents([.year, .month, .day], from: d); return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!) }
    static func addDays(_ day: String, _ n: Int) -> String { text(date(day).addingTimeInterval(Double(n) * 86400)) }
    /// 0 = Sunday, like getUTCDay().
    static func weekday(_ day: String) -> Int { utc.component(.weekday, from: date(day)) - 1 }

    /// The hour now at the mountain: "2026-12-23T10:00".
    static func nowLocalHour(_ tz: String, now: Date) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: tz)!
        let p = c.dateComponents([.year, .month, .day, .hour], from: now)
        return String(format: "%04d-%02d-%02dT%02d:00", p.year!, p.month!, p.day!, p.hour!)
    }
    /// Snow after lifts close (4 pm) counts toward the next ski day.
    static func skiDate(_ time: String) -> String { let day = String(time.prefix(10)); return Int(time.dropFirst(11).prefix(2))! >= 16 ? addDays(day, 1) : day }
}

enum Format {
    static func inches(_ x: Double?) -> String {
        guard let x else { return "–" }
        return x < 0.05 ? "0\"" : x < 1 ? "\(WebMath.fixed(x, 1))\"" : "\(Int(WebMath.round(x)))\""
    }
    static func feet(meters m: Double) -> String { WebMath.grouped(WebMath.round(m * 3.28084 / 10) * 10) + "′" }
    static func compass(_ deg: Double) -> String { ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][Int(WebMath.round(deg / 45)) % 8] }
}

/// Day names come from the key, never the phone's zone. en_US_POSIX with explicit formats, so there is never a U+202F before AM/PM.
extension Format {
    private static func named(_ day: DayKey, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = format
        return f.string(from: WebMath.date(day))
    }
    /// 6120 → "1h 42m", 2700 → "45m", 3720 → "1h 02m" (fmtDrive).
    static func drive(_ seconds: Double) -> String {
        let m = Int(WebMath.round(seconds / 60))
        return m < 60 ? "\(m)m" : "\(m / 60)h " + String(format: "%02d", m % 60) + "m"
    }
    /// "Fri"
    static func weekday(_ day: DayKey) -> String { named(day, "EEE") }
    /// "Dec 26"
    static func shortDate(_ day: DayKey) -> String { named(day, "MMM d") }
    /// "Friday, December 26"
    static func fullDay(_ day: DayKey) -> String { named(day, "EEEE, MMMM d") }
    /// "2026-12-26T07:00" → "7 AM", as the clock reads at the mountain.
    static func hour(_ time: HourKey) -> String {
        let h = Int(time.dropFirst(11).prefix(2)) ?? 0
        return "\(h % 12 == 0 ? 12 : h % 12) \(h < 12 ? "AM" : "PM")"
    }
    /// 3–7" (fmtRange). SnowRange has its own `range(_:)` in Engine, because the widget compiles this file without Engine.
    static func range(lo: Double, hi: Double) -> String { inches(lo).replacingOccurrences(of: "\"", with: "") + "–" + inches(hi) }
    /// "just now", "12 min ago", "5 hr ago", "3 days ago" (ago).
    static func age(_ since: Date, now: Date) -> String {
        let m = WebMath.round(now.timeIntervalSince(since) / 60)
        return m < 1 ? "just now" : m < 60 ? "\(Int(m)) min ago" : m < 48 * 60 ? "\(Int(WebMath.round(m / 60))) hr ago" : "\(Int(WebMath.round(m / 1440))) days ago"
    }
    /// For VoiceOver, which must never read \". Same rounding as `inches`. Pass `estimated` where the screen shows "~": "about 6 inches".
    static func spokenInches(_ x: Double, estimated: Bool = false) -> String {
        let n = String(inches(x).dropLast())
        return (estimated ? "about " : "") + n + (n == "1" ? " inch" : " inches")
    }
    /// METERS to whole feet, rounded to 10 like `feet(meters:)`: the bare number for spoken labels ("11100 feet") and arithmetic.
    static func feetInt(_ meters: Double) -> Int { Int(WebMath.round(meters * 3.28084 / 10) * 10) }
}
