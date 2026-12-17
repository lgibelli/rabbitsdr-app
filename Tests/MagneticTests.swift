import XCTest

final class MagneticTests: XCTestCase {
    /// NOAA's test values for WMM2025: year, height in km, latitude, longitude, declination.
    func testTheModelGivesNOAAsTestValues() {
        let values: [(Double, Double, Double, Double, Double)] = [
            (2025.0, 0, 80, 0, 1.28), (2025.0, 0, 0, 120, -0.16), (2025.0, 0, -80, 240, 68.78),
            (2025.0, 100, 80, 0, 0.85), (2025.0, 100, 0, 120, -0.15), (2025.0, 100, -80, 240, 68.21),
            (2027.5, 0, 80, 0, 2.59), (2027.5, 0, 0, 120, -0.24), (2027.5, 0, -80, 240, 68.49),
            (2027.5, 100, 80, 0, 2.16), (2027.5, 100, 0, 120, -0.23), (2027.5, 100, -80, 240, 67.93),
        ]
        for (year, height, latitude, longitude, declination) in values {
            XCTAssertEqual(Magnetic.declination(latitude: latitude, longitude: longitude, height: height, year: year), declination, accuracy: 0.006, "\(year) \(latitude) \(longitude)")
        }
    }
    func testTheYearHasItsFraction() {
        XCTAssertEqual(Magnetic.year(Date(timeIntervalSince1970: 1_798_761_600)), 2027, accuracy: 1e-9)       // 1 January 2027, midnight UTC
        XCTAssertEqual(Magnetic.year(Date(timeIntervalSince1970: 1_798_761_600 - 86_400 * 365 / 2)), 2026.5, accuracy: 0.002)
    }
    func testGoingSomewhere() {
        let start = Globe(latitude: 0, longitude: 0)
        let north = start.going(0, km: 111.195)
        XCTAssertEqual(north.latitude, 1, accuracy: 1e-3); XCTAssertEqual(north.longitude, 0, accuracy: 1e-9)
        let east = start.going(90, km: 111.195)
        XCTAssertEqual(east.latitude, 0, accuracy: 1e-9); XCTAssertEqual(east.longitude, 1, accuracy: 1e-3)
        let back = Globe(latitude: 50, longitude: 8).going(37, km: 80)
        XCTAssertEqual(Globe(latitude: 50, longitude: 8).away(back.latitude, back.longitude).distance, 80, accuracy: 0.2)
        XCTAssertEqual(Globe(latitude: 50, longitude: 8).away(back.latitude, back.longitude).direction, 37, accuracy: 0.1)
        XCTAssertEqual(Globe(latitude: 10, longitude: 179.9).going(90, km: 50).longitude, -179.64, accuracy: 0.01, "across the date line")
    }

    /// A made-up beacon and a made-up listener 40 km north of it.
    func testTheLineOfAKnownBeaconGoesThroughYou() throws {
        let beacon = Globe(latitude: 46, longitude: 2), you = beacon.going(0, km: 40), when = Date(timeIntervalSince1970: 1_797_503_100)
        let d = Magnetic.declination(latitude: 46, longitude: 2, at: when)
        // The beacon counts from magnetic north, so true north is -d for it.
        let line = try XCTUnwrap(BeaconLine.of("ABC", radial: -d, beacon: beacon, you: you, at: when))
        XCTAssertTrue(line.isAnchored)
        XCTAssertLessThan(Craft.distance((line.points[0].latitude, line.points[0].longitude), (beacon.latitude, beacon.longitude)), 0.001)
        XCTAssertEqual(line.heading.truncatingRemainder(dividingBy: 360), 0, accuracy: 1e-6)
        let nearest = line.points.map { Craft.distance(($0.latitude, $0.longitude), (you.latitude, you.longitude)) }.min()!
        XCTAssertLessThan(nearest, 1.5)
        XCTAssertGreaterThan(Craft.distance((line.points.last!.latitude, line.points.last!.longitude), (beacon.latitude, beacon.longitude)), 40, "it goes beyond you")
    }
    func testWithoutItsPlaceTheLinePointsFromYouToTheBeacon() throws {
        let you = Globe(latitude: 46, longitude: 2), when = Date(timeIntervalSince1970: 1_797_503_100)
        let d = Magnetic.declination(latitude: 46, longitude: 2, at: when)
        // The beacon says you are north of it, magnetically: it lies south of you, turned by the declination.
        let line = try XCTUnwrap(BeaconLine.of("ABC", radial: 0, beacon: nil, you: you, at: when))
        XCTAssertFalse(line.isAnchored)
        XCTAssertLessThan(Craft.distance((line.points[0].latitude, line.points[0].longitude), (you.latitude, you.longitude)), 0.001)
        XCTAssertEqual(line.heading, 180 + d, accuracy: 1e-6)
        XCTAssertEqual(Craft.distance((you.latitude, you.longitude), (line.points.last!.latitude, line.points.last!.longitude)), BeaconLine.reach, accuracy: 0.5)
        XCTAssertNil(BeaconLine.of("ABC", radial: 0, beacon: nil, you: nil), "without either place there is nothing to draw")
    }
}
