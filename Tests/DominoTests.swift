import XCTest

final class DominoTests: TypingCase {
    private let fox = "The quick brown fox jumps over the lazy dog 1234567890"
    private func format(_ name: String) -> Tones.Format { Tones.format(named: name)! }
    private func steps(_ tones: [Int]) -> [Int] { zip(tones, tones.dropFirst()).map { ($1 - $0 + 16) % 18 } }
    /// Whether the second piece is somewhere in the first.
    private func holds(_ all: [Int], _ piece: [Int]) -> Bool { (0...max(0, all.count - piece.count)).contains { Array(all[$0...].prefix(piece.count)) == piece } }

    /// Steps of recordings in the Signal Identification Wiki.
    func testTheStepsAreWhatIsOnTheAir() {
        let domino = [3, 12, 7, 9, 3, 12, 3, 15, 3, 15, 4, 10, 2, 13, 2, 8, 10, 2, 14, 5, 10, 3, 8, 0, 6, 15, 5, 11, 3, 10, 3, 12, 6, 10, 0, 4, 14, 3, 13, 3, 11, 5, 13, 4, 13, 0, 4, 12, 3, 11, 5, 15, 0, 7, 8, 5, 11, 4, 8, 4, 9, 2, 15, 0, 3, 11, 6, 13, 3, 8, 3, 13, 0, 2, 14, 5, 10, 3, 8, 0, 4, 11, 3, 9, 7, 9, 6, 9, 0, 3, 14, 3, 11, 5, 8, 0,
                      4, 10, 4, 15, 5, 9, 6, 8, 5, 12, 5, 14, 6, 12, 6, 11, 6, 14, 3, 15, 2, 13, 2, 8, 10, 3, 13, 6, 9, 3, 13, 6, 9]
        XCTAssertTrue(holds(steps(Domino.tones("CZC001\r\nTHE QUICK BROWN FOX JUMPS OVER THE LAZY DOG 1234567890\r\nRYRY", format("DominoEX 11"))), domino))
        let thor = [0, 8, 0, 8, 0, 8, 8, 0, 0, 8, 8, 4, 12, 12, 12, 0, 4, 8, 4, 4, 8, 2, 8, 4, 8, 14, 10, 12, 8, 12, 6, 12, 3, 10, 8, 11, 6, 3, 14, 15, 11, 2, 7, 11, 1, 0, 15, 14, 15, 14, 13, 6, 12, 6, 7, 14, 2, 6, 11, 5, 2, 9, 7, 2, 9, 12, 10, 13, 13, 15, 0, 0, 10, 10, 12, 11, 4, 6, 10, 15, 5, 5, 7, 10, 1, 13, 5, 8, 6, 12, 12, 13, 4, 0, 1, 5, 5, 11, 1, 2, 11, 7, 8, 9, 15, 3, 4, 0, 4, 14, 12, 8, 14, 12, 0, 5, 8, 10, 8, 6, 15, 11, 13, 4, 1, 14, 11, 11, 12, 15, 2, 7, 10, 6, 0, 3, 14,
                    3, 0, 3, 8, 4, 11, 9, 4, 8, 10, 9, 3, 9, 7, 5, 9, 9, 3, 5, 15, 12, 13, 10, 8, 3, 1, 10, 14, 1, 2, 3, 0, 8, 3, 8, 11, 2, 2, 13, 8, 11, 6, 12, 1, 0, 4, 4, 1, 2, 7, 10, 6, 14, 3, 9, 7, 11, 10, 11, 15, 4]
        // The recorded steps themselves are read, because a text can begin in the first or the second half of a step.
        let f = format("THOR 11"), s = Tones.sound(([Int](repeating: 0, count: 8) + thor + [Int](repeating: 0, count: 40)).reduce(into: [0]) { $0.append(($0.last! + 2 + $1) % 18) }, hz: 1_500, f, rate: rate)
        XCTAssertEqual(read(silence(1) + s + silence(9)).map { String($0.text.prefix(50)) }, [String(fox.prefix(50))])
    }
    func testTheAlphabet() {
        XCTAssertEqual(Domino.codes.count, 128); XCTAssertEqual(Set(Domino.codes).count, 128)
        for c in Domino.codes { XCTAssertTrue((1...3).contains(c.count) && c[0] < 8 && c.dropFirst().allSatisfy { $0 > 7 && $0 < 16 }, "\(c)") }
    }
    func testAllUsualKindsAreReadInNoise() {
        for (name, snr, hz) in [("THOR 11", -11.0, 1_432.0), ("THOR 16", -9, 911), ("THOR 22", -6, 2_040), ("DominoEX 11", -7, 1_777), ("DominoEX 16", -5, 640), ("DominoEX 22", -3, 1_300)] {
            let f = format(name), s = Domino.sound(fox, hz: hz, f, rate: rate), got = read(noisy(silence(1.7) + s + silence(12), snr, like: s))
            XCTAssertEqual(got.count, 1, name); XCTAssertEqual(got.map(\.kind), [f.kind], name)
            XCTAssertTrue(got.first?.text.contains(fox) ?? false, "\(name): \(got.map(\.text))"); XCTAssertLessThan(got.first?.text.count ?? 0, fox.count + 6, name)
            XCTAssertEqual(got.first?.hz ?? 0, 14_071_500 + hz, accuracy: f.baud / 4, name)
            XCTAssertEqual(got.first.map { $0.time.timeIntervalSince(start) } ?? 0, 2.5, accuracy: 2, name)
        }
    }
    /// The slow kinds aren't listened for everywhere, but the tune says that they come, and where.
    func testTheSlowKindsAreReadOnceTheyAreAnnounced() {
        for name in ["THOR 4", "THOR 5", "THOR 8", "DominoEX 4", "DominoEX 5", "DominoEX 8"] {
            let f = format(name), number = RSID.names.first { $0.value == name }!.key, s = Domino.sound(fox, hz: 1_500, f, rate: rate), x = RSID.sound(number, hz: 1_500, rate: rate) + s
            XCTAssertEqual(read(noisy(silence(1) + x + silence(22), 0, like: s)).map(\.text), [fox], name)
        }
        // Not without any noise, which no antenna has: then what spills over from so clean a sound to other frequencies is all there is,
        // and the last digits of the processor decide whether it's taken for a weak station.
        let clean = Domino.sound(fox, hz: 1_500, format("THOR 8"), rate: rate)
        XCTAssertEqual(read(noisy(silence(1) + clean + silence(14), 40, like: clean)).map(\.text), [])
    }
    /// The other one answers a little beside, as it happens on the air, and both are shown while they write.
    func testAConversation() {
        let a = "CQ CQ CQ de Q1DEM Q1DEM Q1DEM pse k", b = "Q1DEM de Q4FUN good evening, locator JJ22 kn"
        for name in ["THOR 16", "DominoEX 16"] {
            let f = format(name), x = Domino.sound(a, hz: 1_500, f, rate: rate), y = Domino.sound(b, hz: 1_509, f, rate: rate); var seen: [String] = []
            let got = read(noisy(silence(2) + x + silence(2) + y + silence(9), 3, like: x)) { seen.append($0) }
            XCTAssertEqual(got.map(\.from), ["Q1DEM", "Q4FUN"], name); XCTAssertEqual(got.map(\.to), [nil, "Q1DEM"], "\(name): \(got.map(\.text))")
            XCTAssertEqual(got.last?.meaning, "Q4FUN writes to Q1DEM", name); XCTAssertEqual(got.last?.exchange?.square, "JJ22", name)
            XCTAssertTrue(seen.allSatisfy(Typing.isLive), name); XCTAssertTrue(seen.contains { $0.contains(f.kind.rawValue + "\n") && $0.contains("good evening") }, seen.last ?? "nothing")
        }
    }
    /// What these modes were made for: a radio that drifts by 20 Hz a minute.
    func testADriftingStationIsFollowed() {
        let text = Array(repeating: fox, count: 3).joined(separator: " ")
        for name in ["THOR 11", "DominoEX 11"] {
            let f = format(name), tones = Domino.tones(text, f); var phase = 0.0
            let s = (0..<Int(Double(tones.count) / f.baud * rate)).map { i -> Float in
                let t = Double(i) / rate; phase += 2 * .pi * (1_500 - f.width / 2 + t / 3 + Double(tones[min(tones.count - 1, Int(t * f.baud))]) * f.gap) / rate
                return Float(sin(phase.truncatingRemainder(dividingBy: 2 * .pi)))
            }
            XCTAssertEqual(read(noisy(silence(1) + s + silence(12), 0, like: s)).map(\.text), [text], name)
        }
    }
    func testNothingElseLooksLikeThem() {
        let tone = (0..<Int(30 * rate)).map { Float(sin(2 * .pi * 1_000 * Double($0) / rate)) }, text = "CQ CQ de Q1DEM Q1DEM pse k"
        XCTAssertEqual(read(noisy(silence(90), 0, like: tone)), [], "noise"); XCTAssertEqual(read(noisy(tone, 10, like: tone)), [], "a carrier")
        for (kind, s) in [(Message.Kind.psk, PSK31.sound(text, hz: 1_000, rate: rate)), (.olivia, Olivia.sound(text, hz: 1_500, Olivia.Format(tones: 32, width: 1_000), rate: rate)), (.olivia, Olivia.sound(text, hz: 1_500, Olivia.Format(tones: 16, width: 1_000), rate: rate)),
                          (.mfsk, MFSK.sound(text, hz: 1_500, MFSK.usual[0], rate: rate))] {
            XCTAssertEqual(read(noisy(silence(2) + s + silence(8), 6, like: s)).map(\.kind), [kind])
        }
        // A THOR too weak to be read must not turn into a DominoEX that says nonsense.
        let weak = Domino.sound(fox, hz: 1_500, format("THOR 11"), rate: rate); XCTAssertEqual(read(noisy(silence(2) + weak + silence(8), -16, like: weak)), [], "a weak THOR")
        let busy = ft8; XCTAssertEqual(read(noisy(busy, 15, like: busy)), [], "FT8, which reaches into the same 3 kHz")
    }
    /// The places where two readers listen overlap, and whoever stops and begins again says everything once more, but only once.
    func testNobodyIsReadTwice() {
        for name in ["THOR 22", "DominoEX 22"] {
            let s = Domino.sound(fox, hz: 1_500, format(name), rate: rate), low = Domino.sound(fox, hz: 900, format(name), rate: rate)
            XCTAssertEqual(read(silence(2) + low + silence(9), above: 14_070_000), [], name); XCTAssertEqual(read(silence(2) + s + silence(9), above: 14_070_000).map(\.text), [fox], name)
            XCTAssertEqual(read(noisy(silence(1) + s + silence(12) + s + silence(12), 3, like: s)).map(\.text), [fox, fox], name)
        }
    }
}
