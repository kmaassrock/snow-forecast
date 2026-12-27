import XCTest

final class StakeBarsTests: XCTestCase {
    private func bar(_ inches: Double, fell: Double = 0, measured: Bool = false) -> StakeBars.Bar {
        StakeBars.Bar(date: "2026-12-26", inches: inches, fell: fell, type: "t-light", flakes: 0, measured: measured)
    }
    func testDomainAlwaysShowsTheSixInchMark() {
        XCTAssertEqual(StakeBars.domain(for: []), 6); XCTAssertEqual(StakeBars.domain(for: [bar(2)]), 6)
        XCTAssertEqual(StakeBars.domain(for: [bar(2), bar(10)]), 11.2, accuracy: 1e-9)
        XCTAssertEqual(StakeBars.domain(for: [bar(2)], maxOverride: 20), 20); XCTAssertEqual(StakeBars.domain(for: [bar(2)], maxOverride: 3), 6)
    }
    func testPiecesSplitAtTheMarksAndTheFallenPart() {
        typealias P = StakeBars.Piece
        XCTAssertEqual(StakeBars.pieces(bar(0.04)), [])
        XCTAssertEqual(StakeBars.pieces(bar(6)), [P(lo: 0, hi: 6, band: 0, hatched: false)])
        XCTAssertEqual(StakeBars.pieces(bar(14)), [P(lo: 0, hi: 6, band: 0, hatched: false), P(lo: 6, hi: 12, band: 1, hatched: false), P(lo: 12, hi: 14, band: 2, hatched: false)])
        XCTAssertEqual(StakeBars.pieces(bar(9, fell: 2)), [P(lo: 0, hi: 2, band: 0, hatched: true), P(lo: 2, hi: 6, band: 0, hatched: false), P(lo: 6, hi: 9, band: 1, hatched: false)])
        XCTAssertTrue(StakeBars.pieces(bar(7, measured: true)).allSatisfy(\.hatched))
        XCTAssertEqual(StakeBars.pieces(bar(3, fell: 5)), [P(lo: 0, hi: 3, band: 0, hatched: true)])
    }
    func testMarkerSitsOnTheMidRidge() {
        for p in RidgeShape.mid { XCTAssertEqual(RidgeShape.midY(at: p.x), p.y, accuracy: 1e-9) }
        XCTAssertEqual(RidgeShape.midY(at: 0.02), 0.435, accuracy: 1e-9)
        XCTAssertEqual(RidgeShape.midY(at: -1), 0.47); XCTAssertEqual(RidgeShape.midY(at: 2), 0.61)
    }
}
