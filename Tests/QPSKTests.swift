import XCTest

final class QPSKTests: TypingCase {
    private let fox = "The quick brown fox jumps over the lazy dog 1234567890"

    /// The example in the specification: a space with the pauses around it.
    func testTheTableIsThatOfTheSpecification() {
        var state = 0; let angles = [0, 90, 180, -90]
        let got = [0, 0, 1, 0, 0, 0, 0, 0].map { b -> Int in state = (state << 1 | b) & 31; return angles[QPSK.quarters[state]] }
        XCTAssertEqual(got, [180, 180, 90, -90, -90, 0, 90, 180])
        XCTAssertEqual(QPSK.quarters.count, 32); for q in 0..<4 { XCTAssertEqual(QPSK.quarters.count { $0 == q }, 8) }
        // The opposite of every bit is half a turn further. So the code alone can't tell the two apart.
        for i in 0..<32 { XCTAssertEqual(QPSK.quarters[31 - i], (QPSK.quarters[i] + 2) % 4) }
    }
    func testAllSpeedsAreReadInNoise() {
        for (baud, snr, hz) in [(31.25, -6.0, 1_432.0), (62.5, -3, 911), (125, 0, 2_044)] {
            let s = QPSK.sound(fox, hz: hz, baud, rate: rate), got = read(noisy(silence(1.7) + s + silence(6), snr, like: s))
            XCTAssertEqual(got.map(\.text), [fox], "\(baud)"); XCTAssertEqual(got.map(\.kind), [.qpsk], "\(baud)")
            XCTAssertEqual(got.first?.hz ?? 0, 14_071_500 + hz, accuracy: 2, "\(baud)"); XCTAssertEqual(got.first.map { $0.time.timeIntervalSince(start) } ?? 0, 2.7, accuracy: 1, "\(baud)")
        }
    }
    /// A quarter of the speed beside, every phase is a quarter further, so that is the worst that can happen.
    func testTheAnswerIsFoundWhereverItIs() {
        for off in [-15.0, -7.8, -3, 0, 4, 9, 15.6] {
            let a = QPSK.sound("CQ CQ CQ de Q1DEM Q1DEM Q1DEM pse k", hz: 1_500, rate: rate), b = QPSK.sound("Q1DEM de Q4FUN good evening, locator JJ22 kn", hz: 1_500 + off, rate: rate); var seen: [String] = []
            let got = read(noisy(silence(1) + a + silence(2.5) + b + silence(6), 3, like: a)) { seen.append($0) }
            XCTAssertEqual(got.map(\.from), ["Q1DEM", "Q4FUN"], "\(off) Hz: \(got.map(\.text))"); XCTAssertEqual(got.map(\.to), [nil, "Q1DEM"], "\(off) Hz"); XCTAssertEqual(got.last?.hz ?? 0, 14_073_000 + off, accuracy: 2)
            XCTAssertEqual(got.last?.meaning, "Q4FUN writes to Q1DEM"); XCTAssertEqual(got.last?.exchange?.square, "JJ22")
            XCTAssertTrue(seen.allSatisfy(Typing.isLive)); XCTAssertTrue(seen.contains { $0.contains("QPSK\n") && $0.contains("good evening") }, seen.last ?? "nothing")
        }
    }
    /// What it was made for: here a crackle wipes out a step every second or so.
    func testCracklesAreMended() {
        var s = silence(1.5) + QPSK.sound(fox + " " + fox, hz: 1_500, rate: rate) + silence(6), dice = Dice(); let step = Int(rate / 31.25)
        for at in stride(from: Int(3 * rate), to: s.count - 2 * step, by: 31 * step) { for i in 0..<step { s[at + i] = 2 * dice.normal() } }
        XCTAssertEqual(read(noisy(s, 10, like: QPSK.sound(fox, hz: 1_500, rate: rate))).map(\.text), [fox + " " + fox])
    }
    func testItIsToldApartFromEverythingElse() {
        let tone = (0..<Int(30 * rate)).map { Float(sin(2 * .pi * 1_000 * Double($0) / rate)) }, text = "CQ CQ de Q1DEM Q1DEM pse k"
        XCTAssertEqual(read(noisy(silence(90), 0, like: tone)), [], "noise"); XCTAssertEqual(read(noisy(tone, 10, like: tone)), [], "a carrier")
        for f in PSK31.usual { let s = PSK31.sound(text + " " + text, hz: 1_000, f, rate: rate); XCTAssertEqual(read(noisy(silence(2) + s + silence(8), 6, like: s)).map(\.kind), [f.kind]) }
        for (kind, s) in [(Message.Kind.olivia, Olivia.sound(text, hz: 1_500, Olivia.Format(tones: 4, width: 250), rate: rate)), (.mfsk, MFSK.sound(text, hz: 1_500, MFSK.usual[0], rate: rate)), (.thor, Domino.sound(fox, hz: 1_500, Tones.format(named: "THOR 11")!, rate: rate))] {
            XCTAssertEqual(read(noisy(silence(2) + s + silence(8), 6, like: s)).map(\.kind), [kind])
        }
        let busy = ft8; XCTAssertEqual(read(noisy(busy, 15, like: busy)), [], "FT8, which reaches into the same 3 kHz")
    }
    /// Tones that are switched on and off fit by chance, again and again, if nobody looks at the pauses.
    func testMorseMakesNoLetters() {
        let keys = Morse.keying("THE WEATHER IS FINE HERE AND THE ANTENNA IS A DIPOLE IN THE GARDEN ")
        for dot in [0.03, 0.045, 0.06, 0.1] { for snr in [3.0, 20] {
            let x = (0..<Int(45 * rate)).map { let t = Double($0) / rate; return keys[Int(t / dot) % keys.count] ? Float(sin(2 * .pi * 1_000 * t)) : 0 }
            XCTAssertEqual(read(noisy(x, snr, like: x)).map(\.text), [], "\(dot) s, \(snr) dB")
        } }
    }
    /// The places where two readers listen overlap, and whoever stops and begins again says everything once more, but only once.
    func testNobodyIsReadTwice() {
        let s = QPSK.sound(fox, hz: 1_500, 62.5, rate: rate), low = QPSK.sound(fox, hz: 900, 62.5, rate: rate)
        XCTAssertEqual(read(silence(2) + low + silence(6), above: 14_070_000), []); XCTAssertEqual(read(silence(2) + s + silence(6), above: 14_070_000).map(\.text), [fox])
        XCTAssertEqual(read(noisy(silence(1) + s + silence(7) + s + silence(7), 3, like: s)).map(\.text), [fox, fox])
    }
}
