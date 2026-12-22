import Accelerate
import XCTest

/// A made-up DAB ensemble, built bit by bit as a transmitter would, sent with noise and a frequency error, and read back.
final class DABTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {      // SplitMix64, so that a failure can be repeated
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: The pieces

    func testCarriersAreEachUsedOnce() {
        XCTAssertEqual(DAB.carrierOf.count, 1_536)
        XCTAssertEqual(Set(DAB.carrierOf).count, 1_536)
        XCTAssertTrue(DAB.carrierOf.allSatisfy { $0 != 0 && abs($0) <= 768 })
    }

    func testScramblingBeginsAsTheStandardSays() {
        XCTAssertEqual(DAB.scramble.prefix(16).map(String.init).joined(), "0000011110111110")
    }

    func testEveryProtectionFillsItsUnits() {
        XCTAssertEqual(DAB.Protection.fic.sent, DAB.ficBlockSent)
        XCTAssertEqual(DAB.Protection.fic.bits, DAB.ficBlockBits)
        for level in 0..<4 {
            for n in 1...12 {
                let a = n * [12, 8, 6, 4][level], b = n * [27, 21, 18, 15][level]
                XCTAssertEqual(DAB.Protection.equal(option: 0, level: level, units: a)?.sent, a * 64, "\(level + 1)-A, n \(n)")
                XCTAssertEqual(DAB.Protection.equal(option: 0, level: level, units: a)?.kbps, 8 * n)
                XCTAssertEqual(DAB.Protection.equal(option: 1, level: level, units: b)?.sent, b * 64, "\(level + 1)-B, n \(n)")
                XCTAssertEqual(DAB.Protection.equal(option: 1, level: level, units: b)?.kbps, 32 * n)
            }
        }
        XCTAssertEqual(DAB.punctures[1].filter { $0 }.count, 9)
        XCTAssertEqual(DAB.punctures[24].filter { $0 }.count, 32)
    }

    func testViterbiMendsNoisyBits() {
        var dice = Dice(seed: 7)
        let bits = (0..<768).map { _ in UInt8.random(in: 0...1, using: &dice) }
        let sent = DAB.Protection.fic.puncture(DAB.encode(bits))
        XCTAssertEqual(sent.count, 2_304)
        // About one bit in twelve arrives wrong.
        let soft = sent.map { b -> Float in (b == 0 ? 1 : -1) + Float.random(in: -1.4...1.4, using: &dice) }
        let back = soft.withUnsafeBufferPointer { DAB.viterbi(DAB.Protection.fic.expand($0), count: 768) }
        XCTAssertEqual(back, bits)
    }

    func testReedSolomonMendsFiveBytes() {
        var dice = Dice(seed: 11)
        for errors in 0...5 {
            let data = (0..<110).map { _ in UInt8.random(in: 0...255, using: &dice) }
            let word = data + DAB.RS.parity(data)
            var hit = word
            for i in (0..<120).shuffled(using: &dice).prefix(errors) { hit[i] ^= UInt8.random(in: 1...255, using: &dice) }
            XCTAssertEqual(DAB.RS.repair(&hit), errors)
            XCTAssertEqual(hit, word)
        }
    }

    // MARK: A whole ensemble

