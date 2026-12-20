import XCTest

final class ThrobTests: TypingCase {
    /// In the recordings a step takes 1.024 seconds, half of that or a quarter, and the tones are this far apart.
    func testTheSteps() {
        for (f, step) in zip(Throb.formats, [1.024, 1.024, 0.512, 0.512, 0.256, 0.256]) { XCTAssertEqual(1 / f.baud, step, accuracy: 1e-9, f.name) }
        XCTAssertEqual(Throb.formats.map(\.space), [8, 7.8125, 8, 7.8125, 16, 15.625])
        XCTAssertEqual(Throb.sound("E", hz: 1_500, Throb.formats[4], rate: rate).count, 7 * 3_072, "Six empty steps around the letter")
    }
    private let words = "CQ CQ DE Q1DEM Q1DEM THE WEATHER IS FINE HERE K"

    /// The tables were read from recordings whose text is known.
    func testEveryLetterHasItsTones() {
        for f in Throb.formats {
            let all = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 "), tones = all.compactMap { Throb.tones($0, f) }
            XCTAssertEqual(tones.count, 37, f.name); XCTAssertEqual(Set(tones).count, 37, f.name)
            XCTAssertTrue(tones.allSatisfy { $0 < 1 << f.tones && (f.isX ? 2...2 : 1...2).contains($0.nonzeroBitCount) }, f.name); XCTAssertEqual(tones.map { Throb.character($0, f) }, all, f.name)
        }
        XCTAssertEqual(Throb.tones("E", Throb.formats[0]), 1 << 8); XCTAssertEqual(Throb.tones("T", Throb.formats[0]), 1 << 8 | 1)
    }
    func testAllKindsAreReadInNoise() {
        for (f, (hz, snr)) in zip(Throb.formats, [(1_500.0, -12.0), (731, -12), (2_210, -9), (1_012, -9), (1_500, -6), (1_873, -6)]) {
            let s = Throb.sound(words, hz: hz, f, rate: rate), got = read(noisy(silence(2.3) + s + silence(8), snr, like: s))
            XCTAssertEqual(got.map(\.text), [words], f.name); XCTAssertEqual(got.map(\.kind), [.throb], f.name); XCTAssertEqual(got.map(\.from), ["Q1DEM"], f.name)
            XCTAssertEqual(got.first?.hz ?? 0, 14_071_500 + hz, accuracy: 3, f.name)
        }
    }
    func testTwoAtOnceAndWhileTheyType() {
        var seen: [String] = []
        let a = Throb.sound(words, hz: 800, rate: rate), b = Throb.sound(words.replacingOccurrences(of: "Q1DEM", with: "Q4FUN"), hz: 1_900, Throb.formats[3], rate: rate), got = read(noisy(zip(a, b).map { $0 + $1 } + silence(8), 5, like: a)) { seen.append($0) }
        XCTAssertEqual(Set(got.compactMap(\.from)), ["Q1DEM", "Q4FUN"]); XCTAssertEqual(got.count, 2)
        XCTAssertTrue(seen.allSatisfy(Typing.isLive)); XCTAssertTrue(seen.contains { $0.contains("Throb\n") && $0.contains("THE WEATHER") }, seen.last ?? "nothing")
    }
    /// The places where two readers listen overlap.
    func testNobodyIsReadTwice() {
        for hz in [700.0, 1_000, 1_300, 1_800] {
            let s = silence(1) + Throb.sound(words, hz: hz, Throb.formats[5], rate: rate) + silence(8)
            XCTAssertEqual(read(s).map(\.text), [words], "\(hz)"); XCTAssertEqual(read(s, above: 14_070_000).map(\.text), hz > 1_150 ? [words] : [], "\(hz)")
        }
    }
    func testNothingElseIsTakenForIt() {
        XCTAssertEqual(read(noisy(silence(120), 0, like: PSK31.sound(words, hz: 1_500, rate: rate))), [], "noise"); let busy = ft8; XCTAssertEqual(read(noisy(busy, 15, like: busy)), [], "FT8")
        for (kind, s) in [(Message.Kind.mfsk, MFSK.sound(words, hz: 1_500, MFSK.usual[0], rate: rate)), (.domino, Domino.sound(words, hz: 1_500, Tones.format(named: "DominoEX 11")!, rate: rate)), (.fsq, FSQ.sound(FSQ.sentence("q1dem", "the weather is fine here"), hz: 1_500, rate: rate))] {
            XCTAssertEqual(read(noisy(silence(2) + s + silence(8), 10, like: s)).map(\.kind), [kind])
        }
    }
}
