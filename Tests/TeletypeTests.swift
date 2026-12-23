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
    #if canImport(ObjectiveC)
    override func record(_ issue: XCTIssue) {
        var issue = issue
        issue.compactDescription = "Seed \(seed): " + issue.compactDescription       // first, because some logs end at the first new line
        super.record(issue)
    }
    #else       // XCTest is simpler elsewhere
    override func tearDown() { if testRun?.hasSucceeded == false { print("Seed", seed) }; super.tearDown() }
    #endif

    /// `snr` in 500 Hz. `turned` is for receivers that swap the two tones, `strength` for what happens on the way, and
    /// `away` for when the receiver looks elsewhere, with how far its idea of how long that took is off.
    private func receive(_ steps: [Bool], at hz: Double, shift: Double, snr: Double, off: Double = 0, turned: Bool = false, pause: Double = 4, away: (from: Double, seconds: Double, error: Double)? = nil, strength: (Double) -> Double = { _ in 1 }) -> (messages: [Message], text: String?) {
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
            if let away, clock - pause > away.from {
                if clock - pause < away.from + away.seconds { continue }
                if clock - pause < away.from + away.seconds + 0.01 { tap.missed(away.seconds + away.error) }
            }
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
    /// The sender's clock is a little fast, so the place where letters begin has to move along. It once lagged behind with
    /// strong signals, until a sign that changes between letters and figures was lost.
    func testAFastClockIsFollowed() {
        var dice = Dice(seed: seed)
        for (kind, shift) in [(Teletype.Kind.navtex, 170.0), (.weather, 450)] {
            let steps = Teletype.sending(forecast + "\n" + warning + "\n" + forecast, as: kind), n = Int(Double(steps.count) * 11.98)
            var phase = 0.0, x = IQ(re: [], im: [])
            for i in 0..<n {
                phase += 2 * .pi * (steps[min(steps.count - 1, Int(Double(i) / 11.988))] ? shift / 2 : -shift / 2) / Teletype.rate
                x.re.append(Float(cos(phase) + .random(in: -0.6...0.6, using: &dice))); x.im.append(Float(sin(phase) + .random(in: -0.6...0.6, using: &dice)))
            }
            let text = String(Teletype.text(Teletype.read(x, kind, shift: shift)).map(\.character))
            XCTAssertTrue(text.contains(forecast + "\n" + warning + "\n" + forecast.prefix(40)), text)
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
    /// The receiver looks for a satellite for a second in the middle of a message. What it missed has to show, and
    /// nothing else may be wrong, wherever that happens and even if it isn't sure how long it was away.
    func testWhatIsMissedElsewhereIsShownAsMissing() {
        var dice = Dice(seed: seed)
        for (kind, hz, shift, head, body) in [(Teletype.Kind.navtex, 518_000.0, 170.0, "SB07", warning + "\n" + forecast), (.weather, 4_583_000, 450, "123\nFQXX70 TEST 010600", forecast + "\n" + warning)] {
            for _ in 0..<3 {
                let steps = Teletype.sending("ZCZC \(head)\n\(body)\nNNNN\n", as: kind), length = Double(steps.count) / 100
                let away = (from: Double.random(in: length * 0.3...length - 8, using: &dice), seconds: 1.0, error: Double.random(in: -0.03...0.03, using: &dice))
                let got = receive(steps, at: hz, shift: shift, snr: 15, away: away), text = got.messages.first?.text ?? ""
                XCTAssertEqual(got.messages.count, 1)
                let first = text.prefix { $0 != "_" }, last = String(text.reversed().prefix { $0 != "_" }.reversed()), missing = body.count - first.count - last.count
                XCTAssertTrue(body.hasPrefix(first) && body.hasSuffix(last), text)
                XCTAssertTrue((3...20).contains(missing), "\(missing) missing: \(text)")
            }
        }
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
    /// The pauses of a carrier that is switched on and off once passed for the second tone, and Morse code became a text now and then.
    func testTeletypeNeedsBothTones() {
        var dice = Dice(seed: seed)
        for (kind, shift) in [(Teletype.Kind.navtex, 170.0), (.weather, 450), (.weather, 85)] {
            func share(_ up: [Bool?]) -> Float {
                var phase = 0.0, x = IQ(re: [], im: [])
                for k in up { for _ in 0..<12 {
                    phase += 2 * .pi * (k == false ? -shift / 2 : shift / 2) / Teletype.rate
                    let a = k == nil ? 0.0 : 1
                    x.re.append(Float(a * cos(phase) + .random(in: -0.6...0.6, using: &dice))); x.im.append(Float(a * sin(phase) + .random(in: -0.6...0.6, using: &dice)))
                } }
                let pairs = Teletype.steps(x, shift: shift, baud: kind.baud).isPair
                return Float(pairs.filter { $0 }.count) / Float(pairs.count)
            }
            XCTAssertGreaterThan(share(Teletype.sending(warning + forecast, as: kind)), 0.95)
            // Dots and dashes, always on the upper tone.
            XCTAssertLessThan(share((0..<600).flatMap { _ in [Bool?](repeating: true, count: Bool.random(using: &dice) ? 6 : 18) + [nil, nil, nil, nil, nil, nil] }), 0.05)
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
    /// The way it was before, message by message through the whole list. It took seconds for 20,000 messages, but what it gives is right.
    private func slowly(_ new: [Message], to old: [Message]) -> (list: [Message], added: [Message]) {
        guard new.contains(where: \.isBulletin) else { return (new + old, new) }
        func gaps(_ m: Message) -> Int { m.text.count { $0 == "_" } + (m.text.hasSuffix(" …") ? 10_000 : 0) }
        var list = old, added: [Message] = []
        for m in new.reversed() {
            if let i = list.firstIndex(where: m.repeats) { if gaps(list[i]) <= gaps(m) { continue }; list.remove(at: i) }
            list.insert(m, at: 0); added.insert(m, at: 0)
        }
        return (list, added)
    }
    func testRepeatedMessagesAreFoundTheSameAsBefore() {
        var dice = Dice(seed: 1); let kinds: [Message.Kind] = [.navtex, .navtex, .teletype, .ft8], from = ["SA12", "SB12", "SD00", "SD00", "S_12", "FQEN70 EDZW 130800", nil], texts = ["BUOY ADRIFT", "BUOY ADR_FT", "BU__ ADRIFT", "BUOY ADR …", "MAN OVERBOARD IN POSITION 00-00N", "MAN OVERB_ARD IN POSITION 00-00N", ""]
        func some(_ most: Int) -> [Message] { (0..<Int.random(in: 0...most, using: &dice)).map { _ in Message(time: Date(timeIntervalSince1970: .random(in: 0...200_000, using: &dice)), hz: 518_000, kind: kinds.randomElement(using: &dice)!, from: from.randomElement(using: &dice)!, text: texts.randomElement(using: &dice)!) } }
        var repeated = 0, better = 0
        for round in 0..<6_000 {
            let old = some(30), new = some(round % 3 == 0 ? 1 : 12), a = Message.adding(new, to: old), b = slowly(new, to: old)
            XCTAssertEqual(a.list, b.list, "round \(round)"); XCTAssertEqual(a.added, b.added, "round \(round)")
            repeated += new.count - b.added.count; better += old.count + b.added.count - b.list.count
        }
        XCTAssertGreaterThan(repeated, 500, "copies left out"); XCTAssertGreaterThan(better, 500, "copies that took the place of a worse one")
    }
    /// All that is kept comes from the disk at once when the app opens. One bulletin among 20,000 messages took it more than six seconds.
    func testManyMessagesAreListedAtOnce() {
        let all = (0..<20_000).map { message("Q1ABC", "CQ Q1ABC JJ00", hours: 300 - Double($0) / 100, $0 == 9_000 ? .navtex : .ft8) }, began = Date()
        XCTAssertEqual(Message.adding(all, to: []).list.count, 20_000); XCTAssertLessThan(Date().timeIntervalSince(began), 1.5)
    }
    func testOtherMessagesMayRepeat() {
        let a = message("Q1ABC", "CQ Q1ABC JJ00", hours: 0, .ft8), b = message("Q1ABC", "CQ Q1ABC JJ00", hours: 0.01, .ft8)
        XCTAssertEqual(Message.adding([b], to: [a]).list, [b, a])
    }
}
