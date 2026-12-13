import XCTest

final class BeaconTests: XCTestCase {
    private let list = AircraftBeacons("""
    CHI\tVOR-DME\t114100\t45.0\t12.0\tIT\tSouth
    CHI\tVOR-DME\t114100\t-33.0\t-70.0\tCL\tFar away
    NRT\tVOR\t113000\t46.0\t12.5\tIT\tNorth
    AB\tNDB\t350.5\t45.5\t11.0\tIT\tSmall
    broken line
    """)
    private func signal(_ hz: Double, _ m: Mode, _ station: String?, _ c: Category = .beacon, text: String? = nil) -> Signal {
        Signal(id: "\(hz)", hz: hz, mode: m, name: "x", band: "y", category: c, snr: 20, firstSeen: Date(), lastSeen: Date(), station: station, text: text)
    }

    func testAircraftBeaconsAreFoundByNameAndFrequency() {
        XCTAssertEqual(list.count, 4)
        XCTAssertEqual(list.find("AB", hz: 350_900).map(\.name), ["Small"])
        XCTAssertTrue(list.find("AB", hz: 360_000).isEmpty)
        let b = Beacons.places([signal(114.1e6, .am, "CHI"), signal(113e6, .am, "NRT"), signal(112e6, .am, "QQQ")], project: [:], list: list).filter { $0.kind == .aircraft }
        XCTAssertEqual(Set(b.map(\.id)), ["CHI", "NRT"])
        XCTAssertEqual(b.first { $0.id == "CHI" }?.latitude, 45)            // the one near the other beacon, not the one in Chile
        // Alone, it could be either.
        XCTAssertTrue(Beacons.places([signal(114.1e6, .am, "CHI")], project: [:], list: list).filter { $0.kind == .aircraft }.isEmpty)
        XCTAssertGreaterThan(AircraftBeacons.shared.count, 10_000)
    }

    func testOtherBeaconsHaveTheirPlaces() {
        let b = Beacons.places([signal(9.996e6, .cw, nil), signal(10.14e6, .cw, nil, .ham, text: "VVV DE I1XYZ/B JN45FK 5W")], project: ["OH2B": .init(at: Date(), hz: 14.1e6, snr: 12)], list: list)
        XCTAssertEqual(Set(b.filter { $0.heard != nil }.map(\.id)), ["RWM", "OH2B", "I1XYZ/B"])
        XCTAssertEqual(b.filter { $0.kind == .project }.count, 18)
        XCTAssertEqual(b.first { $0.id == "OH2B" }!.latitude, 60.3, accuracy: 0.1)
        XCTAssertEqual(b.first { $0.id == "VK6RBP" }!.longitude, 115.8, accuracy: 0.3)
        XCTAssertNil(b.first { $0.id == "DCF77" }!.heard)
    }

    func testTurnsFollowTheClock() {
        let hour = Date(timeIntervalSince1970: 1_797_120_000)
        XCTAssertEqual(BeaconProject.turn(at: hour.addingTimeInterval(1), hz: 14.1e6), 0)
        XCTAssertEqual(BeaconProject.turn(at: hour.addingTimeInterval(11), hz: 14.1e6), 1)
        XCTAssertEqual(BeaconProject.turn(at: hour.addingTimeInterval(11), hz: 18.11e6), 0)        // ten seconds later on the next band
        XCTAssertEqual(BeaconProject.turn(at: hour.addingTimeInterval(41), hz: 28.2e6), 0)
        XCTAssertEqual(BeaconProject.turn(at: hour.addingTimeInterval(181), hz: 14.1e6), 0)
        XCTAssertNil(BeaconProject.turn(at: hour, hz: 14.2e6))
        // "E" is one dot of 1.2 / 22 seconds.
        XCTAssertEqual(BeaconProject.keying("E").filter { $0 > 0 }.count, 5, accuracy: 1)
    }

