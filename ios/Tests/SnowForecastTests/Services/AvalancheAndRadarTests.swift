import UIKit
import XCTest

final class AvalancheAndRadarTests: XCTestCase {
    private func zone(_ name: String, _ type: String, _ coordinates: Any, level: Any = 3) -> [String: Any] {
        ["geometry": ["type": type, "coordinates": coordinates], "properties": ["name": name, "center": "C", "danger_level": level, "off_season": false, "color": "#f7941e", "travel_advice": "<p>Careful</p>", "link": "https://example.com/z"]]
    }
    private func square(_ x: Double, _ y: Double, _ side: Double) -> [[Double]] { [[x, y], [x + side, y], [x + side, y + side], [x, y + side], [x, y]] }
    private func pick(_ features: [[String: Any]], _ lat: Double, _ lon: Double) throws -> AvalancheZone? { AvalancheClient.pick(try AvalancheClient.zones(json(["features": features])), lat: lat, lon: lon) }

    func testWhichZone() throws {
        let zones = [zone("ring", "Polygon", [square(-110, 40, 4), square(-109, 41, 2)]), zone("two", "MultiPolygon", [[square(-100, 40, 1)], [square(-90, 40, 1)]])]
        XCTAssertEqual(try pick(zones, 40.5, -109.5)?.name, "ring")
        XCTAssertEqual(try pick(zones, 40.5, -89.5)?.name, "two")
        XCTAssertNil(try pick(zones, 42, -108), "in the hole, a degree from any corner")
        XCTAssertEqual(try pick(zones, 41.1, -108.9)?.name, "ring", "in the hole but next to its corner")
        XCTAssertEqual(try pick(zones, 39.8, -110.2)?.name, "ring", "0.28° from a corner")
        XCTAssertNil(try pick(zones, 39.78, -110.21), "0.304° away")
        XCTAssertNil(try pick(zones, 10, -10)); XCTAssertNil(try pick([], 40, -110))
    }
    func testHoleBelongsToAnotherZone() throws {
        let zones = [zone("ring", "Polygon", [square(-110, 40, 4), square(-109, 41, 2)]), zone("inner", "Polygon", [square(-109, 41, 2)])]
        XCTAssertEqual(try pick(zones, 42, -108)?.name, "inner")
    }
    func testLevelsAndBadZones() throws {
        let at = square(-110, 40, 1)
        let none = try XCTUnwrap(pick([zone("a", "Polygon", [at], level: -1)], 40.5, -109.5))
        XCTAssertEqual(none.level, -1); XCTAssertEqual(none.colorHex, "#f7941e"); XCTAssertEqual(none.link?.absoluteString, "https://example.com/z")
        XCTAssertEqual(try pick([zone("a", "Polygon", [at], level: 4)], 40.5, -109.5)?.level, 4)
        let empty: [String: Any] = ["geometry": NSNull(), "properties": ["name": "no shape", "danger_level": 5]]
        var odd = zone("odd", "Polygon", [at]); odd["properties"] = ["name": "odd", "center": "C", "danger_level": 2, "color": "url(x)", "link": "javascript:alert(1)"] as [String: Any]
        let got = try XCTUnwrap(pick([empty, zone("points", "Point", [1, 2]), odd], 40.5, -109.5))
        XCTAssertEqual(got.name, "odd"); XCTAssertNil(got.colorHex); XCTAssertNil(got.advice); XCTAssertEqual(got.link?.absoluteString, "https://avalanche.org/")
        XCTAssertThrowsError(try AvalancheClient.zones(Data("<html>".utf8)))
    }
    func testLayerIsSharedForAnHour() async throws {
        let body = json(["features": [zone("a", "Polygon", [square(-180, -80, 360)])]]), http = MockHTTP { _, _ in .init(body: body) }, client = AvalancheClient(http: http)
        for id in ["vail", "alta"] { let z = try await client.zone(try resort(id)); XCTAssertEqual(z?.level, 3) }
        let asked = await http.asked.count
        XCTAssertEqual(asked, 1)
    }

    // MARK: Advice from strangers

