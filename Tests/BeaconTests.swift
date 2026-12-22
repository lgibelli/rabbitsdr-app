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

    /// The list may be a downloaded one. A place that isn't a number ended the app when the way to it was written out.
    func testBeaconsInImpossiblePlacesAreLeftOut() {
        let bad = ["nan\t45\t12", "inf\t45\t12", "-5\t45\t12", "113000\tnan\t12", "113000\t45\tnan", "113000\t45\t-inf", "113000\t91\t12", "113000\t45\t-181"]
        let list = AircraftBeacons((bad + ["113000\t-90\t180"]).map { "XYZ\tVOR\t\($0)\tIT\tSomewhere" }.joined(separator: "\n"))
        XCTAssertEqual(list.count, 1); XCTAssertEqual(list.find("XYZ", hz: 113e6).map(\.latitude), [-90])
    }

    func testOldAndNewReceptionsDiffer() {
        let now = Date()
        let b = Beacons.places([signal(10.14e6, .cw, nil, .ham, text: "VVV DE I1XYZ/B JN45FK 5W")], project: ["OH2B": .init(at: now.addingTimeInterval(-600), hz: 14.1e6, snr: 12), "CS3B": .init(at: now.addingTimeInterval(-9_000), hz: 14.1e6, snr: 12), "W6WX": .init(at: now.addingTimeInterval(-90_000), hz: 14.1e6, snr: 12)], list: list)
        func age(_ id: String) -> Beacon.Age? { b.first { $0.id == id }!.age(at: now) }
        XCTAssertEqual(age("OH2B"), .now); XCTAssertEqual(age("CS3B"), .today); XCTAssertEqual(age("W6WX"), .before); XCTAssertNil(age("ZL6B"))
        XCTAssertTrue(b.first { $0.id == "I1XYZ/B" }!.message.hasSuffix("VVV DE I1XYZ/B JN45FK 5W"))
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
    /// The call, and then four dashes of a second, each with a tenth of the power of the one before. `level` is that of the
    /// call in 2,500 Hz. Nobody writes how long the pauses are.
    private func whole(_ who: Int, _ level: Double, seed: UInt64, pause: Double, powers: [Double] = [1, 0.1, 0.01, 0.001]) -> IQ {
        var g = SeededNoise(seed), z = IQ()
        let keys = BeaconProject.keying(BeaconProject.stations[who].call), last = Double((keys.lastIndex { $0 > 0 } ?? 0) + 1) * 0.01, a = pow(10, level / 20)
        let tone = Double(seed % 13) * 7 - 40.3
        for i in 0..<4_000 {
            let t = Double(i) / 400 - 0.45, k = Int(t / 0.01)
            var on = t >= 0 && k < keys.count ? Double(keys[k]) : 0
            for (n, p) in powers.enumerated() { let from = last + pause + Double(n) * (1 + pause); if t >= from, t < from + 1 { on = p.squareRoot() } }
            let n = sqrt(400 / 2_500.0 / 2)
            z.re.append(Float(a * on * cos(2 * .pi * tone * t) + n * g.next())); z.im.append(Float(a * on * sin(2 * .pi * tone * t) + n * g.next()))
        }
        return z
    }
    /// In 0.8 seconds a dash stands out 33 dB better than in 2,500 Hz, and 12 dB are asked for. So the second one needs
    /// -11 dB, the third one -1 and the fourth one 9. These levels lie well between.
    func testDashesAreCounted() {
        for (level, expected) in [(20.0, 4), (4, 3), (-6, 2)] {
            var counts: [Int] = []
            for who in 0..<18 { if let f = BeaconProject.find(who, in: whole(who, level, seed: UInt64(who + 3), pause: [0.055, 0.16, 0.3][who % 3])) { counts.append(f.dashes) } }
            XCTAssertGreaterThan(counts.count, 11, "at \(level) dB")
            XCTAssertEqual(counts.sorted()[counts.count / 2], expected, "at \(level) dB: \(counts)")
            XCTAssertTrue(counts.allSatisfy { abs($0 - expected) <= 1 }, "at \(level) dB: \(counts)")
        }
        // A call without dashes, and a carrier that stays.
        XCTAssertLessThan((0..<18).map { who in BeaconProject.find(who, in: whole(who, 10, seed: UInt64(who + 70), pause: 0.1, powers: []))?.dashes ?? 0 }.reduce(0, +), 2)
        for who in 0..<18 {
            XCTAssertLessThan(BeaconProject.find(who, in: whole(who, 10, seed: UInt64(who + 90), pause: 0, powers: [1, 1, 1, 1]))?.dashes ?? 0, 2)
        }
    }

    // MARK: Names, from the antenna to the list

    /// Beacons with a name in Morse code, and carriers as power supplies send them, in noise.
    private final class Band: RadioSource {
        let beacons: [(hz: Double, name: String, tone: Double, level: Double)], carriers: [(hz: Double, level: Double)]
        private var centre = 0.0, clock = 0.0, g = SeededNoise(5)
        private let keys: [[Float]]
        init(_ b: [(hz: Double, name: String, tone: Double, level: Double)], _ c: [(hz: Double, level: Double)]) {
            beacons = b; carriers = c
            keys = b.map { b in
                var out: [Float] = []
                for c in b.name { for s in Morse.alphabet.first(where: { $0.value == c })!.key { out += [Float](repeating: 1, count: s == "-" ? 45 : 15) + [Float](repeating: 0, count: 15) }; out += [Float](repeating: 0, count: 30) }
                return out + [Float](repeating: 0, count: 450)
            }
        }
        var title: String { "Test" }
        func close() {}
        var coverage: [ClosedRange<Double>] { AirspySource.coverage }
        func tune(_ hz: Double) { centre = hz }
        func tuneToSensors(converted: Double?) -> Bool { false }
        func read() -> IQ? {
            let n = Rate.block
            var x = IQ(re: (0..<n).map { _ in .random(in: -1e-5...1e-5) }, im: (0..<n).map { _ in .random(in: -1e-5...1e-5) })
            func add(_ hz: Double, _ level: Double, _ shape: (Double) -> Double) {
                guard abs(hz - centre) < 380_000 else { return }
                let a = pow(10, level / 20), w = 2 * .pi * (hz - centre)
                for i in 0..<n { let t = clock + Double(i) / Rate.radio, v = a * shape(t); x.re[i] += Float(v * cos(w * t)); x.im[i] += Float(v * sin(w * t)) }
            }
            for (b, k) in zip(beacons, keys) { let on = Double(k[Int(clock / 0.01) % k.count]); add(b.hz, b.level) { 1 + 0.8 * on * sin(2 * .pi * b.tone * $0) } }
            for c in carriers { add(c.hz, c.level) { _ in 1 } }
            clock += 0.01
            return x
        }
    }
    private func names(_ source: Band, known: [Signal], visit: (Scanner) -> Bool) -> [Signal] {
        var out: [Signal] = []
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var c = Scanner.Callbacks()
        c.signals = { s in out = s }
        let scanner = Scanner(source: source, loops: LoopStore(folder: dir), known: known, callbacks: c)
        XCTAssertTrue(visit(scanner))
        return out
    }
    func testNamesReadOnAVisitAreKept() {
        let source = Band([(113_000_000, "NRT", 1_020, -60)], [])
        XCTAssertEqual(names(source, known: [signal(113e6, .am, nil)]) { $0.beaconVisit() }.map(\.station), ["NRT"])
    }
    /// The sound of the visit in which the name was read is kept, and a visit without it doesn't replace it.
    func testTheRecordingWithTheNameIsKept() {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var out: [Signal] = [], c = Scanner.Callbacks()
        c.signals = { s in out = s }
        var beacon: Signal? { out.first { $0.station == "NRT" } }
        let store = LoopStore(folder: dir), scanner = Scanner(source: Band([(113_000_000, "NRT", 1_020, -60)], []), loops: store, known: [signal(113e6, .am, nil)], callbacks: c)
        XCTAssertTrue(scanner.beaconVisit())
        scanner.settle()
        XCTAssertEqual(beacon?.loop?.name, "NRT")
        XCTAssertGreaterThan(beacon?.loop?.seconds ?? 0, 50)
        let before = beacon?.loop
        // The next visit is short.
        XCTAssertTrue(scanner.record(113_100_000, [beacon!]))
        scanner.settle()
        XCTAssertEqual(beacon?.loop, before); XCTAssertNotNil(before)
    }
    func testMediumWaveBeaconsAreFoundAmongInterference() {
        let source = Band([(345_000, "KL", 1_020, -82), (408_000, "ABC", 400, -78)], [(312_300, -60), (313_320, -62), (355_000, -70), (381_100, -65), (383_000, -65), (502_700, -55)])
        let found = names(source, known: []) { $0.mediumWaveVisit() }
        XCTAssertEqual(Set(found.compactMap { s in s.station.map { "\($0) \(Int(s.hz / 1_000))" } }), ["KL 345", "ABC 408"])
        XCTAssertTrue(found.allSatisfy { $0.station != nil && $0.category == .beacon })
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
