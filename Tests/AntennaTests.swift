import XCTest

final class AntennaTests: XCTestCase {
    func testEachRowHasItsOwnAdvice() {
        XCTAssertEqual(Antenna.advice(for: .aircraft)?.short, "upright, 6.5 cm")
        XCTAssertEqual(Antenna.advice(for: .sensors)?.short, "upright, 16.5 cm")
        XCTAssertEqual(Antenna.advice(for: .satellites)?.stance, .flat)
        XCTAssertEqual(Antenna.advice(for: .worldRadio)?.stance, .wire)
        XCTAssertNil(Antenna.advice(for: .unknown))
    }

    func testTheMiddleSuitsTheMostAndNamesTheRest() {
        let a = Antenna.compromise(for: [.aircraft, .ships, .satellites, .worldRadio, .people])
        // Pilots 57, ships 45, satellites 53 and radio amateurs 49 are within a fifth of each other; planes are not.
        XCTAssertEqual(a.title, "Upright, each arm 51 cm: a middle")
        XCTAssertEqual(a.why, "Fair for pilots, ships, satellites and radio amateurs. Planes want 6.5 cm. World radio stations want a wire. For a satellite pass, lay it flat.")
    }

    func testWhatSuitsEverythingSaysSo() {
        XCTAssertEqual(Antenna.compromise(for: [.ships, .people]).why, "Right for all that is switched on: ships and radio amateurs.")
        XCTAssertEqual(Antenna.compromise(for: [.ships]).title, "Upright, each arm 45 cm")
        XCTAssertEqual(Antenna.compromise(for: [.worldRadio, .beacons]).stance, .wire)
        XCTAssertEqual(Antenna.compromise(for: []).short, "upright, 50 cm")
    }
}
