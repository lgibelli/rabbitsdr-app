import XCTest

final class HowItWorksTests: XCTestCase {
    private func of(_ mhz: Double, _ mode: Mode, _ category: Category = .other) -> HowItWorks {
        .of(Signal(id: "t", hz: mhz * 1e6, mode: mode, name: "", band: "", category: category, snr: 10, firstSeen: Date(), lastSeen: Date()))
    }
    func testEverySignalIsExplainedAsWhatItIs() {
        for (mhz, mode, right) in [(113.4, Mode.am, HowItWorks.vor), (117.95, .am, .vor), (108.0, .am, .vor), (108.2, .am, .vor), (110.05, .am, .vor), (112.3, .am, .vor),
                                   (108.1, .am, .landing), (108.15, .am, .landing), (110.3, .am, .landing), (111.95, .am, .landing), (109.5004, .am, .landing),
                                   (0.36, .am, .beacon), (0.0775, .cw, .dcf77), (0.06, .cw, .clock), (9.996, .cw, .rwm), (10.0, .am, .standard), (0.0234, .cw, .navy), (0.0172, .cw, .morse),
                                   (14.074, .usb, .ft8), (14.08, .usb, .ft4), (14.07, .usb, .psk31), (14.083, .usb, .rtty), (7.043, .usb, .rtty), (14.23, .usb, .sstv), (14.1, .cw, .beaconProject), (14.02, .cw, .morse), (14.2, .usb, .sideband), (7.1, .lsb, .sideband),
                                   (144.8, .nfm, .packet), (145.825, .nfm, .packet), (145.5, .nfm, .narrow), (145.65, .nfm, .repeater), (438.7, .nfm, .repeater), (439.6, .nfm, .narrow), (131.725, .am, .acars), (136.975, .am, .unread), (161.975, .nfm, .ships),
                                   (0.518, .cw, .navtex), (4.583, .cw, .teletype), (0.1473, .cw, .teletype), (137.1, .lrpt, .weatherSatellite), (99.8, .wfm, .radio), (0.999, .am, .broadcast), (6.07, .am, .broadcast),
                                   (124.3, .am, .airband), (121.5, .am, .airband), (27.185, .nfm, .citizens), (178.352, .none, .dab)] {
            XCTAssertEqual(of(mhz, mode).name, right.name, "\(mhz) MHz")
        }
    }
    /// The page How it works shows only what is in the groups, so each explanation has to be in one, once.
    func testEveryExplanationIsOnThePageHowItWorks() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Core/HowItWorks.swift"), encoding: .utf8)
        let written = source.matches(of: /static let \w+ = HowItWorks\(name: "([^"]+)"/).map { String($0.1) }, shown = HowItWorks.groups.flatMap(\.all).map(\.name)
        XCTAssertGreaterThan(written.count, 40)
        XCTAssertEqual(Set(written).subtracting(shown), [], "not on the page")
        XCTAssertEqual(shown.count, Set(shown).count, "on the page twice")
    }
    func testAllFrequenciesWithAUseHaveAnExplanationThatFits() {
        for m in BandPlan.landmarks {
            let h = HowItWorks.of(Signal(id: "t", hz: m.hz, mode: m.mode, name: m.name, band: "", category: m.category, snr: 10, firstSeen: Date(), lastSeen: Date()))
            if m.isData { XCTAssertFalse([HowItWorks.narrow, .airband, .sideband, .morse].contains(h), m.name) }
            XCTAssertLessThan(h.kind.count, 60, "has to fit on one line: \(h.kind)")
        }
    }
    func testTheReceiversOwnToneIsExplained() {
        var s = Signal(id: "t", hz: 432e6, mode: .cw, name: "", band: "", category: .other, snr: 26, firstSeen: Date(), lastSeen: Date())
        XCTAssertEqual(HowItWorks.of(s).name, HowItWorks.morse.name)
        s.own = true; XCTAssertEqual(HowItWorks.of(s), .ownTone)
        s.loop = .init(recorded: Date(), seconds: 13); XCTAssertFalse(s.hasContent, "a recorded tone is still nothing to hear")
    }
    func testBeaconsCanBeTunedTo() {
        func b(_ id: String, _ kind: Beacon.Kind, _ hz: Double? = nil) -> Beacon { Beacon(id: id, kind: kind, place: "", latitude: 0, longitude: 0, hz: hz) }
        XCTAssertEqual(b("RWM", .time).place { $0 > 5e6 }, 9_996_000)
        XCTAssertEqual(b("RWM", .time, 4_996_010).place { $0 > 5e6 }, 4_996_010)
        XCTAssertNil(b("DCF77", .time).place { $0 > 500_000 })
        XCTAssertEqual(b("OH2B", .project).place { $0 < 14.5e6 }, 14.1e6)
        XCTAssertNil(b("XXX", .aircraft).place { _ in true })
        XCTAssertEqual(b("XXX", .aircraft).mode, .am); XCTAssertEqual(b("RWM", .time).mode, .cw)
    }
    func testWhatWasReceivedCountsMoreThanWhatUsuallyIsThere() {
        let s = Signal(id: "t", hz: 145.5e6, mode: .nfm, name: "", band: "", category: .ham, snr: 10, firstSeen: Date(), lastSeen: Date())
        XCTAssertEqual(HowItWorks.of(s, read: nil, guidance: nil, picture: nil), .narrow)
        func picture(_ mode: String) -> Picture { Picture(id: UUID(), mode: mode, width: 1, height: 1, rgb: [0, 0, 0], progress: 1) }
        XCTAssertEqual(HowItWorks.of(s, read: nil, guidance: nil, picture: picture("Robot 36")), .sstv)
        XCTAssertEqual(HowItWorks.of(s, read: nil, guidance: nil, picture: picture(Fax.mode)), .weatherMap)
        XCTAssertEqual(HowItWorks.of(s, read: nil, guidance: nil, picture: picture(Hell.mode)), .hell)
        XCTAssertEqual(HowItWorks.of(s, read: .aprs, guidance: nil, picture: nil), .packet)
        XCTAssertEqual(HowItWorks.of(s, read: nil, guidance: .landing(0, tones: .zero), picture: nil), .landing)
    }
    func testDirectionsHaveNames() {
        XCTAssertEqual([0.0, 22, 23, 170, 337, 338, 359.9].map(Compass.name), ["north", "north", "north-east", "south", "north-west", "north", "north"])
    }
}
