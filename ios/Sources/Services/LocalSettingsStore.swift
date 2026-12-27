import SwiftUI
import Observation

enum Appearance: String, CaseIterable, Sendable { case system, light, dark
    var colorScheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

/// Keys are the web app's names (01 section 4.1), except `appearance`, which 02 names.
@MainActor @Observable final class LocalSettingsStore {
    @ObservationIgnored let standard: UserDefaults
    @ObservationIgnored let group: UserDefaults
    var favorites: [String] { didSet { standard.set(favorites, forKey: "favorites") } }              // an emptied list stays empty
    var recents: [String] { didSet { standard.set(recents, forKey: "recent") } }                     // newest first, max 5
    var compare: [String] { didSet { standard.set(compare, forKey: "compare") } }                    // 2 or 3 ids
    var stationPicks: [String: String] { didSet { standard.set(stationPicks, forKey: "stationPick") } }   // the default station is never stored
    var lastResortID: String { didSet { standard.set(lastResortID, forKey: "lastResort") } }         // lastResort and elevation: cold launch only
    var elevation: Elevation { didSet { standard.set(elevation.rawValue, forKey: "elevation") } }
    var section: ForecastSection { didSet { standard.set(section.rawValue, forKey: "tab") } }
    var appearance: Appearance { didSet { standard.set(appearance.rawValue, forKey: "appearance") } }
    var rangeKind: RangeKind { didSet { standard.set(rangeKind.rawValue, forKey: "rangeKind") } }
    var stormWindow: StormWindow { didSet { standard.set(stormWindow.rawValue, forKey: "stormWin") } }
    var radarOn: Bool { didSet { standard.set(radarOn, forKey: "radar") } }
    var liveTrailMap: Bool { didSet { standard.set(liveTrailMap ? "live" : "resort", forKey: "mapMode") } }
    var drive: DriveTimes? { didSet { standard.set(drive.flatMap { try? JSONEncoder().encode($0) }, forKey: "drive2") } }   // deleted after 30 days
    var alertRules: [AlertRule] { didSet { group.set(try? JSONEncoder().encode(alertRules), forKey: "alertRules") } }        // name and format kept from the old app

    init(standard: UserDefaults = .standard, group: UserDefaults = DataStore.group, known: Set<String>, now: Date = .now) {
        self.standard = standard; self.group = group
        func pick<T: RawRepresentable>(_ k: String, _ d: T) -> T where T.RawValue == String { standard.string(forKey: k).flatMap(T.init(rawValue:)) ?? d }
        func ids(_ k: String) -> [String]? { standard.stringArray(forKey: k)?.filter(known.contains) }
        func load<T: Decodable>(_ d: UserDefaults, _ k: String) -> T? { d.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        let favs = ids("favorites") ?? [Catalog.defaultResortID]
        favorites = favs
        recents = ids("recent") ?? []
        let first = favs.first ?? Catalog.defaultResortID, saved = ids("compare") ?? []
        compare = saved.count >= 2 ? Array(saved.prefix(3)) : [first, favs.dropFirst().first ?? (first == "wolf-creek" ? Catalog.defaultResortID : "wolf-creek")]
        stationPicks = standard.dictionary(forKey: "stationPick") as? [String: String] ?? [:]
        lastResortID = standard.string(forKey: "lastResort").flatMap { known.contains($0) ? $0 : nil } ?? Catalog.defaultResortID
        elevation = pick("elevation", .mid); section = pick("tab", .summary); appearance = pick("appearance", .system)
        rangeKind = pick("rangeKind", .snow); stormWindow = pick("stormWin", .next3)
        radarOn = standard.bool(forKey: "radar"); liveTrailMap = standard.string(forKey: "mapMode") == "live"
        drive = (load(standard, "drive2") as DriveTimes?).flatMap { now.timeIntervalSince($0.at) < 30 * 86_400 ? $0 : nil }
        alertRules = load(group, "alertRules") ?? []
    }
    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }
    func toggleFavorite(_ id: String) { if let i = favorites.firstIndex(of: id) { favorites.remove(at: i) } else { favorites.append(id) } }
    func noteRecent(_ id: String) { recents = Array(([id] + recents.filter { $0 != id }).prefix(5)) }
}
