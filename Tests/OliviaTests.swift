import XCTest

final class OliviaTests: TypingCase {
    private let usual = Olivia.Format(tones: 8, width: 250)

    private func tunes(_ x: [Float]) -> [RSID.Found] {
        let l = RSID.Listener(rate: rate)
        return stride(from: 0, to: x.count, by: 13_200).flatMap { l.process(Array(x[$0..<min(x.count, $0 + 13_200)])) }
    }

    // MARK: RSID

    /// As they came in from VOA Radiogram: MFSK16 and MFSK32, MT63-500L, and the one that says that a second number follows.
    func testTunesAreWhatIsOnTheAir() {
        for (number, tones) in [(57, [0, 1, 0, 14, 9, 15, 8, 1, 15, 7, 8, 14, 6, 6, 9]), (147, [0, 7, 13, 9, 14, 14, 4, 10, 3, 10, 9, 4, 0, 13, 3]),
                                (9, [0, 0, 7, 12, 14, 12, 9, 7, 11, 5, 14, 11, 2, 5, 9]), (263, [8, 10, 3, 14, 12, 12, 5, 1, 7, 1, 14, 5, 8, 3, 7])] { XCTAssertEqual(RSID.tones(number), tones, "\(number)") }
    }
    func testAnyTwoTunesDifferInThirteenTones() {
        let all = (Array(RSID.names.keys) + RSID.more).map(RSID.tones)
        XCTAssertEqual(Set(RSID.names.values).count, RSID.names.count, "two numbers with the same name")
        for (i, a) in all.enumerated() { for b in all[..<i] { XCTAssertGreaterThanOrEqual(zip(a, b).count { $0 != $1 }, 13) } }
    }
    func testATuneIsHeardInNoise() {
        for (number, hz) in [(69, 1_500.0), (147, 812), (187, 2_304)] {
            let tune = RSID.sound(number, hz: hz, rate: rate), got = tunes(noisy(silence(1.3) + tune + silence(3), -12, like: tune))
            XCTAssertEqual(got.map(\.number), [number])
            XCTAssertEqual(got.first?.hz ?? 0, hz, accuracy: 4); XCTAssertEqual(got.first?.end ?? 0, 2.7, accuracy: 0.1)
        }
    }
    /// What the second list says isn't known, so nothing from the first one may be shown for it.
    func testANumberFromTheSecondListIsNotNamed() {
        let x = silence(1) + RSID.sound(263, hz: 1_500, rate: rate) + silence(0.25) + RSID.sound(42, hz: 1_500, rate: rate) + silence(3)
        XCTAssertEqual(tunes(x), [])
        XCTAssertEqual(tunes(x + silence(3) + RSID.sound(42, hz: 1_500, rate: rate) + silence(3)).map(\.number), [42], "much later it counts again")
    }
    func testNoiseAndOtherSignalsAreNoTunes() {
        let psk = PSK31.sound("CQ CQ de Q1DEM Q1DEM pse k", hz: 1_000, rate: rate), olivia = Olivia.sound("CQ CQ de Q1DEM", hz: 1_500, usual, rate: rate)
        XCTAssertEqual(tunes(noisy(silence(60), 0, like: psk)), [])
        for x in [psk, olivia, ft8] { XCTAssertEqual(tunes(noisy(x + silence(3), 10, like: x)), []) }
    }

    // MARK: Olivia

