import Foundation

/// "yyyy-MM-dd" in the mountain's zone. Compares correctly as a string; never convert to Date for ordering.
typealias DayKey = String
/// "yyyy-MM-ddTHH:00", mountain-local, exactly as Open-Meteo returns it.
typealias HourKey = String

enum Elevation: String, Codable, CaseIterable, Sendable, Hashable { case base, mid, summit }
enum PassID: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable, Hashable { case epic, ikon, indy }

struct Elevations: Codable, Hashable, Sendable {            // meters
    let base: Double, mid: Double, summit: Double
    subscript(_ e: Elevation) -> Double { switch e { case .base: base; case .mid: mid; case .summit: summit } }
}

struct Station: Codable, Hashable, Identifiable, Sendable {
    enum Source: String, Codable, Sendable { case snotel, cdec, asws, acis, eccc }
    let source: Source, id: String, name: String, lat: Double, lon: Double, elev: Double   // elev: meters
}

struct Resort: Codable, Hashable, Identifiable, Sendable {
    let id: String, name: String, region: String, state: String
    let lat: Double, lon: Double, base: [Double], tz: String        // base = [lat, lon] of the base area
    let website: String?, skimapIds: [Int]?
    let elevations: Elevations
    let stations: [Station], alts: [Station]?
    var timeZone: TimeZone { TimeZone(identifier: tz) ?? .gmt }
    /// Default first, then alternates, de-duplicated by id (core.js stationChoices).
    var stationChoices: [Station] { var seen = Set<String>(); return (stations + (alts ?? [])).filter { seen.insert($0.id).inserted } }
}

struct Cam: Codable, Hashable, Sendable {
    let name: String, img: String, live: String?, lapse: String?, lapseLabel: String?
}
struct NamedLink: Codable, Hashable, Sendable { let name: String, url: String }
struct PassInfo: Codable, Hashable, Sendable { let key: PassID, name: String, resorts: [String] }
struct StateName: Codable, Hashable, Identifiable, Sendable { let code: String, name: String; var id: String { code } }

struct AlertRule: Codable, Hashable, Identifiable, Sendable {
    var resortID: String, resortName: String, inches: Int, byFirstChair: Bool
    var id: String { resortID }
}
extension AlertRule {                                       // rules saved by the old app may lack fields
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(resortID: try c.decode(String.self, forKey: .resortID), resortName: try c.decode(String.self, forKey: .resortName),
                  inches: min(36, max(1, try c.decodeIfPresent(Int.self, forKey: .inches) ?? 6)), byFirstChair: try c.decodeIfPresent(Bool.self, forKey: .byFirstChair) ?? false)
    }
}
struct SkiDayEntry: Codable, Hashable, Identifiable, Sendable {   // same JSON as the web Export file
    var date: DayKey, resortId: String, newSnow: Double?, quality: Int?
    var id: DayKey { date }
}
struct DriveTimes: Codable, Hashable, Sendable {
    var lat: Double, lon: Double, label: String?, accuracy: Double?, at: Date, times: [String: Double]   // seconds
}

/// Everything the sync script takes from the web app's JS tables.
struct Catalog: Sendable {
    let resorts: [Resort]
    let byID: [String: Resort]
    let states: [StateName]                               // in the web's display order
    let cams: [String: [Cam]], camPages: [String: String], reportLinks: [String: String]
    let passes: [PassID: PassInfo]
    let roadSites: [String: [NamedLink]], cottonwoods: Set<String>
    let alertTopicPrefix: String, alertTiers: [Int], weekendRegions: [String]
    static let defaultResortID = "purgatory"
    func passes(for resortID: String) -> [PassID] { PassID.allCases.filter { passes[$0]?.resorts.contains(resortID) == true } }
}

struct MeasuredSnow: Codable, Hashable, Sendable { var inches: Double?, source: String?, est: Bool? }
struct OvernightSnow: Codable, Hashable, Sendable { var inches: Double, start: HourKey, done: Bool?, asOf: HourKey, source: String? }

struct UpcomingDay: Codable, Hashable, Identifiable, Sendable {
    let date: DayKey, snow: Double
    let q: String?          // snow type class: t-wet | t-med | t-light | t-dry
    let fell: Double?       // today only
    let n: Double?          // by 9 am
    let l: Double?          // 9 am to 4 pm
    let g: Double?          // strongest lift-hours gust, mph
    var id: DayKey { date }
}
struct HourStrip: Codable, Hashable, Sendable { let from: HourKey, snow: [Double] }
struct ResortUpcoming: Codable, Hashable, Sendable {
    var recent24: MeasuredSnow?, recent48: MeasuredSnow?, recent7: MeasuredSnow?
    var overnight: OvernightSnow?, season: MeasuredSnow?, depth: MeasuredSnow?, pctNormal: Double?
    var days: [UpcomingDay]?, next7: Double?, next24: Double?, tomorrowBy9: Double?
    var todayStr: DayKey?, stale: Bool?, hrs: HourStrip?
}
struct StationSnow: Codable, Hashable, Sendable {
    let g24: Double?, g48: Double?, g7: Double?, night: OvernightSnow?, season: Double?, depth: Double?, pctNormal: Double?
}
struct UpcomingFeed: Codable, Sendable { let generated: String; var resorts: [String: ResortUpcoming]; let stations: [String: StationSnow]? }
