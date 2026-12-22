import Accelerate
import Foundation

/// How the Russian Meteor-M weather satellites send their pictures (LRPT): 72,000 symbols a second, two bits each,
/// the second one half a symbol late. Every bit is sent twice in disguise (convolutional code), every 1,020 bytes
/// carry 128 more for repairs (Reed-Solomon). Written from the CCSDS standards; layout details compared with
/// meteor_decode by dbdexter-dev (MIT licence).
enum LRPT {
    static let rate = 192_000.0, symbols = 72_000.0
    static let sync: UInt32 = 0x1ACF_FC1D
    /// Coded bits in one frame: 1,024 bytes, twice.
    static let frame = 16_384

    /// The two coded bits for a register holding the newest bit on top and the six before it.
    static let coded: [(Bool, Bool)] = (0..<128).map { (($0 & 0x79).nonzeroBitCount % 2 == 1, ($0 & 0x5B).nonzeroBitCount % 2 == 1) }

    /// Makes long runs of equal bits impossible. The same again undoes it.
    static let scramble: [UInt8] = {
        var state: UInt8 = 0xFF
        return (0..<255).map { _ in
            var out: UInt8 = 0
            for _ in 0..<8 {
                out = out << 1 | state & 1
                let new = (state >> 7 ^ state >> 5 ^ state >> 3 ^ state) & 1
                state = state >> 1 | new << 7
            }
            return out
        }
    }()

    /// The pulse shape, the same in the satellite and here. `t` in symbols.
    static func pulse(_ t: Double) -> Double {
        let a = 0.6
        if abs(t) < 1e-9 { return 1 - a + 4 * a / .pi }
        if abs(abs(t) - 1 / (4 * a)) < 1e-9 { return a / 2.0.squareRoot() * ((1 + 2 / .pi) * sin(.pi / (4 * a)) + (1 - 2 / .pi) * cos(.pi / (4 * a))) }
        return (sin(.pi * t * (1 - a)) + 4 * a * t * cos(.pi * t * (1 + a))) / (.pi * t * (1 - 16 * a * a * t * t))
    }
}

/// Recovers the satellite's frequency, symbol clock and bits.
///
/// Squared, such a signal has two sharp lines, exactly the symbol rate above and below twice its frequency.
/// Their place gives the frequency, their phases the carrier's phase and the clock, without any loop that could lose lock.
final class LRPTReceiver {
    /// How far above chance the lines have to stand. Noise alone, with and without carriers in it, reached 5.3 in 16,000 tries.
    static let present: Float = 6
    private static let chunk = 1_920                // 10 ms, 720 symbols
    private static let reach = 4                    // chunks on either side that are averaged
    private static let phases = 32, span = 8, pad = 16

    private let matched: (FIR, FIR)
    private let coarse = Spectrum(16_384)
    private var input = IQ()
    private var recent = IQ()                       // the last 0.2 s, to find the signal
    private var untilSearch = 0
    private var hint: Double?                       // where it seemed to be at the last look
    private(set) var offset: Double?                // of the signal from where it should be, Hz
    /// Seconds since it was last there.
    private(set) var quiet = 0.0
    private var turn = 0.0                          // phase of the oscillator that takes the offset away
    private var chunks: [(re: [Float], im: [Float], up: (Double, Double), down: (Double, Double))] = []
    private var history = IQ()                      // samples still needed for interpolation
    private var upPhase = 0.0, downPhase = 0.0, started = false
    /// How much the lines turn against each other in each chunk, because no two clocks run alike. Tests set it.
    var drift = 0.0
    private var next = 0.0                          // where the next symbol is, in samples from the start of the current chunk
    private var loudness: Float = 0
    /// How clean the symbols are: their distance from the ideal, in dB. Below about 2 nothing can be read.
    private(set) var quality: Float = 0

    private static let interpolator: [[Float]] = (0...phases).map { p in
        let f = Double(p) / Double(phases)
        let h = (0..<span).map { k -> Double in
            let x = Double(k - span / 2 + 1) - f
            return (x == 0 ? 1 : sin(.pi * x) / (.pi * x)) * pow(cos(.pi * x / Double(span + 1)), 2)
        }
        let sum = h.reduce(0, +)
        return h.map { Float($0 / sum) }
    }

    init() {
        let h = (-32...32).map { LRPT.pulse(Double($0) * LRPT.symbols / LRPT.rate) }, sum = h.reduce(0, +)
        let taps = h.map { Float($0 / sum) }
        matched = (FIR(taps), FIR(taps))
    }

