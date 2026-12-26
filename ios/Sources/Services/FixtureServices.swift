#if DEBUG
import Foundation

/// Made-up weather from Resources/Fixtures (see make-fixtures.py), so the whole app runs with no network: powder, dry, rain, and the powder
/// scene offline or partly loaded. Whole days are added so that "today" is today; hours stay as written. The real engine, parsers and lenient decoding do the work.
extension Services {
    static func fixture(_ name: String) -> Services {
        let world = FixtureWorld(name)
        return Services(forecasts: FixtureForecasts(world: world), feeds: FixtureFeeds(world: world), stations: FixtureStations(world: world),
                        weather: FixtureWeather(world: world), avalanche: FixtureAvalanche(world: world), radar: FixtureRadar(world: world), routing: FixtureRouting(world: world))
    }
}

private struct FixtureWorld: @unchecked Sendable {               // `root` is read-only JSON
    enum Connection: String { case good, offline, partial }
    let connection: Connection, scene: Scene
    private let root: [String: Any], day: DayKey

    struct Scene: Decodable, Sendable {
        struct Weather: Decodable, Sendable { let rows: [String: [Double]], models: [String: Model], members: [String: [[Double]]] }
        struct Model: Decodable, Sendable { let reach: Int, warm: Double, water: [Double], runs: [Double] }        // water: a factor per day; runs: the last two runs against this one
        struct Snow: Decodable, Sendable { let curve: [Double], past: [Double], season: Double, pctNormal: Double, tempF: Double }
        let weather: Weather, station: Snow, scale: [String: Double], radarTile: String, discussion: String
    }

    init(_ name: String) {
        struct Pointer: Decodable { let scene: String?, connection: String? }
        guard let first = Self.read(name) ?? Self.read("powder") else { fatalError("Resources/Fixtures/powder.json is missing") }
        let pointer = try? JSONDecoder().decode(Pointer.self, from: first), data = pointer?.scene.flatMap(Self.read) ?? first
        connection = pointer?.connection.flatMap(Connection.init) ?? .good
        do {
            scene = try JSONDecoder().decode(Scene.self, from: data)
            root = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        } catch { fatalError("Fixture \(name): \(error)") }
        day = root["day"] as? String ?? "2026-12-23"
    }
    /// From the app, or straight from the source folder in the unhosted tests, which don't carry Fixtures.
    private static func read(_ name: String) -> Data? {
        let inApp = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
        let source = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/Fixtures/\(name).json")
        return (inApp.flatMap { try? Data(contentsOf: $0) }) ?? (try? Data(contentsOf: source))
    }

    /// When the phone last reached the network.
    func seen(_ now: Date) -> Date { connection == .offline ? now.addingTimeInterval(-5 * 3600) : now }
    func scale(_ r: Resort) -> Double { scene.scale[r.id] ?? 1 }
    func requireNetwork() throws { if connection == .offline { throw ServiceError.offline } }

    /// One part of the file as JSON with its dates moved to today and "@ago:40" or "@in:300" (minutes) turned into times.
    func json(_ path: String...) -> Data? {
        var node: Any? = root
        for key in path { node = (node as? [String: Any])?[key] }
        guard let node, let raw = try? JSONSerialization.data(withJSONObject: node, options: .withoutEscapingSlashes) else { return nil }
        let now = Date.now, base = seen(now), today = String(WebMath.nowLocalHour("America/Denver", now: base).prefix(10))
        let shift = Int((WebMath.date(today).timeIntervalSince(WebMath.date(day)) / 86_400).rounded())
        let text = String(decoding: raw, as: UTF8.self) as NSString, out = NSMutableString(), token = try! NSRegularExpression(pattern: #"@(ago|in):(\d+)|\d{4}-\d{2}-\d{2}"#)
        var from = 0, moved: [String: String] = [:]
        for m in token.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
            out.append(text.substring(with: NSRange(location: from, length: m.range.location - from)))
            from = NSMaxRange(m.range)
            if m.range(at: 1).location != NSNotFound {
                let minutes = Double(text.substring(with: m.range(at: 2)))!, ago = text.substring(with: m.range(at: 1)) == "ago"
                out.append((ago ? base.addingTimeInterval(-60 * minutes) : now.addingTimeInterval(60 * minutes)).formatted(.iso8601))
            } else {
                let day = text.substring(with: m.range), new = moved[day] ?? WebMath.addDays(day, shift)
                moved[day] = new; out.append(new)
            }
        }
        out.append(text.substring(from: from))
        return Data((out as String).utf8)
    }
}