    func testReadsNamesAndWhatIsPlaying() {
        let air = Transmitter(seed: 3)
        var signal = IQ()
        // Something before the first frame, so that it has to be found.
        for _ in 0..<40_000 { signal.re.append(0.02 * .random(in: -1...1)); signal.im.append(0.02 * .random(in: -1...1)) }
        for _ in 0..<14 { let f = air.frame(); signal.re += f.re; signal.im += f.im }
        let heard = Self.channel(signal, offset: 3_300, snr: 12, seed: 5)

        let demodulator = DABDemodulator(rate: DAB.rate), decoder = EnsembleDecoder()
        var frames = 0
        for start in stride(from: 0, to: heard.count, by: 7_680) {
            let end = min(start + 7_680, heard.count)
            for f in demodulator.feed(IQ(re: Array(heard.re[start..<end]), im: Array(heard.im[start..<end]))) { decoder.take(f); frames += 1 }
        }
        XCTAssertGreaterThanOrEqual(frames, 10)
        XCTAssertEqual(demodulator.offset, 3.3, accuracy: 0.05)
        XCTAssertEqual(decoder.goodBlocks, decoder.blocks)
        let e = decoder.ensemble
        XCTAssertEqual(e.name, "Demo Ensemble")
        XCTAssertEqual(e.id, 0x6001)
        XCTAssertEqual(e.stations.map(\.name), ["Old Radio", "Radio Due", "Radio Uno"])
        XCTAssertEqual(e.stations.map(\.plus), [false, true, true])
        XCTAssertEqual(e.stations.map(\.kbps), [128, 64, 48])
        XCTAssertEqual(e.stations.map(\.nowPlaying), [nil, "Hello from Radio Due", "Now: Test Song - The Testers"])
    }

    /// Listening to one station: only its subchannel is decoded, and its audio units are kept for the sound.
    func testFollowsOneStationAndKeepsItsAudioUnits() {
        let air = Transmitter(seed: 6)
        var signal = IQ()
        for _ in 0..<40_000 { signal.re.append(0.02 * .random(in: -1...1)); signal.im.append(0.02 * .random(in: -1...1)) }
        for _ in 0..<14 { let f = air.frame(); signal.re += f.re; signal.im += f.im }
        let heard = Self.channel(signal, offset: -1_200, snr: 15, seed: 7)
        let demodulator = DABDemodulator(rate: DAB.rate), decoder = EnsembleDecoder(playing: 0x5002)
        var units: [(au: [UInt8], header: UInt8)] = []
        for start in stride(from: 0, to: heard.count, by: 7_680) {
            let end = min(start + 7_680, heard.count)
            for f in demodulator.feed(IQ(re: Array(heard.re[start..<end]), im: Array(heard.im[start..<end]))) { decoder.take(f) }
            units += decoder.units()
        }
        XCTAssertGreaterThanOrEqual(units.count, 12)
        XCTAssertTrue(units.allSatisfy { $0.header == 0x70 })        // 48 kHz, rebuilt treble, stereo
        XCTAssertTrue(units.allSatisfy { $0.au.first == 0x80 })      // each begins with its PAD
        let playing = Dictionary(uniqueKeysWithValues: decoder.ensemble.stations.map { ($0.name ?? "", $0.nowPlaying) })
        XCTAssertEqual(playing["Radio Due"], "Hello from Radio Due")
        XCTAssertEqual(playing["Radio Uno"], .some(nil))             // not decoded
    }

    /// Before a block changes its stations around, it says for some seconds how it will be, next to how it is. Taken for one
    /// and the same, that moved the station to and fro, and nothing was heard of it.
    func testAnAnnouncedChangeIsNotTakenForNow() {
        let air = Transmitter(seed: 6, next: [.init(id: 0x5001, name: "", subchannel: 1, start: 400, kbps: 64, plus: true), .init(id: 0x5002, name: "", subchannel: 2, start: 500, kbps: 48, plus: true)])
        var signal = IQ()
        for _ in 0..<14 { let f = air.frame(); signal.re += f.re; signal.im += f.im }
        let heard = Self.channel(signal, offset: 700, snr: 15, seed: 7), demodulator = DABDemodulator(rate: DAB.rate), decoder = EnsembleDecoder(playing: 0x5002)
        for start in stride(from: 0, to: heard.count, by: 7_680) {
            let end = min(start + 7_680, heard.count)
            for f in demodulator.feed(IQ(re: Array(heard.re[start..<end]), im: Array(heard.im[start..<end]))) { decoder.take(f) }
        }
        XCTAssertGreaterThanOrEqual(decoder.units().count, 12)
        XCTAssertEqual(decoder.ensemble.stations.map(\.kbps), [128, 64, 48])
    }