    /// Whether a Meteor satellite is in `z`, how far off its frequency, and how far above chance it stands out.
    static func find(_ x: IQ, _ fft: Spectrum) -> (offset: Double, strength: Float) {
        // Bursts of noise would outweigh everything else, so every 2.5 ms count the same.
        var z = x
        for a in stride(from: 0, to: x.count, by: 480) {
            let r = a..<min(a + 480, x.count), k = 1 / max(1e-20, vDSP.meanSquare(x.re[r]) + vDSP.meanSquare(x.im[r])).squareRoot()
            for i in r { z.re[i] = x.re[i] * k; z.im[i] = x.im[i] * k }
        }
        let squared = IQ(re: vDSP.subtract(vDSP.multiply(z.re, z.re), vDSP.multiply(z.im, z.im)), im: vDSP.multiply(2, vDSP.multiply(z.re, z.im)))
        var p = fft.power(squared)
        let size = fft.size, bin = LRPT.rate / Double(size), line = Int((LRPT.symbols / bin).rounded()), half = size / 2
        // Steady carriers make lines of their own when squared: each at twice its frequency, each pair at the sum.
        // The satellite spreads its power evenly, so whatever sticks out of the plain spectrum isn't the satellite.
        let plain = fft.power(z), usual = plain[(half - size / 4)..<(half + size / 4)].sorted()[size / 4]
        var carriers: [Int] = []
        for k in 1..<(size - 1) where plain[k] > usual * 12 && plain[k] >= plain[k - 1] && plain[k] > plain[k + 1] { carriers.append(k) }
        carriers = Array(carriers.sorted { plain[$0] > plain[$1] }.prefix(40))
        for (n, a) in carriers.enumerated() {
            for b in carriers[n...] {
                let at = ((a + b - size) % size + size + half) % size
                for k in (at - 5)...(at + 5) { p[(k + size) % size] = 0 }
            }
        }
        let range = Int(9_000 / bin)            // the satellite moves at 7 km/s, which shifts it by up to 3.5 kHz
        // Judged by the middle of the values, which a few strong lines can't move.
        func middle(_ side: Int) -> Float { p[(half + side - range)...(half + side + range)].sorted()[range] }
        let upper = middle(line), lower = middle(-line)
        guard upper > 0, lower > 0 else { return (0, 0) }
        // Both lines have to be there.
        var best: (Int, Float) = (0, 0)
        for k in -range...range {
            let s = min(p[half + k + line] / upper, p[half + k - line] / lower)
            if s > best.1 { best = (k, s) }
        }
        // Between two bins, the neighbours say where the line really is.
        func both(_ k: Int) -> Double { Double((p[half + k + line] * p[half + k - line]).squareRoot()) }
        let l = both(best.0 - 1).squareRoot(), c = both(best.0).squareRoot(), r = both(best.0 + 1).squareRoot()
        let fine = c > 0 ? 0.5 * (r - l) / max(1e-30, 2 * c - l - r + c * 1e-6) : 0
        return ((Double(best.0) + max(-0.5, min(0.5, fine))) * bin / 2, best.1)
    }

    /// Takes samples at 192 kHz with the satellite's nominal frequency at zero; gives soft bits in the order they were sent.
    func process(_ x: IQ) -> [Float] {
        let y = IQ(re: matched.0(x.re), im: matched.1(x.im))
        recent.re += y.re; recent.im += y.im
        let keep = 38_400
        let old = recent.count - keep
        if old > 0 { recent.re.removeFirst(old); recent.im.removeFirst(old) }
        untilSearch -= y.count
        quiet += Double(y.count) / LRPT.rate
        if untilSearch <= 0, recent.count == keep {
            let f = Self.find(recent, coarse)
            if f.strength > Self.present { quiet = 0 }
            if offset == nil {
                // Chance can do it once, but hardly twice in a row at the same spot.
                if f.strength > Self.present, let hint, abs(hint - f.offset) < 150 { offset = f.offset; started = false; chunks = []; drift = 0 }
                hint = f.strength > Self.present ? f.offset : nil
                untilSearch = 38_400
            } else {
                // The phases follow small changes by themselves. This is only for a signal that went and came back.
                if f.strength > 12, abs(f.offset - offset!) > 40 { offset = f.offset; started = false; chunks = []; drift = 0 }
                untilSearch = 96_000
            }
        }
        guard offset != nil else { input = IQ(); return [] }
        input.re += y.re; input.im += y.im
        var out: [Float] = []
        while input.count >= Self.chunk {
            take(IQ(re: Array(input.re[..<Self.chunk]), im: Array(input.im[..<Self.chunk])))
            input.re.removeFirst(Self.chunk); input.im.removeFirst(Self.chunk)
            if chunks.count == 2 * Self.reach + 2 { out += symbols() }
        }
        return out
    }

