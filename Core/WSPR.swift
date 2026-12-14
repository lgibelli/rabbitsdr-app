import Accelerate
import Foundation

/// WSPR, the Weak Signal Propagation Reporter: stations with very little power say who and where they are, so slowly that
/// they are still understood far below the noise. Written after the description by Andy Talbot, G4JNT, "The WSPR Coding Process".
enum WSPR {
    // MARK: What is sent

    enum Content: Equatable {
        case plain(call: String, square: String, power: Int)
        /// A call sign with something before or after it leaves no room for the place.
        case long(call: String, power: Int)
        /// The same station says its exact place every other time, and then only a hash of its call sign.
        case hashed(UInt32, square: String, power: Int)
    }

    private static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ ")
    private static func value(_ c: Character) -> Int? { digits.firstIndex(of: c) }
    /// Only these powers are allowed: 1, 2, 5, 10, 20, 50 and so on, up to a kilowatt, here in dBm.
    private static func isPower(_ p: Int) -> Bool { (0...60).contains(p) && [0, 3, 7].contains(p % 10) }

    /// Six characters, the third always a digit, in 28 bits.
    private static func pack(call: String) -> Int? {
        var c = Array(call)
        if c.count > 1, c[1].isNumber, c.count < 3 || !c[2].isNumber { c.insert(" ", at: 0) }
        guard (3...6).contains(c.count) else { return nil }
        while c.count < 6 { c.append(" ") }
        let v = c.compactMap(value)
        guard v.count == 6, v[1] < 36, v[2] < 10, v[3...].allSatisfy({ $0 >= 10 }) else { return nil }
        return v[3...].reduce((v[0] * 36 + v[1]) * 10 + v[2]) { $0 * 27 + $1 - 10 }
    }
    private static func call(_ packed: Int) -> [Character]? {
        guard packed < 37 * 36 * 10 * 27 * 27 * 27 else { return nil }
        var n = packed, out: [Character] = []
        for _ in 0..<3 { out.insert(digits[n % 27 + 10], at: 0); n /= 27 }
        out.insert(digits[n % 10], at: 0); n /= 10
        out.insert(digits[n % 36], at: 0); out.insert(digits[n / 36], at: 0)
        return out
    }
    /// The 50 bits of a message.
    static func pack(_ c: Content) -> UInt64? {
        func join(_ n: Int?, _ place: Int, _ type: Int) -> UInt64? { n.map { UInt64($0) << 22 | UInt64(place * 128 + type + 64) } }
        switch c {
        case .plain(let call, let square, let power):
            let q = square.unicodeScalars.map { Int($0.value) }
            guard q.count == 4, isPower(power) else { return nil }
            return join(pack(call: call), (179 - 10 * (q[0] - 65) - (q[2] - 48)) * 180 + 10 * (q[1] - 65) + q[3] - 48, power)
        case .long(let call, let power):
            let parts = call.split(separator: "/").map(String.init)
            guard parts.count == 2, isPower(power) else { return nil }
            let more: Int
            if parts[1].count <= 2, let a = value(parts[1].first!) { more = parts[1].count == 1 ? 60_000 + a : 60_026 + (Int(parts[1]) ?? 0) } else { more = (String(repeating: " ", count: max(0, 3 - parts[0].count)) + parts[0]).reduce(0) { $0 * 37 + value($1)! } }
            return join(pack(call: parts[1].count <= 2 ? parts[0] : parts[1]), more % 32_768, power + 1 + more / 32_768)
        case .hashed(let hash, let square, let power):
            guard square.count == 6, isPower(power) else { return nil }
            return join(pack(call: String(square.dropFirst()) + square.prefix(1)), Int(hash), -power - 1)
        }
    }
    static func unpack(_ bits: UInt64) -> Content? {
        let n = Int(bits >> 22), m = Int(bits & 0x3F_FFFF), place = m >> 7, type = m & 127 - 64
        guard let c = call(n) else { return nil }
        let name = String(c).trimmingCharacters(in: .whitespaces)
        if type < 0 {
            let square = String(c[5]) + String(c[0..<5])
            guard isPower(-type - 1), square.range(of: "^[A-R]{2}[0-9]{2}[A-X]{2}$", options: .regularExpression) != nil else { return nil }
            return .hashed(UInt32(place), square: square, power: -type - 1)
        }
        // A space can only be at the beginning or at the end, and there is always a letter at the end.
        guard !name.contains(" "), name.last?.isLetter == true, name.count > 2 else { return nil }
        if isPower(type) {
            guard place < 180 * 180 else { return nil }
            let west = place / 180, south = place % 180, x = 179 - west
            return .plain(call: name, square: "\(digits[x / 10 + 10])\(digits[south / 10 + 10])\(x % 10)\(south % 10)", power: type)
        }
        guard let added = [1: 1, 2: 2, 4: 1, 5: 2, 8: 1, 9: 2][type % 10], type <= 62 else { return nil }
        var more = place + 32_768 * (added - 1)
        if more >= 60_000 {
            more -= 60_000
            guard more < 126 else { return nil }
            return .long(call: name + "/" + (more < 36 ? String(digits[more]) : String(more - 26)), power: type - added)
        }
        var front = ""
        for _ in 0..<3 { front = String(digits[more % 37]) + front; more /= 37 }
        front = front.trimmingCharacters(in: .whitespaces)
        guard more == 0, !front.isEmpty, !front.contains(" ") else { return nil }
        return .long(call: front + "/" + name, power: type - added)
    }

