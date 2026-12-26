import Foundation

struct ModelCalibration: Codable, Hashable, Sendable { let ratio: Double?, r: Double?, maeMm: Double?, days: Int?, weight: Double? }
struct CalibrationCheck: Codable, Hashable, Sendable { let rawPctOfObserved: Double, calibratedPctOfObserved: Double }
struct ResortCalibration: Codable, Hashable, Sendable {
    let updated: String?, stations: [String], period: String?, borrowedFrom: String?
    var models: [String: ModelCalibration]; let check: CalibrationCheck?
}
struct CalibrationFeed: Codable, Sendable { let generated: String; let resorts: [String: ResortCalibration] }
/// JSON object keys are strings, so lead days stay String-keyed here ("1"..."15").
struct LeadBiasFeed: Codable, Sendable {
    struct Lead: Codable, Sendable { let snowyDays: Int?, snowyDates: Int?, ratio: Double? }
    let updated: String, logsSince: String?, priorDates: Double?
    let factors: [String: Double], measuredShare: [String: Double]?, leads: [String: Lead]?
}

struct SeasonsFeed: Codable, Sendable {
    struct Entry: Codable, Hashable, Sendable {
        let status: String                             // open | planned | estimate | tba | closed; a String, so a new word cannot break the file
        let opened: DayKey?, open: DayKey?, close: DayKey?, why: String? }
    let season: String, updated: String, resorts: [String: Entry]
}
struct ForecastTrendFeed: Decodable, Sendable {        // [madeDay, mm] pairs
    struct Log: Decodable, Sendable { let made: DayKey, mm: Double
        init(from d: Decoder) throws { var c = try d.unkeyedContainer(); made = try c.decode(String.self); mm = try c.decode(Double.self) } }
    let updated: String, stations: [String: [DayKey: [Log]]]
}
struct StormRecord: Codable, Hashable, Sendable { let from: DayKey, to: DayKey, measuredIn: Double, waterIn: Double, ratio: Double, ahead1In: Double?, ahead3In: Double? }
struct StormCheckFeed: Codable, Sendable { let updated: String, stations: [String: [StormRecord]] }        // newest first
struct ScoreboardFeed: Codable, Sendable {                                                                 // storms oldest first
    struct Lead: Codable, Hashable, Sendable { let scored: Int, snowyDays: Int, caught: Int, falseAlarms: Int }
    struct Station: Codable, Sendable { let from: DayKey, storms: [StormRecord], days: [String: Lead] }
    let updated: String, seasonStart: DayKey, since: DayKey, snowyMm: Double, caughtMm: Double, stations: [String: Station]
}
struct SeasonNormalsFeed: Codable, Sendable {
    struct Station: Codable, Sendable { let seasons: Int, first: Int?, last: Int?, avg: [Double?]?, p6: [Double]?, p12: [Double]? }   // avg: 274 days from Oct 1
    let generated: String, stations: [String: Station]
}
struct ResortReport: Codable, Hashable, Sendable {     // used only while fetchedAt is under 36 h old
    let new24: Double?, new48: Double?, new72: Double?, stormTotal: Double?, overnight: Double?, season: Double?, baseDepth: Double?, summitDepth: Double?
    let pctOpen: Double?, liftsOpen: Double?, depthSrc: String?, reportedAt: String?, source: String, fetchedAt: String
}
struct ReportsFeed: Codable, Sendable { let generated: String, resorts: [String: ResortReport] }

struct StationReport: Sendable {                                 // history.js buildReport
    struct Past: Hashable, Sendable { let date: DayKey, newSnow: Double, known: Bool }
    struct Depth: Hashable, Sendable { let at: Date, inches: Double; var isDaily = false }   // isDaily: one reading a day, not hourly
    let station: Station
    var past: [Past], h24: Double?, hourlyDepth: [Depth]?, asOf: Date?, depth: Double?, season: Double?, pctNormal: Double?, tempF: Double?
}
