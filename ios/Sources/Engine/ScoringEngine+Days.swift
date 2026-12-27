import Foundation

/// Best day, crowds, sky, wind, rain and the sentence for a day.
extension ScoringEngine {
    // MARK: Best day

    /// The best of the next 7 ski days. Today drops out once lifts close, and one day alone is no choice. The earlier day wins a tie.
    static func bestDay(_ c: MountainContext) -> BestDay? {
        let hour = Int(c.nowKey.dropFirst(11).prefix(2)) ?? 0, days = c.forecast.days, r = c.resort
        let week = c.upcoming.prefix(7).dropFirst(hour >= SnowMath.liftsClose ? 1 : 0)
        guard week.count >= 2, var best = week.first else { return nil }
        func score(_ d: DayForecast) -> Double {
            let g = d.liftGust ?? d.gust
            let wind = g >= 55 ? 0.45 : g >= 40 ? 0.6 : g >= 30 ? 0.8 : 1, cold = d.hi < 10 ? 0.85 : 1
            let crowds = [1, 0.9, 0.8][crowd(d, r).level], bluebird: Double = sky(d, in: days)?.key == "bluebird" ? 2 : 0
            let weather = (100 - d.cloud) / 100 * 0.5 + (g < 25 ? 0.5 : 0)     // settles dry weeks
            return (d.overnight + 0.5 * d.lifts) * dryFactor(d.slr, wet: 0.75) * wind * cold * crowds + bluebird + weather
        }
        var top = score(best)
        for d in week.dropFirst() { let s = score(d); if s > top { best = d; top = s } }

        let bluebird = sky(best, in: days)?.key == "bluebird", g = best.liftGust ?? best.gust, gust = whole(g), hold = windHold(liftGust: g)
        let look = best.cloud < 30 ? "sunny" : best.cloud < 70 ? "partly cloudy" : "cloudy"
        var why: [String] = []
        if best.overnight >= 1 {
            why.append("\(Format.inches(best.overnight)) by 9 am" + (best.slr.map { $0 == 0 ? "" : " (\(SnowMath.snowType($0).label.lowercased()))" } ?? ""))
        } else if best.snow >= 1 { why.append("\(Format.inches(best.snow)) during the day") }
        if bluebird { why.append("bluebird after the storm") } else if best.snow < 1 { why.append(look) }
        why.append(hold.map { "but wind \($0.likely ? "will likely" : "may") close some lifts (gusts to \(gust) mph)" } ?? (g < 20 ? "light winds" : "gusts to \(gust) mph"))
        why.append("high \(whole(best.hi))°F")
        let crowds = crowd(best, r)
        if crowds.level > 0 { why.append("likely \(crowds.label.lowercased())") }
        let short = best.overnight >= 1 ? "\(Format.inches(best.overnight)) by 9 am" : best.snow >= 1 ? "\(Format.inches(best.snow)) in the day"
            : bluebird ? "Bluebird" : capitalized(look)
        return BestDay(day: best, why: why.joined(separator: ", "), short: short, hold: hold)
    }

    // MARK: Crowds

    /// A guess from the calendar: weekends and holiday weeks are busy, holiday weekends packed, and a 6" morning adds a level.
    static func crowd(_ d: DayForecast, _ r: Resort) -> Crowd {
        let dow = weekday(d.date), weekend = dow == 0 || dow == 6, holiday = holidayPeriod(d.date, state: r.state)
        let powder = d.overnight >= SnowMath.powderDayInches
        var level = holiday.map { $0.long || weekend ? 2 : 1 } ?? (weekend ? 1 : 0)
        if powder { level = min(2, level + 1) }
        return Crowd(level: level, label: ["Quiet", "Busy", "Packed"][level],
                     why: (holiday?.name ?? (weekend ? "weekend" : "weekday")) + (powder ? ", powder day" : ""))
    }
    static func holiday(_ day: DayKey, _ r: Resort) -> String? { holidayPeriod(day, state: r.state)?.name }