    /// Bob Jenkins' public domain hash "lookup3", as far as it is needed for names of up to twelve letters.
    static func hash(_ call: String) -> UInt32 {
        let k = Array(call.utf8.prefix(12)), start = 0xDEAD_BEEF &+ UInt32(k.count) &+ 146
        var v = [start, start, start]
        for (i, b) in k.enumerated() { v[i / 4] &+= UInt32(b) << (8 * UInt32(i % 4)) }
        func turn(_ x: UInt32, _ n: UInt32) -> UInt32 { x << n | x >> (32 - n) }
        var (a, b, c) = (v[0], v[1], v[2])
        guard !k.isEmpty else { return c & 0x7FFF }
        c ^= b; c &-= turn(b, 14); a ^= c; a &-= turn(c, 11); b ^= a; b &-= turn(a, 25)
        c ^= b; c &-= turn(b, 16); a ^= c; a &-= turn(c, 4); b ^= a; b &-= turn(a, 14); c ^= b; c &-= turn(b, 24)
        return c & 0x7FFF
    }

    // MARK: How it is sent

    static let count = 162
    /// Every other bit that arrives is known in advance: this pattern. It tells the receiver where a message begins.
    static let pattern: [Int] = ("110000001000111000100101111000000010010100" + "000010110011010001101000011010101010010010" + "110001101010001000001001001110110011010001" + "110000010100110000000110101100011000").map { $0 == "1" ? 1 : 0 }
    private static let taps: (UInt32, UInt32) = (0xF2D0_5351, 0xE461_3C47)
    /// Neighbours are sent far apart, so that a crackle doesn't hit both.
    private static let order: [Int] = (0..<256).map { i in (0..<8).reduce(0) { $0 | (i >> $1 & 1) << (7 - $1) } }.filter { $0 < count }
    private static func odd(_ x: UInt32) -> Int { x.nonzeroBitCount & 1 }

    /// Two bits for each bit of the message, each made from the last 32.
    private static func code(_ bits: UInt64) -> [Int] {
        var last: UInt32 = 0, out: [Int] = []
        for k in 0..<81 {
            last = last << 1 | (k < 50 ? UInt32(bits >> (49 - UInt64(k)) & 1) : 0)
            out += [odd(last & taps.0), odd(last & taps.1)]
        }
        return out
    }
    /// The tones, 0 to 3.
    static func tones(_ bits: UInt64) -> [Int] {
        var out = pattern
        for (k, b) in code(bits).enumerated() { out[order[k]] += 2 * b }
        return out
    }

    // MARK: Finding it

    /// All stations are between 1,400 and 1,600 Hz above the frequency that the receiver is set to. These are samples of that piece, moved to the middle.
    static let rate = 375.0
    /// Samples for each tone, so that they're 1.46 Hz apart.
    static let each = 256
    static let spacing = rate / Double(each)

    struct Heard: Equatable { var bits: UInt64, hz: Double, snr: Double, begins: Double, drift: Double, quality = 0.0 }

    /// The two waves of each tone, for comparison.
    private static let waves: [(c: [Float], s: [Float])] = (0..<4).map { j in
        let w = 2 * Double.pi * (Double(j) - 1.5) / Double(each)
        return ((0..<each).map { Float(cos(w * Double($0))) }, (0..<each).map { Float(sin(w * Double($0))) })
    }

