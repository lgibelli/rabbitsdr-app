import XCTest

/// Made-up messages for ships and forecasts, sent through the whole receiver with noise added.
final class TeletypeTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {      // SplitMix64, so that a failure can be repeated with TEST_RUNNER_SEED=…
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
    private let seed = ProcessInfo.processInfo.environment["SEED"].flatMap(UInt64.init) ?? .random(in: 1...999_999_999)
    override func record(_ issue: XCTIssue) {
        var issue = issue
        issue.compactDescription += " (seed \(seed))"
        super.record(issue)
    }

    /// `snr` in 500 Hz. `turned` is for receivers that swap the two tones, `strength` for what happens on the way.
    private func receive(_ steps: [Bool], at hz: Double, shift: Double, snr: Double, off: Double = 0, turned: Bool = false, pause: Double = 4, strength: (Double) -> Double = { _ in 1 }) -> (messages: [Message], text: String?) {
        var got: [Message] = [], dice = Dice(seed: seed)
        let lock = NSLock(), centre = hz + 100_000
        let signal = Signal(id: "test", hz: hz, mode: .cw, name: "", band: "", category: .digital, snr: 10, firstSeen: Date(), lastSeen: Date())
        let decoders = Decoders.suitable(for: signal) { if case .message(let m) = $0 { lock.withLock { got.append(m) } } }
        let tap = LoopTap(signal, centre: centre, decoders: decoders)
        // Evenly spread noise is quick to make. What gets through the filters looks like any other.
        let noise = (pow(10, -snr / 10) * Rate.radio / 500 / 2 * 3).squareRoot(), many = (0..<1_000_003).map { _ in Float(.random(in: -noise...noise, using: &dice)) }
        var phase = 0.0, clock = 0.0
        for _ in 0..<Int((Double(steps.count) / 100 + 2 * pause) * 100) {
            var x = IQ(re: [Float](repeating: 0, count: Rate.block), im: [Float](repeating: 0, count: Rate.block))
            let from = Int.random(in: 0..<(many.count - 2 * Rate.block), using: &dice), k = Int(((clock - pause) * 100).rounded())
            let a = steps.indices.contains(k) ? Float(strength(clock - pause)) : 0, up = steps.indices.contains(k) && steps[k] != turned
            let turn = 2 * .pi * (hz - centre + off + (up ? shift / 2 : -shift / 2)) / Rate.radio
            for i in 0..<Rate.block { phase += turn; x.re[i] = a * Float(cos(phase)) + many[from + i]; x.im[i] = a * Float(sin(phase)) + many[from + Rate.block + i] }
            phase.formTruncatingRemainder(dividingBy: 2 * .pi)
            clock += 0.01
            _ = tap.process(x, noise: 1)
        }
        tap.decoders.forEach { $0.finish() }
        return (got, tap.decoded().text)
    }

    private let warning = "BUOY ADRIFT IN POSITION 00-00.5N 000-00.3E.\nSHIPS ARE REQUESTED TO KEEP CLEAR (2 MILES)."
    private let forecast = "NORTH SEA: SOUTHWEST 5 TO 6, VEERING WEST, SHOWERS.\nSEA 2.5 METRES, 1013 HPA."

