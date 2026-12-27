import Foundation

struct SeasonDay: Hashable, Identifiable, Sendable { let date: DayKey, depth: Double?, newSnow: Double; var id: DayKey { date } }
struct PastWeatherHour: Hashable, Sendable { let time: HourKey, date: DayKey, hour: Int, tempF: Double, sweMm: Double, rainMm: Double, snowIn: Double, rainIn: Double }
struct Thaw: Hashable, Sendable { let from: PastWeatherHour, to: PastWeatherHour?, startedEarlier: Bool, peakF: Double }

enum HistoryAnalyzer {                                           // history.js; past weather from app.js
    /// Depth sensors wobble by about an inch, and a jump over 36" is an error, so only gains from 1" to 36" count as new snow.
    private static func gain(_ inches: Double) -> Double { inches >= 1 && inches <= 36 ? inches : 0 }

    // MARK: Live report

    /// buildReport. `offset`: the station's standard-time offset from UTC in seconds. Stations never switch to daylight time.
    /// `hours`: about 30 hours of depth, oldest first, stamped "yyyy-MM-dd HH:mm". `today`: the date by the station's own clock.
    /// With no reading in the last 8 hours `h24` is nil, not 0.
    static func report(_ s: Station, depthByDate: [DayKey: Double], hours: [(time: String, inches: Double)], temp: (time: String, f: Double)?,
                       offset: Int, today: DayKey, pctNormal: Double?, now: Date) -> StationReport {
        func at(_ stamp: String) -> Date? { EngineDate.seconds(stamp).map { Date(timeIntervalSince1970: $0 - Double(offset)) } }
        func newSnow(_ day: DayKey) -> Double {
            guard let before = depthByDate[WebMath.addDays(day, -1)], let after = depthByDate[day] else { return 0 }
            return gain(after - before)
        }
        let past = (0..<15).map { WebMath.addDays(today, $0 - 15) }.map { StationReport.Past(date: $0, newSnow: newSnow($0), known: depthByDate[$0] != nil) }
        var season = 0.0, day = "\(skiSeason(of: today))-10-01"
        while day <= today { season += newSnow(day); day = WebMath.addDays(day, 1) }

        let readings = hours.compactMap { h in at(h.time).map { StationReport.Depth(at: $0, inches: h.inches) } }
        let last = readings.last.flatMap { now.timeIntervalSince($0.at) < 8 * 3600 ? $0 : nil }
        let lastDay = last.map { l in readings.filter { $0.at >= l.at.addingTimeInterval(-24 * 3600) } }
        let rise = last.flatMap { l in lastDay?.first.map { l.inches - $0.inches } }
        let tempIsFresh = temp.flatMap { at($0.time) }.map { now.timeIntervalSince($0) < 3 * 3600 } ?? false
        return StationReport(station: s, past: past, h24: rise.map { $0 >= 1 ? $0 : 0 }, hourlyDepth: lastDay, asOf: last?.at,
                             depth: last?.inches ?? depthByDate.keys.max().flatMap { depthByDate[$0] }, season: season, pctNormal: pctNormal,
                             tempF: tempIsFresh ? temp?.f : nil)
    }

    // MARK: Nearby stations

    /// Depth now and its change over 24 and 48 hours, from readings oldest first. Hourly ones are smoothed over 3. Daily ones aren't,
    /// and make a change approximate. With `.mixed`, set `isDaily` on the daily readings.
    static func nearbyStats(_ s: Station, _ kind: NearbyStationRow.Kind, _ points: [StationReport.Depth], tempF: Double?, now: Date) -> NearbyStationRow {
        let raw = markingDaily(points, kind), smooth = raw.enumerated().map { i, p in
            if p.isDaily { return p }
            let near = raw[max(0, i - 1)..<min(raw.count, i + 2)].filter { !$0.isDaily }
            return StationReport.Depth(at: p.at, inches: SnowMath.mean(near.map(\.inches)) ?? p.inches)
        }
        guard let last = smooth.last, now.timeIntervalSince(last.at) <= 3 * 86_400 else {
            return NearbyStationRow(station: s, kind: .missing("no readings in the last 3 days"), points: [], depth: nil, d24: nil, d48: nil, approx24: false, approx48: false, tempF: nil)
        }
        func change(_ hours: Double) -> (inches: Double, approximate: Bool)? {
            let t = last.at.addingTimeInterval(-hours * 3600)
            func gap(_ p: StationReport.Depth) -> Double { abs(p.at.timeIntervalSince(t)) }
            guard let p = smooth.min(by: { gap($0) < gap($1) }), gap(p) <= (p.isDaily ? 12 : 3) * 3600 else { return nil }
            return (last.inches - p.inches, p.isDaily)
        }
        let day = change(24), two = change(48)
        return NearbyStationRow(station: s, kind: kind, points: smooth, depth: last.inches, d24: day?.inches, d48: two?.inches,
                                approx24: day?.approximate ?? false, approx48: two?.approximate ?? false, tempF: tempF)
    }
    /// Without marks, a mixed list's daily readings are taken to be the ones at the start with 12 hours or more before the next, and the one
    /// ending that run if it comes a whole number of days after. An hourly reading at that same clock time would be mistaken for one, so mark them.
    private static func markingDaily(_ points: [StationReport.Depth], _ kind: NearbyStationRow.Kind) -> [StationReport.Depth] {
        func daily(_ p: StationReport.Depth) -> StationReport.Depth { StationReport.Depth(at: p.at, inches: p.inches, isDaily: true) }
        switch kind {
        case .daily: return points.map(daily)
        case .mixed where !points.contains(where: \.isDaily):
            let gaps = zip(points, points.dropFirst()).map { $1.at.timeIntervalSince($0.at) }, run = gaps.prefix { $0 >= 12 * 3600 }
            let count = run.count + (run.last?.truncatingRemainder(dividingBy: 86_400) == 0 ? 1 : 0)
            return points[..<count].map(daily) + points[count...]
        default: return points
        }
    }

