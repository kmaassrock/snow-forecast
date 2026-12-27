import Foundation

enum StormWindow: String, CaseIterable, Sendable { case past24, next24, next3, next7 }
enum UpcomingSort: String, CaseIterable, Sendable { case next7, tomorrow, recent24, recent48, recent7, season, drive }
struct UpcomingFilter: Hashable, Sendable { var state: String?, favorites: Set<String>?, pass: PassID?, maxDriveHours: Double? }
struct UpcomingRow: Sendable, Identifiable { let resort: Resort, entry: ResortUpcoming?, driveSeconds: Double?; var id: String { resort.id } }

enum UpcomingAnalyzer {
    /// upcomingRows: mountains with a forecast that pass every filter, most first, then A to Z. A missing number sorts last.
    static func rows(_ feed: UpcomingFeed, catalog: Catalog, filter: UpcomingFilter, sort: UpcomingSort, drive: DriveTimes?) -> [UpcomingRow] {
        let onPass = filter.pass.map { Set(catalog.passes[$0]?.resorts ?? []) }, hours = filter.maxDriveHours ?? 0
        let rows = catalog.resorts.compactMap { r -> UpcomingRow? in
            guard let entry = feed.resorts[r.id], entry.days != nil else { return nil }
            let seconds = drive?.times[r.id]
            if let state = filter.state, r.state != state { return nil }
            if let favorites = filter.favorites, !favorites.contains(r.id) { return nil }
            if let onPass, !onPass.contains(r.id) { return nil }
            if hours > 0, seconds.map({ $0 > hours * 3600 }) ?? true { return nil }      // 0 is any distance
            return UpcomingRow(resort: r, entry: entry, driveSeconds: seconds)
        }
        func value(_ row: UpcomingRow) -> Double {
            let e = row.entry
            return switch sort {
            case .next7: e?.next7 ?? -1
            case .tomorrow: e?.tomorrowBy9 ?? -1
            case .recent24: e?.recent24?.inches ?? -1
            case .recent48: e?.recent48?.inches ?? -1
            case .recent7: e?.recent7?.inches ?? -1
            case .season: e?.season?.inches ?? -1
            case .drive: -(row.driveSeconds ?? .infinity)        // nearest first
            }
        }
        return SnowMath.sorted(rows) { a, b in
            let order = SnowMath.descending(value(a), value(b))
            return order != 0 ? order : ResortSearch.nameOrder(a.resort.name, b.resort.name)
        }
    }

    // MARK: Station picks

    /// applyStationPicks: where a person measures a mountain at another station, that station's numbers replace the default's.
    /// Always start from the published feed, so switching back works. A resort's own report wins, a missing reading removes the
    /// number instead of showing 0, and a model estimate stays.
    static func applying(stationPicks: [String: String], to feed: UpcomingFeed, catalog: Catalog) -> UpcomingFeed {
        var feed = feed
        for (id, stationID) in stationPicks {
            guard let r = catalog.byID[id], var e = feed.resorts[id], stationID != r.stations.first?.id,
                  let station = r.stationChoices.first(where: { $0.id == stationID }) else { continue }
            let v = feed.stations?[stationID], source = "\(station.name) station"
            func swapped(_ old: MeasuredSnow?, _ inches: Double?) -> MeasuredSnow? {
                guard isStation(old?.source, old == nil || old?.est == true) else { return old }
                return inches.map { MeasuredSnow(inches: $0, source: source, est: nil) } ?? (old?.est == true ? old : nil)
            }
            if isStation(e.season?.source, e.season == nil || e.season?.est == true) { e.pctNormal = v?.pctNormal }
            e.recent24 = swapped(e.recent24, v?.g24); e.recent48 = swapped(e.recent48, v?.g48); e.recent7 = swapped(e.recent7, v?.g7)
            e.season = swapped(e.season, v?.season); e.depth = swapped(e.depth, v?.depth)
            if isStation(e.overnight?.source, e.overnight == nil) {
                e.overnight = v?.night
                e.overnight?.source = source
            }
            feed.resorts[id] = e
        }
        return feed
    }
    private static func isStation(_ source: String?, _ replaceable: Bool) -> Bool { replaceable || source?.hasSuffix(" station") == true }

