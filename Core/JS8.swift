import Accelerate
import Foundation

/// JS8, the mode of JS8Call: FT8's way of sending, with longer texts. Each frame is 79 tones of eight, sent in turns of 15
/// seconds at normal speed, 10 when fast and 30 when slow, and carries twelve characters. A message takes as many frames as
/// it needs, one per turn, and says which one is the first and which the last.
///
/// Finding and checking the frames is done here, in the same way as for FT8, with the numbers of JS8Tables. Reading what a
/// frame says is in JS8Text.
enum JS8 {
    enum Speed: String, CaseIterable {
        case normal = "Normal", fast = "Fast", slow = "Slow"

        /// Samples of one tone at `rate`.
        var each: Int { switch self { case .normal: 1_536; case .fast: 960; case .slow: 3_072 } }
        var period: Double { switch self { case .normal: 15; case .fast: 10; case .slow: 30 } }
        /// When the tones begin, after the turn has started.
        var delay: Double { self == .fast ? 0.2 : 0.5 }
        /// Hertz between two tones: 6.25 at normal speed.
        var spacing: Double { JS8.rate / Double(each) }
        var sync: [[Int]] { self == .normal ? JS8Tables.syncNormal : JS8Tables.syncOthers }
    }

    struct Frame: Equatable {
        /// Twelve characters of JS8Tables.frameAlphabet.
        var text: String
        /// 1 for the first frame of a message, 2 for the last, 4 for text packed without its usual first bits.
        var flags: Int
        /// Of the lowest tone, above the dial.
        var hz: Double
        /// As WSJT-X counts it: against all the noise in 2,500 Hz.
        var snr: Float
    }

    /// 48 kHz divided by five. At 8 kHz, as for FT8, the fast speed would need a Fourier transform of a size Accelerate
    /// doesn't have.
    static let rate = 9_600.0
    static let count = 79
    /// The audio where JS8Call puts its signals.
    static let low = 200.0, high = 3_000.0

    /// Whether tone `k` of the 79 belongs to a sync pattern: 7 of them, 29 carrying bits, 7, 29, and 7 at the end.
    static func isSync(_ k: Int) -> Bool { k % 36 < 7 }

    // MARK: Sending, for the demo and the tests

    /// The 87 bits of a frame: twelve characters of six bits, three flags, and a 12-bit checksum.
    static func payload(_ text: String, flags: Int) -> [UInt8]? {
        let letters = Array(text)
        guard letters.count == 12, (0..<8).contains(flags) else { return nil }
        var bits: [UInt8] = []
        for c in letters {
            guard let v = JS8Tables.frameAlphabet.firstIndex(of: c) else { return nil }
            for b in (0..<6).reversed() { bits.append(UInt8(v >> b & 1)) }
        }
        for b in (0..<3).reversed() { bits.append(UInt8(flags >> b & 1)) }
        let sum = check(bits)
        for b in (0..<12).reversed() { bits.append(UInt8(sum >> b & 1)) }
        return bits
    }

    /// The 79 tones of a frame.
    static func tones(_ text: String, flags: Int, speed: Speed) -> [Int]? {
        guard let p = payload(text, flags: flags) else { return nil }
        let c = codeword(p)
        var out: [Int] = [], bit = 0
        for k in 0..<count {
            if isSync(k) { out.append(speed.sync[k / 36][k % 36]) } else { out.append(Int(c[bit]) << 2 | Int(c[bit + 1]) << 1 | Int(c[bit + 2])); bit += 3 }
        }
        return out
    }

    /// Frames one after the other, one per turn, each beginning `delay` after its turn, with the lowest tone at `hz`.
    static func sound(_ frames: [(text: String, flags: Int)], hz: Double, speed: Speed, rate: Double = rate) -> [Float] {
        let each = Int((rate / speed.spacing).rounded()), turn = Int(speed.period * rate), lead = Int(speed.delay * rate)
        var out = [Float](repeating: 0, count: turn * frames.count), phase = 0.0
        for (n, f) in frames.enumerated() {
            guard let tones = tones(f.text, flags: f.flags, speed: speed) else { continue }
            for (k, tone) in tones.enumerated() {
                let step = 2 * .pi * (hz + Double(tone) * speed.spacing) / rate
                for i in 0..<each {
                    phase += step
                    out[n * turn + lead + k * each + i] = Float(sin(phase))
                }
            }
        }
        return out
    }

