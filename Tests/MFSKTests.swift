import XCTest

final class MFSKTests: TypingCase {
    private let usual = MFSK.usual[0], fox = "The quick brown fox jumps over the lazy dog 1234567890"

    /// The tones of recordings in the Signal Identification Wiki, from the first change to the last.
    func testTheTonesAreWhatIsOnTheAir() {
        let usual = [15, 0, 0, 0, 15, 0, 15, 15, 0, 15, 8, 15, 15, 8, 8, 15, 8, 8, 7, 0, 8, 12, 11, 12, 7, 12, 3, 12, 8, 15, 13, 15, 9, 4, 15, 4, 9, 12, 5, 3, 13, 4, 5, 9, 2, 0, 12, 12, 3, 9, 0, 13, 13, 11, 7, 6, 11, 15, 7, 5, 5, 2, 13, 2, 1, 5, 1, 1, 5, 7, 6, 11, 6, 15, 11, 9, 0, 4, 10, 11, 2, 2, 2, 15, 0, 3, 12, 2, 3, 6, 1, 12, 2, 14, 9, 9, 4, 0, 5, 14, 11, 9, 2, 10, 13, 9, 15, 15, 1, 9, 12, 8, 0, 11, 1, 3, 11, 5, 0, 1, 15, 6, 10, 5, 11, 5, 5, 7, 9, 4, 11, 3, 6, 13, 3, 10, 6, 15, 13, 4, 12, 10, 2, 0, 9, 3, 9, 15, 15, 5, 0, 8, 15, 3, 6, 3, 3, 1, 4, 12, 11, 15, 12, 14, 9, 4, 11, 8, 14, 10, 10, 2, 12, 3, 15, 0, 3, 5, 8, 15, 15, 0, 12, 15, 3, 4, 8, 7, 2, 4, 12, 14, 2, 8, 0, 6, 1, 0, 0, 6, 4, 1, 2, 7, 3, 1, 3, 3, 3, 2, 2, 0, 2, 0, 1, 1, 0, 0, 1, 0, 1]
        let slow = [31, 31, 31, 31, 0, 31, 0, 31, 16, 15, 23, 31, 7, 15, 0, 8, 8, 19, 24, 5, 28, 17, 15, 20, 5, 26, 29, 21, 7, 27, 21, 5, 4, 30, 23, 6, 23, 13, 4, 21, 18, 21, 27, 2, 22, 1, 22, 8, 24, 28, 25, 5, 16, 21, 0, 4, 9, 23, 25, 27, 15, 28, 11, 16, 4, 1, 3, 15, 18, 13, 26, 12, 16, 1, 29, 31, 31, 21, 13, 17, 7, 12, 18, 28, 8, 30, 4, 19, 1, 19, 16, 0, 25, 8, 9, 10, 16, 21, 14, 29, 21, 9, 30, 2, 5, 11, 2, 10, 13, 28, 3, 15, 13, 8, 3, 17, 15, 17, 16, 7, 17, 20, 4, 14, 30, 19, 2, 26, 22, 7, 30, 26, 14, 1, 15, 19, 0, 12, 16, 23, 28, 9, 8, 27, 6, 6, 30, 10, 19, 18, 4, 15, 31, 0, 7, 6, 11, 9, 4, 15, 1, 7, 4, 2, 7, 2, 0, 3, 0, 1, 1, 1, 0, 1]
        func moving(_ t: [Int]) -> [Int] { let a = t.firstIndex { $0 != 0 }!, b = t.lastIndex { $0 != 0 }!; return Array(t[a...b]) }
        for f in MFSK.usual { XCTAssertEqual(moving(MFSK.tones(fox, f)), usual, f.name) }
        // With five bits in a tone, a text can begin at any of them, so here the recorded tones themselves are read.
        let s = Tones.sound([Int](repeating: 0, count: 8) + slow + [Int](repeating: 0, count: 24), hz: 1_500, MFSK.slow, rate: rate)
        XCTAssertEqual(read(silence(1) + RSID.sound(60, hz: 1_500, rate: rate) + s + silence(14)).map(\.text), [fox])
    }
    func testTheAlphabet() {
        XCTAssertEqual(MFSK.codes.count, 128); XCTAssertEqual(Set(MFSK.codes).count, 128)
        for c in MFSK.codes { XCTAssertTrue(c.hasPrefix("1") && c.hasSuffix("00") && !c.contains("001"), c) }
    }
    func testBothUsualKindsAreReadInNoise() {
        for (f, snr, hz) in [(MFSK.usual[0], -10.0, 1_432.0), (MFSK.usual[1], -7, 911)] {
            let s = MFSK.sound(fox, hz: hz, f, rate: rate), got = read(noisy(silence(1.7) + s + silence(9), snr, like: s))
            XCTAssertEqual(got.map(\.text), [fox], f.name); XCTAssertEqual(got.map(\.kind), [.mfsk], f.name)
            XCTAssertEqual(got.first?.hz ?? 0, 14_071_500 + hz, accuracy: f.baud / 8, f.name)
            XCTAssertEqual(got.first.map { $0.time.timeIntervalSince(start) } ?? 0, 2.5, accuracy: 1.5, f.name)
        }
    }
    /// The other one answers a little beside, as it happens on the air, and both are shown while they write.
    func testAConversation() {
        let a = "CQ CQ CQ de Q1DEM Q1DEM Q1DEM pse k", b = "Q1DEM de Q4FUN good evening, locator JJ22 kn", x = MFSK.sound(a, hz: 1_500, usual, rate: rate), y = MFSK.sound(b, hz: 1_509, usual, rate: rate)
        var seen: [String] = []
        let got = read(noisy(silence(2) + x + silence(1.5) + y + silence(9), 0, like: x)) { seen.append($0) }
        XCTAssertEqual(got.map(\.text), [a, b]); XCTAssertEqual(got.map(\.from), ["Q1DEM", "Q4FUN"]); XCTAssertEqual(got.map(\.to), [nil, "Q1DEM"])
        XCTAssertEqual(got.last?.meaning, "Q4FUN writes to Q1DEM"); XCTAssertEqual(got.last?.exchange?.square, "JJ22")
        XCTAssertTrue(seen.allSatisfy(Typing.isLive)); XCTAssertTrue(seen.contains { $0.contains("MFSK\n") && $0.contains("good evening") }, seen.last ?? "nothing")
    }
    /// A radio that drifts by 6 Hz a minute, and whose clock is a little fast.
    func testADriftingStationIsFollowed() {
        let text = Array(repeating: fox, count: 4).joined(separator: " "), tones = MFSK.tones(text, usual), baud = usual.baud * 1.0002; var phase = 0.0
        let s = (0..<Int(Double(tones.count) / baud * rate)).map { i -> Float in
            let t = Double(i) / rate; phase += 2 * .pi * (1_500 - usual.width / 2 + t * 0.1 + Double(tones[min(tones.count - 1, Int(t * baud))]) * usual.baud) / rate
            return Float(sin(phase.truncatingRemainder(dividingBy: 2 * .pi)))
        }
        XCTAssertEqual(read(noisy(silence(1) + s + silence(9), -6, like: s)).map(\.text), [text])
    }
    /// The slow kind isn't listened for everywhere, but the tune says that it comes, and where.
    func testTheSlowKindIsReadOnceItIsAnnounced() {
        let s = MFSK.sound(fox, hz: 1_500, MFSK.slow, rate: rate)
        XCTAssertEqual(read(silence(1) + RSID.sound(60, hz: 1_500, rate: rate) + s + silence(14)).map(\.text), [fox])
        XCTAssertEqual(read(silence(1) + s + silence(14)).map(\.text), [])
    }
    func testNothingElseLooksLikeMFSK() {
        let tone = (0..<Int(30 * rate)).map { Float(sin(2 * .pi * 1_000 * Double($0) / rate)) }, psk = PSK31.sound("CQ CQ de Q1DEM Q1DEM pse k", hz: 1_000, rate: rate)
        XCTAssertEqual(read(noisy(silence(90), 0, like: tone)), [], "noise"); XCTAssertEqual(read(noisy(tone, 10, like: tone)), [], "a carrier")
        XCTAssertEqual(read(noisy(silence(2) + psk + silence(8), 6, like: psk)).map(\.kind), [.psk])
        // The same 16 tones at the same speed as MFSK32, but another code.
        let olivia = Olivia.sound("CQ CQ de Q1DEM Q1DEM pse k", hz: 1_500, Olivia.Format(tones: 16, width: 500), rate: rate)
        XCTAssertEqual(read(noisy(silence(2) + olivia + silence(8), 6, like: olivia)).map(\.kind), [.olivia])
        let busy = ft8; XCTAssertEqual(read(noisy(busy, 15, like: busy)), [], "FT8, which reaches into the same 3 kHz")
    }
    /// The places where two readers listen overlap, and whoever stops and begins again says everything once more, but only once.
    func testNobodyIsReadTwice() {
        let s = MFSK.sound(fox, hz: 1_500, usual, rate: rate), low = MFSK.sound(fox, hz: 900, usual, rate: rate)
        XCTAssertEqual(read(silence(2) + low + silence(9), above: 14_070_000), []); XCTAssertEqual(read(silence(2) + s + silence(9), above: 14_070_000).map(\.text), [fox])
        let quick = MFSK.sound(fox, hz: 1_500, MFSK.usual[1], rate: rate)
        XCTAssertEqual(read(noisy(silence(1) + quick + silence(12) + quick + silence(12), 3, like: quick)).map(\.text), [fox, fox])
    }
}
