import XCTest

/// Looking for a thermometer by how strongly it arrives.
final class FinderTests: XCTestCase {
    /// A receiver with 8 bits beside a thermometer that sends every 6 seconds. Nothing waits for real time.
    private final class Room: RadioSource {
        let title = "", coverage = [0...2e9 as ClosedRange<Double>]
        /// How strong the thermometer arrives at a moment, dB below full scale when the receiver is turned all the way up.
        var level: (Double) -> Float
        /// Others that send now and then: when, how strong.
        var others: [(at: Double, level: Float)] = []
        var canTurn = true
        /// The real steps differ a little from what the tables say.
        private let error: [Float] = [0, 1.2, -0.8, 1.5, -1.5, 0.7, -1]
        private(set) var clock = 0.0, at = 0, turns: [(at: Double, to: Int)] = []
        private let mine = Sensors.rubicson(id: 77, channel: 1, temperature: 20.5), other = Sensors.prologue(id: 9, channel: 2, temperature: 3, humidity: 70)
        init(_ level: @escaping (Double) -> Float) { self.level = level }
        func tune(_ hz: Double) {}
        func close() {}
        func tuneToSensors(converted: Double?) -> Bool { at = 0; return true }
        func turn(to r: Reach) -> Bool {
            guard canTurn else { return false }
            at = Reach.all.firstIndex(of: r)!; turns.append((clock, at))
            clock += 0.04                                        // what is lost while it settles
            return true
        }
        static let every = 6.0
        private func add(_ p: [Pulse], from begin: Double, _ amplitude: Float, _ x: inout IQ) {
            var edge = begin
            for q in p {
                let a = max(0, Int((edge - clock) * Rate.radio)), b = min(x.count, Int((edge + q.on / 1e6 - clock) * Rate.radio))
                for i in stride(from: a, to: b, by: 1) {
                    let phase = 2 * Double.pi * (8_000 - PulseCatcher.offset) * (clock + Double(i) / Rate.radio)
                    x.re[i] += amplitude * Float(cos(phase)); x.im[i] += amplitude * Float(sin(phase))
                }
                edge += (q.on + q.off) / 1e6
                if edge > clock + 0.01 { break }
            }
        }
        func read() -> IQ? {
            let n = Rate.block, down = canTurn ? Reach.all[at].down + error[at] : 0, gain = pow(10, -down / 20)
            var x = IQ(re: [Float](repeating: 0, count: n), im: [Float](repeating: 0, count: n))
            let noise: Float = 0.012
            for i in 0..<n { x.re[i] = .random(in: -noise...noise) + .random(in: -noise...noise); x.im[i] = .random(in: -noise...noise) + .random(in: -noise...noise) }
            let round = ((clock - 1) / Self.every).rounded(.down)
            if round >= 0, clock - 1 - round * Self.every < 1.5 { add(mine, from: 1 + round * Self.every, pow(10, level(clock) / 20), &x) }
            for o in others where clock > o.at - 0.01 && clock < o.at + 1.5 { add(other, from: o.at, pow(10, o.level / 20), &x) }
            let makeUp = canTurn ? Reach.all[at].makeUp : 1
            func number(_ v: Float) -> Float { (max(0, min(255, (127.5 + 128 * v * gain + .random(in: -0.5...0.5)).rounded())) - 127.5) / 128 * makeUp }
            for i in 0..<n { x.re[i] = number(x.re[i]); x.im[i] = number(x.im[i]) }
            clock += 0.01
            return x
        }
    }
    private static let key = "Rubicson type 77 1"
    /// What is reported at which time.
    private func search(_ room: Room, seconds: Double) -> [(at: Double, strength: Float, isCut: Bool)] {
        var heard: [(Double, Float, Bool)] = []
        let homing = Homing(Self.key, every: Room.every) { if case .heard(let s, let cut) = $0 { heard.append((room.clock, s, cut)) } }
        XCTAssertTrue(PulseCatcher.listen(room, for: homing, until: { room.clock > seconds }, burst: { _ in }, tyre: { _ in }))
        return heard
    }
    /// 1.2 is a typical share of the noise within the sensors' 220 kHz, so strengths are compared with each other only.
    private func errors(_ h: [(at: Double, strength: Float, isCut: Bool)], _ room: Room) -> [Float] {
        let off = h.map { $0.strength - room.level($0.at) }, middle = off.sorted()[off.count / 2]
        return off.map { abs($0 - middle) }
    }

