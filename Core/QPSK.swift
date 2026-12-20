import Accelerate
import Foundation

/// QPSK31 and its faster kinds, for typing to each other: like PSK31, but the phase moves by one of four angles instead of two. The second bit
/// that fits in this way makes every letter leave its mark on five steps, so that a wrong one can be mended.
/// Written after the specification the ARRL publishes and Peter Martinez' (G3PLX) description of his mode.
enum QPSK {
    static let speeds = [31.25, 62.5, 125]
    private static let each = 16
    /// How far the phase moves, in quarters of a circle, for the newest bit and the four before it, as in the table of the specification.
    static let quarters = [2, 1, 3, 0, 3, 0, 2, 1, 0, 3, 1, 2, 1, 2, 0, 3, 1, 2, 0, 3, 0, 3, 1, 2, 3, 0, 2, 1, 2, 1, 3, 0]
    /// How well 60 steps have to fit a text to be certain that it is one, and then for each letter in their middle. Noise fits with up to 0.83.
    static let right: Float = 0.9, clean: Float = 0.85
    /// How clearly the strength has to go down where the phase turns around, to be certain and for each letter. Other modes reach 0.32.
    static let deep: Float = 0.35, dip: Float = 0.2
    /// In how many steps nothing may be sent, on the whole. In Morse code it's about half of them, and never less than 0.23. Weak stations reach 0.03.
    static let empty: Float = 0.15

    // MARK: From phases to bits

    /// Finds the likeliest bits behind the phases (Viterbi decoder with 16 states), and how well they fit.
    private final class Trellis {
        static let depth = 32, long = 60
        private static let kept = 128, angles: [(Float, Float)] = [(1, 0), (0, 1), (-1, 0), (0, -1)]
        private var metric = [Float](repeating: 0, count: 16), ways = [UInt16](repeating: 0, count: kept), heard = [(Float, Float)](repeating: (0, 0), count: kept), agrees = [Float](repeating: 0, count: kept), sizes = [Float](repeating: 1e-9, count: kept), rests = [Float](repeating: 0, count: kept), straights = [Float](repeating: 0, count: kept), silent = [Float](repeating: 0, count: kept)
        private(set) var count = 0, bit = false, quality: Float = 0
        /// Whether the strength goes down where the phase turns around, and only there: 0.5 if it's perfect, 0 in noise, and below if all bits are the opposite.
        private(set) var dip: Float = 0
        /// The share of steps in which nothing was sent. Tones that are switched on and off have many, but a station only when it fades.
        private(set) var gaps: Float = 0

        /// Takes how far the phase moved, as a point on the circle, and how much was left on the way. True once the bit of `depth` steps ago is certain.
        func take(_ x: (Float, Float), _ rest: Float, isSilent: Bool) -> Bool {
            let values = Self.angles.map { $0.0 * x.0 + $0.1 * x.1 }
            var next = [Float](repeating: 0, count: 16), way: UInt16 = 0
            for n in 0..<16 {
                let m = metric[n >> 1] + values[QPSK.quarters[n]], o = metric[n >> 1 | 8] + values[QPSK.quarters[n | 16]]
                if o > m { next[n] = o; way |= 1 << UInt16(n) } else { next[n] = m }
            }
            let top = next.max()!; metric = next.map { $0 - top }
            heard[count % Self.kept] = x; rests[count % Self.kept] = rest; silent[count % Self.kept] = isSilent ? 1 : 0; ways[count % Self.kept] = way; count += 1
            guard count > Self.depth else { return false }
            var state = metric.indices.max { metric[$0] < metric[$1] }!, after = 0
            for i in stride(from: count - 1, through: count - 1 - Self.depth, by: -1) { after = state; state = state >> 1 | Int(ways[i % Self.kept] >> UInt16(state) & 1) << 3 }
            let k = count - 1 - Self.depth, h = heard[k % Self.kept], a = Self.angles[QPSK.quarters[state << 1 | after & 1]]
            agrees[k % Self.kept] = a.0 * h.0 + a.1 * h.1; sizes[k % Self.kept] = hypot(h.0, h.1); straights[k % Self.kept] = abs(a.0); rests[k % Self.kept] *= a.0; bit = after & 1 == 1
            func sum(_ all: [Float], _ n: Int) -> Float { (k - n + 1...k).reduce(Float(0)) { $0 + all[$1 % Self.kept] } }
            func fit(_ n: Int) -> Float { k < n ? 0 : sum(agrees, n) / max(sum(sizes, n), 1e-9) }
            quality = fit(Self.long); dip = k < Self.long ? 0 : sum(rests, Self.long) / max(sum(straights, Self.long), 1); gaps = k < Self.long ? 1 : sum(silent, Self.long) / Float(Self.long)
            return true
        }
    }