    private func words(_ html: String) -> String { SafeHTML.text(html).map { String($0.characters) } ?? "nil" }
    func testAdviceText() {
        XCTAssertEqual(words("<p>One  two\n three</p><p>Four</p>"), "One two three\n\nFour")
        XCTAssertEqual(words("<ul><li>First</li><li> Second</li></ul>After"), "• First\n• Second\nAfter")
        XCTAssertEqual(words("a<br>b<br/>c &amp; d &#176; &#x2019; &nbsp;&bogus; 5 < 6"), "a\nb\nc & d ° ’ &bogus; 5 < 6")
        XCTAssertEqual(words("Slopes over 30&deg; are <b>dangerous</b>."), "Slopes over 30° are dangerous.")
        XCTAssertEqual(words("<script>alert('x</p>')</script><style>p{}</style><!-- <b>no</b> -->ok<img src=x onerror=\"a>b\">!"), "ok!")
        XCTAssertEqual(words("plain"), "plain"); XCTAssertEqual(words("  <p> </p> "), "nil"); XCTAssertEqual(words("cut <a href="), "cut")
    }
    func testAdviceStylesAndLinks() throws {
        let t = try XCTUnwrap(SafeHTML.text(#"<strong>Bold</strong> <em>lean</em> <a href="https://a.example/x?a=1&amp;b=2">good</a> <a href="javascript:alert(1)">bad</a> <a HREF='http://b.example'>plain</a> <a href="file:///etc">file</a>"#))
        func run(_ s: String) throws -> AttributedString { AttributedString(t[try XCTUnwrap(t.range(of: s))]) }
        XCTAssertEqual(try run("Bold").inlinePresentationIntent, .stronglyEmphasized); XCTAssertEqual(try run("lean").inlinePresentationIntent, .emphasized)
        XCTAssertEqual(try run("good").link?.absoluteString, "https://a.example/x?a=1&b=2"); XCTAssertEqual(try run("plain").link?.absoluteString, "http://b.example")
        XCTAssertNil(try run("bad").link); XCTAssertNil(try run("file").link); XCTAssertNil(try run("Bold").link)
    }

    // MARK: Radar

    func testTileParents() {
        for (z, x, y, parent, crop) in [(7, 26, 48, (7, 26, 48), CGRect(x: 0, y: 0, width: 256, height: 256)), (8, 53, 97, (7, 26, 48), CGRect(x: 128, y: 128, width: 128, height: 128)),
                                        (9, 107, 194, (7, 26, 48), CGRect(x: 192, y: 128, width: 64, height: 64)), (10, 215, 391, (7, 26, 48), CGRect(x: 224, y: 224, width: 32, height: 32))] {
            let s = RadarTiles.source(z: z, x: x, y: y)
            XCTAssertEqual([s.z, s.x, s.y], [parent.0, parent.1, parent.2], "zoom \(z)"); XCTAssertEqual(s.crop, crop, "zoom \(z)")
        }
    }
    func testFrames() async throws {
        XCTAssertEqual(RadarTiles.pick(Array(0..<13)), [0, 3, 6, 9, 12]); XCTAssertEqual(RadarTiles.pick(["only"]), ["only"])
        let body = json(["host": "https://tiles.example", "radar": ["past": (0..<13).map { ["time": 1000 + 600 * $0, "path": "/v2/radar/\($0)"] as [String: Any] }]] as [String: Any])
        let http = MockHTTP { _, _ in .init(body: body) }, client = RainViewerClient(http: http), now = Date(timeIntervalSince1970: 9000)
        let frames = try await client.frames(now: now)
        XCTAssertEqual(frames.map(\.time.timeIntervalSince1970), [1000, 2800, 4600, 6400, 8200])
        XCTAssertEqual(frames.last?.urlTemplate, "https://tiles.example/v2/radar/12/256/{z}/{x}/{y}/2/1_1.png")
        _ = try await client.frames(now: now.addingTimeInterval(599))
        var asked = await http.asked.count
        XCTAssertEqual(asked, 1)
        _ = try await client.frames(now: now.addingTimeInterval(600))
        asked = await http.asked.count
        XCTAssertEqual(asked, 2)
    }
    func testTilesUnderWayAreShared() async throws {
        let count = Counter(), url = URL(string: "https://tiles.example/shared/7/26/48.png")!
        StubProtocol.on("/shared/7/26/48") { _ in count.next(); Thread.sleep(forTimeInterval: 0.1); return .init(body: Data([1, 2, 3])) }
        let loader = RadarTileLoader(session: StubProtocol.session)
        try await withThrowingTaskGroup(of: Data.self) { g in
            for _ in 0..<16 { g.addTask { try await loader.data(url) } }
            for try await d in g { XCTAssertEqual(d, Data([1, 2, 3])) }
        }
        XCTAssertEqual(count.value, 1)
    }
    func testFixtureTileIsAPicture() async throws {
        let frames = try await Services.fixture("powder").radar.frames(now: .now)
        XCTAssertEqual(frames.count, 5)
        let data = try await RadarTileLoader().data(try XCTUnwrap(URL(string: frames[0].urlTemplate)))
        XCTAssertEqual(UIImage(data: data)?.cgImage?.width, 256)
    }
}
