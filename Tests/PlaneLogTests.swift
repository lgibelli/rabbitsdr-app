import XCTest

final class PlaneLogTests: XCTestCase {
    private let noon = Date(timeIntervalSinceReferenceDate: 820_000_000)        // 26 December 2026, 17:46:40 UTC

    private func fix(_ t: Double, _ y: Double? = 52, _ x: Double? = 13, id: UInt32 = 0xF0D001, course: Double? = 90, height: Double? = 10_000) -> PlaneLog.Fix {
        .init(time: noon.addingTimeInterval(t), id: id, latitude: y, longitude: x, height: height, speed: 800, course: course, climb: 0, snr: 21)
    }

    func testPointsSurviveTheFile() {
        var full = fix(0)
        full.climb = -7.5; full.isLost = true; full.name = "DEMO1"; full.type = "Large airliner"; full.course = 359.96
        var empty = PlaneLog.Fix(time: noon, id: 0xFFFFFF, snr: -3)
        empty.isOnGround = true
        let data = PlaneLog.encode([full, empty])
        XCTAssertEqual(data.count, 2 * PlaneLog.size)
        let back = PlaneLog.decode(data + Data([1, 2, 3]))      // the end of a write that was cut short
        XCTAssertEqual(back.count, 2)
        XCTAssertEqual(back[0].latitude!, 52, accuracy: 1e-5); XCTAssertEqual(back[0].longitude!, 13, accuracy: 1e-5)
        XCTAssertEqual(back[0].height, 10_000); XCTAssertEqual(back[0].speed, 800); XCTAssertEqual(back[0].course, 0); XCTAssertEqual(back[0].climb, -7.5)
        XCTAssertEqual(back[0].name, "DEMO1"); XCTAssertEqual(back[0].type, "Large airliner"); XCTAssertTrue(back[0].isLost); XCTAssertEqual(back[0].time, noon)
        XCTAssertEqual(back[1], empty)
        // Nonsense isn't written as a number.
        var odd = fix(0); odd.speed = .nan; odd.height = .infinity
        XCTAssertNil(PlaneLog.decode(PlaneLog.encode([odd]))[0].speed)
    }

    func testStraightFlightsAreThinnedTurnsAreNot() {
        var thinner = PlaneLog.Thinner(), kept: [PlaneLog.Fix] = []
        var c = Craft(id: "F0D001", kind: .plane)
        c.name = "DEMO1"; c.height = 10_000; c.course = 90
        for s in 0...120 {
            let t = noon.addingTimeInterval(Double(s))
            c.lastSeen = t; c.move(to: 52, 13 + Double(s) * 0.003, at: t)
            if s >= 60 { c.course = 90 + Double(s - 60) * 3 }        // a turn of three degrees a second
            kept += thinner.due([c], at: t)
        }
        let straight = kept.filter { $0.time < noon.addingTimeInterval(60) }, turning = kept.filter { $0.time >= noon.addingTimeInterval(60) }
        XCTAssertEqual(straight.count, 2)                   // the first and one half a minute later
        XCTAssertGreaterThanOrEqual(turning.count, 6)
        // Once it is silent, its last message gets a point.
        let after = thinner.due([c], at: c.lastSeen.addingTimeInterval(20))
        XCTAssertEqual(after.count, kept.last!.time == c.lastSeen ? 0 : 1)
        XCTAssertTrue(thinner.due([c], at: c.lastSeen.addingTimeInterval(40)).isEmpty)
    }

    func testThePlaneIsOnTheLineBetweenItsPoints() {
        let fixes = [fix(0, 52, 13, course: 350), fix(30, 52, 13.6, course: 10), fix(60, 53, 13.6), fix(900, 53, 14, id: 0xF0D002)]
        var sky = PlaneLog.sky(at: noon.addingTimeInterval(15), from: fixes, here: nil)
        XCTAssertEqual(sky.count, 1)
        XCTAssertEqual(sky[0].longitude!, 13.3, accuracy: 1e-6)
        XCTAssertEqual(sky[0].course!, 0, accuracy: 1e-6)          // the short way round
        XCTAssertEqual(sky[0].lastSeen, noon.addingTimeInterval(15))
        // Silent after its last point: where it was last heard, and grey after five minutes.
        sky = PlaneLog.sky(at: noon.addingTimeInterval(400), from: fixes, here: nil)
        XCTAssertEqual(sky[0].latitude!, 53, accuracy: 1e-6); XCTAssertEqual(sky[0].lastSeen, noon.addingTimeInterval(60))
        XCTAssertGreaterThanOrEqual(noon.addingTimeInterval(400).timeIntervalSince(sky[0].lastSeen), 300)
        // Both, then only the second, once the first was heard an hour ago.
        XCTAssertEqual(PlaneLog.sky(at: noon.addingTimeInterval(1_000), from: fixes, here: nil).count, 2)
        XCTAssertEqual(PlaneLog.sky(at: noon.addingTimeInterval(3_700), from: fixes, here: nil).map(\.id), ["F0D002"])
        // A gap of more than a minute and a half isn't flown across.
        let far = [fix(0, 52, 13), fix(200, 52, 14)]
        XCTAssertEqual(PlaneLog.sky(at: noon.addingTimeInterval(100), from: far, here: nil)[0].longitude!, 13, accuracy: 1e-6)
    }

