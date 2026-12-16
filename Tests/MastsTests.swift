import XCTest

final class MastsTests: XCTestCase {
    func testTheWidthSaysWhatItIs() {
        func kind(_ mhz: Double, band: Int = 20) -> String {
            let (k, n) = Masts.name(width: mhz * 1e6, band: band)
            return k == .lte ? "LTE \(n! == n!.rounded() ? "\(Int(n!))" : "\(n!)")" : "\(k)"
        }
        XCTAssertEqual(kind(4.5), "LTE 5"); XCTAssertEqual(kind(9.0), "LTE 10"); XCTAssertEqual(kind(9.36), "LTE 10")     // LTE and 5G
        XCTAssertEqual(kind(13.5), "LTE 15"); XCTAssertEqual(kind(18.0), "LTE 20"); XCTAssertEqual(kind(19.08), "LTE 20")
        XCTAssertEqual(kind(3.9), "umts"); XCTAssertEqual(kind(0.2, band: 8), "gsm"); XCTAssertEqual(kind(0.2), "other")
        XCTAssertEqual(kind(7.0), "other"); XCTAssertEqual(kind(1.1), "LTE 1.4")
    }

    func testCarriersAreFoundInTheLevels() {
        // 922 MHz on, 24 kHz a bin: a 5 MHz LTE carrier at 30 dB and a GSM carrier at 10 dB.
        let bin = 24_000.0, start = 922e6
        var levels = (0..<1_700).map { _ in Float.random(in: -1...1) }
        func put(_ low: Double, _ high: Double, _ dB: Float) { for i in levels.indices where start + (Double(i) + 0.5) * bin >= low && start + (Double(i) + 0.5) * bin < high { levels[i] = dB + .random(in: -1.5...1.5) } }
        put(942.85e6, 947.35e6, 30); put(935.11e6, 935.29e6, 10)
        levels[1_500] = 25                                               // a spike alone, at 958 MHz
        let found = Masts.carriers(levels, start: start, bin: bin)
        XCTAssertEqual(found.count, 2)
        let lte = found.first { $0.kind == .lte }
        XCTAssertEqual(lte?.channel, 5); XCTAssertEqual(lte?.band, 8)
        XCTAssertEqual(lte!.centre, 945.1e6, accuracy: 30_000); XCTAssertEqual(lte!.level, 30, accuracy: 1.5)
        XCTAssertEqual(found.first { $0.kind == .gsm }!.centre, 935.2e6, accuracy: 30_000)
        // Outside the bands it isn't a mast's.
        XCTAssertTrue(Masts.carriers([Float](repeating: 0, count: 50) + [Float](repeating: 20, count: 200) + [Float](repeating: 0, count: 50), start: 870e6, bin: bin).isEmpty)
    }

    /// The whole way, from the demo's made-up masts to what the page lists.
    func testTheDemoMastsAreMeasured() {
        let radio = DemoSource(realtime: false)
        var all: [Masts.Carrier] = []
        for r in Masts.ranges {
            guard case .measured(let s) = Masts.measure(r, with: radio, until: { false }) else { return XCTFail("not measured") }
            XCTAssertEqual(s.start, r.lowerBound); XCTAssertGreaterThanOrEqual(s.end, r.upperBound)
            all += s.carriers
        }
        XCTAssertEqual(all.count, DemoPhones.carriers.count)
        for (c, made) in zip(all.sorted { $0.low < $1.low }, DemoPhones.carriers) {
            XCTAssertEqual(c.centre, (made.low + made.high) / 2, accuracy: 40_000)
            XCTAssertEqual(c.level, made.level, accuracy: 1.5)
        }
        let kinds = all.sorted { $0.low < $1.low }.map { $0.kind == .lte ? "LTE \(Int($0.channel!))" : "\($0.kind)" }
        XCTAssertEqual(kinds, ["LTE 10", "LTE 10", "LTE 10", "LTE 10", "gsm", "gsm", "gsm", "LTE 5", "umts", "LTE 20"])
        XCTAssertEqual(all.map(\.band).sorted(), [8, 8, 8, 8, 8, 20, 20, 20, 28, 32])
    }
}
