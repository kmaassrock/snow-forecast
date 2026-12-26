import Foundation

struct PowderRating: Hashable, Sendable { let key: String, label: String, flakes: Int }
struct PowderPeriod: Hashable, Sendable { let key: String, label: String, at: String, since: String, rating: PowderRating?, fresh: Double, gust: Double, wet: Int, score: Double }
struct BestDay: Sendable { let day: DayForecast, why: String, short: String, hold: WindHold? }
struct WindHold: Hashable, Sendable { let likely: Bool, gust: Double, short: String, label: String }
struct Crowd: Hashable, Sendable { let level: Int, label: String, why: String }
struct Sky: Hashable, Sendable { let key: String, label: String, why: String }
struct RainLine: Hashable, Sendable { let toTop: Bool, text: String }
struct DayFlag: Hashable, Sendable { let key: String, label: String, kind: String?, say: String }
struct Snowmaking: Hashable, Sendable { let key: String, label: String, hours: Int, coldest: Double }
struct DayTrend: Hashable, Sendable { let pct: Double, olderMade: DayKey, isNew: Bool }
struct Storm: Hashable, Sendable { struct Hit: Hashable, Sendable { let id: String, total: Double, start: DayKey, end: DayKey }; let start: DayKey, end: DayKey, today: DayKey, hits: [Hit] }
struct PlanRow: Sendable { let resort: Resort, by9: Double, day: Double, wind: WindHold?, driveSeconds: Double?, baseDepth: Double, score: Double }
struct SeasonLine: Hashable, Sendable { let long: String, short: String }
struct Last24: Sendable { let shown: Double?, isEstimate: Bool, kind: String, source: String, when: String, hours: [HourForecast] }

/// app.js; one Swift function per JS function. This file has the amounts and the text; the rest is in the ScoringEngine+ files.
enum ScoringEngine {
    /// fallenOf: the part of a ski day's snow that is already on the ground, by the mountain's clock.
    static func fallen(_ d: DayForecast, _ c: MountainContext) -> Double {
        guard !d.hours.isEmpty else { return d.fallen }
        let now = c.nowKey
        return SnowMath.sum(d.hours.lazy.filter { $0.time <= now }, \.snow)
    }
    /// aheadOf: what is still to come.
    static func ahead(_ d: DayForecast, _ c: MountainContext) -> Double { max(0, d.snow - fallen(d, c)) }
    /// todaySplit: only for today, and only once half an inch or more has fallen.
    static func todaySplit(_ d: DayForecast, _ c: MountainContext) -> (fell: Double, ahead: Double)? {
        guard d.date == c.forecast.todayStr else { return nil }
        let fell = fallen(d, c)
        return fell >= 0.5 ? (fell, max(0, d.snow - fell)) : nil
    }

    /// How many blend models show real snow: 1" or 40% of the blend before correction, whichever is more. Nil under 1" or with one model.
    static func agreement(_ d: DayForecast) -> (agree: Int, total: Int)? {
        guard d.snow >= 1 else { return nil }
        let amounts = ModelID.allCases.filter { !$0.isReference }.compactMap { d.perModel[$0] }
        guard amounts.count >= 2 else { return nil }
        let need = max(1, 0.4 * (d.rawSnow ?? d.snow))
        return (amounts.filter { $0 >= need }.count, amounts.count)
    }

    /// The last-24-hours number: the resort's report, else the station, else the models' estimate from the 24 hours before this one.
    static func last24(_ c: MountainContext, report: ResortReport?, station: StationReport?) -> Last24 {
        let now = c.nowKey
        let past = c.forecast.days.flatMap(\.hours).filter { $0.time < now }.sorted { $0.time < $1.time }
        let hours = Array(past.suffix(24)), model = hours.count >= 12 ? SnowMath.sum(hours, \.snow) : nil
        if let report, let new24 = report.new24, let read = instant(report.fetchedAt), c.now.timeIntervalSince(read) < 36 * 3600 {
            let when = report.reportedAt.flatMap(instant).map { "reported " + clock($0, c.resort) } ?? "checked " + clock(read, c.resort)
            return Last24(shown: new24, isEstimate: false, kind: "resort report", source: "Resort report", when: when, hours: hours)
        }
        if let station, let h24 = station.h24 {
            return Last24(shown: h24, isEstimate: false, kind: "snow station", source: "\(station.station.name) snow station",
                          when: station.asOf.map { "as of " + clock($0, c.resort) } ?? "", hours: hours)
        }
        return Last24(shown: model, isEstimate: model != nil, kind: model != nil ? "model estimate" : "", source: "", when: "", hours: hours)
    }