    // MARK: One station

    /// Reads one station. The frequency needs to be right to 10 Hz or so and is followed from there.
    final class Channel {
        let baud: Double
        private(set) var hz: Double, time: Double, good = -1.0, isRight = false, hasStopped = false
        /// Everything read since the last time somebody took it away.
        var letters: [Typing.Letter] = []
        /// Letters that counted, and those between them that didn't. Other modes fit only now and then.
        private(set) var sure = 0, missed = 0, fit: Float = 0, depth: Float = 0, gaps: Float = 0
        private var doubtful = [0, 0, 0, 0]
        private let source: Double, slow: Double, began: Double, found: Double, filters: (FIR, FIR)
        private var phase = 0.0, left: [Float] = [], z = IQ(), next = 2 * each, shift = 0
        private var timing = [Float](repeating: 0, count: each), last: (Float, Float) = (0, 0), fourth: (Float, Float) = (0, 0)
        /// The phases as they are, and a quarter further. Two quarters further every bit turns into its opposite and fits just as well,
        /// but only where the phase turns around does the strength go through zero.
        private let readers = [Trellis(), Trellis()]
        /// How many of the last steps moved by a quarter. PSK31 only turns around or goes on, so there it's none or all.
        private var between: Float = 0
        /// How often a step moves the phase by something else than the one before, as it does all the time in a text. A tone that is held never does.
        private var changes: Float = 0, quarter = 0, strengths: [Float] = []
        /// When there last was any sound. A recording can end or have gaps, and nothing at all says nothing.
        private var audible = 0.0
        private var codes = [1, 1, 1, 1], drafts: [[Typing.Letter]] = [[], [], [], []], waiting: [[Typing.Letter]] = [[], [], [], []], ones = 0
        /// How many turns there were in a row, and when a station last did nothing else, as they all do for a second before they write.
        private var zeros = [0, 0, 0, 0], idle = [-1.0, -1, -1, -1]
        private var settled: Int?

        /// `rate` is that of the sound, which begins at `time`.
        init(_ baud: Double = 31.25, hz: Double, rate: Double, time: Double = 0) {
            self.baud = baud; self.hz = hz; found = hz; self.time = time; began = time; source = rate; slow = baud * Double(each)
            let by = Int(rate / slow), taps = lowpass(cutoff: 1.92 * baud, rate: rate, taps: 12 * by + 1)
            filters = (FIR(taps, by: by), FIR(taps, by: by))
        }
        /// Seconds until something is certain.
        var delay: Double { Double(Trellis.depth + Trellis.long / 2 + 2) / baud }

        func process(_ sound: [Float]) {
            let some = Int(source / slow) * 2 * each, x = left + sound, n = x.count / some * some
            for at in stride(from: 0, to: n, by: some) where !hasStopped { take(x[at..<(at + some)]) }
            left = Array(x[n...])
        }
        private func take(_ x: ArraySlice<Float>) {
            let n = x.count, step = 2 * Double.pi * hz / source, angles = (0..<n).map { Float(phase + step * Double($0)) }
            phase = (phase + step * Double(n)).truncatingRemainder(dividingBy: 2 * .pi)
            z.re += filters.0(vDSP.multiply(x, vForce.cos(angles))); z.im += filters.1(vDSP.multiply(x, vDSP.negative(vForce.sin(angles))))
            while next + 2 * each < z.count { symbol() }
            let old = next - 2 * each
            if old > 0 { z.re.removeFirst(old); z.im.removeFirst(old); next -= old; shift = (shift + old) % each }
        }
        private static let shape = (0..<2 * each).map { Float(0.5 * (1 - cos(2 * .pi * (Double($0) + 0.5) / Double(2 * each)))) / Float(each) }

