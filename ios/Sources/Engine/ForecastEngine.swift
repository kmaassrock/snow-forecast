import Foundation

enum ForecastEngine {                                            // core.js "processing"
    /// Always starts from the raw answers. The lead correction changes days in place, so a built forecast can't be corrected again.
    static func build(resort: Resort, elevation: Elevation, deterministic: OpenMeteoHourly, ensemble: OpenMeteoHourly?,
                      calibration: ResortCalibration?, leadBias: LeadBiasFeed?, correct: Bool = true,
                      missing: [ModelID] = [], fetchedAt: Date, now: Date) -> Forecast {
        let calibration = trimmed(calibration, for: resort.id)
        let nowKey = WebMath.nowLocalHour(resort.tz, now: now), today = String(nowKey.prefix(10))
        var hours = blend(deterministic, nowKey: nowKey, calibration: calibration)
        let members = ensemble.map { memberTotals($0, calibration: calibration) } ?? [:]
        let chance = ensemble.map(precipitationChance) ?? (hour: [:], day: [:])
        for i in hours.indices { hours[i].pop = chance.hour[hours[i].time] }
        var days = skiDays(hours, ens: members, today: today, nowKey: nowKey)
        for i in days.indices { days[i].pop = chance.day[days[i].date] }
        if correct { LeadCorrection.apply(to: &days, ens: members, todayStr: today, leadBias: leadBias) }
        return Forecast(resortID: resort.id, elevation: elevation, days: days, ens: members, todayStr: today,
                        hasEnsemble: ensemble != nil, missing: missing, fetchedAt: fetchedAt)
    }

    /// The members' spread around their median, stretched by blend ÷ median (within limits) and centered on the blend.
    static func scaledRange(blend: Double, members: [Double]) -> SnowRange? {
        guard members.count >= 10 else { return nil }
        let s = members.sorted()
        guard let p10 = SnowMath.percentile(s, 0.1), let p50 = SnowMath.percentile(s, 0.5), let p90 = SnowMath.percentile(s, 0.9) else { return nil }
        let f = p50 >= 0.3 ? min(1.5, max(0.5, blend / p50)) : 1
        return SnowRange(lo: max(0, blend - (p50 - p10) * f), hi: blend + (p90 - p50) * f, p50: p50, n: s.count)
    }

    /// `from` and `through` are positions in `f.days`, as on the web. For days 6–10 pass `todayIndex + 5` and `todayIndex + 9`.
    static func periodTotal(_ f: Forecast, from: Int, through: Int) -> (snow: Double, range: SnowRange?, first: DayKey, last: DayKey)? {
        let start = max(0, from), end = min(f.days.count, through + 1)
        guard start < end else { return nil }
        let days = f.days[start..<end], snow = SnowMath.sum(days, \.snow)
        return (snow, scaledRange(blend: snow, members: memberSums(days.map(\.date), f.ens)), days.first!.date, days.last!.date)
    }

    /// High, Medium or Low. `leadDays` counts from today, so today is 0. Nil for past days.
    static func confidence(_ day: DayForecast, leadDays: Int) -> String? {
        if day.past { return nil }
        let spread = day.range.map { ($0.hi - $0.lo) / max(1, day.snow) } ?? 1
        if leadDays <= 2, spread < 1.2 { return "High" }
        if leadDays <= 6, spread < 2 { return "Medium" }
        return "Low"
    }

    /// Each member's total over several days, from the members that cover all of them.
    static func memberSums(_ dates: [DayKey], _ ens: EnsembleTotals) -> [Double] {
        let maps = dates.map { ens[$0] ?? [:] }
        guard let first = maps.first else { return [] }
        return first.keys.compactMap { key in
            var total = 0.0
            for m in maps { guard let v = m[key] else { return nil }; total += v }
            return total
        }
    }
}

// MARK: - From the raw answers to hours

