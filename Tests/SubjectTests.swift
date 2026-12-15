import XCTest

final class SubjectTests: XCTestCase {
    private func subject(_ mhz: Double, _ c: Category? = nil) -> Subject { Subject.of(c ?? BandPlan.landmark(near: mhz * 1e6)?.category ?? BandPlan.band(at: mhz * 1e6)?.category ?? .other, mhz * 1e6) }

    /// The sidebar is where jobs and places are switched on and off. Each has exactly one row, apart from radio stations,
    /// which are local and from far away, and voices, which are the places together.
    func testEveryJobAndPlaceCanBeSwitchedInTheSidebar() {
        let rows = Subject.allCases.compactMap(\.turnable) + [.sweep]
        for j in Job.allCases where j != .voices {
            XCTAssertEqual(rows.count { $0.jobs.contains(j) }, j == .stations ? 2 : 1, j.rawValue)
        }
        for p in ChatterPlan.Place.allCases {
            XCTAssertEqual(rows.count { $0.places.contains(p) }, 1, p.rawValue)
            XCTAssertEqual(Subject.of(p).turnable?.places.contains(p), true, p.rawValue)
        }
        XCTAssertEqual(Subject.of(.airband), .aircraft)
        XCTAssertEqual(Subject.of(.marine), .ships)
    }

    func testEverySignalHasOnePage() {
        for (mhz, s) in [(98.5, Subject.localRadio), (227.36, .localRadio), (0.198, .worldRadio), (1.215, .worldRadio), (9.6, .worldRadio),
                         (121.5, .aircraft), (131.725, .aircraft), (113.0, .aircraft), (0.35, .aircraft), (5.6, .aircraft), (243, .aircraft),
                         (156.8, .ships), (161.975, .ships), (137.1, .satellites), (145.8, .satellites), (14.1, .beacons), (0.0775, .beacons), (10, .beacons),
                         (7.1, .people), (145.5, .people), (27.205, .cb), (14.23, .images), (446.00625, .people), (160.5, .ships), (150.2, .people),
                         (14.074, .data), (144.8, .data), (0.518, .data), (0.0183, .data), (433.5, .unknown), (12.6, .unknown)] as [(Double, Subject)] {
            XCTAssertEqual(subject(mhz), s, "\(mhz) MHz")
        }
    }
    func testDistanceFollowsTheWaves() {
        XCTAssertEqual(Distance.of(433.92e6), .close); XCTAssertEqual(Distance.of(868.3e6), .close)
        XCTAssertEqual(Distance.of(98e6), .sight); XCTAssertEqual(Distance.of(137.9e6), .sight); XCTAssertEqual(Distance.of(435e6), .sight)
        XCTAssertEqual(Distance.of(27.1e6), .sight, "CB is the neighbourhood on most days"); XCTAssertEqual(Distance.of(28.1e6), .horizon)
        XCTAssertEqual(Distance.of(77_500), .horizon)
        // A page under a heading has no signals that came another way, apart from those that guide planes and what their crews say on short wave.
        for b in BandPlan.bands { let s = Subject.of(b); if let r = s.distance, s != .aircraft, b.name != "2 m beacons" { XCTAssertEqual(r, Distance.of((b.range.lowerBound + b.range.upperBound) / 2), b.name) } }
    }
    func testEveryPageIsInTheListOnce() {
        XCTAssertEqual((Distance.allCases.flatMap { Subject.all($0) } + Subject.all(nil)).sorted { $0.rawValue < $1.rawValue }, Subject.allCases.sorted { $0.rawValue < $1.rawValue })
    }
    func testBeaconsForPlanesAreApartFromTheirVoices() {
        func signal(_ mhz: Double, _ c: Category) -> Signal { Signal(id: "\(mhz)", hz: mhz * 1e6, mode: .am, name: "", band: "", category: c, snr: 20, firstSeen: Date(), lastSeen: Date()) }
        let talks = Choice(subject: .aircraft, beacons: false), guides = Choice(subject: .aircraft, beacons: true), tower = signal(118.7, .aircraft), vor = signal(113, .beacon), dcf = signal(0.0775, .beacon)
        XCTAssertTrue(talks.fits(tower)); XCTAssertFalse(talks.fits(vor)); XCTAssertTrue(guides.fits(vor)); XCTAssertFalse(guides.fits(tower)); XCTAssertFalse(guides.fits(dcf))
        XCTAssertTrue([tower, vor, dcf].allSatisfy(Choice.all.fits)); XCTAssertTrue(Choice(subject: .beacons).fits(dcf))
    }
    func testMorseForReading() { XCTAssertEqual(Morse.written("Db0"), "−··  −···  −−−−−"); XCTAssertEqual(Morse.written(""), "") }