private struct FixtureFeeds: FeedRepository {
    let world: FixtureWorld
    func current<V>(_ feed: Feed<V>) async -> Loaded<V>? {
        if let data = world.json("feeds", feed.path), let value = try? LenientJSON.decode(V.self, from: data) {
            return Loaded(value: value, fetchedAt: world.seen(.now), origin: world.connection == .offline ? .disk : .network)
        }
        let name = ((feed.path as NSString).lastPathComponent as NSString).deletingPathExtension
        return feed.bundled ? BundledDataLoader.decode(V.self, name).map { Loaded(value: $0, fetchedAt: nil, origin: .bundle) } : nil
    }
    func load<V>(_ feed: Feed<V>, policy: RefreshPolicy) async -> Loaded<V>? {
        if world.connection == .offline, !feed.saved { return nil }          // road status is never kept
        return await current(feed)
    }
}

private struct FixtureForecasts: ForecastRepository {
    let world: FixtureWorld
    private static let late: Set<ModelID> = [.ecmwf, .gfs]

    func saved(_ resort: Resort, _ elevation: Elevation) async -> Forecast? { world.connection == .offline ? await build(resort, elevation, range: true) : nil }
    func updates(_ resort: Resort, _ elevation: Elevation, policy: RefreshPolicy) -> AsyncThrowingStream<ForecastUpdate, Error> {
        AsyncThrowingStream { c in
            let task = Task {
                switch world.connection {
                case .offline:
                    c.yield(.saved(await build(resort, elevation, range: true)))
                    c.finish(throwing: policy == .cacheOnly ? nil : ServiceError.offline)
                case .partial:
                    let f = await build(resort, elevation, range: false, without: Self.late)
                    c.yield(.partial(f))
                    try? await Task.sleep(for: .seconds(1))
                    c.yield(.models(f, rangePending: true))
                    try? await Task.sleep(for: .seconds(1))
                    c.yield(.rangeUnavailable); c.finish()
                case .good:
                    let f = await build(resort, elevation, range: true)
                    c.yield(.models(f, rangePending: false)); c.yield(.range(f)); c.finish()
                }
            }
            c.onTermination = { _ in task.cancel() }
        }
    }
    func light(_ resort: Resort, _ elevation: Elevation, policy: RefreshPolicy) async throws -> Forecast {
        try world.requireNetwork()
        return await build(resort, elevation, range: false)
    }
    func pastWeather(_ resort: Resort, _ elevation: Elevation) async throws -> OpenMeteoHourly {
        try world.requireNetwork()
        // The scene has 3 past days. Its next 12 stand in for the 12 before them.
        let w = Weather(world, resort, elevation), today = Weather.today(resort, .now), back = -15 * 24
        let hours = Array(back..<24), rows = hours.map { $0 < -72 ? $0 + 15 * 24 + 24 : $0 }.map { $0 + 72 }
        return OpenMeteoHourly(time: hours.map { Weather.key(today, $0) }, series: ["temperature_2m": rows.map { w.temp($0) }, "precipitation": rows.map { w.water($0) },
                                                                                   "snowfall": rows.map { w.snowfall($0) }, "wind_speed_10m": rows.map { w.row("wind", $0) }])
    }
    func previousRuns(_ resort: Resort, _ elevation: Elevation) async throws -> OpenMeteoHourly {
        try world.requireNetwork()
        let w = Weather(world, resort, elevation), today = Weather.today(resort, .now)
        var out = OpenMeteoHourly(time: (0..<168).map { Weather.key(today, $0) }, series: [:])
        for (id, m) in world.scene.weather.models {
            for run in 0...2 {
                let factor = run == 0 ? 1 : m.runs[run - 1], reach = m.reach - 24 * run
                out.series["snowfall\(run == 0 ? "" : "_previous_day\(run)")_\(id)"] = (72..<240).map { $0 < reach ? w.snowfall($0, warm: m.warm, factor: factor * m.water[$0 / 24]) : nil }
            }
        }
        return out
    }