    func reset() { offset = nil; hint = nil; started = false; chunks = []; drift = 0; quality = 0; untilSearch = 0 }

    /// Takes the offset away and measures both lines.
    private func take(_ x: IQ) {
        let n = x.count, step = -2 * Double.pi * offset! / LRPT.rate
        var re = x.re, im = x.im, up = (0.0, 0.0), down = (0.0, 0.0)
        var angle = [Float](repeating: 0, count: n), s = angle, c = angle, start = Float(turn), inc = Float(step), length = Int32(n)
        vDSP_vramp(&start, &inc, &angle, 1, vDSP_Length(n))
        vvsincosf(&s, &c, angle, &length)
        turn = (turn + step * Double(n)).truncatingRemainder(dividingBy: 2 * .pi)
        vDSP_vmmsb(x.re, 1, c, 1, x.im, 1, s, 1, &re, 1, vDSP_Length(n))
        vDSP_vmma(x.re, 1, s, 1, x.im, 1, c, 1, &im, 1, vDSP_Length(n))
        // 72,000 / 192,000 is 3/8, so the lines repeat every eight samples.
        var sums = [(Double, Double)](repeating: (0, 0), count: 8)
        for i in 0..<n {
            let a = Double(re[i]), b = Double(im[i])
            sums[i & 7].0 += a * a - b * b; sums[i & 7].1 += 2 * a * b
        }
        for k in 0..<8 {
            let w = 2 * Double.pi * 3 / 8 * Double(k), c = cos(w), s = sin(w), (a, b) = sums[k]
            up.0 += a * c + b * s; up.1 += b * c - a * s
            down.0 += a * c - b * s; down.1 += b * c + a * s
        }
        chunks.append((re, im, up, down))
    }

    /// Reads the chunk in the middle of those kept, with its neighbours' help.
    private func symbols() -> [Float] {
        let mid = Self.reach
        func turned(_ a: (Double, Double), by p: Double) -> (Double, Double) { (a.0 * cos(p) - a.1 * sin(p), a.0 * sin(p) + a.1 * cos(p)) }
        // How both lines turn from chunk to chunk: together if the frequency is off, against each other if the clock is.
        var common = (0.0, 0.0)
        for k in 1...(2 * mid) {
            for (a, b, d) in [(chunks[k].up, chunks[k - 1].up, -drift), (chunks[k].down, chunks[k - 1].down, drift)] {
                let t = turned((a.0 * b.0 + a.1 * b.1, a.1 * b.0 - a.0 * b.1), by: -d)
                common.0 += t.0; common.1 += t.1
            }
        }
        let slope = atan2(common.1, common.0)
        var up = (0.0, 0.0), down = (0.0, 0.0)
        for k in 0...(2 * mid) {
            let u = turned(chunks[k].up, by: -(slope - drift) * Double(k - mid)), d = turned(chunks[k].down, by: -(slope + drift) * Double(k - mid))
            up.0 += u.0; up.1 += u.1; down.0 += d.0; down.1 += d.1
        }
        func near(_ p: Double, _ expected: Double) -> Double { p + 2 * .pi * ((expected - p) / (2 * .pi)).rounded() }
        var u = atan2(up.1, up.0), d = atan2(down.1, down.0)
        if started {
            let eu = upPhase + slope - drift, ed = downPhase + slope + drift
            u = near(u, eu); d = near(d, ed)
            // 1 is a clock 0.02 % off, more than any is. Noise would carry it further: to half a turn, which looks the same as
            // none but spoils every symbol, and at last to samples that aren't there.
            drift = max(-1, min(1, drift + 0.02 * ((d - ed) - (u - eu)) / 2))
        }
        upPhase = u; downPhase = d
        let n = Self.chunk, pad = Self.pad, perSymbol = LRPT.rate / LRPT.symbols
        let phase = (u + d) / 4, phaseStep = slope / 2 / Double(n)
        let late = (d - u) / (4 * .pi) * perSymbol, clockStep = drift / (2 * .pi) * perSymbol / Double(n)
        if !started { started = true; next = late + perSymbol * (-late / perSymbol).rounded(.up); history = IQ(re: [Float](repeating: 0, count: pad), im: [Float](repeating: 0, count: pad)) }

        // Samples from a little before this chunk until a little after it.
        let here = chunks[mid], after = chunks[mid + 1]
        let re = history.re + here.re + after.re[..<pad], im = history.im + here.im + after.im[..<pad]
        history = IQ(re: Array(here.re[(n - pad)...]), im: Array(here.im[(n - pad)...]))
        chunks.removeFirst()
        func value(_ t: Double, _ v: [Float]) -> Float {
            let p = t + Double(pad), i = Int(p.rounded(.down)), h = Self.interpolator[Int(((p - Double(i)) * Double(Self.phases)).rounded())]
            var s: Float = 0
            for k in 0..<Self.span { s += h[k] * v[i - Self.span / 2 + 1 + k] }
            return s
        }
        var out: [Float] = []
        out.reserveCapacity(1_450)
        // A chunk holds exactly 720 symbols, so the same raster applies to each, moved by what the clock is late.
        var t = late + perSymbol * ((next - late) / perSymbol).rounded()
        while t < Double(n) - 1e-6 {
            let exact = t + clockStep * (t - Double(n) / 2)
            for (k, at) in [exact, exact + perSymbol / 2].enumerated() {
                let p = phase + phaseStep * (at - Double(n) / 2), c = Float(cos(p)), s = Float(sin(p))
                let a = value(at, re), b = value(at, im)
                out.append(k == 0 ? a * c + b * s : b * c - a * s)
            }
            t += perSymbol
        }
        next = t - Double(n)
        // New samples are taken with a slightly better frequency, so that the Doppler shift never gets ahead.
        offset! += 0.05 * slope / (4 * .pi) / (Double(n) / LRPT.rate)

        let size = vDSP.meanMagnitude(out)
        loudness = loudness == 0 ? size : loudness * 0.9 + size * 0.1
        if loudness > 0 { vDSP.divide(out, loudness, result: &out) }
        let power = vDSP.meanSquare(out), mean = vDSP.meanMagnitude(out)
        quality = quality * 0.95 + dB(mean * mean / max(power - mean * mean, 1e-4)) * 0.05
        return out
    }
}

