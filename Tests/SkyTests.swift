import XCTest

final class SkyTests: XCTestCase {
    /// As published by CelesTrak on 14 December 2026.
    private static let orbits = Orbit.all(Data("""
        [{"OBJECT_NAME":"ISS (ZARYA)","NORAD_CAT_ID":25544,"EPOCH":"2026-12-14T05:25:08.403744","MEAN_MOTION":15.49870566,"ECCENTRICITY":0.0007114,"INCLINATION":51.6312,"RA_OF_ASC_NODE":129.0423,"ARG_OF_PERICENTER":127.3664,"MEAN_ANOMALY":232.7974,"MEAN_MOTION_DOT":5.703e-05},
         {"OBJECT_NAME":"SAUDISAT 1C (SO-50)","NORAD_CAT_ID":27607,"EPOCH":"2026-12-14T07:32:04.333056","MEAN_MOTION":14.83402304,"ECCENTRICITY":0.00654219,"INCLINATION":64.5527,"RA_OF_ASC_NODE":291.5364,"ARG_OF_PERICENTER":228.9794,"MEAN_ANOMALY":130.5645,"MEAN_MOTION_DOT":6.62e-06},
         {"OBJECT_NAME":"RS-44 & BREEZE-KM R/B","NORAD_CAT_ID":44909,"EPOCH":"2026-12-14T01:17:37.378176","MEAN_MOTION":12.79750752,"ECCENTRICITY":0.02184745,"INCLINATION":82.5212,"RA_OF_ASC_NODE":220.178,"ARG_OF_PERICENTER":83.8388,"MEAN_ANOMALY":278.7554,"MEAN_MOTION_DOT":2.4e-07}]
        """.utf8))
    private let berlin = Globe("52.5, 13.4")!
    private func utc(_ s: String) throws -> Date { try Date(s, strategy: .iso8601) }
    private func flying() -> [Flying] { Flying.all(Satellite.list(FreshList.satellites.builtIn!)!, Self.orbits) }

    /// The highest points of passes over Berlin, read off heavens-above.com on the same day: day, time in UTC, height, direction.
    /// One of these satellites flies low, where the air slows it down, one between, and one high up on an ellipse.
    func testPassesAgreeWithAnotherProgram() throws {
        let published = [
            25544: "14 05:42:45 27 SSE;14 07:19:13 69 S;14 08:55:55 69 S;14 10:32:21 28 SSW;15 04:54:40 20 SE;15 06:31:00 58 SSE;15 08:07:40 76 S;15 09:44:13 37 SSW;16 04:06:36 14 SE;16 05:42:46 46 SSE;16 07:19:24 79 S;16 08:56:02 48 SSW;16 10:32:13 15 SW",
            27607: "14 14:15:19 29 ESE;14 15:54:59 62 NW;14 17:35:46 24 NNW;14 19:17:10 19 N;14 20:58:23 33 NNE;14 22:38:39 66 SW;15 14:32:14 49 SE;15 16:12:18 41 NW;15 17:53:21 20 N;15 19:34:49 21 NNE;15 21:15:46 48 NE;15 22:55:38 37 WSW;16 13:10:00 17 ESE;16 14:49:17 83 SE;16 16:29:43 30 NNW;16 18:11:00 19 N;16 19:52:22 25 NNE;16 21:33:01 75 NE;16 23:12:28 21 WSW",
            44909: "14 07:11:30 25 E;14 09:04:11 80 WNW;14 10:58:55 21 NW;14 16:53:19 15 NE;14 18:48:42 55 ENE;14 20:41:57 38 W;15 07:34:51 36 E;15 09:28:03 55 WNW;15 11:23:26 15 NW;15 17:17:49 21 NE;15 19:12:34 78 ENE;15 21:05:18 26 W;16 07:58:19 54 E;16 09:52:04 38 WNW;16 17:42:08 29 ENE;16 19:36:18 74 W;16 21:28:31 17 WNW"]
        let ways = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        var worst = 0.0
        for (number, rows) in published {
            let f = try XCTUnwrap(flying().first { $0.id == number }), all = Pass.next([f.orbit], over: berlin, after: try utc("2026-12-14T00:00:00Z"), hours: 73, atLeast: 5)
            for row in rows.split(separator: ";").map({ $0.split(separator: " ").map(String.init) }) {
                let top = try utc("2026-12-\(row[0])T\(row[1])Z"), p = try XCTUnwrap(all.min { abs($0.top.timeIntervalSince(top)) < abs($1.top.timeIntervalSince(top)) })
                worst = max(worst, abs(p.top.timeIntervalSince(top)))
                XCTAssertEqual(p.top.timeIntervalSince(top), 0, accuracy: 25, "\(f.satellite.name) \(row)")
                XCTAssertEqual(p.height, Double(row[2])!, accuracy: 2, "\(f.satellite.name) \(row)")
                let off = (p.over - Double(ways.firstIndex(of: row[3])!) * 22.5 + 540).truncatingRemainder(dividingBy: 360) - 180
                if p.height < 70 { XCTAssertLessThan(abs(off), 20, "\(f.satellite.name) \(row)") }
            }
        }
        print("largest difference \(worst) s")
    }