private extension ForecastEngine {
    static func trimmed(_ c: ResortCalibration?, for resortID: String) -> ResortCalibration? {
        guard let trim = seasonTrim[resortID], var c else { return c }
        c.models = c.models.mapValues { ModelCalibration(ratio: ($0.ratio ?? 1) * trim, r: $0.r, maeMm: $0.maeMm, days: $0.days, weight: $0.weight) }
        return c
    }

    /// One model's columns. A short or absent column reads as missing.
    struct ModelColumns {
        let id: ModelID, ratio: Double, skill: Double
        let precip, snowfall, temp, temp700, freezing, cloud, wind, gust, direction, feels, humidity: [Double?]
        init?(_ id: ModelID, _ raw: OpenMeteoHourly, _ calibration: ModelCalibration?) {
            func column(_ name: String) -> [Double?] { raw.series["\(name)_\(id.rawValue)"] ?? [] }
            precip = column("precipitation"); snowfall = column("snowfall"); temp = column("temperature_2m")
            if precip.isEmpty || snowfall.isEmpty || temp.isEmpty { return nil }
            temp700 = column("temperature_700hPa"); freezing = column("freezing_level_height"); cloud = column("cloud_cover")
            wind = column("wind_speed_10m"); gust = column("wind_gusts_10m"); direction = column("wind_direction_10m")
            feels = column("apparent_temperature"); humidity = column("relative_humidity_2m")
            self.id = id; ratio = calibration?.ratio ?? 1; skill = calibration?.weight ?? 1
        }
    }
    static func at(_ column: [Double?], _ i: Int) -> Double? { i < column.count ? column[i] : nil }

    static func blend(_ raw: OpenMeteoHourly, nowKey: HourKey, calibration: ResortCalibration?) -> [HourForecast] {
        let models = ModelID.allCases.compactMap { ModelColumns($0, raw, calibration?.models[$0.rawValue]) }
        let nowIndex = raw.time.firstIndex(of: nowKey) ?? 0, skiDates = skiDates(raw.time)
        return raw.time.enumerated().map { i, time in
            let lead = max(0, i - nowIndex)
            var perModel: [ModelID: Double] = [:], perRain: [ModelID: Double] = [:], perWeather: [ModelID: HourForecast.Weather] = [:]
            var weight = 0.0, snow = 0.0, swe = 0.0, rain = 0.0, temp = 0.0, feels = 0.0, rh = 0.0, wind = 0.0, gust = 0.0, cloud = 0.0, u = 0.0, v = 0.0
            var freezing: [Double] = [], blended = 0
            for m in models {
                guard let rawPrecip = at(m.precip, i), let snowfall = at(m.snowfall, i), let t2 = at(m.temp, i) else { continue }
                let rawWind = at(m.wind, i), rawGust = at(m.gust, i), level = at(m.freezing, i), mWind = rawWind ?? 0
                let mSwe = SnowPhysics.waterMm(snowfallCm: snowfall, precipMm: rawPrecip) * m.ratio
                let mRain = max(0, rawPrecip * m.ratio - mSwe)
                let mSnow = SnowMath.mmToIn(mSwe) * SnowPhysics.ratio(tMaxC: at(m.temp700, i).map { max(t2, $0) } ?? t2, windMph: mWind)
                perModel[m.id] = mSnow
                perRain[m.id] = SnowMath.mmToIn(mRain)
                perWeather[m.id] = .init(t: SnowMath.cToF(t2), w: rawWind, g: rawGust, sl: level.map { max(0, SnowMath.mToFt($0) - SnowMath.snowBelowFreezeFt) })
                if m.id.isReference { continue }                 // shown, never blended

                blended += 1
                let w = m.id.priorWeight(leadHours: lead) * m.skill
                weight += w; snow += w * mSnow; swe += w * mSwe; rain += w * mRain; temp += w * t2
                feels += w * (at(m.feels, i) ?? t2)
                rh += w * (at(m.humidity, i) ?? 0)               // missing humidity and cloud count as 0, as on the web
                cloud += w * (at(m.cloud, i) ?? 0)
                wind += w * mWind; gust += w * (rawGust ?? mWind)
                if let dir = at(m.direction, i) { u += w * mWind * sin(dir * .pi / 180); v += w * mWind * cos(dir * .pi / 180) }
                if let level { freezing.append(level) }
            }
            let empty = weight == 0, W = empty ? 1 : weight
            return HourForecast(
                time: time, date: String(time.prefix(10)), skiDate: skiDates[i], hour: Int(time.dropFirst(11).prefix(2)) ?? 0, isEmpty: empty,
                perModel: perModel, perRain: perRain, perWeather: perWeather, nModels: blended,
                feelsF: SnowMath.cToF(feels / W), rh: rh / W, snow: snow / W, swe: swe / W, rain: rain / W,
                tempF: SnowMath.cToF(temp / W), wind: wind / W, gust: gust / W, cloud: cloud / W,
                dir: (atan2(u, v) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360),
                // The median, so one outlier can't move the rain and snow line.
                freezeFt: SnowMath.percentile(freezing.sorted(), 0.5).map(SnowMath.mToFt), pop: nil)
        }
    }