    private func build(_ r: Resort, _ e: Elevation, range: Bool, without: Set<ModelID> = []) async -> Forecast {
        let feeds = FixtureFeeds(world: world), calibration = await feeds.current(.calibration)?.value.resorts[r.id], bias = await feeds.current(.leadBias)?.value
        let w = Weather(world, r, e), now = Date.now, fetched = world.seen(now)
        let models = Set(OpenMeteoClient.groups(for: r).joined()).subtracting(without)
        return ForecastEngine.build(resort: r, elevation: e, deterministic: w.models(models, now), ensemble: range ? w.ensemble(now) : nil, calibration: calibration, leadBias: bias,
                                    missing: ModelID.allCases.filter { without.contains($0) && !$0.isReference }, fetchedAt: fetched, now: now)
    }

    /// The scene at one mountain and elevation, in Open-Meteo's own shape: 432 hours from midnight 3 days ago.
    private struct Weather {
        let scene: FixtureWorld.Scene.Weather, scale: Double, cooler: Double, zone: Resort
        init(_ w: FixtureWorld, _ r: Resort, _ e: Elevation) { scene = w.scene.weather; scale = w.scale(r); cooler = (r.elevations[e] - r.elevations[.mid]) * 0.0065; zone = r }
        static func today(_ r: Resort, _ now: Date) -> DayKey { String(WebMath.nowLocalHour(r.tz, now: now).prefix(10)) }
        static func key(_ today: DayKey, _ hour: Int) -> HourKey { let d = Int((Double(hour) / 24).rounded(.down)); return WebMath.addDays(today, d) + String(format: "T%02d:00", hour - 24 * d) }

        func row(_ name: String, _ i: Int) -> Double { scene.rows[name]![i] }
        func temp(_ i: Int, warm: Double = 0) -> Double { row("t", i) - cooler + warm }
        func water(_ i: Int, factor: Double = 1) -> Double { row("p", i) * scale * factor }
        /// Open-Meteo's snowfall in cm is 0.7 × mm of snow water. Rain above about 1.8°C.
        func snowfall(_ i: Int, warm: Double = 0, factor: Double = 1) -> Double { 0.7 * water(i, factor: factor) * min(1, max(0, (1.8 - temp(i, warm: warm)) / 2)) }

        private func time(_ now: Date) -> [HourKey] {
            let today = Self.today(zone, now), days = (-3..<15).map { WebMath.addDays(today, $0) }
            return days.flatMap { d in (0..<24).map { d + String(format: "T%02d:00", $0) } }
        }
        func models(_ ids: Set<ModelID>, _ now: Date) -> OpenMeteoHourly {
            var out = OpenMeteoHourly(time: time(now), series: [:])
            for (id, m) in scene.models where ids.contains(where: { $0.rawValue == id }) {
                func put(_ name: String, _ value: (Int) -> Double) { out.series["\(name)_\(id)"] = (0..<432).map { $0 < m.reach ? value($0) : nil } }
                put("temperature_2m") { temp($0, warm: m.warm) }
                put("apparent_temperature") { temp($0, warm: m.warm) - 0.25 * row("wind", $0) }
                put("precipitation") { water($0, factor: m.water[$0 / 24]) }
                put("snowfall") { snowfall($0, warm: m.warm, factor: m.water[$0 / 24]) }
                for (name, key) in ["cloud_cover": "cloud", "wind_speed_10m": "wind", "wind_gusts_10m": "gust", "wind_direction_10m": "dir", "relative_humidity_2m": "rh"] { put(name) { row(key, $0) } }
                if ![ModelID.nbm.rawValue, ModelID.ecmwf.rawValue].contains(id) { put("temperature_700hPa") { row("t7", $0) + m.warm } }           // as in the real answers
                if [ModelID.hrrr, .gfs, .icon].contains(where: { $0.rawValue == id }) { put("freezing_level_height") { row("fl", $0) + 160 * m.warm } }
            }
            return out
        }
        func ensemble(_ now: Date) -> OpenMeteoHourly {
            var out = OpenMeteoHourly(time: time(now), series: [:])
            let temps = (0..<432).map { Double?.some(temp($0)) }, wind = (0..<432).map { Double?.some(row("wind", $0)) }
            for (id, members) in scene.members {
                for (i, factors) in members.enumerated() {
                    let suffix = (i == 0 ? "" : String(format: "_member%02d", i)) + "_\(id)"
                    out.series["temperature_2m" + suffix] = temps; out.series["wind_speed_10m" + suffix] = wind
                    out.series["precipitation" + suffix] = (0..<432).map { water($0, factor: factors[$0 / 24]) }
                    out.series["snowfall" + suffix] = (0..<432).map { snowfall($0, factor: factors[$0 / 24]) }
                }
            }
            return out
        }
    }
}