    /// The list that comes with the app, and what must not get in.
    func testListOfSatellites() throws {
        let data = try XCTUnwrap(FreshList.satellites.builtIn), all = try XCTUnwrap(Satellite.list(data))
        XCTAssertGreaterThan(all.count, 8)
        XCTAssertEqual(Set(all.filter(\.isWeather).map(\.number)), Set(Orbit.builtIn.compactMap(\.number)))
        XCTAssertEqual(all.first { $0.number == 25544 }?.name, "ISS")
        // The name is how a pass finds its satellite.
        for o in Orbit.builtIn { XCTAssertTrue(all.contains { $0.number == o.number && $0.name == o.name }, o.name) }
        for s in all { for d in s.sends { XCTAssertTrue(RTLSource.coverage.contains { $0.contains(d.hz) }, "\(s.name) \(d.khz)") } }
        XCTAssertTrue(FreshList.satellites.isSound(data))
        let text = String(decoding: data, as: UTF8.self)
        for bad in ["", "<html>", "[]", #"{"satellites":[]}"#, String(text.dropLast(40)), text.replacingOccurrences(of: "nfm", with: "video"), text.replacingOccurrences(of: "57166", with: "59051"), text.replacingOccurrences(of: "145960", with: "-5")] {
            XCTAssertFalse(FreshList.satellites.isSound(Data(bad.utf8)), String(bad.prefix(30)))
        }
        // Newer lists may say more than this version of the app understands.
        XCTAssertTrue(FreshList.satellites.isSound(Data(text.replacingOccurrences(of: "\"number\": 25544", with: "\"crew\": 7, \"number\": 25544").utf8)))
    }

