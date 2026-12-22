import XCTest

/// What is drawn has to be what was sent, so these read the bits once more from the drawing alone.
final class TelegramTests: XCTestCase {
    private func whole(_ t: Telegram, _ name: String) {
        XCTAssertEqual(t.parts.first?.bits.lowerBound, 0, name)
        for (a, b) in zip(t.parts, t.parts.dropFirst()) { XCTAssertEqual(a.bits.upperBound, b.bits.lowerBound, name) }
        XCTAssertEqual(t.parts.last?.bits.upperBound, t.bits.count, name)
        XCTAssertEqual(t.edges.count, t.bits.count + 1, name)
        XCTAssertTrue(zip(t.edges, t.edges.dropFirst()).allSatisfy { $0 < $1 }, name)
        XCTAssertLessThan(t.start, t.edges[0], "\(name): the beginning is shown as well")
        XCTAssertNotNil(t.opening, name)
    }
    /// Of one bit, how long it was bright, in seconds.
    private func bright(_ t: Telegram, _ k: Int) -> Double { stride(from: t.edges[k], to: t.edges[k + 1], by: 1e-5).reduce(0) { $0 + (t.height(at: $1) > 0.5 ? 1e-5 : 0) } }

    func testThermometersAreDrawnAsTheyWereSent() throws {
        let sent: [(String, Int, String, Int, [Pulse])] = [
            ("Nexus", 142, "Temperature", 213, Sensors.nexus(id: 142, channel: 2, temperature: 21.3, humidity: 46)),
            ("Rubicson", 99, "Temperature", 4_096 - 74, Sensors.rubicson(id: 99, channel: 1, temperature: -7.4)),
            ("Prologue", 57, "Humidity", 88, Sensors.prologue(id: 57, channel: 3, temperature: -0.4, humidity: 88)),
            ("GT-WT-02", 77, "Humidity", 61, Sensors.gtwt02(id: 77, channel: 2, temperature: -12.6, humidity: 61)),
            ("inFactory", 121, "Humidity", 0x52, Sensors.infactory(id: 121, channel: 1, temperature: 18.5, humidity: 52)),
            ("LaCrosse", 201, "Temperature", 568, Sensors.lacrosse(id: 201, channel: 1, temperature: 6.8, humidity: 71)),
            ("Bresser", 33, "Humidity", 80, Sensors.bresser(id: 33, channel: 2, temperature: -3, humidity: 80)),
        ]
        for snr: Float in [40, 16] {
            for (name, id, part, number, pulses) in sent {
                let t = try XCTUnwrap(CoreTests.catching(pulses, snr: snr).first.flatMap(Sensors.telegram), name)
                whole(t, name)
                XCTAssertEqual(t.parts.first { $0.name == "Number" }.map(t.number), id, name)
                XCTAssertEqual(t.parts.first { $0.name == part }.map(t.number), number, name)
                XCTAssertGreaterThan(t.times, 1, name)
                let seen: [UInt8] = t.bits.indices.map { k in
                    let on = bright(t, k), off = t.edges[k + 1] - t.edges[k] - on
                    switch t.code {
                    case .pauses(let zero, let one): return off > (zero + one) / 2 ? 1 : 0
                    case .flashes(let zero, let one): return on > (zero + one) / 2 ? 1 : 0
                    case .jumps: return 9
                    }
                }
                XCTAssertEqual(seen, t.bits, "\(name), \(snr) dB")
            }
        }
    }

