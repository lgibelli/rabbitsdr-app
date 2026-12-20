import Accelerate
import Foundation

/// MFSK16 and its relatives, for typing to each other: one of 16 or 32 tones at a time, each a little higher than the last. Every bit is
/// sent twice in disguise (convolutional code), and the bits of one tone are seconds apart, so that a crackle or a short fade does no harm.
/// Written after the description by Murray Greenman, ZL1BPU, and Nino Porcino, IZ8BLY. Where that leaves open which way round something
/// goes, recordings gave the answer.
enum MFSK {
    /// `depth` is how many steps the bits of one tone are apart.
    struct Format: Hashable {
        let name: String, tones: Int, baud: Double, depth: Int
        var bits: Int { tones.trailingZeroBitCount }
        /// From the lowest tone to the highest.
        var width: Double { Double(tones - 1) * baud }
        /// Seconds from the first sign of a bit until it's certain.
        fileprivate var delay: Double { (Double((bits - 1) * depth) + Double(2 * (Reader.depth + Reader.around)) / Double(bits)) / baud }
    }
    /// The ones in use. Others are read if somebody announces them.
    static let usual = [Format(name: "MFSK16", tones: 16, baud: 15.625, depth: 10), Format(name: "MFSK32", tones: 16, baud: 31.25, depth: 10)]
    static let slow = Format(name: "MFSK8", tones: 32, baud: 7.8125, depth: 5)
    /// By their numbers in RSID.
    static let announced = [60: slow]

    typealias Letter = Typing.Letter

    // MARK: The alphabet

    /// How each character is sent, in the order of ASCII. The most common ones are the shortest. Every one ends with two zeros, and never
    /// has two of them before a one, so 001 is where the next one begins.
    static let codes: [String] = """
        11101011100 11101100000 11101101000 11101101100 11101110000 11101110100 11101111000 11101111100 10101000 11110000000 11110100000 11110101000 11110101100 10101100 11110110000 11110110100 \
        11110111000 11110111100 11111000000 11111010000 11111010100 11111011000 11111011100 11111100000 11111101000 11111101100 11111110000 11111110100 11111111000 11111111100 100000000000 101000000000 \
        100 111000000 111111100 1011011000 1010101000 1010100000 1000000000 110111100 111110100 111110000 1010110100 111100000 10100000 111011000 111010100 111101000 \
        11100000 11110000 101000000 101010100 101110100 101100000 101101100 110100000 110000000 110101100 111101100 111111000 1011000000 111011100 1010111100 111010000 \
        1010000000 10111100 100000000 11010100 11011100 10111000 11111000 101010000 101011000 11000000 110110100 101111100 11110100 11101000 11111100 11010000 \
        11101100 110110000 11011000 10110100 10110000 101011100 110101000 101101000 101110000 101111000 110111000 1011101000 1011010000 1011101100 1011010100 1010110000 \
        1010101100 10100 1100000 111000 110100 1000 1010000 1011000 110000 11000 10000000 1110000 101100 1000000 11100 10000 \
        1010100 1111000 100000 101000 1100 111100 1101100 1101000 1110100 1011100 1111100 1011011100 1010111000 1011100000 1011110000 101010000000
        """.split(separator: " ").map(String.init)
    private static let characters = Dictionary(uniqueKeysWithValues: codes.enumerated().map { (Int($1, radix: 2)!, Character(UnicodeScalar(UInt8($0)))) })

    // MARK: From bits that aren't certain to letters

    /// Finds the likeliest text behind the bits (Viterbi decoder for the usual code with 64 states), and how well it fits them.
    final class Reader {
        static let depth = 48, around = 14
        private static let kept = 128, long = 100
        /// What the coder sends, for the newest bit and the six before it: the signs of two bits, plus for a zero.
        private static let signs: [(Float, Float)] = (0..<128).map { r in ((r & 0o133).nonzeroBitCount & 1 == 0 ? 1 : -1, (r & 0o171).nonzeroBitCount & 1 == 0 ? 1 : -1) }
        private var metric = [Float](repeating: 0, count: 64), next = [Float](repeating: 0, count: 64), ways = [UInt64](repeating: 0, count: kept), heard = [(Float, Float)](repeating: (0, 0), count: kept)
        private var agrees = [Float](repeating: 0, count: kept), all = [Float](repeating: 1e-9, count: kept)
        private var count = 0, bits = 1, first: Float?
        private var waiting: [(character: Character, at: Int)] = []
        /// What became certain, and how many bits ago it was sent.
        var letters: [(character: Character, ago: Int, quality: Float)] = []
        /// How well the text around the last certain bit fits, from 0 to 1. Noise alone fits with 0.8.
        private(set) var quality: Float = 0
        /// The same for the last hundred bits, which is enough to tell this code from anything else.
        private(set) var sure: Float = 0