    // MARK: Seasons

    /// The year a season starts. It turns over on Aug 1.
    static func skiSeason(of day: DayKey) -> Int {
        let year = Int(day.prefix(4)) ?? 0
        return (Int(day.dropFirst(5).prefix(2)) ?? 1) >= 8 ? year : year - 1
    }
    /// seasonOf: 2026 → "2026–27".
    static func seasonName(_ startYear: Int) -> String { "\(startYear)–\(String(startYear + 1).dropFirst(2))" }

    /// seasonSeries: one entry per day from Oct 1 to Jun 30. A gap in the readings keeps the last depth for the next gain.
    static func series(_ depths: [DayKey: Double], startYear: Int, today: DayKey) -> [SeasonDay] {
        let end = "\(startYear + 1)-06-30"
        var out: [SeasonDay] = [], day = "\(startYear)-10-01", previous: Double?
        while day <= end {
            let depth = day <= today ? depths[day] : nil
            out.append(SeasonDay(date: day, depth: depth, newSnow: depth.flatMap { d in previous.map { gain(d - $0) } } ?? 0))
            previous = depth ?? previous
            day = WebMath.addDays(day, 1)
        }
        return out
    }

    /// Place in the season-normals arrays: days since Oct 1 of a season with a Feb 29, so 274 in all.
    private static let normalIndex: [String: Int] = {
        var out: [String: Int] = [:], day = "2023-10-01"
        while day <= "2024-06-30" { out[String(day.dropFirst(5))] = out.count; day = WebMath.addDays(day, 1) }
        return out
    }()

    /// avgSeries: the station's average depth on each day, smoothed over 7.
    static func average(_ avg: [Double?], for days: [SeasonDay]) -> [Double?] {
        let raw = days.map { d in normalIndex[String(d.date.dropFirst(5))].flatMap { $0 < avg.count ? avg[$0] : nil } }
        return raw.indices.map { i in raw[i] == nil ? nil : SnowMath.mean(raw[max(0, i - 3)..<min(raw.count, i + 4)].compactMap { $0 }) }
    }

    /// Days whose gain, to the nearest inch, is `inches` or more.
    static func powderDays(_ days: [SeasonDay], atLeast inches: Double) -> Int { days.filter { WebMath.round($0.newSnow) >= inches }.count }

    /// The station's usual count of powder days from Oct 1 through `day`, from `p6` or `p12`: tenths of a day added in each 7-day block.
    static func powderNormal(_ cumulative: [Double]?, on day: DayKey) -> Double? {
        guard let p = cumulative, let i = normalIndex[String(day.dropFirst(5))] else { return nil }
        func through(_ block: Int) -> Double { block < 0 ? 0 : SnowMath.sum(Array(p.prefix(block + 1))) / 10 }
        let block = i / 7, low = through(block - 1), length = min(7, normalIndex.count - 7 * block)     // the last block is 1 day
        return low + (through(block) - low) * Double(i - 7 * block + 1) / Double(length)
    }

    // MARK: Past weather

    /// pastWxHours: the hours that are over, 15 days at most, with the forecast's snow ratio and no calibration. The request is for ECMWF alone,
    /// and Open-Meteo leaves a lone model's name off its keys, so this reads them with or without it.
    static func pastHours(_ raw: OpenMeteoHourly, nowKey: HourKey) -> [PastWeatherHour] {
        func column(_ name: String) -> [Double?] { raw.series[name] ?? raw.series["\(name)_\(ModelID.ecmwf.rawValue)"] ?? [] }
        let temp = column("temperature_2m"), precip = column("precipitation"), snowfall = column("snowfall"), wind = column("wind_speed_10m")
        func at(_ column: [Double?], _ i: Int) -> Double? { i < column.count ? column[i] : nil }
        return raw.time.enumerated().compactMap { i, t -> PastWeatherHour? in
            guard t <= nowKey, let c = at(temp, i) else { return nil }
            let water = at(precip, i), swe = SnowPhysics.waterMm(snowfallCm: at(snowfall, i) ?? 0, precipMm: water), rain = max(0, (water ?? 0) - swe)
            return PastWeatherHour(time: t, date: String(t.prefix(10)), hour: Int(t.dropFirst(11).prefix(2)) ?? 0, tempF: SnowMath.cToF(c), sweMm: swe, rainMm: rain,
                                   snowIn: SnowMath.mmToIn(swe) * SnowPhysics.ratio(tMaxC: c, windMph: at(wind, i) ?? 0), rainIn: SnowMath.mmToIn(rain))
        }.suffix(15 * 24)
    }

    /// pastThaws: starts at 33°F and ends at 31°F, so a temperature hovering at 32 isn't a string of thaws. `to` is the first hour back
    /// below freezing, nil while it lasts. A first hour above 32 was already thawing.
    static func thaws(_ hours: [PastWeatherHour]) -> [Thaw] {
        var out: [Thaw] = [], current = hours.first.flatMap { $0.tempF > 32 ? (from: $0, early: true, peak: -Double.infinity) : nil }
        for h in hours {
            if current == nil, h.tempF >= 33 { current = (h, false, -.infinity) }
            guard let c = current else { continue }
            if h.tempF <= 31 {
                out.append(Thaw(from: c.from, to: h, startedEarlier: c.early, peakF: c.peak))
                current = nil
            } else { current?.peak = max(c.peak, h.tempF) }
        }
        if let c = current { out.append(Thaw(from: c.from, to: nil, startedEarlier: c.early, peakF: c.peak)) }
        return out
    }
}
