import Foundation

/// Measured snow from every network the web app reads (history.js). SNOTEL and Environment Canada are asked directly;
/// California's sensors, BC's stations and NOAA's observers come from the site's own files.
actor LiveStationRepository: StationRepository {
    private static let keep: TimeInterval = 20 * 60
    private let snotel: SnotelClient, canada: EnvironmentCanadaClient, feeds: any FeedRepository
    private var reports: [String: Remembered<StationReport>] = [:]
    private var hours: [String: Remembered<[String: [SnotelClient.Reading]]>] = [:]
    init(http: any HTTPClient, feeds: any FeedRepository) { snotel = SnotelClient(http: http); canada = EnvironmentCanadaClient(http: http); self.feeds = feeds }

    // MARK: Today's report

    func report(_ r: Resort, station: Station, now: Date) async throws -> StationReport? {
        switch station.source {
        case .eccc: return nil
        case .snotel:
            if let hit = reports[station.id], hit.fresh(now, Self.keep) { return hit.value }
            let report = try await snotelReport(r, station, now)
            reports[station.id] = Remembered(value: report, at: now)
            return report
        case .cdec, .asws, .acis: return try await feedReport(r, station, now)
        }
    }

    private func snotelReport(_ r: Resort, _ s: Station, _ now: Date) async throws -> StationReport {
        let offset = SnotelClient.offset(r), today = String(StationClock.stamp(now, offset).prefix(10))
        // The web names the season by the phone's own date; the station's date differs only on the night of July 31.
        let year = Int(today.prefix(4))!, start = Int(today.dropFirst(5).prefix(2))! >= 8 ? year : year - 1
        let from = min("\(start)-09-30", WebMath.addDays(today, -17)), client = snotel
        async let recent = try? client.hourly(s.id, hours: 30, offset: offset, now: now)          // without it, the daily readings still count
        let daily = try await client.daily(s.id, from: from, to: today), hourly = await recent
        let water = daily["WTEQ"]?.last
        let pct = water.flatMap { w in w.median.flatMap { $0 > 0.1 ? WebMath.round(100 * w.value! / $0) : nil } }
        let depths = Dictionary((daily["SNWD"] ?? []).map { (String($0.date.prefix(10)), $0.value!) }, uniquingKeysWith: { _, b in b })
        return HistoryAnalyzer.report(s, depthByDate: depths, hours: (hourly?["SNWD"] ?? []).map { ($0.date, $0.value!) },
                                      temp: hourly?["TOBS"]?.last.map { ($0.date, $0.value!) }, offset: offset, today: today, pctNormal: pct, now: now)
    }

    private func stationFeed(_ s: Station) async throws -> StationFeed.Station? {
        guard let feed = await feeds.load(s.source == .cdec ? .cdec : .extraStations, policy: .ifStale) else { throw ServiceError.offline }
        return feed.value.stations[s.id]
    }

    private func feedReport(_ r: Resort, _ s: Station, _ now: Date) async throws -> StationReport? {
        guard let data = try await stationFeed(s) else { return nil }
        let daily = data.daily ?? [:], hourly = data.hourly ?? [], fall = data.snowfall ?? [:]
        if s.source != .cdec, daily.isEmpty, hourly.isEmpty, fall.isEmpty { return nil }          // no depth sensor at all
        let offset = s.source == .cdec ? -8 * 3600 : 0                                            // CDEC keeps PST all year; the others are UTC
        let today = s.source == .cdec ? String(StationClock.stamp(now, offset).prefix(10)) : String(WebMath.nowLocalHour(r.tz, now: now).prefix(10))
        var report = HistoryAnalyzer.report(s, depthByDate: daily, hours: hourly.compactMap { h in h.value.map { (h.time, $0) } },
                                            temp: data.temp.flatMap { t in t.value.map { (t.time, $0) } }, offset: offset, today: today, pctNormal: nil, now: now)
        let old = daily.keys.max().map { $0 < WebMath.addDays(today, -3) } ?? true
        if s.source == .cdec {                                                                    // a depth stuck for 3 days is a broken sensor
            if data.down == true || (report.asOf == nil && old) { report.depth = nil; report.season = nil }
            return report
        }
        if s.source == .acis {                                                                    // one reading a day, around 7 am
            if let read = data.readAt.map({ String($0.prefix(10)) }), read >= WebMath.addDays(today, -1) {
                report.h24 = fall[WebMath.addDays(read, -1)]
                report.asOf = ISOTime.date("\(read)T12:00:00Z")
            }
            report.past = report.past.map { StationReport.Past(date: $0.date, newSnow: fall[$0.date] ?? 0, known: fall[$0.date] != nil) }
            if let season = data.season { report.season = season }
        }
        if old { report.depth = nil; report.season = nil }
        return report
    }

    // MARK: Season history

    func seasonDepths(_ s: Station, from: DayKey, to: DayKey) async throws -> [DayKey: Double] {
        switch s.source {
        case .snotel: return try await snotel.depths(s.id, from: from, to: to)
        case .eccc: return try await canada.depths(s.id, from: from, to: to)
        case .cdec, .asws, .acis:                              // past seasons from the monthly file, this one from the 3-hourly file
            async let past = feeds.load(s.source == .cdec ? .cdecHistory : .extraHistory, policy: .ifStale)
            async let live = feeds.load(s.source == .cdec ? .cdec : .extraStations, policy: .ifStale)
            let (old, new) = await (past, live)
            if old == nil, new == nil { throw ServiceError.offline }
            let all = (old?.value.stations[s.id] ?? [:]).merging(new?.value.stations[s.id]?.daily ?? [:]) { _, b in b }
            return all.filter { $0.key >= from && $0.key <= to }
        }
    }

    // MARK: Every station near a mountain

    func nearby(_ r: Resort, now: Date) async -> [NearbyStationRow] {
        let stations = r.stationChoices
        return await withTaskGroup(of: (Int, NearbyStationRow).self) { tasks in
            for (i, s) in stations.enumerated() { tasks.addTask { (i, await self.row(r, s, now)) } }
            var rows: [Int: NearbyStationRow] = [:]
            for await (i, row) in tasks { rows[i] = row }
            return stations.indices.compactMap { rows[$0] }
        }
    }
    private static func missing(_ s: Station, _ why: String) -> NearbyStationRow {
        NearbyStationRow(station: s, kind: .missing(why), points: [], depth: nil, d24: nil, d48: nil, approx24: false, approx48: false, tempF: nil)
    }
    private static func usable(_ v: Double) -> Bool { v >= 0 && v < 600 }

    private func row(_ r: Resort, _ s: Station, _ now: Date) async -> NearbyStationRow {
        let offset = StationClock.standardOffset(r.timeZone, now: now)
        func temperature(_ stamp: String?, _ f: Double?, _ o: Int) -> Double? {
            guard let stamp, let f, let at = StationClock.date(stamp, o), now.timeIntervalSince(at) < 3 * 3600 else { return nil }
            return f
        }
        switch s.source {
        case .eccc: return Self.missing(s, "Environment Canada posts readings a week or more late")
        case .snotel:
            guard let got = try? await snotelHours(s, offset, now) else { return Self.missing(s, "couldn't reach SNOTEL") }
            let points = (got["SNWD"] ?? []).compactMap { v in StationClock.date(v.date, offset).flatMap { Self.usable(v.value!) ? StationReport.Depth(at: $0, inches: v.value!) : nil } }
            return HistoryAnalyzer.nearbyStats(s, .hourly, points, tempF: temperature(got["TOBS"]?.last?.date, got["TOBS"]?.last?.value, offset), now: now)
        case .cdec, .asws:
            let data: StationFeed.Station?
            do { data = try await stationFeed(s) } catch { return Self.missing(s, "couldn't load") }
            guard let data else { return Self.missing(s, "no recent readings") }
            if data.down == true { return Self.missing(s, "its depth sensor is out") }
            if (data.hourly ?? []).isEmpty, (data.daily ?? [:]).isEmpty { return Self.missing(s, "doesn't measure snow depth") }
            let clock = s.source == .cdec ? -8 * 3600 : 0
            let hourly = (data.hourly ?? []).compactMap { h -> StationReport.Depth? in
                guard let v = h.value, Self.usable(v), let at = StationClock.date(h.time, clock) else { return nil }
                return StationReport.Depth(at: at, inches: v)
            }
            // The file keeps 30 hours of hourly readings; daily ones fill in before them.
            let daily = dailyPoints(data, s.source == .cdec ? -8 * 3600 : offset, since: now.addingTimeInterval(-80 * 3600))
                .filter { $0.at <= now && $0.at < (hourly.first?.at ?? .distantFuture).addingTimeInterval(-1800) }
            return HistoryAnalyzer.nearbyStats(s, .mixed, daily + hourly, tempF: temperature(data.temp?.time, data.temp?.value, clock), now: now)
        case .acis:
            let data: StationFeed.Station?
            do { data = try await stationFeed(s) } catch { return Self.missing(s, "couldn't load") }
            let today = String(WebMath.nowLocalHour(r.tz, now: now).prefix(10))
            guard let data, let read = data.readAt.map({ String($0.prefix(10)) }), read >= WebMath.addDays(today, -3) else { return Self.missing(s, "no reading in the last 3 days") }
            let points = dailyPoints(data, offset, since: now.addingTimeInterval(-100 * 3600))
            // New snow by the day it fell, as the observer measured it the next morning.
            let a = data.snowfall?[WebMath.addDays(read, -1)], b = data.snowfall?[WebMath.addDays(read, -2)]
            return NearbyStationRow(station: s, kind: .daily, points: points, depth: points.last?.inches, d24: a, d48: a.flatMap { a in b.map { a + $0 } },
                                    approx24: false, approx48: false, tempF: nil)
        }
    }
    private func dailyPoints(_ data: StationFeed.Station, _ offset: Int, since: Date) -> [StationReport.Depth] {
        (data.daily ?? [:]).filter { Self.usable($0.value) }.map { StationReport.Depth(at: StationClock.endOfDay($0.key, offset), inches: $0.value, isDaily: true) }
            .filter { $0.at >= since }.sorted { $0.at < $1.at }
    }
    private func snotelHours(_ s: Station, _ offset: Int, _ now: Date) async throws -> [String: [SnotelClient.Reading]] {
        if let hit = hours[s.id], hit.fresh(now, Self.keep) { return hit.value }
        let got = try await snotel.hourly(s.id, hours: 72, offset: offset, now: now)
        hours[s.id] = Remembered(value: got, at: now)
        return got
    }
}