        func take(_ x: Float) {
            guard let a = first else { first = x; return }
            first = nil; heard[count % Self.kept] = (a, x)
            var way: UInt64 = 0, top: Float = -.infinity
            for n in 0..<64 {
                let p = (n & 31) << 1, r = (n >> 5) << 6 | p, s = Self.signs[r], t = Self.signs[r | 1]
                let m = metric[p] + s.0 * a + s.1 * x, o = metric[p | 1] + t.0 * a + t.1 * x
                if o > m { next[n] = o; way |= 1 << UInt64(n) } else { next[n] = m }
                top = max(top, next[n])
            }
            swap(&metric, &next); ways[count % Self.kept] = way; count += 1
            if count & 63 == 0 { for n in 0..<64 { metric[n] -= top } }
            guard count > Self.depth else { return }
            var state = metric.indices.max { metric[$0] < metric[$1] }!, before = 0
            for i in stride(from: count - 1, through: count - 1 - Self.depth, by: -1) { before = state; state = (state & 31) << 1 | Int(ways[i % Self.kept] >> UInt64(state) & 1) }
            let k = count - 1 - Self.depth, s = Self.signs[(before >> 5) << 6 | state], h = heard[k % Self.kept]
            agrees[k % Self.kept] = s.0 * h.0 + s.1 * h.1; all[k % Self.kept] = abs(h.0) + abs(h.1)
            func fit(_ n: Int) -> Float { k < n ? 0 : (k - n...k).reduce(Float(0)) { $0 + agrees[$1 % Self.kept] } / max(1e-9, (k - n...k).reduce(Float(0)) { $0 + all[$1 % Self.kept] }) }
            quality = fit(2 * Self.around); sure = fit(Self.long)
            while let f = waiting.first, k - f.at >= Self.around { waiting.removeFirst(); letters.append((f.character, count - 1 - f.at, quality)) }
            bits = bits << 1 | before >> 5
            if bits & 7 == 1 {
                if let c = MFSK.characters[bits >> 1] { waiting.append((c, k)) }
                bits = 1
            } else if bits > 1 << 20 { bits = 1 << 19 }
        }
    }

    // MARK: One station

    /// Reads one station. The frequency needs to be right to a quarter of a tone and the beginning of a step to an eighth. Both are followed from there.
    final class Channel {
        let format: Format
        /// The middle between all tones.
        private(set) var hz: Double
        /// Everything read since the last time somebody took it away.
        var letters: [Letter] = []
        /// Seconds it has listened, and the last moment that was read well.
        private(set) var time: Double, good = -1.0
        var quality: Float { readers.map(\.quality).max()! }
        var sure: Float { readers.map(\.sure).max()! }
        /// Whether it ever fitted so well that it must be this mode.
        private(set) var isRight = false
        private let source: Double, by: Int, each: Double, size: Int, filters: (FIR, FIR), tables: [[(c: [Float], s: [Float])]]
        private var phase = 0.0, left: [Float] = [], z = IQ(), next: Double, soft: [[Float]] = [], readers: [Reader], count = 0, odd = 0
        private var used = [Int](), shares = [Float](), began: Double

        /// `sound` begins at `time`, and one of the steps `shift` values later.
        init(_ format: Format, hz: Double, rate: Double, time: Double = 0, shift: Double) {
            self.format = format; self.hz = hz; self.time = time; began = time; source = rate
            by = max(1, Int(rate / format.baud / 64)); let slow = rate / Double(by)
            each = slow / format.baud; size = Int(each); let n = size
            let taps = lowpass(cutoff: format.width / 2 + 2.5 * format.baud, rate: rate, taps: 16 * by + 1)
            filters = (FIR(taps, by: by), FIR(taps, by: by)); next = (shift + Double(8 * by)) / Double(by)
            // A quarter of a tone too low, right, and a quarter too high.
            tables = [-0.25, 0, 0.25].map { off in (0..<format.tones).map { t in
                let w = 2 * Double.pi * (Double(t) + off - Double(format.tones - 1) / 2) * format.baud / slow
                return ((0..<n).map { Float(cos(w * Double($0))) }, (0..<n).map { Float(sin(w * Double($0))) })
            } }
            readers = (0..<(format.bits % 2 + 1)).map { _ in Reader() }
        }