    /// What the app reads has to be right each time. Reading the drawing at two points of each bit, as here, is cruder: with
    /// this much noise it gets a bit wrong in about one message of a hundred, so a few of the 20 may differ.
    func testTyresAreDrawnAsTheyWereSent() throws {
        let id: UInt32 = 0xDE30_1357, sent = TyreCatcher.send(id: id, pressure: 2.3, temperature: -4)
        for noise: Float in [0.05, 0.6] {
            var different = 0
            for _ in 0..<20 {
                let quiet = IQ(re: (0..<900).map { _ in .random(in: -noise...noise) }, im: (0..<900).map { _ in .random(in: -noise...noise) })
                let z = IQ(re: quiet.re + sent.re.map { $0 + .random(in: -noise...noise) } + quiet.im, im: quiet.im + sent.im.map { $0 + .random(in: -noise...noise) } + quiet.re)
                let t = try XCTUnwrap(TyreCatcher.find(z)).telegram
                whole(t, "tyre")
                XCTAssertEqual(t.digits(t.parts[0]).map(\.digit).joined(), "DE301357")
                XCTAssertEqual(t.number(t.parts[0]), Int(id))
                let again = t.parts.firstIndex { $0.name == "Pressure again" }!, pressure = t.parts.first { $0.name == "Pressure" }!
                XCTAssertEqual(t.number(pressure) + t.number(t.parts[again]), 255)
                var before = true, jumps = true       // the pattern at the beginning ends high, and every bit begins with a jump
                let seen: [UInt8] = t.bits.indices.map { k in
                    let long = t.edges[k + 1] - t.edges[k], a = t.height(at: t.edges[k] + long * 0.25) > 0.5, b = t.height(at: t.edges[k] + long * 0.75) > 0.5
                    if a == before { jumps = false }
                    before = b
                    return a == b ? 1 : 0
                }
                if !jumps || seen != t.bits { different += 1 }
                guard case .jumps(let apart) = t.code else { return XCTFail("code") }
                XCTAssertEqual(apart, 46_000, accuracy: 3_000)
            }
            XCTAssertLessThanOrEqual(different, 3, "of 20 drawings, with noise \(noise)")
        }
    }

    func testLinesBreakBetweenParts() throws {
        let t = try XCTUnwrap(TyreCatcher.find(IQ(re: [Float](repeating: 0.001, count: 300), im: [Float](repeating: 0.001, count: 300)) + TyreCatcher.send(id: 0xDE30_1357, pressure: 2.3, temperature: 12) + IQ(re: [Float](repeating: 0.001, count: 300), im: [Float](repeating: 0.001, count: 300)))).telegram
        for bits in [34.0, 40, 45, 60, 100] {
            let long = bits * 1e-4, lines = t.lines(longest: long)
            XCTAssertEqual(lines.flatMap { Array($0) }, Array(t.bits.indices))
            for l in lines { XCTAssertTrue(t.parts.contains { $0.bits.lowerBound == l.lowerBound }) }
            if bits >= 40 { for l in lines { XCTAssertLessThanOrEqual(t.edges[l.upperBound] - (l.lowerBound == 0 ? t.start : t.edges[l.lowerBound]), long * 1.001) } }
        }
        XCTAssertEqual(t.lines(longest: 1).count, 1)
    }

    func testItCanBeHeard() throws {
        let t = try XCTUnwrap(CoreTests.catching(Sensors.nexus(id: 142, channel: 2, temperature: 21.3, humidity: 46), snr: 30).first.flatMap(Sensors.telegram))
        let x = t.slowly(), seconds = Double(x.count) / 24_000
        XCTAssertEqual(seconds, (t.edges.last! - t.start) * t.slowness, accuracy: 0.01)
        XCTAssertTrue((5...15).contains(seconds), "\(seconds) s")
        XCTAssertTrue((x + t.really()).allSatisfy { $0.isFinite && abs($0) <= 1 })
        // It sounds during each flash and is quiet in the pause after it.
        for k in t.bits.indices {
            func loud(_ from: Double, _ to: Double) -> Float { let a = Int((from - t.start) * t.slowness * 24_000), b = Int((to - t.start) * t.slowness * 24_000); return x[a..<b].map(abs).max()! }
            XCTAssertGreaterThan(loud(t.edges[k] + 1e-4, t.edges[k] + 4e-4), 0.3)
            XCTAssertLessThan(loud(t.edges[k] + 7e-4, t.edges[k + 1] - 1e-4), 0.1)
        }
        XCTAssertNil(t.bit(at: t.start)); XCTAssertEqual(t.bit(at: t.edges[5] + 1e-6), 5); XCTAssertNil(t.bit(at: t.edges.last!))
    }
}

private func + (a: IQ, b: IQ) -> IQ { IQ(re: a.re + b.re, im: a.im + b.im) }