    /// The RTL-SDR delivers 2.304 million samples a second, which have to become 2.048.
    func testReadsTheNamesAtTheRateOfTheRTLSDR() {
        let air = Transmitter(seed: 4)
        var signal = IQ()
        for _ in 0..<5 { let f = air.frame(); signal.re += f.re; signal.im += f.im }
        let up = Resampler(from: DAB.rate, to: 2_304_000, taps: 64).process(Self.channel(signal, offset: -1_700, snr: 15, seed: 6))
        let demodulator = DABDemodulator(rate: 2_304_000), decoder = EnsembleDecoder(readsTexts: false)
        for start in stride(from: 0, to: up.count, by: 6_912) {
            let end = min(start + 6_912, up.count)
            for f in demodulator.feed(IQ(re: Array(up.re[start..<end]), im: Array(up.im[start..<end]))) { decoder.take(f) }
        }
        XCTAssertEqual(demodulator.offset, -1.7, accuracy: 0.05)
        XCTAssertGreaterThan(decoder.blocks, 0)
        XCTAssertEqual(decoder.goodBlocks, decoder.blocks)
        XCTAssertEqual(decoder.ensemble.name, "Demo Ensemble")
        XCTAssertEqual(decoder.ensemble.stations.compactMap(\.name), ["Old Radio", "Radio Due", "Radio Uno"])
    }

    /// An echo off a building 12 km further away, 60 % as strong, and a weak signal.
    func testCopesWithAnEchoAndAWeakSignal() {
        let air = Transmitter(seed: 8)
        var signal = IQ()
        for _ in 0..<12 { let f = air.frame(); signal.re += f.re; signal.im += f.im }
        let heard = Self.channel(signal, offset: 900, snr: 7, seed: 12, echo: (samples: 80, strength: 0.6))
        let demodulator = DABDemodulator(rate: DAB.rate), decoder = EnsembleDecoder()
        for start in stride(from: 0, to: heard.count, by: 7_680) {
            let end = min(start + 7_680, heard.count)
            for f in demodulator.feed(IQ(re: Array(heard.re[start..<end]), im: Array(heard.im[start..<end]))) { decoder.take(f) }
        }
        XCTAssertGreaterThan(decoder.blocks, 0)
        XCTAssertGreaterThan(Double(decoder.goodBlocks), 0.9 * Double(decoder.blocks))
        XCTAssertEqual(decoder.ensemble.stations.compactMap(\.name), ["Old Radio", "Radio Due", "Radio Uno"])
        XCTAssertEqual(decoder.ensemble.stations.compactMap(\.nowPlaying), ["Hello from Radio Due", "Now: Test Song - The Testers"])
    }

    /// Weak, far off frequency, and uneven across the band, as a block with echoes is: the whole carriers come from the
    /// reference symbol. (On a real weak block, finding them from where the band begins and ends once went 21 off.)
    func testFindsTheCarriersOfAnUnevenBlockFarOff() {
        let air = Transmitter(seed: 9)
        var signal = IQ()
        for _ in 0..<10 { let f = air.frame(); signal.re += f.re; signal.im += f.im }
        // An echo three samples late, nearly as strong: one end of the band strong, the other nearly gone.
        let heard = Self.channel(signal, offset: 21_400, snr: 2, seed: 13, echo: (samples: 3, strength: 0.85))
        let demodulator = DABDemodulator(rate: DAB.rate), decoder = EnsembleDecoder(readsTexts: false)
        for start in stride(from: 0, to: heard.count, by: 7_680) {
            let end = min(start + 7_680, heard.count)
            for f in demodulator.feed(IQ(re: Array(heard.re[start..<end]), im: Array(heard.im[start..<end]))) { decoder.take(f) }
        }
        XCTAssertEqual(demodulator.offset, 21.4, accuracy: 0.1)
    }