    /// How much of each tone is in each of the 162 steps.
    private struct Steps {
        var re = [Float](repeating: 0, count: count * 4), im = [Float](repeating: 0, count: count * 4), size = [Float](repeating: 0, count: count * 4)
        /// Between −1 and 1: how well the known half of the bits fits.
        var fit: Float = 0

        init(_ x: IQ, hz: Double, start: Int, drift: Double) {
            let n = count * each
            // Bring it to the middle, and undo its drift.
            var y = IQ(re: [Float](repeating: 0, count: n), im: [Float](repeating: 0, count: n))
            let from = max(0, -start), to = min(n, x.count - start)
            guard from < to else { return }
            var angle = [Float](repeating: 0, count: n), c = angle, s = angle, length = Int32(n)
            let a = 2 * Double.pi / rate * (hz - drift / 2), b = 2 * Double.pi / rate * drift / Double(2 * n)
            for i in 0..<n { let t = Double(i); angle[i] = Float((a * t + b * t * t).truncatingRemainder(dividingBy: 2 * .pi)) }
            vvsincosf(&s, &c, angle, &length)
            x.re.withUnsafeBufferPointer { xr in x.im.withUnsafeBufferPointer { xi in
                for i in from..<to { let p = xr[start + i], q = xi[start + i]; y.re[i] = p * c[i] + q * s[i]; y.im[i] = q * c[i] - p * s[i] }
            } }
            y.re.withUnsafeBufferPointer { yr in y.im.withUnsafeBufferPointer { yi in
                for k in 0..<count { for j in 0..<4 {
                    var rc: Float = 0, rs: Float = 0, ic: Float = 0, ins: Float = 0
                    let l = vDSP_Length(each), r = yr.baseAddress! + k * each, i = yi.baseAddress! + k * each
                    vDSP_dotpr(r, 1, waves[j].c, 1, &rc, l); vDSP_dotpr(r, 1, waves[j].s, 1, &rs, l)
                    vDSP_dotpr(i, 1, waves[j].c, 1, &ic, l); vDSP_dotpr(i, 1, waves[j].s, 1, &ins, l)
                    // The phase of every tone turns by half a circle from one step to the next.
                    let sign: Float = k & 1 == 0 ? 1 : -1
                    re[4 * k + j] = sign * (rc + ins); im[4 * k + j] = sign * (ic - rs)
                    size[4 * k + j] = hypot(re[4 * k + j], im[4 * k + j])
                } }
            } }
            var good: Float = 0, all: Float = 1e-12
            for k in 0..<count {
                let d = size[4 * k + 1] + size[4 * k + 3] - size[4 * k] - size[4 * k + 2]
                good += pattern[k] == 1 ? d : -d
                all += size[4 * k] + size[4 * k + 1] + size[4 * k + 2] + size[4 * k + 3]
            }
            fit = good / all
        }

        /// For each bit how surely it's a 1 (positive) or a 0. Several steps taken together, with their phase, see further into the noise, as long as the signal is steady.
        func bits(_ together: Int) -> [Float] {
            var out = [Float](repeating: 0, count: count), at = 0
            while at < count {
                let n = min(together, count - at)
                var best = [Float](repeating: 0, count: 2 * n)
                for w in 0..<(1 << n) {
                    var r: Float = 0, i: Float = 0
                    for k in 0..<n { let t = 4 * (at + k) + pattern[at + k] + 2 * (w >> k & 1); r += re[t]; i += im[t] }
                    let size = hypot(r, i)
                    for k in 0..<n { let b = 2 * k + (w >> k & 1); best[b] = max(best[b], size) }
                }
                for k in 0..<n { out[at + k] = best[2 * k + 1] - best[2 * k] }
                at += n
            }
            return out
        }
    }

