import Foundation

/// Settings from Config.xcconfig, read through Info.plist.
enum AppConfig {
    static let siteURL: URL = {
        var s = Bundle.main.object(forInfoDictionaryKey: "SiteURL") as? String ?? ""
        if s.isEmpty { s = "https://kmaassrock.github.io/snow-forecast/" }
        if !s.hasSuffix("/") { s += "/" }
        return URL(string: s)!
    }()

    static let appGroup = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String ?? ""

    /// Settings both the app and the widget can read.
    static var shared: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }

    /// A folder both the app and the widget can read (falls back to the app's own caches).
    static var sharedFolder: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    static let defaultResort = "purgatory"
}

struct Resort: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let region: String
    let state: String
    let lat: Double
    let lon: Double
    let tz: String
}

struct ForecastDay: Codable, Hashable {
    let date: String
    let snow: Double
    let fell: Double?
    /// Snow by first chair: 4 pm the day before to 9 am.
    let n: Double?
}

struct Measured: Codable, Hashable {
    let inches: Double?
}

/// One mountain in data/upcoming.json (the site's Upcoming Snow ranking).
struct ResortForecast: Codable, Hashable {
    let days: [ForecastDay]?
    let next7: Double?
    let tomorrowBy9: Double?
    let todayStr: String?
    let stale: Bool?
    let recent24: Measured?

    /// The forecast for the day after `todayStr`.
    var tomorrow: ForecastDay? {
        guard let today = todayStr else { return nil }
        return days?.first { $0.date > today }
    }
}

struct Upcoming: Codable {
    let generated: String
    let resorts: [String: ResortForecast]
}

/// Downloads the site's data, keeping the last good copy for when the phone is offline.
enum DataStore {
    static var bundledResorts: [Resort] {
        guard let url = Bundle.main.url(forResource: "resorts", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Resort].self, from: data)) ?? []
    }

    /// The mountain list: the site's current one when it can be fetched, else the last
    /// download, else the copy that shipped with the app.
    static func resorts() async -> [Resort] {
        if let list: [Resort] = await fetch("data/resorts.json"), !list.isEmpty { return list }
        if let list: [Resort] = cached("data/resorts.json"), !list.isEmpty { return list }
        return bundledResorts
    }

    static func upcoming() async -> Upcoming? {
        if let up: Upcoming = await fetch("data/upcoming.json") { return up }
        return cachedUpcoming()
    }

    static func cachedUpcoming() -> Upcoming? { cached("data/upcoming.json") }

    private static func cacheFile(_ path: String) -> URL {
        AppConfig.sharedFolder.appendingPathComponent(path.replacingOccurrences(of: "/", with: "_"))
    }

    private static func fetch<T: Decodable>(_ path: String) async -> T? {
        var req = URLRequest(url: AppConfig.siteURL.appendingPathComponent(path))
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let value = try? JSONDecoder().decode(T.self, from: data) else { return nil }
        try? data.write(to: cacheFile(path), options: .atomic)
        return value
    }

    private static func cached<T: Decodable>(_ path: String) -> T? {
        guard let data = try? Data(contentsOf: cacheFile(path)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

enum Format {
    /// Inches the way the site shows them: 0", 0.4", 7".
    static func inches(_ x: Double?) -> String {
        guard let x else { return "–" }
        if x < 0.05 { return "0\"" }
        if x < 1 { return String(format: "%.1f\"", x) }
        return "\(Int(x.rounded()))\""
    }

    /// "Tue" for a yyyy-MM-dd date.
    static func weekday(_ date: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        guard let d = f.date(from: date) else { return date }
        f.dateFormat = "EEE"
        return f.string(from: d)
    }

    /// The yyyy-MM-dd date of `date` in `zone`.
    static func dayString(_ date: Date, in zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// The yyyy-MM-dd date after `day`.
    static func nextDay(_ day: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: day) else { return day }
        return f.string(from: d.addingTimeInterval(86400))
    }
}