    func testEveryUsualKindIsRead() {
        for f in Olivia.usual {
            let text = "CQ CQ CQ de Q1DEM Q1DEM pse k", s = Olivia.sound(text, hz: 1_430, f, rate: rate), got = read(noisy(silence(1.7) + s + silence(8), 0, like: s))
            XCTAssertEqual(got.map(\.text), [text], f.name); XCTAssertEqual(got.map(\.kind), [.olivia], f.name)
            XCTAssertEqual(got.first?.hz ?? 0, 14_072_930, accuracy: f.baud / 4, f.name)
        }
    }
    func testAConversation() {
        let a = "CQ CQ de Q1DEM Q1DEM pse k", b = "Q1DEM de Q4FUN good evening, locator JJ22 kn", x = Olivia.sound(a, hz: 1_500, usual, rate: rate), y = Olivia.sound(b, hz: 1_507, usual, rate: rate)
        var seen = ""
        let got = read(noisy(silence(2) + x + silence(5) + y + silence(8), -5, like: x)) { seen = $0 }
        XCTAssertEqual(got.map(\.text), [a, b]); XCTAssertEqual(got.map(\.from), ["Q1DEM", "Q4FUN"]); XCTAssertEqual(got.map(\.to), [nil, "Q1DEM"])
        XCTAssertEqual(got.last?.meaning, "Q4FUN writes to Q1DEM"); XCTAssertEqual(got.last?.exchange?.square, "JJ22")
        XCTAssertEqual(got.first.map { $0.time.timeIntervalSince(start) } ?? 0, 2, accuracy: 1.5)
        XCTAssertTrue(Typing.isLive(seen) && seen.contains("Olivia\n") && seen.contains("good evening"), seen)
    }
    /// 8/1000 isn't listened for everywhere, but the tune says that it comes, and where.
    func testAnUnusualKindIsReadOnceItIsAnnounced() {
        let f = Olivia.Format(tones: 8, width: 1_000), text = "CQ CQ de Q8VOX Q8VOX the raft is dry today pse k", s = Olivia.sound(text, hz: 1_500, f, rate: rate)
        XCTAssertFalse(Olivia.usual.contains(f))
        XCTAssertEqual(read(silence(1) + RSID.sound(116, hz: 1_500, rate: rate) + s + silence(6)).map(\.text), [text])
    }
    func testWhatCannotBeReadIsAnnounced() {
        var seen: [String] = []
        XCTAssertEqual(read(silence(1) + RSID.sound(34, hz: 1_500, rate: rate) + silence(5)) { seen.append($0) }, [])
        XCTAssertTrue(seen.last?.hasPrefix("14.073 MHz, Pactor 1, announced by RSID\n") == true, seen.last ?? "nothing"); XCTAssertTrue(seen.allSatisfy(Typing.isLive))
    }
    func testNothingElseLooksLikeOlivia() {
        let tone = (0..<Int(30 * rate)).map { Float(sin(2 * .pi * 1_000 * Double($0) / rate)) }, psk = PSK31.sound("CQ CQ de Q1DEM Q1DEM pse k", hz: 1_000, rate: rate)
        XCTAssertEqual(read(noisy(silence(60), 0, like: tone)), [], "noise"); XCTAssertEqual(read(noisy(tone, 10, like: tone)), [], "a carrier")
        XCTAssertEqual(read(noisy(silence(2) + psk + silence(8), 6, like: psk)).map(\.kind), [.psk])
        let busy = ft8; XCTAssertEqual(read(noisy(busy, 15, like: busy)), [], "FT8, which reaches into the same 3 kHz")
    }
    /// What isn't Olivia keeps its own name, and is recorded or read as before.
    func testItsPlacesLeaveTheNeighboursAlone() {
        let places = BandPlan.landmarks.filter { $0.name == "Olivia" }
        XCTAssertEqual(places.count, 7)
        for m in places {
            XCTAssertEqual(BandPlan.landmark(near: m.hz)?.name, "Olivia", "\(m.hz)")
            for hz in stride(from: m.hz, through: m.hz + 3_000, by: 50) { XCTAssertFalse(BandPlan.morse.contains { $0.contains(hz) }, "\(hz)") }
        }
        for (hz, name) in [(3_572_900.0, "Olivia"), (3_573_500, "FT8"), (7_072_900, "Olivia"), (7_072_000, nil), (7_073_600, nil), (14_071_000, "PSK31"), (14_072_900, "Olivia"), (14_073_600, nil), (14_074_700, "FT8"),
                           (18_102_900, "FT8"), (24_922_900, "JS8"), (1_826_900, nil)] as [(Double, String?)] {
            XCTAssertEqual(BandPlan.landmark(near: hz)?.name, name, "\(hz)")
        }
    }
    /// The places for PSK31 and Olivia on 20 m overlap, and the scanner listens to both at once.
    func testNobodyIsReadTwice() {
        let text = "CQ CQ de Q1DEM Q1DEM pse k", usb = 14_070_000.0
        for (hz, isBelow) in [(900.0, true), (1_500, false)] {
            let a = silence(2) + Olivia.sound(text, hz: hz, usual, rate: rate) + silence(8), b = silence(2) + PSK31.sound(text, hz: hz, rate: rate) + silence(8)
            for x in [a, b] { XCTAssertEqual(read(x, above: usb).map(\.text), isBelow ? [] : [text], "\(hz)"); XCTAssertEqual(read(x).map(\.text), [text], "alone it hears everything") }
        }
        // A station that stops and one that begins at the same place a moment later are two, and nothing is said again.
        let one = Olivia.sound(text, hz: 1_430, usual, rate: rate)
        XCTAssertEqual(read(noisy(silence(1) + one + silence(6) + one + silence(9), 3, like: one)).map(\.text), [text, text])
    }
}