    /// Follows the most promising of all possible messages, bit by bit. Returns the best one and how well it fits, at most 1.
    static func decode(_ sent: [Float], keep: Int) -> (bits: UInt64, quality: Double) {
        let s = order.map { sent[$0] }
        var paths: [UInt64] = [0], scores: [Float] = [0]
        for k in 0..<50 {
            let n = paths.count
            var p = [UInt64](repeating: 0, count: 2 * n), m = [Float](repeating: 0, count: 2 * n)
            for i in 0..<n {
                let path = paths[i] << 1, last = UInt32(truncatingIfNeeded: path)
                let gain = (odd(last & taps.0) == 1 ? s[2 * k] : -s[2 * k]) + (odd(last & taps.1) == 1 ? s[2 * k + 1] : -s[2 * k + 1])
                // A 1 turns both bits around.
                p[2 * i] = path; m[2 * i] = scores[i] + gain
                p[2 * i + 1] = path | 1; m[2 * i + 1] = scores[i] - gain
            }
            if 2 * n > keep {
                var sorted = m
                vDSP_vsort(&sorted, vDSP_Length(sorted.count), -1)
                let limit = sorted[keep]
                var j = 0
                for i in 0..<2 * n where m[i] > limit { p[j] = p[i]; m[j] = m[i]; j += 1 }
                p.removeLast(2 * n - j); m.removeLast(2 * n - j)
            }
            paths = p; scores = m
        }
        // Then 31 zeros follow, which show who was right.
        var best: (UInt64, Float) = (0, -.infinity)
        for i in paths.indices {
            var m = scores[i]
            for k in 50..<81 {
                let last = UInt32(truncatingIfNeeded: paths[i] << UInt64(k - 49))
                m += (odd(last & taps.0) == 1 ? s[2 * k] : -s[2 * k]) + (odd(last & taps.1) == 1 ? s[2 * k + 1] : -s[2 * k + 1])
            }
            if m > best.1 { best = (paths[i], m) }
        }
        let energy = s.reduce(0) { $0 + Double($1) * Double($1) }
        return (best.0, energy > 0 ? Double(best.1) / (energy * Double(count)).squareRoot() : 0)
    }

    /// WSPR has no checksum, so every noise decodes to something. But noise never fits well: of 6,000 messages out of pure noise
    /// one fitted to 0.63. Those that can't be right are left out before that, and a name with an addition has to fit better.
    private static func isReal(_ c: Content, _ quality: Double) -> Bool {
        switch c {
        case .plain(let call, _, _): quality > 0.63 && CallSign.region(call) != nil || quality > 0.7
        case .long(let call, _): quality > (call.split(separator: "/").contains { $0.count > 3 && CallSign.region(String($0)) != nil } ? 0.67 : 0.72)
        case .hashed(let h, _, _): quality > 0.63 && Names.call(h) != nil
        }
    }

    /// Everything in one slot of two minutes. `x` begins with the slot; a station begins one second later, more or less.
    static func read(_ x: IQ) -> [Heard] {
        var x = x, out: [Heard] = []
        for _ in 0..<3 {
            let found = candidates(x), lock = NSLock()
            var new: [Heard] = []
            DispatchQueue.concurrentPerform(iterations: found.list.count) { i in
                var (hz, start, drift) = found.list[i]
                var best = Steps(x, hz: hz, start: start, drift: drift)
                func tryOut(_ h: Double, _ s: Int, _ d: Double) { let n = Steps(x, hz: h, start: s, drift: d); if n.fit > best.fit { best = n; (hz, start, drift) = (h, s, d) } }
                for step in [32, 16] { let s = start; tryOut(hz, s - step, drift); tryOut(hz, s + step, drift) }
                for step in [0.3, 0.15, 0.07] { let h = hz; tryOut(h - step, start, drift); tryOut(h + step, start, drift) }
                for step in [0.5, 0.25] { let d = drift; tryOut(hz, start, d - step); tryOut(hz, start, d + step) }
                for step in [8, 4] { let s = start; tryOut(hz, s - step, drift); tryOut(hz, s + step, drift) }
                for n in 1...3 {
                    let (bits, quality) = decode(best.bits(n), keep: 2_000)
                    guard let c = unpack(bits), isReal(c, quality) else { continue }
                    let sent = tones(bits)
                    var power = 0.0
                    for k in 0..<count { power += pow(Double(best.size[4 * k + sent[k]]), 2) }
                    let ratio = power / Double(count) / found.noise - 1
                    let h = Heard(bits: bits, hz: hz, snr: 10 * log10(max(ratio, 0.05)) - 10 * log10(2_500 / spacing), begins: Double(start) / rate, drift: drift, quality: quality)
                    lock.withLock { new.append(h) }
                    return
                }
            }
            var fresh: [Heard] = []
            for h in new.sorted(by: { $0.quality > $1.quality }) where !(out + fresh).contains(where: { $0.bits == h.bits }) { fresh.append(h) }
            guard !fresh.isEmpty else { break }
            out += fresh
            // Take them away, and look again for what they covered.
            for h in fresh { remove(h, from: &x) }
        }
        return out.sorted { $0.hz < $1.hz }
    }

