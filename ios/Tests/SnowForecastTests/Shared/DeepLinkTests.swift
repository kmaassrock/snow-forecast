import XCTest

final class DeepLinkTests: XCTestCase {
    private let catalog = BundledDataLoader.catalog
    private func parse(_ s: String, line: UInt = #line) throws -> DeepLink? { DeepLink.parse(try XCTUnwrap(URL(string: s), s, line: line), catalog: catalog) }
    private func hash(_ s: String) -> DeepLink? { DeepLink.parse(hash: s, catalog: catalog) }
    private var site: String { AppConfig.siteURL.absoluteString }

    // MARK: App scheme

    func testResort() throws {
        XCTAssertEqual(try parse("snowforecast://resort/vail"), .resort(id: "vail", section: nil, day: nil))
        XCTAssertEqual(try parse("snowforecast://resort/vail/"), .resort(id: "vail", section: nil, day: nil))
        XCTAssertEqual(try parse("SnowForecast://Resort/Vail"), .resort(id: "vail", section: nil, day: nil))
        XCTAssertEqual(try parse("snowforecast://resort/wolf-creek?section=daily&day=2026-12-26"), .resort(id: "wolf-creek", section: .daily, day: "2026-12-26"))
        for s in ForecastSection.allCases { XCTAssertEqual(try parse("snowforecast://resort/vail?section=\(s.rawValue)"), .resort(id: "vail", section: s, day: nil)) }
    }
    func testBadPartsOfAResortLinkAreDropped() throws {
        XCTAssertEqual(try parse("snowforecast://resort/vail?section=nope&day=soon"), .resort(id: "vail", section: nil, day: nil))
        for day in ["2026-13-01", "2026-02-30", "2026-1-2", "2026-12-26T07:00", ""] {
            XCTAssertEqual(try parse("snowforecast://resort/vail?day=\(day)"), .resort(id: "vail", section: nil, day: nil), day)
        }
        XCTAssertEqual(try parse("snowforecast://resort/vail?day=2028-02-29"), .resort(id: "vail", section: nil, day: "2028-02-29"))
    }
    func testUnknownLinksAreIgnored() throws {
        for s in ["snowforecast://resort/atlantis", "snowforecast://resort", "snowforecast://resort/", "snowforecast://nope", "snowforecast://", "mailto:a@example.com",
                  "https://example.com/#vail", "https://example.com/snow-forecast/#vail"] { XCTAssertNil(try parse(s), s) }
    }
    func testBrowse() throws {
        XCTAssertEqual(try parse("snowforecast://browse?pass=ikon&region=CO"), .rankings(pass: .ikon, region: "CO"))
        XCTAssertEqual(try parse("snowforecast://browse?pass=EPIC"), .rankings(pass: .epic, region: nil))
        XCTAssertEqual(try parse("snowforecast://browse?region=ut"), .rankings(pass: nil, region: "UT"))
        XCTAssertEqual(try parse("snowforecast://browse?pass=gold&region=UT"), .rankings(pass: nil, region: "UT"))
        XCTAssertNil(try parse("snowforecast://browse?pass=gold&region=ZZ"))
        XCTAssertNil(try parse("snowforecast://browse"))
    }
    func testSharedListFromTheAppScheme() throws {
        XCTAssertEqual(try parse("snowforecast://favs?ids=vail,atlantis,wolf-creek,vail"), .route(.sharedList(["vail", "wolf-creek"])))
        XCTAssertNil(try parse("snowforecast://favs?ids=atlantis,"))
        XCTAssertNil(try parse("snowforecast://favs?ids="))
        XCTAssertNil(try parse("snowforecast://favs"))
    }
    func testTabsAndScreens() throws {
        for tab in AppTab.allCases { XCTAssertEqual(try parse("snowforecast://\(tab.rawValue)"), .tab(tab)) }
        XCTAssertEqual(try parse("snowforecast://compare"), .route(.compare))
        XCTAssertEqual(try parse("snowforecast://scoreboard"), .route(.scoreboard(region: nil)))
        XCTAssertEqual(try parse("snowforecast://scoreboard?region=co"), .route(.scoreboard(region: "CO")))
        XCTAssertEqual(try parse("snowforecast://scoreboard?region=zz"), .route(.scoreboard(region: nil)))
    }

    // MARK: Web links

    func testWebHashes() throws {
        let expected: [String: DeepLink] = [
            "vail": .resort(id: "vail", section: nil, day: nil), "favorites": .tab(.favorites), "upcoming": .tab(.upcoming), "alerts": .tab(.alerts), "compare": .route(.compare),
            "pass=ikon": .rankings(pass: .ikon, region: nil), "region=CO": .rankings(pass: nil, region: "CO"), "pass=ikon&region=CO": .rankings(pass: .ikon, region: "CO"),
            "region=co&pass=EPIC": .rankings(pass: .epic, region: "CO"), "favs=purgatory,wolf-creek": .route(.sharedList(["purgatory", "wolf-creek"])),
        ]
        for (h, link) in expected {
            XCTAssertEqual(hash(h), link, h); XCTAssertEqual(hash("#" + h), link, h); XCTAssertEqual(hash("  #\(h)\n"), link, h)
            XCTAssertEqual(try parse(site + "#" + h), link, h)
            XCTAssertEqual(try parse(site + "index.html#" + h), link, h)
        }
    }
    func testWebAddressWithoutAHashIsTheDefaultMountain() throws {
        let home = DeepLink.resort(id: Catalog.defaultResortID, section: nil, day: nil)
        XCTAssertEqual(try parse(site), home)
        XCTAssertEqual(try parse(String(site.dropLast())), home)
    }
    func testOtherPagesOfTheSite() throws {
        XCTAssertEqual(try parse(site + "scoreboard.html"), .route(.scoreboard(region: nil)))
        XCTAssertEqual(try parse(site + "scoreboard.html#co"), .route(.scoreboard(region: "CO")))
        XCTAssertNil(try parse(site + "privacy.html#vail"))
    }
    func testUnknownHashes() {
        for h in ["", "#", "atlantis", "pass=gold", "region=ZZ", "favs=", "favs=atlantis", "pass=", "vail=1"] { XCTAssertNil(hash(h), h) }
    }
    func testEscapedAndMessyLists() {
        XCTAssertEqual(hash("favs=vail%2Cwolf-creek"), .route(.sharedList(["vail", "wolf-creek"])))
        XCTAssertEqual(hash("favs=+VAIL+,%20purgatory"), .route(.sharedList(["vail", "purgatory"])))
        XCTAssertEqual(hash("pass=ikon&favs=vail"), .route(.sharedList(["vail"])))       // favs wins, as in parseRoute
        XCTAssertEqual(hash("wolf%2Dcreek"), .resort(id: "wolf-creek", section: nil, day: nil))
    }
    func testSharedListStopsAtTwentyKnownMountains() {
        let ids = catalog.resorts.prefix(25).map(\.id), messy = ids.flatMap { ["atlantis", $0, $0] }.joined(separator: ",")
        XCTAssertEqual(ids.count, 25)
        XCTAssertEqual(hash("favs=" + messy), .route(.sharedList(Array(ids.prefix(20)))))
        XCTAssertEqual(DeepLink.parse(URL(string: "snowforecast://favs?ids=" + messy)!, catalog: catalog), .route(.sharedList(Array(ids.prefix(20)))))
    }

    // MARK: Out

    func testWebURLs() {
        XCTAssertEqual(DeepLink.resort(id: "vail", section: .daily, day: "2026-12-26").webURL().absoluteString, site + "#vail")
        XCTAssertEqual(DeepLink.resort(id: Catalog.defaultResortID, section: nil, day: nil).webURL().absoluteString, site)
        XCTAssertEqual(DeepLink.rankings(pass: .ikon, region: "CO").webURL().absoluteString, site + "#pass=ikon&region=CO")
        XCTAssertEqual(DeepLink.rankings(pass: nil, region: "CO").webURL().absoluteString, site + "#region=CO")
        XCTAssertEqual(DeepLink.rankings(pass: nil, region: nil).webURL().absoluteString, site + "#upcoming")
        XCTAssertEqual(DeepLink.route(.sharedList(["vail", "wolf-creek"])).webURL().absoluteString, site + "#favs=vail,wolf-creek")
        XCTAssertEqual(DeepLink.route(.compare).webURL().absoluteString, site + "#compare")
        XCTAssertEqual(DeepLink.route(.ntfyChannels).webURL().absoluteString, site + "#alerts")
        XCTAssertEqual(DeepLink.route(.scoreboard(region: "CO")).webURL().absoluteString, site + "scoreboard.html#CO")
        XCTAssertEqual(DeepLink.tab(.nearby).webURL().absoluteString, site)
        XCTAssertEqual(DeepLink.route(.sharedList(catalog.resorts.prefix(25).map(\.id))).webURL().absoluteString.split(separator: ",").count, 20)
    }
    func testRoundTrips() {
        var links: [DeepLink] = [.tab(.favorites), .tab(.upcoming), .tab(.alerts), .route(.compare), .route(.scoreboard(region: nil)), .route(.scoreboard(region: "UT")),
                                 .route(.sharedList(["vail", "purgatory"])), .rankings(pass: .indy, region: nil), .rankings(pass: nil, region: "BC"), .rankings(pass: .epic, region: "CO")]
        links += catalog.resorts.map { .resort(id: $0.id, section: nil, day: nil) }
        for l in links { XCTAssertEqual(DeepLink.parse(l.webURL(), catalog: catalog), l, "\(l)") }
        for r in catalog.resorts { XCTAssertEqual(DeepLink.parse(DeepLink.appURL(resort: r.id), catalog: catalog), .resort(id: r.id, section: nil, day: nil)) }
    }
}
