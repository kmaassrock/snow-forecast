import Foundation

/// One line of a recording. Short names because there are about two lines a second, all day.
/// A recording is a text file with one of these per line (JSON), so a crash or a dead
/// battery can only damage the last line.
struct TrackEvent: Codable, Equatable {
    enum Kind: String, Codable {
        case start, stop
        /// A GPS reading: lat to course below.
        case gps
        /// The pressure sensor: kpa, and rel (metres since the sensor started).
        case baro
        /// Battery level, 0 to 1, and whether Low Power Mode is on.
        case battery
        /// Something that can explain a gap: locked, background, reopened, low memory, …
        case note
    }

    /// Seconds since 1970, from the sensor reading when there is one.
    var t: Double
    var k: Kind
    var lat: Double?
    var lon: Double?
    /// GPS height above sea level and its accuracy, in metres.
    var alt: Double?
    var va: Double?
    /// Horizontal accuracy in metres.
    var ha: Double?
    /// Speed and its accuracy in metres a second. Missing when GPS couldn't tell.
    var s: Double?
    var sa: Double?
    var c: Double?
    var kpa: Double?
    var rel: Double?
    var level: Double?
    var low: Bool?
    var text: String?

    init(_ kind: Kind, at date: Date = .now, text: String? = nil) {
        t = Self.round(date.timeIntervalSince1970, 2) ?? 0
        k = kind
        self.text = text
    }

    /// JSON has no infinity or NaN, and the digits past `places` are noise that fills the phone.
    static func round(_ x: Double, _ places: Int) -> Double? {
        guard x.isFinite else { return nil }
        let m = pow(10, Double(places))
        return (x * m).rounded() / m
    }
}

/// Writes a recording to disk as it happens.
final class TrackWriter {
    let url: URL
    private let handle: FileHandle
    private let encoder = JSONEncoder()
    private var buffer = Data()
    private var lastSave = Date.distantPast
    /// The most a crash can lose.
    static let saveEvery: TimeInterval = 5

    /// Starts the file, or carries on with one that's already there.
    init(url: URL) throws {
        self.url = url
        let files = FileManager.default
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !files.fileExists(atPath: url.path) {
            // Readable while the phone is locked, once it has been unlocked since it was turned on.
            guard files.createFile(atPath: url.path, contents: nil,
                                   attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        handle = try FileHandle(forUpdating: url)
        let end = try handle.seekToEnd()
        // A crash can leave half a line. End it, so the next line isn't lost with it.
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            let last = try handle.read(upToCount: 1)
            if last != Data([0x0A]) { buffer.append(0x0A) }
        }
    }

    func add(_ event: TrackEvent, now: Date = .now) throws {
        buffer.append(try encoder.encode(event))
        buffer.append(0x0A)
        if now.timeIntervalSince(lastSave) >= Self.saveEvery { try save(now: now) }
    }

    /// Puts everything so far on disk. If that fails (a full phone), the lines are kept for next time.
    func save(now: Date = .now) throws {
        lastSave = now
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
        try handle.synchronize()
    }

    func close() throws {
        try save()
        try handle.close()
    }
}

enum TrackFile {
    /// Every readable line. Damaged ones are skipped.
    static func read(_ url: URL) throws -> [TrackEvent] {
        let decoder = JSONDecoder()
        return try Data(contentsOf: url).split(separator: 0x0A).compactMap {
            try? decoder.decode(TrackEvent.self, from: Data($0))
        }
    }

    /// The GPS track as GPX, which other ski and map apps can open.
    static func gpx(_ events: [TrackEvent]) -> String {
        let time = ISO8601DateFormatter()
        let points = events.compactMap { e -> String? in
            guard e.k == .gps, let lat = e.lat, let lon = e.lon else { return nil }
            let height = e.alt.map { "<ele>\($0)</ele>" } ?? ""
            return "<trkpt lat=\"\(lat)\" lon=\"\(lon)\">\(height)<time>\(time.string(from: Date(timeIntervalSince1970: e.t)))</time></trkpt>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Snow Forecast" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>
        \(points.joined(separator: "\n"))
        </trkseg></trk></gpx>

        """
    }
}

/// How well a recording went, so a gap can be seen without a computer.
struct TrackSummary: Equatable {
    /// GPS arrives about once a second, so this long without any is a gap.
    static let gapSeconds: Double = 15

    var start: Date?
    var end: Date?
    var points = 0
    var gaps = 0
    var longestGap: Double = 0
    var reopened = 0
    var hasPressure = false
    /// Share of the battery used, 0 to 1. Nil if the phone charged or didn't say.
    var batteryUsed: Double?

    var duration: TimeInterval { start.flatMap { s in end.map { $0.timeIntervalSince(s) } } ?? 0 }

    init(_ events: [TrackEvent]) {
        guard let first = events.map(\.t).min(), let last = events.map(\.t).max() else { return }
        start = Date(timeIntervalSince1970: first)
        end = Date(timeIntervalSince1970: last)
        // From start to first fix and from last fix to the end count too.
        let fixes = events.filter { $0.k == .gps }.map(\.t).sorted()
        points = fixes.count
        for (a, b) in zip([first] + fixes, fixes + [last]) where b - a > Self.gapSeconds {
            gaps += 1
            longestGap = max(longestGap, b - a)
        }
        reopened = events.filter { $0.k == .note && $0.text == TrackNote.reopened }.count
        hasPressure = events.contains { $0.k == .baro }
        let levels = events.filter { $0.k == .battery }.compactMap(\.level)
        if let a = levels.first, let b = levels.last, levels.count > 1, b <= a { batteryUsed = a - b }
    }
}

enum TrackNote {
    static let reopened = "reopened"
}
