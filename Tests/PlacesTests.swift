import XCTest

final class PlacesTests: XCTestCase {
    private func signal(_ hz: Double, _ category: Category, name: String = "", band: String = "") -> Signal {
        Signal(id: "t", hz: hz, mode: .nfm, name: name, band: band, category: category, snr: 10, firstSeen: Date(), lastSeen: Date())
    }

    func testChannelsOfCB() {
        for (mhz, n) in [(26.965, 1), (26.985, 3), (27.005, 4), (27.035, 7), (27.055, 8), (27.065, 9), (27.085, 11), (27.105, 12), (27.135, 15), (27.155, 16), (27.185, 19), (27.205, 20), (27.225, 22),
                         (27.235, 24), (27.245, 25), (27.255, 23), (27.265, 26), (27.405, 40)] {
            XCTAssertEqual(BandPlan.channelCB(mhz * 1e6), n, "\(mhz)"); XCTAssertEqual(BandPlan.channelCB(mhz * 1e6 - 300), n, "\(mhz)")
        }
        for mhz in [26.955, 26.995, 27.045, 27.095, 27.145, 27.195, 27.415, 27.19, 28.5] { XCTAssertNil(BandPlan.channelCB(mhz * 1e6), "\(mhz)") }
        XCTAssertEqual(Set((2_696...2_740).compactMap { BandPlan.channelCB((Double($0) + 0.5) * 1e4) }), Set(1...40), "each of the 40 is there once")
        XCTAssertEqual(signal(27.185e6, .cb, name: "CB radio", band: "CB radio").title, "CB radio, channel 19")
        XCTAssertEqual(signal(27.195e6, .cb, name: "CB radio", band: "CB radio").title, "CB radio")
    }

    func testSignalsOfEarlierVersionsMoveToTheirNewPage() {
        XCTAssertEqual(Category.current(signal(27.185e6, .other, name: "CB radio", band: "CB radio")), .cb)
        XCTAssertEqual(Category.current(signal(14.23e6, .digital, name: "Pictures (SSTV)", band: "20 m ham band")), .image)
        XCTAssertEqual(Category.current(signal(14.074e6, .digital, name: "FT8", band: "20 m ham band")), .digital)
        XCTAssertEqual(Category.current(signal(156.8e6, .other, name: "Marine VHF", band: "Marine VHF")), .other)
        XCTAssertEqual(BandPlan.band(at: 27.185e6)?.category, .cb); XCTAssertEqual(BandPlan.landmark(near: 14.23e6)?.category, .image)
        XCTAssertEqual(BandPlan.landmark(near: 14.23e6)?.isData, true, "still not recorded as a voice")
        XCTAssertEqual(HowItWorks.of(signal(27.185e6, .cb)), .citizens)
    }

    func testTheBeamTurnsOnceAndIsStrongestWhereItPoints() {
        XCTAssertEqual(Beam.points(at: 0), 0); XCTAssertEqual(Beam.points(at: Beam.turn / 4), 90, accuracy: 1e-9); XCTAssertEqual(Beam.points(at: Beam.turn * 7.5), 180, accuracy: 1e-6)
        XCTAssertEqual(Beam.points(at: -Beam.turn / 4), 270, accuracy: 1e-9)
        XCTAssertEqual(Beam.strength(towards: 63, beam: 63), 1, accuracy: 1e-9)
        XCTAssertLessThan(Beam.strength(towards: 243, beam: 63), 0.5)
        XCTAssertEqual(Beam.flash(beam: 0), 0); XCTAssertNil(Beam.flash(beam: 180))
    }

    func testNameWithoutTimesIsDrawnButNeverLightsUp() {
        let s = KeyStrip(name: "DE")
        XCTAssertEqual(s.marks.map(\.width), [3, 1, 1, 1].map { $0 * KeyStrip.dot }); XCTAssertEqual(s.letters.map(\.sign), ["D", "E"])
        XCTAssertTrue(s.at(3) == (0, false, 0))
    }

    func testARecordingKnowsWhetherTheDirectionIsFromIt() {
        var s = signal(113.4e6, .beacon); let end = Date(timeIntervalSince1970: 1_000_000)
        s.loop = .init(recorded: end, seconds: 60)
        XCTAssertFalse(s.isGuided(in: s.loop!), "an earlier version didn't write down when")
        s.guided = end.addingTimeInterval(-30); XCTAssertTrue(s.isGuided(in: s.loop!))
        s.guided = end.addingTimeInterval(-3_600); XCTAssertFalse(s.isGuided(in: s.loop!))
    }
}
