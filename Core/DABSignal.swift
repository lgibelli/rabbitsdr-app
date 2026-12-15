import Accelerate
import Foundation

/// Changes how many samples a second there are by a fraction, for a signal narrower than both rates.
final class Resampler {
    let up: Int, down: Int
    private let taps: Int
    /// For each of the `up` phases, the weights of the last `taps` samples, oldest first.
    private let phases: [[Float]]
    private var re: [Float], im: [Float]
    /// Where the next sample out falls, in steps of the rate times `up`, from the start of what is kept.
    private var at: Int

    /// The signal must reach less than a quarter of the lower rate either side of the middle; `taps` long enough that
    /// everything between it and the edge of the lower rate is let through or kept out.
    init(from: Double, to: Double, taps: Int = 24) {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = gcd(Int(from), Int(to)), up = Int(to) / g
        self.up = up; down = Int(from) / g; self.taps = taps
        // Halfway between the signal's edge and where its first image begins, at the lower of the two rates.
        let cutoff = min(from, to) / 2, fast = from * Double(up), n = up * taps
        let h = (0..<n).map { i -> Double in
            let x = Double(i) - Double(n - 1) / 2, f = 2 * cutoff / fast
            let sinc = x == 0 ? f : sin(.pi * f * x) / (.pi * x)
            let t = 2 * Double.pi * Double(i) / Double(n - 1)
            return Double(up) * sinc * (0.42 - 0.5 * cos(t) + 0.08 * cos(2 * t))
        }
        phases = (0..<up).map { p in (0..<taps).reversed().map { Float(h[p + $0 * up]) } }
        re = [Float](repeating: 0, count: taps - 1); im = re
        at = (taps - 1) * up
    }

    func process(_ x: IQ) -> IQ {
        re += x.re; im += x.im
        var out = IQ()
        let count = re.count
        out.re.reserveCapacity(x.count * up / down + 1); out.im.reserveCapacity(x.count * up / down + 1)
        re.withUnsafeBufferPointer { r in
            im.withUnsafeBufferPointer { i in
                while at / up < count {
                    let last = at / up, w = phases[at % up], first = last - taps + 1
                    var a: Float = 0, b: Float = 0
                    for t in 0..<taps { a += w[t] * r[first + t]; b += w[t] * i[first + t] }
                    out.re.append(a); out.im.append(b)
                    at += down
                }
            }
        }
        let drop = at / up - taps + 1
        if drop > 0 { re.removeFirst(drop); im.removeFirst(drop); at -= drop * up }
        return out
    }
}

/// Finds the frames of a DAB signal and turns each into soft bits: the fast information channel and the programmes.
final class DABDemodulator {
    struct Frame {
        /// Three symbols' worth: four blocks of the fast information channel.
        var fic: [Float]
        /// 72 symbols' worth: four frames of the programmes, each 864 units of 64 bits.
        var msc: [Float]
    }