    /// Where the known pattern seems to be: tries every frequency, beginning and drift.
    private static func candidates(_ x: IQ) -> (list: [(Double, Int, Double)], noise: Double) {
        let size = 2 * each, step = each / 4, frames = max(0, (x.count - each) / step + 1), half = 160
        guard frames > 4 * 120, let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self) else { return ([], 1) }
        let wide = 2 * half + 1
        var map = [Float](repeating: 0, count: frames * wide), average = [Double](repeating: 0, count: wide)
        var re = [Float](repeating: 0, count: size), im = re
        for t in 0..<frames {
            for i in 0..<each { re[i] = x.re[t * step + i]; im[i] = x.im[t * step + i] }
            let (a, b) = dft.transform(real: re, imaginary: im)
            for f in 0..<wide { let i = (f - half + size) % size, v = hypot(a[i], b[i]); map[t * wide + f] = v; average[f] += Double(v) * Double(v) }
        }
        let noise = average.sorted()[wide * 3 / 10] / Double(frames)
        // Two lines for each tone's distance, so the four are one and three lines from the middle.
        let reach = half - 3 - 6, perHz = Double(size) / rate, first = -2 * Int(rate) / step / 2, last = 4 * Int(rate) / step
        var best = [(fit: Float, start: Int, drift: Double)](repeating: (0, 0, 0), count: wide)
        map.withUnsafeBufferPointer { map in best.withUnsafeMutableBufferPointer { best in
            DispatchQueue.concurrentPerform(iterations: 2 * reach + 1) { n in
                let f = half - reach + n
                var top: (fit: Float, start: Int, drift: Double) = (0, 0, 0)
                for drift in stride(from: -4.0, through: 4, by: 1) {
                    let bins = (0..<count).map { f + Int((drift * perHz * (Double($0) / Double(count) - 0.5)).rounded()) }
                    for start in first...last {
                        var good: Float = 0, all: Float = 1e-12
                        for k in 0..<count {
                            let t = start + 4 * k
                            guard t >= 0, t < frames else { continue }
                            let i = t * wide + bins[k], odd = map[i - 1] + map[i + 3], even = map[i - 3] + map[i + 1]
                            good += pattern[k] == 1 ? odd - even : even - odd
                            all += odd + even
                        }
                        if good / all > top.fit { top = (good / all, start * step, drift) }
                    }
                }
                best[f] = top
            }
        } }
        let peaks = (1..<wide - 1).filter { best[$0].fit > 0 && best[$0].fit >= best[$0 - 1].fit && best[$0].fit > best[$0 + 1].fit }.sorted { best[$0].fit > best[$1].fit }
        return (peaks.prefix(60).map { (Double($0 - half) / perHz, best[$0].start, best[$0].drift) }, noise)
    }

    /// Builds the signal as it must have been sent, follows its strength and phase, and subtracts it.
    private static func remove(_ h: Heard, from x: inout IQ) {
        let wave = signal(h.bits, hz: h.hz, drift: h.drift), start = Int((h.begins * rate).rounded()), n = wave.count, smooth = 3 * each / 2
        var re = [Double](repeating: 0, count: n + 1), im = re
        func inside(_ i: Int) -> Bool { start + i >= 0 && start + i < x.count }
        for i in 0..<n {
            let a = inside(i) ? Double(x.re[start + i]) : 0, b = inside(i) ? Double(x.im[start + i]) : 0, c = Double(wave.re[i]), d = Double(wave.im[i])
            re[i + 1] = re[i] + a * c + b * d; im[i + 1] = im[i] + b * c - a * d
        }
        for i in 0..<n where inside(i) {
            let lo = max(0, i - smooth / 2), hi = min(n, i + smooth / 2), w = Double(hi - lo), r = (re[hi] - re[lo]) / w, q = (im[hi] - im[lo]) / w, c = Double(wave.re[i]), d = Double(wave.im[i])
            x.re[start + i] -= Float(r * c - q * d); x.im[start + i] -= Float(r * d + q * c)
        }
    }

    /// One message at `rate`, with strength 1.
    static func signal(_ bits: UInt64, hz: Double, drift: Double = 0) -> IQ {
        let t = tones(bits), n = count * each
        var phase = 0.0, out = IQ(re: [Float](repeating: 0, count: n), im: [Float](repeating: 0, count: n))
        for i in 0..<n {
            out.re[i] = Float(cos(phase)); out.im[i] = Float(sin(phase))
            phase += 2 * .pi / rate * (hz + (Double(t[i / each]) - 1.5) * spacing + drift * (Double(i) / Double(n) - 0.5))
        }
        return out
    }
}