        func process(_ sound: [Float]) {
            let some = by * (size / 2), x = left + sound, n = x.count / some * some
            for at in stride(from: 0, to: n, by: some) { take(x[at..<(at + some)]) }
            left = Array(x[n...])
        }
        private func take(_ x: ArraySlice<Float>) {
            let n = x.count, step = 2 * Double.pi * hz / source, angles = (0..<n).map { Float((phase + step * Double($0)).truncatingRemainder(dividingBy: 2 * .pi)) }
            phase = (phase + step * Double(n)).truncatingRemainder(dividingBy: 2 * .pi); time += Double(n) / source
            z.re += filters.0(vDSP.multiply(x, vForce.cos(angles))); z.im += filters.1(vDSP.multiply(x, vDSP.negative(vForce.sin(angles))))
            while Int(next) + size + size / 8 + 1 < z.count { symbol() }
            let old = Int(next) - size
            if old > 0 { z.re.removeFirst(old); z.im.removeFirst(old); next -= Double(old) }
        }
        private func power(_ tone: Int, _ at: Int, _ off: Int) -> Float {
            let t = tables[off][tone], a = z.re[at..<(at + size)], b = z.im[at..<(at + size)]
            let r = vDSP.dot(a, t.c) + vDSP.dot(b, t.s), i = vDSP.dot(b, t.c) - vDSP.dot(a, t.s)
            return r * r + i * i
        }

        private func symbol() {
            let at = max(size / 8, Int(next.rounded())), tones = (0..<format.tones).map { power($0, at, 1).squareRoot() }, top = tones.indices.max { tones[$0] < tones[$1] }!
            next += each
            // Follows the station where it's clear, and looks around a little at the beginning.
            if count < 60 || quality > MFSK.clean {
                let early = power(top, at - size / 8, 1), late = power(top, at + size / 8, 1), down = power(top, at, 0), up = power(top, at, 2)
                next += 0.02 * each * Double((late - early) / max(late + early, 1e-20)); hz += 0.02 * format.baud * Double((up - down) / max(up + down, 1e-20))
            }
            used.append(top); if used.count > 40 { used.removeFirst() }
            shares.append(tones[top] * tones[top] / max(1e-20, tones.reduce(0) { $0 + $1 * $1 })); if shares.count > 200 { shares.removeFirst() }
            count += 1
            // Every step counts alike. Otherwise a few strong ones would decide, and those fit almost any text.
            let bits = format.bits
            soft.append((0..<bits).map { j in
                var none: Float = 0, one: Float = 0
                for t in tones.indices { if (t ^ t >> 1) >> (bits - 1 - j) & 1 == 0 { none = max(none, tones[t]) } else { one = max(one, tones[t]) } }
                return (none - one) / max(tones[top], 1e-20)
            })
            let span = (bits - 1) * format.depth
            guard soft.count > span else { return }
            // The end of the step that is complete now, and how long ago the first of its bits was sent.
            let now = time - Double(z.count - at - size) / each / format.baud, delay = Double(span) / format.baud, pair = 2 / Double(bits) / format.baud
            for j in 0..<bits {
                let x = soft[j * format.depth][j]
                for (k, r) in readers.enumerated() where odd > 0 || k == 0 { r.take(x) }
                odd = 1
            }
            soft.removeFirst()
            /// How much the strongest tone stood out while the bits of so long ago were sent.
            func share(_ ago: Int) -> Float { let last = shares.count - 1 - ago * 2 / bits, w = shares[max(0, last - span)...max(0, last)]; return vDSP.mean(w) }
            let best = readers.max { $0.sure < $1.sure }!, least = 1.2 * MFSK.chance(format.tones), old = Reader.depth + Reader.around
            // A tone that stands still is no station, however well it fits.
            let most = Dictionary(grouping: used) { $0 }.values.map(\.count).max()!, isMoving = Set(used).count > 5 && most * 2 < used.count
            // A text uses all tones about equally, while Hellschreiber and voices prefer a few.
            if best.sure > MFSK.right, Set(used).count > 10, most * 3 < used.count, share(0) > least { isRight = true }
            if best.sure > MFSK.clean, best.quality > MFSK.clean, isMoving, share(old) > least { good = max(good, now - delay - Double(old) * pair) }
            // Where somebody else goes on beside a station that has stopped, a short piece may fit by chance, but not a long one.
            for l in best.letters where l.quality > MFSK.clean && share(l.ago) > least && (!isRight || best.sure > 0.88) {
                let t = now - delay - Double(l.ago) * pair; if t > began { letters.append(Letter(character: l.character, time: t, quality: l.quality)) }
            }
            readers.forEach { $0.letters = [] }
        }
    }
    /// How well a text has to fit to be read, and to be certain that it is one.
    static let clean: Float = 0.9, right: Float = 0.96
    /// How much the strongest of so many tones has of the whole, if there is only noise.
    private static func chance(_ tones: Int) -> Float { (1...tones).reduce(Float(0)) { $0 + 1 / Float($1) } / Float(tones) }


