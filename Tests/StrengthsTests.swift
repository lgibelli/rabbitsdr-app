import XCTest

final class StrengthsTests: XCTestCase {
    private func signal(_ snr: Float, station: String? = nil, text: String? = nil) -> Signal {
        var s = Signal(id: "1-am", hz: 125e6, mode: .am, name: "", band: "Airband", category: .aircraft, snr: snr, firstSeen: Date(), lastSeen: Date())
        s.station = station; s.text = text
        return s
    }
    func testEveryPageHasItsOwn() {
        var x = Strengths()
        XCTAssertTrue(x.shows(signal(1), on: .aircraft))
        x[.aircraft] = 15
        XCTAssertFalse(x.shows(signal(14.9), on: .aircraft)); XCTAssertTrue(x.shows(signal(15), on: .aircraft))
        XCTAssertTrue(x.shows(signal(7), on: nil)); XCTAssertTrue(x.shows(signal(7), on: .satellites))
        x[nil] = 30
        XCTAssertFalse(x.shows(signal(20), on: nil)); XCTAssertTrue(x.shows(signal(20), on: .aircraft))
    }
    func testWhatWasReadAlwaysStays() {
        var x = Strengths()
        x[.aircraft] = 40
        XCTAssertTrue(x.shows(signal(6, station: "ABC"), on: .aircraft)); XCTAssertTrue(x.shows(signal(6, text: "CQ"), on: .aircraft))
        XCTAssertFalse(x.shows(signal(6), on: .aircraft))
    }
    func testItSurvivesAndNonsenseDoesNoHarm() {
        var x = Strengths()
        x[.people] = 22; x[nil] = 12; x[nil] = Strengths.any
        XCTAssertEqual(Strengths(x.saved), x); XCTAssertEqual(x.saved, ["people": 22])
        XCTAssertEqual(Strengths(["people": 900])[.people], 40); XCTAssertEqual(Strengths(["people": -3])[.people], 5)
    }
    func testChoicesOfEarlierVersionsCount() {
        let x = Strengths(["ham": 22, "radio": 18, "aircraft": 9, "everything": 12, "other": 30])
        XCTAssertEqual(x[.people], 22); XCTAssertEqual(x[.localRadio], 18); XCTAssertEqual(x[.worldRadio], 18); XCTAssertEqual(x[.aircraft], 9); XCTAssertEqual(x[nil], 12); XCTAssertEqual(x[.unknown], 30); XCTAssertEqual(x[.data], Strengths.any)
        var y = Strengths(x.saved); y[.people] = 10
        XCTAssertEqual(Strengths(y.saved)[.people], 10, "once moved, the old name is gone")
    }
}
