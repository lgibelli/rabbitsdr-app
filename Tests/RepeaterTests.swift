import XCTest

final class RepeaterTests: XCTestCase {
    private let rate = Rate.audio
    private func noise(_ n: Int, _ level: Float) -> [Float] { (0..<n).map { _ in (Float.random(in: -1...1) + .random(in: -1...1) + .random(in: -1...1)) * level } }
    /// Something with the ups and downs of a deep voice: a buzz that slides between 90 and 160 Hz, in syllables.
    private func voice(_ seconds: Double, level: Float = 0.3) -> [Float] {
        var turn = 0.0
        return (0..<Int(seconds * rate)).map { i in
            let t = Double(i) / rate
            turn += (120 + 25 * sin(2 * .pi * 0.7 * t) + 10 * sin(2 * .pi * 2.3 * t)) / rate
            return level * Float(max(0, sin(2 * .pi * 1.9 * t)) * (1...12).reduce(0) { $0 + sin(2 * .pi * Double($1) * turn) / Double($1 + 1) })
        }
    }
    private func tone(_ hz: Double, _ seconds: Double, _ level: Float) -> [Float] { (0..<Int(seconds * rate)).map { level * Float(sin(2 * .pi * hz * Double($0) / rate)) } }
    private func hear(_ x: [Float]) -> RepeaterEar {
        let ear = RepeaterEar()
        for i in stride(from: 0, to: x.count - 479, by: 480) { ear.hear(Array(x[i..<i + 480])) }
        return ear
    }
    private func sum(_ a: [Float], _ b: [Float]) -> [Float] { zip(a, b).map { $0 + $1 } }

    func testEveryLowToneIsToldApart() {
        for hz in RepeaterEar.tones {
            XCTAssertEqual(hear(sum(sum(tone(hz, 6, 0.12), voice(6)), noise(Int(6 * rate), 0.05))).tone, hz)
        }
    }
    func testVoicesAndNoiseHaveNoLowTone() {
        XCTAssertNil(hear(voice(20)).tone)
        XCTAssertNil(hear(noise(Int(20 * rate), 0.3)).tone)
        XCTAssertNil(hear(tone(50, 10, 0.1)).tone, "hum")
    }

    private func dialled(_ keys: String, on: Double = 0.07, off: Double = 0.07) -> [Float] {
        let rows = [697.0, 770, 852, 941], columns = [1_209.0, 1_336, 1_477, 1_633], pad = Array("123A456B789C*0#D")
        return keys.flatMap { k -> [Float] in
            let i = pad.firstIndex(of: k)!
            return sum(tone(rows[i / 4], on, 0.2), tone(columns[i % 4], on, 0.25)) + [Float](repeating: 0, count: Int(off * rate))
        }
    }
    func testKeysAreRead() {
        for keys in ["0123456789", "ABCD*#", "1177"] {
            let x = [Float](repeating: 0, count: 4_800) + dialled(keys) + [Float](repeating: 0, count: 4_800)
            XCTAssertEqual(hear(sum(x, noise(x.count, 0.02))).takeKeys(), keys)
        }
        XCTAssertNil(hear(voice(60)).takeKeys())
        XCTAssertNil(hear(noise(Int(60 * rate), 0.3)).takeKeys())
    }

    /// The call sign comes while nobody speaks, or under the last words.
    private func identified(_ call: String, _ hz: Double, _ unit: Double) -> [Float] {
        let keys = Morse.keying(call), n = Int(unit * rate), begin = Int(6 * rate)
        var x = voice(6) + [Float](repeating: 0, count: keys.count * n + Int(3 * rate))
        for (k, on) in keys.enumerated() where on { for i in 0..<n { x[begin + k * n + i] += 0.3 * Float(sin(2 * .pi * hz * Double(k * n + i) / rate)) } }
        return sum(x, noise(x.count, 0.04))
    }
    func testTheCallSignIsRead() {
        for (hz, unit) in [(600.0, 0.06), (900, 0.05), (1_200, 0.075), (1_500, 0.06)] {
            XCTAssertEqual(hear(identified("Q0DEMO", hz, unit)).takeCalls(waiting: true), ["Q0DEMO"], "\(hz) Hz")
        }
    }
    func testCallSignsLookLikeCallSigns() {
        for s in ["Q0DEMO", "Q1ABC", "QA0XYZ", "Q2A0B"] { XCTAssertEqual(RepeaterEar.isCall(s), s != "Q2A0B", s) }
        for s in ["TEST", "73", "599", "E5E", "EEEE", "T0", "5NN"] { XCTAssertFalse(RepeaterEar.isCall(s), s) }
    }

