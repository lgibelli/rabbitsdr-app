import Accelerate
import Foundation

/// What makes letters of the tones of one station.
protocol ToneReader: AnyObject {
    /// The strength of every tone in the next step.
    func take(_ tones: [Float], _ past: Tones.Past)
    /// Steps from a tone until what it says is certain.
    var delay: Double { get }
    /// Whether it ever fitted so well that it must be this mode, whether what was sent `delay` steps ago makes sense, and whether the latest does.
    var isRight: Bool { get }
    var isReading: Bool { get }
    var isClear: Bool { get }
    /// Whether the station has clearly stopped. Nothing is read after that.
    var hasStopped: Bool { get }
    /// What became certain, and how many steps ago it was sent.
    var letters: [(character: Character, ago: Double, quality: Float)] { get set }
}

/// What MFSK, DominoEX and THOR have in common: one of several tones at a time, and all steps equally long. This finds such stations and
/// follows their frequency and their rhythm. What the tones say is up to each mode.
enum Tones {
    struct Format: Hashable {
        let kind: Message.Kind, name: String, tones: Int, baud: Double
        /// How far the tones are apart, in units of the least that keeps them from disturbing each other.
        var spacing = 1
        /// How many steps the bits of one tone are apart, where errors can be mended.
        var depth = 0
        var bits: Int { tones.trailingZeroBitCount }
        var gap: Double { Double(spacing) * baud }
        /// From the lowest tone to the highest.
        var width: Double { Double(tones - 1) * gap }
        fileprivate func reader() -> ToneReader {
            switch kind {
            case .thor: let s = Domino.Steps(); return MFSK.Reader(bits: 4, depth: depth, weight: 0.13) { s.soft($0) }
            case .domino: return Domino.Reader()
            default: let n = bits; return MFSK.Reader(bits: n, depth: depth, weight: 0.36) { MFSK.soft($0, bits: n) }
            }
        }
    }
    /// What is listened for everywhere. Those in one row have the same tones at the same speed, and differ only in what they mean.
    static let usual = MFSK.usual.map { [$0] } + Domino.speeds.filter { $0.spacing == 1 }.map(Domino.formats)
    /// What is read once somebody announces it.
    static let others = [MFSK.slow] + Domino.speeds.filter { $0.spacing > 1 }.flatMap(Domino.formats)
    static func format(named name: String) -> Format? { (usual.flatMap { $0 } + others).first { $0.name == name } }

    /// How much the strongest of so many tones has of the whole, if there is only noise.
    static func chance(_ tones: Int) -> Float { (1...tones).reduce(Float(0)) { $0 + 1 / Float($1) } / Float(tones) }

    /// Which tones were the strongest in the last steps, and how much they stood out.
    struct Past {
        private var used: [Int] = [], shares: [Float] = []
        private let tones: Int
        private var beside: [Int] = []
        /// More than noise has.
        let least: Float
        init(_ tones: Int) { self.tones = tones; least = 1.2 * chance(tones) }
        fileprivate mutating func add(_ tones: [Float], _ top: Int) {
            used.append(top); if used.count > 60 { used.removeFirst() }
            shares.append(tones[top] * tones[top] / max(1e-20, tones.reduce(0) { $0 + $1 * $1 })); if shares.count > 200 { shares.removeFirst() }
        }
        /// Differences stay the same one tone too high or too low, so with 18 tones that is only noticed when one comes from just outside
        /// (`side` is 1 above and -1 below), while the one at the other end never does. Says which way to go.
        fileprivate mutating func lean(_ side: Int) -> Int {
            beside.append(side); if beside.count > 60 { beside.removeFirst() }
            guard side != 0, beside.count(where: { $0 == side }) > 1, !used.contains(side > 0 ? 0 : tones - 1) else { return 0 }
            beside = []; used = used.map { $0 - side }
            return side
        }
        /// Both are steps ago, and the latest one is 0.
        func share(from a: Int, to b: Int) -> Float { let last = shares.count - 1; return vDSP.mean(shares[max(0, last - a)...max(0, last - b)]) }
        private var last: ArraySlice<Int> { used.suffix(40) }
        private var most: Int { Dictionary(grouping: last) { $0 }.values.map(\.count).max() ?? 0 }
        /// A tone that stands still is no station, however well it fits.
        var isMoving: Bool { Set(last).count > 5 && most * 2 < last.count }
        /// A text uses all tones about equally, while Hellschreiber and voices prefer a few.
        var isEven: Bool { Set(last).count > 10 && most * 3 < last.count }
        /// With 18 tones none follows itself or the one below it. In anything else that happens every ninth time.
        var isPossible: Bool { tones != 18 || zip(last, last.dropFirst()).count { ($1 - $0 + 18) % 18 < 2 } < 4 }
    }

