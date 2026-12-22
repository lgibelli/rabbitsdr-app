import XCTest

/// Digital voice and repeaters without a call sign, through the same FM receiver the app uses.
final class DigitalVoiceTests: XCTestCase {
    private var seed: UInt64 = 7
    // DMR waits for 20 February 2027 in the app, but not in its tests.
    override func setUp() { DigitalVoice.dmrOn = true }
    override func tearDown() { DigitalVoice.dmrOn = Date() >= DigitalVoice.dmrFrom }
    private func gauss() -> Float {
        func uniform() -> Double { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return (Double(seed >> 11) + 0.5) / Double(1 << 53) }
        return Float((-2 * log(uniform())).squareRoot() * cos(2 * .pi * uniform()))
    }

    /// Sends `deviation`, in hertz at 48,000 values a second, as FM on a 2 m repeater frequency, slightly mistuned,
    /// and hears it with the app's own receiver. Nil means no carrier.
    private func listen(_ deviation: [Float?], strength: Float = 1, hz: Double = 145_775_000) -> RepeaterEar {
        let signal = Signal(id: "t", hz: hz, mode: .nfm, name: "", band: "2 m repeaters", category: .ham, snr: 0, firstSeen: Date(), lastSeen: Date())
        let tap = LoopTap(signal, centre: hz + 100_000), up = Int(Rate.radio / Rate.audio), sigma: Float = 0.01
        let perHertz = 2 * sigma * sigma / Float(Rate.radio)
        var phase = 0.0, block = IQ(re: [], im: [])
        for d in deviation + [Float?](repeating: nil, count: Int(0.6 * Rate.audio)) {
            let step = 2 * Double.pi * (Double(d ?? 0) - 100_000 + 180) / Rate.radio, a: Float = d == nil ? 0 : strength
            for _ in 0..<up {
                phase += step
                block.re.append(a * Float(cos(phase)) + sigma * gauss()); block.im.append(a * Float(sin(phase)) + sigma * gauss())
            }
            phase.formTruncatingRemainder(dividingBy: 2 * .pi)
            if block.count == Rate.block { _ = tap.process(block, noise: perHertz); block = IQ(re: [], im: []) }
        }
        _ = tap.ear!.takeCalls(waiting: true)
        return tap.ear!
    }
    /// Symbols, some of them sent without a carrier.
    private func sent(_ symbols: [Float?], _ kind: DigitalVoice.Kind) -> [Float?] {
        let d = DigitalVoice.deviation(symbols.map { $0 ?? 0 }, kind: kind)
        return d.indices.map { symbols[$0 / 10] == nil ? nil : d[$0] }
    }