    func testKeyIsWhatTheListUses() {
        XCTAssertEqual(Reading(model: "Rubicson type", id: 77, channel: 1, temperature: 20).key, Self.key)
    }
    func testStepsAreInOrder() {
        let d = Reach.all.map(\.down)
        XCTAssertEqual(d[0], 0); XCTAssertEqual(Reach.all[0].makeUp, 1)
        for (a, b) in zip(d, d.dropFirst()) { XCTAssertTrue((8...16).contains(b - a), "\(a) \(b)") }
    }
    /// From the other end of the house to a hand's breadth away: the number has to grow all the way, by the right amount.
    func testStrengthGrowsAllTheWay() {
        let room = Room { Float(-25 + 10 * (($0 - 1) / Room.every).rounded(.down)) }      // 10 dB more each time
        let h = search(room, seconds: 8 * Room.every)
        XCTAssertEqual(h.count, 8)
        for e in errors(h, room) { XCTAssertLessThan(e, 3.5) }
        for (a, b) in zip(h, h.dropFirst()) { XCTAssertGreaterThan(b.strength, a.strength + 5) }
        XCTAssertFalse(h.contains(where: \.isCut))
    }
    /// Put straight beside it, the first transmission already counts.
    func testSuddenlyCloseIsMeasuredAtOnce() {
        let room = Room { $0 < 2 * Room.every ? -20 : 30 }
        let h = search(room, seconds: 4 * Room.every)
        XCTAssertEqual(h.count, 4)
        for e in errors(h, room) { XCTAssertLessThan(e, 3.5) }
        XCTAssertFalse(h.contains(where: \.isCut))
    }
    /// And when the receiver is carried away, it has to be turned up again.
    func testComesBackWhenCarriedAway() {
        let room = Room { $0 < 3 * Room.every ? 35 : -28 }
        let h = search(room, seconds: 12 * Room.every)
        XCTAssertGreaterThanOrEqual(h.count, 8)
        XCTAssertEqual(h.last!.strength - h[1].strength, -63, accuracy: 5)
    }
    func testTooStrongIsSaid() {
        let room = Room { _ in 75 }
        XCTAssertEqual(search(room, seconds: 3 * Room.every).last?.isCut, true)
    }
    /// A neighbour's strong one turns the receiver down only while it sends.
    func testOthersDontSpoilIt() {
        let room = Room { _ in -25 }
        room.others = [(3.5, 25), (9.5, 25), (15.5, 25)]
        let h = search(room, seconds: 5 * Room.every)
        XCTAssertEqual(h.count, 5)
        for e in errors(h, room) { XCTAssertLessThan(e, 2) }
        XCTAssertFalse(room.turns.isEmpty)
    }
    func testReceiversThatCantBeTurned() {
        let room = Room { _ in -25 }
        room.canTurn = false
        XCTAssertEqual(search(room, seconds: 3 * Room.every).count, 3)
    }

    func testRhythm() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var r = Rhythm()
        XCTAssertNil(r.every); XCTAssertNil(r.next(after: start))
        for k in [0.0, 1, 2, 4, 5, 8] { r.add(start + 57 * k); r.add(start + 57 * k + 0.8) }      // some missed, each sent twice
        XCTAssertEqual(r.every!, 57, accuracy: 0.5)
        let last = start + 57 * 8
        XCTAssertEqual(r.next(after: last + 10)!, 47, accuracy: 0.5)
        XCTAssertEqual(r.next(after: last + 58)!, 0, accuracy: 0.5)
        XCTAssertEqual(r.next(after: last + 67)!, 47, accuracy: 0.5)
        XCTAssertEqual(r.missed(by: last + 58), 0); XCTAssertEqual(r.missed(by: last + 60), 1); XCTAssertEqual(r.missed(by: last + 120), 2)
        for s in stride(from: 0.0, to: 400, by: 0.5) { XCTAssertTrue((0...57.5).contains(r.next(after: last + s)!), "\(s)") }
    }
    func testPlacesAreCompared() {
        var h = Hunt(key: Self.key), t = Date(timeIntervalSince1970: 1_800_000_000)
        func hear(_ s: Float, cut: Bool = false) { t += 57; h.heard(.init(strength: s, isCut: cut), at: t) }
        XCTAssertEqual(h.verdict, .waiting)
        h.move()
        XCTAssertEqual(h.places.count, 1, "nothing was heard there yet")
        hear(30); hear(33); hear(12)                             // one stray
        XCTAssertEqual(h.verdict, .onePlace); XCTAssertEqual(h.places[0].strength, 30)
        h.move(); h.rename(2, "Drawer"); hear(33)
        guard case .open(let a, _, let by) = h.verdict else { return XCTFail("\(h.verdict)") }
        XCTAssertEqual(a.name, "Drawer"); XCTAssertEqual(by, 3)
        h.move(); hear(48)
        guard case .clear(let best, let more) = h.verdict else { return XCTFail("\(h.verdict)") }
        XCTAssertEqual(best.name, "Place 3"); XCTAssertEqual(more, 15)
        h.goBack(to: 1); hear(31); XCTAssertEqual(h.places[0].heard.count, 4); XCTAssertEqual(h.places[0].strength, 30.5)
        h.move(); h.move(); XCTAssertEqual(h.places.count, 4)
        hear(70, cut: true); XCTAssertEqual(h.verdict, .tooStrong)
        h.startAgain(); XCTAssertEqual(h.places.count, 1); XCTAssertEqual(h.verdict, .waiting); XCTAssertEqual(h.rhythm.every!, 57, accuracy: 0.5)
    }
}
