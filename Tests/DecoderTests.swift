import XCTest

/// Reads made-up transmissions of every digital kind, with noise added.
final class DecoderTests: XCTestCase {
    private func gauss() -> Float { (-2 * log(Float.random(in: 1e-9...1))).squareRoot() * cos(2 * .pi * Float.random(in: 0...1)) }

    // MARK: FT8 and FT4

    func testFT8AndFT4AreRead() {
        for four in [false, true] {
            // −12 dB in the usual 2.5 kHz; noise over the 4 kHz that this sample rate holds.
            let sent = ["CQ Q1ABC JJ00": 700.0, "Q1ABC Q2XYZ -07": 1_300, "Q2XYZ Q1ABC RR73": 2_100], snr: Float = four ? -8 : -12
            let sigma = (0.5 / pow(10, snr / 10) * 4_000 / 2_500).squareRoot()
            var x = (0..<Int(FT8.rate * (four ? 7.5 : 15))).map { _ in sigma * gauss() }
            for (text, hz) in sent { for (i, v) in FT8.sound(text, hz: hz, four: four).enumerated() { x[i + Int(0.5 * FT8.rate)] += v } }
            let heard = FT8.decode(x, four: four)
            XCTAssertEqual(Set(heard.map(\.text)), Set(sent.keys))
            for h in heard { XCTAssertEqual(h.hz, sent[h.text] ?? 0, accuracy: four ? 11 : 4); XCTAssertEqual(h.snr, snr, accuracy: 4) }
        }
    }
    func testFT8FindsNothingInNoise() { XCTAssertTrue(FT8.decode((0..<120_000).map { _ in gauss() }).isEmpty) }

    // MARK: Packet radio and aircraft messages

    private func blocks(_ x: [Float], noise: Float, _ use: ([Float]) -> Void) {
        let y = [Float](repeating: 0, count: 4_800) + x + [Float](repeating: 0, count: 9_600)
        for i in stride(from: 0, to: y.count - 479, by: 480) { use(y[i..<(i + 480)].map { $0 + noise * gauss() }) }
    }