    /// WebMath.skiDate for a whole column, working out each next day once.
    static func skiDates(_ times: [HourKey]) -> [DayKey] {
        var next: [String: DayKey] = [:]
        return times.map { time in
            let day = String(time.prefix(10))
            guard (Int(time.dropFirst(11).prefix(2)) ?? 0) >= SnowMath.liftsClose else { return day }
            if let n = next[day] { return n }
            let n = WebMath.addDays(day, 1)
            next[day] = n
            return n
        }
    }
}

// MARK: - Ensemble

private extension ForecastEngine {
    /// "snowfall_member01_ncep_gefs_seamless" → "ncep_gefs_seamless". The first run has no member number.
    static func ensembleModel(_ suffix: Substring) -> String {
        let rest = suffix.dropFirst()                            // the underscore
        guard rest.hasPrefix("member") else { return String(rest) }
        let digits = rest.dropFirst(6).prefix { $0.isASCII && $0.isNumber }, tail = rest.dropFirst(6 + digits.count)
        return !digits.isEmpty && tail.count > 1 && tail.first == "_" ? String(tail.dropFirst()) : String(rest)
    }

    /// Ski-day snow for each member, before the lead correction.
    static func memberTotals(_ raw: OpenMeteoHourly, calibration: ResortCalibration?) -> EnsembleTotals {
        let skiDates = skiDates(raw.time)
        var out: EnsembleTotals = [:]
        for (key, snowfall) in raw.series where key.hasPrefix("snowfall_") {
            let suffix = key.dropFirst("snowfall".count)
            guard let precip = raw.series["precipitation" + suffix], let temp = raw.series["temperature_2m" + suffix] else { continue }
            let wind = raw.series["wind_speed_10m" + suffix] ?? []
            let ratio = ModelID.ensembleParents[ensembleModel(suffix)].flatMap { calibration?.models[$0.rawValue]?.ratio } ?? 1
            var totals: [DayKey: (snow: Double, hours: Int)] = [:]
            for i in 0..<min(snowfall.count, skiDates.count) {
                guard let sf = snowfall[i], let t2 = at(temp, i) else { continue }
                let water = SnowMath.mmToIn(SnowPhysics.waterMm(snowfallCm: sf, precipMm: at(precip, i)) * ratio)
                let snow = water * SnowPhysics.ratio(tMaxC: t2, windMph: at(wind, i) ?? 0)
                totals[skiDates[i], default: (0, 0)].snow += snow
                totals[skiDates[i], default: (0, 0)].hours += 1
            }
            for (day, t) in totals where t.hours >= 18 { out[day, default: [:]][String(suffix)] = t.snow }   // no part days at the end of a run
        }
        return out
    }