/// Finds the frames in the bits, repairs them and takes the packets out.
final class LRPTFrames {
    struct Packet: Equatable { var channel: Int, count: Int, data: [UInt8] }

    private(set) var good = 0, bad = 0
    private let emit: (Packet) -> Void
    private var bits: [Float] = []                  // as received
    private var plain: [Float] = []                 // each bit compared with the one before on the same rail
    private var lock: (compared: Bool, swapped: Bool, misses: Int)?
    private var pending: [UInt8] = [], counter = -1

    init(emit: @escaping (Packet) -> Void) { self.emit = emit }

    /// The marker at the start of each frame as it looks on the air, without the part that depends on what came before.
    private static let marker: [(Float, Float)] = {
        var state = 0
        return (0..<32).map { i in
            let r = Int(LRPT.sync >> (31 - i) & 1) << 6 | state
            state = r >> 1
            return (LRPT.coded[r].0 ? 1 : -1, LRPT.coded[r].1 ? 1 : -1)
        }
    }()

    func feed(_ x: [Float]) {
        for v in x {
            let n = bits.count, before = n > 1 ? bits[n - 2] : 0
            bits.append(v)
            // Turning by half a circle changes both, so the product stays right whatever the phase.
            plain.append((v < 0) == (before < 0) ? min(abs(v), abs(before)) : -min(abs(v), abs(before)))
        }
        while step() {}
    }

    func reset() { bits = []; plain = []; lock = nil; pending = []; counter = -1 }

    /// How well the marker fits at `at`, from 0 to 1, and the sign of either rail there.
    private func fit(_ v: UnsafeBufferPointer<Float>, _ at: Int, _ swapped: Bool) -> (Float, Float, Float) {
        var a: Float = 0, b: Float = 0, size: Float = 0
        for i in 6..<32 {
            let m = Self.marker[i], x = v[at + 2 * i], y = v[at + 2 * i + 1]
            a += x * (swapped ? m.1 : m.0); b += y * (swapped ? m.0 : m.1)
            size += abs(x) + abs(y)
        }
        return size > 0 ? ((abs(a) + abs(b)) / size, a < 0 ? -1 : 1, b < 0 ? -1 : 1) : (0, 1, 1)
    }

    private func drop(_ n: Int) { bits.removeFirst(n); plain.removeFirst(n) }