    func testListsAreCheckedAndForgotten() throws {
        let folder = URL.temporaryDirectory.appending(path: "lists-\(UUID().uuidString)")
        defer { FreshList.folder = nil; try? FileManager.default.removeItem(at: folder) }
        FreshList.folder = folder
        FreshList.forget(unlessFrom: "1")
        XCTAssertEqual(FreshList.satellites.data, FreshList.satellites.builtIn)
        let mine = Data(#"{"satellites":[{"number":1,"name":"X","about":"","sends":[{"khz":145000,"mode":"nfm","what":""}]}]}"#.utf8)
        let saved = try XCTUnwrap(FreshList.satellites.saved)
        try mine.write(to: saved); XCTAssertEqual(FreshList.satellites.data, mine)
        FreshList.forget(unlessFrom: "1"); XCTAssertEqual(FreshList.satellites.data, mine)
        // Broken on disk, or older than a new version of the app.
        try Data("{".utf8).write(to: saved); XCTAssertEqual(FreshList.satellites.data, FreshList.satellites.builtIn)
        try mine.write(to: saved); FreshList.forget(unlessFrom: "2"); XCTAssertEqual(FreshList.satellites.data, FreshList.satellites.builtIn)

        XCTAssertTrue(FreshList.beacons.isSound(try XCTUnwrap(FreshList.beacons.builtIn)))
        XCTAssertFalse(FreshList.beacons.isSound(try XCTUnwrap(FreshList.beacons.builtIn).prefix(100_000)))
        XCTAssertNil(FreshList.orbits.builtIn)
        XCTAssertFalse(FreshList.orbits.isSound(Data("No GP data found".utf8)))
    }

    /// Two ways to say where a satellite is have to agree: on the globe, and in the sky above a place.
    func testGlobeAndSkyAgree() throws {
        let start = try utc("2026-12-14T06:00:00Z")
        for f in flying() { for minute in stride(from: 0.0, to: 600, by: 7) {
            let t = start.addingTimeInterval(minute * 60), p = f.over(t), under = GlobeCamera.place(p)
            let below = try XCTUnwrap(Globe("\(String(format: "%.4f, %.4f", under.latitude, under.longitude))"))
            // The globe is round and the Earth a little flat, which moves places by up to 0.2°. For a satellite as low as the ISS that makes 3°.
            XCTAssertGreaterThan(f.view(from: below, t).height, 86.5, "\(f.satellite.name): straight up from where it is above")
            // At the edge of its circle it stands 5° high, apart from what the flat Earth changes.
            let edge = GlobeCamera.place(GlobeCamera.reach(of: p)[Int(minute) % 90]), far = try XCTUnwrap(Globe("\(String(format: "%.4f, %.4f", edge.latitude, edge.longitude))"))
            XCTAssertEqual(f.view(from: far, t).height, Pass.horizon, accuracy: 0.7)
        } }
    }

    func testPitchOfAPassingSatellite() throws {
        let f = try XCTUnwrap(flying().first { $0.id == 25544 }), pass = try XCTUnwrap(f.passes(over: berlin, after: try utc("2026-12-14T07:00:00Z")).first)
        let before = f.view(from: berlin, pass.rises).heard(437.8e6), top = f.view(from: berlin, pass.top).heard(437.8e6), after = f.view(from: berlin, pass.sets).heard(437.8e6)
        XCTAssertTrue((8_000...10_500).contains(before - 437.8e6), "\(before)"); XCTAssertTrue((8_000...10_500).contains(437.8e6 - after), "\(after)")
        XCTAssertEqual(top, 437.8e6, accuracy: 900)
    }

    /// On 21 June the sun stands above the northern tropic, on 21 December above the southern one. The clock of the sun is
    /// up to a quarter of an hour fast or slow: 1.7 minutes slow in June, 2 minutes fast in December, 16.4 fast in November.
    func testWhereTheSunIs() throws {
        for (day, latitude, minutes) in [("2026-06-21", 23.4, -1.8), ("2026-12-21", -23.4, 2.0), ("2026-03-20", 0.0, -7.5), ("2026-11-03", -15.0, 16.4)] {
            let s = GlobeCamera.place(GlobeCamera.sun(try utc(day + "T12:00:00Z")))
            XCTAssertEqual(s.latitude, latitude, accuracy: 0.4, day); XCTAssertEqual(s.longitude, -minutes / 4, accuracy: 0.2, day)
        }
        XCTAssertEqual(GlobeCamera.place(GlobeCamera.sun(try utc("2026-12-21T18:00:00Z"))).longitude, -90.4, accuracy: 0.3)
    }

    func testGlobeTurnsAndFindsPlaces() {
        var c = GlobeCamera(latitude: 40, longitude: 20)
        c.size = .init(width: 500, height: 400)
        XCTAssertEqual(c.at(GlobeCamera.vector(40, 20)).point.x, 250, accuracy: 1e-6); XCTAssertEqual(c.at(GlobeCamera.vector(40, 20)).point.y, 200, accuracy: 1e-6)
        XCTAssertLessThan(c.at(GlobeCamera.vector(60, 20)).point.y, 200); XCTAssertGreaterThan(c.at(GlobeCamera.vector(40, 40)).point.x, 250)
        XCTAssertTrue(c.at(GlobeCamera.vector(-40, -160)).hidden); XCTAssertFalse(c.at(1.5 * GlobeCamera.vector(-50, 20)).hidden)
        for (a, b) in [(45.0, 10.0), (10, 60), (70, -30)] {
            let g = c.ground(c.at(GlobeCamera.vector(a, b)).point).map(GlobeCamera.place)
            XCTAssertEqual(g?.latitude ?? 0, a, accuracy: 1e-6); XCTAssertEqual(g?.longitude ?? 0, b, accuracy: 1e-6)
        }
        XCTAssertNil(c.ground(.init(x: 5, y: 5)))
        // The ground follows the pointer.
        c.latitude = 0; let spot = c.ground(.init(x: 250, y: 200))!; c.turn(30, 0); XCTAssertEqual(c.at(spot).point.x, 280, accuracy: 1)
        // The short way round, across the date line.
        var a = GlobeCamera(latitude: 0, longitude: 170), b = GlobeCamera(latitude: 0, longitude: -170); a.size = c.size; b.size = c.size
        XCTAssertEqual(abs(a.towards(b, 0.5).longitude), 180, accuracy: 1e-6)
    }

    /// A map with one red spot at a known place, bent around the globe.
    func testMapIsWrappedAroundTheGlobe() throws {
        let side = 512, at = (latitude: 48.0, longitude: -70.0), spot = MapWindow.project(at.latitude, at.longitude)
        var map = [UInt32](repeating: 0xFF_20_40_80, count: side * side)
        for y in -4...4 { for x in -4...4 { map[(Int(spot.y * 512) + y) * side + Int(spot.x * 512) + x] = 0xFF_FF_00_00 } }
        var c = GlobeCamera(latitude: 30, longitude: -50); c.size = .init(width: 300, height: 240)
        let image = try XCTUnwrap(c.picture(of: map, side: side, scale: 2, sun: GlobeCamera.vector(20, -60)))
        XCTAssertEqual([image.width, image.height], [600, 480])
        #if canImport(CoreGraphics) && !PORTABLE
        let bytes = try XCTUnwrap(image.dataProvider?.data as Data?), red = 2, blue = 0
        #else
        let bytes = image.bytes, red = 0, blue = 2
        #endif
        func color(_ p: CGPoint) -> (r: Int, g: Int, b: Int, a: Int) { let i = (Int(p.y * 2) * 600 + Int(p.x * 2)) * 4; return (Int(bytes[i + red]), Int(bytes[i + 1]), Int(bytes[i + blue]), Int(bytes[i + 3])) }
        let spotted = color(c.at(GlobeCamera.vector(at.latitude, at.longitude)).point), sea = color(c.at(GlobeCamera.vector(20, -30)).point)
        XCTAssertTrue(spotted.r > 180 && spotted.b < 40, "\(spotted)"); XCTAssertTrue(sea.b > sea.r * 2, "\(sea)")
        XCTAssertEqual(color(.init(x: 3, y: 3)).a, 0, "beside the globe there is nothing")
    }
}
