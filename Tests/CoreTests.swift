import XCTest

final class CoreTests: XCTestCase {
    private func listen(_ hz: Double, _ mode: Mode, centre: Double, seconds: Double = 1) -> (audio: [Float], rate: Double) {
        let radio = DemoSource(realtime: false)
        radio.tune(centre)
        let d = Demodulator(mode: mode, offset: hz - centre)
        var out: [Float] = []
        for _ in 0..<Int(seconds * 100) { out += d.process(radio.read()!) }
        return (Array(out.dropFirst(9_600)), Rate.audio)
    }

    /// Strength of the tone, including the sidebands its 3 Hz pulsing creates, relative to everything else, dB.
    /// Over exactly one second all of these are orthogonal, so a clean receiver scores high.
    private func purity(_ x: [Float], _ hz: Double) -> Float {
        let total = x.reduce(0.0) { $0 + Double($1 * $1) } / Double(x.count)
        var wanted = 0.0
        for f in [hz - 3, hz, hz + 3] {
            var c = 0.0, s = 0.0
            for (i, v) in x.enumerated() {
                let a = 2 * Double.pi * f * Double(i) / Rate.audio
                c += Double(v) * cos(a); s += Double(v) * sin(a)
            }
            wanted += 2 * (c * c + s * s) / Double(x.count * x.count)
        }
        return dB(Float(wanted / max(total - wanted, 1e-12)))
    }

    func testEveryModeRecoversItsTone() {
        for (hz, mode, centre, tone) in [(99_800_000.0, Mode.wfm, 99_900_000.0, 659.0), (999_000, .am, 1_100_000, 440),
                                         (145_725_000, .nfm, 145_800_000, 500), (14_250_000, .usb, 14_350_000, 800),
                                         (7_125_000, .lsb, 7_025_000, 900)] {
            let x = listen(hz, mode, centre: centre, seconds: 1.2).audio
            XCTAssertEqual(x.count, 48_000)
            let p = purity(x, tone)
            print("purity \(mode.title): \(p) dB")
            XCTAssertGreaterThan(p, 20, mode.title)
        }
    }

    func testWrongSidebandIsRejected() {
        let right = listen(14_250_000, .usb, centre: 14_350_000), wrong = Demodulator(mode: .lsb, offset: -100_000)
        let radio = DemoSource(realtime: false)
        radio.tune(14_350_000)
        var power: Float = 0
        for _ in 0..<30 { _ = wrong.process(radio.read()!); power = wrong.power }
        XCTAssertFalse(right.audio.isEmpty)
        XCTAssertLessThan(dB(power), -100)   // the signal itself is at -68 dB
    }

    private func decode(_ hz: Double, seconds: Int) -> (station: String?, text: String?) {
        let s = DemoSource.stations.first { $0.hz == hz }!, radio = DemoSource(realtime: false)
        let d = detect(hz + 100_000).min { abs($0.hz - hz) < abs($1.hz - hz) }!
        radio.tune(hz + 100_000)
        let tap = LoopTap(Signal(id: "t", hz: d.hz, mode: s.mode, name: "", band: "", category: d.category, snr: 0, firstSeen: Date(), lastSeen: Date()), centre: hz + 100_000)
        for _ in 0..<seconds * 100 { _ = tap.process(radio.read()!, noise: 1e-14) }
        return tap.decoded()
    }

    func testFMStationsTellTheirNames() {
        for s in DemoSource.stations where !s.name.isEmpty {
            let got = decode(s.hz, seconds: 12)
            XCTAssertEqual(got.station, s.name)
            if !s.text.isEmpty { XCTAssertEqual(got.text, s.text) }
        }
    }

    func testMorseIsRead() {
        let cw = decode(14_030_000, seconds: 25)
        XCTAssertTrue(cw.text?.contains("CQ CQ DE DEMO DEMO K") == true, cw.text ?? "nothing")
        XCTAssertEqual(decode(113_400_000, seconds: 25).station, "DMO")
    }