        private func symbol() {
            // As in PSK31, the strength shows where steps begin.
            for k in 0..<each { let i = next - each / 2 + k, p = (i + shift) % each; timing[p] = timing[p] * 0.97 + 0.03 * (z.re[i] * z.re[i] + z.im[i] * z.im[i]) }
            var c: Float = 0, s: Float = 0
            for p in 0..<each { let a = 2 * Float.pi * Float(p) / Float(each); c += timing[p] * cos(a); s += timing[p] * sin(a) }
            let off = remainder(Double(atan2(s, c)) / (2 * .pi) * Double(each) - Double((next + shift) % each), Double(each))
            let now = vDSP.dot(z.re[(next - each)..<(next + each)], Self.shape), over = vDSP.dot(z.im[(next - each)..<(next + each)], Self.shape)
            let r = now * last.0 + over * last.1, i = over * last.0 - now * last.1, m = max(hypot(r, i), 1e-20)
            // How much is left in the middle between this step and the last one: all of it without a turn, nothing if it turned around.
            func strength(_ i: Int) -> Float { z.re[i] * z.re[i] + z.im[i] * z.im[i] }
            let rest = min(1.5, 2 * strength(next - each / 2) / max(strength(next) + strength(next - each), 1e-20)) - 0.5
            last = (now, over); let far = each + (off > 0.75 ? 1 : off < -0.75 ? -1 : 0); next += far; time += Double(far) / slow

            // Four times the angle is the same for all four. What is left then is the error of the frequency.
            var u = (r / m, i / m); let two = (u.0 * u.0 - u.1 * u.1, 2 * u.0 * u.1)
            fourth.0 = fourth.0 * 0.97 + 0.03 * (two.0 * two.0 - two.1 * two.1); fourth.1 = fourth.1 * 0.97 + 0.03 * 2 * two.0 * two.1
            let error = atan2(fourth.1, fourth.0) / 4, e = (cos(error), sin(error))
            u = (u.0 * e.0 + u.1 * e.1, u.1 * e.0 - u.0 * e.1)
            // Until it's certain who this is, noise mustn't lead it away to another place.
            if hypot(fourth.0, fourth.1) > 0.25 { let new = hz + Double(error) / (2 * .pi) * baud * 0.05; if settled != nil || abs(new - found) < baud / 10 { hz = new } }
            let now4 = abs(u.1) > abs(u.0) ? (u.1 > 0 ? 1 : 3) : (u.0 > 0 ? 0 : 2)
            changes = changes * 0.97 + (now4 != quarter ? 0.03 : 0); quarter = now4
            between = between * 0.97 + (abs(u.1) > abs(u.0) ? 0.03 : 0)

            // Where the station fades away or a crackle covers it, what was heard counts less.
            strengths.append(m); if strengths.count > 32 { strengths.removeFirst() }
            let order = strengths.sorted(), usual = order[order.count / 2], isSilent = m < order[order.count * 3 / 4] / 6, weight = min(1, m / max(usual, 1e-20), 2 * usual / m); u = (u.0 * weight, u.1 * weight)
            if m > max(usual / 1_000, 1e-18) { audible = time }

            let moment = time - Double(Trellis.depth) / baud
            for (k, reader) in readers.enumerated() where reader.take(k == 0 ? u : (-u.1, u.0), rest, isSilent: isSilent) {
                for q in [k, k + 2] { draft(q, q == k ? reader.bit : !reader.bit, moment) }
            }
            settle(moment)
        }
        /// Collects the bits until two zeros end a letter.
        private func draft(_ q: Int, _ bit: Bool, _ moment: Double) {
            codes[q] = codes[q] << 1 | (bit ? 1 : 0)
            if q == settled { ones = bit ? ones + 1 : 0 }
            zeros[q] = bit ? 0 : zeros[q] + 1; if zeros[q] > 16 { idle[q] = moment }
            if codes[q] & 3 == 0 {
                if let x = PSK31.character(codes[q] >> 2) { waiting[q].append(Typing.Letter(character: x, time: moment, quality: 0)) }
                codes[q] = 0
            } else if codes[q] > 1 << 20 { codes[q] = 0xFFF }
            check(q, until: moment - Double(Trellis.long / 2) / baud)
        }
        /// A letter counts if what was sent before and after it makes sense too. Around a text there are turns and a steady tone, which fit as well.
        private func check(_ q: Int, until moment: Double) {
            let quality = readers[q & 1].quality, dip = readers[q & 1].dip * (q < 2 ? 1 : -1)
            while let l = waiting[q].first, l.time <= moment {
                waiting[q].removeFirst()
                guard quality > QPSK.clean, dip > QPSK.dip, l.time <= audible else { if settled == q { doubtful[q] += 1 }; continue }
                drafts[q].append(Typing.Letter(character: l.character, time: l.time, quality: quality))
                if settled == q { missed += sure > 0 ? doubtful[q] : 0; doubtful[q] = 0; sure += 1; fit += quality; depth += dip; gaps += readers[q & 1].gaps }
            }
        }
        private func settle(_ moment: Double) {
            let best = readers[0].quality > readers[1].quality ? 0 : 1, q = readers[best].dip > 0 ? best : best + 2
            // In other modes the strength doesn't go down as it has to for these phases, or a tone is held for long, or switched off.
            if settled == nil, readers[best].quality > QPSK.right, (0.25...0.75).contains(between), abs(readers[best].dip) > QPSK.deep, readers[best].gaps < 0.2, changes > 0.45 {
                settled = q; isRight = true
                // A letter or two from before that were noise.
                if drafts[q].count(where: { $0.time < idle[q] }) < 3 { drafts[q].removeAll { $0.time < idle[q] } }
            }
            guard let q = settled else { return }
            if readers[q & 1].quality > QPSK.clean, moment > began { good = moment }
            // No letter has that many ones. It's the steady tone at the end.
            if ones > 24 { hasStopped = true; check(q, until: moment) }
            letters += drafts[q].filter { $0.time > began }; for k in 0..<4 { drafts[k] = [] }
        }
        /// Where it really is. A quarter of the speed too high or too low moves every phase by a quarter, and the code tells which it was.
        var carrier: Double { let q = settled ?? 0; return hz - Double(q == 3 ? -1 : q) * baud / 4 }
    }