    /// The Summary sentence: what's coming in the next 10 days, with real dates, then the best day to ski.
    static func summaryLine(_ c: MountainContext) -> String {
        let up = Array(c.upcoming), window = up.prefix(10), today = c.forecast.todayStr
        guard let first = window.first else { return "" }
        func name(_ d: DayForecast) -> String {
            d.date == today ? "today" : d.date == WebMath.addDays(today, 1) ? "tomorrow (\(Format.shortDate(d.date)))" : shortDay(d.date)
        }
        // A storm is a run of days with an inch or more.
        var storms: [(start: Int, days: [DayForecast])] = []
        for (i, d) in window.enumerated() where d.snow >= 1 {
            if let last = storms.last, last.start + last.days.count == i { storms[storms.count - 1].days.append(d) } else { storms.append((i, [d])) }
        }
        var parts: [String] = []
        let fell = fallen(first, c)
        if fell >= 1 { parts.append("\(Format.inches(fell)) has fallen since 4 pm yesterday.") }
        if let storm = storms.first, let start = storm.days.first, let end = storm.days.last {
            let snow = SnowMath.sum(storm.days, \.snow), swe = SnowMath.sum(storm.days, \.swe)
            let total = max(0, snow - (storm.start == 0 ? fell : 0)), many = storm.days.count > 1
            let type = swe > 0.25 && total >= 2 ? ", " + SnowMath.snowType(snow / SnowMath.mmToIn(swe)).label.lowercased() : ""
            let span = many ? "\(name(start)) through \(name(end))" : name(start)
            let lead = storm.start >= 2 ? "Next snow: \(span), about \(Format.inches(total))"
                : fell >= 1 && storm.start == 0 ? "About \(Format.inches(total)) more \(many ? "through \(name(end))" : "today")"
                : "Snow \(span): about \(Format.inches(total))"
            if total >= 0.5 { parts.append("\(lead)\(type).") }
            if storms.count > 1 { parts.append("Another round \(name(storms[1].days[0])), about \(Format.inches(SnowMath.sum(storms[1].days, \.snow))).") }
        } else {
            let later = SnowMath.sum(up.dropFirst(10).prefix(5), \.snow) >= 1 ? ", with a little possible after that" : ""
            parts.append("\(fell >= 1 ? "Then dry" : "No real snow") for the next 10 days\(later).")
        }
        if let best = bestDay(c) { parts.append("⛷️ Best day to ski: \(shortDay(best.day.date)), \(best.why).") }
        return parts.joined(separator: " ")
    }

    /// The biggest day in the next 7 and the week's total, counting only snow still to come.
    static func shareText(_ c: MountainContext) -> String {
        let week = c.upcoming.prefix(7).map { (day: $0, snow: ahead($0, c)) }, name = c.resort.name, today = c.forecast.todayStr
        guard var best = week.first else { return "\(name) snow forecast" }
        for d in week where d.snow > best.snow { best = d }
        let total = Format.inches(SnowMath.sum(week, \.snow))
        if best.snow < 1 { return "\(name): no big snow in the next 7 days (\(total) total)" }
        let date = best.day.date, split = todaySplit(best.day, c) != nil
        let when = date == today ? "today" : date == WebMath.addDays(today, 1) ? "tomorrow" : Format.weekday(date)
        let morning = best.day.overnight >= 1 && !split ? " (\(Format.inches(best.day.overnight)) by 9 am)" : ""
        return "\(name): \(Format.inches(best.snow)) \(split ? "more " : "")\(when)\(morning) · next 7 days \(total)"
    }

    /// fullDay: "Thu Dec 17", so a line can't be read as last week.
    static func shortDay(_ day: DayKey) -> String { "\(Format.weekday(day)) \(Format.shortDate(day))" }

    /// "Wed 10:05 AM" at the mountain.
    private static func clock(_ at: Date, _ r: Resort) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.timeZone = r.timeZone
        f.dateFormat = "EEE h:mm a"
        return f.string(from: at)
    }
    private static func instant(_ iso: String) -> Date? {
        (try? Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(iso, strategy: .iso8601))
    }
}
