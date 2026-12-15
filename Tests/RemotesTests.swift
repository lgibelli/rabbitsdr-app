import XCTest

/// All codes here are invented.
final class RemotesTests: XCTestCase {
    private let code: [UInt8] = [1, 0, 0, 1, 1, 1, 0, 1, 0, 0, 1, 0, 1, 1, 0, 0, 0, 1, 1, 0, 0, 1, 0, 1]

    func testAFixedCodeIsRecognisedWithoutKeepingIt() throws {
        for snr: Float in [40, 14] {
            let got = CoreTests.catching(Remotes.sendFixed(code), snr: snr)
            XCTAssertEqual(got.count, 1, "\(snr) dB")
            let b = try XCTUnwrap(got.first)
            XCTAssertNil(Sensors.read(b))
            let p = try XCTUnwrap(Remotes.recognise(b), "\(snr) dB")
            XCTAssertEqual(p.kind, .fixed)
            XCTAssertEqual(p.bits, 24)
            XCTAssertFalse(String(describing: p).contains(code.map(String.init).joined()))
        }
    }

    /// A slow remote pauses longer between copies than a thermometer between messages, so each copy is a burst.
    func testASlowRemoteIsKnownByItsSecondCopy() throws {
        let got = CoreTests.catching(Remotes.sendFixed(code, t: 420, times: 4), snr: 20)
        XCTAssertGreaterThanOrEqual(got.count, 3)
        let presses = got.compactMap(Remotes.recognise)
        XCTAssertEqual(presses.count, got.count)
        XCTAssertEqual(Set(presses.map(\.print)).count, 1)
        var log = RemoteLog()
        let start = Date()
        func burst(_ s: Double, centre: Double = GadgetBand.mhz315.rawValue) -> Burst { Burst(pulses: [], time: start + s, snr: 20, offset: 0, centre: centre) }
        XCTAssertNil(log.add(presses[0], burst(0)))
        XCTAssertEqual(log.add(presses[1], burst(0.06))?.name, "Remote A")
        XCTAssertEqual(log.add(presses[2], burst(0.12))?.presses, 1)
        XCTAssertEqual(log.add(presses[0], burst(30))?.presses, 2)
        // The same code at another frequency is another remote, and a lone copy of it isn't one yet.
        XCTAssertNil(log.add(presses[0], burst(31, centre: GadgetBand.mhz433.rawValue)))
        XCTAssertEqual(log.all.count, 1)
    }

    func testManyRemotesNeitherRunOutOfNamesNorFillTheMemory() {
        XCTAssertEqual([0, 25, 26, 27, 701, 702].map(Remote.letter), ["A", "Z", "AA", "AB", "ZZ", "AAA"])
        var log = RemoteLog()
        let start = Date()
        for k in 0..<2_000 {
            let p = Press(kind: .fixed, bits: 24, chip: "", print: k, copies: 3)
            XCTAssertNotNil(log.add(p, Burst(pulses: [], time: start + Double(k), snr: 20, offset: 0)))
        }
        XCTAssertEqual(log.all.count, RemoteLog.most)
        XCTAssertEqual(log.all.last?.name, "Remote " + Remote.letter(1_999))
        XCTAssertEqual(log.all.first?.name, "Remote " + Remote.letter(2_000 - RemoteLog.most))
    }

    func testTheButtonsOfOneRemoteAreOneRemote() throws {
        func print(_ c: [UInt8]) throws -> Int { try XCTUnwrap(Remotes.recognise(Burst(pulses: Remotes.sendFixed(c), time: Date(), snr: 30, offset: 0))).print }
        var other = code; other[23] ^= 1
        XCTAssertEqual(try print(code), try print(other))
        var stranger = code; stranger[3] ^= 1
        XCTAssertNotEqual(try print(code), try print(stranger))
    }

    func testARollingCodeIsKnownByItsRemoteNotItsCode() throws {
        for snr: Float in [40, 14] {
            func press(_ hopping: UInt32, _ serial: UInt32) throws -> Press {
                let got = CoreTests.catching(Remotes.sendKeeLoq(hopping: hopping, serial: serial, button: 1), snr: snr)
                return try XCTUnwrap(got.first.flatMap(Remotes.recognise), "\(snr) dB")
            }
            let a = try press(0x1234_5678, 0x0BADCAF), b = try press(0x9ABC_DEF0, 0x0BADCAF), c = try press(0x1234_5678, 0x0C0FFEE)
            XCTAssertEqual(a.kind, .rolling)
            XCTAssertEqual(a.chip, "KeeLoq")
            XCTAssertEqual(a.print, b.print)
            XCTAssertNotEqual(a.print, c.print)
        }
    }

    func testThermometersArentRemotes() {
        let sent = [Sensors.nexus(id: 142, channel: 2, temperature: 21.3, humidity: 46), Sensors.rubicson(id: 99, channel: 1, temperature: -7.4),
                    Sensors.prologue(id: 57, channel: 3, temperature: -0.4, humidity: 88), Sensors.gtwt02(id: 77, channel: 2, temperature: -12.6, humidity: 61),
                    Sensors.infactory(id: 121, channel: 1, temperature: 18.5, humidity: 52), Sensors.lacrosse(id: 201, channel: 1, temperature: 6.8, humidity: 71),
                    Sensors.bresser(id: 33, channel: 2, temperature: -3.0, humidity: 80)]
        for (k, p) in sent.enumerated() { XCTAssertNil(Remotes.recognise(Burst(pulses: p, time: Date(), snr: 30, offset: 0)), "\(k)") }
        let spikes = (0..<40).map { _ in Pulse(on: 45, off: 800) }
        XCTAssertNil(Remotes.recognise(Burst(pulses: spikes, time: Date(), snr: 7, offset: 0)))
    }

    func testTheDemoHasARemoteOnEachBand() {
        var heard: [GadgetBand: Press.Kind] = [:]
        for band in GadgetBand.allCases {
            let radio = DemoSource(realtime: false), catcher = PulseCatcher(centre: band.rawValue)
            XCTAssertTrue(radio.tuneToGadgets(band))
            for _ in 0..<1_500 {
                for b in catcher.process(radio.read()!) where Sensors.read(b) == nil {
                    XCTAssertEqual(b.centre, band.rawValue)
                    if let p = Remotes.recognise(b) { heard[band] = p.kind }
                }
            }
        }
        XCTAssertEqual(heard, [.mhz433: .fixed, .mhz868: .rolling, .mhz315: .fixed])
    }

    func testTheDiarySaysWhatKindOfRemoteButNotItsCode() throws {
        var d = Diary()
        let p = try XCTUnwrap(Remotes.recognise(Burst(pulses: Remotes.sendFixed(code), time: Date(), snr: 30, offset: 0)))
        let now = Date()
        d.pressed("Remote A", p, hz: 433.92e6, snr: 20, at: now)
        d.pressed("Remote A", p, hz: 433.92e6, snr: 20, at: now + 60)
        XCTAssertEqual(d.entries.count, 1)
        let e = try XCTUnwrap(d.entries.first)
        XCTAssertEqual(e.kind, .remote)
        XCTAssertTrue(e.details?.contains("never changes") == true)
        XCTAssertNil((e.text + (e.details ?? "")).range(of: "[01]{8,}", options: .regularExpression))
    }
}
