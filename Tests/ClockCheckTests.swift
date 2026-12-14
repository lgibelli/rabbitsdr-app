import XCTest

final class ClockCheckTests: XCTestCase {
    /// Ten milliseconds at a time, in four parts, delivered in portions as over USB. `late` is when the station's second arrives.
    private func run(_ seconds: Double, late: Double, falls: Bool = false, noise: Float = 0.1, seed: UInt64 = 1, lost: Double? = nil, level: (_ second: Int, _ part: Double) -> Float) -> (ClockCheck, [ClockCheck.Beat]) {
        var random = Seeded(state: seed), check = ClockCheck(), beats: [ClockCheck.Beat] = []
        func gauss() -> Float { Float(sqrt(-2 * log(Double.random(in: 1e-9...1, using: &random))) * cos(2 * .pi * Double.random(in: 0...1, using: &random))) }
        let start = 1_800_000_003.377
        var missing = 0.0
        for i in 0..<Int(seconds * 100) {
            if let lost, missing == 0, Double(i) / 100 > lost { missing = 0.087 }
            let t = start + Double(i) / 100 + missing
            let parts = (0..<4).map { k -> (re: Float, im: Float) in
                // Many moments in each part, so that an edge may lie anywhere.
                let a = (0..<10).reduce(Float(0)) { sum, m in
                    let utc = t + (Double(k) + (Double(m) + 0.5) / 10) / 400 - late - ClockCheck.held
                    return sum + level(Int(utc.rounded(.down)) % 60, utc - utc.rounded(.down)) / 40
                }
                return (a * 0.8 + noise / 4 * gauss(), a * 0.6 + noise / 4 * gauss())
            }
            // Several blocks come together, and some wait for the processor.
            let wait = Double((3 - i % 4)) * 0.01 + Double.random(in: 0...0.0008, using: &random) + (i % 37 == 0 ? 0.015 : 0)
            if let b = check.hear(parts, at: Date(timeIntervalSince1970: t + 0.01 + wait)) { beats.append(b) }
        }
        return (check, beats)
    }
    private struct Seeded: RandomNumberGenerator { var state: UInt64; mutating func next() -> UInt64 { state &+= 0x9E37_79B9_7F4A_7C15; var z = state; z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB; return z ^ z >> 31 } }
    private func moscow(_ s: Int, _ p: Double) -> Float { p < (s == 0 ? 0.5 : 0.1) || (1...3).contains(s) && (0.2..<0.3).contains(p) ? 1 : 0 }
    private func tenths(_ s: Int, _ p: Double) -> Float { p < (s == 0 ? 0.5 : 0.04) || p.truncatingRemainder(dividingBy: 0.1) < 0.02 ? 1 : 0 }

    func testPulsesAreComparedWithThisMac() {
        for (n, late) in [0.0, 0.0231, -0.0174, 0.2613, -0.43].enumerated() {
            let r = run(40, late: late, noise: 0.3, seed: UInt64(n)) { self.moscow($0, $1) }.0.result(falls: false)
            XCTAssertEqual(r?.late ?? 9, late, accuracy: 0.0015); XCTAssertEqual(r?.falls, false); XCTAssertEqual(r?.isTenth, false)
            XCTAssertLessThan(r?.scatter ?? 9, 0.004)
            XCTAssertTrue(r.map { (25...30).contains($0.pulses.count) && $0.from < late && $0.from + Double($0.usual.count) * ClockCheck.step > late + 0.05 } ?? false)
        }
    }
    func testGapsAreComparedToo() {
        // DCF77 gets weaker for one or two tenths of a second, and not at all before a minute begins.
        let gaps = { (s: Int, p: Double) -> Float in s < 59 && p < (s % 3 == 0 ? 0.2 : 0.1) ? 0.15 : 1 }
        for falls in [true, nil] { XCTAssertEqual(run(40, late: 0.0123, noise: 0.3, level: gaps).0.result(falls: falls)?.late ?? 9, 0.0123, accuracy: 0.0015) }
    }
    func testTenPulsesASecond() {
        for late in [0.004, 0.0345, -0.07] {
            let r = run(40, late: late, noise: 0.2) { self.tenths($0, $1) }.0.result(falls: false)
            XCTAssertEqual(r?.late ?? 9, late, accuracy: 0.0015); XCTAssertEqual(r?.isTenth, false)
        }
        // Without the longer one only the nearest tenth is known.
        let r = run(40, late: 0.117) { $1.truncatingRemainder(dividingBy: 0.1) < 0.02 ? 1 : 0 }.0.result(falls: false)
        XCTAssertEqual(r?.late ?? 9, 0.017, accuracy: 0.0015); XCTAssertEqual(r?.isTenth, true)
    }
    func testNothingIsMadeUp() {
        for seed in 0..<30 {
            XCTAssertNil(run(35, late: 0, noise: 1, seed: UInt64(seed)) { _, _ in 0 }.0.result(falls: seed % 2 == 0 ? nil : false), "\(seed)")
            XCTAssertNil(run(35, late: 0, noise: 0.3, seed: UInt64(seed)) { _, _ in 1 }.0.result(falls: seed % 2 == 0 ? nil : true), "\(seed)")
        }
        XCTAssertNil(ClockCheck().result(falls: nil)); XCTAssertNil(ClockCheck().start)
    }
    func testLostSamplesDoNotMatterForLong() {
        XCTAssertEqual(run(60, late: 0.02, lost: 22.4) { self.moscow($0, $1) }.0.result(falls: false)?.late ?? 9, 0.02, accuracy: 0.0015)
    }
    func testBeatsFollowEachOther() {
        let b = run(12, late: 0.05) { self.moscow($0, $1) }.1
        XCTAssertGreaterThan(b.count, 110)
        for (x, y) in zip(b.dropFirst(20), b.dropFirst(21)) { XCTAssertEqual(y.time.timeIntervalSince(x.time), 0.1, accuracy: 0.002); XCTAssertEqual(x.strength.count, 20) }
    }

    /// The filters in front of it, as they are.
    func testTheAppKnowsHowLongItsFiltersTake() {
        let radio = DemoSource(realtime: false, epoch: Date(timeIntervalSince1970: 1_800_000_720)), hz = 9_996_000.0, start = 1_800_000_720.0
        radio.tune(hz + 100_000)
        let d = Demodulator(mode: .cw, offset: -100_000)
        var state = TimeSignal.State(), beats = 0
        let c = TimeSignal(.rwm) { if case .ticking(let s) = $0 { state = s }; if case .beat = $0 { beats += 1 } }
        for i in 0..<1_200 { _ = d.process(radio.read()!); c.process(d, at: Date(timeIntervalSince1970: start + Double(i + 1) / 100)) }
        XCTAssertEqual(state.check?.late ?? 9, DemoData.late, accuracy: 0.0005); XCTAssertEqual(beats, 120)
        XCTAssertNotNil(state.macSecond)
    }

    func testTheWayOfAWave() {
        XCTAssertEqual(ClockCheck.way(2_997.92, hz: 77_500), 0.01, accuracy: 1e-6)          // along the ground
        XCTAssertEqual(ClockCheck.way(1_600, hz: 9_996_000), 0.0057, accuracy: 0.0001)      // up and down once
        XCTAssertEqual(ClockCheck.way(9_000, hz: 9_996_000), 0.0306, accuracy: 0.0002)      // three times
        XCTAssertGreaterThan(ClockCheck.way(0, hz: 9_996_000), 0)
    }
}
