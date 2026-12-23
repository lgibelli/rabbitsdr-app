import XCTest

/// Reads made-up transmissions of every digital kind, with noise added.
final class DecoderTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {      // SplitMix64
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
    /// The same noise on every run, so that a test passes always or never, and not now and then by chance.
    private var dice = Dice(seed: 1)
    override func setUp() { dice = Dice(seed: 1) }
    private func gauss() -> Float { (-2 * log(Float.random(in: 1e-9...1, using: &dice))).squareRoot() * cos(2 * .pi * Float.random(in: 0...1, using: &dice)) }

    // MARK: FT8 and FT4

    func testFT8AndFT4AreRead() {
        for four in [false, true] {
            // −12 dB in the usual 2.5 kHz; noise over the 4 kHz that this sample rate holds.
            let sent = ["CQ Q1ABC JJ00": 700.0, "Q1ABC Q2XYZ -07": 1_300, "Q2XYZ Q1ABC RR73": 2_100], snr: Float = four ? -8 : -12
            let sigma = (0.5 / pow(10, snr / 10) * 4_000 / 2_500).squareRoot()
            var x = (0..<Int(FT8.rate * (four ? 7.5 : 15))).map { _ in sigma * gauss() }
            for (text, hz) in sent { for (i, v) in FT8.sound(text, hz: hz, four: four).enumerated() { x[i + Int(0.5 * FT8.rate)] += v } }
            let heard = FT8.decode(x, four: four)
            XCTAssertEqual(Set(heard.map(\.text)), Set(sent.keys))
            for h in heard { XCTAssertEqual(h.hz, sent[h.text] ?? 0, accuracy: four ? 11 : 4); XCTAssertEqual(h.snr, snr, accuracy: 4) }
        }
    }
    /// Clocks are off, and the receiver itself takes a moment. FT4 was read only up to 0.4 s late.
    func testFT4IsReadWithAClockThatIsOff() {
        for off in [-0.9, -0.3, 0.3, 0.6, 1.2, 1.7] {
            var x = (0..<Int(FT8.rate * 7.5)).map { _ in 0.5 * gauss() }
            for (i, v) in FT8.sound("CQ Q1ABC JJ00", hz: 1_200, four: true).enumerated() where x.indices.contains(i + Int((0.5 + off) * FT8.rate)) { x[i + Int((0.5 + off) * FT8.rate)] += v }
            let heard = FT8.decode(x, four: true); XCTAssertEqual(heard.map(\.text), ["CQ Q1ABC JJ00"], "\(off) s"); XCTAssertEqual(heard.first?.hz ?? 0, 1_200, accuracy: 11, "\(off) s")
        }
    }
    private static var hashes: [String: UInt32] = [:]
    /// A long call leaves room for only 12 bits that stand for the other one, and among some hundred calls two have the same. It's the one heard last.
    func testAShortHashStandsForTheCallHeardLast() {
        var spy = ftx_callsign_hash_interface_t(lookup_hash: { _, _, _ in false }, save_hash: { name, hash in DecoderTests.hashes[String(cString: name!)] = hash }), same: [UInt32: [String]] = [:]
        for n in 0..<10 { for a in "ABCDEFGH" { for b in "ABCDEFGHIJKLM" {
            let call = "Q\(n)\(a)\(b)"; var m = ftx_message_t(); XCTAssertEqual(ftx_message_encode(&m, &spy, "CQ \(call) JJ00"), FTX_MESSAGE_RC_OK); same[Self.hashes[call]! >> 10, default: []].append(call)
        } } }
        let pairs = same.values.filter { $0.count > 1 }.map { $0.sorted() }.sorted { $0[0] < $1[0] }.prefix(10); XCTAssertEqual(pairs.count, 10)
        var x = [Float](repeating: 0, count: Int(FT8.rate * 15)), wanted: Set<String> = []
        for (k, pair) in pairs.enumerated() {
            for call in pair { _ = FT8.sound("CQ \(call) JJ00", hz: 1_000) }         // this is how the app gets to know them
            var m = ftx_message_t(), tones = [UInt8](repeating: 0, count: Int(FT8_NN)), phase = 0.0; XCTAssertEqual(ftx_message_encode_nonstd(&m, &spy, pair.last!, "Q9/Q\(k)TEST", "RR73"), FTX_MESSAGE_RC_OK)
            withUnsafeBytes(of: m.payload) { ft8_encode($0.bindMemory(to: UInt8.self).baseAddress, &tones) }
            for i in 0..<(tones.count * 1_280) { phase += 2 * .pi * (400 + 220 * Double(k) + 6.25 * Double(tones[i / 1_280])) / FT8.rate; x[4_000 + i] += Float(sin(phase)) }
            wanted.insert("<\(pair.last!)> Q9/Q\(k)TEST RR73")
        }
        XCTAssertEqual(Set(FT8.decode(x.map { $0 + 0.1 * gauss() }).map(\.text)), wanted)
    }
    func testFT8FindsNothingInNoise() { XCTAssertTrue(FT8.decode((0..<120_000).map { _ in gauss() }).isEmpty) }

