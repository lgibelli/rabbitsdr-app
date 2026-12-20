import XCTest

final class FSQTests: TypingCase {
    private let words = " The weather is fine here, 21 degrees and no wind."

    /// The examples are from the description of FSQCall, and from a recording.
    func testTheTableAndTheCheckAreWhatIsOnTheAir() {
        XCTAssertEqual(FSQ.check("zl1ee-2"), "31"); XCTAssertEqual(FSQ.check("zl2ee"), "41"); XCTAssertEqual(FSQ.check("ac4m"), "92")
        XCTAssertEqual(FSQ.codes("\nac4m:92cqcqcq de "), [28, 1, 3, 4, 30, 13, 24, 30, 9, 30, 2, 30, 3, 17, 3, 17, 3, 17, 0, 4, 5, 0])
        let all = (32..<127).map { String(UnicodeScalar($0)!) }, codes = all.map(FSQ.codes)
        XCTAssertEqual(Set(codes).count, 95, "Every character has its own code"); XCTAssertTrue(codes.allSatisfy { (1...2).contains($0.count) && $0[0] < 29 && ($0.count == 1 || $0[1] > 28) })
    }
    func testAllSpeedsAreReadInNoise() {
        for (baud, snr, hz) in [(1.953125, -12.0, 1_500.0), (2.9296875, -11, 700), (3.90625, -10, 2_310), (5.859375, -8, 1_234)] {
            let s = FSQ.sound(FSQ.sentence("q1dem", "q4fun" + words), hz: hz, baud: baud, rate: rate), got = read(noisy(silence(1.7) + s + silence(6), snr, like: s))
            XCTAssertEqual(got.map(\.text), ["q1dem:q4fun" + words], "\(baud)"); XCTAssertEqual(got.map(\.kind), [.fsq]); XCTAssertEqual(got.map(\.from), ["Q1DEM"]); XCTAssertEqual(got.map(\.to), ["Q4FUN"])
            XCTAssertEqual(got.first?.hz ?? 0, 14_071_500 + hz, accuracy: 20, "\(baud)"); XCTAssertEqual(got.first.map { $0.time.timeIntervalSince(start) } ?? 0, 1.7 + 2 / baud, accuracy: 0.6, "\(baud)")
        }
    }
    /// All of them use the same frequency, so the next sentence can begin anywhere.
    func testAConversation() {
        let all = [("q1dem", "cqcqcq"), ("q4fun", "q1dem good evening, locator JJ22"), ("q1dem", "q4fun?"), ("q4fun", "q1dem snr=-10"), ("q3not", ""), ("q3not", "allcall hello")]; var seen: [String] = []
        let x = all.enumerated().flatMap { i, s in FSQ.sound(FSQ.sentence(s.0, s.1), hz: 1_500 + Double(i % 3 * 12), rate: rate) + silence(1.5) } + silence(5)
        let got = read(noisy(x, 0, like: FSQ.sound("a", hz: 1_500, rate: rate))) { seen.append($0) }
        XCTAssertEqual(got.map(\.text), all.map { $0.0 + ":" + $0.1 }); XCTAssertEqual(got.map(\.to), [nil, "Q1DEM", "Q4FUN", "Q1DEM", nil, nil])
        XCTAssertEqual(got.map(\.meaning), ["Q1DEM calls anyone", "Q4FUN writes to Q1DEM", "Q1DEM writes to Q4FUN", "Q4FUN writes to Q1DEM", "Q3NOT says it’s there", "Q3NOT writes"])
        XCTAssertEqual(got.dropFirst().first?.exchange?.square, "JJ22")
        XCTAssertTrue(seen.allSatisfy(Typing.isLive)); XCTAssertTrue(seen.contains { $0.contains("FSQ\n") && $0.contains("good evening") }, seen.last ?? "nothing")
    }
    func testTwoAtOnce() {
        let a = FSQ.sound(FSQ.sentence("q1dem", "q4fun" + words), hz: 800, rate: rate), b = FSQ.sound(FSQ.sentence("q3not", "allcall" + words), hz: 1_900, baud: 5.859375, rate: rate)
        let got = read(noisy(zip(a, b + [Float](repeating: 0, count: max(0, a.count - b.count))).map { $0 + $1 } + silence(6), 0, like: a))
        XCTAssertEqual(Set(got.map(\.text)), ["q1dem:q4fun" + words, "q3not:allcall" + words]); XCTAssertEqual(got.count, 2)
    }
    /// The places where two readers listen overlap.
    func testNobodyIsReadTwice() {
        for hz in [700.0, 1_000, 1_300, 1_800] {
            let s = silence(1) + FSQ.sound(FSQ.sentence("q1dem", "q4fun" + words), hz: hz, rate: rate) + silence(6)
            XCTAssertEqual(read(s, above: 14_070_000).map(\.text), hz > 1_150 ? ["q1dem:q4fun" + words] : [], "\(hz)"); XCTAssertEqual(read(s).count, 1, "\(hz)")
        }
    }
    func testNothingElseIsTakenForIt() {
        let wrong = FSQ.sound(" \nq1dem:00q4fun" + words, hz: 1_500, rate: rate); XCTAssertEqual(read(noisy(wrong + silence(5), 6, like: wrong)), [], "the two characters are wrong")
        XCTAssertEqual(read(noisy(silence(120), 0, like: wrong)), [], "noise"); let busy = ft8; XCTAssertEqual(read(noisy(busy, 15, like: busy)), [], "FT8")
        for (kind, s) in [(Message.Kind.mfsk, MFSK.sound(words, hz: 1_500, MFSK.usual[0], rate: rate)), (.domino, Domino.sound(words + words, hz: 1_500, Tones.format(named: "DominoEX 11")!, rate: rate)), (.psk, PSK31.sound(words, hz: 1_500, rate: rate))] {
            XCTAssertEqual(read(noisy(silence(2) + s + silence(8), 6, like: s)).map(\.kind), [kind])
        }
    }
}