    private func step() -> Bool {
        let frame = LRPT.frame, slack = 4
        guard var l = lock else {
            // Two markers in a row, one frame apart, can't be chance.
            guard bits.count >= 2 * frame + 64 else { return false }
            var best: (Float, Int, Bool, Bool) = (0, 0, false, false)
            for compared in [true, false] {
                (compared ? plain : bits).withUnsafeBufferPointer { v in
                    for swapped in [false, true] { for at in 0..<frame {
                        let first = fit(v, at, swapped).0
                        guard first > 0.35 else { continue }
                        let f = (first + fit(v, at + frame, swapped).0) / 2
                        if f > best.0 { best = (f, at, compared, swapped) }
                    } }
                }
            }
            guard best.0 > 0.5 else { drop(frame); return true }
            lock = (best.2, best.3, 0)
            // The frame begins `slack` bits further on, so that there is room to follow small slips.
            if best.1 >= slack { drop(best.1 - slack) } else { drop(best.1 + frame - slack) }
            return true
        }
        guard bits.count >= frame + 64 + 2 * slack else { return false }
        let (at, fitting, first, second) = (l.compared ? plain : bits).withUnsafeBufferPointer { v -> (Int, Float, Float, Float) in
            let at = (0...2 * slack).max { fit(v, $0, l.swapped).0 - abs(Float($0 - slack)) * 0.02 < fit(v, $1, l.swapped).0 - abs(Float($1 - slack)) * 0.02 }!
            let f = fit(v, at, l.swapped)
            return (at, f.0, f.1, f.2)
        }
        // The frame and the first six bits of the next marker, which are known.
        var soft = Array(bits[(at + 64)..<(at + frame + 12)])
        for i in stride(from: 0, to: soft.count, by: 2) {
            let x = soft[i] * (l.compared ? 1 : first), y = soft[i + 1] * (l.compared ? 1 : second)
            soft[i] = l.swapped ? y : x; soft[i + 1] = l.swapped ? x : y
        }
        var bytes = Self.viterbi(soft, compared: l.compared)
        for i in bytes.indices { bytes[i] ^= LRPT.scramble[i % 255] }
        if ReedSolomon.repair(&bytes) != nil {
            good += 1; l.misses = 0
            open(Array(bytes[..<892]))
        } else {
            bad += 1; l.misses += 1; pending = []; counter = -1
        }
        lock = l.misses < 12 ? l : nil
        drop(frame + (fitting > 0.45 ? at - slack : 0))
        return true
    }

    /// The most likely bits behind a frame's coded ones, between two markers that are known.
    ///
    /// Where a rail says one by changing (`compared`), that is undone in the same search, with the rail's last position
    /// as part of the state. Comparing bits beforehand would double the noise, which costs about 2 dB.
    static func viterbi(_ soft: [Float], compared: Bool) -> [UInt8] {
        let steps = soft.count / 2, tail = 6, rails = compared ? 4 : 1, count = 64 * rails
        var score = [Float](repeating: -1e9, count: count), new = score
        var choice = [UInt8](repeating: 0, count: steps * count)
        // The state holds the last six bits, newest on top, times four, plus both rails' positions.
        func state(_ bits: UInt32) -> Int { (0..<6).reduce(0) { $0 | Int(bits >> UInt32($1) & 1) << (5 - $1) } }
        for k in 0..<rails { score[state(LRPT.sync & 0x3F) * rails + k] = 0 }
        let coded = LRPT.coded.map { ($0.0 ? 2 : 0) | ($0.1 ? 1 : 0) }
        coded.withUnsafeBufferPointer { coded in choice.withUnsafeMutableBufferPointer { choice in soft.withUnsafeBufferPointer { soft in
            for i in 0..<steps {
                let x = soft[2 * i], y = soft[2 * i + 1], row = i * count
                score.withUnsafeBufferPointer { old in new.withUnsafeMutableBufferPointer { new in
                    withUnsafeTemporaryAllocation(of: Float.self, capacity: 4) { gain in
                        gain[0] = -x - y; gain[1] = -x + y; gain[2] = x - y; gain[3] = x + y
                        for s in 0..<64 {
                            // State s came from (s << 1 | either) & 63 with its newest bit s >> 5.
                            let p = s << 1 & 63, r = (s >> 5) << 6 | p, c0 = coded[r], c1 = coded[r | 1]
                            if compared {
                                for k in 0..<4 {
                                    let a = old[p * 4 + (k ^ c0)], b = old[(p | 1) * 4 + (k ^ c1)], n = s * 4 + k
                                    new[n] = max(a, b) + gain[k]; choice[row + n] = b > a ? 1 : 0
                                }
                            } else {
                                let a = old[p] + gain[c0], b = old[p | 1] + gain[c1]
                                new[s] = max(a, b); choice[row + s] = b > a ? 1 : 0
                            }
                        }
                    }
                } }
                swap(&score, &new)
            }
        } } }
        var s = state(LRPT.sync >> 26), k = (0..<rails).max { score[s * rails + $0] < score[s * rails + $1] }!
        var out = [UInt8](repeating: 0, count: (steps - tail) / 8)
        for i in stride(from: steps - 1, through: 0, by: -1) {
            if i < steps - tail, s >> 5 == 1 { out[i / 8] |= 0x80 >> UInt8(i % 8) }
            let from = Int(choice[i * count + s * rails + k]), r = (s >> 5) << 6 | (s << 1 & 63) | from
            if compared { k ^= coded[r] }
            s = r & 63
        }
        return out
    }