    func testDMRWaitsUntilThePatentRunsOut() {
        // Midday in London is 20 February in the whole of the United States, Hawaii included.
        var calendar = Calendar(identifier: .gregorian)
        for zone in ["UTC", "Pacific/Honolulu", "America/New_York", "Europe/Rome"] {
            calendar.timeZone = TimeZone(identifier: zone)!
            XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: DigitalVoice.dmrFrom), DateComponents(year: 2027, month: 2, day: 20), zone)
        }
        DigitalVoice.dmrOn = false
        XCTAssertNil(listen(sent(DigitalVoice.dmrRepeater(colour: 1, bursts: 100, call: .init(from: 1_234_567, to: 9)), .dmr)).heard)
        XCTAssertNil(listen(sent(DigitalVoice.dmrRadio(colour: 9, sync: .direct1, superframes: 8), .dmr)).heard)
        XCTAssertEqual(listen(sent(DigitalVoice.fusion(frames: 30), .fusion)).heard?.kind, .fusion, "the others go on")
        XCTAssert(DemoData.dmr.block(at: 1_000).allSatisfy { $0.level == 0 }, "the demo's DMR repeater keeps quiet")
        XCTAssert(DemoData.dstar.block(at: 1_000).allSatisfy { $0.level == 1 })
        if Date() < DigitalVoice.dmrFrom { XCTAssertFalse(HowItWorks.digitalVoice.kind.contains("DMR")); XCTAssertFalse(HowItWorks.digitalVoice.reading.contains("DMR")) }
    }
    func testADMRRepeaterAndItsColour() {
        for colour in [1, 5, 14] {
            let h = listen(sent(DigitalVoice.dmrRepeater(colour: colour, bursts: 100, seed: UInt64(colour)), .dmr)).heard
            XCTAssertEqual(h?.kind, .dmr); XCTAssertEqual(h?.repeater, true); XCTAssertEqual(h?.colour, colour)
            XCTAssertEqual(h?.summary, "Digital voice, DMR, from a repeater, colour code \(colour)")
        }
    }
    func testDMRRadiosTalkingToEachOther() {
        for sync in [DigitalVoice.Sync.direct1, .direct2, .mobile] {
            let h = listen(sent(DigitalVoice.dmrRadio(colour: 9, sync: sync, superframes: 8), .dmr)).heard
            XCTAssertEqual(h?.kind, .dmr, "\(sync)"); XCTAssertEqual(h?.repeater, false, "\(sync)"); XCTAssertEqual(h?.colour, 9, "\(sync)")
        }
    }
    func testFusion() {
        let h = listen(sent(DigitalVoice.fusion(frames: 30), .fusion)).heard
        XCTAssertEqual(h, DigitalVoice.Heard(kind: .fusion))
        XCTAssertEqual(h?.summary, "Digital voice, Yaesu System Fusion")
    }
    func testDStarSaysWhichRepeaterAndWhoSpeaks() {
        let header = DStar.Header(flags: [0x40, 0, 0], second: "Q0DEMO G", first: "Q0DEMO B", me: "Q1NOT", note: "DEMO")
        let h = listen(sent(DStar.bits(header: header, note: "Hello from nowhere", superframes: 7), .dstar)).heard
        XCTAssertEqual(h, DigitalVoice.Heard(kind: .dstar, repeater: true, via: "Q0DEMO B", speaker: "Q1NOT", note: "Hello from nowhere"))
        let direct = listen(sent(DStar.bits(header: DStar.Header(me: "Q2XYZ"), note: "", superframes: 7, seed: 11), .dstar)).heard
        XCTAssertEqual(direct, DigitalVoice.Heard(kind: .dstar, repeater: false, speaker: "Q2XYZ"))
    }
    func testDStarRadiosSayWhereTheyAre() {
        // D-PRS: APRS with D-STAR's own check in front.
        let report = "Q1NOT-A>API705,DSTAR*:!3351.41S/15112.92E[/Made up\r"
        let dprs = String(format: "$$CRC%04X,", DStar.check(Array(report.utf8))) + report
        let h = listen(sent(DStar.bits(header: DStar.Header(me: "Q1NOT"), note: "", gps: dprs, superframes: 12), .dstar)).heard
        XCTAssertEqual(h?.latitude ?? 0, -33.856833, accuracy: 1e-5); XCTAssertEqual(h?.longitude ?? 0, 151.215333, accuracy: 1e-5)
        // A GPS sentence as it comes from the receiver.
        let nmea = DStar.place("$GPGGA,123519,4807.038,N,01131.000,E,1,08,0.9,545.4,M,46.9,M,,*47")
        XCTAssertEqual(nmea?.checked, true); XCTAssertEqual(nmea?.latitude ?? 0, 48.1173, accuracy: 1e-4); XCTAssertEqual(nmea?.longitude ?? 0, 11.516667, accuracy: 1e-5)
        XCTAssertNil(DStar.place("$GPGGA,123519,4807.038,N,01131.000,E,0,00,,,M,,M,,*4E"), "no fix")
        XCTAssertEqual(DStar.place("$GPGLL,4916.45,N,12311.12,W,225444,A*31")?.checked, true)
        XCTAssertNil(DStar.place("$GPGLL,4916.45,N,12311.12,W,225444,V*26"), "it remembers where it was, but doesn't know where it is")
        XCTAssertEqual(DStar.place("$$CRC0000," + report)?.checked, false)
        // One that fails its check counts only when it comes the same way again.
        let wrong = "$$CRC0000," + report
        XCTAssertNil(listen(sent(DStar.bits(header: DStar.Header(me: "Q1NOT"), note: "", gps: wrong, superframes: 4), .dstar)).heard?.latitude)
        XCTAssertNotNil(listen(sent(DStar.bits(header: DStar.Header(me: "Q1NOT"), note: "", gps: wrong + wrong, superframes: 6), .dstar)).heard?.latitude)
    }
    func testADMRRepeaterSaysWhoSpeaksToWhichTalkgroup() {
        let call = DMR.Call(from: 1_234_567, to: 9, alias: "Q1DMR Demo")
        let h = listen(sent(DigitalVoice.dmrRepeater(colour: 1, bursts: 80, call: call), .dmr)).heard
        XCTAssertEqual(h?.radio, 1_234_567); XCTAssertEqual(h?.talkgroup, 9); XCTAssertEqual(h?.slot, 1); XCTAssertEqual(h?.speaker, "Q1DMR Demo")
        XCTAssertEqual(h?.summary, "Digital voice, DMR, from a repeater, colour code 1, Q1DMR Demo (radio 1234567) speaking to talkgroup 9 on slot 1")
        XCTAssertEqual(h?.burst?.levels.count, 144); XCTAssertEqual(h?.burst?.turnBits, true)
    }
    func testDMRRadiosSayWhomTheyCallAndWhereTheyAre() {
        let call = DMR.Call(from: 7_654_321, to: 1_234_567, group: false, latitude: -33.8568, longitude: 151.2153)
        let h = listen(sent(DigitalVoice.dmrRadio(colour: 3, sync: .direct2, superframes: 6, call: call), .dmr)).heard
        XCTAssertEqual(h?.slot, 2); XCTAssertEqual(h?.radio, 7_654_321); XCTAssertEqual(h?.callee, 1_234_567); XCTAssertNil(h?.talkgroup); XCTAssertNil(h?.speaker)
        XCTAssertEqual(h?.latitude ?? 0, -33.8568, accuracy: 0.0001); XCTAssertEqual(h?.longitude ?? 0, 151.2153, accuracy: 0.0001)
        XCTAssertEqual(h?.summary, "Digital voice, DMR, radio to radio, colour code 3, radio 7654321 speaking to radio 1234567 only on slot 2")
        XCTAssertEqual(h?.burst?.levels.count, 132); XCTAssertEqual(h?.burst?.turnBits, false)
    }
    func testARadioTalkingToARepeaterDoesntTellItsTurn() {
        let h = listen(sent(DigitalVoice.dmrRadio(colour: 5, sync: .mobile, superframes: 3, call: .init(from: 2_345_678, to: 91)), .dmr)).heard
        XCTAssertEqual(h?.radio, 2_345_678); XCTAssertEqual(h?.talkgroup, 91); XCTAssertNil(h?.slot)
    }
    func testAWeakDMRCallIsStillRead() {
        // About 12 dB above the noise in the width of the channel, like the test below.
        let h = listen(sent(DigitalVoice.dmrRepeater(colour: 3, bursts: 120, call: .init(from: 2_345_678, to: 91, alias: "Q1WEAK")), .dmr), strength: 0.007).heard
        XCTAssertEqual(h?.radio, 2_345_678); XCTAssertEqual(h?.talkgroup, 91); XCTAssertEqual(h?.speaker, "Q1WEAK")
    }
    func testWeakDigitalVoiceIsStillRecognised() {
        // About 12 dB above the noise in the width of the channel.
        let h = listen(sent(DigitalVoice.dmrRepeater(colour: 3, bursts: 120), .dmr), strength: 0.007).heard
        XCTAssertEqual(h?.kind, .dmr); XCTAssertEqual(h?.repeater, true)
    }
    func testTheChecksumIsTheUsualOne() {
        XCTAssertEqual(DStar.check(Array("123456789".utf8)), 0x906E)
        var bytes = DStar.Header(me: "Q1NOT").bytes
        XCTAssertEqual(DStar.Header(bytes)?.me, "Q1NOT")
        bytes[30] ^= 4
        XCTAssertNil(DStar.Header(bytes))
    }

    /// Something like a voice: noise in syllables, a couple of kilohertz wide.
    private func voice(_ seconds: Double, level: Float = 2_000) -> [Float] {
        var low: Float = 0
        return (0..<Int(seconds * Rate.audio)).map { i in
            low = 0.7 * low + 0.3 * gauss()
            return level * low * Float(max(0, sin(2 * .pi * 2.1 * Double(i) / Rate.audio)))
        }
    }
    func testVoicesTonesAndPacketAreNotDigital() {
        XCTAssertNil(listen(voice(8)).heard, "voice")
        XCTAssertNil(listen((0..<Int(6 * Rate.audio)).map { Float(2_500 * sin(2 * .pi * 1_000 * Double($0) / Rate.audio)) }).heard, "tone")
        XCTAssertNil(listen([Float](repeating: 0, count: Int(6 * Rate.audio))).heard, "carrier")
        let packet = Packet.sound(Packet.frame(from: "Q1DEM-9", to: "APRS", info: "!0000.20N/00000.40E>090/036Made-up car, driving on water"))
        XCTAssertNil(listen(Array(repeating: packet.map { $0 * 3_000 }, count: 6).flatMap { $0 }).heard, "packet")
    }

    // MARK: How turns end

    private func levels(voice: Double, quiet: Double, beep: Double = 0) -> [Float] {
        let talk = (0..<Int(voice * 100)).map { $0 % 37 < 30 ? Float(0.4) : 0.03 }
        let rest = [Float](repeating: 0.025, count: Int(quiet * 50))
        return talk + rest + [Float](repeating: 0.3, count: Int(beep * 100)) + rest
    }
    func testTheEndOfATurn() {
        XCTAssertEqual(RepeaterEar.tail(levels(voice: 4, quiet: 2))!, 2, accuracy: 0.1, "a repeater")
        XCTAssertEqual(RepeaterEar.tail(levels(voice: 4, quiet: 2, beep: 0.2))!, 2.2, accuracy: 0.1, "with a beep")
        XCTAssertEqual(RepeaterEar.tail(levels(voice: 4, quiet: 0))!, 0, accuracy: 0.1, "a radio")
        XCTAssertNil(RepeaterEar.tail([Float](repeating: 0.025, count: 300)), "nobody spoke")
        XCTAssertNil(RepeaterEar.tail(levels(voice: 0.8, quiet: 0)), "too short to tell")
    }
    func testTurnsThroughTheReceiver() {
        func turn(_ lingers: Double) -> [Float?] { voice(4).map(Optional.some) + [Float?](repeating: 0, count: Int(lingers * Rate.audio)) + [Float?](repeating: nil, count: Int(Rate.audio)) }
        let repeater = listen((0..<3).flatMap { _ in turn(2) }).takeTails(), radio = listen((0..<3).flatMap { _ in turn(0) }).takeTails()
        XCTAssertEqual(repeater.count, 3); XCTAssertEqual(radio.count, 3)
        for t in repeater { XCTAssertEqual(t, 2, accuracy: 0.3) }
        for t in radio { XCTAssertLessThan(t, 0.4) }
    }
    func testWhatAFrequencySaysAboutItself() {
        var c = Channel(hz: 145_700_000, mode: .nfm, since: Date())
        XCTAssertNil(c.summary)
        c.tails = [2.1, 1.7]
        XCTAssertNil(c.ending, "two turns aren't enough")
        c.tails = [2.1, 1.7, 2.4, 0.3]
        XCTAssertEqual(c.ending, .lingers(2.1)); XCTAssertTrue(c.isRepeater)
        XCTAssertEqual(c.summary, "Repeater, its carrier stays on about 2 seconds after each turn")
        c.tone = 71.9
        XCTAssertEqual(c.summary, "Repeater, its carrier stays on about 2 seconds after each turn, sends a low tone of 71.9 Hz")
        c.call = "Q0DEMO"
        XCTAssertEqual(c.summary, "Repeater, sends a low tone of 71.9 Hz")
        c = Channel(hz: 145_500_000, mode: .nfm, since: Date())
        c.tails = [0.1, 0.2, 0.4]
        XCTAssertEqual(c.ending, .stops); XCTAssertFalse(c.isRepeater)
        XCTAssertEqual(c.summary, "Ham radio, talking directly, without a repeater")
        c.digital = .init(kind: .dstar, repeater: true, via: "Q0DEMO B")
        XCTAssertEqual(c.summary, "Digital voice, D-STAR, from the repeater Q0DEMO B")
        XCTAssertEqual(Channel.seconds(1.2), "about 1 second"); XCTAssertEqual(Channel.seconds(1.3), "about 1.5 seconds")
    }

    // MARK: The demo

    private func recognised(_ hz: Double, timeout: Double = 120, _ test: @escaping (Signal) -> Bool) {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let known = expectation(description: "\(hz)")
        known.assertForOverFulfill = false
        let last = NSLock(), seen = NSMutableArray()
        let scanner = Scanner(source: DemoSource(realtime: false), loops: LoopStore(folder: folder), callbacks: .init(signals: { all in
            for s in all where abs(s.hz - hz) < 3_000 { last.withLock { seen.add("\(s.station ?? "-") \(s.digital?.rawValue ?? "-") \(s.text ?? "-")") } }
            if all.contains(where: { abs($0.hz - hz) < 3_000 && test($0) }) { known.fulfill() }
        }))
        scanner.listen(hz, .nfm)
        scanner.start()
        if XCTWaiter.wait(for: [known], timeout: timeout) != .completed {
            XCTFail("last seen: " + last.withLock { (seen.lastObject as? String) ?? "nothing" } + ", texts: " + last.withLock { Set(seen.compactMap { $0 as? String }).joined(separator: " | ") })
        }
        scanner.stop()
    }
    func testTheDemoDMRRepeater() {
        recognised(145_775_000) { $0.digital == .dmr && $0.text == "Digital voice, DMR, from a repeater, colour code 1, Q1DMR Demo (radio 1234567) speaking to talkgroup 9 on slot 1" }
    }
    func testTheDemoDStarRepeater() {
        recognised(145_612_500) { $0.digital == .dstar && $0.station == "Q0DEMO B" && $0.text == "Digital voice, D-STAR, from the repeater Q0DEMO B, Q1NOT speaking: “Made up, not on air”" }
    }
    func testTheDemoRepeaterWithoutACallSign() {
        // How long the voice of the demo takes depends on the Mac.
        recognised(145_700_000, timeout: 180) { $0.text?.wholeMatch(of: /Repeater, its carrier stays on about [0-9.]+ seconds after each turn, sends a low tone of 71.9 Hz/) != nil }
    }
}
