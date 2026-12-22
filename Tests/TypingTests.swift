import Accelerate
import XCTest

final class TypingTests: XCTestCase {
    private let rate = 12_000.0, start = Date(timeIntervalSince1970: 1_780_000_000)

    /// Always the same noise, so that the tests always give the same result.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64 = 42
        mutating func next() -> UInt64 { state &+= 0x9E37_79B9_7F4A_7C15; var z = state; z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB; return z ^ z >> 31 }
    }
    private func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * rate)) }
    /// Noise so strong that a tone of the strength 1 is so many dB above it in 2,500 Hz, as amateurs count.
    private func noisy(_ x: [Float], _ snr: Double) -> [Float] {
        var dice = Dice()
        let sigma = Float((0.5 / pow(10, snr / 10) * rate / 5_000).squareRoot())
        return x.map { $0 + sigma * Float((-2 * log(Double.random(in: 1e-12..<1, using: &dice))).squareRoot() * cos(Double.random(in: 0..<2 * .pi, using: &dice))) }
    }
    private func mixed(_ all: [Float]...) -> [Float] {
        var out = [Float](repeating: 0, count: all.map(\.count).max()!)
        for x in all { for (i, v) in x.enumerated() { out[i] += v } }
        return out
    }
    private func psk(_ text: String, _ hz: Double) -> [Float] { PSK31.sound(text, hz: hz, rate: rate) }
    private func rtty(_ text: String, _ hz: Double) -> [Float] {
        let idle = [Bool](repeating: true, count: 60), steps = idle + Teletype.sending(text, as: .amateur) + idle
        var phase = 0.0
        return (0..<Int(Double(steps.count) * 0.011 * rate)).map { i in phase += 2 * .pi * (hz + (steps[min(steps.count - 1, Int(Double(i) / rate / 0.011))] ? 85 : -85)) / rate; return Float(sin(phase)) }
    }
    /// A busy Mac reads in larger pieces, and a fast one in small ones.
    private func read(_ x: [Float], lower: Bool = false, pieces seconds: Double = 1.1, live: ((String) -> Void)? = nil) -> [Message] {
        var got: [Message] = []; let lock = NSLock()
        let r = TypingReader(dial: 14_070_000, isLower: lower) { if case .message(let m) = $0 { lock.withLock { got.append(m) } } }
        let n = Int(seconds * rate)
        for i in stride(from: 0, to: x.count, by: n) {
            r.hear(Array(x[i..<min(x.count, i + n)]), at: start.addingTimeInterval(Double(min(x.count, i + n)) / rate))
            r.wait(); if let live, let t = r.text { live(t) }
        }
        r.finish()
        return got.sorted { $0.time < $1.time }
    }

    // MARK: PSK31

    func testLettersOfPSK31() {
        XCTAssertEqual(PSK31.codes.count, 128); XCTAssertEqual(Set(PSK31.codes).count, 128)
        for (c, bits) in [(" ", "1"), ("e", "11"), ("t", "101"), ("o", "111"), ("E", "1110111"), ("Z", "1010101101"), ("0", "10110111"), ("\n", "11101")] {
            XCTAssertEqual(PSK31.codes[Int(c.unicodeScalars.first!.value)], bits.map { $0 == "1" }, c)
        }
        for c in PSK31.codes { XCTAssertTrue(c.first! && c.last! && !zip(c, c.dropFirst()).contains { !$0 && !$1 }, "two zeros are the gap between letters") }
    }
    func testAConversationInPSK31() {
        let a = "CQ CQ CQ de Q1DEM Q1DEM Q1DEM pse k\n", b = "Q1DEM de Q4FUN Good evening and thanks for the call, your report is 599. I live by the sea, locator JJ22. How copy? Q1DEM de Q4FUN kn\n"
        var seen = ""
        // Whoever answers is never on exactly the same frequency.
        let got = read(noisy(silence(2) + psk(a, 1_000) + silence(3) + psk(b, 1_006.5) + silence(8), 3)) { seen = $0 }
        XCTAssertEqual(got.map(\.text), [a, b].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        XCTAssertEqual(got.map(\.kind), [.psk, .psk]); XCTAssertEqual(got.map(\.from), ["Q1DEM", "Q4FUN"]); XCTAssertEqual(got.map(\.to), [nil, "Q1DEM"])
        XCTAssertEqual(got.map(\.meaning), ["Q1DEM calls anyone", "Q4FUN writes to Q1DEM"])
        XCTAssertEqual(got.last?.exchange?.square, "JJ22")
        for (m, hz) in zip(got, [14_071_000, 14_071_006.5]) { XCTAssertEqual(m.hz, hz, accuracy: 2) }
        XCTAssertEqual(got.first.map { $0.time.timeIntervalSince(start) } ?? 0, 3, accuracy: 1)
        XCTAssertTrue(Typing.isLive(seen)); XCTAssertFalse(Typing.isLive("1 message: Q8VOX JJ22 10")); XCTAssertFalse(Typing.isLive("14.071 MHz, PSK31"))
        XCTAssertTrue(seen.hasPrefix("14.071") && seen.contains("PSK31\n") && seen.contains("How copy?"), seen)
    }
    /// With 15.6 Hz too much or too little, turns and no turns change places. So that is the worst that can happen.
    func testTheAnswerIsFoundWhereverItIs() {
        for off in [-14.0, -8, -3, 0, 4, 9, 14] {
            let got = read(noisy(silence(1) + psk("CQ CQ de Q1DEM Q1DEM pse k\n", 1_500) + silence(2.8) + psk("Q1DEM de Q4FUN good evening and thanks for the call\n", 1_500 + off) + silence(8), 6))
            XCTAssertEqual(got.map(\.from), ["Q1DEM", "Q4FUN"], "\(off) Hz: \(got.map(\.text))"); XCTAssertEqual(got.last?.hz ?? 0, 14_071_500 + off, accuracy: 2)
        }
    }
    func testWeakPSK31AndSeveralAtOnce() {
        let texts = ["CQ CQ de Q1DEM Q1DEM pse k", "Q2TOY de Q8VOX name is Vera, the weather is fine", "Q5TRY de Q3NOT thanks for the call and good luck"]
        let x = mixed(silence(2) + psk(texts[0], 700), silence(3) + psk(texts[1], 1_240), silence(2.5) + psk(texts[2], 2_310), silence(24))
        XCTAssertEqual(Set(read(noisy(x, -3)).map(\.text)), Set(texts))
        let weak = read(noisy(silence(2) + psk("Q1DEM de Q4FUN " + texts[1] + " " + texts[1], 1_700) + silence(8), -8))
        XCTAssertTrue(weak.contains { $0.text.contains("the weather is fine") || $0.text.contains("name is Vera") }, "\(weak.map(\.text))")
        let low = read(noisy(x, 10), lower: true)
        XCTAssertEqual(low.map(\.hz).max() ?? 0, 14_069_300, accuracy: 2, "in lower sideband a higher tone is a lower frequency")
    }

    /// Two minutes from a sender whose clock is 1 % fast. The time of what is read has to stay that of the sound. It ran ahead, so the first letters
    /// of an answer were lost, and after some minutes the answer was looked for after the end of the sound, which crashed the app.
    func testAFastClockDoesNotRunAhead() {
        let f = PSK31.usual[2], long = String(repeating: "the weather is fine here and the cat helps ", count: 60), x = PSK31.sound(long, hz: 1_000, .init(kind: f.kind, baud: f.baud * 1.01), rate: rate), c = PSK31.Channel(f, hz: 1_000, rate: rate)
        for at in stride(from: 0, to: x.count, by: 13_200) { c.process(Array(x[at..<min(x.count, at + 13_200)])) }
        XCTAssertGreaterThan(x.count, Int(110 * rate)); XCTAssertEqual(c.time, Double(x.count) / rate, accuracy: 0.1); XCTAssertGreaterThan(c.letters.count, 2_500, "it is read all the while")
    }

    // MARK: PSK63 and PSK125

    func testConversationsInTheFasterKinds() {
        let a = "CQ CQ CQ de Q1DEM Q1DEM Q1DEM pse k\n", b = "Q1DEM de Q4FUN Good evening and thanks for the call, your report is 599. I live by the sea, locator JJ22. How copy? Q1DEM de Q4FUN kn\n"
        for (f, snr) in zip(PSK31.usual.dropFirst(), [-3.0, 0]) {
            func say(_ text: String, _ hz: Double) -> [Float] { PSK31.sound(text, hz: hz, f, rate: rate) }
            var seen = ""; let name = f.kind.rawValue
            let got = read(noisy(silence(2) + say(a, 1_000) + silence(3) + say(b, 1_006.5) + silence(8), snr)) { seen = $0 }
            XCTAssertEqual(got.map(\.text), [a, b].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }, name); XCTAssertEqual(got.map(\.kind), [f.kind, f.kind], name)
            XCTAssertEqual(got.map(\.meaning), ["Q1DEM calls anyone", "Q4FUN writes to Q1DEM"], name); XCTAssertEqual(got.last?.hz ?? 0, 14_071_006.5, accuracy: 3, name)
            XCTAssertTrue(Typing.isLive(seen) && seen.contains(name + "\n") && seen.contains("How copy?"), seen)
        }
    }
    /// All three at once and side by side: each is read once, and as what it is.
    func testTheSpeedsAreToldApart() {
        let texts = ["CQ CQ de Q1DEM Q1DEM pse k and the cat helps", "Q2TOY de Q8VOX name is Vera, the weather is fine", "Q5TRY de Q3NOT thanks for the call and good luck"]
        let x = zip(PSK31.usual, zip(texts, [800.0, 1_300, 1_900])).map { f, s in silence(2) + PSK31.sound(s.0 + " " + s.0, hz: s.1, f, rate: rate) + silence(9) }
        let got = read(noisy(mixed(x[0], x[1], x[2]), 4)).sorted { $0.hz < $1.hz }
        XCTAssertEqual(got.map(\.kind), [.psk, .psk63, .psk125]); XCTAssertEqual(got.map(\.text), texts.map { $0 + " " + $0 })
    }

    // MARK: RTTY

    func testAContestInRTTY() {
        let a = "\nCQ TEST DE Q4FUN Q4FUN CQ\n", b = "\nQ4FUN DE Q3NOT 599 001 001\n"
        var seen = ""
        let got = read(noisy(silence(2) + rtty(a, 1_500) + silence(12) + rtty(b, 1_500) + silence(12), 5)) { seen = $0 }
        XCTAssertEqual(got.map(\.text), ["CQ TEST DE Q4FUN Q4FUN CQ", "Q4FUN DE Q3NOT 599 001 001"])
        XCTAssertEqual(got.map(\.kind), [.rtty, .rtty]); XCTAssertEqual(got.map(\.meaning), ["Q4FUN calls anyone", "Q3NOT writes to Q4FUN"])
        XCTAssertEqual(got.first?.hz ?? 0, 14_071_585, accuracy: 15, "the frequency is that of the upper tone")
        XCTAssertTrue(seen.contains("RTTY\n") && seen.contains("599 001 001"), seen)
    }
    /// A contest goes on and on, in short turns. Each of them has to be there once, from the first letter to the last.
    func testShortTurnsAreCutApart() {
        let turns = ["CQ TEST DE Q4FUN Q4FUN CQ", "Q4FUN DE Q3NOT Q3NOT", "Q3NOT DE Q4FUN 599 042 042", "Q8VOX 599 017 017"]
        var x = silence(1)
        for k in 0..<8 { x += rtty("\n" + turns[k % 4] + "\n", 1_200) + silence(2 + 0.2 * Double(k)) }
        let whole = noisy(x + silence(10), 12)
        XCTAssertEqual(read(whole).map(\.text), turns + turns)
        for seconds in [1.1, 2.2, 3.3, 5, 8] {      // however much there is to read at a time
            XCTAssertEqual(read(whole, pieces: seconds).map(\.text), turns + turns, "\(seconds) s at a time")
        }
        for seconds in [31.0, 37, 43, 49] {      // wherever the visit ends
            let got = read(Array(whole.prefix(Int(seconds * rate)))).map(\.text)
            XCTAssertGreaterThanOrEqual(got.count, 3); XCTAssertEqual(Array(got.dropLast()), Array((turns + turns).prefix(got.count - 1)), "\(seconds) s")
        }
    }
    func testWeakRTTY() {
        let text = "Q1DEM DE Q4FUN GOOD EVENING AND THANKS FOR THE CALL. YOUR REPORT IS 579 579. NAME IS LISA. Q1DEM DE Q4FUN KN"
        let got = read(noisy(silence(2) + rtty("\n" + text + "\n", 900) + silence(10), -3))
        XCTAssertEqual(got.count, 1); XCTAssertTrue(got.first?.text.contains(text) == true, "\(got.map(\.text))")
    }

    // MARK: Everything else

    func testNothingElseLooksLikeTyping() {
        func tone(_ level: (Double) -> Double) -> [Float] { (0..<Int(40 * rate)).map { let t = Double($0) / rate; return Float(level(t) * sin(2 * .pi * 1_000 * t)) } }
        let keys = Morse.keying("CQ CQ DE Q1DEM Q1DEM K   "), ft8 = FT8.sound("CQ Q1DEM JJ00", hz: 1_000)
        XCTAssertEqual(read(noisy(silence(60), 0)), [], "noise")
        XCTAssertEqual(read(noisy(tone { _ in 1 }, 10)), [], "a carrier")
        XCTAssertEqual(read(noisy(tone { keys[Int($0 / 0.05) % keys.count] ? 1 : 0 }, 10)), [], "Morse code")
        XCTAssertEqual(read(noisy(tone { 0.6 + 0.4 * sin(2 * .pi * 3 * $0) }, 10)), [], "a tone that gets louder and quieter")
        if FT8.rate == rate { XCTAssertEqual(read(noisy(ft8 + silence(3) + ft8, 10)), [], "FT8") }
        let picture = SSTV.sound(SSTV.formats.first { $0.name == "Robot 36" }!) { x, y in (Double(x % 256), Double(y % 256), 128) }
        XCTAssertEqual(read(FIR(lowpass(cutoff: 4_000, rate: Rate.audio, taps: 65), by: 4)(picture)), [], "a picture")
    }
    func testWhoWritesToWhom() {
        for (text, from, to) in [("CQ CQ DE Q1DEM Q1DEM PSE K", "Q1DEM", nil), ("Q1DEM de Q4FUN hello", "Q4FUN", "Q1DEM"), ("VK3ABC/P DE PJ4/W9XYZ KN", "PJ4/W9XYZ", "VK3ABC/P"), ("CQ TEST Q8VOX Q8VOX CQ", "Q8VOX", nil),
                                 ("casa de campo, 73", nil, nil), ("hello there", nil, nil), ("TU 599 042", nil, nil)] as [(String, String?, String?)] {
            let c = Typing.calls(text)
            XCTAssertEqual(c.from, from, text); XCTAssertEqual(c.to, to, text)
        }
        XCTAssertEqual(Typing.square("my locator is JJ22 and"), "JJ22"); XCTAssertNil(Typing.square("I have a JJ22 here"))
    }
    func testTextIsTidied() {
        XCTAssertEqual(Typing.tidy("\r\n\r\n\r\n\r\nhellp\u{8}o\r\nworld\u{0}\r\r\r\r\rbye "), "hello\nworld\n\nbye")
        for good in ["CQ CQ DE Q1DEM", "Q8VOX 599 017 017", "the cat helps", "GUTEN ABEND UND DANKE", "merci pour le rapport"] { XCTAssertTrue(Typing.isLanguage(good), good) }
        for bad in ["eXt e ?t oe t", "YYYYYYSYYYZ S\nYPIIIIIPII", "t e t i e o e t a", "xKq zWv qXz", "%&/ ((= ?!"] { XCTAssertFalse(Typing.isLanguage(bad), bad) }
    }
    func testWhereItIsListenedFor() {
        func kinds(_ hz: Double, _ mode: Mode = .usb, live: Bool = false) -> [String] { Decoders.suitable(for: Signal(id: "t", hz: hz, mode: mode, name: "", band: "", category: .ham, snr: 0, firstSeen: Date(), lastSeen: Date()), live: live) { _ in }.map { "\(type(of: $0))" } }
        for m in BandPlan.landmarks where m.isTyping {
            XCTAssertEqual(kinds(m.hz), ["TypingReader"], "\(m.hz)"); XCTAssertTrue(m.isText)
            XCTAssertTrue(BandPlan.band(at: m.hz)?.category == .ham, "\(m.hz)")
        }
        XCTAssertTrue(kinds(14_100_500, live: true).contains("TypingReader")); XCTAssertTrue(kinds(7_050_000, .lsb, live: true).contains("TypingReader"))
        XCTAssertFalse(kinds(14_250_000).contains("TypingReader"), "only where somebody listens, or where it usually is")
    }

    /// The whole way, from the antenna socket of the demo to the message.
    func testTheDemoTypes() {
        for (hz, data, wanted) in [(14_070_000.0, DemoData.psk, "and the cat helps"), (14_083_000, .rtty, "Q3NOT DE Q4FUN 599 042 042"), (3_571_500, .olivia, "CQ CQ de Q6YET Q6YET pse k"), (10_142_000, .mfsk, "CQ CQ CQ de Q5TRY Q5TRY Q5TRY pse k")] {
            var got: [Message] = [], phase = 0.0; let lock = NSLock()
            let reader = TypingReader(dial: hz) { if case .message(let m) = $0 { lock.withLock { got.append(m) } } }
            let d = Demodulator(mode: .usb, offset: -100_000), up = Mixer(shift: 100_000, rate: Rate.radio), begin = 1_780_000_000.0
            for n in 0..<7_500 {
                var x = IQ(re: [Float](repeating: 0, count: Rate.block), im: [Float](repeating: 0, count: Rate.block))
                for (i, w) in data.block(at: begin + Double(n) / 100).enumerated() { phase = (phase + w.turn / Rate.radio).truncatingRemainder(dividingBy: 2 * .pi); x.re[i] = 0.01 * w.level * Float(cos(phase)) + .random(in: -0.01...0.01); x.im[i] = 0.01 * w.level * Float(sin(phase)) + .random(in: -0.01...0.01) }
                _ = d.process(up(x))
                reader.process(d, at: Date(timeIntervalSince1970: begin + Double(n) / 100))
                if n % 110 == 0 { reader.wait() }
            }
            reader.finish()
            XCTAssertTrue(got.contains { $0.text.contains(wanted) }, "\(data): \(got.map(\.text))")
        }
    }
}
