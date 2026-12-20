import XCTest

final class HellTests: TypingCase {
    /// Letters of my own, five dots by five, the top row first.
    private static let font: [Character: String] = [
        "A": "01110 10001 11111 10001 10001", "B": "11110 10001 11110 10001 11110", "C": "01111 10000 10000 10000 01111",
        "D": "11110 10001 10001 10001 11110", "E": "11111 10000 11110 10000 11111", "F": "11111 10000 11110 10000 10000",
        "G": "01111 10000 10011 10001 01111", "H": "10001 10001 11111 10001 10001", "I": "01110 00100 00100 00100 01110",
        "J": "00111 00010 00010 10010 01100", "K": "10010 10100 11000 10100 10010", "L": "10000 10000 10000 10000 11111",
        "M": "10001 11011 10101 10001 10001", "N": "10001 11001 10101 10011 10001", "O": "01110 10001 10001 10001 01110",
        "P": "11110 10001 11110 10000 10000", "Q": "01110 10001 10101 10010 01101", "R": "11110 10001 11110 10010 10001",
        "S": "01111 10000 01110 00001 11110", "T": "11111 00100 00100 00100 00100", "U": "10001 10001 10001 10001 01110",
        "V": "10001 10001 01010 01010 00100", "W": "10001 10001 10101 11011 10001", "X": "10001 01010 00100 01010 10001",
        "Y": "10001 01010 00100 00100 00100", "Z": "11111 00010 00100 01000 11111", ".": "00000 00000 00000 00000 00100",
        "1": "00100 01100 00100 00100 01110", "2": "11110 00001 01110 10000 11111", "3": "11110 00001 00110 00001 11110",
    ]
    /// Columns from the bottom to the top, 14 half dots each. One dot stays empty below and above, and two columns after each letter.
    private static func ink(_ text: String) -> [[Bool]] {
        text.flatMap { c -> [[Bool]] in
            let rows = (font[c] ?? "00000 00000 00000 00000 00000").split(separator: " ").map(Array.init)
            return (0..<7).map { x in (0..<7).flatMap { y -> [Bool] in let on = x < 5 && (1...5).contains(y) && rows[5 - y][x] == "1"; return [on, on] } }
        }
    }
    private let text = "CQ CQ CQ DE Q1DEM Q1DEM THE WEATHER IS FINE HERE. HOW DO YOU READ ME PSE K"

    private func stations(_ x: [Float]) -> [Hell.Station] {
        let b = Hell.Band(rate: rate, in: 300...2_700); for a in stride(from: 0, to: x.count, by: 13_200) { b.process(Array(x[a..<min(x.count, a + 13_200)])) }
        b.finish(); return b.stations.filter(\.isText)
    }
    /// How well the drawing agrees with what was sent, where it fits best: 1 if it's the same.
    private func likeness(_ s: Hell.Station, _ ink: [[Bool]]) -> Float {
        var best: Float = 0
        for off in -6...45 { for turn in -3...3 {
            var ab: Float = 0, aa: Float = 0, bb: Float = 0, a1: Float = 0, b1: Float = 0, n: Float = 0
            for i in ink.indices where s.columns.indices.contains(i + off) { for y in 0..<28 where (0..<28).contains(y + turn) { let a: Float = ink[i][y / 2] ? 1 : 0, b = s.columns[i + off][y + turn]; ab += a * b; aa += a * a; bb += b * b; a1 += a; b1 += b; n += 1 } }
            if n > Float(14 * ink.count) { best = max(best, (ab - a1 * b1 / n) / max(1e-6, ((aa - a1 * a1 / n) * (bb - b1 * b1 / n)).squareRoot())) }
        } }
        return best
    }
    private func pictures(_ x: [Float], above: Double? = nil) -> (pictures: [Picture], messages: [Message]) {
        var got: [Picture] = [], said: [Message] = []; let lock = NSLock()
        let r = TypingReader(dial: 14_063_000, above: above) { d in lock.withLock { if case .picture(let p) = d { got.append(p) }; if case .message(let m) = d { said.append(m) } } }
        for i in stride(from: 0, to: x.count, by: 13_200) { let end = min(x.count, i + 13_200); r.hear(Array(x[i..<end]), at: start.addingTimeInterval(Double(end) / rate)); r.wait() }
        r.finish(); return (got, said)
    }

