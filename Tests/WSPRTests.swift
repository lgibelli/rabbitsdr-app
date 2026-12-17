import XCTest

final class WSPRTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; let x = (state ^ state >> 33) &* 0xFF51_AFD7_ED55_8CCD; return x ^ x >> 33 }
    }
    private var dice = Dice(state: 42)
    /// 119 seconds of noise, as strong as 0 dB in 2,500 Hz.
    private func noise() -> IQ {
        let n = 44_600, size = (WSPR.rate / 2_500 / 2).squareRoot()
        var x = IQ(re: [Float](repeating: 0, count: n), im: [Float](repeating: 0, count: n))
        for i in 0..<n { let r = (-2 * log(Double.random(in: 1e-12..<1, using: &dice))).squareRoot() * size, a = Double.random(in: 0..<2 * .pi, using: &dice); x.re[i] = Float(r * cos(a)); x.im[i] = Float(r * sin(a)) }
        return x
    }
    private func add(_ c: WSPR.Content, _ snr: Double, hz: Double, begins: Double = 1, drift: Double = 0, to x: inout IQ) {
        let w = WSPR.signal(WSPR.pack(c)!, hz: hz, drift: drift), a = pow(10, snr / 20), turn = Double.random(in: 0..<2 * .pi, using: &dice), c = Float(a * cos(turn)), s = Float(a * sin(turn)), from = Int(begins * WSPR.rate)
        for i in 0..<w.count { x.re[from + i] += w.re[i] * c - w.im[i] * s; x.im[from + i] += w.re[i] * s + w.im[i] * c }
    }
    private func read(_ x: IQ) -> [String] { WSPR.messages(x, dial: 14_095_600, at: Date()).map(\.text) }

    /// Compared with the tests of github.com/jhlywa/wspr (MIT licence), which were made independently.
    func testTheTonesAreThoseOthersSend() {
        for (call, square, power, tones) in [
            ("K1A", "FN34", 33, "330022001200111020300301133000020210032120200030130231230203301220013210323210032212110001103232223022001221201312330011232203132202030320112200222132323120031222"),
            ("N6AB", "CM87", 0, "310022021020133020300121311202000232010320000210132031212023303022233032323230212210132201101210221002201023021110332031032003312222230120110220222332121300031022"),
            ("G1ABC", "IO83", 37, "330002001020113222322101131222000030010302220232132233010001323222011230301030012232330023121012221020223201003112332211212001332002212320112222202332121302233220"),
            ("KA1BCD", "AA00", 33, "332202023202111002102321111002022032232322202030310231032201321202033032121030230030332021103032203200203201221312132011230021332022230122110200002312123322231202")] {
            XCTAssertEqual(WSPR.tones(WSPR.pack(.plain(call: call, square: square, power: power))!).map(String.init).joined(), tones, call)
        }
    }
    func testAllThreeKindsOfMessages() {
        for c: WSPR.Content in [.plain(call: "K1ABC", square: "FN42", power: 37), .plain(call: "KA1BCD", square: "AA00", power: 0), .plain(call: "VK3AB", square: "RR99", power: 60), .long(call: "PJ4/K1ABC", power: 37), .long(call: "F/IK2ABC", power: 23),
                                .long(call: "K1ABC/P", power: 30), .long(call: "K1ABC/7", power: 33), .long(call: "K1ABC/12", power: 27), .hashed(WSPR.hash("PJ4/K1ABC"), square: "FK52UD", power: 37)] {
            XCTAssertEqual(WSPR.unpack(WSPR.pack(c)!), c)
        }
        XCTAssertNil(WSPR.pack(.plain(call: "NONSENSE", square: "FN42", power: 37))); XCTAssertNil(WSPR.pack(.plain(call: "K1ABC", square: "FN42", power: 36)))
        XCTAssertEqual([0, 3, 7, 10, 23, 27, 30, 37, 40, 50, 60].map(WSPR.power), ["1 milliwatt", "2 milliwatts", "5 milliwatts", "10 milliwatts", "200 milliwatts", "500 milliwatts", "1 watt", "5 watts", "10 watts", "100 watts", "1 kilowatt"])
    }
    /// 27 dB below the noise, where nothing can be heard, anywhere in the band, a little early or late, and drifting.
    func testStationsFarBelowTheNoiseAreRead() {
        var found = 0
        for n in 0..<3 {
            var x = noise()
            let calls = ["DL1ABC", "IK2ABC", "W1ABC", "VK3ABC", "JA1ABC"]
            for (i, c) in calls.enumerated() { add(.plain(call: c, square: "JO\(n)\(i)", power: 23), -27, hz: Double(i) * 40 - 80 + .random(in: -8...8, using: &dice), begins: .random(in: 0.3...2.5, using: &dice), drift: .random(in: -1...1, using: &dice), to: &x) }
            let heard = read(x)
            found += calls.enumerated().count { heard.contains("\($0.element) JO\(n)\($0.offset) 23") }
            XCTAssertTrue(heard.allSatisfy { h in calls.contains { h.hasPrefix($0) } }, "\(heard)")
        }
        XCTAssertGreaterThanOrEqual(found, 14)
    }
    func testStrengthAndFrequencyAreRight() {
        var x = noise()
        add(.plain(call: "DL1ABC", square: "JO62", power: 23), -12, hz: 33.3, to: &x)
        let m = WSPR.messages(x, dial: 14_095_600, at: Date())
        XCTAssertEqual(m.count, 1); XCTAssertEqual(m[0].hz, 14_097_133.3, accuracy: 0.3); XCTAssertEqual(m[0].snr!, -12, accuracy: 1)
        XCTAssertEqual(m[0].meaning, "DL1ABC sends with 200 milliwatts, from locator JO62 in Germany")
        XCTAssertEqual(m[0].exchange?.from, "DL1ABC"); XCTAssertEqual(m[0].exchange?.square, "JO62"); XCTAssertNil(m[0].exchange?.to)
    }
    func testAWeakStationIsFoundUnderAStrongOne() {
        var x = noise()
        add(.plain(call: "DL1ABC", square: "JO62", power: 37), 0, hz: 10, to: &x); add(.plain(call: "W1ABC", square: "FN42", power: 23), -20, hz: 13, begins: 1.4, to: &x)
        XCTAssertEqual(Set(read(x)), ["DL1ABC JO62 37", "W1ABC FN42 23"])
    }
    func testNoiseSaysNothing() { for _ in 0..<8 { XCTAssertEqual(read(noise()), []) } }
    /// A long name leaves no room for the place, which follows two minutes later, with a hash instead of the name.
    func testAnExactPlaceBelongsToTheNameBeforeIt() {
        var x = noise(), y = noise()
        add(.hashed(WSPR.hash("PJ4/W9XYZ"), square: "FK52UD", power: 37), -15, hz: 0, to: &y)
        XCTAssertEqual(read(y), [], "nobody knows whose it is")
        add(.long(call: "PJ4/W9XYZ", power: 37), -15, hz: 0, to: &x)
        XCTAssertEqual(read(x), ["PJ4/W9XYZ 37"]); XCTAssertEqual(read(y), ["PJ4/W9XYZ FK52UD 37"])
    }
    /// The whole way, from the antenna socket of the demo to the message.
    func testTheDemoStationIsRead() {
        let hz = 14_095_600.0, done = expectation(description: "slot"), start = Date(timeIntervalSince1970: 1_780_000_080)
        var heard: [Message] = []
        let reader = WSPRReader(dial: hz) { if case .slot(.wspr, let m) = $0 { heard = m; done.fulfill() } }
        let d = Demodulator(mode: .usb, offset: -100_000)
        let up = Mixer(shift: 100_000, rate: Rate.radio)
        var phase = 0.0
        for n in 0..<Int(WSPRReader.enough * 100) + 2 {
            let at = start.timeIntervalSince1970 + Double(n) / 100
            var x = IQ(re: [Float](repeating: 0, count: Rate.block), im: [Float](repeating: 0, count: Rate.block))
            for (i, w) in DemoData.wspr.block(at: at).enumerated() { phase += w.turn / Rate.radio; x.re[i] = 0.001 * w.level * Float(cos(phase)) + .random(in: -0.01...0.01); x.im[i] = 0.001 * w.level * Float(sin(phase)) + .random(in: -0.01...0.01); if phase > 2 * .pi { phase -= 2 * .pi } }
            _ = d.process(up(x))
            reader.process(d, at: Date(timeIntervalSince1970: at + 0.001))
        }
        wait(for: [done], timeout: 180)     // it reads in the background, and waits for whatever else the Mac does
        XCTAssertEqual(heard.count, 1); XCTAssertTrue(heard.first.map { ["Q4FUN JJ11 23", "Q8VOX JJ22 10", "Q2TOY JJ10 37"].contains($0.text) } ?? false, "\(heard)")
    }
    func testItHasItsPlaceOnEveryBand() {
        func kinds(_ hz: Double, live: Bool = false) -> [String] { Decoders.suitable(for: Signal(id: "t", hz: hz, mode: .usb, name: "", band: "", category: .other, snr: 0, firstSeen: Date(), lastSeen: Date()), live: live) { _ in }.map { "\(type(of: $0))" } }
        for hz in [1_836_600.0, 7_038_600, 10_138_700, 14_095_600, 18_104_600, 144_489_000] { XCTAssertEqual(kinds(hz), ["WSPRReader"], "\(hz)"); XCTAssertTrue(kinds(hz, live: true).contains("WSPRReader")) }
        for hz in [10_136_000.0, 10_140_000, 18_104_000, 14_074_000] { XCTAssertEqual(kinds(hz), ["FT8"], "\(hz)") }
        XCTAssertEqual(BandPlan.landmark(near: 14_097_100)?.name, "WSPR"); XCTAssertEqual(BandPlan.landmark(near: 14_076_000)?.name, "FT8")
    }
}
