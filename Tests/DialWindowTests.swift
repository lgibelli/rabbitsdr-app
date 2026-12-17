import XCTest

final class DialWindowTests: XCTestCase {
    let hf = 0.0...31e6, vhf = 60e6...260e6

    func testAllSignalsShowTheWholeDial() {
        XCTAssertEqual(Choice.all.window(in: hf, signals: [27.185e6]), hf)
        XCTAssertEqual(Choice.all.window(in: vhf), vhf)
    }
    func testAPageAboutAFewChannelsIsZoomedIn() {
        let cb = Choice(subject: .cb).window(in: hf)
        XCTAssertTrue(cb.contains(26.965e6) && cb.contains(27.405e6))
        XCTAssertLessThan(cb.upperBound - cb.lowerBound, 1.5e6)
        let ships = Choice(subject: .ships).window(in: vhf)
        XCTAssertTrue(ships.contains(156.8e6))
        XCTAssertLessThan(ships.upperBound - ships.lowerBound, 12e6)
    }
    func testOnlyTheBandsWithSignalsCount() {
        let talking = Choice(subject: .aircraft, beacons: false)
        XCTAssertEqual(talking.window(in: vhf), vhf, "without signals, from the civil to the military airband")
        let civil = talking.window(in: vhf, signals: [118.1e6, 124.35e6])
        XCTAssertTrue(civil.contains(118e6) && civil.contains(136.9e6))
        XCTAssertLessThan(civil.upperBound - civil.lowerBound, 30e6)
        XCTAssertEqual(talking.window(in: vhf, signals: [118.1e6, 243e6]), vhf)
    }
    func testOneSignalAloneIsNotZoomedIntoAFewColumns() {
        let w = Choice(subject: .data).window(in: vhf, signals: [137.1e6])
        XCTAssertTrue(w.contains(137.1e6))
        XCTAssertGreaterThanOrEqual(w.upperBound - w.lowerBound, 0.03 * 200e6 - 1)
        let edge = Choice(subject: .data).window(in: hf, signals: [0.1e6])
        XCTAssertEqual(edge.lowerBound, 0, "it stays inside the strip")
        XCTAssertGreaterThanOrEqual(edge.upperBound - edge.lowerBound, 0.03 * 31e6 - 1)
    }
    func testMarksAreRoundFigures() {
        XCTAssertEqual(Choice.marks(26.92e6...27.45e6), [27.0, 27.1, 27.2, 27.3, 27.4])
        XCTAssertEqual(Choice.decimals([27.0, 27.1, 27.2]), 1)
        XCTAssertEqual(Choice.marks(155.5e6...162.5e6), [156, 158, 160, 162])
        XCTAssertEqual(Choice.decimals([156, 158]), 0)
        XCTAssertEqual(Choice.marks(144.375e6...144.515e6), [144.4, 144.45, 144.5])
        XCTAssertEqual(Choice.decimals([144.4, 144.45, 144.5]), 2)
    }
}
