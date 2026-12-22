import XCTest

final class TrafficTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_163_200)
    private func ft8(_ text: String, ago: Double = 0, hz: Double = 14_075_000) -> Message { Message(time: now.addingTimeInterval(-ago), hz: hz, kind: .ft8, text: text, snr: -5) }

    func testLocatorsNameTheRightArea() {
        let berlin = Locator.area("JO62"), part = Locator.area("jo62qn")
        XCTAssertEqual(berlin?.south, 52); XCTAssertEqual(berlin?.west, 12); XCTAssertEqual(berlin?.width, 2)
        XCTAssertEqual(part?.south ?? 0, 52.5417, accuracy: 1e-3); XCTAssertEqual(part?.west ?? 0, 13.3333, accuracy: 1e-3)
        XCTAssertEqual(Locator.area("AA00")?.west, -180); XCTAssertEqual(Locator.area("RR99")?.south, 89)
        for wrong in ["RR73", "SA00", "J062", "JO6", "JO62ZZ", ""] { XCTAssertNil(Locator.area(wrong), wrong) }
    }
    func testWhoTalksToWhom() {
        func read(_ s: String) -> String? { ft8(s).exchange.map { "\($0.from)>\($0.to ?? "")>\($0.square ?? "")" } }
        XCTAssertEqual(read("CQ Q1ABC JJ00"), "Q1ABC>>JJ00")
        XCTAssertEqual(read("CQ DX Q1ABC JJ00"), "Q1ABC>>JJ00")
        XCTAssertEqual(read("CQ Q1ABC/P"), "Q1ABC/P>>")
        XCTAssertEqual(read("Q1ABC Q2XYZ JO62"), "Q2XYZ>Q1ABC>JO62")
        XCTAssertEqual(read("Q1ABC Q2XYZ R JO62"), "Q2XYZ>Q1ABC>JO62")
        XCTAssertEqual(read("Q1ABC Q2XYZ -07"), "Q2XYZ>Q1ABC>")
        XCTAssertEqual(read("Q1ABC Q2XYZ RR73"), "Q2XYZ>Q1ABC>")
        XCTAssertEqual(read("<Q1ABC/P> Q2XYZ 73"), "Q2XYZ>Q1ABC/P>")
        XCTAssertEqual(read("<...> Q2XYZ R-11"), "Q2XYZ>>")
        for free in ["TNX BOB 73 GL", "HELLO WORLD", "MERRY XMAS ALL"] { XCTAssertNil(read(free), free) }
    }
    func testStationsWithoutALocatorGoToTheirCountry() {
        // Invented calls. EM is one of Ukraine's beginnings, DL one of Germany's, and Q belongs to no country.
        let t = Traffic([ft8("CQ EM99TEST"), ft8("EM99TEST DL1ABC -07", ago: 30), ft8("CQ DL1ABC JO62", ago: 60), ft8("CQ Q1ABC", ago: 90)])
        let s = try! XCTUnwrap(t.stations["EM99TEST"])
        XCTAssertEqual(s.country, "UA"); XCTAssertNil(s.square)
        XCTAssertEqual(s.latitude, 49.72, accuracy: 1.44); XCTAssertEqual(s.longitude, 32.14, accuracy: 2.3)
        XCTAssertEqual(Traffic([ft8("CQ EM99TEST")]).stations["EM99TEST"], Traffic([ft8("CQ EM99TEST")]).stations["EM99TEST"])
        XCTAssertNotEqual(Traffic([ft8("CQ EM98TEST")]).stations["EM98TEST"]?.latitude, s.latitude)
        // A locator sent once, even earlier, counts more than the country.
        XCTAssertEqual(t.stations["DL1ABC"]?.square, "JO62"); XCTAssertNil(t.stations["DL1ABC"]?.country)
        XCTAssertEqual(t.links.count, 1)
        XCTAssertNil(t.stations["Q1ABC"]); XCTAssertEqual(t.unplaced, 1)
        XCTAssertEqual(CallSign.region("<EM99TEST>"), "UA")
    }

    func testExchangesAreDrawnOnceBothPlacesAreKnown() {
        let messages = [ft8("Q1ABC Q2XYZ RR73"), ft8("Q2XYZ Q1ABC R-03", ago: 15), ft8("Q1ABC Q3NIL -01", ago: 20), ft8("Q1ABC Q2XYZ JO62", ago: 30), ft8("CQ Q1ABC JJ00", ago: 4_000)]
        let t = Traffic(messages, since: now.addingTimeInterval(-3_600))
        XCTAssertEqual(Set(t.stations.keys), ["Q1ABC", "Q2XYZ"])
        XCTAssertEqual(t.links.map(\.id), ["Q1ABC Q2XYZ"])
        XCTAssertEqual(t.links.first?.messages, 3)
        XCTAssertEqual(t.links.first?.last, now)
        XCTAssertEqual(t.unplaced, 1)                                   // Q3NIL never said where it is
        XCTAssertEqual(t.stations["Q1ABC"]?.square, "JJ00")             // said before the hour shown
        XCTAssertEqual(t.partners(of: "Q2XYZ"), ["Q1ABC"])
        XCTAssertTrue(Traffic(messages, where: { $0.hz < 10e6 }).stations.isEmpty)
    }
    func testContactsAndFlights() {
        let messages = [ft8("Q1ABC Q2XYZ RR73"), ft8("Q1ABC Q3NIL -01", ago: 20), ft8("Q3NIL Q1ABC R-03", ago: 25), ft8("Q1ABC Q2XYZ JO62", ago: 30), ft8("CQ Q1ABC JJ00", ago: 45), ft8("TNX BOB 73 GL", ago: 50)]
        let t = Traffic(messages)
        XCTAssertEqual(t.contacts["Q1ABC"], ["Q2XYZ", "Q3NIL"])         // also the one that never said where it is
        XCTAssertEqual(t.contacts["Q2XYZ"], ["Q1ABC"])
        // Oldest first. Q3NIL's own message can't fly, because it would start nowhere.
        XCTAssertEqual(t.flights(messages).map { "\($0.from)>\($0.to ?? "") \($0.text)" }, ["Q1ABC> CQ", "Q2XYZ>Q1ABC JO62", "Q1ABC> R-03", "Q2XYZ>Q1ABC RR73"])
    }
    func testMapShowsTheWholeWorldInALowWindow() {
        var w = MapWindow(); w.size = .init(width: 1_500, height: 420)
        for _ in 0..<20 { w.zoom(0.5, at: .init(x: 300, y: 100)) }
        for (latitude, longitude) in [(71.0, -156.0), (-54.8, -68.3), (64.1, -21.9), (-46.6, 168.3), (69.0, 179.0)] { XCTAssertTrue(CGRect(origin: .zero, size: w.size).contains(w.at(MapWindow.project(latitude, longitude))), "\(latitude)") }
        XCTAssertLessThan(w.tiles.count, 40)
    }
    func testMapZoomsAroundThePointerAndFits() {
        var w = MapWindow(); w.size = .init(width: 1_000, height: 500); w.settle()
        let p = CGPoint(x: 400, y: 200), before = w.world(p)
        w.zoom(3, at: p)
        XCTAssertEqual(w.world(p).x, before.x, accuracy: 1e-9); XCTAssertEqual(w.world(p).y, before.y, accuracy: 1e-9)
        w.zoom(1e9, at: p); XCTAssertEqual(w.scale, MapWindow.most)
        let cities = [(52.5, 13.4), (40.7, -74.0), (-33.9, 18.4)].map { MapWindow.project($0.0, $0.1) }
        w.fit(cities)
        XCTAssertTrue(cities.allSatisfy(w.shows))
        // The pictures cover the window without a gap.
        let covered = w.tiles.reduce(0.0) { $0 + Double($1.place.intersection(CGRect(origin: .zero, size: w.size)).width * $1.place.intersection(CGRect(origin: .zero, size: w.size)).height) }
        XCTAssertEqual(covered, 500_000, accuracy: 1)
    }
    /// Planes near Fiji, some east and some west of the date line, are neighbours and not at the two ends of the world.
    func testTheMapGoesOnAcrossTheDateLine() {
        func at(_ p: (Double, Double)) -> CGPoint { MapWindow.project(p.0, p.1) }
        let fiji = [(-17.0, 178.0), (-18.5, -179.0), (-16.0, -177.5)].map(at)
        var w = MapWindow(); w.size = .init(width: 900, height: 420); w.fit(fiji)
        XCTAssertTrue(w.goesRound); XCTAssertGreaterThan(w.scale, 20_000, "not the whole world")
        XCTAssertTrue(fiji.allSatisfy(w.shows)); XCTAssertLessThan(w.near(fiji[0]).x, w.near(fiji[1]).x); XCTAssertLessThan(w.near(fiji[1]).x, w.near(fiji[2]).x)
        // The pictures cover the window from edge to edge, and all of them exist.
        let tiles = w.tiles, n = 1 << tiles[0].tile.z
        XCTAssertTrue(tiles.allSatisfy { (0..<n).contains($0.tile.x) && (0..<n).contains($0.tile.y) })
        XCTAssertTrue(tiles.contains { $0.tile.x == 0 }); XCTAssertTrue(tiles.contains { $0.tile.x == n - 1 })
        XCTAssertLessThanOrEqual(tiles.map(\.place.minX).min()!, 0); XCTAssertGreaterThanOrEqual(tiles.map(\.place.maxX).max()!, 900)
        XCTAssertEqual(tiles.reduce(0) { $0 + $1.place.intersection(CGRect(x: 0, y: 0, width: 900, height: 420)).width * $1.place.intersection(CGRect(x: 0, y: 0, width: 900, height: 420)).height }, 900 * 420, accuracy: 5, "each spot once")
        // A trail across it is drawn once, in one piece.
        let trail = MapWindow.unbroken([fiji[0], fiji[1], fiji[2]])
        XCTAssertTrue(zip(trail, trail.dropFirst()).allSatisfy { abs($0.x - $1.x) < 0.1 }); XCTAssertEqual(w.shifts(of: trail).count, 1)
        for (p, q) in zip(trail, fiji) { XCTAssertEqual(w.at(.init(x: p.x + w.shifts(of: trail)[0], y: p.y)).x, w.near(q).x, accuracy: 0.01) }
        // Moving on eastward goes round the world and comes back.
        let start = w.x; w.move(-w.scale, 0); XCTAssertEqual(w.x, start, accuracy: 1e-9); XCTAssertTrue((0..<1).contains(w.x))
    }
    /// Stations everywhere stay on the usual map, with the date line at its edges.
    func testTheWholeWorldStaysAsItIs() {
        let cities = [(52.5, 13.4), (40.7, -74.0), (-33.9, 18.4), (35.7, 139.7), (-41.3, 174.8), (37.8, -122.4)].map { MapWindow.project($0.0, $0.1) }
        var w = MapWindow(); w.size = .init(width: 900, height: 420); w.fit(cities)
        XCTAssertTrue(cities.allSatisfy(w.shows)); XCTAssertEqual(cities.map { w.near($0).x }, cities.map { w.at($0).x }, "New York is left of Berlin, and Tokyo right of it")
        var europe = MapWindow(); europe.size = w.size; europe.fit(Array(cities[0...0]) + [MapWindow.project(48, 2)])
        XCTAssertEqual(europe.shifts(of: [cities[0], cities[2]]), [0]); XCTAssertEqual(europe.shifts(of: [cities[1], cities[1]]), [], "New York isn't in sight")
    }
    func testWaysCrossTheDateLine() {
        let way = MapWindow.way((35.7, 139.7), (37.8, -122.4))          // Tokyo to San Francisco
        XCTAssertGreaterThan(way.last!.x, 1)
        XCTAssertTrue(zip(way, way.dropFirst()).allSatisfy { abs($0.x - $1.x) < 0.1 })
        XCTAssertLessThan(way.map(\.y).min()!, MapWindow.project(45, 0).y)       // the short way leads far north
    }
    func testStationsOfOneSquareDoNotHideEachOther() {
        let a = Traffic.point("Q1ABC", in: "JO62")!, b = Traffic.point("Q2XYZ", in: "JO62")!
        XCTAssertTrue((52...53).contains(a.latitude) && (12...14).contains(a.longitude))
        XCTAssertGreaterThan(abs(a.latitude - b.latitude) + abs(a.longitude - b.longitude), 0.01)
        XCTAssertEqual(Traffic.point("Q1ABC", in: "JO62")!.latitude, a.latitude)
    }
    func testPacketStationsAreWhereTheySay() {
        var m = Message(time: now, hz: 144_800_000, kind: .aprs, from: "Q1ABC-9", text: ""); m.latitude = 49.06; m.longitude = -72.03
        XCTAssertEqual(Traffic([m]).stations["Q1ABC-9"]?.longitude, -72.03)
    }
}