    // MARK: One station

    /// Reads one station. The frequency needs to be right to a quarter of a tone and the beginning of a step to an eighth. Both are followed from there.
    final class Channel {
        /// Of those with the same tones, the first until it's clear which one it is.
        private(set) var format: Format
        /// The middle between all tones.
        private(set) var hz: Double
        /// Everything read since the last time somebody took it away.
        var letters: [Typing.Letter] = []
        /// Seconds it has listened, and the last moment that was read well.
        private(set) var time: Double, good = -1.0
        private(set) var isRight = false
        var hasStopped: Bool { isRight && readers[0].reader.hasStopped }
        /// Seconds until something is certain.
        var delay: Double { readers[0].reader.delay / format.baud }
        private var readers: [(format: Format, reader: ToneReader)]
        private let source: Double, by: Int, each: Double, size: Int, filters: (FIR, FIR), tables: [[(c: [Float], s: [Float])]], edges: [(c: [Float], s: [Float])]
        private var phase = 0.0, left: [Float] = [], z = IQ(), next: Double, count = 0, past: Past, began: Double

        /// `sound` begins at `time`, and one of the steps `shift` values later.
        init(_ formats: [Format], hz: Double, rate: Double, time: Double = 0, shift: Double) {
            let f = formats[0]
            format = f; self.hz = hz; self.time = time; began = time; source = rate; past = Past(f.tones); readers = formats.map { ($0, $0.reader()) }
            by = max(1, Int(rate / f.baud / 64)); let slow = rate / Double(by)
            each = slow / f.baud; size = Int(each); let n = size
            let taps = lowpass(cutoff: f.width / 2 + 2.5 * f.baud, rate: rate, taps: 16 * by + 1)
            filters = (FIR(taps, by: by), FIR(taps, by: by)); next = (shift + Double(8 * by)) / Double(by)
            // A quarter of a step in frequency too low, right, and too high.
            func table(_ t: Int, _ off: Double) -> (c: [Float], s: [Float]) {
                let w = 2 * Double.pi * ((Double(t) - Double(f.tones - 1) / 2) * f.gap + off * f.baud) / slow
                return ((0..<n).map { Float(cos(w * Double($0))) }, (0..<n).map { Float(sin(w * Double($0))) })
            }
            tables = [-0.25, 0, 0.25].map { off in (0..<f.tones).map { table($0, off) } }
            edges = f.kind == .mfsk ? [] : [table(-1, 0), table(f.tones, 0)]
        }