    /// holidayOf. `long` means a long weekend, packed on every day of it.
    static func holidayPeriod(_ day: DayKey, state: String) -> (name: String, long: Bool)? {
        guard let number = EngineDate.dayNumber(day), let y = Int(day.prefix(4)), let month = Int(day.dropFirst(5).prefix(2)), let date = Int(day.suffix(2)) else { return nil }
        /// Day of the month of the nth weekday (0 = Sunday).
        func nth(_ n: Int, _ weekday: Int, month: Int) -> Int {
            1 + (weekday - self.weekday(key(y, month, 1)) + 7) % 7 + 7 * (n - 1)
        }
        func inWeekend(of monday: Int) -> Bool { date >= monday - 2 && date <= monday }
        let canada = ["BC", "AB", "QC"].contains(state)
        // Counted in days from the Thursday, because the weekend can run into December.
        if !canada, let thursday = EngineDate.dayNumber(key(y, 11, nth(4, 4, month: 11))), (0...3).contains(number - thursday) { return ("Thanksgiving weekend", true) }
        if (month == 12 && date >= 20) || (month == 1 && date <= 3) { return ("Christmas holidays", false) }
        if !canada, month == 1, inWeekend(of: nth(3, 1, month: 1)) { return ("MLK weekend", true) }
        if state != "QC", month == 2, inWeekend(of: nth(3, 1, month: 2)) { return (canada ? "Family Day weekend" : "Presidents' Day weekend", true) }
        if month == 3, (8...28).contains(date) { return ("spring break", false) }
        return nil
    }
    private static func key(_ y: Int, _ m: Int, _ d: Int) -> DayKey { String(format: "%04d-%02d-%02d", y, m, d) }
    /// 0 = Sunday.
    private static func weekday(_ day: DayKey) -> Int { EngineDate.dayNumber(day).map { (($0 + 4) % 7 + 7) % 7 } ?? 0 }

    // MARK: Sky, wind and rain

    /// From cloud during lift hours. Nil when snow or rain falls while lifts run, because the snow already says it.
    static func sky(_ d: DayForecast, in days: [DayForecast]) -> Sky? {
        if d.lifts >= 0.1 || d.rainIn >= 0.05 { return nil }
        let i = days.firstIndex { $0.date == d.date } ?? 0, previous = i > 0 ? days[i - 1] : nil
        // New snow: the ski day before, or the 24 hours before lifts open.
        let fresh = previous.map { max($0.snow, $0.lifts + d.overnight) } ?? d.overnight
        if d.cloud < 30 {
            return fresh >= 4 ? Sky(key: "bluebird", label: "Bluebird", why: "clear after \(Format.inches(fresh)) of new snow") : Sky(key: "sunny", label: "Sunny", why: "mostly clear")
        }
        return d.cloud > 80 ? Sky(key: "flat", label: "Flat light", why: "overcast, low contrast") : nil
    }

    /// Model gusts are for smoothed ground, not a ridgetop lift, so this is a risk and never a closure. Pass `liftGust ?? gust`.
    static func windHold(liftGust: Double?) -> WindHold? {
        guard let g = liftGust, g >= 40 else { return nil }
        return g >= 55 ? WindHold(likely: true, gust: g, short: "Holds likely", label: "Wind holds likely (upper lifts)")
            : WindHold(likely: false, gust: g, short: "Holds possible", label: "Wind holds possible")
    }

    /// Only with 0.05" of water or more and a snow level above the base.
    static func rainLine(_ d: DayForecast, _ r: Resort) -> RainLine? {
        guard let level = d.snowLevel, SnowMath.mmToIn(d.swe) + d.rainIn >= 0.05, SnowMath.ftToM(level) > r.elevations.base else { return nil }
        let toTop = SnowMath.ftToM(level) >= r.elevations.summit
        return RainLine(toTop: toTop, text: toTop ? "Rain to the summit" : "Rain below \(levelLabel(level))")
    }
    /// A snow level in feet, to the nearest 100: "8,300′".
    static func levelLabel(_ feet: Double) -> String { Format.feet(meters: SnowMath.ftToM(WebMath.round(feet / 100) * 100)) }

