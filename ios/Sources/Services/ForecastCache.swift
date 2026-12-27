import Foundation

/// Caches/SnowForecast/forecasts/v<schema>_<id>_<elevation>.json, the 24 used most recently. iOS may delete it at any time.
actor ForecastCache {
    static let fresh: TimeInterval = 30 * 60
    private struct Row: Codable { var usedAt: Date, fetchedAt: Date, hasEnsemble: Bool }
    private let folder: URL, limit: Int
    private var index: [String: Row]?                    // by file name

    init(folder: URL = .cachesDirectory.appending(path: "SnowForecast/forecasts", directoryHint: .isDirectory), limit: Int = 24) { self.folder = folder; self.limit = limit }

    private static let prefix = "v\(Forecast.schemaVersion)_"
    static func fileName(_ r: Resort, _ e: Elevation) -> String { "\(prefix)\(r.id)_\(e.rawValue).json" }
    private static func today(_ r: Resort, _ now: Date) -> DayKey { String(WebMath.nowLocalHour(r.tz, now: now).prefix(10)) }

    /// Nil unless it still covers today at the mountain. `todayStr` moves to the real today, as on the web.
    func load(_ r: Resort, _ e: Elevation, now: Date) -> Forecast? {
        let name = Self.fileName(r, e), today = Self.today(r, now)
        guard let data = try? Data(contentsOf: folder.appending(path: name)), var f = try? JSONDecoder().decode(Forecast.self, from: data),
              f.days.contains(where: { $0.date == today }) else { return nil }
        f.todayStr = today
        var rows = rows()
        rows[name] = Row(usedAt: now, fetchedAt: f.fetchedAt, hasEnsemble: f.hasEnsemble)
        write(rows)
        return f
    }

    /// Ignored when it doesn't cover today, when a model group is missing, or when it would replace a save under 30 minutes old
    /// that has the likely range with one that doesn't (a favorites card over the mountain page).
    @discardableResult func save(_ forecast: Forecast, _ r: Resort, now: Date) -> Bool {
        let name = Self.fileName(r, forecast.elevation), today = Self.today(r, now)
        guard forecast.missing.isEmpty, forecast.days.contains(where: { $0.date == today }) else { return false }
        var rows = rows()
        if !forecast.hasEnsemble, let old = rows[name], old.hasEnsemble, Self.isFresh(old.fetchedAt, now) { return false }
        var f = forecast
        for d in f.days.indices { for h in f.days[d].hours.indices { f.days[d].hours[h].perWeather = [:] } }   // would double the file
        guard let data = try? JSONEncoder().encode(f) else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? data.write(to: folder.appending(path: name), options: .atomic)) != nil else { return false }
        rows[name] = Row(usedAt: now, fetchedAt: f.fetchedAt, hasEnsemble: f.hasEnsemble)
        for (old, _) in rows.sorted(by: { $0.value.usedAt > $1.value.usedAt }).dropFirst(limit) {
            rows[old] = nil
            try? FileManager.default.removeItem(at: folder.appending(path: old))
        }
        write(rows)
        return true
    }

    static func isFresh(_ fetchedAt: Date, _ now: Date) -> Bool { (0..<fresh).contains(now.timeIntervalSince(fetchedAt)) }

    // MARK: Index

    private func rows() -> [String: Row] {
        if let index { return index }
        let files = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        for old in files where old != "index.json" && !old.hasPrefix(Self.prefix) { try? FileManager.default.removeItem(at: folder.appending(path: old)) }   // other versions
        var rows = (try? Data(contentsOf: folder.appending(path: "index.json"))).flatMap { try? JSONDecoder().decode([String: Row].self, from: $0) } ?? [:]
        rows = rows.filter { files.contains($0.key) }
        for name in files where name.hasPrefix(Self.prefix) && rows[name] == nil { rows[name] = Row(usedAt: .distantPast, fetchedAt: .distantPast, hasEnsemble: false) }
        index = rows
        return rows
    }
    private func write(_ rows: [String: Row]) {
        index = rows
        try? JSONEncoder().encode(rows).write(to: folder.appending(path: "index.json"), options: .atomic)
    }
}