    /// Whole percent of members with 0.1 mm or more in an hour, or 0.25 mm or more in a ski day. Raw precipitation, no calibration.
    static func precipitationChance(_ raw: OpenMeteoHourly) -> (hour: [HourKey: Int], day: [DayKey: Int]) {
        let members = raw.series.filter { $0.key.hasPrefix("precipitation_") }.map(\.value), skiDates = skiDates(raw.time)
        func percent(_ values: [Double], _ least: Double) -> Int? {
            values.count >= 10 ? Int(WebMath.round(100 * Double(values.filter { $0 >= least }.count) / Double(values.count))) : nil
        }
        var hour: [HourKey: Int] = [:], byDay: [DayKey: [Double]] = [:]
        for (i, time) in raw.time.enumerated() { hour[time] = percent(members.compactMap { at($0, i) }, 0.1) }
        for m in members {
            var totals: [DayKey: Double] = [:]
            for i in 0..<min(m.count, skiDates.count) { if let v = m[i] { totals[skiDates[i], default: 0] += v } }
            for (day, total) in totals { byDay[day, default: []].append(total) }
        }
        return (hour, byDay.compactMapValues { percent($0, 0.25) })
    }
}

// MARK: - Ski days

private extension ForecastEngine {
    static func skiDays(_ hours: [HourForecast], ens: EnsembleTotals, today: DayKey, nowKey: HourKey) -> [DayForecast] {
        let open = SnowMath.liftsOpen, close = SnowMath.liftsClose, filled = hours.filter { !$0.isEmpty }
        let bySkiDay = Dictionary(grouping: filled, by: \.skiDate), byDate = Dictionary(grouping: filled, by: \.date)
        return bySkiDay.keys.sorted().compactMap { date in
            guard let hs = bySkiDay[date], hs.count >= 18, let cal = byDate[date], cal.count >= 12 else { return nil }
            let snow = SnowMath.sum(hs, \.snow), swe = SnowMath.sum(hs, \.swe)
            // Weather uses the calendar day. Wind and sky look at lift hours.
            let lift = cal.filter { $0.hour >= open && $0.hour < close }
            func lifts(_ f: (HourForecast) -> Double) -> Double { SnowMath.mean(lift.map(f)) ?? SnowMath.mean(cal.map(f)) ?? 0 }
            func most(_ f: (HourForecast) -> Double) -> Double { cal.map(f).max() ?? 0 }
            func least(_ f: (HourForecast) -> Double) -> Double { cal.map(f).min() ?? 0 }
            // The snow level only matters when something falls.
            let wetLevels = hs.filter { $0.swe + $0.rain > 0.1 }.compactMap(\.freezeFt)
            var perModel: [ModelID: Double] = [:]
            for m in ModelID.allCases {
                let values = hs.compactMap { $0.perModel[m] }
                if values.count >= 18 { perModel[m] = SnowMath.sum(values) }
            }
            let blended = ModelID.allCases.filter { !$0.isReference }.compactMap { perModel[$0] }
            return DayForecast(
                date: date, hours: hs, past: date < today,
                snow: snow, swe: swe, rainIn: SnowMath.mmToIn(SnowMath.sum(hs, \.rain)), slr: swe > 0.25 ? snow / SnowMath.mmToIn(swe) : nil,
                overnight: SnowMath.sum(hs.filter { $0.date != date || $0.hour < open }, \.snow),
                lifts: SnowMath.sum(hs.filter { $0.date == date && $0.hour >= open }, \.snow),
                fallen: SnowMath.sum(hs.filter { $0.time <= nowKey }, \.snow),     // an hour's snow fell in the hour that ends at its label
                hi: most(\.tempF), lo: least(\.tempF), feelsHi: most(\.feelsF), feelsLo: least(\.feelsF),
                rh: lifts(\.rh), wind: lifts(\.wind), gust: most(\.gust), liftGust: lift.map(\.gust).max(),
                dir: SnowMath.averageDirection(lift) ?? SnowMath.averageDirection(cal), cloud: lifts(\.cloud),
                snowLevel: SnowMath.mean(wetLevels).map { $0 - SnowMath.snowBelowFreezeFt },
                perModel: perModel, nModels: blended.count, modelMin: blended.min(), modelMax: blended.max(),
                range: scaledRange(blend: snow, members: ens[date].map { Array($0.values) } ?? []), pop: nil, rawSnow: nil, leadFactor: nil)
        }
    }
}