    /// Rain, a mix or changeover, and gusts of 45 mph or more at any hour.
    static func flags(_ d: DayForecast) -> [DayFlag] {
        let ph = precipPhases(d)
        var out: [DayFlag] = []
        if d.rainIn >= 0.05, d.snow < 1 || ph.kind == .rain {
            out.append(DayFlag(key: "rain", label: "Rain", kind: nil, say: "rain, \(WebMath.fixed(d.rainIn, 2))\" of water"))
        } else if let kind = ph.kind, kind != .rain {
            let label = kind == .snowToRain ? "Snow to rain" : kind == .rainToSnow ? "Rain to snow" : "Rain/snow mix"
            out.append(DayFlag(key: "mix", label: label, kind: kind.rawValue, say: "\(label.lowercased()) \(whenPhrase(ph.hours, d))"))
        }
        if d.gust >= 45 { out.append(DayFlag(key: "gust", label: "Gusts 45+", kind: nil, say: "gusts to \(whole(d.gust)) mph")) }
        return out
    }

    enum PrecipKind: String { case snowToRain = "snow-to-rain", rainToSnow = "rain-to-snow", mix, rain }

    /// Each hour with 0.1 mm of water or more is snow, mix (25 to 70% rain) or rain, and a kind counts once it adds up to 1 mm.
    /// `hours` are the ones that name the time in the text.
    static func precipPhases(_ d: DayForecast) -> (kind: PrecipKind?, hours: [HourForecast]) {
        func water(_ h: HourForecast) -> Double { h.swe + h.rain }
        func at(_ h: HourForecast) -> Double { (EngineDate.seconds(h.time) ?? 0) * 1000 }          // milliseconds, as the web weighs them
        func middle(_ hs: [HourForecast]) -> Double { SnowMath.sum(hs) { at($0) * water($0) } / SnowMath.sum(hs, water) }
        var snow: [HourForecast] = [], mix: [HourForecast] = [], rain: [HourForecast] = []
        for h in d.hours where !h.isEmpty && water(h) >= 0.1 {
            let share = h.rain / (h.rain + h.swe)
            if share > 0.7 { rain.append(h) } else if share >= 0.25 { mix.append(h) } else { snow.append(h) }
        }
        func counts(_ hs: [HourForecast]) -> Bool { SnowMath.sum(hs, water) >= 1 }
        if counts(snow), counts(rain) {
            // A changeover. Which came first goes by the middle of each, weighted by water.
            let snowMiddle = middle(snow), snowFirst = snowMiddle < middle(rain)
            let later = snowFirst ? rain + mix : snow
            let first = later.filter { !snowFirst || at($0) > snowMiddle }.min { $0.time < $1.time }
            return (snowFirst ? .snowToRain : .rainToSnow, first.map { [$0] } ?? later)
        }
        return counts(mix) ? (.mix, mix) : counts(rain) ? (.rain, rain) : (nil, [])
    }

    /// "overnight", "in the afternoon", "overnight into the morning"… from the parts of the day with a quarter or more of the amount.
    static func whenPhrase(_ hours: [HourForecast], _ d: DayForecast, _ amount: (HourForecast) -> Double = { $0.swe + $0.rain }) -> String {
        var night = 0.0, morning = 0.0, afternoon = 0.0
        for h in hours {
            if h.date != d.date || h.hour < SnowMath.liftsOpen { night += amount(h) } else if h.hour < 12 { morning += amount(h) } else { afternoon += amount(h) }
        }
        let total = night + morning + afternoon
        if total == 0 { return "" }
        switch (night >= 0.25 * total, morning >= 0.25 * total, afternoon >= 0.25 * total) {
        case (true, false, false): return "overnight"
        case (false, true, false): return "in the morning"
        case (false, false, true): return "in the afternoon"
        case (true, true, true): return "on and off all day"
        case (true, true, false): return "overnight into the morning"
        case (true, false, true): return "overnight and in the afternoon"
        default: return "during the day"
        }
    }

    // MARK: The day in a sentence