    /// Halfway between 179.9° east and west is the date line, not Greenwich.
    func testAPlaneFliesOverTheDateLine() {
        for (from, to) in [(179.9, -179.9), (-179.9, 179.9)] {
            let fixes = [fix(0, 52, from), fix(30, 52, to)]
            for (t, x) in [(10.0, from + (from > 0 ? 1 : -1) / 15), (15, 180), (20, to + (to > 0 ? 1 : -1) / 15)] {
                let c = PlaneLog.sky(at: noon.addingTimeInterval(t), from: fixes, here: nil)[0]
                XCTAssertEqual(remainder(c.longitude! - x, 360), 0, accuracy: 1e-6); XCTAssertLessThanOrEqual(abs(c.longitude!), 180)
            }
            // Its trail runs on beyond the edge of the map, which is where the map draws the rest on the other side.
            let track = [from, to, to].map { Craft.Spot(latitude: 52, longitude: $0, time: noon) }
            for (line, x) in zip(PlaneLog.unbroken(track), [from, from > 0 ? 180.1 : -180.1, from > 0 ? 180.1 : -180.1]) { XCTAssertEqual(line.0, 52); XCTAssertEqual(line.1, x, accuracy: 1e-9) }
        }
    }

    func testMinutesCountPlanes() {
        var bars = [UInt8](repeating: 0, count: 3)
        PlaneLog.count([fix(0), fix(10), fix(20, id: 2), fix(130), fix(500)], from: noon, into: &bars)
        XCTAssertEqual(bars, [2, 0, 1])
    }

    func testTheArchiveKeepsDaysInFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "planes-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = PlaneArchive(folder: folder), day = PlaneLog.day(noon)
        archive.add([fix(0), fix(30)])
        archive.add([fix(86_400)])                          // the next day
        archive.flush()
        XCTAssertEqual(archive.fixes(day: day).count, 2)
        XCTAssertEqual(archive.fixes(day: day + 1).count, 1)
        XCTAssertEqual(archive.firstDay(), day)
        // A write cut short is cut back before the next one.
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first { $0.lastPathComponent == "2026-12-26.planes" })
        let fresh = PlaneArchive(folder: folder)
        try (try Data(contentsOf: file) + Data([9, 9, 9])).write(to: file)
        fresh.add([fix(60)]); fresh.flush()
        XCTAssertEqual(fresh.fixes(day: day).map(\.time), [0.0, 30, 60].map { noon.addingTimeInterval($0) })
        // A month later the first day is gone.
        fresh.tidy(now: noon.addingTimeInterval(32 * 86_400)); fresh.flush()
        XCTAssertTrue(fresh.fixes(day: day).isEmpty)
        XCTAssertEqual(fresh.fixes(day: day + 1).count, 1)
    }

    func testTheDemoHasAPast() {
        let start = noon, today = PlaneLog.day(start)
        let past = DemoTraffic.history(day: today - 3, before: start)
        XCTAssertEqual(Set(past.map(\.id)).count, 5)
        XCTAssertEqual(past.count, 5 * Int((1.5 + 0.75 + 3) * 120))
        // The hour before the demo began is there, and nothing after.
        let now = DemoTraffic.history(day: today, before: start)
        XCTAssertTrue(now.contains { start.timeIntervalSince($0.time) < 60 })
        XCTAssertFalse(now.contains { $0.time >= start })
        XCTAssertEqual(PlaneLog.sky(at: start.addingTimeInterval(-10), from: now.sorted { $0.time < $1.time }, here: nil).count, 5)
    }
}
