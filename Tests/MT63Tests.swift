import XCTest

final class MT63Tests: TypingCase {
    private let words = "CQ CQ de Q1DEM Q1DEM the weather is fine here, 21 degrees and no wind. pse k"

    /// The order was measured from recordings whose text is known.
    func testTheRule() {
        XCTAssertEqual(MT63.delays(isLong: true).prefix(8), [0, 63, 61, 58, 54, 49, 43, 36]); XCTAssertEqual(MT63.delays(isLong: false).prefix(8), [0, 28, 23, 17, 10, 6, 1, 27])
        for (isLong, depth) in [(true, 64), (false, 32)] { let d = MT63.delays(isLong: isLong); XCTAssertEqual(d.count, 64); XCTAssertTrue(d.allSatisfy { 0..<depth ~= $0 }) }
        let pattern = (0..<64).map { Float((37 & $0).nonzeroBitCount % 2 == 0 ? 1 : -1) }, found = MT63.walsh(pattern)
        XCTAssertEqual(found[37], 64); XCTAssertEqual(found.count { $0 == 0 }, 63, "All other patterns differ in exactly half of their places")
    }
    func testAllKindsAreReadInNoise() {
        for (width, isLong, low, snr) in [(500.0, false, 1_250.0, -4.0), (500, true, 702, -4), (1_000, false, 1_611, -2), (1_000, true, 500, -2), (2_000, false, 500, 2), (2_000, true, 455, 2)] {
            let name = "\(Int(width)) \(isLong ? "long" : "short")", s = MT63.sound(words, low: low, width: width, isLong: isLong, rate: rate), got = read(noisy(silence(1.7) + s + silence(6), snr, like: s))
            XCTAssertEqual(got.count, 1, name); XCTAssertTrue(got.first?.text.contains(words) == true, "\(name): \(got.first?.text ?? "nothing")"); XCTAssertEqual(got.first?.kind, .mt63, name); XCTAssertEqual(got.first?.from, "Q1DEM", name)
            XCTAssertEqual(got.first?.hz ?? 0, 14_071_500 + low + width / 64 * 31.5, accuracy: width / 50, name)
        }
    }
    func testTwoAtOnceAndWhileTheyType() {
        var seen: [String] = []
        let a = MT63.sound(words, low: 350, rate: rate), b = MT63.sound(words.replacingOccurrences(of: "Q1DEM", with: "Q4FUN"), low: 1_600, rate: rate), got = read(noisy(zip(a, b).map { $0 + $1 } + silence(5), 5, like: a)) { seen.append($0) }
        XCTAssertEqual(Set(got.compactMap(\.from)), ["Q1DEM", "Q4FUN"]); XCTAssertEqual(got.count, 2); XCTAssertEqual(got.map(\.meaning).sorted(), ["Q1DEM calls anyone", "Q4FUN calls anyone"])
        XCTAssertTrue(seen.allSatisfy(Typing.isLive)); XCTAssertTrue(seen.contains { $0.contains("MT63\n") && $0.contains("the weather") }, seen.last ?? "nothing")
    }
    /// A sender whose clock is one thousandth too fast. After a minute it's more than a whole step ahead, and its tones are up to 2 Hz too high.
    func testALongTransmissionIsFollowed() {
        let text = Array(repeating: words, count: 12).joined(separator: " "), s = MT63.sound(text, low: 500, width: 2_000, rate: rate); var fast: [Float] = [], at = 0.0
        while Int(at) + 1 < s.count { let i = Int(at), part = Float(at - Double(i)); fast.append(s[i] * (1 - part) + s[i + 1] * part); at += 1.001 }
        let got = read(noisy(silence(1) + fast + silence(6), 6, like: fast)); XCTAssertEqual(got.count, 1); XCTAssertTrue(got.first?.text.contains(text) == true, got.first?.text ?? "nothing")
    }
    /// Half a station too high, half of the tones still make up letters. While this one hadn't said much yet, such a place pushed it out.
    func testAWrongPlaceDoesNotPushOutTheRightOne() {
        let s = MT63.sound(words, low: 1_513, width: 500, isLong: false, rate: rate), got = read(noisy(silence(1.7) + s + silence(6), -6, like: s))
        XCTAssertEqual(got.count, 1); XCTAssertTrue(got.first?.text.contains(words) == true, got.first?.text ?? "nothing")
    }
    /// The places where two readers listen overlap.
    func testNobodyIsReadTwice() {
        for low in [400.0, 1_000, 1_600] {
            let s = silence(1) + MT63.sound(words, low: low, isLong: false, rate: rate) + silence(5)
            XCTAssertEqual(read(s).count, 1, "\(low)"); XCTAssertEqual(read(s, above: 14_070_000).count, low + 492 > 1_200 ? 1 : 0, "\(low)")
        }
    }
    func testItsTuneIsNotCalledUnreadable() {
        var seen: [String] = []; let s = MT63.sound(words, low: 1_008, rate: rate), got = read(silence(1) + RSID.sound(12, hz: 1_500, rate: rate).map { $0 * 3 } + s + silence(5)) { seen.append($0) }
        XCTAssertEqual(RSID.names[12], "MT63-1000L"); XCTAssertEqual(got.map(\.from), ["Q1DEM"]); XCTAssertFalse(seen.contains { $0.contains("can’t read") })
    }
    func testNothingElseIsTakenForIt() {
        XCTAssertEqual(read(noisy(silence(120), 0, like: PSK31.sound(words, hz: 1_500, rate: rate))), [], "noise"); let busy = ft8; XCTAssertEqual(read(noisy(busy, 15, like: busy)), [], "FT8")
        for (kind, s) in [(Message.Kind.mfsk, MFSK.sound(words, hz: 1_500, MFSK.usual[1], rate: rate)), (.domino, Domino.sound(words, hz: 1_500, Tones.format(named: "DominoEX 22")!, rate: rate)), (.psk, PSK31.sound(words, hz: 1_500, rate: rate))] {
            XCTAssertEqual(read(noisy(silence(2) + s + silence(8), 10, like: s)).map(\.kind), [kind])
        }
    }
}
