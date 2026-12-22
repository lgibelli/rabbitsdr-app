import XCTest

final class FaxTests: XCTestCase {
    /// Tests with the demo leave this on.
    override func setUp() { WeatherMaps.isDemo = false }

    /// A made-up map: a frame, a slanted line, a round one and a block.
    private let width = 1_809
    private func map(_ x: Int, _ y: Int) -> Double {
        if x < 68 { return 1 }
        if x < 76 || x >= 1_802 { return 0 }
        if abs(x - 200 - 3 * y) < 6 { return 0 }
        let d = hypot(Double(x - 1_100), Double(y - 110) * 3)
        if abs(d - 260) < 7 { return 0 }
        return (1_400..<1_600).contains(x) && (60..<140).contains(y) ? 0.5 : 1
    }
    /// How many previews come depends on how fast the Mac draws them, because one is skipped while the last is still
    /// being drawn. Late ones are those that came after a finished map.
    private func receive(_ x: [Float], joins: Bool = true) -> (maps: [Picture], previews: Int, late: Int) {
        var maps: [Picture] = [], previews = 0, late = 0
        let lock = NSLock(), fax = Fax(joins: joins, title: { _ in "A test" }) { d in
            if case .picture(let p) = d { lock.withLock { if p.progress == 1 { maps.append(p) } else { previews += 1; if !maps.isEmpty { late += 1 } } } }
        }
        for i in stride(from: 0, to: x.count, by: 480) { fax.feed(Array(x[i..<min(x.count, i + 480)]), at: Date()) }
        fax.finish()
        return lock.withLock { (maps, previews, late) }
    }
    private func noisy(_ x: [Float], _ level: Float) -> [Float] {
        var random = SystemRandomNumberGenerator()
        return x.map { $0 + level * Float((-2 * log(Double.random(in: 1e-12..<1, using: &random))).squareRoot() * cos(Double.random(in: 0..<2 * .pi, using: &random))) }
    }
    /// The share of points that are as they were drawn. The picture begins in the middle of the margin.
    private func right(_ p: Picture, from: Int = 0) -> Double {
        var best = 0.0
        for dx in -44 ... -24 {
            var ok = 0, all = 0
            for y in stride(from: 5, to: p.height - 5, by: 7) { for x in stride(from: 90, to: width - 10, by: 5) where map(x, y + from) != 0.5 {
                all += 1
                if (Double(p.rgb[(y * p.width + x + dx) * 3]) > 127) == (map(x, y + from) > 0.5) { ok += 1 }
            } }
            best = max(best, Double(ok) / Double(all))
        }
        return best
    }

