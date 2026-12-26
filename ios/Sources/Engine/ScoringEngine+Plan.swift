import Foundation

/// Season dates and Plan a day.
extension ScoringEngine {
    // MARK: Season

    /// seasonInfo: `short` is for list rows, and empty once a mountain is open, unless its last day is announced.
    static func season(_ id: String, today: DayKey, _ feed: SeasonsFeed?) -> SeasonLine? {
        guard let feed, let s = feed.resorts[id] else { return nil }
        func known(_ day: DayKey?) -> DayKey? { day.flatMap { EngineDate.dayNumber($0) == nil ? nil : $0 } }
        func long(_ day: DayKey) -> String { "\(Format.weekday(day)), \(Format.shortDate(day))" }
        let close = known(s.close), estimate = s.status == "estimate"
        if s.status == "closed" {
            let name = feed.season.replacingOccurrences(of: "-", with: "–"), why = s.why.map { $0.isEmpty ? "" : " (\($0))" } ?? ""
            return SeasonLine(long: "Closed for the \(name) season\(why)", short: "Not opening")
        }
        if let close, today > close { return SeasonLine(long: "Season ended \(Format.shortDate(close))", short: "Season over") }
        let lastDay = close.map { " · last day \(long($0))" } ?? "", lastDayShort = close.map { "Last day \(Format.shortDate($0))" } ?? ""
        if s.status == "open" {
            return SeasonLine(long: "Open" + (known(s.opened).map { " since \(Format.shortDate($0))" } ?? " for the season") + lastDay, short: lastDayShort)
        }
        if s.status == "tba" { return SeasonLine(long: "Opening day not announced yet", short: "Opening TBA") }
        guard let open = known(s.open) else { return nil }
        if open == today { return SeasonLine(long: "Opening day today" + (estimate ? " (estimate)" : ""), short: "Opens today") }
        let day = Format.shortDate(open)
        if open < today {                                        // the day has passed, but the file hasn't caught up yet
            return SeasonLine(long: "\(estimate ? "Expected to open" : "Planned to open") \(day); check the resort to confirm\(lastDay)", short: lastDayShort)
        }
        return estimate ? SeasonLine(long: "Expected to open around \(day) (not announced)", short: "Opens ~\(day)") : SeasonLine(long: "Opens \(long(open))", short: "Opens \(day)")
    }

    /// openOn: false when closed for the season, past the last day, or before opening day. Mountains with no date yet stay in.
    static func isOpen(_ id: String, on day: DayKey, _ feed: SeasonsFeed?) -> Bool {
        guard let s = feed?.resorts[id] else { return true }
        if s.status == "closed" { return false }
        if let close = s.close, !close.isEmpty, day > close { return false }
        if let open = s.open, !open.isEmpty, s.status != "open", s.status != "tba", day < open { return false }
        return true
    }

    // MARK: Plan a day

    /// Up to six days, from today by the phone's calendar, which counts only until noon. Dates come from all mountains together,
    /// because one with a failed forecast keeps its older days.
    static func planDays(_ feed: UpcomingFeed, now: Date, viewer: TimeZone) -> [DayKey] {
        let clock = WebMath.nowLocalHour(viewer.identifier, now: now), today = String(clock.prefix(10)), last = WebMath.addDays(today, 6)
        let dates = Set(feed.resorts.values.flatMap { ($0.days ?? []).map(\.date) }), morning = clock.dropFirst(11) < "12"
        return dates.sorted().filter { $0 <= last && ($0 > today || ($0 == today && morning)) }.suffix(6)
    }

    /// Tomorrow on a Friday or Saturday, otherwise the coming Saturday.
    static func planDefaultDay(_ days: [DayKey], now: Date, viewer: TimeZone) -> DayKey? {
        let today = String(WebMath.nowLocalHour(viewer.identifier, now: now).prefix(10)), weekday = WebMath.weekday(today)
        let want = WebMath.addDays(today, weekday >= 5 ? 1 : 6 - weekday)
        return days.contains(want) ? want : days.last
    }

    /// Fresh snow, less 2" for each hour of driving past 2. Ties go to the shorter drive, the deeper base, then the name.
    static func planRows(on day: DayKey, feed: UpcomingFeed, catalog: Catalog, seasons: SeasonsFeed?, pass: PassID?, drive: DriveTimes?) -> [PlanRow] {
        let onPass = pass.map { Set(catalog.passes[$0]?.resorts ?? []) }
        let rows = catalog.resorts.compactMap { r -> PlanRow? in
            if let onPass, !onPass.contains(r.id) { return nil }
            let seconds = drive?.times[r.id]
            guard isOpen(r.id, on: day, seasons), drive == nil || seconds != nil,
                  let entry = feed.resorts[r.id], let x = entry.days?.first(where: { $0.date == day }) else { return nil }
            // Files from before n and l existed know only tomorrow's 9 am number. The rest counts as daytime snow.
            let isTomorrow = entry.todayStr.flatMap(EngineDate.dayNumber).map { EngineDate.dayNumber(day) == $0 + 1 } ?? false
            let by9 = x.n ?? (isTomorrow ? entry.tomorrowBy9 ?? 0 : 0), daytime = x.l ?? max(0, x.snow - by9)
            let wind = windHold(liftGust: x.g)
            let fresh = (by9 + 0.5 * daytime) * (wind.map { $0.likely ? 0.6 : 0.85 } ?? 1)
            let penalty = seconds.map { 2 * max(0, $0 / 3600 - 2) } ?? 0
            return PlanRow(resort: r, by9: by9, day: daytime, wind: wind, driveSeconds: seconds, baseDepth: entry.depth?.inches ?? 0, score: fresh - penalty)
        }
        return SnowMath.sorted(rows) { a, b in
            if a.score != b.score { return SnowMath.descending(a.score, b.score) }
            let near = SnowMath.ascending(a.driveSeconds ?? 0, b.driveSeconds ?? 0)
            if near != 0 { return near }
            let deep = SnowMath.descending(a.baseDepth, b.baseDepth)
            return deep != 0 ? deep : ResortSearch.nameOrder(a.resort.name, b.resort.name)
        }
    }
}
