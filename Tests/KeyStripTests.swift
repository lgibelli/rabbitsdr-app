import XCTest

final class KeyStripTests: XCTestCase {
    /// Morse code with noise, and when each of its dots and dashes was really sent.
    private func sending(_ text: String, tone: Double, unit: Double, every: Double, seconds: Double, noise: Float) -> (x: [Float], marks: [(from: Double, to: Double)]) {
        let keys = Morse.keying(text) + [false]; var x = [Float](repeating: 0, count: Int(seconds * 24_000)), marks: [(Double, Double)] = []
        for start in stride(from: 1.3, to: seconds - Double(keys.count) * unit, by: every) {
            var on: Double?
            for (i, k) in keys.enumerated() {
                let t = start + Double(i) * unit
                if k, on == nil { on = t }
                if !k, let b = on { marks.append((b, t)); on = nil }
            }
        }
        for (a, b) in marks { for i in Int(a * 24_000)..<Int(b * 24_000) { x[i] = 0.3 * Float(sin(2 * .pi * tone * Double(i) / 24_000)) } }
        return (x.map { $0 + noise * Float((-2 * log(Double.random(in: 1e-12...1))).squareRoot() * cos(2 * .pi * .random(in: 0...1))) }, marks)
    }
    private func assertClose(_ words: [Morse.Word], _ sent: [(from: Double, to: Double)], _ name: String) {
        let found = words.flatMap { $0.letters.flatMap(\.marks) }
        XCTAssertEqual(found.count, sent.count, name)
        for (a, b) in zip(found, sent) { XCTAssertEqual(a.from, b.from, accuracy: 0.05, name); XCTAssertEqual(a.to, b.to, accuracy: 0.05, name) }
    }

    func testEveryDotOfABeaconsNameIsFound() {
        for (name, unit, noise) in [("DMO", 0.12, Float(0)), ("KL", 0.17, 0.3), ("IDMO", 0.10, 0.6)] {
            let (x, marks) = sending(name, tone: 1_020, unit: unit, every: 9, seconds: 25, noise: noise)
            assertClose(Morse.find(name, in: x, tones: 980...1_060), marks, name)
        }
    }
    func testANameIsNotFoundInNoise() {
        for _ in 0..<5 { XCTAssertEqual(Morse.find("DMO", in: sending("", tone: 1_020, unit: 0.1, every: 99, seconds: 25, noise: 0.3).x, tones: 980...1_060), []) }
    }
    func testEveryDotOfAConversationHasItsTime() {
        for noise in [Float(0), 0.3] {
            let (x, marks) = sending("CQ CQ DE Q0DEMO Q0DEMO K", tone: 700, unit: 0.06, every: 99, seconds: 24, noise: noise)
            assertClose(Morse.read(x, tones: 450...950)?.words ?? [], marks, "noise \(noise)")
        }
    }

    private func word(_ text: String, at start: Double) -> Morse.Word {
        // N is a dash and a dot, with one second for a dot.
        Morse.Word(text: text, from: start, to: start + 5, letters: [.init(sign: "N", marks: [.init(from: start, to: start + 3, isDash: true), .init(from: start + 4, to: start + 5, isDash: false)])])
    }
    func testARepeatedNameIsShownOnceAndLightsUpEachTime() {
        let s = KeyStrip([word("N", at: 2), word("N", at: 20)])
        XCTAssertEqual(s.marks.count, 2)
        for start in [2.0, 20] {
            XCTAssertTrue(s.at(start + 1) == (1, true, 8))
            XCTAssertTrue(s.at(start + 3.5).begun == 1 && !s.at(start + 3.5).isOn)
            XCTAssertTrue(s.at(start + 4.5).begun == 2 && s.at(start + 4.5).isOn)
            XCTAssertEqual(s.at(start + 9).begun, 0)     // dark again until the next round
        }
        XCTAssertEqual(s.at(1).begun, 0)
    }
    func testALongTextMovesOnWithoutJumpingBack() {
        let s = KeyStrip([word("N", at: 0), word("A", at: 10), word("N", at: 20)]), places = stride(from: 0.0, through: 26, by: 0.1).map { s.at($0).x }
        XCTAssertEqual(s.marks.count, 6)
        XCTAssertEqual(places, places.sorted())
        XCTAssertEqual(places.last!, s.width, accuracy: 0.01)
    }
    func testNothingReadShowsNothing() {
        XCTAssertTrue(KeyStrip([]).at(3) == (0, false, 0))
        XCTAssertTrue(KeyStrip([Morse.Word(text: "E", from: 0, to: 1)]).at(3) == (0, false, 0))
    }

    func testTheDirectionIsKeptWithItsSignal() throws {
        var s = Signal(id: "x", hz: 113_400_000, mode: .am, name: "VOR beacon", band: "", category: .beacon, snr: 30, firstSeen: Date(), lastSeen: Date())
        XCTAssertNil(s.direction)
        s.text = "You are north-east of this beacon (63°)"      // all that an earlier version saved
        XCTAssertEqual(s.direction, .bearing(63, spread: 0, turn: .init()))
        s.guidance = .landing(-0.3, tones: .init(0.22, 0.18))
        XCTAssertEqual(try JSONDecoder().decode(Signal.self, from: JSONEncoder().encode(s)).direction, s.guidance)
    }
}