    /// Some carriers of the reference symbol, worked out by hand from the tables of EN 300 401. The table was also
    /// checked against a real broadcast, where every block of 32 carriers matched.
    func testReferenceSymbolIsTheStandardOne() {
        XCTAssertEqual(DAB.reference[-768 + 768], 1)     // the first block: row 0, plus 1
        XCTAssertEqual(DAB.reference[-767 + 768], 3)     // h0,1 = 2, plus 1
        XCTAssertEqual(DAB.reference[1 + 768], 3)        // the first above the middle: row 0, plus 3
        XCTAssertEqual(DAB.reference[33 + 768], 1)       // row 3, plus 1
        XCTAssertEqual(DAB.reference[768 + 768], 1)      // the last: row 1, position 31, plus 1
    }

    /// The receiver doesn't wait: a full ensemble has to be read faster than it arrives, at the rate of the RTL-SDR.
    func testKeepsUpWithAFullEnsemble() {
        let air = Transmitter(seed: 21, services: Transmitter.full)
        var signal = IQ()
        let frames = 16
        for _ in 0..<frames { let f = air.frame(); signal.re += f.re; signal.im += f.im }
        let up = Resampler(from: DAB.rate, to: 2_304_000, taps: 64).process(Self.channel(signal, offset: 400, snr: 14, seed: 22))
        let demodulator = DABDemodulator(rate: 2_304_000), decoder = EnsembleDecoder()
        let start = Date()
        for s in stride(from: 0, to: up.count, by: 7_680) {
            let end = min(s + 7_680, up.count)
            for f in demodulator.feed(IQ(re: Array(up.re[s..<end]), im: Array(up.im[s..<end]))) { decoder.take(f) }
        }
        let took = Date().timeIntervalSince(start), lasted = Double(frames) * 0.096
        print("DABSPEED \(String(format: "%.2f", took)) s for \(String(format: "%.2f", lasted)) s of signal, \(decoder.ensemble.stations.filter { $0.nowPlaying != nil }.count) texts")
        XCTAssertEqual(decoder.ensemble.stations.compactMap(\.name).count, 16)
        XCTAssertGreaterThanOrEqual(decoder.ensemble.stations.filter { $0.nowPlaying == "Song number \($0.id - 0x50FF) by somebody" }.count, 14)
        XCTAssertLessThan(took, lasted / 2)
    }

    func testFindsNothingInNoise() {
        var dice = Dice(seed: 9)
        let n = 3 * DAB.frameLength
        let noise = IQ(re: (0..<n).map { _ in .random(in: -1...1, using: &dice) }, im: (0..<n).map { _ in .random(in: -1...1, using: &dice) })
        let demodulator = DABDemodulator(rate: DAB.rate)
        XCTAssertTrue(demodulator.feed(noise).isEmpty)
        XCTAssertFalse(demodulator.locked)
    }

    /// Moves the signal by `offset` Hz, adds an echo if asked, and noise `snr` dB below it.
    static func channel(_ x: IQ, offset: Double, snr: Float, seed: UInt64, echo: (samples: Int, strength: Float)? = nil) -> IQ {
        var x = x
        if let e = echo {
            for n in stride(from: x.count - 1, through: e.samples, by: -1) { x.re[n] += e.strength * x.re[n - e.samples]; x.im[n] += e.strength * x.im[n - e.samples] }
        }
        var dice = Dice(seed: seed)
        var power: Float = 0
        vDSP_svesq(x.re, 1, &power, vDSP_Length(x.count))
        let sigma = (power * 2 / Float(x.count) / pow(10, snr / 10) / 2).squareRoot()
        var out = IQ(re: [Float](repeating: 0, count: x.count), im: [Float](repeating: 0, count: x.count))
        for n in 0..<x.count {
            let p = 2 * Double.pi * offset * Double(n) / DAB.rate, c = Float(cos(p)), s = Float(sin(p))
            func gauss() -> Float { let u = Float.random(in: 1e-7...1, using: &dice), v = Float.random(in: 0...1, using: &dice); return (-2 * log(u)).squareRoot() * cos(2 * .pi * v) }
            out.re[n] = x.re[n] * c - x.im[n] * s + sigma * gauss()
            out.im[n] = x.re[n] * s + x.im[n] * c + sigma * gauss()
        }
        return out
    }
}