private struct FixtureStations: StationRepository {
    let world: FixtureWorld
    func report(_ r: Resort, station: Station, now: Date) async throws -> StationReport? {
        try world.requireNetwork()
        guard station.source != .eccc else { return nil }
        let s = world.scene.station, today = String(WebMath.nowLocalHour(r.tz, now: now).prefix(10)), curve = depths(r, now, 24), last = curve.last!
        let gain = last.inches - curve[0].inches
        return StationReport(station: station, past: s.past.enumerated().map { .init(date: WebMath.addDays(today, $0.offset - 15), newSnow: ($0.element * world.scale(r)).rounded(), known: true) },
                             h24: gain >= 1 ? gain : 0, hourlyDepth: curve, asOf: last.at, depth: last.inches, season: (s.season * world.scale(r)).rounded(),
                             pctNormal: station.source == .snotel ? s.pctNormal : nil, tempF: s.tempF)
    }
    /// Hourly readings ending on the last full hour. New snow follows the mountain's own share of the storm.
    private func depths(_ r: Resort, _ now: Date, _ hours: Int) -> [StationReport.Depth] {
        let curve = world.scene.station.curve.suffix(hours + 1), top = curve.last!, end = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        return curve.enumerated().map { .init(at: end.addingTimeInterval(Double($0.offset - hours) * 3600), inches: max(0, (top * world.scale(r).squareRoot() + ($0.element - top) * world.scale(r)).rounded())) }
    }
    func seasonDepths(_ s: Station, from: DayKey, to: DayKey) async throws -> [DayKey: Double] {
        try world.requireNetwork()
        var out: [DayKey: Double] = [:], depth = 0.0, day = from
        let today = WebMath.text(.now)
        while day <= min(to, today) {                            // the same made-up winter every time: a storm about every 8 days, settling, melting from April
            let month = Int(day.dropFirst(5).prefix(2))!, n = Int(WebMath.date(day).timeIntervalSince1970 / 86_400), year = Int(day.prefix(4))! + (month >= 8 ? 1 : 0)
            let swing = 0.7 + 0.6 * abs(sin(Double(year) * 2.4)), storm = [0, 0, 2, 9, 4, 0, 0, 0][(n + year) % 8] * swing
            switch month { case 7, 8, 9: depth = 0; case 10: depth = max(0, depth + storm * 0.3 - 0.8); case 4, 5, 6: depth = max(0, depth + storm * 0.3 - 1.6); default: depth = max(0, depth + storm - 0.6) }
            out[day] = depth.rounded(); day = WebMath.addDays(day, 1)
        }
        return out
    }
    func nearby(_ r: Resort, now: Date) async -> [NearbyStationRow] {
        r.stationChoices.enumerated().map { i, s in
            func missing(_ why: String) -> NearbyStationRow { .init(station: s, kind: .missing(why), points: [], depth: nil, d24: nil, d48: nil, approx24: false, approx48: false, tempF: nil) }
            if world.connection == .offline { return missing(s.source == .snotel ? "couldn't reach SNOTEL" : "couldn't load") }
            if s.source == .eccc { return missing("Environment Canada posts readings a week or more late") }
            if i == 3 { return missing("no readings in the last 3 days") }
            let p = depths(r, now, 72).map { StationReport.Depth(at: $0.at, inches: max(0, $0.inches - Double(4 * i))) }, last = p.last!.inches
            return .init(station: s, kind: s.source == .snotel ? .hourly : .mixed, points: p, depth: last, d24: last - p[p.count - 25].inches, d48: last - p[p.count - 49].inches,
                         approx24: false, approx48: s.source != .snotel, tempF: world.scene.station.tempF - Double(i))
        }
    }
}