    // MARK: Packet radio and aircraft messages

    private func blocks(_ x: [Float], noise: Float, _ use: ([Float]) -> Void) {
        let y = [Float](repeating: 0, count: 4_800) + x + [Float](repeating: 0, count: 9_600)
        for i in stride(from: 0, to: y.count - 479, by: 480) { use(y[i..<(i + 480)].map { $0 + noise * gauss() }) }
    }

    func testPacketsAreRead() {
        var got: [Message] = []
        let p = Packet(hz: 144_800_000) { if case .message(let m) = $0 { got.append(m) } }
        blocks(Packet.sound(Packet.frame(from: "Q1ABC-9", to: "APRS", via: ["WIDE1-1"], info: "!4903.50N/07201.75W-Test")), noise: 0.25) { p.feed($0, at: Date()) }
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got.first?.from, "Q1ABC-9")
        XCTAssertEqual(got.first?.latitude ?? 0, 49.0583, accuracy: 1e-3)
        XCTAssertEqual(got.first?.longitude ?? 0, -72.0292, accuracy: 1e-3)
        for _ in 0..<6_000 { p.feed((0..<480).map { _ in gauss() }, at: Date()) }     // a minute of noise
        XCTAssertEqual(got.count, 1)
    }
    func testAircraftMessagesAreRead() {
        var got: [Message] = []
        let a = ACARS(hz: 131_725_000) { if case .message(let m) = $0 { got.append(m) } }
        blocks(ACARS.sound(plane: "Q-TEST", label: "H1", block: "A", text: "THIS FLIGHT DOES NOT EXIST"), noise: 0.2) { a.feed($0, at: Date()) }
        XCTAssertEqual(got.count, 1)
        XCTAssertTrue(got.first?.text.contains("THIS FLIGHT DOES NOT EXIST") == true)
    }

    // MARK: What FM stations say about themselves

    /// Sends coded bits the way a station does, in blocks of 10 ms, with noise. `time` runs along with them.
    private func send(_ bits: [UInt8], to r: RDS, from start: Date = Date(), noise: Float = 0.02) {
        let n = Int(Double(bits.count) / RDS.bitRate * RDS.input) + 4_000
        for at in stride(from: 0, to: n, by: 1_920) {
            r.process((at..<at + 1_920).map { i in
                let t = Double(i) / RDS.input, bit = t * RDS.bitRate, k = Int(bit)
                guard k < bits.count else { return noise * gauss() }
                return Float((bits[k] == 1 ? 0.05 : -0.05) * sin(2 * .pi * (bit - Double(k))) * sin(2 * .pi * 57_000 * t)) + noise * gauss()
            }, at: start.addingTimeInterval(Double(at + 1_920) / RDS.input))
        }
    }

    func testStationsSayWhatTheySendAndWhere() throws {
        let r = RDS(), sent = StationInfo(type: 10, elsewhere: [89.4e6, 95.3e6, 107.9e6]), bits = RDS.transmission(programme: 0xF001, name: "TEST FM", text: "", info: sent)
        send(bits + bits, to: r)
        let got = try XCTUnwrap(r.info)
        XCTAssertEqual(got.kind, "Pop music")
        XCTAssertEqual(got.elsewhere, sent.elsewhere)
        XCTAssertNotNil(got.heard)
        XCTAssertNil(got.traffic); XCTAssertNil(got.alarm); XCTAssertNil(got.news)
    }
    func testTrafficNewsAndAlarmsBeginAndEnd() throws {
        func about(_ i: StationInfo) -> StationInfo { let r = RDS(), b = RDS.transmission(programme: 0xF001, name: "TEST FM", text: "", info: i); send(b + b, to: r); return r.info ?? .init() }
        let music = about(.init(type: 10)), traffic = about(.init(type: 10, traffic: Date())), alarm = about(.init(type: 31)), news = about(.init(type: 1))
        XCTAssertEqual(traffic.began(since: music), [.traffic])
        XCTAssertEqual(alarm.began(since: music), [.alarm])
        XCTAssertEqual(alarm.began(since: nil), [.alarm])
        XCTAssertEqual(news.began(since: music), [.news])
        XCTAssertEqual(news.began(since: nil), [])            // it may be a station that has nothing else
        var s = traffic
        s.learn(.init())                                      // a visit too short to hear anything
        XCTAssertNotNil(s.traffic)
        s.learn(music)
        XCTAssertNil(s.traffic)
    }
    /// The flag alone means that another station of the same network has traffic news.
    func testStationIsDescribedInOneLine() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var i = StationInfo(type: 10, traffic: now - 30, elsewhere: [89.4e6, 95.1e6], heard: now - 5)
        XCTAssertEqual(i.line(at: now), "Traffic news on air now, Pop music, also on 89.4, 95.1 MHz")
        XCTAssertEqual(i.line(at: now + 300), "Pop music, also on 89.4, 95.1 MHz")       // long over, perhaps
        i.ahead = 12
        XCTAssertEqual(i.line(at: now + 300), "Pop music, also on 89.4, 95.1 MHz, its clock is 12 s behind this \(ThisComputer.name)’s")
        XCTAssertNil(StationInfo().line(at: now))
    }
    func testTrafficNewsElsewhereDoesNotCount() {
        let r = RDS(), name = Array("TEST FM ".utf8)
        let groups = (0..<24).map { k -> [UInt16] in [0xF001, UInt16(10 << 5 | 0x10 | k % 4), 0xE0CD, UInt16(name[k % 4 * 2]) << 8 | UInt16(name[k % 4 * 2 + 1])] }
        send(RDS.coded(RDS.bits(groups)), to: r)
        XCTAssertNotNil(r.info?.heard)
        XCTAssertNil(r.info?.traffic)
    }
    func testStationClockIsCompared() throws {
        for minute in [1_800_000_000.0, 1_772_323_200, 1_798_761_540].map(Date.init(timeIntervalSince1970:)) {     // among them midnight and the last minute of a year
            let g = RDS.clock(programme: 0xF001, minute)
            XCTAssertEqual(RDS.time(g[1], g[2], g[3]), minute)
        }
        // The Mac is 2.5 s ahead here: the group is sent so that it ends as the minute begins.
        let minute = Date(timeIntervalSince1970: 1_800_000_000), before = RDS.transmission(programme: 0xF001, name: "TEST FM", text: "").count / 2
        let groups = RDS.bits(Array(repeating: [0xF001, 0x2000, 0x2020, 0x2020], count: before / 104) + [RDS.clock(programme: 0xF001, minute)])
        let r = RDS()
        send(RDS.coded(groups), to: r, from: minute.addingTimeInterval(2.5 - Double(groups.count) / RDS.bitRate))
        XCTAssertEqual(try XCTUnwrap(r.info?.ahead), 2.5, accuracy: 0.05)
    }
    func testNoiseSaysNothing() {
        let r = RDS()
        for _ in 0..<3_000 { r.process((0..<1_920).map { _ in gauss() }) }     // half a minute
        XCTAssertNil(r.info?.heard); XCTAssertNil(r.info?.alarm); XCTAssertNil(r.info?.traffic); XCTAssertNil(r.info?.ahead)
    }

    // MARK: Pictures

    func testPicturesOfEveryFamilyAreReceived() {
        func pixel(_ x: Int, _ y: Int) -> (Double, Double, Double) { (Double(x % 256), Double(y % 256), (x / 40 + y / 40) % 2 == 0 ? 210 : 40) }
        for name in ["Martin 2", "Scottie 2", "Robot 36", "Robot 72", "PD 50"] {
            var got: Picture?
            let t = SSTV { if case .picture(let p) = $0 { got = p } }
            blocks(SSTV.sound(SSTV.formats.first { $0.name == name }!, pixel: pixel), noise: 0.1) { t.feed($0) }
            guard let p = got else { XCTFail("\(name): nothing"); continue }
            XCTAssertEqual(p.mode, name)
            XCTAssertEqual(p.progress, 1)
            func error(_ rows: Range<Int>) -> Double {
                var sum = 0.0
                for y in rows { for x in 0..<p.width { let w = pixel(x, y), i = (y * p.width + x) * 3; sum += abs(Double(p.rgb[i]) - w.0) + abs(Double(p.rgb[i + 1]) - w.1) + abs(Double(p.rgb[i + 2]) - w.2) } }
                return sum / Double(p.width * rows.count * 3)
            }
            XCTAssertLessThan(error(0..<p.height), 16, name); XCTAssertLessThan(error((p.height - 1)..<p.height), 30, "\(name): the last line")
        }
    }

    // MARK: Navigation and time

    func testBearingAndLandingSide() {
        for truth in [0.0, 133, 300] {
            let n = Navigation { _ in }
            var got: Guidance?
            for i in 0..<600 {
                got = n.feed((0..<480).map { k in
                    let a = 2 * .pi * 30 * Double(i * 480 + k) / 48_000
                    return Float(1 + 0.3 * cos(a - truth * .pi / 180) + 0.3 * cos(2 * .pi * 9_960 * Double(i * 480 + k) / 48_000 + 16 * sin(a))) + 0.1 * gauss()
                }) ?? got
            }
            guard case .bearing(let b, _, let turn) = got else { XCTFail("nothing at \(truth)"); continue }
            XCTAssertEqual(remainder(b - truth, 360), 0, accuracy: 1.5)
            // The picture says the same as the number: one wave has its peak at the beginning, the other at the bearing.
            for (wave, peak) in [(turn.north, 0.0), (turn.direction, truth)] {
                XCTAssertEqual(wave.count, 80)
                for (k, v) in wave.enumerated() { XCTAssertEqual(Double(v), cos(((Double(k) + 0.5) * 4.5 - peak) * .pi / 180), accuracy: 0.15, "\(truth): point \(k)") }
            }
        }
        for side in [-0.1, 0.1] {
            let n = Navigation { _ in }
            var got: Guidance?
            for i in 0..<500 {
                got = n.feed((0..<480).map { k in
                    let t = 2 * .pi * Double(i * 480 + k) / 48_000
                    return Float(1 + (0.2 - side / 2) * sin(90 * t) + (0.2 + side / 2) * sin(150 * t)) + 0.1 * gauss()
                }) ?? got
            }
            guard case .landing(let s, let tones) = got else { XCTFail("nothing at \(side)"); continue }
            XCTAssertEqual(s, side / 0.155, accuracy: 0.1)
            XCTAssertEqual(tones.x, 0.2 - side / 2, accuracy: 0.02); XCTAssertEqual(tones.y, 0.2 + side / 2, accuracy: 0.02)
        }
    }

    /// Sends `minutes` of DCF77 the way it arrives: `snr` is the carrier's strength over the noise in one hertz, dB.
    private func clock(_ c: TimeSignal, from start: Double, minutes: Double, snr: Float, off hz: Double = 0.07, clicks: Bool = false, drops: Bool = true) {
        // One sample is the mean of 10 ms, so its noise covers 100 Hz.
        let sigma = (100 / pow(10, snr / 10) / 2).squareRoot()
        for i in 0..<Int(minutes * 6_000) {
            let utc = start + Double(i) / 100 + 0.001, second = Int(utc) % 60, part = utc - utc.rounded(.down)
            let low = drops && second < 59 && part < (TimeSignal.bits(for: Int(utc / 60) + 1)[second] == 1 ? 0.2 : 0.1)
            let angle = 2 * .pi * hz * Double(i) / 100 + 1, size: Float = low ? 0.15 : 1
            if clicks, Int.random(in: 0..<50, using: &dice) == 0 { c.feed(.random(in: -60...60, using: &dice), .random(in: -60...60, using: &dice)); continue }
            c.feed(size * Float(cos(angle)) + sigma * gauss(), size * Float(sin(angle)) + sigma * gauss())
        }
    }
    func testClockIsRead() {
        // Winter, summer, midnight on New Year's Eve, and the end of a February.
        for start in [1_800_000_000.0, 1_814_400_000, 1_798_757_940, 1_835_387_940] {
            var got: [Date] = []
            let c = TimeSignal { if case .clock(let t) = $0 { got.append(t) } }
            clock(c, from: start + 23.37, minutes: 4, snr: 45)
            XCTAssertGreaterThanOrEqual(got.count, 2)
            for t in got { XCTAssertEqual(t.timeIntervalSince1970.truncatingRemainder(dividingBy: 60), 0); XCTAssertTrue((start...start + 300).contains(t.timeIntervalSince1970), "\(t)") }
            XCTAssertEqual(got.last.map { $0.timeIntervalSince1970 }, ((start + 23.37 + 240) / 60).rounded(.down) * 60)
        }
    }
    /// The whole point of adding up: here about one bit in ten is wrong, so hardly any minute is free of mistakes.
    func testWeakClockIsReadAfterSomeMinutes() {
        var got: [Date] = [], state = TimeSignal.State()
        let start = 1_800_000_000.0, c = TimeSignal { if case .clock(let t) = $0 { got.append(t) }; if case .ticking(let s) = $0 { state = s } }
        clock(c, from: start + 41.2, minutes: 9, snr: 21)
        XCTAssertEqual(got.last.map { $0.timeIntervalSince1970 }, ((start + 41.2 + 540) / 60).rounded(.down) * 60)
        XCTAssertGreaterThan(state.ticks, 6)
        XCTAssertEqual(state.rows.count, 60)
    }
    /// What the display shows: the bits of the last whole minute, and which of them were misheard.
    func testBitsOfTheMinuteAreShown() {
        for (snr, most) in [(Float(45), 0), (19, 12)] {
            var state = TimeSignal.State(), wrong: [Int] = []
            let start = 1_800_000_000.0, c = TimeSignal { if case .ticking(let s) = $0 { state = s; if let m = s.minute, m.announces != nil { wrong.append(m.mistakes) } } }
            clock(c, from: start + 20.4, minutes: 8, snr: snr)
            let m = state.minute!, right = TimeSignal.bits(for: Int(start) / 60 + 8)       // ends 20 seconds into the ninth minute
            XCTAssertEqual(m.announces, Date(timeIntervalSince1970: (start / 60).rounded(.down) * 60 + 480))
            XCTAssertEqual((0..<59).map { m.bit($0).right }, right)
            XCTAssertEqual((0..<59).count { m.bit($0).heard != right[$0] } > 0, most > 0)
            XCTAssertLessThanOrEqual(m.mistakes, most)
            XCTAssertEqual(state.odds.count, 60)
            XCTAssertEqual(wrong.contains { $0 > 0 }, most > 0)
            // The numbers add up to the time.
            func sum(_ name: String) -> Int { let p = TimeSignal.parts.first { $0.name == name }!; return p.weights.indices.reduce(0) { $0 + p.weights[$1] * right[p.from + $1] } }
            var berlin = Calendar(identifier: .gregorian); berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
            let d = berlin.dateComponents([.minute, .hour, .day, .month, .year, .weekday], from: m.announces!)
            XCTAssertEqual([sum("Minute"), sum("Hour"), sum("Day"), sum("Month"), 2_000 + sum("Year"), sum("Weekday") % 7 + 1], [d.minute!, d.hour!, d.day!, d.month!, d.year!, d.weekday!])
        }
    }
    /// A sender may claim anything, such as summer time on the first day of the century.
    func testNonsenseDatesDoNoHarm() {
        for (time, summer) in [(946_677_600.0, true), (946_677_660, false), (4_102_444_740, true), (4_102_444_800, false), (0, true), (-1e9, false), (1e11, true)] {
            let m = TimeSignal.Minute(odds: [Float?](repeating: 12, count: 60), announces: Date(timeIntervalSince1970: time), isSummer: summer)
            for s in 0..<60 { _ = m.bit(s) }
            XCTAssertLessThanOrEqual(m.mistakes, 38)
        }
        // Summer time in January is what the station said, so it's what the bits are compared with.
        let bits = TimeSignal.bits(for: 30_000_000, isSummer: true)
        XCTAssertEqual([bits[17], bits[18]], [1, 0]); XCTAssertEqual(bits.count, 59)
    }
    func testFirstMinuteFillsUp() {
        var state = TimeSignal.State()
        let c = TimeSignal { if case .ticking(let s) = $0 { state = s } }
        clock(c, from: 1_800_000_000 + 15, minutes: 0.95, snr: 45)
        guard let m = state.minute else { return XCTFail("no minute") }
        XCTAssertEqual((0..<60).filter { m.odds[$0] != nil }.count, 45, accuracy: 1)
        XCTAssertNil(m.odds[3]); XCTAssertNotNil(m.odds[30])
        XCTAssertEqual(m.mistakes, 0)
    }

    /// RWM: short pulses, a long one at the minute, and some that come twice. Or ten pulses a second.
    private func moscow(_ c: TimeSignal, from start: Double, seconds: Int, snr: Float, tenths: Bool = false, doubles: Set<Int> = []) {
        let sigma = (100 / pow(10, snr / 10) / 2).squareRoot()
        for i in 0..<seconds * 100 {
            let t = start + Double(i) / 100 + 0.001, second = Int(t) % 60, part = t - t.rounded(.down), fading = 1 + 0.4 * Float(sin(t / 3))
            let on = second == 0 ? part < 0.5 : tenths ? part < 0.04 || part.truncatingRemainder(dividingBy: 0.1) < 0.02 : part < 0.1 || doubles.contains(second) && (0.2..<0.3).contains(part)
            let a = 2 * .pi * 1.7 * Double(i) / 100, size: Float = on ? fading : 0
            c.feed(size * Float(cos(a)) + sigma * gauss(), size * Float(sin(a)) + sigma * gauss())
        }
    }
    func testMoscowsPulsesAreUnderstood() {
        for (doubles, right) in [(Set(1...3).union([21]), 0.32), (Set(9...10).union(31...33), -0.26), ([], 0.0)] {
            var state = TimeSignal.State()
            moscow(TimeSignal(.rwm) { if case .ticking(let s) = $0 { state = s } }, from: 1_800_000_017.35, seconds: 150, snr: 33, doubles: doubles)
            XCTAssertEqual(state.earth ?? 9, right, accuracy: 0.001)
            XCTAssertEqual(state.second ?? -9, 46, accuracy: 1)
            XCTAssertNil(state.time); XCTAssertNil(state.minute)
        }
    }
    /// A recording of a minute: the carrier as a tone of 700 Hz, at 24,000 samples a second, as the app keeps it.
    func testMoscowsPulsesAreReadFromARecording() {
        let start = 1_800_000_030.35, rate = LoopStore.rate
        let sound = (0..<Int(60 * rate)).map { i -> Float in
            let t = start + Double(i) / rate, second = Int(t) % 60, part = t - t.rounded(.down)
            let on = second == 0 ? part < 0.5 : part < 0.1
            return (on ? 0.3 * Float(sin(2 * .pi * 700 * Double(i) / rate)) : 0) + 0.05 * gauss()
        }
        let state = TimeSignal.read(sound, rate: rate, station: .rwm)
        XCTAssertTrue(state.isRecorded); XCTAssertNil(state.check)
        XCTAssertGreaterThan(state.ticks, 6)
        XCTAssertEqual(state.second ?? -9, 29, accuracy: 1)
        XCTAssertGreaterThanOrEqual(state.rows.count, 50)
    }
    func testMoscowsTenPulsesASecondSayNothingAboutTheEarth() {
        var state = TimeSignal.State()
        moscow(TimeSignal(.rwm) { if case .ticking(let s) = $0 { state = s } }, from: 1_800_000_017.35, seconds: 150, snr: 33, tenths: true)
        XCTAssertNil(state.earth)
        XCTAssertEqual(state.second ?? -9, 46, accuracy: 1)
    }
    func testMoscowsCarrierHasNoMinute() {
        var state = TimeSignal.State(), found = 0
        let c = TimeSignal(.rwm) { if case .ticking(let s) = $0 { state = s; if s.second != nil { found += 1 } } }
        for i in 0..<15_000 { let a = 2 * .pi * 1.7 * Double(i) / 100, size = 1 + 0.4 * Float(sin(Double(i) / 300)); c.feed(size * Float(cos(a)) + 0.3 * gauss(), size * Float(sin(a)) + 0.3 * gauss()) }
        XCTAssertEqual(found, 0); XCTAssertNil(state.earth)
        // The programme fills the half hour.
        XCTAssertEqual(TimeSignal.programme.first?.from, 0); XCTAssertEqual(TimeSignal.programme.last?.to, 30)
        for (a, b) in zip(TimeSignal.programme, TimeSignal.programme.dropFirst()) { XCTAssertEqual(a.to, b.from) }
    }
    /// Two clicks a second, each far stronger than the transmitter.
    func testClockIsReadThroughClicks() {
        var got: [Date] = []
        let start = 1_800_000_000.0, c = TimeSignal { if case .clock(let t) = $0 { got.append(t) } }
        clock(c, from: start + 5.5, minutes: 5, snr: 35, clicks: true)
        XCTAssertEqual(got.last.map { $0.timeIntervalSince1970 }, ((start + 5.5 + 300) / 60).rounded(.down) * 60)
    }
    /// Once the time was read, the app went on saying every minute that it had been sent, also when nothing was sent any more.
    func testALostClockFallsSilent() {
        var got: [Date] = [], state = TimeSignal.State()
        let c = TimeSignal { if case .clock(let t) = $0 { got.append(t) }; if case .ticking(let s) = $0 { state = s } }
        c.patience = 10
        clock(c, from: 1_800_000_000 + 5, minutes: 2, snr: 45)
        XCTAssertNotNil(state.time); XCTAssertNotNil(state.minute)
        // The carrier stays, but nothing drops. Then it goes too.
        clock(c, from: 1_800_000_000 + 125, minutes: 0.8, snr: 45, drops: false)
        XCTAssertNil(state.time); XCTAssertNil(state.minute?.announces)
        got = []
        for _ in 0..<1_200 { c.feed(0.05 * gauss(), 0.05 * gauss()) }
        XCTAssertEqual(got, [])
        // Back again, it needn't be read anew, which takes ten minutes after noise.
        clock(c, from: 1_800_000_000 + 185, minutes: 0.95, snr: 45)
        XCTAssertEqual(got, [Date(timeIntervalSince1970: 1_800_000_240)]); XCTAssertEqual(state.time, got.last)
    }
    /// A receiver that delivers nothing at all isn't a clock with one long pulse a second.
    func testSilenceIsNoClock() {
        var got: [Date] = [], state = TimeSignal.State()
        let c = TimeSignal { if case .clock(let t) = $0 { got.append(t) }; if case .ticking(let s) = $0 { state = s } }
        c.patience = 10
        clock(c, from: 1_800_000_000 + 5, minutes: 2, snr: 45)
        XCTAssertNotNil(state.time)
        for _ in 0..<90 * 100 { c.feed(0, 0) }
        got = []
        for _ in 0..<180 * 100 { c.feed(0, 0) }
        XCTAssertEqual(got, []); XCTAssertNil(state.time)
    }
    func testNothingIsReadFromNoise() {
        for coded in [true, false] {
            var times = 0, most: Float = 0
            let c = TimeSignal(coded ? .dcf77 : .rwm) { if case .clock = $0 { times += 1 }; if case .ticking(let s) = $0 { most = max(most, s.ticks) } }
            for i in 0..<60_000 { let a = 2 * .pi * 1.3 * Double(i) / 100; c.feed(gauss() + 0.2 * Float(cos(a)), gauss() + 0.2 * Float(sin(a))) }     // ten minutes, with a steady tone in it
            XCTAssertEqual(times, 0)
            XCTAssertLessThan(most, 6)
        }
    }

    /// 200 bits a second as a tone that glides ±50 Hz, as heard with the carrier at 700 Hz, against mains-driven hum.
    func testNavyTransmittersAreToldFromPowerSupplies() {
        func answers(_ make: (Int) -> Float) -> Bool {
            let n = NavyRhythm { _ in }
            var found = false, i = 0
            for _ in 0..<3_500 { found = n.feed((0..<480).map { _ in i += 1; return make(i) }) || found }
            return found
        }
        var phase = 0.0, bit = 1.0
        XCTAssertTrue(answers { i in
            if i % 240 == 0 { bit = Bool.random(using: &dice) ? 1 : -1 }
            phase += 2 * .pi * (700 + 50 * bit) / 48_000
            return Float(sin(phase)) + 2 * self.gauss()       // 0 dB within the 500 Hz that matter would be 5
        })
        XCTAssertFalse(answers { _ in self.gauss() })
        XCTAssertFalse(answers { i in Float(sin(2 * .pi * 700 * Double(i) / 48_000)) + 0.2 * self.gauss() })
        // A power supply: a wandering carrier that follows the mains, and its harmonics 50 Hz apart.
        XCTAssertFalse(answers { i in
            let t = Double(i) / 48_000
            return (-4...4).reduce(Float(0)) { $0 + Float(sin(2 * .pi * (706.3 + 50.01 * Double($1)) * t + Double($1 * $1))) } + 0.3 * self.gauss()
        })
    }

    // MARK: The right decoder by itself

    func testDecodersAreChosenAutomatically() {
        func kinds(_ hz: Double, _ mode: Mode, live: Bool = false) -> [String] {
            Decoders.suitable(for: Signal(id: "t", hz: hz, mode: mode, name: "", band: "", category: .other, snr: 0, firstSeen: Date(), lastSeen: Date()), live: live) { _ in }.map { "\(type(of: $0))" }
        }
        XCTAssertEqual(kinds(7_074_000, .usb), ["FT8"])
        XCTAssertEqual(kinds(14_230_000, .usb), ["SSTV"])
        XCTAssertEqual(kinds(144_800_000, .nfm), ["Packet", "SSTV"])
        XCTAssertEqual(kinds(131_725_000, .am), ["ACARS"])
        XCTAssertEqual(kinds(113_400_000, .am), ["Navigation"])
        XCTAssertEqual(kinds(77_500, .cw), ["TimeSignal"])
        XCTAssertEqual(kinds(137_900_000, .lrpt), ["WeatherSatellite"])
        XCTAssertEqual(kinds(99_800_000, .wfm), [])
        XCTAssertEqual(kinds(124_350_000, .am), [])
    }

    func testMessagesInPlainWords() {
        func say(_ t: String) -> String { Message(time: Date(), hz: 0, kind: .ft8, text: t).meaning }
        XCTAssertEqual(say("CQ Q1ABC JJ00"), "Q1ABC calls anyone, from locator JJ00")
        XCTAssertEqual(say("CQ DX Q1ABC JJ00"), "Q1ABC calls distant stations, from locator JJ00")
        XCTAssertEqual(say("Q1ABC Q2XYZ JJ11"), "Q2XYZ answers Q1ABC, from locator JJ11")
        XCTAssertEqual(say("Q1ABC Q2XYZ R-09"), "Q2XYZ confirms; hears Q1ABC at -09 dB")
        XCTAssertEqual(say("Q1ABC Q2XYZ RR73"), "Q2XYZ confirms and says goodbye to Q1ABC")
        // Words where the calls would be don't make a contact.
        for free in ["TNX BOB 73 GL", "HELLO WORLD", "NICE SIG 73", "CQ", "73"] { XCTAssertEqual(say(free), "Free text", free) }
        XCTAssertEqual(say("Q1ABC <...> RR73"), "<...> confirms and says goodbye to Q1ABC"); XCTAssertEqual(say("CQ 3DA0TEST KG53"), "3DA0TEST calls anyone, from locator KG53 in Eswatini"); XCTAssertEqual(say("Q1ABC Q2XYZ R JJ11"), "")
        // Long calls leave no room for a locator, so the country of the call is all there is.
        XCTAssertEqual(say("CQ EM99TEST"), "EM99TEST calls anyone, from Ukraine")
        XCTAssertEqual(say("CQ DL1ABC JO62"), "DL1ABC calls anyone, from locator JO62 in Germany")
        XCTAssertEqual(say("DL1ABC W1XYZ RR73"), "W1XYZ confirms and says goodbye to DL1ABC, from the United States")
    }
}