    // MARK: When a conversation is over

    /// Seconds of speech and pauses in turn. Returns after how many seconds it counted as over.
    private func over(_ hz: Double, _ turns: [Double], stays: Bool = true) -> Double? {
        var plan = ChatterPlan(), c = Course(), t = 0.0
        plan.staysUntilOver = stays
        let p = Patience.on(hz, plan)
        for (i, length) in turns.enumerated() {
            for _ in 0..<Int(length * 100) {
                _ = c.add(open: i % 2 == 0); t += 0.01
                if c.isOver(p, wordless: 0) { return t }
            }
        }
        return nil
    }
    private let repeater = 145_650_000.0, simplex = 145_500_000.0, tower = 124_350_000.0

    func testLongConversationsAreFollowedToTheEnd() {
        // Ten minutes of hams who talk for four minutes each and take their time.
        XCTAssertNil(over(repeater, [240, 15, 240, 25, 100]))
        XCTAssertNil(over(simplex, [240, 25, 240, 55, 100]))
        XCTAssertNotNil(over(repeater, [240], stays: false))
        // When nobody answers any more, it's over.
        XCTAssertEqual(over(repeater, [20, 3, 20, 300])!, 73, accuracy: 0.1)
        XCTAssertEqual(over(repeater, [20, 300], stays: false)!, 26, accuracy: 0.1)
        // A busy tower goes on for an hour, with short pauses.
        XCTAssertNil(over(tower, (0..<720).flatMap { _ in [4.0, 1] }))
    }
    /// Airport weather and the like: nobody listens to a whole hour of it.
    func testRecordedAnnouncementsStillEnd() {
        XCTAssertEqual(over(tower, [4_000])!, 120, accuracy: 0.1)
        XCTAssertEqual(over(tower, (0..<100).flatMap { _ in [40.0, 2] })!, 124, accuracy: 3)
        // A carrier that stays on after the last word.
        var c = Course()
        for _ in 0..<9_000 { _ = c.add(open: true) }
        XCTAssertFalse(c.isOver(.on(repeater, ChatterPlan()), wordless: 50))
        XCTAssertTrue(c.isOver(.on(repeater, ChatterPlan()), wordless: 61))
    }

    func testPlansOfEarlierVersionsAreRead() throws {
        let old = try JSONDecoder().decode(ChatterPlan.self, from: Data(#"{"isOn":false,"places":[],"blocked":[],"wanted":[]}"#.utf8))
        XCTAssertFalse(old.isOn); XCTAssertTrue(old.places.isEmpty); XCTAssertTrue(old.staysUntilOver)
        var plan = ChatterPlan()
        plan.staysUntilOver = false
        XCTAssertEqual(try JSONDecoder().decode(ChatterPlan.self, from: JSONEncoder().encode(plan)), plan)
    }

    func testRepeatersAreVisitedWhereTheyAre() {
        let all = Scanner.windows + Scanner.extraWindows
        func holds(_ w: [Double], _ hz: Double) -> Bool { w.contains { abs($0 - hz) <= Detector.usable } }
        let w = ChatterPlan().repeaters(among: all)
        XCTAssertTrue(holds(w, 145_600_000) && holds(w, 145_787_500) && holds(w, 438_650_000) && holds(w, 439_425_000))
        XCTAssertLessThanOrEqual(w.count, 5)
        var plan = ChatterPlan()
        plan.places = [.airband]
        XCTAssertTrue(plan.repeaters(among: all).isEmpty)
    }

    /// The whole way, from the antenna to the list.
    func testTheDemoRepeaterIsIdentified() {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let known = expectation(description: "call sign and tone")
        known.assertForOverFulfill = false
        let hz = 145_650_000.0
        let scanner = Scanner(source: DemoSource(realtime: false), loops: LoopStore(folder: folder), callbacks: .init(signals: { all in
            if all.contains(where: { abs($0.hz - hz) < 3_000 && $0.station == "Q0DEMO" && $0.text?.contains("88.5") == true }) { known.fulfill() }
        }))
        scanner.listen(hz, .nfm)
        scanner.start()
        wait(for: [known], timeout: 120)
        scanner.stop()
    }
}