private struct FixtureWeather: WeatherServiceRepository {
    let world: FixtureWorld
    func alerts(_ r: Resort, now: Date) async throws -> [WeatherAlert] {
        try world.requireNetwork()
        return ["BC", "AB", "QC"].contains(r.state) ? [] : try NWSAlerts.pick(world.json("alerts") ?? Data(), now: now)
    }
    func discussion(_ r: Resort, now: Date) async throws -> ForecastDiscussion {
        if ["BC", "AB", "QC"].contains(r.state) { throw ServiceError.noOffice }
        return AFDParser.parse(world.scene.discussion, cwa: "XXX", issued: world.seen(now).addingTimeInterval(-2 * 3600), isStale: world.connection == .offline)
    }
}
private struct FixtureAvalanche: AvalancheRepository {
    let world: FixtureWorld
    func zone(_ r: Resort) async throws -> AvalancheZone? {
        try world.requireNetwork()
        return ["BC", "AB"].contains(r.state) ? nil : AvalancheClient.pick(try AvalancheClient.zones(world.json("avalanche") ?? Data()), lat: r.lat, lon: r.lon)
    }
}
private struct FixtureRadar: RadarRepository {                   // a data: address, which RadarTileLoader reads without a network
    let world: FixtureWorld
    func frames(now: Date) async throws -> [RadarFrame] {
        try world.requireNetwork()
        let newest = (now.timeIntervalSince1970 / 600).rounded(.down) * 600
        return (0..<5).map { RadarFrame(time: Date(timeIntervalSince1970: newest - Double(4 - $0) * 1800), urlTemplate: world.scene.radarTile) }
    }
}
private struct FixtureRouting: RoutingRepository {
    let world: FixtureWorld
    private static let towns = [Place(lat: 39.74, lon: -104.98, label: "Denver, Colorado"), Place(lat: 40.76, lon: -111.89, label: "Salt Lake City, Utah"), Place(lat: 37.28, lon: -107.88, label: "Durango, Colorado"),
                                Place(lat: 35.08, lon: -106.65, label: "Albuquerque, New Mexico"), Place(lat: 47.61, lon: -122.33, label: "Seattle, Washington"), Place(lat: 39.53, lon: -119.81, label: "Reno, Nevada")]
    func places(matching query: String) async throws -> [Place] {
        try world.requireNetwork()
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        return q.count == 5 && Int(q) != nil ? [Self.towns[0]] : Self.towns.filter { $0.label.lowercased().contains(q) }
    }
    /// Straight-line distance made about a third longer, at 50 mph.
    func driveTimes(from p: Place, accuracy: Double?, resorts: [Resort], now: Date) async throws -> DriveTimes {
        try world.requireNetwork()
        let lat = Double(WebMath.fixed(p.lat, 2))!, lon = Double(WebMath.fixed(p.lon, 2))!
        let times = resorts.map { ($0.id, (SnowMath.distanceKm(lat, lon, $0.base[0], $0.base[1]) * 1.35 / 80 * 3600).rounded()) }.filter { $0.1 < 30 * 3600 }
        return DriveTimes(lat: lat, lon: lon, label: p.label.isEmpty ? "\(lat), \(lon)" : p.label, accuracy: accuracy, at: now, times: Dictionary(uniqueKeysWithValues: times))
    }
}
#endif