/// Makes DAB frames the way a transmitter does, for an ensemble of three stations: two DAB+ ones that say what is
/// playing, and an old DAB one.
private final class Transmitter {
    struct Service { var id: UInt16, name: String, subchannel: Int, start: Int, kbps: Int, plus: Bool, text: String? = nil }
    static let three = [
        Service(id: 0x5001, name: "Radio Uno", subchannel: 1, start: 0, kbps: 48, plus: true, text: "Now: Test Song - The Testers"),
        Service(id: 0x5002, name: "Radio Due", subchannel: 2, start: 36, kbps: 64, plus: true, text: "Hello from Radio Due"),
        Service(id: 0x5003, name: "Old Radio", subchannel: 3, start: 84, kbps: 128, plus: false, text: nil),
    ]
    /// As full as a real ensemble: sixteen DAB+ stations of 72 kbit/s.
    static let full = (0..<16).map { Service(id: UInt16(0x5100 + $0), name: "Station \($0 + 1)", subchannel: $0 + 1, start: 54 * $0, kbps: 72, plus: true, text: "Song number \($0 + 1) by somebody") }
    let services: [Service]
    private var state: UInt64
    private var figs: [[UInt8]] = []
    private var nextFig = 0
    /// For each subchannel, the frames of 24 ms already coded, newest last, for the time interleaving.
    private var coded: [Int: [[UInt8]]] = [:]
    /// For each DAB+ subchannel, frames of 24 ms waiting to be sent, and the PAD bytes still to send.
    private var waiting: [Int: [[UInt8]]] = [:]
    /// Pieces of 16 bytes, and whether each begins a data group.
    private var padQueue: [Int: [(starts: Bool, bytes: [UInt8])]] = [:]
    private var reference: [(Float, Float)] = []

    /// `next` is how the block says it will be soon.
    init(seed: UInt64, services: [Service] = three, next: [Service] = []) {
        state = seed; self.services = services
        // A FIG fits in an information block of 30 bytes, so the lists go out a few services at a time.
        let groups = stride(from: 0, to: services.count, by: 5).map { Array(services[$0..<min($0 + 5, services.count)]) }
        figs = groups.map { fig01($0) } + groups.map { fig02($0) } + (next.isEmpty ? [] : [fig01(next, soon: 0x80), fig02(next, soon: 0x80)]) + [fig1(0, id: 0x6001, "Demo Ensemble")] + services.map { fig1(1, id: $0.id, $0.name) }
        // The reference symbol of the standard, which the receiver checks itself by.
        reference = (0..<DAB.useful).map { b in
            let k = b <= DAB.useful / 2 ? b : b - DAB.useful
            guard k != 0, abs(k) <= 768 else { return (0, 0) }
            let p = Float(DAB.reference[k + 768]) * .pi / 2
            return (cos(p), sin(p))
        }
    }

    private func random() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    private func bytes(_ n: Int) -> [UInt8] { (0..<n).map { _ in UInt8(truncatingIfNeeded: random()) } }

    // MARK: The fast information channel

