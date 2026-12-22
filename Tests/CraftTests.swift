import XCTest

final class CraftTests: XCTestCase {
    private func bytes(_ hex: String) -> [UInt8] { stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! } }
    private func gaussian() -> Double { (-2 * log(Double.random(in: 1e-12...1))).squareRoot() * cos(2 * .pi * .random(in: 0...1)) }

    // MARK: Planes

    /// Examples from "The 1090 Megahertz Riddle" by Junzi Sun.
    /// Where GPS is jammed, planes say so.
    func testAPlaneThatDoesntKnowWhereItIs() {
        let b = ModeS.lost(0xF0D001, feet: 31_000)
        XCTAssertEqual(ModeS.rest(b), 0); XCTAssertEqual(b.count, 14)
        guard case .lost(let h?) = ModeS.news(b) else { return XCTFail("\(ModeS.news(b))") }
        XCTAssertEqual(h, 31_000 * 0.3048, accuracy: 8)
        var planes = Planes(); let start = Date(timeIntervalSince1970: 1_800_000_000)
        func say(_ b: [UInt8], _ t: Double) { planes.add(.init(id: 0xF0D001, news: ModeS.news(b), snr: 12, time: start.addingTimeInterval(t))) }
        for k in 0..<4 { say(b, Double(k)) }
        XCTAssertEqual(planes.all.count, 1); XCTAssertTrue(planes.all.values.first!.isLost); XCTAssertNil(planes.all.values.first!.latitude)
        XCTAssertTrue(planes.all.values.whyNowhere.hasPrefix("This plane says it doesn’t know where it is."))
        // Then it finds itself, and later loses its way again. The last place stays.
        say(ModeS.position(0xF0D001, 25, -70, feet: 31_000, isOdd: false), 5); say(ModeS.position(0xF0D001, 25, -70, feet: 31_000, isOdd: true), 6)
        XCTAssertFalse(planes.all.values.first!.isLost); XCTAssertEqual(planes.all.values.first!.latitude ?? 0, 25, accuracy: 0.01)
        say(b, 7); XCTAssertTrue(planes.all.values.first!.isLost); XCTAssertNotNil(planes.all.values.first!.latitude)
    }
    func testWhyNobodyIsOnTheMap() {
        func plane(_ id: String, name: String? = nil, lost: Bool = false) -> Craft { var c = Craft(id: id, kind: .plane); c.name = name; c.lost = lost ? Date() : nil; return c }
        XCTAssertTrue([plane("A"), plane("B")].whyNowhere.contains("only answered a radar"))
        XCTAssertEqual([plane("A", name: "TEST1"), plane("B")].whyNowhere, "Nobody has said where they are yet.")
        XCTAssertTrue([plane("A", lost: true), plane("B"), plane("C")].whyNowhere.hasPrefix("1 of 3 planes says it doesn’t know where it is, the others"))
        XCTAssertTrue([plane("A", lost: true), plane("B", lost: true)].whyNowhere.hasPrefix("All 2 planes say they don’t know where they are."))
        XCTAssertEqual([Craft(id: "211000001", kind: .ship)].whyNowhere, "It hasn’t said where it is yet.")
    }
    func testPublishedMessagesOfPlanes() {
        func news(_ hex: String) -> ModeS.News { let b = bytes(hex); XCTAssertEqual(ModeS.rest(b), 0, hex); return ModeS.news(b) }
        XCTAssertEqual(news("8D406B902015A678D4D220AA4BDA"), .name("EZY85MH", nil))
        guard case .motion(let v, let d, let c, _) = news("8D485020994409940838175B284F") else { return XCTFail() }
        XCTAssertEqual(v!, 159.2 * 1.852, accuracy: 0.1); XCTAssertEqual(d!, 182.88, accuracy: 0.01); XCTAssertEqual(c!, -832 * 0.00508, accuracy: 0.001)
        guard case .motion(let air, let heading, _, let ground) = news("8DA05F219B06B6AF189400CBC33F") else { return XCTFail() }
        XCTAssertEqual(air!, 375 * 1.852, accuracy: 0.1); XCTAssertEqual(heading!, 243.98, accuracy: 0.01); XCTAssertFalse(ground)
        guard case .place(false, let y0, let x0, let h, false, _, _) = news("8D40621D58C382D690C8AC2863A7"), case .place(true, let y1, let x1, _, false, _, _) = news("8D40621D58C386435CC412692AD6") else { return XCTFail() }
        XCTAssertEqual(h!, 38_000 * 0.3048, accuracy: 0.1)
        let p = ModeS.place(even: (y0, x0), odd: (y1, x1), latestIsOdd: false)!
        XCTAssertEqual(p.0, 52.2572, accuracy: 0.0001); XCTAssertEqual(p.1, 3.91937, accuracy: 0.0001)
        XCTAssertEqual(ModeS.news(bytes("20001838CA3804")), .height(38_000 * 0.3048))
    }
    func testPlacesComeBackAsTheyWereSent() {
        var undecided = 0
        for _ in 0..<5_000 {
            let y = Double.random(in: -86...86), x = Double.random(in: -180...179.99), feet = Int.random(in: 0...1_800) * 25
            guard case .place(_, let y0, let x0, let h, _, _, _) = ModeS.news(ModeS.position(1, y, x, feet: feet, isOdd: false)), case .place(_, let y1, let x1, _, _, _, _) = ModeS.news(ModeS.position(1, y, x, feet: feet, isOdd: true)) else { return XCTFail() }
            XCTAssertEqual(h!, Double(feet) * 0.3048, accuracy: 0.01)
            // Where the number of zones changes, the two may fall on different sides. Then there is no answer, and the next pair is needed.
            guard let both = ModeS.place(even: (y0, x0), odd: (y1, x1), latestIsOdd: Bool.random()) else { undecided += 1; continue }
            let one = ModeS.place((y1, x1), isOdd: true, near: (y + 0.5, x))!
            XCTAssertLessThan(Craft.distance(both, (y, x)), 0.02); XCTAssertLessThan(Craft.distance(one, (y, x)), 0.02)
        }
        XCTAssertLessThan(undecided, 5)
    }
    /// How many of these bursts are read, and whether any is wrong. `snr` is for the whole width of the receiver.
    private func read(_ snr: Double) -> (Double, wrong: Int) {
        let rate = RTLSource.rate, n = Int(rate / 10), ear = PlaneReceiver(rate: rate), a = pow(10, snr / 20)
        var sent = 0, right = 0, wrong = 0
        for _ in 0..<6 {
            var re = (0..<n).map { _ in 0.7071 * gaussian() }, im = (0..<n).map { _ in 0.7071 * gaussian() }, when = 0.001, all: [ModeS.News] = []
            while when < 0.099 {
                let m = Bool.random() ? ModeS.position(0xF0D000 + .random(in: 0..<10), 52, 13, feet: 30_000, isOdd: true) : ModeS.motion(0xF0D000 + .random(in: 0..<10), east: 300, north: -200, climb: 640)
                all.append(ModeS.news(m)); sent += 1
                let begin = when * rate, phase = Double.random(in: 0...6.28), spin = Double.random(in: -0.5...0.5)
                for p in ModeS.pulses(m) {
                    let from = begin + p.lowerBound * rate / 1e6, to = begin + p.upperBound * rate / 1e6
                    for i in Int(from)...Int(to) { let s = min(Double(i + 1), to) - max(Double(i), from); if s > 0 { re[i] += a * s * cos(phase + spin * Double(i)); im[i] += a * s * sin(phase + spin * Double(i)) } }
                }
                when += Double.random(in: 0.0003...0.002)
            }
            for h in ear.process(IQ(re: re.map(Float.init), im: im.map(Float.init)), at: Date()) { if all.contains(h.news) { right += 1 } else { wrong += 1 } }
        }
        return (Double(right) / Double(sent), wrong)
    }
    func testBurstsAreReadInNoise() {
        let strong = read(25), weak = read(13), none = read(-60)
        XCTAssertGreaterThan(strong.0, 0.97); XCTAssertEqual(strong.wrong, 0)
        XCTAssertGreaterThan(weak.0, 0.7); XCTAssertEqual(weak.wrong, 0)
        XCTAssertEqual(none.0, 0); XCTAssertEqual(none.wrong, 0)
    }
    /// On the air this happened twice in 100 seconds.
    func testAPlaneHeardOnceIsNotShown() {
        var planes = Planes()
        let start = Date()
        func hear(_ id: UInt32, _ t: Double, name: String? = nil) { planes.add(.init(id: id, news: name.map { .name($0, nil) } ?? .seen, snr: 8, time: start.addingTimeInterval(t))) }
        hear(1, 0, name: "DEMO1"); hear(2, 0.1)
        XCTAssertTrue(planes.all.isEmpty)
        hear(1, 0.5)
        XCTAssertEqual(planes.all.count, 1); XCTAssertEqual(planes.all[1]?.name, "DEMO1"); XCTAssertEqual(planes.all[1]?.messages, 2)
        planes.forget(before: start.addingTimeInterval(0.3)); hear(2, 300)
        XCTAssertNil(planes.all[2])
    }
    func testAWrongPlaceDoesNotStay() {
        var planes = Planes()
        let start = Date()
        func hear(_ y: Double, _ x: Double, _ t: Double) { for odd in [false, true] { planes.add(.init(id: 1, news: ModeS.news(ModeS.position(1, y, x, feet: 10_000, isOdd: odd)), snr: 20, time: start.addingTimeInterval(t + (odd ? 0.5 : 0)))) } }
        hear(52, 13, 0); hear(52.01, 13, 5)
        XCTAssertEqual(planes.all[1]!.latitude!, 52.01, accuracy: 0.001)
        hear(54, 13, 6)         // nobody flies 200 km in a second
        XCTAssertEqual(planes.all[1]!.latitude!, 52.01, accuracy: 0.001)
        hear(54, 13, 7); hear(54, 13, 8)        // unless it was the first place that was wrong
        XCTAssertEqual(planes.all[1]!.latitude!, 54, accuracy: 0.001)
    }

    /// Near a wrong place every other message seems right, because the zones of the two grids differ by only some 11 km.
    /// So a plane whose first message was garbled stayed hundreds of kilometres off for minutes.
    func testAPlaneInTheWrongZoneLeavesIt() throws {
        var planes = Planes()
        let start = Date()
        func hear(_ odd: Bool, _ t: Double, garbled: Int = 0) {
            guard case .place(_, let y, let x, let h, _, _, _) = ModeS.news(ModeS.position(1, 45 + t * 0.002, 9, feet: 30_000, isOdd: odd)) else { return XCTFail() }
            planes.add(.init(id: 1, news: .place(isOdd: odd, (y + garbled) & 0x1FFFF, x, height: h, isOnGround: false, speed: nil, course: nil), snr: 20, time: start.addingTimeInterval(t)))
        }
        hear(false, 0, garbled: 2_300); hear(true, 0.5)
        XCTAssertGreaterThan(try XCTUnwrap(planes.all[1]?.latitude), 50)
        for k in 2..<20 { hear(k % 2 == 1, Double(k) / 2) }
        XCTAssertEqual(try XCTUnwrap(planes.all[1]?.latitude), 45.019, accuracy: 0.001)
        // One garbled message among good ones changes nothing.
        hear(false, 10, garbled: 2_300)
        XCTAssertEqual(try XCTUnwrap(planes.all[1]?.latitude), 45.019, accuracy: 0.001)
    }

    /// On the ground the zones are a quarter as wide, so something nearby has to tell which quarter. Where no other plane
    /// has a place yet, that is the receiver.
    func testAPlaneOnTheGroundIsPlacedNearHome() throws {
        defer { Planes.home = nil }
        func grid(_ v: Double, _ zone: Double) -> Int { let z = v / zone; return Int(((z - z.rounded(.down)) * 131_072).rounded()) & 0x1FFFF }
        func placed(_ y: Double, _ x: Double) -> Craft? {
            var planes = Planes()
            for odd in [false, true] {
                let news = ModeS.News.place(isOdd: odd, grid(y, 90 / (odd ? 59 : 60)), grid(x, 90 / Double(max(1, ModeS.zones(y) - (odd ? 1 : 0)))), height: nil, isOnGround: true, speed: 20, course: nil)
                planes.add(.init(id: 7, news: news, snr: 20, time: Date(timeIntervalSince1970: odd ? 1_800_000_001 : 1_800_000_000)))
            }
            return planes.all[7]
        }
        for (y, x) in [(52.36, 13.51), (-33.95, 151.18), (40.64, -73.78)] {
            Planes.home = (y + 0.2, x - 0.3)
            let c = try XCTUnwrap(placed(y, x))
            XCTAssertEqual(try XCTUnwrap(c.latitude), y, accuracy: 0.001); XCTAssertEqual(try XCTUnwrap(c.longitude), x, accuracy: 0.001)
        }
        Planes.home = nil
        XCTAssertNil(placed(52.36, 13.51)?.latitude)
    }

    /// A made-up plane flying south at 781 km/h, heard so weakly that its two messages come 28 seconds apart. Read as they are,
    /// they give a place in the wrong zone; moved on by the plane's speed, the right one.
    func testAWeakPlaneIsPlacedFromMessagesFarApart() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        Planes.home = (46.0, 2.0); defer { Planes.home = nil }
        var tried = 0
        for latitude in stride(from: 46.30, through: 46.95, by: 0.013) {
            let fly = Globe(latitude: latitude, longitude: 2.4), later = fly.going(180, km: 781 * 28 / 3_600)
            let even = ModeS.news(ModeS.position(7, fly.latitude, fly.longitude, feet: 29_500, isOdd: false)), odd = ModeS.news(ModeS.position(7, later.latitude, later.longitude, feet: 29_500, isOdd: true))
            guard case .place(_, let y0, let x0, _, _, _, _) = even, case .place(_, let y1, let x1, _, _, _, _) = odd else { return XCTFail() }
            let plain = ModeS.place(even: (y0, x0), odd: (y1, x1), latestIsOdd: true)
            guard plain.map({ Craft.distance($0, (later.latitude, later.longitude)) > 100 }) ?? true else { continue }
            tried += 1
            var planes = Planes()
            func hear(_ news: ModeS.News, _ t: Double) { planes.add(.init(id: 7, news: news, snr: 9, time: start.addingTimeInterval(t))) }
            hear(.motion(speed: 781, course: 180, climb: nil), 0); hear(.motion(speed: 781, course: 180, climb: nil), 0.5)
            hear(even, 0)
            XCTAssertNil(planes.all[7]?.latitude)
            hear(odd, 28)
            let c = try XCTUnwrap(planes.all[7])
            XCTAssertLessThan(Craft.distance((try XCTUnwrap(c.latitude), try XCTUnwrap(c.longitude)), (later.latitude, later.longitude)), 0.1, "\(latitude)")
            XCTAssertEqual(c.unread, 1)
        }
        XCTAssertGreaterThan(tried, 3, "some of these would have been read wrong without moving the older message")
    }
    /// Up to two minutes apart, if the plane flew straight all the while.
    func testAPlaneFlyingStraightIsPlacedFromMessagesTwoMinutesApart() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000), fly = Globe(latitude: 46.9, longitude: 2.4), later = fly.going(181, km: 781 * 110 / 3_600)
        Planes.home = (46.0, 2.0); defer { Planes.home = nil }
        func placed(_ courses: [Double], overGround: Bool = true) -> Craft? {
            var planes = Planes()
            func hear(_ news: ModeS.News, _ t: Double) { planes.add(.init(id: 7, news: news, snr: 9, time: start.addingTimeInterval(t))) }
            for (k, d) in courses.enumerated() { hear(.motion(speed: 781, course: d, climb: nil, overGround: overGround), Double(k) * 108 / Double(courses.count - 1)) }
            hear(ModeS.news(ModeS.position(7, fly.latitude, fly.longitude, feet: 29_500, isOdd: false)), 0)
            hear(ModeS.news(ModeS.position(7, later.latitude, later.longitude, feet: 29_500, isOdd: true)), 110)
            return planes.all[7]
        }
        let straight = try XCTUnwrap(placed([180, 181.5, 180.5, 182]))
        XCTAssertLessThan(Craft.distance((try XCTUnwrap(straight.latitude), try XCTUnwrap(straight.longitude)), (later.latitude, later.longitude)), 1)
        XCTAssertNil(placed([180, 186, 192, 198])?.latitude, "turning")
        XCTAssertNil(placed([181, 181, 181], overGround: false)?.latitude, "through the air, which the wind changes")
        XCTAssertNil(placed([181])?.latitude, "too little said in between")
    }
    func testWithoutMotionOrHomeMessagesFarApartStayUnread() {
        let start = Date(timeIntervalSince1970: 1_800_000_000), fly = Globe(latitude: 46.9, longitude: 2.4), later = fly.going(180, km: 5.4)
        for (home, motion) in [((46.0, 2.0), false), (nil, true)] as [((Double, Double)?, Bool)] {
            Planes.home = home; defer { Planes.home = nil }
            var planes = Planes()
            func hear(_ news: ModeS.News, _ t: Double) { planes.add(.init(id: 7, news: news, snr: 9, time: start.addingTimeInterval(t))) }
            if motion { hear(.motion(speed: 781, course: 180, climb: nil), 0) } else { hear(.seen, 0) }
            hear(ModeS.news(ModeS.position(7, fly.latitude, fly.longitude, feet: 29_500, isOdd: false)), 0)
            hear(ModeS.news(ModeS.position(7, later.latitude, later.longitude, feet: 29_500, isOdd: true)), 25)
            XCTAssertNil(planes.all[7]?.latitude); XCTAssertEqual(planes.all[7]?.unread, 2)
        }
    }
    /// If the plane turned, the guess of where the older message would be is wrong. A guess wrong by a zone is far away and refused.
    func testAPlaceTooFarFromHomeIsRefused() {
        let start = Date(timeIntervalSince1970: 1_800_000_000), fly = Globe(latitude: 46.9, longitude: 2.4)
        Planes.home = (46.0, 2.0); defer { Planes.home = nil }
        var planes = Planes()
        func hear(_ news: ModeS.News, _ t: Double) { planes.add(.init(id: 7, news: news, snr: 9, time: start.addingTimeInterval(t))) }
        // It says it flies north at 5,000 km/h, which moves the older message by 35 km, more than half a zone's worth of error.
        hear(.motion(speed: 5_000, course: 0, climb: nil), 0)
        hear(ModeS.news(ModeS.position(7, fly.latitude, fly.longitude, feet: 29_500, isOdd: false)), 0)
        hear(ModeS.news(ModeS.position(7, fly.latitude, fly.longitude, feet: 29_500, isOdd: true)), 25)
        if let y = planes.all[7]?.latitude, let x = planes.all[7]?.longitude { XCTAssertLessThan(Craft.distance((46, 2), (y, x)), Planes.reach) }
    }
    func testAMessageMovesOnItsGrid() {
        for odd in [false, true] {
            let start = Globe(latitude: 47.0, longitude: 8.0), end = start.going(30, km: 12)
            let a = ModeS.news(ModeS.position(1, start.latitude, start.longitude, feet: 30_000, isOdd: odd)), b = ModeS.news(ModeS.position(1, end.latitude, end.longitude, feet: 30_000, isOdd: odd))
            guard case .place(_, let y0, let x0, _, _, _, _) = a, case .place(_, let y1, let x1, _, _, _, _) = b else { return XCTFail() }
            let m = ModeS.moved((y0, x0), isOdd: odd, north: 12 * cos(30 * .pi / 180), east: 12 * sin(30 * .pi / 180), latitude: 47)!
            XCTAssertLessThan(abs(m.0 - y1), 40); XCTAssertLessThan(abs(m.1 - x1), 40)
        }
    }

    /// At a pole a kilometre east is a great many degrees, and a garbled message can say a plane is exactly there.
    func testAMoveAtThePoleDoesNoHarm() {
        for latitude in [90.0, -90, 89.999_999, -89.999_999] { for odd in [false, true] { for east in [1.0, -357, 1e9] {
            guard let m = ModeS.moved((65_536, 131_071), isOdd: odd, north: 357, east: east, latitude: latitude) else { return XCTFail() }
            XCTAssert((0..<131_072).contains(m.0) && (0..<131_072).contains(m.1))
        } } }
        XCTAssertNil(ModeS.moved((0, 0), isOdd: false, north: 0, east: .infinity, latitude: 47))
        XCTAssertNil(ModeS.moved((0, 0), isOdd: true, north: .nan, east: 0, latitude: 47))
    }

    func testDistanceAndDirectionFromHere() {
        var c = Craft(id: "F0D001", kind: .plane)
        c.measure(from: Globe("52, 13")); XCTAssertNil(c.away)
        c.move(to: 53, 13, at: Date()); c.measure(from: Globe("52, 13"))
        XCTAssertEqual(c.away!.distance, 111.2, accuracy: 0.2); XCTAssertEqual(c.away!.direction, 0, accuracy: 0.01)
        c.move(to: 52, 12, at: Date()); c.measure(from: Globe("52, 13"))
        XCTAssertEqual(c.away!.distance, 68.5, accuracy: 0.2); XCTAssertEqual(c.away!.direction, 270.4, accuracy: 0.1)
        // Over the date line.
        c.move(to: 0, -179, at: Date()); c.measure(from: Globe("0, 179"))
        XCTAssertEqual(c.away!.distance, 222.4, accuracy: 0.4); XCTAssertEqual(c.away!.direction, 90, accuracy: 0.01)
        c.measure(from: nil); XCTAssertNil(c.away)
    }

    // MARK: Ships

    /// Examples from "AIVDM/AIVDO protocol decoding" by Eric S. Raymond, in their usual text form.
    func testPublishedMessagesOfShips() {
        func news(_ s: String) -> (id: Int, news: [AIS.News])? {
            let bits = s.utf8.flatMap { c -> [UInt8] in var v = Int(c) - 48; if v > 40 { v -= 8 }; return (0..<6).reversed().map { UInt8(v >> $0 & 1) } }
            return AIS.news(stride(from: 0, to: bits.count / 8 * 8, by: 8).map { bits[$0..<$0 + 8].reduce(0) { $0 << 1 | $1 } })
        }
        let a = news("177KQJ5000G?tO`K>RA1wUbN0TKH")!
        XCTAssertEqual(a.id, 477_553_000)
        guard case .place(let y, let x, let v, let c, let doing, _) = a.news[0] else { return XCTFail() }
        XCTAssertEqual(y!, 47.58283, accuracy: 1e-5); XCTAssertEqual(x!, -122.34583, accuracy: 1e-5); XCTAssertEqual(v, 0); XCTAssertEqual(c, 51); XCTAssertEqual(doing, "Moored")
        let b = news("55?MbV02;H;s<HtKR20EHE:0@T4@Dn2222222216L961O5Gf0NSQEp6ClRp888888888880")!
        XCTAssertEqual(b.id, 351_759_000)
        XCTAssertEqual(b.news, [.details(name: "EVER DIADEM", call: "3FOF8", type: "Cargo ship", destination: "NEW YORK", draught: 12.2)])
    }
    func testAShipLeavesAWrongPlace() {
        var ships = Ships()
        let start = Date()
        func hear(_ y: Double, _ t: Double) { let m = AIS.news(AIS.position(200_000_001, y, 12, knots: 10, course: 0))!; ships.add(.init(id: m.id, news: m.news, snr: 20, time: start.addingTimeInterval(t))) }
        hear(54, 0); hear(56, 5)
        XCTAssertEqual(ships.all[200_000_001]!.latitude!, 54, accuracy: 0.001)
        hear(56, 10); hear(56, 15)
        XCTAssertEqual(ships.all[200_000_001]!.latitude!, 56, accuracy: 0.001)
    }
    /// A ship that is asked for the time answers with a message built like that of a station on land. It made a buoy of the ship.
    func testAShipThatTellsTheTimeStaysAShip() {
        func time(_ type: Int, _ id: Int) -> [UInt8] {
            ModeS.packed([(type, 6), (0, 2), (id, 30), (2_026, 14), (12, 4), (22, 5), (10, 5), (0, 6), (0, 6), (1, 1), (12 * 600_000, 28), (Int(54.001 * 600_000), 27), (1, 4), (0, 30)])
        }
        var ships = Ships()
        let start = Date()
        func hear(_ b: [UInt8], _ t: Double) { let m = AIS.news(b)!; ships.add(.init(id: m.id, news: m.news, snr: 20, time: start.addingTimeInterval(t))) }
        hear(AIS.position(200_000_001, 54, 12, knots: 10, course: 90), 0); hear(time(11, 200_000_001), 10)
        let ship = ships.all[200_000_001]!
        XCTAssertEqual(ship.kind, .ship); XCTAssertEqual(ship.latitude!, 54.001, accuracy: 1e-5)
        XCTAssertEqual(ship.speed, 18.52); XCTAssertEqual(ship.course, 90)          // it says nothing about these
        hear(time(4, 2_000_001), 20)
        XCTAssertEqual(ships.all[2_000_001]!.kind, .mark); XCTAssertEqual(ships.all[2_000_001]!.latitude!, 54.001, accuracy: 1e-5)
    }
    /// The same noise each time, because once in a while the checksum fits by accident.
    private struct Dice: RandomNumberGenerator {
        var seed: UInt64
        mutating func next() -> UInt64 { seed &+= 0x9E37_79B9_7F4A_7C15; var z = seed; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return z ^ (z >> 31) }
        mutating func noise() -> Double { (-2 * log(Double.random(in: 1e-300..<1, using: &self))).squareRoot() * cos(2 * .pi * Double.random(in: 0..<1, using: &self)) }
    }
    private func shipsRead(_ snr: Double, off: Double) -> (Int, wrong: Int) {
        var dice = Dice(seed: 1)
        let ear = ShipReceiver(offset: -75_000), a = (pow(10, snr / 10) * 12_500 / Rate.radio).squareRoot()
        var right = 0, wrong = 0, clock = Date()
        let kinds = [AIS.details(200_000_001, name: "DEMO FERRY", type: 60, destination: "NOWHERE"), AIS.position(200_000_001, 54.3, 12.1, knots: 11, course: 200)], want = kinds.map { AIS.news($0)!.news }
        for k in 0..<30 {
            clock += 1      // the same message again at once would be taken for an echo
            let m = kinds[k % 3 == 0 ? 0 : 1]
            let wave = AIS.sound(m, rate: Rate.radio), n = Rate.block * 8, begin = Int.random(in: 0..<n - wave.count, using: &dice)
            var re = (0..<n).map { _ in 0.7071 * dice.noise() }, im = (0..<n).map { _ in 0.7071 * dice.noise() }, turn = 0.0
            for (i, v) in wave.enumerated() { turn += (v - 75_000 + off) / Rate.radio; re[begin + i] += a * cos(2 * .pi * turn); im[begin + i] += a * sin(2 * .pi * turn) }
            for b in stride(from: 0, to: n, by: Rate.block) {
                clock += 0.01
                for h in ear.process(IQ(re: re[b..<b + Rate.block].map(Float.init), im: im[b..<b + Rate.block].map(Float.init)), at: clock) { if want.contains(h.news) { right += 1 } else { wrong += 1 } }
            }
        }
        return (right, wrong)
    }
    func testShipsAreReadInNoise() {
        for off in [0.0, -700, 700] {
            let strong = shipsRead(20, off: off), weak = shipsRead(15, off: off)
            XCTAssertEqual(strong.0, 30); XCTAssertEqual(strong.wrong, 0)
            XCTAssertGreaterThan(weak.0, 20); XCTAssertEqual(weak.wrong, 0)
        }
        XCTAssertEqual(shipsRead(-60, off: 0).0, 0)
    }

    /// About once in half an hour the checksum fits in noise. Nobody should see a ship then.
    func testAShipAsWeakAsNoiseWaitsForItsSecondMessage() {
        var ships = Ships()
        let start = Date(), details = AIS.news(AIS.details(200_000_001, name: "DEMO FERRY", type: 60, destination: "NOWHERE"))!, position = AIS.news(AIS.position(200_000_001, 54.3, 12.1, knots: 11, course: 200))!
        ships.add(.init(id: details.id, news: details.news, snr: 0.6, time: start))
        XCTAssertTrue(ships.all.isEmpty)
        ships.forget(before: start.addingTimeInterval(-600))
        ships.add(.init(id: position.id, news: position.news, snr: 0.4, time: start.addingTimeInterval(8)))
        XCTAssertEqual(ships.all[200_000_001]?.name, "DEMO FERRY"); XCTAssertEqual(ships.all[200_000_001]?.messages, 2)
        ships.add(.init(id: 200_000_002, news: position.news, snr: 0.6, time: start))
        ships.forget(before: start.addingTimeInterval(1))
        ships.add(.init(id: 200_000_002, news: position.news, snr: 0.6, time: start.addingTimeInterval(700)))
        XCTAssertNil(ships.all[200_000_002])
        ships.add(.init(id: 200_000_003, news: position.news, snr: 6, time: start))
        XCTAssertNotNil(ships.all[200_000_003])
    }
    func testOnlyKindsOfMessagesThatExist() {
        XCTAssertNil(AIS.news([UInt8](repeating: 0x01, count: 21)))
        XCTAssertNil(AIS.news([0xFC] + [UInt8](repeating: 0x11, count: 20)))
    }

    // MARK: The made-up traffic, from the antenna to the list

    func testDemoPlanesArriveWhereTheyAre() {
        let radio = DemoSource(realtime: false), rate = radio.tuneToPlanes()!, ear = PlaneReceiver(rate: rate), start = Date()
        var planes = Planes()
        for i in 0..<1_200 { let t = start.addingTimeInterval(Double(i) * 0.01); for h in ear.process(radio.read()!, at: t) { planes.add(h) } }
        XCTAssertEqual(Set(planes.all.values.compactMap(\.name)), ["DEMO1", "DEMO2", "FAKE7", "NOWHERE", "UPNDOWN"])
        let one = planes.all[0xF0D001]!
        XCTAssertEqual(one.latitude!, 26.1, accuracy: 0.01); XCTAssertEqual(one.longitude!, -79.19, accuracy: 0.03)
        XCTAssertEqual(one.height!, 36_000 * 0.3048, accuracy: 1); XCTAssertEqual(one.course!, 81.9, accuracy: 0.2); XCTAssertEqual(one.type, "Airliner")
        XCTAssertGreaterThan(one.track.count, 1)
        // Back to everything else afterwards.
        radio.tune(99_800_000)
        XCTAssertEqual(radio.read()!.count, Rate.block)
    }
    func testDemoShipsArriveWhereTheyAre() {
        // Somewhere else first: the ships must not all send at once when somebody comes to listen late.
        let radio = DemoSource(realtime: false), ears = AIS.channels.map { ShipReceiver(offset: $0 - CraftWatch.sea) }, start = Date()
        radio.tune(99_800_000)
        for _ in 0..<3_000 { _ = radio.read() }
        radio.tune(CraftWatch.sea)
        var ships = Ships()
        for i in 0..<4_000 { let x = radio.read()!; for h in ears.flatMap({ $0.process(x, at: start.addingTimeInterval(Double(i) * 0.01)) }) { ships.add(h) } }
        XCTAssertEqual(Set(ships.all.values.compactMap(\.name)), ["DEMO FERRY", "SINE WAVE", "NOT A SHIP", "MADE UP", "DEMO BUOY"])
        let one = ships.all[200_000_001]!
        XCTAssertEqual(one.latitude!, 26.05, accuracy: 0.01); XCTAssertEqual(one.type, "Passenger ship"); XCTAssertEqual(one.destination, "NOWHERE"); XCTAssertEqual(one.speed!, 18.5 * 1.852, accuracy: 0.1)
        XCTAssertEqual(ships.all[992_000_001]!.kind, .mark)
    }
}