    func testAMapIsDrawn() throws {
        let sound = Fax.sound(lines: 200, pixel: map)
        let (maps, previews, late) = receive([Float](repeating: 0, count: 48_000) + noisy(sound, 0.3))
        XCTAssertEqual(maps.count, 1); XCTAssertGreaterThan(previews, 0); XCTAssertEqual(late, 0)
        let p = try XCTUnwrap(maps.first)
        XCTAssertEqual(p.width, width); XCTAssertEqual(p.height, 200, accuracy: 2); XCTAssertEqual(p.note, "A test")
        XCTAssertGreaterThan(right(p), 0.96)
        // Grey stays grey. A single pixel goes up and down with the noise, which is new on every run, so the middle of the grey box is averaged.
        let grey = (90...110).flatMap { y in (1_456...1_476).map { x in Double(p.rgb[(y * width + x) * 3]) } }
        XCTAssertEqual(grey.reduce(0, +) / Double(grey.count), 127, accuracy: 30)
    }
    /// Receivers are rarely tuned exactly, and old recordings run at the wrong speed.
    func testATiltedClockAndAWrongPitchDoNoHarm() throws {
        let sound = Fax.sound(lines: 160, swing: 170, pixel: map)
        // Played 0.18 % too fast, as one real recording was.
        let fast = (0..<Int(Double(sound.count) / 1.0018) - 2).map { i -> Float in let t = Double(i) * 1.0018, k = Int(t), f = Float(t - Double(k)); return sound[k] * (1 - f) + sound[k + 1] * f }
        let p = try XCTUnwrap(receive(fast).maps.first)
        XCTAssertEqual(p.height, 160, accuracy: 2)
        XCTAssertGreaterThan(right(p), 0.95)
    }
    func testAMapIsJoinedHalfway() throws {
        let sound = noisy(Fax.sound(lines: 220, pixel: map), 0.2), late = Array(sound[(48_000 * 43)...])       // twenty lines into the map
        XCTAssertTrue(receive(late, joins: false).maps.isEmpty)
        let p = try XCTUnwrap(receive(late).maps.first)
        XCTAssertGreaterThan(p.height, 170); XCTAssertEqual(p.note, "A test, without its beginning")
        // The first line drawn is one of those still in memory when the map was noticed.
        XCTAssertGreaterThan((18...44).map { right(p, from: $0) }.max()!, 0.93)
    }
    func testOtherSoundsAreNoMap() {
        let n = 48_000 * 60
        func silent(_ x: [Float], _ what: String) { let r = receive(x); XCTAssertTrue(r.maps.isEmpty, what); XCTAssertEqual(r.previews, 0, what) }
        silent(noisy([Float](repeating: 0, count: n), 0.3), "noise")
        silent((0..<n).map { Float(sin(2 * .pi * 1_900 * Double($0) / 48_000)) }, "a tone")
        // A clock that ticks every half second
        silent(noisy((0..<n).map { $0 % 24_000 < 2_400 ? Float(sin(2 * .pi * 1_000 * Double($0) / 48_000)) : 0 }, 0.05), "ticks")
        // Teletype, 50 steps a second
        let text = Teletype.sending("RYRYRYRY THE QUICK BROWN FOX JUMPS OVER THE LAZY DOG 0123456789\n", as: .weather)
        var phase = 0.0
        silent(noisy((0..<n).map { i in phase += 2 * .pi * (1_900 + (text[i / 480 % text.count] ? 225 : -225)) / 48_000; return Float(sin(phase)) }, 0.1), "teletype")
    }

    /// Noise as it comes through a channel for voices, as strong as a tone of the strength 1.
    private func voiceNoise(_ seconds: Double) -> [Float] {
        let n = Int(seconds * 48_000), taps = lowpass(cutoff: 1_300, rate: 48_000, taps: 257), still = [Float](repeating: 0, count: n), re = FIR(taps)(noisy(still, 1)), im = FIR(taps)(noisy(still, 1))
        let x = (0..<n).map { i -> Float in let a = 2 * .pi * (1_500 * Double(i) / 48_000).truncatingRemainder(dividingBy: 1); return re[i] * Float(cos(a)) - im[i] * Float(sin(a)) }
        let level = (0.5 * Float(n) / x.reduce(0) { $0 + $1 * $1 }).squareRoot()
        return x.map { $0 * level }
    }
    /// The waves or the sender have gone: after half a minute of nothing but noise the map is over, and that noise isn't part of it. The
    /// German maps swing by 425 Hz to each side. A weak map goes on.
    func testAMapEndsWhereOnlyNoiseFollows() throws {
        let noise = voiceNoise(103)
        for swing in [425.0, 400] {
            let sound = Array(Fax.sound(lines: 160, swing: swing, pixel: map).prefix(48_000 * 103))        // 140 lines
            var maps: [Picture] = []; let lock = NSLock(), fax = Fax(joins: false) { d in if case .picture(let p) = d, p.progress == 1 { lock.withLock { maps.append(p) } } }
            let x = sound + noise.prefix(45 * 48_000)
            for i in stride(from: 0, to: x.count - 479, by: 480) { fax.feed(Array(x[i..<(i + 480)]), at: Date()) }
            XCTAssertEqual(fax.state.step, .waiting, "\(swing) Hz"); let p = try XCTUnwrap(lock.withLock { maps.first }, "\(swing) Hz")
            XCTAssertEqual(p.height, 140, accuracy: 3, "\(swing) Hz"); XCTAssertGreaterThan(right(p), 0.96, "\(swing) Hz")
            let weak = Fax(joins: false) { _ in }
            for i in stride(from: 0, to: sound.count - 479, by: 480) { weak.feed((i..<(i + 480)).map { sound[$0] + ($0 < 48_000 * 34 ? 0 : 1.4 * noise[$0]) }, at: Date()) }       // 3 dB more noise than map
            XCTAssertEqual(weak.state.step, .drawing, "\(swing) Hz, weak")
        }
    }
    /// Seven pulses, one a second, without the tone that begins a map: whoever waits for the map must not wait for ever.
    func testAFewPulsesAreNoBeginning() {
        var phase = 0.0; let pulses = (0..<Int(7.2 * 48_000)).map { i -> Float in phase += 2 * .pi * ((Double(i) / 48_000 + 0.3).truncatingRemainder(dividingBy: 1) < 0.05 ? 2_300 : 1_500) / 48_000; return Float(sin(phase)) }
        var steps: [Fax.State.Step] = []; let x = pulses + voiceNoise(20), fax = Fax(joins: false) { _ in }
        for i in stride(from: 0, to: x.count - 479, by: 480) { fax.feed(Array(x[i..<(i + 480)]), at: Date()); if fax.state.step != steps.last { steps.append(fax.state.step) } }
        XCTAssertEqual(steps, [.waiting, .beginning, .waiting])
    }

