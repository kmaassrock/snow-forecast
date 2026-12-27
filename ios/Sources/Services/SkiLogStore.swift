import Foundation
import Observation

/// Application Support/SnowForecast/ski-log.json, {"version": 1, "skiDays": [...]}, in backups. An unreadable file is set aside, never overwritten.
@MainActor @Observable final class SkiLogStore {
    private(set) var entries: [SkiDayEntry] = []         // newest first, one per date
    private(set) var damagedFile: URL?
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var canWrite = true
    private var file: URL { folder.appending(path: "ski-log.json", directoryHint: .notDirectory) }

    init(folder: URL = .applicationSupportDirectory.appending(path: "SnowForecast")) { self.folder = folder; load() }

    func entry(on day: DayKey) -> SkiDayEntry? { entries.first { $0.date == day } }
    func save(_ e: SkiDayEntry) { replace(with: [e] + entries.filter { $0.date != e.date }) }
    func remove(_ day: DayKey) { replace(with: entries.filter { $0.date != day }) }

    /// The web's Export format.
    func export() throws -> Data {
        struct File: Encodable { let skiDays: [SkiDayEntry] }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(File(skiDays: entries))
    }
    /// List and object forms. An imported day replaces this phone's entry for its date. Mountains this version doesn't know are kept
    /// (`known` changes nothing), so a log from a newer version survives the trip.
    func merge(_ file: Data, known: Set<String>) throws -> (imported: Int, new: Int) {
        guard let read = Self.read(file) else { throw ServiceError.badData }
        let incoming = Dictionary(read.good.map { ($0.date, $0) }, uniquingKeysWith: { _, last in last }), had = Set(entries.map(\.date))
        if !incoming.isEmpty { replace(with: Array(incoming.values) + entries.filter { incoming[$0.date] == nil }) }
        return (incoming.count, incoming.keys.filter { !had.contains($0) }.count)
    }

    // MARK: Disk

    private struct Line: Decodable {                             // one entry; nil when its date or mountain is missing
        let entry: SkiDayEntry?
        enum CodingKeys: CodingKey { case date, resortId, newSnow, quality }
        init(from d: Decoder) throws {
            guard let c = try? d.container(keyedBy: CodingKeys.self), let date = try? c.decode(String.self, forKey: .date), Self.isDay(date),
                  let id = try? c.decode(String.self, forKey: .resortId) else { entry = nil; return }
            let quality = (try? c.decode(Int.self, forKey: .quality)).flatMap { (1...3).contains($0) ? $0 : nil }
            entry = SkiDayEntry(date: date, resortId: id, newSnow: try? c.decode(Double.self, forKey: .newSnow), quality: quality)
        }
        private static func isDay(_ s: String) -> Bool {         // 2026-02-30 is not a day
            s.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil && WebMath.text(WebMath.date(s)) == s
        }
    }
    private struct Log: Decodable { let skiDays: [Line]? }
    private static func read(_ data: Data) -> (good: [SkiDayEntry], bad: Int)? {
        guard let lines = (try? JSONDecoder().decode([Line].self, from: data)) ?? (try? JSONDecoder().decode(Log.self, from: data)).map({ $0.skiDays ?? [] }) else { return nil }
        let good = lines.compactMap(\.entry)
        return (good, lines.count - good.count)
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: file.path) else { canWrite = true; return }
        guard let data = try? Data(contentsOf: file) else { canWrite = false; return }              // locked phone or disk trouble: not proof of damage
        canWrite = true
        let read = Self.read(data)
        entries = Self.sorted(read?.good ?? [])
        guard read == nil || read!.bad > 0 else { return }
        let stamp = Int(Date.now.timeIntervalSince1970), aside = folder.appending(path: "ski-log-damaged-\(stamp)-\(UUID().uuidString.prefix(4)).json")
        do { try FileManager.default.moveItem(at: file, to: aside); damagedFile = aside } catch { damagedFile = file; canWrite = false; return }
        if !entries.isEmpty { write() }
    }
    private func replace(with new: [SkiDayEntry]) {
        if !canWrite, damagedFile == nil {                       // it may be readable now; never write over days we haven't seen
            let before = Set(entries.map(\.date))
            load()
            let seen = Set(new.map(\.date)), removed = before.subtracting(seen)
            entries = Self.sorted(new + entries.filter { !seen.contains($0.date) && !removed.contains($0.date) })
        } else { entries = Self.sorted(new) }
        write()
    }
    private func write() {
        struct File: Encodable { let version = 1; let skiDays: [SkiDayEntry] }
        guard canWrite, let data = try? JSONEncoder().encode(File(skiDays: entries)) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
    private static func sorted(_ list: [SkiDayEntry]) -> [SkiDayEntry] {
        var seen = Set<DayKey>()
        return list.filter { seen.insert($0.date).inserted }.sorted { $0.date > $1.date }
    }
}