    private let resampler: Resampler?
    private var re: [Float] = [], im: [Float] = []
    /// Where the null of the next frame begins in what is kept. Nil while looking for one.
    private var start: Int?
    /// How far the signal is off, in carriers (kHz).
    private(set) var offset = 0.0
    private var whole = 0
    private(set) var locked = false
    /// How much of the guard each symbol is taken early, so that echoes arriving first don't spill into it.
    private static let early = 16
    private let setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))!

    init(rate: Double) {
        resampler = rate == DAB.rate ? nil : Resampler(from: rate, to: DAB.rate)
    }
    deinit { vDSP_destroy_fftsetup(setup) }

    func feed(_ x: IQ) -> [Frame] {
        let y = resampler?.process(x) ?? x
        re += y.re; im += y.im
        var out: [Frame] = []
        while true {
            if start == nil, !acquire() { break }
            guard let s = start, re.count >= s + DAB.frameLength + 2 * DAB.useful + 64 else { break }
            guard let t = timing(around: s, within: 24), t.quality > 0.2, depth(t.start) < 0.5 else {
                locked = false; start = nil; drop(min(s + DAB.nullLength, re.count)); continue
            }
            var change = t.fraction - (offset - Double(whole))
            change -= change.rounded()
            offset += 0.5 * change
            locked = true
            out.append(demodulate(at: t.start))
            start = t.start + DAB.frameLength
            if start! > DAB.frameLength / 2 { let d = start! - 4_096; drop(d); start! -= d }
        }
        return out
    }

    private func drop(_ n: Int) { re.removeFirst(n); im.removeFirst(n) }

    /// How deep the null at `t` is, compared with the symbols after it.
    private func depth(_ t: Int) -> Float {
        func power(_ a: Int, _ n: Int) -> Float {
            var p: Float = 0, q: Float = 0
            re.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + a, 1, &p, vDSP_Length(n)) }
            im.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + a, 1, &q, vDSP_Length(n)) }
            return (p + q) / Float(n)
        }
        let null = power(t + 200, DAB.nullLength - 400), signal = power(t + DAB.nullLength, 4 * DAB.symbolLength)
        return signal > 0 ? null / signal : 1
    }

    /// Looks for the null that begins a frame: of the stretches of its length, the quietest compared with what follows
    /// it. False until there is enough to look at.
    private func acquire() -> Bool {
        let need = 2 * DAB.frameLength + 2 * DAB.useful + 1_024
        guard re.count >= need else { return false }
        let n = DAB.nullLength
        var energy = [Double](repeating: 0, count: DAB.frameLength + 2 * n + 1)
        for i in 0..<(energy.count - 1) { energy[i + 1] = energy[i] + Double(re[i] * re[i] + im[i] * im[i]) }
        var best = 0, least = Double.infinity
        for p in stride(from: 0, to: DAB.frameLength, by: 16) {
            let ratio = (energy[p + n] - energy[p]) / (energy[p + 2 * n] - energy[p + n] + 1e-30)
            if ratio < least { least = ratio; best = p }
        }
        guard least < 0.4, let t = timing(around: best, within: 512), t.quality > 0.3, depth(t.start) < 0.5 else {
            drop(least < 0.4 ? best + n : DAB.frameLength); return true
        }
        // The fraction of a carrier comes from the guards; the whole carriers from where the band begins and ends.
        offset = t.fraction; whole = 0
        var p = [Float](repeating: 0, count: DAB.useful)
        for s in 0..<4 { vDSP.add(p, spectrum(at: t.start + DAB.nullLength + s * DAB.symbolLength + DAB.guardLength - Self.early, from: t.start), result: &p) }
        var cumulative = [Float](repeating: 0, count: 2 * DAB.useful + 1)
        for i in 0..<(2 * DAB.useful) { cumulative[i + 1] = cumulative[i] + p[i % DAB.useful] }
        var top: Float = -1
        for k in -32...32 {
            // The carriers from −768 to 768, without the middle one, moved by k.
            let lo = DAB.useful + k - 768, e = cumulative[lo + 1_537] - cumulative[lo] - p[(k + DAB.useful) % DAB.useful]
            if e > top { top = e; whole = k }
        }
        offset += Double(whole)
        start = t.start
        return true
    }

    /// The power of each carrier of the symbol whose useful part begins at `a`, the frame beginning at `t`.
    private func spectrum(at a: Int, from t: Int) -> [Float] {
        var (r, i) = symbol(at: a, from: t)
        var p = [Float](repeating: 0, count: DAB.useful)
        r.withUnsafeMutableBufferPointer { rp in i.withUnsafeMutableBufferPointer { ip in
            var z = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
            vDSP_zvmags(&z, 1, &p, 1, vDSP_Length(DAB.useful))
        } }
        return p
    }

    /// Where the frame begins, from how much each guard resembles the end of its symbol, and the fraction of a
    /// carrier the signal is off by.
    private func timing(around p: Int, within w: Int) -> (start: Int, fraction: Double, quality: Float)? {
        let lo = max(0, p - w), hi = p + w, n = hi - lo + 1
        guard hi + DAB.nullLength + (DAB.symbols - 1) * DAB.symbolLength + DAB.symbolLength + 1 <= re.count else { return nil }
        var sr = [Double](repeating: 0, count: n), si = sr, se = sr
        re.withUnsafeBufferPointer { r in
            im.withUnsafeBufferPointer { q in
                for s in 0..<DAB.symbols {
                    let base = lo + DAB.nullLength + s * DAB.symbolLength
                    var ar = 0.0, ai = 0.0, ae = 0.0
                    func add(_ j: Int, _ sign: Double) {
                        let a = r[j], b = q[j], c = r[j + DAB.useful], d = q[j + DAB.useful]
                        ar += sign * Double(a * c + b * d); ai += sign * Double(b * c - a * d)
                        ae += sign * Double(a * a + b * b + c * c + d * d) / 2
                    }
                    for j in base..<(base + DAB.guardLength) { add(j, 1) }
                    for k in 0..<n {
                        sr[k] += ar; si[k] += ai; se[k] += ae
                        add(base + k + DAB.guardLength, 1); add(base + k, -1)
                    }
                }
            }
        }
        var best = 0, top = -1.0
        for k in 0..<n { let m = sr[k] * sr[k] + si[k] * si[k]; if m > top { top = m; best = k } }
        let quality = se[best] > 0 ? Float(top.squareRoot() / se[best]) : 0
        return (lo + best, -atan2(si[best], sr[best]) / (2 * .pi), quality)
    }

    /// The useful part of a symbol, turned back by how far the signal is off, then into carriers.
    private func symbol(at a: Int, from t: Int) -> ([Float], [Float]) {
        let n = DAB.useful
        var r = Array(re[a..<(a + n)]), i = Array(im[a..<(a + n)])
        let step = -2 * Double.pi * offset / Double(n)
        let first = (step * Double(a - t)).truncatingRemainder(dividingBy: 2 * .pi)
        var phase = [Float](repeating: 0, count: n), c = phase, s = phase
        var f0 = Float(first), f1 = Float(step)
        vDSP_vramp(&f0, &f1, &phase, 1, vDSP_Length(n))
        var count = Int32(n)
        vvsincosf(&s, &c, phase, &count)
        r.withUnsafeMutableBufferPointer { rp in i.withUnsafeMutableBufferPointer { ip in
            c.withUnsafeMutableBufferPointer { cp in s.withUnsafeMutableBufferPointer { sp in
                var x = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                var turn = DSPSplitComplex(realp: cp.baseAddress!, imagp: sp.baseAddress!)
                vDSP_zvmul(&x, 1, &turn, 1, &x, 1, vDSP_Length(n), 1)
                vDSP_fft_zip(setup, &x, 1, 11, FFTDirection(FFT_FORWARD))
            } }
        } }
        return (r, i)
    }

    private func demodulate(at t: Int) -> Frame {
        var fic: [Float] = [], msc: [Float] = []
        fic.reserveCapacity(DAB.ficSymbols * DAB.symbolBits); msc.reserveCapacity((DAB.symbols - 1 - DAB.ficSymbols) * DAB.symbolBits)
        var last: ([Float], [Float]) = ([], [])
        var dr = [Float](repeating: 0, count: DAB.useful), di = dr
        var bits = [Float](repeating: 0, count: DAB.symbolBits)
        for s in 0..<DAB.symbols {
            let now = symbol(at: t + DAB.nullLength + s * DAB.symbolLength + DAB.guardLength - Self.early, from: t)
            defer { last = now }
            guard s > 0 else { continue }
            // What turned each carrier from the last symbol to this one carries two bits.
            var fourth = (0.0, 0.0), size: Float = 0
            for k in -768...768 where k != 0 {
                let b = (k + DAB.useful) % DAB.useful
                let a = now.0[b], c = now.1[b], x = last.0[b], y = last.1[b]
                let u = a * x + c * y, v = c * x - a * y
                dr[b] = u; di[b] = v
                let m = (u * u + v * v).squareRoot()
                size += m
                guard m > 0 else { continue }
                let u2 = (u * u - v * v) / m, v2 = 2 * u * v / m
                fourth.0 += Double(u2 * u2 - v2 * v2) / Double(m); fourth.1 += Double(2 * u2 * v2) / Double(m)
            }
            // All four points turned four times land on −1. Whatever turned them all a little is taken back.
            var a = atan2(fourth.1, fourth.0) - .pi
            if a <= -.pi { a += 2 * .pi }
            let turn = a / 4, ct = Float(cos(turn)), st = Float(sin(turn)), scale = size > 0 ? Float(DAB.carriers) / size : 0
            for n in 0..<DAB.carriers {
                let b = (DAB.carrierOf[n] + DAB.useful) % DAB.useful
                bits[n] = (dr[b] * ct + di[b] * st) * scale
                bits[n + DAB.carriers] = (di[b] * ct - dr[b] * st) * scale
            }
            if s <= DAB.ficSymbols { fic += bits } else { msc += bits }
        }
        return Frame(fic: fic, msc: msc)
    }
}