    private func fig(_ type: UInt8, _ d: [UInt8]) -> [UInt8] { [type << 5 | UInt8(d.count)] + d }
    private func fig01(_ services: [Service], soon: UInt8 = 0) -> [UInt8] {
        fig(0, [soon | 0x01] + services.flatMap { s -> [UInt8] in
            let size = s.kbps / 8 * 6       // 3-A
            return [UInt8(s.subchannel << 2 | s.start >> 8), UInt8(s.start & 0xFF), 0x80 | 0 << 4 | 2 << 2 | UInt8(size >> 8), UInt8(size & 0xFF)]
        })
    }
    private func fig02(_ services: [Service], soon: UInt8 = 0) -> [UInt8] {
        fig(0, [soon | 0x02] + services.flatMap { s -> [UInt8] in
            [UInt8(s.id >> 8), UInt8(s.id & 0xFF), 0x01, (s.plus ? 63 : 0), UInt8(s.subchannel << 2) | 0x02]
        })
    }
    private func fig1(_ ext: UInt8, id: UInt16, _ name: String) -> [UInt8] {
        let label = Array(name.utf8) + [UInt8](repeating: 0x20, count: 16 - name.utf8.count)
        return fig(1, [ext, UInt8(id >> 8), UInt8(id & 0xFF)] + label + [0xFF, 0x00])
    }
    private func fib() -> [UInt8] {
        var b: [UInt8] = []
        while b.count + figs[nextFig].count <= 30 { b += figs[nextFig]; nextFig = (nextFig + 1) % figs.count; if nextFig == 0 { break } }
        if b.count < 30 { b.append(0xFF) }
        b += [UInt8](repeating: 0, count: 30 - b.count)
        let c = DAB.crc(b)
        return b + [UInt8(c >> 8), UInt8(c & 0xFF)]
    }
    private func ficBits() -> [UInt8] {
        (0..<4).flatMap { _ -> [UInt8] in
            var bits = DAB.bits(fib() + fib() + fib())
            for i in bits.indices { bits[i] ^= DAB.scramble[i] }
            return DAB.Protection.fic.puncture(DAB.encode(bits))
        }
    }

    // MARK: The programmes

    /// A superframe of DAB+: three audio units of made-up sound, each led by the PAD that carries the text.
    private func superframe(_ s: Service) -> [[UInt8]] {
        let n = s.kbps / 8, size = 110 * n
        var sf = [UInt8](repeating: 0, count: 120 * n)
        sf[2] = 0x40 | 0x20 | 0x10      // 48 kHz, with SBR, stereo: three units
        let starts = [6, 6 + (size - 6) / 3, 6 + 2 * (size - 6) / 3, size]
        sf[3] = UInt8(starts[1] >> 4); sf[4] = UInt8(starts[1] & 0x0F) << 4 | UInt8(starts[2] >> 8); sf[5] = UInt8(starts[2] & 0xFF)
        for k in 0..<3 {
            let length = starts[k + 1] - starts[k] - 2
            let pad = nextPAD(s)
            var au = [0x80, UInt8(pad.count)] + pad
            au += bytes(length - au.count)
            let c = DAB.crc(au)
            sf.replaceSubrange(starts[k]..<starts[k + 1], with: au + [UInt8(c >> 8), UInt8(c & 0xFF)])
        }
        let f = DAB.fire(sf[2..<11])
        sf[0] = UInt8(f >> 8); sf[1] = UInt8(f & 0xFF)
        for j in 0..<n {
            let parity = DAB.RS.parity((0..<110).map { sf[j + n * $0] })
            for k in 0..<10 { sf[j + n * (110 + k)] = parity[k] }
        }
        return (0..<5).map { Array(sf[($0 * 24 * n)..<(($0 + 1) * 24 * n)]) }
    }

