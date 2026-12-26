import XCTest

/// Every answer in logic-nws.json, which the web app's own nws.js wrote.
final class NWSGoldenTests: XCTestCase {
    private func golden() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "logic-nws", withExtension: "json", subdirectory: "Golden"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    private func plain(_ blocks: [ForecastDiscussion.Block]) -> [[String: Any]] {
        blocks.map { switch $0 { case .paragraph(let t): ["p": t]; case .heading(let t): ["head": t]; case .preformatted(let t): ["pre": t]; case .list(let l): ["ul": l] } }
    }
    private func same(_ a: Any, _ b: Any?, _ what: String) { XCTAssertEqual(a as? NSObject, b as? NSObject, what) }

    func testDiscussions() throws {
        let cases = try XCTUnwrap(golden()["afd"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 3)
        for c in cases {
            let name = c["name"] as! String, got = AFDParser.parse(c["text"] as! String), want = try XCTUnwrap(c["expect"] as? [String: Any])
            same(["office": got.office, "officeLine": got.officeLine, "issuedLine": got.issuedLine, "watches": got.watches as Any? ?? NSNull(),
                  "sections": got.sections.map { ["key": $0.key, "title": $0.title, "sub": $0.sub, "issued": $0.issued, "blocks": plain($0.blocks)] as [String: Any] }] as NSDictionary, want, name)
            XCTAssertEqual(AFDParser.headline(got.sections), c["headline"] as? String, name)
        }
    }

    func testAlertsAndWhen() throws {
        let all = try golden(), a = try XCTUnwrap(all["alerts"] as? [String: Any]), now = try time(try XCTUnwrap(all["now"] as? String))
        let want = try XCTUnwrap(a["expect"] as? [[String: Any]]), got = try NWSAlerts.pick(json(a["input"]!), now: now), denver = try XCTUnwrap(TimeZone(identifier: "America/Denver"))
        XCTAssertEqual(got.map(\.id), want.map { $0["id"] as? String })
        for (g, w) in zip(got, want) {
            let kind: [WeatherAlert.Kind: String] = [.warning: "warning", .watch: "watch", .advisory: "advisory", .statement: "statement"]
            XCTAssertEqual([g.event, kind[g.kind]!, g.severity, g.headline, g.description, g.instruction, g.sender, g.web],
                           ["event", "kind", "severity", "headline", "description", "instruction", "sender", "web"].map { w[$0] as? String }, g.id)
            XCTAssertEqual(g.onset, ISOTime.date(w["onset"] as? String)); XCTAssertEqual(g.ends, ISOTime.date(w["ends"] as? String))
            XCTAssertEqual(NWSAlerts.when(g, denver, now: now), w["when"] as? String, g.id)
        }
    }

    func testParagraphs() throws {
        let cases = try XCTUnwrap(golden()["paragraphs"] as? [[Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 4)
        for c in cases {
            let got = NWSAlerts.paragraphs(c[0] as! String, limit: c[1] as! Int).map { p in p.label.map { ["k": $0, "t": p.text] } ?? ["t": p.text] }
            XCTAssertEqual(got, c[2] as? [[String: String]])
        }
    }

    func testLinks() throws {
        let cases = try XCTUnwrap(golden()["links"] as? [[Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 4)
        for c in cases { XCTAssertEqual(NWSAlerts.link(c[0] as! String, lat: c[1] as? Double, lon: c[2] as? Double)?.absoluteString ?? "", c[3] as? String) }
    }

    // Not in the golden file.

    func testWhenFarAwayAndOpenEnded() throws {
        let now = try time("2026-12-23T19:00:00Z"), denver = try XCTUnwrap(TimeZone(identifier: "America/Denver"))
        func alert(_ onset: String?, _ ends: String?) -> WeatherAlert {
            WeatherAlert(id: "x", event: "x", kind: .warning, severity: "", onset: ISOTime.date(onset), ends: ISOTime.date(ends), headline: "", description: "", instruction: "", sender: "", web: "")
        }
        XCTAssertEqual(NWSAlerts.when(alert("2026-12-23T21:30:00-07:00", nil), denver, now: now), "from 9:30 PM today")
        XCTAssertEqual(NWSAlerts.when(alert(nil, "2027-01-02T05:00:00-07:00"), denver, now: now), "until Jan 2 5 AM")
    }

    func testClientKeepsAlertsInMemoryOnlyAndSharesOffice() async throws {
        let folder = scratchFolder(), defaults = try scratchDefaults(), vail = try resort("vail"), now = try time("2026-12-23T19:00:00Z"), text = try XCTUnwrap((golden()["afd"] as? [[String: Any]])?[0]["text"] as? String)
        let http = MockHTTP { url, _ in
            let path = url.path()
            if path.hasPrefix("/points") { return .init(body: json(["properties": ["cwa": "BOU"]])) }
            if path.hasPrefix("/products/types") { return .init(body: json(["@graph": [["id": "p1", "issuanceTime": "2026-12-23T18:11:00Z"]]])) }
            if path.hasPrefix("/products/p1") { return .init(body: json(["productText": text, "issuanceTime": "2026-12-23T18:11:00+00:00"])) }
            return .init(body: json(["features": [["properties": ["id": "w", "event": "Winter Storm Warning", "status": "Actual", "ends": "2026-12-23T19:05:00Z"]]]]))
        }
        let client = NWSClient(http: http, defaults: defaults, folder: folder)
        let first = try await client.alerts(vail, now: now), later = try await client.alerts(vail, now: now.addingTimeInterval(360))
        XCTAssertEqual(first.map(\.id), ["w"]); XCTAssertEqual(later, [], "ended while in memory")
        let d = try await client.discussion(vail, now: now)
        XCTAssertEqual(d.office, "Sample Town"); XCTAssertEqual(d.cwa, "BOU"); XCTAssertFalse(d.isStale); XCTAssertEqual(d.issued, try time("2026-12-23T18:11:00Z"))
        _ = try await client.discussion(vail, now: now.addingTimeInterval(1700))
        let asked = await http.asked.count
        XCTAssertEqual(asked, 4, "one alert request, one office, one list, one product")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(files, ["nws-afd.json"])
        XCTAssertFalse(try String(contentsOf: folder.appending(path: "nws-afd.json"), encoding: .utf8).contains("Winter Storm Warning\""))

        let down = NWSClient(http: MockHTTP { _, _ in .init(error: .timeout) }, defaults: defaults, folder: folder)     // next launch, service down
        let old = try await down.discussion(vail, now: now.addingTimeInterval(7200))
        XCTAssertTrue(old.isStale); XCTAssertEqual(old.sections, d.sections)
        do { _ = try await down.alerts(vail, now: now); XCTFail("alerts must not come from disk") } catch { XCTAssertEqual(error as? ServiceError, .timeout) }
    }

    func testNoOffice() async throws {
        let http = MockHTTP { _, _ in .init(error: .http(404)) }, client = NWSClient(http: http, defaults: try scratchDefaults(), folder: scratchFolder())
        for id in ["vail", "vail", "whistler"] {
            do { _ = try await client.discussion(try resort(id), now: .now); XCTFail(id) } catch { XCTAssertEqual(error as? ServiceError, .noOffice) }
        }
        let alerts = try await client.alerts(try resort("whistler"), now: .now), asked = await http.asked.count
        XCTAssertEqual(alerts, []); XCTAssertEqual(asked, 1)
    }
}
