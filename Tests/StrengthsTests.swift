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
        XCTAssertTrue(x.shows(signal(7), on: nil)); XCTAssertTrue(x.shows(signal(7), on: .satellite))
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
        x[.ham] = 22; x[nil] = 12; x[nil] = Strengths.any
        XCTAssertEqual(Strengths(x.saved), x); XCTAssertEqual(x.saved, ["ham": 22])
        XCTAssertEqual(Strengths(["ham": 900])[.ham], 40); XCTAssertEqual(Strengths(["ham": -3])[.ham], 5)
    }
}