    /// One repaired frame: packets follow each other without regard for where frames end.
    private func open(_ f: [UInt8]) {
        guard f[0] >> 6 == 1, f[1] & 0x3F != 63 else { return }      // 63 is padding
        let now = Int(f[2]) << 16 | Int(f[3]) << 8 | Int(f[4]), first = Int(f[8] & 7) << 8 | Int(f[9]), data = f[10...]
        let follows = counter >= 0 && now == (counter + 1) & 0xFF_FFFF
        counter = now
        if !follows { pending = [] }
        if pending.isEmpty {
            guard first < data.count else { return }
            pending = Array(data[(10 + first)...])
        } else { pending += data }
        while pending.count >= 6 {
            let size = (Int(pending[4]) << 8 | Int(pending[5])) + 7
            guard size <= 2_100 else { pending = []; return }
            guard pending.count >= size else { return }
            let p = pending
            if size > 14 {
                // Bytes 6 to 13 say when it was made, by the satellite's clock.
                emit(Packet(channel: Int(p[0] & 7) << 8 | Int(p[1]), count: Int(p[2] & 0x3F) << 8 | Int(p[3]), data: Array(p[14..<size])))
            }
            pending.removeFirst(size)
        }
    }
}

/// Repairs up to 16 wrong bytes in each 255 (CCSDS 131.0: 223 of data, 32 for repair, four blocks interwoven).
enum ReedSolomon {
    // Powers of the eleventh power of the field's generator, which is what the standard counts in.
    private static let (power, log): ([Int], [Int]) = {
        func times(_ a: Int, _ b: Int) -> Int {
            var a = a, b = b, r = 0
            while b > 0 { if b & 1 == 1 { r ^= a }; a <<= 1; if a > 255 { a ^= 0x187 }; b >>= 1 }
            return r
        }
        let base = (0..<11).reduce(1) { a, _ in times(a, 2) }
        var p = [1], l = [Int](repeating: 0, count: 256)
        for i in 1..<255 { p.append(times(p[i - 1], base)) }
        for i in 0..<255 { l[p[i]] = i }
        return (p + p + p, l)
    }()
    private static let first = 112
    private static func mul(_ a: Int, _ b: Int) -> Int { a == 0 || b == 0 ? 0 : power[log[a] + log[b]] }
    private static func div(_ a: Int, _ b: Int) -> Int { a == 0 ? 0 : power[log[a] + 255 - log[b]] }
    /// The value of a polynomial, constant term first, at power `e`.
    private static func value(_ p: [Int], _ e: Int) -> Int { p.indices.reduce(0) { $0 ^ (p[$1] == 0 ? 0 : power[(log[p[$1]] + e * $1) % 255]) } }

    /// Repairs a frame of 1,020 bytes in place and says how many were wrong, or nothing if there were too many.
    static func repair(_ frame: inout [UInt8]) -> Int? {
        var total = 0
        for k in 0..<4 {
            var block = (0..<255).map { Int(frame[$0 * 4 + k]) }
            guard let n = fix(&block) else { return nil }
            if n > 0 { for i in 0..<255 { frame[i * 4 + k] = UInt8(block[i]) } }
            total += n
        }
        return total
    }

    private static func fix(_ b: inout [Int]) -> Int? {
        let s = (0..<32).map { i in b.reduce(0) { mul($0, power[first + i]) ^ $1 } }
        guard s.contains(where: { $0 != 0 }) else { return 0 }
        // Berlekamp and Massey's way to the polynomial whose roots tell the places.
        var now = [1], old = [1], size = 0, gap = 1, last = 1
        for n in 0..<32 {
            var d = s[n]
            for i in 1...max(1, size) where i < now.count && i <= size { d ^= mul(now[i], s[n - i]) }
            if d == 0 { gap += 1; continue }
            let f = div(d, last), shifted = [Int](repeating: 0, count: gap) + old.map { mul($0, f) }
            var sum = now + [Int](repeating: 0, count: max(0, shifted.count - now.count))
            for i in shifted.indices { sum[i] ^= shifted[i] }
            if 2 * size <= n { old = now; size = n + 1 - size; last = d; gap = 1 } else { gap += 1 }
            now = sum
        }
        guard size <= 16 else { return nil }
        let places = (0..<255).filter { value(now, 255 - $0) == 0 }          // counted from the last byte
        guard places.count == size else { return nil }
        var omega = [Int](repeating: 0, count: 32)
        for i in 0..<32 { for j in 0..<min(now.count, i + 1) { omega[i] ^= mul(now[j], s[i - j]) } }
        let slope = (1..<max(2, now.count)).map { $0 % 2 == 1 && $0 < now.count ? now[$0] : 0 }
        for p in places {
            let below = value(slope, 255 - p)
            guard below != 0 else { return nil }
            b[254 - p] ^= mul(div(value(omega, 255 - p), below), power[(255 * first - (first - 1) * p) % 255])
        }
        return size
    }

