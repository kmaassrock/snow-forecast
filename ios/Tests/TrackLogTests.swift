import XCTest

final class TrackLogTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/day.jsonl")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    private func fix(_ t: Double, lat: Double = 37.63, lon: Double = -107.81) -> TrackEvent {
        var e = TrackEvent(.gps, at: Date(timeIntervalSince1970: t))
        e.lat = lat
        e.lon = lon
        e.alt = 3000.5
        return e
    }

    func testReadsBackWhatWasWritten() throws {
        let events = [TrackEvent(.start, at: Date(timeIntervalSince1970: 100), text: "a \"quoted\"\nname"), fix(101)]
        let w = try TrackWriter(url: url)
        for e in events { try w.add(e) }
        try w.close()
        XCTAssertEqual(try TrackFile.read(url), events)
    }

    func testSavesEveryFewSeconds() throws {
        let w = try TrackWriter(url: url)
        let t0 = Date(timeIntervalSince1970: 1000)
        try w.add(fix(1000), now: t0)
        try w.add(fix(1001), now: t0 + 1)
        XCTAssertEqual(try TrackFile.read(url).count, 1)
        try w.add(fix(1005), now: t0 + TrackWriter.saveEvery)
        XCTAssertEqual(try TrackFile.read(url).count, 3)
    }

    func testCarriesOnAfterHalfALine() throws {
        let w = try TrackWriter(url: url)
        try w.add(fix(1))
        try w.close()
        let h = try FileHandle(forWritingTo: url)
        try h.seekToEnd()
        try h.write(contentsOf: Data("{\"t\":2,\"k\":\"gp".utf8))
        try h.close()

        let again = try TrackWriter(url: url)
        try again.add(fix(3))
        try again.close()
        XCTAssertEqual(try TrackFile.read(url).map(\.t), [1, 3])
    }

    func testSummaryFindsGaps() {
        var events = [TrackEvent(.start, at: Date(timeIntervalSince1970: 0))]
        events += (1...60).map { fix(Double($0)) }
        events.append(TrackEvent(.note, at: Date(timeIntervalSince1970: 180), text: TrackNote.reopened))
        events += (181...240).map { fix(Double($0)) }
        events.append(TrackEvent(.stop, at: Date(timeIntervalSince1970: 300)))
        let s = TrackSummary(events)
        XCTAssertEqual(s.duration, 300)
        XCTAssertEqual(s.points, 120)
        XCTAssertEqual(s.gaps, 2) // 60 to 181, and 240 to the end
        XCTAssertEqual(s.longestGap, 121)
        XCTAssertEqual(s.reopened, 1)
        XCTAssertFalse(s.hasPressure)
        XCTAssertNil(s.batteryUsed)
    }

    func testBatteryUse() {
        func level(_ x: Double) -> TrackEvent {
            var e = TrackEvent(.battery)
            e.level = x
            return e
        }
        XCTAssertEqual(TrackSummary([level(0.9), level(0.7)]).batteryUsed ?? 0, 0.2, accuracy: 0.001)
        XCTAssertNil(TrackSummary([level(0.5), level(0.8)]).batteryUsed)
    }

    func testEmptyRecording() {
        XCTAssertEqual(TrackSummary([]).duration, 0)
        XCTAssertNil(TrackSummary([]).start)
    }

    func testBadNumbersAreLeftOut() {
        XCTAssertNil(TrackEvent.round(.nan, 1))
        XCTAssertNil(TrackEvent.round(.infinity, 1))
        XCTAssertEqual(TrackEvent.round(1.26, 1), 1.3)
    }

    func testGPX() {
        let gpx = TrackFile.gpx([TrackEvent(.start), fix(0)])
        XCTAssertTrue(gpx.contains("<trkpt lat=\"37.63\" lon=\"-107.81\"><ele>3000.5</ele><time>1970-01-01T00:00:00Z</time></trkpt>"))
        XCTAssertEqual(XMLParser(data: Data(gpx.utf8)).parse(), true)
    }
}