    private struct Dice: RandomNumberGenerator {      // SplitMix64
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB
            return z ^ z >> 31
        }
    }
    private lazy var firstSeed = ProcessInfo.processInfo.environment["SEED"].flatMap(UInt64.init) ?? .random(in: 1...999_999_999)
    private lazy var seed = firstSeed
    #if canImport(ObjectiveC)
    override func record(_ issue: XCTIssue) {
        var issue = issue
        issue.compactDescription += " (seed \(firstSeed))"
        super.record(issue)
    }
    #else       // XCTest is simpler elsewhere
    override func tearDown() { if testRun?.hasSucceeded == false { print("Seed", firstSeed) }; super.tearDown() }
    #endif
    /// Morse code at 24 kHz with noise; `snr` in dB within 2,500 Hz. `strength` can change over time.
    private func sending(_ text: String, wpm: Double, tone: Double = 700, snr: Double, uneven: Double = 0, strength: (Double) -> Double = { _ in 1 }) -> [Float] {
        // Other noise each time finds what nobody thought of, and the seed allows to repeat it: TEST_RUNNER_SEED=… xcodebuild test
        var dice = Dice(seed: seed)
        defer { seed += 1 }
        var at = 0.5, marks: [(Double, Double)] = []
        func length(_ units: Double) -> Double { units * 1.2 / wpm * (1 + .random(in: -uneven...uneven, using: &dice)) }
        let signs = Dictionary(uniqueKeysWithValues: Morse.alphabet.map { ($0.value, $0.key) })
        for c in text {
            guard let s = signs[c] else { at += length(4); continue }
            for m in s { let d = length(m == "." ? 1 : 3); marks.append((at, at + d)); at += d + length(1) }
            at += length(2)
        }
        let noise = 0.1 / (2).squareRoot() / pow(10, snr / 20) * (12_000 / 2_500).squareRoot() * (3).squareRoot()
        var x = (0..<Int((at + 1) * 24_000)).map { _ in Float(.random(in: -noise...noise, using: &dice)) }
        for (a, b) in marks { for i in Int(a * 24_000)..<Int(b * 24_000) { let t = Double(i) / 24_000; x[i] += Float(0.1 * strength(t) * min(1, (t - a) * 200, (b - t) * 200) * sin(2 * .pi * tone * t)) } }
        return x
    }
    /// How much of `sent` is missing or wrong in `got`, from 0 to 1. Spaces don't count.
    private func errors(_ got: String?, _ sent: String) -> Double {
        let a = Array(sent.filter { !$0.isWhitespace }), b = Array((got ?? "").filter { !$0.isWhitespace })
        var row = Array(0...b.count)
        for i in 1...a.count { var before = row[0]; row[0] = i; for j in stride(from: 1, through: b.count, by: 1) { let t = row[j]; row[j] = min(row[j] + 1, row[j - 1] + 1, before + (a[i - 1] == b[j - 1] ? 0 : 1)); before = t } }
        return Double(row[b.count]) / Double(a.count)
    }
    private let contact = "CQ CQ DE DEMO DEMO K DEMO DE TEST GM TNX FER CALL UR RST 579 NAME ANNA QTH OSLO"

    func testWeakMorseIsRead() {
        XCTAssertLessThan(errors(Morse.read(sending(contact, wpm: 20, snr: -6), tones: 450...950)?.text, contact), 0.08)
    }
    func testMorseSentByHandIsRead() {
        for wpm in [12.0, 20, 32] { XCTAssertLessThan(errors(Morse.read(sending(contact, wpm: wpm, snr: 5, uneven: 0.3), tones: 450...950)?.text, contact), 0.08, "\(wpm)") }
    }
    /// Uneven sending can look like a much higher speed at first. With this seed that one used to win, and was then rejected.
    func testAnotherSpeedIsTriedWhenTheFirstIsRejected() {
        seed = 22
        XCTAssertLessThan(errors(Morse.read(sending(contact, wpm: 12, snr: 25, uneven: 0.4), tones: 450...950)?.text, contact), 0.08)
    }
    func testFadingMorseIsRead() {
        let x = sending(contact, wpm: 20, snr: 8) { 0.6 + 0.45 * sin(2 * .pi * 0.15 * $0) }
        XCTAssertLessThan(errors(Morse.read(x, tones: 450...950)?.text, contact), 0.12)
    }
    /// While somebody listens, the sound mostly ends in the middle of a letter. Half an O used to be shown as an E.
    func testALetterAppearsOnlyOnceItIsComplete() {
        let x = sending(contact, wpm: 20, snr: 20)
        for cut in stride(from: 12.0, to: 26, by: 0.37) {
            let shown = (Morse.read(Array(x[..<Int(cut * 24_000)]), tones: 450...950)?.text ?? "-").filter { $0 != " " }
            XCTAssertTrue(contact.filter { $0 != " " }.hasPrefix(shown), "\(cut): \(shown)")
        }
    }
    func testMorseIsReadBesideALouderStation() {
        let x = sending(contact, wpm: 20, snr: 10), y = sending("THE QUICK BROWN FOX JUMPS OVER THE LAZY DOG 1234567890 THE QUICK BROWN FOX", wpm: 22, tone: 880, snr: 10)
        let both = zip(x, y).map { $0 + 3 * $1 }
        XCTAssertLessThan(errors(Morse.read(both, tones: 450...950)?.text, String(contact.prefix(contact.count * both.count / x.count))), 0.1)
    }
    /// Two who send at different speeds, a little apart and one much weaker, over longer than is read at once.
    func testAMorseConversationStaysWhileListening() {
        let turns = [(contact, 24.0, 700.0, 1.0), ("TEST DE DEMO R R GM ANNA UR 559 IN KIEL NAME TOM RIG 100W ES DIPOLE K", 17, 725, 0.5), ("DEMO DE TEST R FB TOM WX RAIN 73 ES GL SK", 24, 700, 1)]
        let heard = MorseText()
        var all: [Float] = [], shown = ""
        for (text, wpm, tone, level) in turns { all += sending(text, wpm: wpm, tone: tone, snr: 8) { _ in level } + (0..<72_000).map { _ in .random(in: -0.02...0.02) } }
        for at in stride(from: 0, to: all.count, by: 48_000) {
            heard.hear(Array(all[at..<min(all.count, at + 48_000)])); heard.read(waiting: true)
            let now = heard.text ?? ""
            if shown.count > 80 { XCTAssertTrue(now.hasPrefix(String(shown.dropLast(80)))) }      // what was read long ago stays as it is
            shown = now
        }
        XCTAssertLessThan(errors(shown, turns.map(\.0).joined(separator: " ")), 0.06, shown)
        XCTAssertGreaterThanOrEqual(shown.split(separator: "\n").count, 3, shown)
    }

    /// A picture from one frequency was shown at the next one too, because both had the same name.
    func testWhatIsTunedInByHandIsToldApart() {
        func signal(_ id: String, _ hz: Double) -> Signal { Signal(id: id, hz: hz, mode: .usb, name: "", band: "", category: .ham, snr: 0, firstSeen: Date(), lastSeen: Date()) }
        XCTAssertNotEqual(signal(Signal.byHand, 14_070_000).key, signal(Signal.byHand, 21_070_000).key); XCTAssertEqual(signal(Signal.byHand, 14_070_000).key, signal(Signal.byHand, 14_070_000.2).key)
        XCTAssertEqual(signal("14070000 usb", 14_070_000).key, "14070000 usb")
    }
    /// It used to be filed under a signal of its own that nobody ever saw.
    func testWhatIsReadAfterTuningByHandIsShown() {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        // 120 Hz beside the station, where no signal was found, so this is tuned by hand.
        let read = expectation(description: "text"), hz = 14_030_120.0
        read.assertForOverFulfill = false
        let scanner = Scanner(source: DemoSource(realtime: false), loops: LoopStore(folder: folder), callbacks: .init(signals: { all in
            if all.contains(where: { $0.isByHand && $0.hz == hz && $0.text?.contains("DEMO") == true }) { read.fulfill() }
        }))
        scanner.listen(hz, .cw)
        scanner.start()
        wait(for: [read], timeout: 60)
        scanner.stop()
    }
    /// The buttons move by 50 Hz. A known signal nearby must not pull them back.
    func testFineTuningLeavesTheSignal() {
        func signal(_ hz: Double, _ mode: Mode) -> Signal { Signal(id: "\(hz)", hz: hz, mode: mode, name: "", band: "", category: .ham, snr: 20, firstSeen: Date(), lastSeen: Date()) }
        let known = [signal(14_250_010, .usb), signal(999_000, .am)]
        XCTAssertEqual(known.nearest(to: 14_250_000, .usb)?.hz, 14_250_010)
        XCTAssertNil(known.nearest(to: 14_250_060, .usb))
        XCTAssertNil(known.nearest(to: 14_250_000, .cw))
        XCTAssertEqual(known.nearest(to: 999_200, .am)?.hz, 999_000)
    }
    func testTuningByHandPicksTheUsualMode() {
        XCTAssertEqual([14_030_000, 14_250_000, 7_100_000, 9_996_000, 145_500_000, 98_000_000].map(BandPlan.usualMode), [.cw, .usb, .lsb, .cw, .nfm, .wfm])
    }

    /// A beacon that sends its name every 7.5 seconds, always with the same noise for the same number. Dots last 0.1 s.
    private func beacon(_ name: String, seconds: Int, from begin: Int = 0, level: Double, noise: Float, _ dice: inout Dice) -> [Float] {
        let keys = Morse.keying(name), round = 24_000 * 15 / 2
        return (0..<24_000 * seconds).map { i -> Float in
            let k = i < begin ? keys.count : (i - begin) % round / 2_400
            return (k < keys.count && keys[k] ? Float(level * sin(2 * .pi * 1_020 * Double(i) / 24_000)) : 0) + .random(in: -noise...noise, using: &dice)
        }
    }
    /// As heard from a real beacon: clicks every half second, as strong as the Morse tone, used to count as dots.
    func testBeaconNameIsReadThroughClicks() {
        for (name, seed) in (1...12).flatMap({ [("DMO", UInt64($0)), ("WLO", UInt64($0))] }) {
            var dice = Dice(seed: seed), x = beacon(name, seconds: 60, level: 0.3, noise: 0.02, &dice)
            for k in 0..<118 { let c = k * 12_100 + .random(in: 0..<900, using: &dice); for i in c..<min(c + .random(in: 20...120, using: &dice), x.count) { x[i] += (i - c) % 24 < 12 ? 6 : -6 } }
            XCTAssertEqual(Morse.name(x, tones: 980...1_060), name, "noise \(seed)")
            if seed == 1 { XCTAssertNil(Morse.name(x.map { _ in .random(in: -1...1, using: &dice) }, tones: 980...1_060)) }
        }
    }

    /// Crackles as long as a dot, much stronger than the beacon. One of the two ways to read a name then finds an LO or a WLT now and
    /// then, so the better one has to be asked first.
    func testCracklesDontChangeABeaconsName() {
        var read = 0
        for seed in 1...50 {
            var dice = Dice(seed: UInt64(seed)), x = beacon("WLO", seconds: 60, level: 0.02, noise: 0.02, &dice)
            for _ in 0..<120 { let c = Int.random(in: 0..<x.count - 1_300, using: &dice); for i in c..<c + .random(in: 200..<1_200, using: &dice) { x[i] += .random(in: -0.5...0.5, using: &dice) } }
            let got = Morse.name(x, tones: 980...1_060)
            XCTAssertTrue(got == nil || got == "WLO", "\(got ?? ""), noise \(seed)")
            if got != nil { read += 1 }
        }
        XCTAssertGreaterThanOrEqual(read, 48)
    }

    /// A visit of some seconds holds the name only twice, and not every dot is clean.
    func testBeaconNameIsReadFromAShortVisit() {
        for name in ["DMO", "WLO"] {
            var read = 0
            for seed in 1...40 {
                var dice = Dice(seed: UInt64(seed))
                let hum = beacon(name, seconds: 19, from: 24_000 * 4, level: 0.02, noise: 0.12, &dice).enumerated().map { $1 + Float(0.1 * sin(2 * .pi * 30 * Double($0) / 24_000 + Double(seed))) }
                let got = Morse.name(hum, tones: 980...1_060)
                XCTAssertTrue(got == nil || got == name, "\(got ?? "") for \(name), noise \(seed)")
                if got != nil { read += 1 }
            }
            XCTAssertGreaterThanOrEqual(read, 38, name)
        }
    }

    /// Noise, a steady tone, speech-like pulsing: none of it may turn into text.
    func testNothingIsReadWhereThereIsNoMorse() {
        for seed in 0..<40 {
            var v: Float = 0
            let x = (0..<24_000 * 12).map { i -> Float in
                let t = Double(i) / 24_000
                v = v * 0.9 + .random(in: -0.1...0.1)
                switch seed % 4 {
                case 0: return .random(in: -0.5...0.5)
                case 1: return Float(0.5 * sin(2 * .pi * 700 * t)) + v
                case 2: return Float(0.5 * sin(2 * .pi * 700 * t) * (0.6 + 0.4 * sin(2 * .pi * (2 + Double(seed) / 8) * t))) + v
                default: return Float(0.5 * sin(2 * .pi * 700 * t) * abs(sin(2 * .pi * 1.3 * t) * sin(2 * .pi * (3.1 + Double(seed) / 10) * t))) + v
                }
            }
            XCTAssertNil(Morse.read(x, tones: 450...950), "case \(seed)")
        }
    }

    private func catching(_ pulses: [Pulse], snr: Float) -> [Burst] { Self.catching(pulses, snr: snr) }
    /// Radio samples of one transmission, `snr` dB above noise measured over 256 kHz.
    static func catching(_ pulses: [Pulse], snr: Float) -> [Burst] {
        let n = (Int(pulses.reduce(0) { $0 + $1.on + $1.off } / 1e4) + 30) * Rate.block
        let a = Float(0.01) * pow(10, snr / 20), noise = Float(0.01) * Float(1.5).squareRoot() * Float(Rate.radio / 256_000).squareRoot()
        var x = IQ(re: (0..<n).map { _ in .random(in: -noise...noise) }, im: (0..<n).map { _ in .random(in: -noise...noise) })
        var t = 0.1
        for p in pulses {
            for i in Int(t * Rate.radio)..<Int((t + p.on / 1e6) * Rate.radio) {
                let f = 2 * Double.pi * (20_000 - PulseCatcher.offset) * Double(i) / Rate.radio
                x.re[i] += a * Float(cos(f)); x.im[i] += a * Float(sin(f))
            }
            t += (p.on + p.off) / 1e6
        }
        let catcher = PulseCatcher()
        return stride(from: 0, to: n, by: Rate.block).flatMap {
            catcher.process(IQ(re: Array(x.re[$0..<$0 + Rate.block]), im: Array(x.im[$0..<$0 + Rate.block])))
        }
    }

    func testEverySensorFormatIsRead() {
        let sent: [(String, Double, Int?, [Pulse])] = [
            ("Nexus type", 21.3, 46, Sensors.nexus(id: 142, channel: 2, temperature: 21.3, humidity: 46)),
            ("Rubicson type", -7.4, nil, Sensors.rubicson(id: 99, channel: 1, temperature: -7.4)),
            ("Prologue type", -0.4, 88, Sensors.prologue(id: 57, channel: 3, temperature: -0.4, humidity: 88)),
            ("GT-WT-02", -12.6, 61, Sensors.gtwt02(id: 77, channel: 2, temperature: -12.6, humidity: 61)),
            ("inFactory", 18.5, 52, Sensors.infactory(id: 121, channel: 1, temperature: 18.5, humidity: 52)),
            ("LaCrosse or TFA", 6.8, 71, Sensors.lacrosse(id: 201, channel: 1, temperature: 6.8, humidity: 71)),
            ("Bresser", -3.0, 80, Sensors.bresser(id: 33, channel: 2, temperature: -3.0, humidity: 80)),
        ]
        for snr: Float in [40, 14] {
            for (model, temperature, humidity, pulses) in sent {
                let got = catching(pulses, snr: snr)
                XCTAssertEqual(got.count, 1, model)
                let r = got.first.flatMap(Sensors.read)
                XCTAssertEqual(r?.model, model, "\(snr) dB")
                XCTAssertEqual(r?.temperature ?? 99, temperature, accuracy: 0.11, model)
                XCTAssertEqual(r?.humidity, humidity, model)
                XCTAssertEqual(got.first?.snr ?? 0, snr, accuracy: 2, model)
                XCTAssertEqual(got.first?.offset ?? 0, 20_000, accuracy: 1_500, model)
            }
        }
    }

    func testNoSensorsInNoiseAndUnknownOnesAreDescribed() {
        XCTAssertTrue(catching([Pulse(on: 0, off: 5_000_000)], snr: 0).isEmpty)
        let bits = [1, 0, 1, 1, 0, 0, 1, 0, 1, 1, 1, 0, 0, 1, 0, 1, 1, 0, 0, 0], message = [Pulse(on: 700, off: 7_000)] + bits.map { Pulse(on: 700, off: $0 == 0 ? 1_500 : 3_000) }
        let b = catching(message + message + message + [Pulse(on: 700, off: 7_000)], snr: 30)
        XCTAssertEqual(b.count, 1)
        XCTAssertNil(b.first.flatMap(Sensors.read))
        XCTAssertEqual(b.first.flatMap(Sensors.describe)?.bits, "20 bits: " + bits.map(String.init).joined())
    }
    func testTyresAreReadThroughNoise() {
        let catcher = TyreCatcher(), sent = TyreCatcher.send(id: 0xDE30_1357, pressure: 2.3, temperature: -4)
        var x = IQ(re: (0..<51_200).map { _ in .random(in: -1.2...1.2) }, im: (0..<51_200).map { _ in .random(in: -1.2...1.2) })
        for i in 0..<sent.count { x.re[30_000 + i] += sent.re[i] * 1.2; x.im[30_000 + i] += sent.im[i] * 1.2 }
        var heard: [TyreCatcher.Heard] = []
        for at in stride(from: 0, to: x.count, by: 2_560) { heard += catcher.process(IQ(re: Array(x.re[at..<at + 2_560]), im: Array(x.im[at..<at + 2_560]))) }
        XCTAssertEqual(heard.map(\.tyre.id), ["de301357"])
        XCTAssertEqual(heard.first?.tyre.pressure ?? 0, 2.3, accuracy: 0.02)
        XCTAssertEqual(heard.first?.tyre.temperature, -4)
    }
    /// Any of hundreds of wrong places to begin can pass the checksum by chance. Taking the first one that did
    /// invented a tyre in 2 to 5 of 1,000 messages, however strong they were.
    func testNoTyreIsInvented() {
        for k in 0..<400 {
            let id = UInt32(truncatingIfNeeded: 0xDE30_0000 + k * 7_919), sent = TyreCatcher.send(id: id, pressure: 1.5 + Double(k % 50) / 30, temperature: Double(k % 60) - 10)
            let z = IQ(re: sent.re.map { $0 + .random(in: -0.4...0.4) }, im: sent.im.map { $0 + .random(in: -0.4...0.4) })
            let quiet = [Float](repeating: 0.001, count: 300)
            XCTAssertEqual(TyreCatcher.read(IQ(re: quiet + z.re + quiet, im: quiet + z.im + quiet))?.id, String(format: "%08x", id))
        }
    }
    func testWheelsOfACarStayTogetherForAnHour() {
        var cars: [Car] = []
        func hear(_ id: String, _ bar: Double, _ minutes: Double) { Car.add(.init(tyre: Tyre(make: "Toyota type", id: id, pressure: bar, temperature: 10), time: Date(timeIntervalSince1970: minutes * 60), snr: 10), to: &cars) }
        hear("de300001", 2.3, 0); hear("de301357", 2.3, 1); hear("de309999", 1.8, 2); hear("ab120000", 2.5, 3); hear("de300001", 2.2, 4)
        XCTAssertEqual(cars.map(\.wheels.count), [3, 1])
        XCTAssertEqual(cars[0].gap ?? 0, 0.5, accuracy: 0.001)
        XCTAssertNil(cars[1].gap)
        hear("ab120000", 2.5, 63)
        XCTAssertEqual(cars.map(\.wheels.count), [1, 1])
        // Also when nothing else is heard.
        Car.forget(&cars, now: Date(timeIntervalSince1970: 63 * 60 + 3_601))
        XCTAssertTrue(cars.isEmpty)
    }
    func testInterferenceIsNoUnknownSensor() {
        let spikes = (0..<40).map { _ in Pulse(on: 45, off: 800) }
        XCTAssertNil(Sensors.describe(Burst(pulses: spikes, time: Date(), snr: 7, offset: 0)))
    }

    func testDemoHasThreeThermometers() {
        let radio = DemoSource(realtime: false), catcher = PulseCatcher()
        XCTAssertTrue(radio.tuneToSensors(converted: nil))
        var models = Set<String>()
        for _ in 0..<1_500 { for b in catcher.process(radio.read()!) { if let r = Sensors.read(b) { models.insert(r.model) } } }
        XCTAssertEqual(models, ["Nexus type", "Prologue type", "LaCrosse or TFA"])
    }

    func testScrollingMessagesDontBecomeTheStationsName() {
        var s = Signal(id: "x", hz: 1e8, mode: .wfm, name: "FM radio", band: "", category: .radio, snr: 0, firstSeen: Date(), lastSeen: Date())
        s.heard(names: ["tel. 555": 5, "Tune in!": 4])
        s.heard(names: ["Radio X": 3])
        XCTAssertEqual(s.station, "Radio X")
    }

    func testInterferenceIsForgottenSoonerThanStations() {
        func patience(times: Int, station: String? = nil) -> Double {
            var s = Signal(id: "x", hz: 1e6, mode: .am, name: "", band: "", category: .other, snr: 20, firstSeen: Date(), lastSeen: Date())
            s.times = times; s.station = station
            return Scanner.patience(s)
        }
        XCTAssertLessThan(patience(times: 1), patience(times: 10))
        XCTAssertLessThan(patience(times: 10), patience(times: 1, station: "Radio X"))
    }

    func testOnlySignalsWithContentAreListed() {
        var s = Signal(id: "x", hz: 137.4e6, mode: .nfm, name: "Weather satellites", band: "Weather satellites", category: .satellite, snr: 12, firstSeen: Date(), lastSeen: Date())
        XCTAssertFalse(s.hasContent); XCTAssertFalse(s.isHere())
        XCTAssertEqual(s.title, "Unknown, in the weather satellite band")
        XCTAssertLessThan(Scanner.patience(s), 86_400)
        s.times = 2
        XCTAssertTrue(s.isHere()); XCTAssertFalse(s.isHere(now: Date().addingTimeInterval(700)))
        s.text = "Picture, 300 lines"
        XCTAssertTrue(s.hasContent); XCTAssertEqual(s.title, "Weather satellites"); XCTAssertEqual(Scanner.patience(s), 7 * 86_400)
        let noise = Signal(id: "y", hz: 7.1e6, mode: .lsb, name: "40 m", band: "40 m", category: .ham, snr: 12, firstSeen: Date(), lastSeen: Date())
        XCTAssertFalse(noise.hasContent); XCTAssertEqual(noise.title, "40 m")
    }

    private func detect(_ centre: Double) -> [Detection] {
        let radio = DemoSource(realtime: false)
        radio.tune(centre)
        return detect(centre, radio)
    }
    private func detect(_ centre: Double, _ radio: DemoSource) -> [Detection] {
        var x = IQ()
        for _ in 0..<20 { let b = radio.read()!; x.re += b.re; x.im += b.im }
        return Detector(spectrum: Spectrum().power(x), centre: centre).find()
    }

    func testDetectorFindsEachStationOnceAtItsFrequency() {
        // The demo's DMR repeater keeps quiet until 20 February 2027, see DigitalVoice.dmrFrom.
        for s in DemoSource.stations where s.mode != .lrpt && (s.data != .dmr || DigitalVoice.dmrOn) {
            let centre = Scanner.windows.min { abs($0 - s.hz) < abs($1 - s.hz) }!
            let radio = DemoSource(realtime: false, epoch: Date(timeIntervalSince1970: 1_800_002_520))      // RWM is silent for one minute in thirty, and the weather map for half of eight
            radio.tune(centre)
            var near: [Detection] = []
            // Digital stations pause between messages.
            for _ in 0..<(s.data == nil ? 1 : 100) where near.isEmpty { near = detect(centre, radio).filter { abs($0.hz - s.hz) < (s.mode == .wfm ? 60_000 : 3_000) } }
            XCTAssertEqual(near.count, 1, "\(s.hz): \(near.map(\.hz))")
            XCTAssertEqual(near.first?.hz ?? 0, s.hz, accuracy: s.mode == .usb || s.mode == .lsb ? 2_000 : s.mode == .cw ? 30 : 1, "\(s.hz)")
        }
    }

    /// The beginning and the end of a transmission click. At every moment of a slot there is one signal or none.
    func testClicksOfDigitalStationsAreNotStations() {
        let hz = 14_074_000.0, centre = Scanner.windows.min { abs($0 - hz) < abs($1 - hz) }!, radio = DemoSource(realtime: false)
        radio.tune(centre)
        for _ in 0..<160 {      // two slots
            XCTAssertLessThanOrEqual(detect(centre, radio).filter { abs($0.hz - hz) < 3_000 }.count, 1)
            _ = radio.read()    // so that the looks fall on ever other moments
        }
    }

    /// Olivia is called right below FT8, and at these moments a click of FT8 reached down to there.
    func testClicksOfFT8AreNotOlivia() {
        let hz = 14_074_000.0, centre = Scanner.windows.min { abs($0 - hz) < abs($1 - hz) }!
        for (epoch, looks) in [(1_800_002_960.0, 24), (1_800_008_880, 4), (1_800_009_255, 48), (1_800_001_855, 28)] {
            let radio = DemoSource(realtime: false, epoch: Date(timeIntervalSince1970: epoch)); radio.tune(centre)
            for n in 0..<looks {
                XCTAssertFalse(detect(centre, radio).contains { $0.name == "Olivia" }, "\(epoch), look \(n)")
                _ = radio.read()
            }
        }
    }
    func testOliviaBesideFT8IsFound() {
        let centre = 14_100_000.0
        /// Several tones at once look like a station over a while.
        func found(olivia: Float, ft8: Float) -> Set<Double> {
            var x = IQ(re: (0..<20 * Rate.block).map { _ in .random(in: -1e-4...1e-4) }, im: (0..<20 * Rate.block).map { _ in .random(in: -1e-4...1e-4) })
            for (middle, level) in [(14_072_900.0, olivia), (14_075_200, ft8)] where level > 0 { for k in 0..<8 {
                let w = 2 * Double.pi * (middle - centre + (Double(k) - 3.5) * 31.25) / Rate.radio
                for i in 0..<x.count { let a = (w * Double(i) + Double(k * k)).truncatingRemainder(dividingBy: 2 * .pi); x.re[i] += level * Float(cos(a)); x.im[i] += level * Float(sin(a)) }
            } }
            return Set(Detector(spectrum: Spectrum().power(x), centre: centre).find().map(\.hz).filter { abs($0 - 14_073_000) < 3_000 })
        }
        XCTAssertEqual(found(olivia: 1e-4, ft8: 0), [14_071_500]); XCTAssertEqual(found(olivia: 1e-4, ft8: 3e-4), [14_071_500, 14_074_000])
        XCTAssertEqual(found(olivia: 0, ft8: 3e-4), [14_074_000])
    }

    /// Its 120 kHz of even noise must not be taken for a row of voice channels. The scanner looks for it in another way.
    func testSatelliteIsNotTakenForOtherSignals() {
        let hz = BandPlan.weatherSatellites.max()!
        for shift in [-200_000.0, -100_000, 60_000, 150_000, 250_000] {
            XCTAssertEqual(detect(hz + shift).filter { abs($0.hz - hz) < 80_000 }.map(\.hz), [])
        }
    }

    func testEmptySpectrumHasNoSignals() {
        for centre in Scanner.windows.filter({ w in DemoSource.stations.allSatisfy { abs($0.hz - w) > 600_000 } }).prefix(80) {
            XCTAssertEqual(detect(centre).map(\.hz), [], "false signal near \(centre)")
        }
    }

    /// A window of even noise with `add` on top, which says how much stronger it is at an offset from the middle in Hz.
    private func window(_ add: (Double) -> Double) -> [Float] { (0..<4_096).map { i in Float(1e-10 * .random(in: 0.8...1.2) * (1 + add(Double(i - 2_048) * Rate.radio / 4_096))) } }
    /// Somebody talks: 8 kHz wide.
    private func voice(_ hz: Double, _ at: Double, _ dB: Double) -> Double { abs(hz - at) < 4_000 ? pow(10, dB / 10) : 0 }
    /// One line, hardly wider than a point of the spectrum.
    private func line(_ hz: Double, _ at: Double, _ dB: Double) -> Double { let x = (hz - at) / 150; return pow(10, dB / 10) * exp(-x * x) }

    /// It used to fill the list with a signal on nearly every channel.
    func testWideNoiseIsNoRowOfSignals() {
        for (centre, voiceHz) in [(438_900_000.0, 438_937_500.0), (124_500_000, 124_550_000)] {
            for (from, to) in [(-400_000.0, 400_000.0), (-400_000, 60_000), (-250_000, 250_000)] {
                // Not quite even, and 12 to 17 dB strong.
                func noise(_ hz: Double) -> Double { hz > from && hz < to ? pow(10, 1.45 + 0.25 * sin(hz / 31_000)) : 0 }
                XCTAssertEqual(Detector(spectrum: window(noise), centre: centre, knownFloor: 0.9e-10).find().map(\.hz), [], "noise from \(from) to \(to) at \(centre)")
                // Somebody who talks in the middle of it is still found.
                let found = Detector(spectrum: window { noise($0) + self.voice($0, voiceHz - centre, 28) + self.line($0, voiceHz - centre, 36) }, centre: centre, knownFloor: 0.9e-10).find()
                XCTAssertTrue(found.contains { abs($0.hz - voiceHz) < 1 }, "\(centre), \(from)"); XCTAssertLessThanOrEqual(found.count, 2)
            }
        }
    }

    /// Its crystal swings 28.8 million times a second, and it hears the multiples.
    func testTheReceiversOwnTonesAreNobody() {
        func find(_ centre: Double, _ crystal: Double?, _ add: (Double) -> Double) -> [Detection] { Detector(spectrum: window { add($0 + centre) }, centre: centre, crystal: crystal).find() }
        for hz in [144e6, 230.4e6, 432e6, 864e6] {
            let tone = find(hz + 200_000, 28.8e6) { self.line($0, hz + 60, 28) }.filter { abs($0.hz - hz) < 1_000 }
            XCTAssertFalse(tone.isEmpty, "\(hz)"); XCTAssertTrue(tone.allSatisfy { $0.own && $0.bare && $0.category == .other }, "\(hz)")
            XCTAssertFalse(find(hz + 200_000, nil) { self.line($0, hz + 60, 28) }.contains(where: \.own), "another receiver has no such crystal")
            XCTAssertFalse(find(hz + 200_000, 28.8e6) { self.line($0, hz + 50_000, 28) }.contains(where: \.own), "beside it")
        }
        let voice = find(230.6e6, 28.8e6) { self.line($0, 230.4e6, 34) + self.voice($0, 230.4e6, 24) }.filter { abs($0.hz - 230.4e6) < 1_000 }
        XCTAssertFalse(voice.isEmpty); XCTAssertFalse(voice.contains(where: \.own), "somebody talks there")
        XCTAssertFalse(find(115.4e6, 28.8e6) { self.line($0, 115.2e6, 28) }.contains(where: \.own), "that may be a beacon for aircraft")
    }

    /// Lines at equal distances, every other one weaker, that wander from look to look.
    func testLinesOfAPowerSupplyAreNoSignals() {
        let centre = 167_700_000.0
        for step in [62_300.0, 97_000, 110_200, 143_900, 160_700] { for shift in stride(from: 0.0, to: 1, by: 0.21) {
            func comb(_ hz: Double) -> Double { let k = ((hz / step) - shift).rounded(); return line(hz, (k + shift) * step, Int(k) % 2 == 0 ? 25 : 18) }
            XCTAssertEqual(Detector(spectrum: window(comb), centre: centre).find().map(\.hz), [], "every \(step) Hz")
            // A real one between two lines, and a strong one wherever it is.
            let free = ((0.5 + shift) * step / 12_500).rounded() * 12_500
            for (at, dB) in [(free, 15.0), (62_500, 33)] {
                let found = Detector(spectrum: window { comb($0) + self.voice($0, at, dB) }, centre: centre).find().map(\.hz)
                XCTAssertTrue(found.contains(centre + at), "\(at) beside lines every \(step) Hz: \(found)")
            }
        } }
    }

    /// Among many stations some are at equal distances by chance.
    func testManyCarriersAreNoPowerSupply() {
        for count in [8, 15, 30, 55] {
            var taken = 0
            for _ in 0..<60 {
                let at = (0..<count).map { _ in Double.random(in: -335_000...335_000) }
                taken += Comb.lines(window { hz in at.reduce(0) { $0 + self.line(hz, $1, 22) } }) { _ in false }.isEmpty ? 0 : 1
            }
            XCTAssertLessThanOrEqual(taken, 6, "with \(count) carriers")
        }
    }

    /// Stations are on a grid as well. Neither some at equal distances nor a full band may be taken for a power supply.
    func testStationsOnAGridStay() {
        func found(_ centre: Double, _ at: [Double], _ shape: @escaping (Double, Double, Double) -> Double) -> [Double] {
            Detector(spectrum: window { hz in at.reduce(0) { $0 + shape(hz, $1, 24) } }, centre: centre).find().map { $0.hz - centre }
        }
        let three = [-100_000.0, 0, 100_000]
        XCTAssertEqual(found(145_500_000, three, voice), three)
        let many = stride(from: -220_000.0, through: 220_000, by: 20_000).map { $0 }       // every other channel of CB radio
        XCTAssertEqual(found(27_185_000, many, line), many)
        XCTAssertEqual(found(27_185_000, many, voice), many)
        let broadcast = stride(from: -297_000.0, through: 297_000, by: 9_000).map { $0 }
        XCTAssertGreaterThan(found(999_000, broadcast, line).count, 55)
    }

    /// Spectrum of a window with DAB blocks 25 dB above the noise.
    private func dab(_ present: Set<String>, centre: Double) -> [Float] {
        (0..<4096).map { i in
            let hz = centre + Double(i - 2048) * Rate.radio / 4096
            let on = BandPlan.dabBlocks.contains { present.contains($0.name) && abs($0.hz - hz) < 768_000 }
            return (on ? 3e-8 : 1e-10) * .random(in: 0.8...1.2)
        }
    }

    func testDabBlocksAreFoundByTheirGaps() {
        let on: Set<String> = ["5A", "7B", "7C", "11A", "12C"]
        var found = Set<String>()
        for c in Scanner.windows where (174e6...230e6).contains(c) {
            found.formUnion(Detector(spectrum: dab(on, centre: c), centre: c).find().map { $0.name.replacingOccurrences(of: "DAB block ", with: "") })
        }
        XCTAssertEqual(found, on)
        // A raised but even noise floor is not DAB.
        let flat = [Float](repeating: 3e-8, count: 4096)
        XCTAssertTrue(Detector(spectrum: flat, centre: 200_100_000).find().isEmpty)
    }

    /// Every frequency the tuner is asked for has to come out right, also where its oscillator changes gear.
    func testRTLTunerIsSetToTheRightFrequency() {
        for hz in stride(from: 24.0e6, through: 1_766e6, by: 1.7e6) {
            guard let n = RTLChips.oscillator(hz + 3.57e6) else { XCTFail("\(hz)"); continue }
            let got = 57.6e6 * (Double(n.whole) + Double(n.fraction) / 65_536) / Double(2 << n.halvings)
            XCTAssertEqual(got, hz + 3.57e6, accuracy: 450, "\(hz)")
        }
        XCTAssertNil(RTLChips.oscillator(2_000e6))
    }
    /// A station 25 kHz above the middle, too strong for 8 bits, appears again 75 kHz below it. Turned down, it doesn't.
    func testStrongStationsLeaveRoomForNoCopies() {
        func receive(_ h: Headroom, _ size: Float) -> (copy: Float, cut: Float) {
            var re: [Float] = [], im: [Float] = [], full = 0
            for i in 0..<65_536 {
                let t = Double(i) / Rate.radio, a = 2 * .pi * 25_000 * t, s = size / h.makeUp * Float(1 + 0.6 * sin(2 * .pi * 800 * t))
                func byte(_ v: Float) -> Float { let b = max(0, min(255, (127.5 + 128 * v + .random(in: -0.5...0.5)).rounded())); if b == 0 || b == 255 { full += 1 }; return (b - 127.5) / 128 * h.makeUp }
                re.append(byte(s * Float(cos(a)))); im.append(byte(s * Float(sin(a))))
            }
            let p = Spectrum().power(IQ(re: re, im: im)), width = Rate.radio / Double(p.count)
            func peak(_ hz: Double) -> Float { let k = Int((hz / width).rounded()) + p.count / 2; return 10 * log10(p[k - 8...k + 8].max()!) }
            return (peak(-75_000) - peak(25_000), Float(full) / 131_072)
        }
        for size: Float in [0.8, 1.5, 3] {
            var h = Headroom(), steps = 0
            let before = receive(h, size)
            XCTAssertGreaterThan(before.copy, -42); XCTAssertGreaterThan(before.cut, 0.0005)
            while h.next(receive(h, size).cut) != h { h = h.next(receive(h, size).cut); steps += 1 }
            XCTAssertLessThanOrEqual(steps, 5)
            XCTAssertLessThan(receive(h, size).copy, -50)
            XCTAssertGreaterThan(h.step, Headroom.least)
        }
        XCTAssertEqual(Headroom().next(0), Headroom()); XCTAssertEqual(Headroom().makeUp, 1)
        // A click now and then changes nothing, a station does.
        XCTAssertEqual(Headroom.lasting([0, 0.4, 0, 0.3, 0]), 0); XCTAssertEqual(Headroom.lasting([0.4]), 0)
        XCTAssertGreaterThan(Headroom.lasting([0.01, 0.02, 0, 0.01]), 0)
        XCTAssertEqual(Headroom(step: Headroom.least).next(0.5).step, Headroom.least)
    }
    private final class Pretend: RadioSource {
        let title = "", coverage: [ClosedRange<Double>]
        var tuned: [Double] = []
        init(_ c: [ClosedRange<Double>]) { coverage = c }
        func tune(_ hz: Double) { tuned.append(hz) }
        func read() -> IQ? { nil }
        func close() {}
        func tuneToSensors(converted: Double?) -> Bool { false }
    }
    func testEachReceiverSweepsOnlyWhatItHears() {
        XCTAssertEqual(Scanner.windows(for: Pretend(AirspySource.coverage)), Scanner.windows)
        let rtl = Pretend(RTLSource.coverage), windows = Scanner.windows(for: rtl)
        for w in windows { XCTAssertTrue(rtl.covers(w - 300_000) && rtl.covers(w + 300_000), "\(w)") }
        for hz in [7.1e6, 14.2e6, 50.1e6, 100e6, 137.9e6, 145.5e6, 433.5e6, 446.1e6, 868.3e6] { XCTAssertTrue(windows.contains { abs($0 - hz) <= 300_000 }, "\(hz)") }
        for hz in [0.1e6, 18.1e6, 21.2e6, 300e6] { XCTAssertFalse(windows.contains { abs($0 - hz) <= 300_000 }, "\(hz)") }
    }
    func testWindowsCoverEverythingTheAirspyCanHear() {
        // The lowest window reaches down past zero, because the receiver can't be centred any lower.
        for w in Scanner.windows.dropFirst() { XCTAssertTrue(AirspySource.covers(w - 300_000) && AirspySource.covers(w + 300_000), "\(w)") }
        for hz in stride(from: 10_000.0, to: 30_600_000, by: 50_000) { XCTAssertTrue(Scanner.windows.contains { abs($0 - hz) <= 300_000 }, "\(hz)") }
        for hz in stride(from: 60_000_000.0, to: 259_600_000, by: 100_000) { XCTAssertTrue(Scanner.windows.contains { abs($0 - hz) <= 300_000 }, "\(hz)") }
    }

    func testLoopKeepsTheLastMinuteAndIsPlayable() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LoopStore(folder: folder)
        var lengths: [Double] = []
        let done = expectation(description: "encoded")
        done.expectedFulfillmentCount = 2
        for _ in 0..<2 {
            store.append([Int16](repeating: 1_000, count: Int(LoopStore.rate * 45)), to: "x") { lengths.append($0); done.fulfill() }
        }
        wait(for: [done], timeout: 20)
        XCTAssertEqual(lengths, [45, 60])
        #if canImport(AVFoundation) && !PORTABLE
        XCTAssertGreaterThan(try Data(contentsOf: store.audio("x")).count, 5_000)
        #else       // FLAC writes a level that never changes in fewer bytes than that, but loses nothing
        XCTAssertEqual(try Flac.read(store.audio("x")).samples, [Int16](repeating: 1_000, count: Int(LoopStore.rate * 60)))
        #endif
        // A visit to a beacon in which its name came through is kept by itself.
        let alone = expectation(description: "alone")
        store.append([Int16](repeating: 1_000, count: Int(LoopStore.rate * 20)), to: "x", fresh: true) { XCTAssertEqual($0, 20); alone.fulfill() }
        wait(for: [alone], timeout: 20)
    }
}