    /// When and how much snow, its type, rain or a mix, then sky, wind and the high. About 30 words.
    static func daySummary(_ d: DayForecast, _ c: MountainContext) -> String {
        var first: [String] = [], second: [String] = []
        let snow = d.snow, night = d.overnight, lifts = d.lifts, open = DayParts(d).whileOpen
        let ph = precipPhases(d), when = whenPhrase(ph.hours, d)
        let below = rainLine(d, c.resort).map { $0.toTop ? ", even up top" : " below \(levelLabel(d.snowLevel ?? 0))" } ?? ""
        let type = snow >= 1 ? d.slr.flatMap { $0 == 0 ? nil : typeWords(SnowMath.snowType($0)) } : nil
        if let split = todaySplit(d, c) {
            let of = type.map { " of \($0.replacingOccurrences(of: " density", with: "-density")) snow" } ?? ""
            let more = split.ahead >= 0.5 ? "with \(Format.inches(split.ahead)) more to come by 4 pm" : "with little or no more to come"
            first.append("About \(Format.inches(split.fell))\(of) already fell since 4 pm yesterday, \(more).")
        } else if snow >= 0.5 {
            let light = snow < 1 ? "Light snow" : "Snow"
            var s: String
            if ph.kind == .rainToSnow {
                s = "Rain turning to snow \(when)\(below), about \(Format.inches(snow))" + (night >= 0.5 && lifts >= 0.5 ? " (\(Format.inches(night)) by first chair)" : "")
            } else if night >= 0.7 * snow {
                s = "\(light) \(lifts >= 0.1 ? "mostly " : "")overnight, about \(Format.inches(night)) by first chair"
            } else if lifts >= 0.7 * snow {
                let part = whenPhrase(open, d, \.snow)
                s = "\(light) \(part == "in the morning" || part == "in the afternoon" ? part : "during lift hours"), about \(Format.inches(lifts))"
            } else {
                s = "\(light) overnight and during the day, about \(Format.inches(snow)) (\(Format.inches(night)) by first chair)"
            }
            if let type { s += ", \(type)" }
            first.append(s + ".")
        } else if snow >= 0.1 { first.append("A few flurries, under half an inch.") }

        switch ph.kind {
        case .snowToRain: first.append("\(snow >= 0.5 ? "Turning to rain" : "Snow turning to rain") \(when)\(below).")
        case .rainToSnow where snow < 0.5: first.append("Rain turning to snow \(when)\(below).")
        case .mix: first.append("Rain and snow mixed \(when)\(below).")
        case .rain where d.rainIn >= 0.05: first.append("Rain \(when)\(below), about \(WebMath.fixed(d.rainIn, d.rainIn < 0.1 ? 2 : 1))\" of water.")
        default: break
        }

        // The sky only when lifts aren't running in snow or rain, which already says it.
        let wetLifts = lifts >= 0.5 || SnowMath.sum(open, \.rain) >= 1.27
        let look = sky(d, in: c.forecast.days)?.key == "bluebird" ? "bluebird" : skyWord(d.cloud), g = d.liftGust ?? d.gust
        let wind = g >= 30 ? "gusts to \(whole(g)) mph" : d.wind < 10 ? "light winds" : "winds around \(whole(d.wind)) mph"
        let dry = first.isEmpty
        if dry { second.append("Dry and \(look)") } else if !wetLifts { second.append(capitalized(look)) }
        second += [wind, "high \(whole(d.hi))°F"]
        func joined() -> String { (first + (second.isEmpty ? [] : [capitalized(second.joined(separator: ", ")) + "."])).joined(separator: " ") }
        func tooLong() -> Bool { joined().split(whereSeparator: \.isWhitespace).count > 30 }
        // Over about 30 words the sky goes first, then a calm wind.
        if tooLong(), !dry, second.count > 2 { second.removeFirst() }
        if tooLong(), g < 30 { second.removeAll { $0 == wind } }
        return joined()
    }
    private static func typeWords(_ t: SnowMath.SnowType) -> String {
        switch t { case .wet: "heavy and wet"; case .med: "medium density"; case .light: "light"; case .dry: "light and dry" }
    }
    private static func skyWord(_ cloud: Double) -> String {
        cloud < 20 ? "sunny" : cloud < 45 ? "mostly sunny" : cloud < 75 ? "partly cloudy" : cloud < 90 ? "mostly cloudy" : "cloudy"
    }
    private static func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
    private static func whole(_ x: Double) -> Int { Int(WebMath.round(x)) }
}
