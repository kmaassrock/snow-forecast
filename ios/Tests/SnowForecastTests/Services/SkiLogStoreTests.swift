import XCTest

@MainActor final class SkiLogStoreTests: XCTestCase {
    private func entry(_ date: DayKey, _ id: String = "vail", _ snow: Double? = 4.5, _ q: Int? = 2) -> SkiDayEntry { SkiDayEntry(date: date, resortId: id, newSnow: snow, quality: q) }
    private func files(_ folder: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    func testSaveReplaceRemoveAndReload() throws {
        let folder = scratchFolder(), a = SkiLogStore(folder: folder)
        a.save(entry("2026-12-20")); a.save(entry("2026-12-23", "alta")); a.save(entry("2026-12-20", "taos", nil, nil))
        XCTAssertEqual(a.entries, [entry("2026-12-23", "alta"), entry("2026-12-20", "taos", nil, nil)])
        XCTAssertEqual(SkiLogStore(folder: folder).entries, a.entries)
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "ski-log.json"))) as? [String: Any]
        XCTAssertEqual(raw?["version"] as? Int, 1); XCTAssertEqual((raw?["skiDays"] as? [Any])?.count, 2)
        a.remove("2026-12-23")
        XCTAssertEqual(SkiLogStore(folder: folder).entries.map(\.date), ["2026-12-20"]); XCTAssertNil(a.damagedFile)
    }
    func testUndoPutsTheReplacedEntryBack() {
        let log = SkiLogStore(folder: scratchFolder()), before = entry("2026-12-23", "alta", 7, 3)
        log.save(before); log.save(entry("2026-12-23", "vail")); log.save(before)
        XCTAssertEqual(log.entries, [before])
    }
    func testImportsBothForms() throws {
        let list = #"[{"date":"2026-01-02","resortId":"vail","newSnow":3,"quality":2}]"#
        for text in [list, #"{"skiDays":\#(list)}"#] {
            let log = SkiLogStore(folder: scratchFolder()), r = try log.merge(Data(text.utf8), known: ["vail"])
            XCTAssertEqual(r.imported, 1); XCTAssertEqual(r.new, 1); XCTAssertEqual(log.entries, [entry("2026-01-02", "vail", 3, 2)])
        }
        XCTAssertThrowsError(try SkiLogStore(folder: scratchFolder()).merge(Data("not json".utf8), known: []))
        XCTAssertThrowsError(try SkiLogStore(folder: scratchFolder()).merge(Data("7".utf8), known: []))
    }
    func testBadEntriesAndUnknownResort() throws {
        let log = SkiLogStore(folder: scratchFolder())
        let text = #"[{"date":"1/2/2026","resortId":"vail"},{"date":"2026-02-30","resortId":"vail"},{"date":"2026-13-01","resortId":"vail"},{"resortId":"vail"},{"date":"2026-01-05"},{"date":"2026-01-06","resortId":7},null,3,"#
            + #"{"date":"2026-01-07","resortId":"closed-hill","newSnow":"lots","quality":9},{"date":"2026-01-08","resortId":"vail","newSnow":2.5,"quality":1.5,"extra":true}]"#
        let r = try log.merge(Data(text.utf8), known: ["vail"])
        XCTAssertEqual(r.imported, 2)
        XCTAssertEqual(log.entries, [entry("2026-01-08", "vail", 2.5, nil), entry("2026-01-07", "closed-hill", nil, nil)])
    }
    func testImportedDayWins() throws {
        let log = SkiLogStore(folder: scratchFolder())
        log.save(entry("2026-01-01", "alta")); log.save(entry("2026-01-02", "alta"))
        let r = try log.merge(Data(#"{"skiDays":[{"date":"2026-01-02","resortId":"vail","newSnow":4.5,"quality":2},{"date":"2026-01-03","resortId":"taos","newSnow":4.5,"quality":2}]}"#.utf8), known: [])
        XCTAssertEqual(r.imported, 2); XCTAssertEqual(r.new, 1)
        XCTAssertEqual(log.entries, [entry("2026-01-03", "taos"), entry("2026-01-02"), entry("2026-01-01", "alta")])
    }
    func testRoundTrip() throws {
        let a = SkiLogStore(folder: scratchFolder()), b = SkiLogStore(folder: scratchFolder())
        a.save(entry("2026-01-01", "alta", nil, nil)); a.save(entry("2026-01-02", "vail", 0.1, 3))
        XCTAssertEqual(try b.merge(a.export(), known: []).new, 2); XCTAssertEqual(a.entries, b.entries)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: a.export()) as? [String: Any])?.keys.sorted(), ["skiDays"])
    }
    func testDamagedFileIsSetAside() throws {
        let folder = scratchFolder(), bad = Data(#"{"version":1,"skiDays":[{"date":"2026-0"#.utf8)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try bad.write(to: folder.appending(path: "ski-log.json"))
        let log = SkiLogStore(folder: folder), aside = try XCTUnwrap(log.damagedFile)
        XCTAssertEqual(log.entries, []); XCTAssertEqual(try Data(contentsOf: aside), bad)
        XCTAssertEqual(try files(folder), [aside.lastPathComponent], "no empty log was written")
        log.save(entry("2026-01-01"))
        XCTAssertEqual(try Data(contentsOf: aside), bad); XCTAssertEqual(SkiLogStore(folder: folder).entries.count, 1)
    }
    func testOneBadLineKeepsTheRestAndTheOriginal() throws {
        let folder = scratchFolder(), text = Data(#"{"version":1,"skiDays":[{"date":"2026-01-01","resortId":"vail"},{"date":"nope","resortId":"vail"}]}"#.utf8)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text.write(to: folder.appending(path: "ski-log.json"))
        let log = SkiLogStore(folder: folder)
        XCTAssertEqual(log.entries.map(\.date), ["2026-01-01"]); XCTAssertEqual(try Data(contentsOf: XCTUnwrap(log.damagedFile)), text)
        let next = SkiLogStore(folder: folder)
        XCTAssertEqual(next.entries.count, 1); XCTAssertNil(next.damagedFile)
    }
}