    // MARK: Checking

    /// The CRC with polynomial 0xC06 that JS8 puts behind its 75 bits, over those bits and 13 zeros, then mixed with 42.
    static func check(_ bits: [UInt8]) -> Int {
        var r = 0
        for i in 0..<88 {
            let high = r & 0x800 != 0
            r = (r << 1 | (i < 75 ? Int(bits[i]) : 0)) & 0xFFF
            if high { r ^= 0xC06 }
        }
        return r ^ 42
    }

    /// For each check bit, which message bits it adds up.
    private static let matrix: [[Int]] = JS8Tables.generator.map { row in
        var on: [Int] = [], column = 0
        for c in row {
            let v = Int(String(c), radix: 16)!
            for b in (0..<4).reversed() where column < 87 { if v >> b & 1 == 1 { on.append(column) }; column += 1 }
        }
        return on
    }
    /// 87 check bits, then the 87 bits of the message.
    static func codeword(_ payload: [UInt8]) -> [UInt8] {
        matrix.map { $0.reduce(UInt8(0)) { $0 ^ payload[$1] } } + payload
    }

    /// For each check, its bits and where the check is among each bit's three.
    private static let members: [[(bit: Int, slot: Int)]] = {
        var out = [[(bit: Int, slot: Int)]](repeating: [], count: 87)
        for (bit, checks) in JS8Tables.checks.enumerated() { for (slot, c) in checks.enumerated() { out[c].append((bit, slot)) } }
        return out
    }()

    /// Belief propagation: each bit and each check tell each other, in turns, how sure they are, until all checks agree.
    /// `llr` is positive where a bit is more likely 1. The 87 message bits, or nil.
    static func repair(_ llr: [Float], rounds: Int = 40) -> [UInt8]? {
        var toCheck = [Float](repeating: 0, count: 174 * 3), toBit = toCheck, bits = [UInt8](repeating: 0, count: 174)
        for i in 0..<174 { for s in 0..<3 { toCheck[i * 3 + s] = llr[i] } }
        for _ in 0..<rounds {
            for m in members {
                let t = m.map { tanh(-toCheck[$0.bit * 3 + $0.slot] / 2) }
                for (j, e) in m.enumerated() {
                    var product: Float = 1
                    for (k, v) in t.enumerated() where k != j { product *= v }
                    toBit[e.bit * 3 + e.slot] = -2 * atanh(max(-0.999_999, min(0.999_999, product)))
                }
            }
            for i in 0..<174 {
                let total = llr[i] + toBit[i * 3] + toBit[i * 3 + 1] + toBit[i * 3 + 2]
                bits[i] = total > 0 ? 1 : 0
                for s in 0..<3 { toCheck[i * 3 + s] = total - toBit[i * 3 + s] }
            }
            if members.allSatisfy({ m in m.reduce(UInt8(0)) { $0 ^ bits[$1.bit] } == 0 }) { return Array(bits[87...]) }
        }
        return nil
    }

    /// The frame in a repaired payload, if its checksum agrees.
    static func frame(_ payload: [UInt8]) -> (text: String, flags: Int)? {
        guard payload.count == 87, payload.contains(1) else { return nil }
        var sum = 0
        for b in payload[75...] { sum = sum << 1 | Int(b) }
        guard sum == check(payload) else { return nil }
        var text = ""
        for w in 0..<12 { text.append(JS8Tables.frameAlphabet[payload[w * 6..<w * 6 + 6].reduce(0) { $0 << 1 | Int($1) }]) }
        return (text, Int(payload[72]) << 2 | Int(payload[73]) << 1 | Int(payload[74]))
    }

    // MARK: Receiving