    /// The 32 bytes that protect 223.
    static func parity(_ data: [UInt8]) -> [UInt8] {
        var r = [Int](repeating: 0, count: 32)
        for d in data {
            let f = Int(d) ^ r[0]
            r.removeFirst(); r.append(0)
            for i in 0..<32 { r[i] ^= mul(f, generator[i]) }
        }
        return r.map(UInt8.init)
    }
    /// The generator polynomial below its leading one, highest power first.
    private static let generator: [Int] = {
        var g = [1]
        for i in 0..<32 { var n = g + [0]; for k in g.indices { n[k + 1] ^= mul(g[k], power[first + i]) }; g = n }
        return Array(g.dropFirst())
    }()
}

/// Everything from the satellite's signal to the finished picture.
final class WeatherSatellite: Decoder {
    struct State: Equatable {
        /// How clean the symbols are, dB.
        var quality: Float = 0
        var frames = 0, lines = 0
        var text: String {
            if frames == 0 { return "Heard, but too weak for a picture so far" }
            return "Receiving a picture, \(lines) lines so far"
        }
    }
    /// A shorter piece isn't worth keeping.
    static let least = 160

    private let emit: (Decoded) -> Void
    private let receiver = LRPTReceiver()
    private var frames: LRPTFrames!
    /// Tests fill it.
    var picture = WeatherPicture()
    private var shown = 0, blocks = 0, begin: Date?, id = UUID()
    private let drawing = DispatchQueue(label: "weather", qos: .utility), lock = NSLock()
    private var isDrawing = false

    init(emit: @escaping (Decoded) -> Void) {
        self.emit = emit
        frames = LRPTFrames { [unowned self] in picture.add($0) }
    }

    /// Seconds since the satellite was last there.
    var quiet: Double { receiver.quiet }
    var lines: Int { picture.lines }

    func process(_ d: Demodulator, at time: Date) { feed(d.baseband, at: time) }

    func feed(_ z: IQ, at time: Date) {
        let soft = receiver.process(z)
        if !soft.isEmpty { frames.feed(soft) }
        blocks += 1
        if blocks % 200 == 0, receiver.offset != nil, receiver.quiet < 1.5 { emit(.satellite(State(quality: receiver.quality, frames: frames.good, lines: picture.lines))) }
        if begin == nil, picture.packets > 0 { begin = time }
        // Draws what there is every few seconds, beside the reception, which can't wait.
        if blocks % 300 == 0, picture.packets > shown, lock.withLock({ !isDrawing }) {
            shown = picture.packets
            lock.withLock { isDrawing = true }
            let now = picture, id = id, at = begin ?? time
            drawing.async { [self] in
                if var p = now.pictures(turned: Self.fliesNorth(at)).first?.picture { p.id = id; p.progress = 0.5; p.note = "\(p.height) lines so far"; emit(.picture(p)) }
                lock.withLock { isDrawing = false }
            }
        }
        // Between two passes, or when somebody keeps listening here: the picture is complete. No pass fills it up, but a
        // transmitter that never stops would fill the memory.
        if receiver.quiet > 60 || picture.lines >= 8 * WeatherPicture.most, picture.packets > 0 { finish() }
    }

    func finish() {
        guard picture.packets > 0 else { return }
        let done = picture, at = begin ?? Date()
        picture = WeatherPicture(); frames.reset(); receiver.reset(); shown = 0; begin = nil; id = UUID()
        guard done.lines >= Self.least else { return }
        drawing.sync {
            for (name, p) in done.pictures(turned: Self.fliesNorth(at)) {
                var p = p
                p.note = "\(name) picture, \(p.height) lines, received from \(at.formatted(date: .omitted, time: .shortened))"
                emit(.picture(p))
            }
        }
    }

    /// Both satellites cross Europe southbound between midnight and noon, and northbound the rest of the day.
    /// Flying north they send the south first, so the picture has to be turned.
    static func fliesNorth(_ date: Date, calendar: Calendar = .current) -> Bool { calendar.component(.hour, from: date) >= 12 }
}