    // MARK: Finding stations

    /// Looks for places where one of the tones stands out at every step, and the tones keep changing. `shift` is where a step begins, in values of sound.
    static func find(_ x: [Float], rate: Double, in range: ClosedRange<Double>, _ f: Format) -> [(hz: Double, shift: Double, share: Float)] {
        let each = Int(rate / f.baud), step = each / 4, full = 4 * each, frames = (x.count - each) / step + 1, window = 40, hop = 8
        guard frames >= 4 * window, let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self) else { return [] }
        let bin = rate / Double(full), half = f.width / 2, low = max(1, Int(((range.lowerBound - half) / bin).rounded(.up))), wide = Int((range.upperBound - half) / bin) - low + 1
        guard wide > 0 else { return [] }
        let none = [Float](repeating: 0, count: full), pad = [Float](repeating: 0, count: full - each)
        var shares = [Float](repeating: 0, count: frames * wide), strongest = [UInt8](repeating: 0, count: frames * wide)
        for t in 0..<frames {
            let (r, i) = dft.transform(real: Array(x[(t * step)..<(t * step + each)]) + pad, imaginary: none), span = low..<(low + wide + 4 * f.tones)
            let power = vDSP.add(vDSP.square(r[span]), vDSP.square(i[span]))
            var all = [Float](repeating: 1e-20, count: wide), top = [Float](repeating: 0, count: wide)
            for q in 0..<f.tones {
                let row = power[(4 * q)..<(4 * q + wide)]; vDSP.add(all, row, result: &all)
                for k in 0..<wide where power[4 * q + k] > top[k] { top[k] = power[4 * q + k]; strongest[t * wide + k] = UInt8(q) }
            }
            vDSP.divide(top, all, result: &shares[(t * wide)..<((t + 1) * wide)])
        }
        var best = [(share: Float, from: Int)](repeating: (0, 0), count: wide); let least = 1.2 * chance(f.tones) * Float(window)
        // Many stations begin with the lowest tone alone, which stands out even better, but says nothing.
        func isMoving(_ k: Int, _ from: Int) -> Bool { Set((0..<window).map { strongest[(from + 4 * $0) * wide + k] }).count >= 8 }
        for slot in 0..<4 { for start in stride(from: 0, through: (frames - 1 - slot) / 4 + 1 - window, by: hop) {
            var sum = [Float](repeating: 0, count: wide)
            for s in start..<(start + window) { let at = (4 * s + slot) * wide; vDSP.add(sum, shares[at..<(at + wide)], result: &sum) }
            for k in 0..<wide where sum[k] > max(least, best[k].share) && isMoving(k, 4 * start + slot) { best[k] = (sum[k], 4 * start + slot) }
        } }
        let reach = 8
        return best.indices.compactMap { k in
            let b = best[k], share = b.share / Float(window)
            guard b.share > 0, (max(0, k - reach)...min(wide - 1, k + reach)).allSatisfy({ best[$0].share < b.share || $0 == k }) else { return nil }
            return (Double(low + k) * bin + half, Double(b.from * step % each), share)
        }.sorted { $0.share > $1.share }
    }

    // MARK: Everybody

    final class Station: TypingStation {
        let kind = Message.Kind.mfsk
        fileprivate let channel: Channel
        let start: Double
        fileprivate(set) var isOver = false
        var letters: [Letter] = []
        var format: Format { channel.format }
        var hz: Double { channel.hz }
        /// When it last sent something.
        var heard: Double { max(channel.good, start) }
        fileprivate init(_ c: Channel, start: Double) { channel = c; self.start = start }
    }

    /// Reads everybody between two frequencies who uses one of the usual kinds, and others once they are announced.
    final class Band: TypingBand {
        private let rate: Double, range: ClosedRange<Double>
        private(set) var stations: [Station] = []
        var everybody: [TypingStation] { stations }
        private var expected: [(format: Format, hz: Double, time: Double)] = []
        private var sound: [Float] = [], end = 0.0, searched = 0.0
        /// Where somebody has stopped, and when. What came before that has been read already.
        private var gone: [(hz: Double, width: Double, heard: Double)] = []
        /// Enough to be certain of the usual kinds. The slow one takes longer.
        private var kept: Double { expected.isEmpty ? 11 : 22 }
        init(rate: Double, in range: ClosedRange<Double>) { self.rate = rate; self.range = range }

        func process(_ new: [Float]) {
            sound += new; end += Double(new.count) / rate
            for s in stations where !s.isOver { s.channel.process(new); take(s) }
            if end - searched >= 2.5 { searched = end; search() }
            sound.removeFirst(max(0, sound.count - Int(kept * rate))); gone.removeAll { end - $0.heard > kept }
            for s in stations where !s.isOver && end - s.heard > s.format.delay + 4 { stop(s) }
        }
        private func stop(_ s: Station) { s.isOver = true; gone.append((s.hz, s.format.width, s.heard)) }
        private func take(_ s: Station) { s.letters += s.channel.letters; s.channel.letters = [] }

        private func search() {
            let from = end - Double(sound.count) / rate
            expected.removeAll { e in end - e.time > 60 && !stations.contains { !$0.isOver && $0.format == e.format } }
            for (f, range) in usual.map({ ($0, range) }) + expected.map({ ($0.format, ($0.hz - 15)...($0.hz + 15)) }) { for c in find(sound, rate: rate, in: range, f).prefix(6) {
                let near = stations.filter { !$0.isOver && abs($0.hz - c.hz) < ($0.format.width + f.width) / 2 + f.baud }
                guard near.allSatisfy({ end - $0.heard > $0.format.delay + 1.5 }) else { continue }
                // Nothing is read twice.
                let before = gone.filter { abs($0.hz - c.hz) < ($0.width + f.width) / 2 + f.baud }.map(\.heard) + near.map(\.heard), begin = max(from, before.max() ?? from), skip = Int((begin - from) * rate), each = rate / f.baud
                let channel = Channel(f, hz: c.hz, rate: rate, time: begin, shift: (c.shift - Double(skip)).truncatingRemainder(dividingBy: each) + (Double(skip) > c.shift ? each : 0))
                channel.process(Array(sound[skip...]))
                guard channel.isRight else { continue }
                near.forEach(stop)
                let s = Station(channel, start: channel.letters.first?.time ?? begin); take(s); stations.append(s)
            } }
        }
        /// Somebody said that this kind comes at this place.
        func expect(_ f: Format, at hz: Double) { expected.removeAll { $0.format == f && abs($0.hz - hz) < 15 }; expected.append((f, hz, end)) }
        /// Forgets those that have stopped.
        func clean(at now: Double) { stations.removeAll { $0.isOver && $0.letters.isEmpty } }
        /// Nothing more will come, but the last letters aren't certain yet.
        func finish() { for s in stations where !s.isOver { s.channel.process([Float](repeating: 0, count: Int((s.format.delay + 0.5) * rate))); take(s) } }
    }

    // MARK: Sending, for the demo and the tests

    /// The lowest tone to tune in to, a mark for the beginning, the text, one for the end, and zeros until everything is out.
    static func tones(_ text: String, _ f: Format) -> [Int] {
        let plain = ("\r\u{2}\r" + text + "\r\u{4}\r").unicodeScalars.filter(\.isASCII).flatMap { codes[Int($0.value)].map { $0 == "1" ? 1 : 0 } } + [1] + [Int](repeating: 0, count: 8 + (f.bits * ((f.bits - 1) * f.depth + 2)) / 2)
        var state = 0, coded: [Int] = []
        for b in plain { let r = b << 6 | state; coded += [(r & 0o133).nonzeroBitCount & 1, (r & 0o171).nonzeroBitCount & 1]; state = r >> 1 }
        return [Int](repeating: 0, count: 8) + (0..<(coded.count / f.bits)).map { n in
            let code = (0..<f.bits).reduce(0) { all, j in let at = (n - j * f.depth) * f.bits + j; return all << 1 | (at >= 0 ? coded[at] : 0) }
            return (1..<f.bits).reduce(code) { $0 ^ code >> $1 }
        }
    }
    static func sound(_ text: String, hz: Double, _ f: Format, rate: Double) -> [Float] { sound(tones(text, f), hz: hz, f, rate: rate) }
    static func sound(_ all: [Int], hz: Double, _ f: Format, rate: Double) -> [Float] {
        var phase = 0.0
        return (0..<Int(Double(all.count) / f.baud * rate)).map { i in
            phase += 2 * .pi * (hz - f.width / 2 + Double(all[min(all.count - 1, Int(Double(i) / rate * f.baud))]) * f.baud) / rate
            return Float(sin(phase.truncatingRemainder(dividingBy: 2 * .pi)))
        }
    }
}