        func process(_ sound: [Float]) {
            let some = by * (size / 2), x = left + sound, n = x.count / some * some
            for at in stride(from: 0, to: n, by: some) { take(x[at..<(at + some)]) }
            left = Array(x[n...])
        }
        private func take(_ x: ArraySlice<Float>) {
            let n = x.count, step = 2 * Double.pi * hz / source, angles = (0..<n).map { Float(phase + step * Double($0)) }
            phase = (phase + step * Double(n)).truncatingRemainder(dividingBy: 2 * .pi); time += Double(n) / source
            z.re += filters.0(vDSP.multiply(x, vForce.cos(angles))); z.im += filters.1(vDSP.multiply(x, vDSP.negative(vForce.sin(angles))))
            while Int(next) + size + size / 8 + 1 < z.count { symbol() }
            let old = Int(next) - size
            if old > 0 { z.re.removeFirst(old); z.im.removeFirst(old); next -= Double(old) }
        }
        private func power(_ tone: Int, _ at: Int, _ off: Int) -> Float { power(tables[off][tone], at) }
        private func power(_ t: (c: [Float], s: [Float]), _ at: Int) -> Float {
            let a = z.re[at..<(at + size)], b = z.im[at..<(at + size)]
            let r = vDSP.dot(a, t.c) + vDSP.dot(b, t.s), i = vDSP.dot(b, t.c) - vDSP.dot(a, t.s)
            return r * r + i * i
        }

        private func symbol() {
            let at = max(size / 8, Int(next.rounded())), tones = (0..<format.tones).map { power($0, at, 1).squareRoot() }, top = tones.indices.max { tones[$0] < tones[$1] }!
            next += each
            // Follows the station where it's clear, and looks around a little at the beginning.
            if count < 60 || readers.contains(where: \.reader.isClear) {
                let early = power(top, at - size / 8, 1), late = power(top, at + size / 8, 1), down = power(top, at, 0), up = power(top, at, 2)
                next += 0.02 * each * Double((late - early) / max(late + early, 1e-20)); hz += 0.02 * format.baud * Double((up - down) / max(up + down, 1e-20))
            }
            count += 1; past.add(tones, top)
            if !edges.isEmpty {
                let e = edges.map { power($0, at).squareRoot() }
                hz += Double(past.lean(max(e[0], e[1]) < 2 * tones[top] ? 0 : e[0] > e[1] ? -1 : 1)) * format.gap
            }
            for r in readers { r.reader.take(tones, past) }
            if !isRight, let r = readers.first(where: \.reader.isRight) { isRight = true; format = r.format; readers = [r] }
            /// The end of the step that is complete now.
            let now = time - Double(z.count - at - size) / each / format.baud, reader = readers[0].reader
            for r in readers where r.reader.isReading { good = max(good, now - r.reader.delay / format.baud) }
            guard isRight else { return }       // they wait until it's certain whose letters they are
            for l in reader.letters { let t = now - l.ago / format.baud; if t > began { letters.append(Typing.Letter(character: l.character, time: t, quality: l.quality)) } }
            reader.letters = []
        }
    }

    // MARK: Finding stations