    /// Ten seconds at 400 samples a second. `level` is the strength in dB above the noise in 2.5 kHz, as hams give it.
    private func turn(_ who: Int?, _ level: Double, late: Double = 0.1, tone: Double = 23, seed: UInt64, fading: Bool = false) -> IQ {
        var g = SeededNoise(seed), z = IQ(re: [], im: [])
        let keys = who.map { BeaconProject.keying(BeaconProject.stations[$0].call) } ?? [], a = pow(10, level / 20)
        for i in 0..<3_920 {
            let t = Double(i) / 400 - 0.3 - late, k = Int(t / 0.01), on = t >= 0 && k < keys.count ? Double(keys[k]) : 0
            let f = fading ? 0.55 + 0.45 * sin(2 * .pi * 0.4 * t) : 1, n = sqrt(400 / 2_500.0 / 2)
            z.re.append(Float(a * f * on * cos(2 * .pi * tone * t) + n * g.next())); z.im.append(Float(a * f * on * sin(2 * .pi * tone * t) + n * g.next()))
        }
        return z
    }
    func testCallsAreRecognisedInNoise() {
        for (level, least) in [(10.0, 17), (-5, 14), (-11, 8)] {
            var right = 0
            for who in 0..<18 {
                if BeaconProject.find(who, in: turn(who, level, seed: UInt64(who + 1), fading: who % 2 == 0)) != nil { right += 1 }
                XCTAssertNil(BeaconProject.find((who + 5) % 18, in: turn(who, level, seed: UInt64(who + 50))), "\(who) at \(level) dB")
            }
            XCTAssertGreaterThanOrEqual(right, least, "at \(level) dB")
        }
        XCTAssertTrue((0..<60).allSatisfy { BeaconProject.find($0 % 18, in: turn(nil, 0, seed: UInt64(1_000 + $0))) == nil })
    }

    /// From the antenna to the name: Finland's turn, then Madeira's, received 30 Hz off.
    func testWholeChainFindsWhoseTurnItIs() {
        let start = Date(timeIntervalSince1970: 1_797_120_000 + 130 - 1), centre = 14.2e6
        var found: [String: BeaconProject.Heard] = [:]
        let s = signal(14.1e6, .cw, nil), t = LoopTap(s, centre: centre, decoders: Decoders.suitable(for: s) { if case .beacon(let call, let h) = $0 { found[call] = h } })
        let keys = [13, 14].map { BeaconProject.keying(BeaconProject.stations[$0].call) }
        var phase = 0.0
        for b in 0..<2_080 {
            let at = Double(b) / 100 - 1.15, k = at < 0 ? 0 : Int(at / 10), i = Int((at - Double(k) * 10) / 0.01), on = at >= 0 && k < 2 && i < keys[k].count && keys[k][i] > 0
            var x = IQ(re: [Float](repeating: 0, count: Rate.block), im: [Float](repeating: 0, count: Rate.block))
            let step = 2 * .pi * (14.1e6 + 30 - centre) / Rate.radio
            for n in 0..<Rate.block { if on { x.re[n] = Float(0.01 * cos(phase)); x.im[n] = Float(0.01 * sin(phase)) }; phase += step }
            phase = phase.truncatingRemainder(dividingBy: 2 * .pi)
            _ = t.process(x, noise: 1e-12, at: start.addingTimeInterval(Double(b) / 100))
        }
        XCTAssertEqual(Set(found.keys), ["OH2B", "CS3B"])
        XCTAssertEqual(found["OH2B"]?.at, start.addingTimeInterval(1))
    }
}
/// The same noise every time, with a normal distribution.
private struct SeededNoise {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    private mutating func uniform() -> Double { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return (Double(state >> 11) + 0.5) / 9_007_199_254_740_992 }
    mutating func next() -> Double { sqrt(-2 * log(uniform())) * cos(2 * .pi * uniform()) }
}