    /// The PAD of one audio unit: 16 bytes of the dynamic label at a time, with a list of contents when a segment begins.
    private func nextPAD(_ s: Service) -> [UInt8] {
        if padQueue[s.subchannel, default: []].isEmpty, let text = s.text {
            let chars = Array(text.utf8)
            var queue: [(starts: Bool, bytes: [UInt8])] = []
            for (k, start) in stride(from: 0, to: chars.count, by: 16).enumerated() {
                let part = Array(chars[start..<min(start + 16, chars.count)])
                let first = k == 0, last = start + 16 >= chars.count
                var g: [UInt8] = [(first ? 0x40 : 0) | (last ? 0x20 : 0) | UInt8(part.count - 1), first ? 0x00 : UInt8(k << 4)] + part
                let c = DAB.crc(g)
                g += [UInt8(c >> 8), UInt8(c & 0xFF)]
                g += [UInt8](repeating: 0, count: (16 - g.count % 16) % 16)
                for (m, at) in stride(from: 0, to: g.count, by: 16).enumerated() { queue.append((m == 0, Array(g[at..<(at + 16)]))) }
            }
            padQueue[s.subchannel] = queue
        }
        guard let piece = padQueue[s.subchannel]?.first else { return [0x00, 0x00] }
        padQueue[s.subchannel]!.removeFirst()
        // Where a data group begins, a list of contents says: 16 bytes of the start of a dynamic label. Otherwise the
        // bytes continue what came before.
        let x = piece.starts ? [4 << 5 | 2, 0x00] + piece.bytes : piece.bytes
        return x.reversed() + [0x20, piece.starts ? 0x02 : 0x00]
    }

    /// The bits of one frame of 24 ms for each subchannel, coded, and the common interleaved frame they make.
    private func cif() -> [UInt8] {
        var out = (0..<DAB.cifBits).map { _ in UInt8(random() & 1) }
        for s in services {
            let p = DAB.Protection.equal(option: 0, level: 2, units: s.kbps / 8 * 6)!
            var frame: [UInt8]
            if s.plus {
                if waiting[s.subchannel, default: []].isEmpty { waiting[s.subchannel] = superframe(s) }
                frame = waiting[s.subchannel]!.removeFirst()
            } else {
                frame = bytes(3 * s.kbps)
            }
            var bits = DAB.bits(frame)
            for i in bits.indices { bits[i] ^= DAB.scramble[i] }
            var history = coded[s.subchannel, default: []]
            history.append(p.puncture(DAB.encode(bits)))
            if history.count > 16 { history.removeFirst() }
            coded[s.subchannel] = history
            // Bit i goes out delays[i % 16] frames late; until there are enough frames, nothing much goes out.
            for i in 0..<history.last!.count {
                let back = PlusStream.delays[i & 15]
                out[s.start * 64 + i] = history.count > back ? history[history.count - 1 - back][i] : 0
            }
        }
        return out
    }

    // MARK: The signal

    /// One frame: the null, the reference symbol, then the information turned onto the carriers.
    func frame() -> IQ {
        let bits = ficBits() + (0..<4).flatMap { _ in cif() }
        var out = IQ(re: [Float](repeating: 0, count: DAB.nullLength), im: [Float](repeating: 0, count: DAB.nullLength))
        var z = reference
        let setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))!
        defer { vDSP_destroy_fftsetup(setup) }
        for l in 0..<DAB.symbols {
            if l > 0 {
                let p = bits[((l - 1) * DAB.symbolBits)..<(l * DAB.symbolBits)]
                for n in 0..<DAB.carriers {
                    let b = (DAB.carrierOf[n] + DAB.useful) % DAB.useful
                    let qr: Float = p[p.startIndex + n] == 0 ? 1 : -1, qi: Float = p[p.startIndex + n + DAB.carriers] == 0 ? 1 : -1
                    let (a, c) = z[b]
                    let root = Float(2).squareRoot()
                    z[b] = ((a * qr - c * qi) / root, (a * qi + c * qr) / root)
                }
            }
            var re = [Float](repeating: 0, count: DAB.useful), im = re
            for k in -768...768 where k != 0 { let b = (k + DAB.useful) % DAB.useful; re[b] = z[b].0; im[b] = z[b].1 }
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                var x = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                vDSP_fft_zip(setup, &x, 1, 11, FFTDirection(FFT_INVERSE))
            } }
            let scale: Float = 1 / 40
            out.re += (re[(DAB.useful - DAB.guardLength)...] + re).map { $0 * scale }
            out.im += (im[(DAB.useful - DAB.guardLength)...] + im).map { $0 * scale }
        }
        return out
    }
}