    // MARK: Timetable

    private func utc(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date { DateComponents(calendar: .init(identifier: .gregorian), timeZone: .gmt, year: 2026, month: 12, day: 14, hour: hour, minute: minute, second: second).date! }

    func testTheTimetableNamesTheMap() throws {
        XCTAssertEqual(WeatherMaps.title(utc(10, 50, 40)), "Weather at 06:00 UTC, North Atlantic and Europe")
        XCTAssertEqual(WeatherMaps.title(utc(5, 24, 40)), "Where highs and lows are moving", "the one before is over")
        XCTAssertNil(WeatherMaps.title(utc(2, 0)))
        let table = try XCTUnwrap(WeatherMaps.timetable)
        XCTAssertEqual(table.slots.count, 48)
        XCTAssertEqual(table.next(after: utc(5, 0))?.starts, utc(5, 12)); XCTAssertEqual(table.next(after: utc(23, 0))?.starts, utc(28, 30))
        for s in table.slots { XCTAssertEqual(s.mode, .usb); XCTAssertEqual(s.khz.map { $0 * 1e3 }, WeatherMaps.places) }
        for (a, b) in zip(table.slots, table.slots.dropFirst()) { XCTAssertLessThanOrEqual(a.to, b.from, b.what) }
    }
    func testOnlyTheMainMapsAreDue() {
        XCTAssertNil(WeatherMaps.due(utc(10, 48)))
        XCTAssertEqual(WeatherMaps.due(utc(10, 49))?.begins, utc(10, 50)); XCTAssertEqual(WeatherMaps.due(utc(11, 0))?.ends, utc(11, 9))
        XCTAssertNil(WeatherMaps.due(utc(11, 2)), "too late"); XCTAssertNil(WeatherMaps.due(utc(18, 1)))
        XCTAssertEqual(WeatherMaps.due(utc(12, 36))?.title, WeatherMaps.due(utc(10, 50))?.title, "a repeat")
        XCTAssertEqual(WeatherMaps.mainTimes.count, 4)
    }
    func testMapsHaveTheirOwnPlace() throws {
        for hz in WeatherMaps.places {
            let mark = try XCTUnwrap(BandPlan.landmark(near: hz))
            XCTAssertTrue(mark.isMap); XCTAssertEqual(mark.category, .image)
            let s = Signal(id: "x", hz: hz, mode: .usb, name: mark.name, band: "", category: mark.category, snr: 20, firstSeen: Date(), lastSeen: Date())
            XCTAssertTrue(Decoders.suitable(for: s) { _ in }.first is Fax); XCTAssertTrue(s.isOnlyText)
            XCTAssertEqual(HowItWorks.of(s).name, HowItWorks.weatherMap.name)
        }
    }
    /// The demo sends its map twice as fast.
    func testTheDemoSendsAMap() throws {
        let map = DemoMap()
        var x: [Float] = [], phase = 0.0
        while let v = map.level(at: Double(x.count) / 48_000) { phase += 2 * .pi * (1_900 + 425 * (2 * v - 1)) / 48_000; x.append(Float(sin(phase))) }
        XCTAssertEqual(Double(x.count) / 48_000, map.seconds, accuracy: 0.01)
        let p = try XCTUnwrap(receive(x).maps.first)
        XCTAssertEqual(p.height, DemoMap.height, accuracy: 2)
        let slot = DemoData.mapSlot(at: Date(timeIntervalSince1970: 480_000 - 30))
        XCTAssertEqual(slot?.begins, Date(timeIntervalSince1970: 480_000)); XCTAssertNil(DemoData.mapSlot(at: Date(timeIntervalSince1970: 480_100)))
    }

    // MARK: The receiver goes there

    /// The same map on two of the three frequencies, stronger on the second.
    private final class Transmitters: RadioSource {
        let title = "Test", coverage = [9_000.0...31e6]
        let level: (Double) -> Double?
        private(set) var tuned: [Double] = []
        private var centre = 0.0, sent = 0, phase = 0.0
        init(_ level: @escaping (Double) -> Double?) { self.level = level }
        func tune(_ hz: Double) { centre = hz; tuned.append(hz) }
        func close() {}
        func tuneToSensors(converted: Double?) -> Bool { false }
        func read() -> IQ? {
            var x = IQ(re: (0..<Rate.block).map { _ in Float.random(in: -0.001...0.001) }, im: (0..<Rate.block).map { _ in Float.random(in: -0.001...0.001) })
            let strength: Float = abs(centre - 3.8531e6) < 200_000 ? 0.0005 : abs(centre - 7.8781e6) < 200_000 ? 0.003 : 0
            let dial = centre < 5e6 ? 3.8531e6 : 7.8781e6
            for i in 0..<Rate.block {
                defer { sent += 1 }
                guard strength > 0, let v = level(Double(sent) / Rate.radio) else { continue }
                phase += 2 * .pi * (dial + 1_900 + 425 * (2 * v - 1) - centre) / Rate.radio
                x.re[i] += strength * Float(cos(phase)); x.im[i] += strength * Float(sin(phase))
            }
            phase.formTruncatingRemainder(dividingBy: 2 * .pi)
            return x
        }
    }
    func testTheReceiverGetsTheMapWhenItIsDue() throws {
        let lock = NSLock(), folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var maps: [(hz: Double, map: Picture)] = [], asked = 0
        // It begins again and again, but is wanted only once.
        let each = 5 + 28 + 70.0 + 9 + 3
        let radio = Transmitters { [self] t in Fax.level(at: t.truncatingRemainder(dividingBy: each), lines: 140, width: width, each: 0.5, pixel: map) }
        let scanner = Scanner(source: radio, loops: LoopStore(folder: folder), plan: { var p = ChatterPlan(); p.isOn = false; return p }(), skipFirstSweep: true, callbacks: .init(decoded: { s, d in
            if case .picture(let p) = d, p.progress == 1 { lock.withLock { maps.append((s.hz, p)) } }
        }))
        let began = Date()
        scanner.findMap = { _ in lock.withLock { asked += 1 }; return .init(title: "A map", begins: began, ends: began.addingTimeInterval(80)) }
        scanner.share([.pictures])          // nothing else to do
        scanner.start(); defer { scanner.stop() }
        // Opening another page in the middle of it does no harm.
        Thread.sleep(forTimeInterval: 1); scanner.share([.pictures, .sensors])
        let end = Date(timeIntervalSinceNow: 150)       // about 15 s on an idle Mac, 80 on a busy one; the visit ends 140 s after the slot began
        while Date() < end, lock.withLock({ maps.isEmpty }) { Thread.sleep(forTimeInterval: 0.1) }
        let first = try XCTUnwrap(lock.withLock { maps.first })
        XCTAssertEqual(first.hz, 7_878_100); XCTAssertEqual(first.map.height, 140, accuracy: 3); XCTAssertGreaterThan(right(first.map), 0.9)
        Thread.sleep(forTimeInterval: 7)
        lock.withLock { XCTAssertEqual(maps.count, 1, "the same map isn't fetched again"); XCTAssertGreaterThan(asked, 1) }
    }
}