    func testPacketsAreRead() {
        var got: [Message] = []
        let p = Packet(hz: 144_800_000) { if case .message(let m) = $0 { got.append(m) } }
        blocks(Packet.sound(Packet.frame(from: "Q1ABC-9", to: "APRS", via: ["WIDE1-1"], info: "!4903.50N/07201.75W-Test")), noise: 0.25) { p.feed($0, at: Date()) }
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got.first?.from, "Q1ABC-9")
        XCTAssertEqual(got.first?.latitude ?? 0, 49.0583, accuracy: 1e-3)
        XCTAssertEqual(got.first?.longitude ?? 0, -72.0292, accuracy: 1e-3)
        for _ in 0..<6_000 { p.feed((0..<480).map { _ in gauss() }, at: Date()) }     // a minute of noise
        XCTAssertEqual(got.count, 1)
    }
    func testAircraftMessagesAreRead() {
        var got: [Message] = []
        let a = ACARS(hz: 131_725_000) { if case .message(let m) = $0 { got.append(m) } }
        blocks(ACARS.sound(plane: "Q-TEST", label: "H1", block: "A", text: "THIS FLIGHT DOES NOT EXIST"), noise: 0.2) { a.feed($0, at: Date()) }
        XCTAssertEqual(got.count, 1)
        XCTAssertTrue(got.first?.text.contains("THIS FLIGHT DOES NOT EXIST") == true)
    }

    // MARK: Pictures

    func testPicturesOfEveryFamilyAreReceived() {
        func pixel(_ x: Int, _ y: Int) -> (Double, Double, Double) { (Double(x % 256), Double(y % 256), (x / 40 + y / 40) % 2 == 0 ? 210 : 40) }
        for name in ["Martin 2", "Scottie 2", "Robot 36", "Robot 72", "PD 50"] {
            var got: Picture?
            let t = SSTV { if case .picture(let p) = $0 { got = p } }
            blocks(SSTV.sound(SSTV.formats.first { $0.name == name }!, pixel: pixel), noise: 0.1) { t.feed($0) }
            guard let p = got else { XCTFail("\(name): nothing"); continue }
            XCTAssertEqual(p.mode, name)
            XCTAssertEqual(p.progress, 1)
            var error = 0.0
            for y in 0..<p.height { for x in 0..<p.width { let w = pixel(x, y), i = (y * p.width + x) * 3; error += abs(Double(p.rgb[i]) - w.0) + abs(Double(p.rgb[i + 1]) - w.1) + abs(Double(p.rgb[i + 2]) - w.2) } }
            XCTAssertLessThan(error / Double(p.width * p.height * 3), 16, name)
        }
    }

    // MARK: Navigation and time

    func testBearingAndLandingSide() {
        for truth in [0.0, 133, 300] {
            let n = Navigation { _ in }
            var got: Guidance?
            for i in 0..<600 {
                got = n.feed((0..<480).map { k in
                    let a = 2 * .pi * 30 * Double(i * 480 + k) / 48_000
                    return Float(1 + 0.3 * cos(a - truth * .pi / 180) + 0.3 * cos(2 * .pi * 9_960 * Double(i * 480 + k) / 48_000 + 16 * sin(a))) + 0.1 * gauss()
                }) ?? got
            }
            guard case .bearing(let b, _) = got else { XCTFail("nothing at \(truth)"); continue }
            XCTAssertEqual(remainder(b - truth, 360), 0, accuracy: 1.5)
        }
        for side in [-0.1, 0.1] {
            let n = Navigation { _ in }
            var got: Guidance?
            for i in 0..<500 {
                got = n.feed((0..<480).map { k in
                    let t = 2 * .pi * Double(i * 480 + k) / 48_000
                    return Float(1 + (0.2 - side / 2) * sin(90 * t) + (0.2 + side / 2) * sin(150 * t)) + 0.1 * gauss()
                }) ?? got
            }
            guard case .landing(let s) = got else { XCTFail("nothing at \(side)"); continue }
            XCTAssertEqual(s, side / 0.155, accuracy: 0.1)
        }
    }

    func testClockIsRead() {
        for start in [1_800_000_000.0, 1_814_400_000] {     // one in winter, one in summer
            let c = TimeSignal { _ in }
            var got: [(Date, Double)] = []
            for i in 0..<14_000 {
                let utc = start + 23.37 + Double(i) / 100, second = Int(utc) % 60, part = utc - utc.rounded(.down)
                let low = second < 59 && part < (TimeSignal.bits(for: Int(utc / 60) + 1)[second] == 1 ? 0.2 : 0.1)
                if let t = c.feed(abs((low ? 0.15 : 1) + 0.1 * gauss())) { got.append((t, utc)) }
            }
            XCTAssertGreaterThanOrEqual(got.count, 1)
            for (t, utc) in got { XCTAssertEqual(t.timeIntervalSince1970, (utc / 60).rounded(.down) * 60, accuracy: 0.5) }
        }
    }

    /// 200 bits a second as a tone that glides ±50 Hz, as heard with the carrier at 700 Hz, against mains-driven hum.
    func testNavyTransmittersAreToldFromPowerSupplies() {
        func answers(_ make: (Int) -> Float) -> Bool {
            let n = NavyRhythm { _ in }
            var found = false, i = 0
            for _ in 0..<3_500 { found = n.feed((0..<480).map { _ in i += 1; return make(i) }) || found }
            return found
        }
        var phase = 0.0, bit = 1.0
        XCTAssertTrue(answers { i in
            if i % 240 == 0 { bit = Bool.random() ? 1 : -1 }
            phase += 2 * .pi * (700 + 50 * bit) / 48_000
            return Float(sin(phase)) + 2 * self.gauss()       // 0 dB within the 500 Hz that matter would be 5
        })
        XCTAssertFalse(answers { _ in self.gauss() })
        XCTAssertFalse(answers { i in Float(sin(2 * .pi * 700 * Double(i) / 48_000)) + 0.2 * self.gauss() })
        // A power supply: a wandering carrier that follows the mains, and its harmonics 50 Hz apart.
        XCTAssertFalse(answers { i in
            let t = Double(i) / 48_000
            return (-4...4).reduce(Float(0)) { $0 + Float(sin(2 * .pi * (706.3 + 50.01 * Double($1)) * t + Double($1 * $1))) } + 0.3 * self.gauss()
        })
    }

    // MARK: The right decoder by itself

    func testDecodersAreChosenAutomatically() {
        func kinds(_ hz: Double, _ mode: Mode, live: Bool = false) -> [String] {
            Decoders.suitable(for: Signal(id: "t", hz: hz, mode: mode, name: "", band: "", category: .other, snr: 0, firstSeen: Date(), lastSeen: Date()), live: live) { _ in }.map { "\(type(of: $0))" }
        }
        XCTAssertEqual(kinds(7_074_000, .usb), ["FT8"])
        XCTAssertEqual(kinds(14_230_000, .usb), ["SSTV"])
        XCTAssertEqual(kinds(144_800_000, .nfm), ["Packet", "SSTV"])
        XCTAssertEqual(kinds(131_725_000, .am), ["ACARS"])
        XCTAssertEqual(kinds(113_400_000, .am), ["Navigation"])
        XCTAssertEqual(kinds(77_500, .cw), ["TimeSignal"])
        XCTAssertEqual(kinds(137_900_000, .lrpt), ["WeatherSatellite"])
        XCTAssertEqual(kinds(99_800_000, .wfm), [])
        XCTAssertEqual(kinds(124_350_000, .am), [])
    }

    func testMessagesInPlainWords() {
        func say(_ t: String) -> String { Message(time: Date(), hz: 0, kind: .ft8, text: t).meaning }
        XCTAssertEqual(say("CQ Q1ABC JJ00"), "Q1ABC calls anyone, from locator JJ00")
        XCTAssertEqual(say("CQ DX Q1ABC JJ00"), "Q1ABC calls distant stations, from locator JJ00")
        XCTAssertEqual(say("Q1ABC Q2XYZ JJ11"), "Q2XYZ answers Q1ABC, from locator JJ11")
        XCTAssertEqual(say("Q1ABC Q2XYZ R-09"), "Q2XYZ confirms; hears Q1ABC at -09 dB")
        XCTAssertEqual(say("Q1ABC Q2XYZ RR73"), "Q2XYZ confirms and says goodbye to Q1ABC")
    }
}