    /// Looks for places where one of the tones stands out at every step, and the tones keep changing. `shift` is where a step begins, in values of sound.
    static func find(_ x: [Float], rate: Double, in range: ClosedRange<Double>, _ f: Format) -> [(hz: Double, shift: Double, score: Float)] {
        let each = rate / f.baud, size = Int(each), step = each / 4, window = 40, hop = 8
        // About four places for each tone, and a length that can be calculated fast.
        let full = (5...13).flatMap { n in [4, 5, 6].map { $0 << n } }.filter { Double($0) >= 3.6 * each }.min()!
        let frames = Int((Double(x.count - size - 1) / step).rounded(.down)) + 1, bin = rate / Double(full), half = f.width / 2
        guard frames >= 4 * window, let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self) else { return [] }
        let low = max(1, Int(((range.lowerBound - half) / bin).rounded(.up))), wide = Int((range.upperBound - half) / bin) - low + 1, places = (0..<f.tones).map { Int((Double($0) * f.gap / bin).rounded()) }
        guard wide > 0 else { return [] }
        let none = [Float](repeating: 0, count: full), pad = [Float](repeating: 0, count: full - size)
        var shares = [Float](repeating: 0, count: frames * wide), strongest = [Int32](repeating: 0, count: frames * wide)
        for t in 0..<frames {
            let at = Int((Double(t) * step).rounded()), (r, i) = dft.transform(real: Array(x[at..<(at + size)]) + pad, imaginary: none), span = low..<(low + wide + places.last!)
            let power = vDSP.add(vDSP.square(r[span]), vDSP.square(i[span]))
            var all = [Float](repeating: 1e-20, count: wide), top = [Float](repeating: 0, count: wide)
            // This is where most of the time goes, so it's written in a way that does several places at once.
            power.withUnsafeBufferPointer { power in all.withUnsafeMutableBufferPointer { all in top.withUnsafeMutableBufferPointer { top in strongest.withUnsafeMutableBufferPointer { strongest in
                let which = strongest.baseAddress! + t * wide
                for (q, p) in places.enumerated() {
                    let row = power.baseAddress! + p, tone = Int32(q)
                    for k in 0..<wide { let v = row[k], isMore = v > top[k]; all[k] += v; top[k] = isMore ? v : top[k]; which[k] = isMore ? tone : which[k] }
                }
            } } } }
            vDSP.divide(top, all, result: &shares[(t * wide)..<((t + 1) * wide)])
        }
        var best = [(score: Float, slot: Int)](repeating: (0, 0), count: wide); let least = 1.2 * chance(f.tones) * Float(window)
        // Many stations begin with the lowest tone alone, which stands out even better, but says nothing.
        func isMoving(_ k: Int, _ from: Int) -> Bool {
            var heard: UInt64 = 0
            for i in 0..<window { heard |= 1 << UInt64(strongest[(from + 4 * i) * wide + k]) }
            return heard.nonzeroBitCount >= 8
        }
        // All the time counts, not only the best part. A part that happens to leave out the highest tone fits one tone too low just as well.
        for slot in 0..<4 {
            var score = [Float](repeating: 0, count: wide)
            for start in stride(from: 0, through: (frames - 1 - slot) / 4 + 1 - window, by: hop) {
                var sum = [Float](repeating: 0, count: wide)
                for s in start..<(start + window) { let at = (4 * s + slot) * wide; vDSP.add(sum, shares[at..<(at + wide)], result: &sum) }
                for k in 0..<wide where sum[k] > least && isMoving(k, 4 * start + slot) { score[k] += sum[k] - least }
            }
            for k in 0..<wide where score[k] > best[k].score { best[k] = (score[k], slot) }
        }
        let reach = Int(2 * f.baud / bin)
        return best.indices.compactMap { k in
            let b = best[k]
            guard b.score > 0, (max(0, k - reach)...min(wide - 1, k + reach)).allSatisfy({ best[$0].score < b.score || $0 == k }) else { return nil }
            return (Double(low + k) * bin + half, Double(b.slot) * step, b.score)
        }.sorted { $0.score > $1.score }
    }

    // MARK: Everybody

    final class Station: TypingStation {
        fileprivate let channel: Channel
        let start: Double
        fileprivate(set) var isOver = false
        /// It has said that this was all, but stays for a moment, so that its text can be read to the end.
        fileprivate var isDone = false, count = 0
        var letters: [Typing.Letter] = []
        var format: Format { channel.format }
        var kind: Message.Kind { format.kind }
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
        /// Enough to be certain of the usual kinds. The slow ones take longer.
        private static let usually = 11.0
        /// A little more, so that the beginning is still there when somebody is found.
        private var kept: Double { expected.isEmpty ? Self.usually + 3 : 36 }
        init(rate: Double, in range: ClosedRange<Double>) { self.rate = rate; self.range = range }

        func process(_ new: [Float]) {
            sound += new; end += Double(new.count) / rate
            for s in stations where !s.isOver && !s.isDone { s.channel.process(new); take(s) }
            if end - searched >= 2.5 { searched = end; search() }
            sound.removeFirst(max(0, sound.count - Int(kept * rate))); gone.removeAll { end - $0.heard > kept }
            for s in stations where !s.isOver && end - s.heard > s.channel.delay + 4 { stop(s) }
        }
        /// A few letters can come from anything. They mustn't hide the beginning of somebody real.
        private func stop(_ s: Station) { s.isOver = true; if !s.isDone, s.count >= 8 { gone.append((s.hz, s.format.width, s.heard)) } }
        private func take(_ s: Station) {
            s.letters += s.channel.letters; s.count += s.channel.letters.count; s.channel.letters = []
            // A mark says that this is the end. Whoever answers may be a little beside, which the steps of THOR wouldn't tell.
            if let i = s.letters.firstIndex(where: { $0.character == "\u{4}" }) { s.isDone = true; gone.append((s.hz, s.format.width, s.letters[i].time)); s.letters.removeSubrange(i...)
            } else if s.channel.hasStopped { s.isDone = true; gone.append((s.hz, s.format.width, s.heard)) }
        }
        /// A tune ended here. It mustn't be read as the first letters of what it announces.
        func skip(_ hz: Double, until time: Double) { gone.append((hz, 170, time)) }

        private func search() {
            for f in usual { search(f, min(sound.count, Int(Self.usually * rate)), range) }
            expected.removeAll { e in end - e.time > 60 && !stations.contains { !$0.isOver && $0.format == e.format } }
            for e in expected { search([e.format], sound.count, (e.hz - 15)...(e.hz + 15)) }
        }
        /// Searches in the last `recent` values, and reads from the beginning of what is there.
        private func search(_ formats: [Format], _ recent: Int, _ range: ClosedRange<Double>) {
            let f = formats[0], from = end - Double(sound.count) / rate, each = rate / f.baud
            for c in find(Array(sound.suffix(recent)), rate: rate, in: range, f).prefix(6) {
                let close = stations.filter { !$0.isOver && abs($0.hz - c.hz) < ($0.format.width + f.width) / 2 + f.baud }, near = close.filter { !$0.isDone }
                guard near.allSatisfy({ end - $0.heard > $0.channel.delay + 1.5 }) else { continue }
                // Nothing is read twice.
                let before = gone.filter { abs($0.hz - c.hz) < ($0.width + f.width) / 2 + f.baud }.map(\.heard) + near.map(\.heard), begin = max(from, before.max() ?? from), skip = Int((begin - from) * rate)
                let piece = Array(sound[skip...]), shift = (c.shift + Double(sound.count - recent - skip)).truncatingRemainder(dividingBy: each)
                func read(_ hz: Double) -> Channel { let c = Channel(formats, hz: hz, rate: rate, time: begin, shift: shift < 0 ? shift + each : shift); c.process(piece); return c }
                var channel = read(c.hz)
                // It went to the next tone on the way, so the beginning is read again from there.
                if channel.isRight, abs(channel.hz - c.hz) > f.gap * 0.6 { let again = read(c.hz + ((channel.hz - c.hz) / f.gap).rounded() * f.gap); if again.isRight { channel = again } }
                guard channel.isRight else { continue }
                close.forEach(stop)
                let s = Station(channel, start: channel.letters.first?.time ?? begin); take(s); stations.append(s)
            }
        }
        /// Somebody said that this kind comes at this place.
        func expect(_ f: Format, at hz: Double) { expected.removeAll { $0.format == f && abs($0.hz - hz) < 15 }; expected.append((f, hz, end)) }
        /// Forgets those that have stopped.
        func clean(at now: Double) { stations.removeAll { $0.isOver && $0.letters.isEmpty } }
        /// Nothing more will come, but the last letters aren't certain yet.
        func finish() { for s in stations where !s.isOver && !s.isDone { s.channel.process([Float](repeating: 0, count: Int((s.channel.delay + 0.5) * rate))); take(s) } }
    }

    // MARK: Sending, for the demo and the tests

    static func sound(_ all: [Int], hz: Double, _ f: Format, rate: Double) -> [Float] {
        var phase = 0.0
        return (0..<Int(Double(all.count) / f.baud * rate)).map { i in
            phase += 2 * .pi * (hz - f.width / 2 + Double(all[min(all.count - 1, Int(Double(i) / rate * f.baud))]) * f.gap) / rate
            return Float(sin(phase.truncatingRemainder(dividingBy: 2 * .pi)))
        }
    }
}