    func testWhatIsDrawnIsSeenInNoise() {
        let ink = Self.ink(text)
        for (snr, hz, least) in [(20.0, 900.0, 0.93), (0, 1_777, 0.9), (-6, 2_300, 0.84), (-9, 600, 0.75)] {
            let s = Hell.sound(ink, hz: hz, rate: rate), got = stations(noisy(silence(2) + s + silence(20), snr, like: s))
            XCTAssertEqual(got.count, 1, "\(snr) dB"); guard let g = got.first else { continue }
            XCTAssertEqual(g.hz, hz, accuracy: 15); XCTAssertEqual(g.start, 2, accuracy: 2.2); XCTAssertGreaterThan(Double(likeness(g, ink)), least, "\(snr) dB")
        }
    }
    /// Sound cards differ by some ten millionths. Without following it, the text would climb out of its line.
    func testAFastClockIsFollowed() {
        let ink = Self.ink(text + " " + text + " " + text)
        for off in [-300.0, 300] {
            let s = Hell.sound(ink, hz: 1_500, rate: rate * (1 + off / 1e6)), got = stations(noisy(silence(1) + s + silence(18), 3, like: s)); XCTAssertEqual(got.count, 1); guard let g = got.first else { continue }
            XCTAssertGreaterThan(likeness(g, ink), 0.75, "\(off)"); XCTAssertEqual(g.columns.count, ink.count, accuracy: 30)
            let edges = g.columns.suffix(300).map { $0[0] + $0[1] + $0[26] + $0[27] }.reduce(0, +) / 1_200; XCTAssertLessThan(edges, 0.12, "the edges stay white")
        }
    }
    func testItComesAsAPictureThatGrows() {
        let s = Hell.sound(Self.ink(text), hz: 1_500, rate: rate), (got, said) = pictures(noisy(silence(1) + s + silence(20), 6, like: s))
        XCTAssertEqual(said, [], "no letters are read into it"); XCTAssertEqual(Set(got.map(\.id)).count, 1); XCTAssertEqual(got.map(\.mode), got.map { _ in Hell.mode }); XCTAssertGreaterThan(got.count, 5)
        XCTAssertEqual(got.count { $0.progress == 1 }, 1); XCTAssertEqual(got.last?.progress, 1); XCTAssertEqual(Set(got.map(\.width)).count, 1); XCTAssertEqual(got.map(\.height).sorted(), got.map(\.height).sorted())
        guard let p = got.last else { return }
        XCTAssertEqual(p.rgb.count, p.width * p.height * 3); XCTAssertTrue(p.note?.hasPrefix("Drawn on 14.0645 MHz for") == true, p.note ?? ""); XCTAssertEqual(Double(p.rgb.count { $0 < 80 }) / Double(p.rgb.count), 0.13, accuracy: 0.08)
        // Two readers listen to the same place.
        XCTAssertEqual(pictures(silence(1) + s + silence(20), above: 14_062_000).pictures.count { $0.progress == 1 }, 0); XCTAssertEqual(pictures(silence(1) + s + silence(20), above: 14_061_000).pictures.count { $0.progress == 1 }, 1)
    }
    func testLinesBreakBetweenWords() {
        let ink = Self.ink(text), s = Hell.sound(ink, hz: 1_500, rate: rate); guard let g = stations(silence(1) + s + silence(20)).first else { return XCTFail("not found") }
        let p = Hell.picture(g, isOver: true, note: ""), each = 2 * Hell.rows + 8, lines = (p.height - 8) / each
        XCTAssertEqual(lines, 3, "\(g.columns.count) columns")
        // The last columns of each line are empty, or the line would have been cut within a letter.
        for n in 0..<lines { let rows = (8 + n * each)..<(8 + n * each + 2 * Hell.rows); XCTAssertFalse(rows.contains { y in ((p.width - 14)..<p.width).contains { p.rgb[(y * p.width + $0) * 3] < 100 } }, "line \(n)") }
    }
    /// An endless text is cut into several pictures, and nothing is lost or drawn twice.
    func testALongTextBecomesSeveralPictures() {
        let once = Self.ink(text + " "), times = Hell.longest / once.count + 2, ink = (0..<times).flatMap { _ in once }
        let got = stations(noisy(silence(1) + Hell.sound(ink, hz: 1_500, rate: rate) + silence(20), 10, like: Hell.sound(once, hz: 1_500, rate: rate)))
        XCTAssertEqual(got.count, 2); XCTAssertEqual(got.reduce(0) { $0 + $1.columns.count }, ink.count, accuracy: 40); XCTAssertEqual(got.last.map { $0.start - got[0].start - got[0].seconds } ?? 9, 0, accuracy: 0.1)
    }
    func testNothingElseIsDrawn() {
        let keys = Morse.keying("THE WEATHER IS FINE HERE AND THE ANTENNA IS A DIPOLE IN THE GARDEN ")
        for words in [10.5, 15, 21, 42] { for snr in [10.0, 60] {     // at 21 words a minute a dot is as long as a column
            let x = (0..<Int(60 * rate)).map { let t = Double($0) / rate; return keys[Int(t * words / 1.2) % keys.count] ? Float(sin(2 * .pi * 800 * t)) : 0 }; XCTAssertEqual(stations(noisy(x, snr, like: x)).count, 0, "Morse, \(words) words a minute, \(snr) dB")
        } }
        let words = "The weather is fine here and the antenna is a dipole in the garden."
        for (name, s) in [("FT8", ft8), ("MFSK", MFSK.sound(words, hz: 1_500, MFSK.usual[0], rate: rate)), ("DominoEX", Domino.sound(words, hz: 1_500, Tones.format(named: "DominoEX 22")!, rate: rate)), ("FSQ", FSQ.sound(words, hz: 1_500, rate: rate)), ("PSK31", PSK31.sound(words, hz: 1_500, rate: rate)), ("QPSK31", QPSK.sound(words, hz: 1_500, rate: rate)), ("noise", silence(120))] {
            XCTAssertEqual(stations(noisy(s + silence(3), name == "noise" ? 0 : 12, like: name == "noise" ? ft8 : s)).count, 0, name)
        }
    }
}