    // MARK: Overnight

    /// overnightWindow: 4 pm to 9 am at the mountain. Tonight so far after 4 pm, last night's total from 9 am, last night so far before that.
    static func overnightWindow(nowKey: HourKey) -> (start: HourKey, end: HourKey, label: String) {
        let today = String(nowKey.prefix(10)), hour = Int(nowKey.dropFirst(11).prefix(2)) ?? 0, tonight = hour >= SnowMath.liftsClose
        let start = (tonight ? today : WebMath.addDays(today, -1)) + "T16:00"
        return (start, tonight ? nowKey : min(nowKey, today + "T09:00"), tonight ? "since 4 pm" : hour < SnowMath.liftsOpen ? "overnight so far" : "overnight")
    }

    /// overnightOf with the feed alone, for places with no forecast loaded. `done` is true from 9 am to 4 pm, when the night is over.
    /// The feed's hourly strip starts when the feed was made, so an estimate needs a strip that covers the whole window.
    static func overnight(_ e: ResortUpcoming, nowKey: HourKey) -> (inches: Double, estimated: Bool, done: Bool)? {
        let strip = e.hrs, hours = (strip?.snow ?? []).enumerated().compactMap { i, snow in
            strip.flatMap { EngineDate.addHours($0.from, i + 1) }.map { (time: $0, snow: snow) }
        }
        return overnight(e.overnight, hours, covers: (strip?.from).map { $0 <= overnightWindow(nowKey: nowKey).start } ?? false, nowKey: nowKey)
    }
    /// overnightOf as on the Favorites cards: the station's night when it covers this same night, and the forecast's hours since its last reading.
    static func overnight(_ e: ResortUpcoming?, forecast: Forecast, nowKey: HourKey) -> (inches: Double, estimated: Bool, done: Bool)? {
        overnight(e?.overnight, forecast.days.flatMap(\.hours).map { ($0.time, $0.snow) }, covers: true, nowKey: nowKey)
    }
    private static func overnight(_ measured: OvernightSnow?, _ hours: [(time: HourKey, snow: Double)], covers: Bool, nowKey: HourKey) -> (inches: Double, estimated: Bool, done: Bool)? {
        let w = overnightWindow(nowKey: nowKey), done = w.label == "overnight"
        /// An hour's snow ends at its label, so a window from A to B is (A, B].
        func modeled(after start: HourKey) -> [Double] { hours.filter { $0.time > start && $0.time <= w.end }.map(\.snow) }
        if let measured, measured.start == w.start {
            let gap = measured.asOf < w.end ? SnowMath.sum(modeled(after: measured.asOf)) : 0
            return (measured.inches + gap, gap >= 0.5, done)
        }
        let estimate = modeled(after: w.start)
        return covers && !estimate.isEmpty ? (SnowMath.sum(estimate), true, done) : nil
    }

    // MARK: Freshness and the map

    /// Whether the entry's days include today at the mountain. When they don't, show no forecast numbers for it.
    static func isCurrent(_ e: ResortUpcoming, _ r: Resort, now: Date) -> Bool {
        let today = String(WebMath.nowLocalHour(r.tz, now: now).prefix(10))
        return e.days?.contains { $0.date == today } ?? false
    }

    /// STORM_WINS. Days are ski days, so the next 3 are the rest of today and two more.
    static func amount(_ e: ResortUpcoming, _ w: StormWindow) -> Double? {
        switch w {
        case .past24: e.recent24?.inches
        case .next24: e.next24
        case .next3: e.days.map { SnowMath.sum($0.prefix(3), \.snow) }
        case .next7: e.next7
        }
    }

    /// Fixed sizes, so a light week doesn't look like a big storm.
    static func dotRadius(_ inches: Double?) -> Double { 4 + 2.6 * min(max(inches ?? 0, 0), 40).squareRoot() }
    /// stormBucket: the lower edge of the dot's color band, 12, 6, 3, 1 or 0. Rounded first, so a dot labeled 3" gets the 3 to 6" color.
    static func dotBand(_ inches: Double?) -> Int {
        let v = inches ?? 0, shown = v >= 0.95 ? WebMath.round(v) : v
        return [12, 6, 3, 1].first { shown >= Double($0) } ?? 0
    }
}