    /// The frames in one turn of `x`, at `rate`, beginning when the turn does.
    static func decode(_ x: [Float], speed: Speed) -> [Frame] {
        let each = speed.each, step = each / 2, size = each * 2, bin = rate / Double(size)
        let lowBin = Int(low / bin), bins = Int(high / bin) - lowBin
        let steps = x.count / step
        guard steps > 40, let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self) else { return [] }
        // Power in dB, every half tone and every half symbol. A window over two symbols makes the half tones.
        let window = (0..<size).map { Float(pow(sin(.pi * Double($0) / Double(size)), 2)) }
        let padded = [Float](repeating: 0, count: size - step) + x + [Float](repeating: 0, count: size), zeros = [Float](repeating: 0, count: size)
        var level = [Float](repeating: -120, count: steps * bins), power = [Float](repeating: 0, count: bins)
        for t in 0..<steps {
            let (re, im) = dft.transform(real: vDSP.multiply(padded[(t * step)..<(t * step + size)], window), imaginary: zeros)
            for f in 0..<bins {
                let p = re[lowBin + f] * re[lowBin + f] + im[lowBin + f] * im[lowBin + f] + 1e-12
                level[t * bins + f] = 10 * log10(p)
                power[f] += p
            }
        }
        func at(_ t: Int, _ f: Int) -> Float { t >= 0 && t < steps && f >= 0 && f < bins ? level[t * bins + f] : -120 }

        // Where the sync tones stand out of the other seven, beginning up to 1.5 seconds early or 2.5 late.
        let sync = speed.sync, expected = Int(speed.delay * rate) / step
        let earliest = expected - Int(1.5 * rate) / step, latest = min(expected + Int(2.5 * rate) / step, steps - 2 * 50)
        var found: [(score: Float, t: Int, f: Int)] = []
        for t in earliest...max(earliest, latest) {
            for f in 0..<(bins - 14) {
                var sum: Float = 0, n = 0
                for b in 0..<3 {
                    for j in 0..<7 {
                        let time = t + 2 * (36 * b + j)
                        guard time >= 0, time < steps else { continue }
                        let row = time * bins + f
                        var others: Float = 0
                        for k in 0..<8 { others += level[row + 2 * k] }
                        let tone = level[row + 2 * sync[b][j]]
                        sum += tone - (others - tone) / 7
                        n += 1
                    }
                }
                if n >= 14, sum / Float(n) > 2.5 { found.append((sum / Float(n), t, f)) }
            }
        }
        var candidates: [(t: Int, f: Int)] = []
        for c in found.sorted(by: { $0.score > $1.score }) where !candidates.contains(where: { abs($0.t - c.t) < 4 && abs($0.f - c.f) < 4 }) {
            candidates.append((c.t, c.f))
            if candidates.count == 120 { break }
        }

        // The noise, for the strength: the quieter part of the band around each frequency.
        let average = power.map { $0 / Float(steps) }
        func noise(_ f: Int) -> Float {
            let near = average[max(0, f - 40)..<min(bins, f + 56)].sorted()
            return near[near.count / 10]
        }

        var out: [Frame] = []
        for c in candidates {
            // What each data tone says about its three bits: the loudest tone with the bit set against the loudest without.
            var llr: [Float] = []
            for k in 0..<count where !isSync(k) {
                let s = (0..<8).map { at(c.t + 2 * k, c.f + 2 * $0) }
                for b in 0..<3 {
                    let mask = 4 >> b
                    var one: Float = -.infinity, zero: Float = -.infinity
                    for (tone, v) in s.enumerated() { if tone & mask != 0 { one = max(one, v) } else { zero = max(zero, v) } }
                    llr.append(one - zero)
                }
            }
            let mean = llr.reduce(0, +) / Float(llr.count), variance = llr.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(llr.count)
            guard variance > 0 else { continue }
            let scale = (24 / variance).squareRoot()
            guard let payload = repair(llr.map { $0 * scale }), let frame = frame(payload), !out.contains(where: { $0.text == frame.text }) else { continue }
            // Strength: what arrived on the tones really sent, against the noise.
            let sent = tones(frame.text, flags: frame.flags, speed: speed) ?? []
            var signal: Float = 0, n: Float = 0
            for (k, tone) in sent.enumerated() where c.t + 2 * k < steps && c.t + 2 * k >= 0 {
                signal += pow(10, at(c.t + 2 * k, c.f + 2 * tone) / 10); n += 1
            }
            let ratio = signal / max(n, 1) / max(noise(c.f), 1e-12)
            let snr = dB(max(ratio - 1, 0.02)) - 25.5 - Float(10 * log10(6.25 / speed.spacing))
            out.append(Frame(text: frame.text, flags: frame.flags, hz: Double(lowBin + c.f) * bin, snr: snr.rounded()))
        }
        return out
    }
}