/// Call signs heard in full, so that they're known when only their hash is sent.
private enum Names {
    private static let lock = NSLock()
    private static var calls: [UInt32: String] = [:]
    static func learn(_ call: String) { lock.withLock { if calls.count > 4_000 { calls = [:] }; calls[WSPR.hash(call)] = call } }
    static func call(_ hash: UInt32) -> String? { lock.withLock { calls[hash] } }
}

/// Collects two minutes at a time, beginning with every even minute.
final class WSPRReader: Decoder {
    private let dial: Double
    private let emit: (Decoded) -> Void
    private let shift = Mixer(shift: 1_500, rate: Rate.audio)
    /// Each in two steps, for both halves of the signal. Not on one line: the compiler (Swift 6.4) then gives both the first closure.
    private let first = (0..<2).map { _ in FIR(lowpass(cutoff: 900, rate: Rate.audio, taps: 97), by: 8) }
    private let second = (0..<2).map { _ in FIR(lowpass(cutoff: 150, rate: 6_000, taps: 161), by: 16) }
    private var waiting = IQ(), samples = IQ(), slot = -1.0, missed = 0.0
    private static let length = 120.0, queue = DispatchQueue(label: "wspr", qos: .utility)
    /// The last station that is a little late has finished by then.
    static let enough = 113.0

    init(dial: Double, emit: @escaping (Decoded) -> Void) { self.dial = dial; self.emit = emit }

    func process(_ d: Demodulator, at time: Date) {
        let now = time.timeIntervalSince1970, current = (now / Self.length).rounded(.down)
        if current != slot {
            finish()
            slot = current; missed = now - slot * Self.length
            let n = Int(missed * WSPR.rate)
            samples = IQ(re: [Float](repeating: 0, count: n), im: [Float](repeating: 0, count: n)); waiting = IQ()
        }
        let x = d.plain, y = shift(IQ(re: x, im: [Float](repeating: 0, count: x.count)))
        waiting.re += first[0](y.re); waiting.im += first[1](y.im)
        guard waiting.count >= 240 else { return }
        let n = waiting.count / 16 * 16
        samples.re += second[0](Array(waiting.re.prefix(n))); samples.im += second[1](Array(waiting.im.prefix(n)))
        waiting.re.removeFirst(n); waiting.im.removeFirst(n)
        if Double(samples.count) / WSPR.rate >= Self.enough { finish() }
    }

    func finish() {
        // Half a message can be enough, if it's strong.
        defer { samples = IQ() }
        guard missed < 50, Double(samples.count) / WSPR.rate > 105 else { return }
        missed = 100        // until the next slot
        let x = samples, start = Date(timeIntervalSince1970: slot * Self.length)
        Self.queue.async { [dial, emit] in emit(.slot(.wspr, WSPR.messages(x, dial: dial, at: start))) }
    }
}

extension WSPR {
    /// What one station sends, in watts or milliwatts. The steps are 1, 2, 5, 10 and so on.
    static func power(_ dBm: Int) -> String {
        let n = [0: 1, 3: 2, 7: 5][dBm % 10, default: 0] * [1, 10, 100][dBm / 10 % 3]
        return "\(n) " + (dBm < 30 ? "milliwatt" : dBm < 60 ? "watt" : "kilowatt") + (n == 1 ? "" : "s")
    }

    static func messages(_ x: IQ, dial: Double, at start: Date) -> [Message] {
        let heard = read(x).compactMap { h in unpack(h.bits).map { (h, $0) } }
        for (_, c) in heard { switch c { case .plain(let call, _, _), .long(let call, _): Names.learn(call); case .hashed: break } }
        return heard.compactMap { h, c in
            let call: String, rest: String
            switch c {
            case .plain(let a, let square, let power): (call, rest) = (a, "\(square) \(power)")
            case .long(let a, let power): (call, rest) = (a, "\(power)")
            case .hashed(let hash, let square, let power): guard let a = Names.call(hash) else { return nil }; (call, rest) = (a, "\(square) \(power)")
            }
            return Message(time: start, hz: dial + 1_500 + h.hz, kind: .wspr, text: "\(call) \(rest)", snr: Float(h.snr.rounded()))
        }
    }
}