/// Sends a picture the way the satellite does, for the demo and the tests.
final class LRPTSender {
    /// Brightness of a point: channel, column, row.
    private let scene: (Int, Int, Int) -> UInt8
    private let channels: [Int], quality: Int
    private var strip = 0, count = 0, frames = 0, register = 0, rails = (false, false)
    private var zone: [UInt8] = [], starts: [Int] = []          // packets waiting to be sent, and where in them each begins
    private var symbols: [(Float, Float)] = []

    init(channels: [Int] = [64, 65, 68], quality: Int = 70, scene: @escaping (Int, Int, Int) -> UInt8) { self.channels = channels; self.quality = quality; self.scene = scene }

    private func packet(_ channel: Int, _ data: [UInt8]) {
        // Eight lines take 1.23 seconds.
        let ms = (12 * 3_600_000 + Int(Double(strip) * 1_230.8)) % 86_400_000, size = data.count + 7
        starts.append(zone.count)
        zone += [UInt8(8 | channel >> 8), UInt8(channel & 255), UInt8(0xC0 | count >> 8 & 0x3F), UInt8(count & 255), UInt8(size >> 8), UInt8(size & 255), 0, 1]
        zone += [24, 16, 8, 0].map { UInt8(ms >> $0 & 255) } + [0, 0] + data
        count = (count + 1) % 16_384
    }

    /// Eight more lines in every channel, and a packet of the satellite's own measurements.
    private func addStrip() {
        for c in channels { for part in 0..<14 {
            let points = (0..<8 * 112).map { scene(c, part * 112 + $0 % 112, strip * 8 + $0 / 112) }
            packet(c, [UInt8(part * 14), 0, 0, 0xFF, 0xF0, UInt8(quality)] + PictureCode.pack(points, quality: quality))
        } }
        packet(70, [UInt8](repeating: 0x55, count: 100))
        strip += 1
    }

    /// The next frame's 1,020 bytes, protected but not yet scrambled.
    func frame() -> [UInt8] {
        while zone.count < 882 { addStrip() }
        let first = starts.first { $0 < 882 } ?? 0x7FF
        var f: [UInt8] = [0x40, 5, UInt8(frames >> 16 & 255), UInt8(frames >> 8 & 255), UInt8(frames & 255), 0, 0, 0, UInt8(first >> 8), UInt8(first & 255)] + zone[..<882]
        zone.removeFirst(882)
        starts = starts.filter { $0 >= 882 }.map { $0 - 882 }
        frames += 1
        let parity = (0..<4).map { k in ReedSolomon.parity(stride(from: k, to: 892, by: 4).map { f[$0] }) }
        for i in 0..<32 { for k in 0..<4 { f.append(parity[k][i]) } }
        return f
    }

    private func addFrame() {
        let bytes = [0x1A, 0xCF, 0xFC, 0x1D] + frame().enumerated().map { $1 ^ LRPT.scramble[$0 % 255] }
        for b in bytes { for i in stride(from: 7, through: 0, by: -1) {
            let r = Int(b >> UInt8(i) & 1) << 6 | register, c = LRPT.coded[r]
            register = r >> 1
            // What counts is whether a rail changes, not where it is.
            rails = (rails.0 != c.0, rails.1 != c.1)
            symbols.append((rails.0 ? 1 : -1, rails.1 ? 1 : -1))
        } }
    }

    private static let reach = 6
    /// 768,000 samples a second are 32 for every three symbols.
    private static let pulses: [[(Float, Float)]] = (0..<32).map { i in
        (0..<2 * reach + 2).map { k in let t = Double(i) * 3 / 32 - Double(k - reach); return (Float(LRPT.pulse(t)), Float(LRPT.pulse(t - 0.5))) }
    }

    /// The next samples at the receiver's rate, around zero. `count` has to be a multiple of 32.
    func samples(_ count: Int) -> IQ {
        var out = IQ(re: [Float](repeating: 0, count: count), im: [Float](repeating: 0, count: count))
        while symbols.count < count / 32 * 3 + 2 * Self.reach + 6 { addFrame() }
        symbols.withUnsafeBufferPointer { s in
            for i in 0..<count {
                let base = i / 32 * 3, p = Self.pulses[i % 32]
                var a: Float = 0, b: Float = 0
                for k in p.indices { a += s[base + k].0 * p[k].0; b += s[base + k].1 * p[k].1 }
                out.re[i] = a * 0.7; out.im[i] = b * 0.7
            }
        }
        symbols.removeFirst(count / 32 * 3)
        return out
    }
}
