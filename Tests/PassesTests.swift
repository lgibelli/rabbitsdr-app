import XCTest

final class PassesTests: XCTestCase {
    /// Published with the official method in 1980 (Spacetrack Report No. 3), for checking programs like this one.
    /// That satellite flew very low, where the Earth's shape and the air disturb it far more than a weather satellite.
    func testPlacesAgreeWithThePublishedOnes() throws {
        let o = try JSONDecoder().decode(Orbit.self, from: Data(#"{"OBJECT_NAME":"TEST","EPOCH":"1980-10-01T23:41:24.113856","MEAN_MOTION":16.05824518,"ECCENTRICITY":0.0086731,"INCLINATION":72.8435,"RA_OF_ASC_NODE":115.9689,"ARG_OF_PERICENTER":52.6988,"MEAN_ANOMALY":110.5714,"MEAN_MOTION_DOT":0.00073094}"#.utf8))
        for (minutes, there) in [(0.0, SIMD3(2_328.97, -5_995.22, 1_719.97)), (360, SIMD3(2_456.11, -6_071.94, 1_222.90)), (720, SIMD3(2_567.56, -6_112.50, 713.96))] {
            let d = o.place(at: o.measured.addingTimeInterval(minutes * 60)) - there
            XCTAssertLessThan((d * d).sum().squareRoot(), 30, "\(minutes) min: \(d)")
        }
    }

    /// Seen from the ground, with the sky turning above it.
    func testDirectionsInTheSky() throws {
        let place = try XCTUnwrap(Globe("52.5, 13.4")), rad = Double.pi / 180
        for hour in 0..<24 {
            // At noon in Greenwich on 1 January 2000 the sky stood at 280.46°, and it turns 360.9856° a day.
            let t = Date(timeIntervalSince1970: 946_728_000 + Double(hour) * 3_600), x = (280.4606 + 15.04107 * Double(hour) + 13.4) * rad, y = 52.5 * rad
            let up = SIMD3(cos(y) * cos(x), cos(y) * sin(x), sin(y)), east = SIMD3(-sin(x), cos(x), 0), north = SIMD3(-sin(y) * cos(x), -sin(y) * sin(x), cos(y))
            // 52.5° north is 3,890.97 km from the axis and 5,036.86 km above the plane of the equator.
            let here = SIMD3(3_890.97 * cos(x), 3_890.97 * sin(x), 5_036.86)
            XCTAssertEqual(place.look(at: here + 800 * up, t).height, 90, accuracy: 0.05)
            for (way, to) in [(0.0, north), (90, east), (180, -1 * north), (270, -1 * east)] {
                let l = place.look(at: here + 800 * up + 800 * to, t)
                XCTAssertEqual(l.height, 45, accuracy: 0.05)
                XCTAssertEqual((l.direction - way + 540).truncatingRemainder(dividingBy: 360), 180, accuracy: 0.05)
            }
        }
    }
    func testWeatherSatellitesFly820KilometresUp() {
        for o in Orbit.builtIn {
            for minute in stride(from: 0.0, to: 10_000, by: 7) {
                let p = o.place(at: o.measured.addingTimeInterval(minute * 60)), r = (p * p).sum().squareRoot()
                XCTAssertTrue((7_150...7_250).contains(r), "\(r)")
            }
        }
    }

    func testPassesAreInOrderAndLookLikeSome() throws {
        let place = try XCTUnwrap(Globe("52.5, 13.4")), now = Orbit.builtIn[0].measured
        XCTAssertEqual(Orbit.builtIn.map(\.name), ["Meteor-M N2-3", "Meteor-M N2-4"])
        let all = Pass.next(Orbit.builtIn, over: place, after: now, hours: 72)
        XCTAssertTrue((18...36).contains(all.count), "\(all.count)")
        XCTAssertEqual(all.map(\.rises), all.map(\.rises).sorted())
        for p in all {
            XCTAssertTrue(p.rises < p.top && p.top < p.sets)
            XCTAssertTrue((300...960).contains(p.sets.timeIntervalSince(p.rises)), "\(p)")
            XCTAssertTrue((15...90).contains(p.height))
        }
        // In the middle of one, it's still in the list.
        XCTAssertEqual(Pass.next(Orbit.builtIn, over: place, after: all[3].top, hours: 1).first?.satellite, all[3].satellite)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
    }

    /// Read off heavens-above.com for Berlin on 14 December 2026, from the same measurements. Times are in UTC.
    func testPassesAgreeWithAnotherProgram() throws {
        let place = try XCTUnwrap(Globe("52.5, 13.4")), midnight = try Date("2026-12-14T00:00:00Z", strategy: .iso8601)
        let all = Pass.next(Orbit.builtIn, over: place, after: midnight, hours: 24, atLeast: 0)
        for (satellite, h, m, s, height, words) in [("3", 8, 17, 26, 46.0, "° high in the east"), ("3", 9, 57, 15, 35, "° high in the north-west"), ("3", 18, 4, 57, 25, "° high in the north-east"), ("3", 19, 44, 27, 68, "° high in the west"), ("4", 3, 23, 41, 47, "° high in the north-west"), ("4", 13, 11, 24, 89, "° high, almost overhead"), ("4", 14, 52, 12, 17, "° high in the west")] {
            let top = midnight.addingTimeInterval(Double(h * 3_600 + m * 60 + s))
            let p = try XCTUnwrap(all.first { $0.satellite == "Meteor-M N2-" + satellite && abs($0.top.timeIntervalSince(top)) < 600 })
            XCTAssertLessThan(abs(p.top.timeIntervalSince(top)), 12)        // it looks every ten seconds
            XCTAssertEqual(p.height, height, accuracy: 1)
            XCTAssertTrue(p.peak.hasSuffix(words), p.peak)
        }
    }

    /// What comes over the network may be broken. That mustn't end the app, or keep it busy for ever.
    func testNonsenseIsLeftOut() {
        func list(_ change: (inout [String: Any]) -> Void) -> Int {
            var o: [String: Any] = ["OBJECT_NAME": "METEOR-M2 4", "EPOCH": "2026-12-13T23:26:09.132576", "MEAN_MOTION": 14.22446115, "ECCENTRICITY": 0.00074274, "INCLINATION": 98.7288, "RA_OF_ASC_NODE": 305.2398, "ARG_OF_PERICENTER": 18.231, "MEAN_ANOMALY": 341.9133, "MEAN_MOTION_DOT": 5.0e-8]
            change(&o)
            return Orbit.weatherSatellites(try! JSONSerialization.data(withJSONObject: [o])).count
        }
        XCTAssertEqual(list { _ in }, 1)
        XCTAssertEqual(list { $0["EPOCH"] = "2026-12-13T23:26:09" }, 1)
        for e in ["", ".", "...", "yesterday", "2026-12-13", "1957-10-04T19:28:34", "9999-01-01T00:00:00"] { XCTAssertEqual(list { $0["EPOCH"] = e }, 0, e) }
        // A satellite that turns once a day never sets.
        for (key, values) in [("MEAN_MOTION", [1.0027, 0, -14, 1e300]), ("ECCENTRICITY", [1, -0.1, 0.7]), ("INCLINATION", [1e300, -1]), ("MEAN_ANOMALY", [1e308]), ("MEAN_MOTION_DOT", [5, -1e200])] {
            for v in values { XCTAssertEqual(list { $0[key] = v }, 0, "\(key) \(v)") }
        }
        XCTAssertEqual(list { $0["OBJECT_NAME"] = "METEOR-M2 3 DEB" }, 0)
        XCTAssertEqual(list { $0["MEAN_MOTION"] = nil }, 0)
        for other in ["", "[]", "{}", "No GP data found", "[1, 2]"] { XCTAssertTrue(Orbit.weatherSatellites(Data(other.utf8)).isEmpty) }
    }
    /// Even if one that never sets got in, the search comes to an end.
    func testASatelliteThatNeverSetsIsNotFollowedForEver() throws {
        let o = try JSONDecoder().decode(Orbit.self, from: Data(#"{"OBJECT_NAME":"TEST","EPOCH":"2026-12-13T00:00:00","MEAN_MOTION":1.0027379,"ECCENTRICITY":0,"INCLINATION":0,"RA_OF_ASC_NODE":0,"ARG_OF_PERICENTER":0,"MEAN_ANOMALY":100,"MEAN_MOTION_DOT":0}"#.utf8))
        let above = stride(from: -180.0, to: 180, by: 30).compactMap { Globe("0, \(Int($0))") }.filter { $0.look(at: o.place(at: o.measured), o.measured).height > 30 }
        XCTAssertFalse(above.isEmpty)
        for g in above { XCTAssertEqual(Pass.next([o], over: g, after: o.measured), []) }
    }

    func testPlacesCanBeTypedInTwoWays() throws {
        let a = try XCTUnwrap(Globe("jo62qn")), b = try XCTUnwrap(Globe(" 52.5625, 13.375 "))
        XCTAssertEqual(a.latitude, b.latitude, accuracy: 0.001); XCTAssertEqual(a.longitude, b.longitude, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(Globe("-33.9 151.2")).latitude, -33.9)
        for wrong in ["", "Berlin", "JO", "95, 13", "52.5", "52.5, 190"] { XCTAssertNil(Globe(wrong), wrong) }
    }
    func testTheTimeZoneSaysRoughlyWhere() throws {
        let berlin = try XCTUnwrap(Globe(zone: "Europe/Berlin"))
        XCTAssertEqual(berlin.latitude, 52.5, accuracy: 0.05); XCTAssertEqual(berlin.longitude, 13.367, accuracy: 0.05); XCTAssertEqual(berlin.name, "Berlin")
        let york = try XCTUnwrap(Globe(zone: "America/New_York"))
        XCTAssertEqual(york.longitude, -74.007, accuracy: 0.01); XCTAssertEqual(york.name, "New York")
        XCTAssertNil(Globe(zone: "GMT"))
    }
    /// A locator or degrees count as typed; a town counts once Apple's maps found it for what is typed now; else the time zone.
    func testATownCountsOnlyForWhatWasTyped() throws {
        let zone = try XCTUnwrap(Globe(zone: "Europe/Warsaw"))
        let found = FoundPlace(typed: "Berlin, Germany", latitude: 52.519, longitude: 13.408, name: "Berlin", about: "Berlin, Germany")
        XCTAssertEqual(FoundPlace.place(typed: " berlin, germany ", found: found, zone: zone)?.name, "Berlin")
        XCTAssertEqual(FoundPlace.place(typed: "Paris", found: found, zone: zone)?.name, "Warsaw")
        XCTAssertEqual(FoundPlace.place(typed: "", found: found, zone: zone)?.name, "Warsaw")
        let typed = try XCTUnwrap(FoundPlace.place(typed: "JO62QN", found: found, zone: zone))
        XCTAssertNil(typed.name); XCTAssertEqual(typed.latitude, 52.5625, accuracy: 0.001)
        // Kept between starts as it was found.
        XCTAssertEqual(try JSONDecoder().decode(FoundPlace.self, from: JSONEncoder().encode(found)), found)
    }
}