    func testSafetyMessagesAreRead() {
        for turned in [false, true] {
            let got = receive(Teletype.sending("ZCZC SA12\n\(warning)\nNNNN\n", as: .navtex), at: 518_000, shift: 170, snr: 4, off: 25, turned: turned)
            XCTAssertEqual(got.messages.count, 1)
            XCTAssertEqual(got.messages.first?.from, "SA12")
            XCTAssertEqual(got.messages.first?.text, warning)
            XCTAssertEqual(got.messages.first?.kind, .navtex)
            XCTAssertEqual(got.messages.first?.hz, 518_000)
            XCTAssertEqual(got.messages.first?.meaning, "Navigational warning, from transmitter S")
            XCTAssertEqual(got.text?.contains("KEEP CLEAR"), true)
        }
    }
    func testForecastsAreRead() {
        for (hz, shift, turned) in [(4_583_000.0, 450.0, false), (147_300, 85, true)] {
            let got = receive(Teletype.sending("ZCZC 123\nFQXX70 TEST 010600\n\(forecast)\nNNNN\n", as: .weather), at: hz, shift: shift, snr: 8, off: -20, turned: turned)
            XCTAssertEqual(got.messages.count, 1)
            XCTAssertEqual(got.messages.first?.from, "FQXX70 TEST 010600")
            XCTAssertEqual(got.messages.first?.text, forecast)
            XCTAssertEqual(got.messages.first?.meaning, "Forecast for the sea")
        }
    }
    /// Every letter comes twice, a third of a second apart, so a shorter interruption does no harm.
    func testAShortInterruptionCostsNothing() {
        let got = receive(Teletype.sending("ZCZC SB07\n\(warning)\nNNNN\n", as: .navtex), at: 518_000, shift: 170, snr: 15) { $0 > 9 && $0 < 9.25 ? 0 : 1 }
        XCTAssertEqual(got.messages.first?.text, warning)
    }
    /// What couldn't be read has to show. Guessing would be worse in a warning.
    func testMissingLettersAreShownAsMissing() {
        let text = receive(Teletype.sending("ZCZC SB07\n\(warning)\nNNNN\n", as: .navtex), at: 518_000, shift: 170, snr: 15) { $0 > 9 && $0 < 10.6 ? 0 : 1 }.messages.first?.text ?? ""
        XCTAssertGreaterThan(text.filter { $0 == "_" }.count, 2)
        XCTAssertLessThan(text.filter { $0 == "_" }.count, 14)
        // Apart from the gap, all of it is right.
        XCTAssertTrue(text.hasPrefix(String(warning.prefix(20))), text); XCTAssertTrue(text.hasSuffix(String(warning.suffix(40))), text)
    }
    func testSomebodyWhoComesLateGetsTheRest() {
        let all = Teletype.sending("ZCZC SE30\n\(warning)\n\(forecast)\nNNNN\n", as: .navtex)
        let got = receive(Array(all.dropFirst(1_400)), at: 518_000, shift: 170, snr: 12)
        XCTAssertEqual(got.messages.count, 1)
        XCTAssertNil(got.messages.first?.from)
        XCTAssertEqual(got.messages.first?.text.hasPrefix("… "), true)
        XCTAssertEqual(got.messages.first?.text.hasSuffix(forecast), true)
    }
    func testNothingIsReadFromNoiseOrMorse() {
        for hz in [518_000.0, 4_583_000] {
            XCTAssertNil(receive([], at: hz, shift: 170, snr: 0, pause: 20).text)
            // A carrier that is switched on and off, as in Morse code.
            let got = receive([Bool](repeating: true, count: 4_000), at: hz, shift: 0, snr: 15) { sin($0 * 23) + sin($0 * 31) > 0 ? 1 : 0 }
            XCTAssertNil(got.text); XCTAssertEqual(got.messages, [])
        }
    }

    // MARK: The list

    private func message(_ from: String, _ text: String, hours: Double, _ kind: Message.Kind = .navtex) -> Message { Message(time: Date(timeIntervalSince1970: hours * 3_600), hz: 518_000, kind: kind, from: from, text: text) }

    func testARepeatedMessageIsListedOnceInItsBestCopy() {
        let first = message("SA12", "BUOY ADR_FT", hours: 0), better = message("SA12", "BUOY ADRIFT", hours: 4), worse = message("SA12", "BU__ ADRIFT", hours: 8), later = message("SA12", "SOMETHING ELSE", hours: 30)
        var list = Message.adding([first], to: []).list
        var step = Message.adding([better], to: list)
        XCTAssertEqual(step.list, [better]); XCTAssertEqual(step.added, [better])
        list = step.list
        step = Message.adding([worse], to: list)
        XCTAssertEqual(step.list, [better]); XCTAssertEqual(step.added, [])
        XCTAssertEqual(Message.adding([later], to: list).list, [later, better])
        XCTAssertEqual(Message.adding([worse, better, first], to: []).list, [better])     // as they come from the disk
    }
    func testUrgentMessagesWithTheSameNumberStayApart() {
        let a = message("SD00", "MAN OVERBOARD IN POSITION 00-00N", hours: 0), b = message("SD00", "SHIP ON FIRE, CREW IN LIFEBOATS", hours: 1), again = message("SD00", "MAN OVERB_ARD IN POSITION 00-00N", hours: 2)
        XCTAssertEqual(Message.adding([again, b, a], to: []).list, [b, a])
    }
    func testOtherMessagesMayRepeat() {
        let a = message("Q1ABC", "CQ Q1ABC JJ00", hours: 0, .ft8), b = message("Q1ABC", "CQ Q1ABC JJ00", hours: 0.01, .ft8)
        XCTAssertEqual(Message.adding([b], to: [a]).list, [b, a])
    }
}