    // MARK: Finding stations

    /// Looks for phases that move by quarters everywhere between two frequencies, as PSK31 does for those that turn around.
    static func find(_ x: [Float], rate: Double, in range: ClosedRange<Double>, _ baud: Double = 31.25) -> [Double] {
        let step = Int(rate / baud / 8), size = 16 * step, full = 2 * size, frames = (x.count - size) / step, count = frames / 8
        guard count > 60, let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self) else { return [] }
        let bin = rate / Double(full), low = Int((range.lowerBound / bin).rounded(.up)), wide = Int(range.upperBound / bin) - low + 1
        let shape = (0..<size).map { Float(0.5 * (1 - cos(2 * .pi * (Double($0) + 0.5) / Double(size)))) }, none = [Float](repeating: 0, count: full), pad = [Float](repeating: 0, count: full - size)
        var re = [Float](repeating: 0, count: wide * frames), im = re
        for t in 0..<count * 8 {
            let (r, i) = dft.transform(real: vDSP.multiply(Array(x[(t * step)..<(t * step + size)]), shape) + pad, imaginary: none), at = t % 8 * count + t / 8
            for k in 0..<wide { re[k * frames + at] = r[low + k]; im[k * frames + at] = i[low + k] }
        }
        // A station may have begun only just now, so the last 60 steps are looked at too. They're enough if it isn't weak.
        var best = [(fit: Float, level: Float, hz: Double)](repeating: (0, 0, 0), count: wide), levels = [Float](repeating: 0, count: wide)
        for k in 0..<wide { for p in 0..<8 { for (from, least) in [(0, max(0.2, 3.5 / Float(count).squareRoot())), (count - 61, Float(0.5))] {
            let at = k * frames + p * count + from, n = count - from
            let a = re[at..<(at + n - 1)], b = im[at..<(at + n - 1)], c = re[(at + 1)..<(at + n)], d = im[(at + 1)..<(at + n)]
            let r = vDSP.add(multiplication: (a, c), multiplication: (b, d)), i = vDSP.subtract(multiplication: (a, d), multiplication: (b, c)), m = vDSP.hypot(r, i)
            var cosines: Float = 0, sines: Float = 0
            for t in r.indices where m[t] > 0 { let u = (r[t] * r[t] - i[t] * i[t]) / (m[t] * m[t]), v = 2 * r[t] * i[t] / (m[t] * m[t]); cosines += u * u - v * v; sines += 2 * u * v }
            let fit = hypot(cosines, sines) / Float(r.count), level = vDSP.sum(m) / Float(r.count)
            if p == 0, from == 0 { levels[k] = level }
            guard fit > least, fit > best[k].fit else { continue }
            let error = atan2(sines, cosines) / 4, turn = (cos(error), sin(error)), between = r.indices.count { abs(i[$0] * turn.0 - r[$0] * turn.1) > abs(r[$0] * turn.0 + i[$0] * turn.1) }
            guard between > r.count / 7, between < r.count * 6 / 7 else { continue }
            let near = Double(low + k) * bin, cycles = Double(error) / (2 * .pi) * baud
            best[k] = (fit, level, cycles + ((near - cycles) / (baud / 4)).rounded() * baud / 4)
        } } }
        let reach = Int((1.2 * baud / bin).rounded()), floor = levels.sorted()[wide / 4]
        /// A whole step rate too high or too low all phases are the same. So of all places that fit, it's the one in the middle of the strength.
        func middle(_ k: Int) -> Double {
            var all: Float = 0, sum: Float = 0
            for i in max(0, k - 2 * reach)...min(wide - 1, k + 2 * reach) { let v = max(0, levels[i] - 2 * floor); all += v; sum += v * Float(i - k) }
            let quarter = baud / 4, there = Double(low + k) * bin + Double(all > 0 ? sum / all : 0) * bin
            return best[k].hz + ((there - best[k].hz) / quarter).rounded() * quarter
        }
        return best.indices.filter { k in best[k].fit > 0 && (max(0, k - reach)...min(wide - 1, k + reach)).allSatisfy { $0 == k || best[$0].fit * best[$0].level < best[k].fit * best[k].level } }.map(middle)
    }

    // MARK: Everybody

    final class Station: TypingStation {
        let kind = Message.Kind.qpsk, start: Double
        fileprivate let channel: Channel
        fileprivate(set) var isOver = false
        /// It has stopped, but stays for a moment, so that its text can be read to the end.
        fileprivate var isDone = false, count = 0
        var letters: [Typing.Letter] = []
        var hz: Double { channel.carrier }
        /// When it last sent something.
        var heard: Double { max(channel.good, start) }
        /// Whether it can be read almost without gaps, and fits well on the whole. Both limits are a little below what stations have that can just be read.
        var isText: Bool { let n = Float(channel.sure); return count >= 10 && channel.missed * 5 < channel.sure && channel.gaps < QPSK.empty * n && channel.fit > 0.9 * n && channel.fit + 0.7 * channel.depth > 1.16 * n }
        fileprivate init(_ c: Channel, start: Double) { channel = c; self.start = start }
    }

    /// Reads everybody between two frequencies, at all three speeds.
    final class Band: TypingBand {
        private let rate: Double, range: ClosedRange<Double>
        private(set) var stations: [Station] = []
        var everybody: [TypingStation] { stations }
        private var sound: [Float] = [], end = 0.0, searched = 0.0
        /// Where somebody has stopped, and when. What came before that has been read already.
        private var gone: [(hz: Double, baud: Double, heard: Double)] = []
        private static let kept = 12.0
        init(rate: Double, in range: ClosedRange<Double>) { self.rate = rate; self.range = range }

        func process(_ new: [Float]) {
            sound += new; end += Double(new.count) / rate
            for s in stations where !s.isOver && !s.isDone { s.channel.process(new); take(s) }
            if end - searched >= 2.5 { searched = end; search() }
            sound.removeFirst(max(0, sound.count - Int(Self.kept * rate))); gone.removeAll { end - $0.heard > Self.kept }
            for s in stations where !s.isOver && end - s.heard > s.channel.delay + 4 { stop(s) }
        }
        /// A few letters can come from anything. They mustn't hide the beginning of somebody real.
        private func stop(_ s: Station) { s.isOver = true; if !s.isDone { leave(s) } }
        private func leave(_ s: Station) { if s.count >= 8 { gone.append((s.hz, s.channel.baud, s.heard)) } }
        private func take(_ s: Station) {
            s.letters += s.channel.letters; s.count += s.channel.letters.count; s.channel.letters = []
            if s.channel.hasStopped { s.isDone = true; leave(s) }
        }
        private func search() {
            let recent = Array(sound.suffix(Int(8.8 * rate))), from = end - Double(sound.count) / rate
            for baud in speeds { for hz in find(recent, rate: rate, in: range, baud) {
                let close = stations.filter { !$0.isOver && abs($0.hz - hz) < $0.channel.baud + baud }
                guard close.allSatisfy({ $0.isDone || end - $0.heard > $0.channel.delay + 1 }) else { continue }
                // Nothing is read twice.
                let begin = (gone.filter { abs($0.hz - hz) < $0.baud + baud }.map(\.heard) + close.filter { $0.count >= 8 }.map(\.heard)).max().map { max(from, $0) } ?? from, piece = Array(sound[Int((begin - from) * rate)...])
                func read(_ hz: Double) -> Channel { let c = Channel(baud, hz: hz, rate: rate, time: begin); c.process(piece); return c }
                var channel = read(hz)
                // Now it's known how far it is off, so the beginning is read again from there.
                if channel.isRight, abs(channel.carrier - channel.hz) > 1 { let again = read(hz + channel.carrier - channel.hz); if again.isRight { channel = again } }
                guard channel.isRight else { continue }
                close.forEach(stop)
                let s = Station(channel, start: channel.letters.first?.time ?? begin); take(s); stations.append(s)
            } }
        }
        func clean(at now: Double) { stations.removeAll { $0.isOver && $0.letters.isEmpty } }
        /// The last letters aren't certain yet.
        func finish() { for s in stations where !s.isOver && !s.isDone { s.channel.process([Float](repeating: 0, count: Int((s.channel.delay + 0.5) * rate))); take(s) } }
    }

    // MARK: Sending, for the tests

    static func sound(_ text: String, hz: Double, _ baud: Double = 31.25, rate: Double) -> [Float] {
        let second = Int(baud.rounded(.up)), bits = [Bool](repeating: false, count: second) + text.unicodeScalars.filter(\.isASCII).flatMap { PSK31.codes[Int($0.value)] + [false, false] } + [Bool](repeating: true, count: second)
        var state = 0, angle = 0, points = [(1.0, 0.0)]
        for b in bits { state = (state << 1 | (b ? 1 : 0)) & 31; angle = (angle + quarters[state]) % 4; points.append([(1, 0), (0, 1), (-1, 0), (0, -1)][angle]) }
        return (0..<Int(Double(bits.count) / baud * rate)).map { n in
            let t = Double(n) / rate, k = Int(t * baud), part = (1 - cos(.pi * (t * baud - Double(k)))) / 2, a = points[k], b = points[min(points.count - 1, k + 1)], w = 2 * .pi * hz * t
            return Float((a.0 + (b.0 - a.0) * part) * cos(w) - (a.1 + (b.1 - a.1) * part) * sin(w))
        }
    }
}