    // MARK: How the receiver shared its time

    func testTheLastMinutesAreShared() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        var log = TurnLog()
        log.note(nil, at: at(0)); XCTAssertTrue(log.isEmpty)
        log.note(.voices, at: at(0)); log.note(.voices, at: at(20)); log.note(.sweep, at: at(45)); log.note(nil, at: at(60))
        XCTAssertEqual(log.turns(until: at(70)).map(\.job), [.voices, .sweep, nil]); XCTAssertEqual(log.turns(until: at(70)).map(\.seconds), [45, 15, 10])
        XCTAssertEqual(log.job, Job?.none)
        for k in 0..<500 { log.note(k % 2 == 0 ? .planes : .voices, at: at(100 + Double(k) * 10)) }
        let turns = log.turns(until: at(5_100))
        XCTAssertEqual(turns.reduce(0) { $0 + $1.seconds }, TurnLog.span, accuracy: 0.001); XCTAssertEqual(turns.first?.from, at(4_500)); XCTAssertLessThan(turns.count, 63)
        XCTAssertTrue(zip(turns, turns.dropFirst()).allSatisfy { $0.to == $1.from })
    }
    func testJobsOfWhatTheReceiverDoes() {
        XCTAssertEqual(Job.of(.following(145e6, 1)), .voices); XCTAssertEqual(Job.of(.turn(.ships)), .ships); XCTAssertEqual(Job.of(.crafts(.planes)), .planes)
        XCTAssertEqual(Job.of(.decoding(7_074_000, "FT8")), .messages); XCTAssertEqual(Job.of(.decoding(137.1e6, "a weather satellite")), .pictures); XCTAssertEqual(Job.of(.decoding(14.1e6, "international beacons")), .beacons)
        XCTAssertNil(Job.of(.listening(98e6))); XCTAssertNil(Job.of(.paused))
        // What was switched off in an earlier version stays off.
        XCTAssertEqual(["Sensors", "Planes", "Ships", "Messages", "Voices", "Beacons and clocks", "Radio stations", "Satellites and pictures"].compactMap(Job.init).count, 8)
    }
    func testSensorsPlanesAndShipsHaveEveryOtherRound() {
        let all = Set(Job.allCases)
        XCTAssertEqual((0..<4).map { Job.comes(.planes, inRound: $0, among: all) }, [true, false, true, false])
        XCTAssertTrue(Job.comes(.sensors, inRound: 0, among: all)); XCTAssertFalse(Job.comes(.ships, inRound: 3, among: all))
        XCTAssertTrue((0..<4).allSatisfy { Job.comes(.voices, inRound: $0, among: all) && Job.comes(.messages, inRound: $0, among: all) })
        // With nothing else to do, waiting a round would only leave the receiver idle.
        XCTAssertTrue(Job.comes(.planes, inRound: 1, among: [.planes, .sensors, .pictures]))
        XCTAssertFalse(Job.comes(.planes, inRound: 1, among: [.planes, .sweep]))
    }

    // MARK: Planes between two turns

    func testWhatAPlaneSaidBeforeIsKept() {
        let t = Date(timeIntervalSince1970: 1_000_000)
        var a = Craft(id: "3c6444", kind: .plane); a.name = "DEMO1"; a.height = 9_000; a.messages = 40; a.lastSeen = t; a.move(to: 25, -70, at: t); a.measure(from: Globe("25, -71"))
        var b = Craft(id: "3c6444", kind: .plane); b.messages = 2; b.height = 9_300; b.lastSeen = t.addingTimeInterval(180)
        let other = Craft(id: "4b1234", kind: .plane)
        var all = Craft.merging([b, other], into: [a])
        XCTAssertEqual(all.map(\.id), ["3c6444", "4b1234"])
        XCTAssertEqual(all[0].name, "DEMO1"); XCTAssertEqual(all[0].height, 9_300); XCTAssertEqual(all[0].latitude, 25); XCTAssertEqual(all[0].lastSeen, b.lastSeen); XCTAssertEqual(all[0].track.count, 1); XCTAssertNotNil(all[0].away); XCTAssertEqual(all[0].messages, 40)
        b.move(to: 25.2, -70.1, at: t.addingTimeInterval(185))
        all = Craft.merging([b], into: all); all = Craft.merging([b], into: all)
        XCTAssertEqual(all[0].latitude, 25.2); XCTAssertEqual(all[0].track.map(\.latitude), [25, 25.2], "the way so far, and nothing twice")
        XCTAssertEqual(Craft.merging([], into: all), all)
    }
}
