import Accelerate
import Foundation

/// MT63, for typing to each other: 64 tones at once, side by side. Each letter is spread over all of them and over 32 or 64 steps, so that neither
/// a crackle nor a carrier can wipe it out. Pawel Jalocha (SP9VRC) made it. The ARRL describes tones, speeds and the Walsh code; which tone carries
/// which bit, and how much later, was measured from recordings whose text is known.
enum MT63 {
    static let tones = 64, widths = [500.0, 1_000, 2_000]
    private static let eighths = 8

    /// How many steps later each tone sends its bit of a letter. The odd tones are half a step behind the even ones besides.
    static func delays(isLong: Bool) -> [Int] {
        var all = [0], at = 0
        for k in 1..<tones { at -= isLong ? k : [4, 5, 6, 7][(k - 1) % 4]; all.append((at % 64 + 64) % (isLong ? 64 : 32)) }
        return all
    }
    /// The sums over all 64 patterns at once (fast Walsh-Hadamard transform).
    static func walsh(_ x: [Float]) -> [Float] {
        var a = x, h = 1
        while h < a.count { for i in stride(from: 0, to: a.count, by: 2 * h) { for j in i..<(i + h) { let p = a[j], q = a[j + h]; a[j] = p + q; a[j + h] = p - q } }; h *= 2 }
        return a
    }

    // MARK: One station

    /// Reads one station whose lowest tone and steps are known roughly, and follows both.
    fileprivate final class Channel {
        let width: Double, rate: Double, step: Int, baud: Double
        private(set) var low: Double
        /// A letter for every step, in both kinds at once: what it is, how well it fits, and when its first bit came.
        private(set) var read: [[(code: Int, fit: Float, time: Double)]] = [[], []]
        private let dft: vDSP.DiscreteFourierTransform<Float>, full: Int, shape: [Float], order = [MT63.delays(isLong: false), MT63.delays(isLong: true)]
        private var sound: [Float] = [], at: Double, next: Double, rows: [[Float]] = [], done = 0, before: [[(Float, Float)]] = [[], [], []], lean: (Float, Float) = (0, 0), early: Float = 0, late: Float = 0, count = 0, level: Float = 0
        /// How even all tones are. In noise it's about 0.6, and little if there is only one tone with its faint edges, as in most other modes.
        private var even: Float = 0.6
        /// `sound` given later begins at sample `at`, and a step of the even tones at `next`.
        init(_ width: Double, low: Double, next: Double, at: Double, rate: Double) {
            self.width = width; self.low = low; self.next = next; self.at = at; self.rate = rate; baud = width / 100; step = Int(rate / baud); full = step * 32 / 25
            dft = try! vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self)
            let n = step; shape = (0..<n).map { Float(0.5 * (1 - cos(2 * .pi * (Double($0) + 0.5) / Double(n)))) }
        }
        /// The phase of the lowest tone at sample `since`, in turns. It goes on from there when its frequency is corrected, instead of jumping.
        private var phase = 0.0, since = 0.0
        private func tune(to hz: Double, at time: Double) { phase = (phase + low * (time - since) / rate).truncatingRemainder(dividingBy: 1); since = time; low = hz }
        /// All tones at a moment, the odd ones half a step later, with the phase they would have had at the very beginning. So it stays the same from step to step, however long a step is.
        private func hear(_ start: Double) -> [(Float, Float)] {
            var out = [(Float, Float)](repeating: (0, 0), count: MT63.tones)
            for half in 0..<2 {
                let from = Int((start + Double(half * step) / 2).rounded()), i = from - Int(at), turn = 2 * Double.pi * low / rate, pad = [Float](repeating: 0, count: full - step)
                let begin = 2 * .pi * (phase + low * (Double(from) - since) / rate).truncatingRemainder(dividingBy: 1), angles = (0..<step).map { Float(begin + turn * Double($0)) }, piece = vDSP.multiply(Array(sound[i..<(i + step)]), shape)
                let (r, j) = dft.transform(real: vDSP.multiply(piece, vForce.cos(angles)) + pad, imaginary: vDSP.multiply(piece, vDSP.negative(vForce.sin(angles))) + pad)
                for k in stride(from: half, to: MT63.tones, by: 2) {
                    let a = -2 * Double.pi * (Double(k) * width / 64 * Double(from) / rate).truncatingRemainder(dividingBy: 1), c = Float(cos(a)), s = Float(sin(a)); out[k] = (r[2 * k] * c - j[2 * k] * s, r[2 * k] * s + j[2 * k] * c)
                }
            }
            return out
        }
        func process(_ new: [Float]) {
            sound += new; let side = Double(step) / 8
            while Int(next + 1.5 * Double(step) + side) + 2 < Int(at) + sound.count {
                if next - side < at { next += Double(step); continue }
                for (j, off) in [0, -side, side].enumerated() {
                    let now = hear(next + off); defer { before[j] = now }
                    guard !before[j].isEmpty else { continue }
                    // How far each phase went, compared with a tone that just goes on.
                    let d = zip(now, before[j]).map { a, b in (a.0 * b.0 + a.1 * b.1, a.1 * b.0 - a.0 * b.1) }
                    if j == 0 { take(d) } else {
                        var sum: Float = 0; let turn = atan2(lean.1, lean.0) / 2, c = cos(turn), s = sin(turn)
                        for v in d { let m = max(hypot(v.0, v.1), 1e-20), r = (v.0 * c + v.1 * s) / m; sum += (2 * r * r - 1) * min(1, m / max(level, 1e-20)) }
                        if j == 1 { early += (sum - early) * 0.08 } else { late += (sum - late) * 0.08 }
                    }
                }
                count += 1; next += Double(step)
                // Follows the sender's clock, but only if there is a sender.
                if count > 12, isSure, early + late > 0 { next += max(-1, min(1, Double((late - early) / (late + early)))) * Double(step) * 0.01 }
            }
            let old = Int(next - Double(step) / 4) - Int(at); if old > 0 { sound.removeFirst(min(old, sound.count)); at += Double(old) }
        }
        private func take(_ d: [(Float, Float)]) {
            let sizes = d.map { hypot($0.0, $0.1) }, usual = sizes.sorted()[sizes.count / 2]; level = level == 0 ? usual : level * 0.9 + 0.1 * usual
            even += (usual / max(vDSP.mean(sizes), 1e-20) - even) * 0.1
            var r: Float = 0, i: Float = 0
            for (v, m) in zip(d, sizes) where m > 0 { let x = v.0 / m, y = v.1 / m; r += x * x - y * y; i += 2 * x * y }
            lean.0 = lean.0 * 0.9 + 0.1 * r; lean.1 = lean.1 * 0.9 + 0.1 * i
            let turn = atan2(lean.1, lean.0) / 2, c = cos(turn), s = sin(turn)
            rows.append(zip(d, sizes).map { v, m in (v.0 * c + v.1 * s) / max(m, 1e-20) * min(1, m / max(usual, 1e-20)) })
            if isSure { tune(to: low + Double(turn) / (2 * .pi) * baud * 0.05, at: next) }
            for (k, order) in order.enumerated() {
                let first = rows.count + done - 1 - (k == 0 ? 31 : 63); guard first >= done else { continue }
                var bits = [Float](repeating: 0, count: MT63.tones), all: Float = 0
                for t in 0..<MT63.tones { let v = rows[first - done + order[t]][t]; bits[MT63.tones - 1 - t] = v; all += abs(v) }
                let y = MT63.walsh(bits), top = y.indices.max { abs(y[$0]) < abs(y[$1]) }!
                read[k].append((top + (y[top] > 0 ? 64 : 0), even > 0.35 ? abs(y[top]) / max(all, 1e-9) : 0, (next - Double((k == 0 ? 31 : 63) * step)) / rate))
            }
            if rows.count > 64 { rows.removeFirst(); done += 1 }
        }
        /// Whether the tones agree. In noise they do so with about 0.03, at most 0.07.
        private var isSure: Bool { hypot(lean.0, lean.1) > 0.2 * Float(MT63.tones) }
        func forget(_ k: Int, _ n: Int) { read[k].removeFirst(n) }
    }

    final class Station: TypingStation {
        let kind = Message.Kind.mt63, start: Double
        fileprivate let channel: Channel
        fileprivate(set) var heard: Double, isOver = false
        var letters: [Typing.Letter] = []
        var hz: Double { channel.low + channel.width / 64 * 31.5 }
        var name: String { "MT63-\(Int(channel.width))\(which == 1 ? "L" : "S")" }
        /// Short or long. Without letters both sound the same, so it isn't known before some have come.
        private(set) var which: Int?, isUpsideDown = false
        private var recent: [[(code: Int, fit: Float, time: Double)]] = [[], []], good: [[(code: Int, fit: Float, time: Double)]] = [[], []]
        /// How well the letters fit. While nobody types, wrong places read the same three or four letters over and over, so only one that differs
        /// from the last four counts.
        private(set) var sum: Float = 0, count = 0
        private var previous: [Int] = []
        private static func news(_ all: [(code: Int, fit: Float, time: Double)], after previous: inout [Int]) -> [Float] {
            all.compactMap { l in defer { previous = previous.suffix(3) + [l.code] }; return previous.contains(l.code) ? nil : l.fit }
        }
        var fit: Float { sum / Float(max(1, count)) }
        /// How many letters there were, and how many of them are what people type. At wrong places many are control codes and rare signs.
        private var all = 0, usual = 0
        /// A few letters fit noise by chance more easily than many.
        var isText: Bool { count >= 10 && fit > MT63.good + 1 / Float(count) && usual * 10 > all * 7 }
        /// Zero as long as there are too few letters to tell. At random more than half of all codes are usual ones.
        fileprivate var trust: Float { count < 8 ? 0 : fit * max(0.01, 2 * Float(usual) / Float(all) - 1) }
        fileprivate var isCertain: Bool { trust > 0.6 }
        /// Half a station above or below the right place, half of the tones still make up letters, and some of them pass for words.
        fileprivate var hasWords: Bool { isText && Typing.isLanguage(String(letters.suffix(200).map(\.character))) }
        /// How well its best letters fitted when it was found.
        fileprivate let first: Float
        fileprivate init(_ c: Channel, start: Double, fit: Float) { channel = c; self.start = start; heard = start; first = fit }
        /// A letter counts if those around it fit as well.
        fileprivate func take(isOver last: Bool = false) {
            for k in 0..<2 {
                let all = channel.read[k]; channel.forget(k, all.count); if which == 1 - k { continue }
                recent[k] += all; let i = MT63.beside
                while recent[k].count > 2 * i || last && recent[k].count > i {
                    let l = recent[k][i], near = recent[k].prefix(2 * i + 1), fit = near.reduce(Float(0)) { $0 + $1.fit } / Float(near.count)
                    if fit > MT63.good { heard = max(heard, l.time + Double(k == 0 ? 32 : 64) / channel.baud); if l.time >= start, l.code & 63 != 0 { good[k].append(l) } }
                    recent[k].removeFirst()
                }
            }
            if which == nil {
                // The wrong kind fits only by chance, or where the same letter comes again and again.
                let new = good.map { all in var none: [Int] = []; return Self.news(all, after: &none) }, n = new.map { $0.reduce(0, +) }
                guard let k = (0..<2).max(by: { n[$0] < n[$1] }), new[k].count >= (last ? 4 : 8), n[k] > 2 * n[1 - k] else { return }
                which = k
                // Letters and spaces are common, and what is 64 places away from them isn't.
                func usual(_ c: Int) -> Bool { c == 32 || 97...122 ~= c || 65...90 ~= c }
                isUpsideDown = good[k].count { usual($0.code ^ 64) } > good[k].count { usual($0.code) }
            }
            guard let k = which else { return }
            let new = Self.news(good[k], after: &previous); count += new.count; sum += new.reduce(0, +)
            for l in good[k] { all += 1; if MT63.isUsual(isUpsideDown ? l.code ^ 64 : l.code) { usual += 1 }; if let c = MT63.character(l.code, isUpsideDown) { letters.append(Typing.Letter(character: c, time: l.time, quality: min(1, l.fit))) } }
            good[k] = []
        }
    }
    fileprivate static let beside = 3
    /// How well letters have to fit on average. The best of 128 patterns fits noise with 0.32, and seldom with 0.4 for seven letters.
    fileprivate static let good: Float = 0.43
    fileprivate static func isUsual(_ c: Int) -> Bool { 97...122 ~= c || 65...90 ~= c || 48...57 ~= c || [32, 10, 13, 8, 44, 46, 45, 47, 63].contains(c) }
    /// Half a step rate too high or too low, every bit is the opposite, which is as far as 64 letters in the table.
    fileprivate static func character(_ code: Int, _ isUpsideDown: Bool) -> Character? {
        let c = isUpsideDown ? code ^ 64 : code; return c == 8 || c == 10 || c == 13 || 32..<127 ~= c ? Character(UnicodeScalar(UInt8(c))) : nil
    }

    // MARK: Everybody

    final class Band: TypingBand {
        /// Looks for 64 tones that turn their phases around or not, in one width.
        private final class Finder {
            let width: Double, rate: Double, step: Int, full: Int, hop: Int, low: Int, wide: Int, dft: vDSP.DiscreteFourierTransform<Float>, shape: [Float], turns: [(Float, Float)]
            var sound: [Float] = [], first = 0, frame = 0, past: [(re: [Float], im: [Float])] = [], re: [[Float]], im: [[Float]]
            init(_ width: Double, rate: Double, in range: ClosedRange<Double>) {
                self.width = width; self.rate = rate; step = Int(rate / width * 100); full = step * 32 / 25; hop = step / MT63.eighths; let bin = rate / Double(full), n = step, size = full
                low = max(1, Int(range.lowerBound / bin)); wide = Int(range.upperBound / bin) - low; let from = low
                dft = try! vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self)
                shape = (0..<n).map { Float(0.5 * (1 - cos(2 * .pi * (Double($0) + 0.5) / Double(n)))) }
                turns = (0..<wide).map { let a = -2 * Double.pi * (Double(from + $0) * Double(n) / Double(size)).truncatingRemainder(dividingBy: 1); return (Float(cos(2 * a)), Float(sin(2 * a))) }
                re = [[Float]](repeating: [Float](repeating: 0, count: wide), count: MT63.eighths); im = re
            }
            func process(_ new: [Float]) {
                sound += new; let none = [Float](repeating: 0, count: full), pad = [Float](repeating: 0, count: full - step); var at = 0
                while at + step <= sound.count {
                    let (r, i) = dft.transform(real: vDSP.multiply(Array(sound[at..<(at + step)]), shape) + pad, imaginary: none), now = (re: Array(r[low..<(low + wide)]), im: Array(i[low..<(low + wide)]))
                    if past.count == MT63.eighths {
                        let b = past.removeFirst(), o = frame % MT63.eighths
                        // Twice the angle is the same whether a phase turned around or not.
                        for k in 0..<wide {
                            let x = now.re[k] * b.re[k] + now.im[k] * b.im[k], y = now.im[k] * b.re[k] - now.re[k] * b.im[k], m = max(x * x + y * y, 1e-30), u = (x * x - y * y) / m, v = 2 * x * y / m
                            re[o][k] += ((u * turns[k].0 - v * turns[k].1) - re[o][k]) / 24; im[o][k] += ((u * turns[k].1 + v * turns[k].0) - im[o][k]) / 24
                        }
                    }
                    past.append(now); frame += 1; at += hop
                }
                sound.removeFirst(at); first += at
            }
            /// The best places: the lowest tone in hertz, the sample where a step begins, and how well all tones agree.
            func find(_ least: Float) -> [(low: Double, at: Double, fit: Float)] {
                guard frame > 12 * MT63.eighths, wide > 2 * MT63.tones else { return [] }
                var all: [(low: Double, at: Double, fit: Float)] = []; let bin = rate / Double(full), baud = width / 100
                for o in 0..<MT63.eighths { let half = (o + MT63.eighths / 2) % MT63.eighths; for p in 0..<(wide - 2 * MT63.tones + 1) {
                    var r: Float = 0, i: Float = 0
                    for k in stride(from: 0, to: MT63.tones, by: 2) { r += re[o][p + 2 * k] + re[half][p + 2 * k + 2]; i += im[o][p + 2 * k] + im[half][p + 2 * k + 2] }
                    let fit = hypot(r, i) / Float(MT63.tones); guard fit > least else { continue }
                    all.append((Double(low + p) * bin + Double(atan2(i, r)) / 2 / (2 * .pi) * baud, Double(first) + Double((o - frame % MT63.eighths + MT63.eighths) % MT63.eighths * hop), fit))
                } }
                var best: [(low: Double, at: Double, fit: Float)] = []
                for a in all.sorted(by: { $0.fit > $1.fit }) where !best.contains(where: { abs($0.low - a.low) < width / 2 }) { best.append(a) }
                return best
            }
        }
        private let rate: Double, range: ClosedRange<Double>, finders: [Finder]
        private var sound: [Float] = [], end = 0, searched = 0
        private(set) var stations: [Station] = []
        var everybody: [TypingStation] { stations.filter { range.contains($0.hz) } }
        /// So many seconds of sound, enough for all the steps of a letter and the time it takes to be sure.
        private static let kept = 40.0
        private static func kept(_ width: Double) -> Double { width == 500 ? 40 : width == 1_000 ? 24 : 14 }
        /// Noise makes the tones agree with less than 0.06 wherever one looks.
        private static let least: Float = 0.085

        /// `rate` has to be 12,000. The range is that of the middle of a station, which may reach beyond it.
        init(rate: Double, in range: ClosedRange<Double>) { self.rate = rate; self.range = range; finders = MT63.widths.map { Finder($0, rate: rate, in: max(60, range.lowerBound - $0 * 0.55)...min(3_300, range.upperBound + $0 * 0.55)) } }

        func process(_ new: [Float]) {
            sound += new; end += new.count
            for s in stations where !s.isOver { s.channel.process(new); s.take(); if Double(end) / rate - s.heard > 25 / s.channel.baud + 2 { s.isOver = true } }
            for f in finders { f.process(new) }
            if end - searched >= Int(1.5 * rate) { searched = end; search() }
            sound.removeFirst(max(0, sound.count - Int(Self.kept * rate)))
        }
        func finish() {
            // The last letters need a few steps more.
            for s in stations where !s.isOver { s.channel.process([Float](repeating: 0, count: 5 * s.channel.step)); s.take(isOver: true); s.isOver = true }
        }
        func clean(at now: Double) { stations.removeAll { $0.isOver && ($0.letters.isEmpty || !range.contains($0.hz)) } }

        private func search() {
            let places = finders.flatMap { f in f.find(Self.least).map { (f, $0) } }.sorted { $0.1.fit > $1.1.fit }
            for (f, place) in places {
                let middle = place.low + f.width / 64 * 31.5
                // Every second tone of a wide station looks like a narrow one, and one tone too high or too low most of them still agree.
                // So whoever fits better stays, and as long as somebody hasn't said any words, others may try.
                let near = stations.filter { !$0.isOver && abs($0.hz - middle) < ($0.channel.width + f.width) * 0.48 }
                // How well the tones agree tells them apart: at the right place twice as well.
                func blocks(_ s: Station) -> Bool {
                    s.isCertain || s.hasWords && place.fit < 1.4 * (places.filter { $0.0.width == s.channel.width && abs($0.1.low - s.channel.low) < s.channel.width / 20 }.map(\.1.fit).max() ?? 0)
                }
                guard !near.contains(where: blocks), stations.count(where: { !$0.isOver }) < 12 else { continue }
                let sound = Array(sound.suffix(Int(Self.kept(f.width) * rate))), from = Double(end - sound.count); var best: (fit: Float, channel: Channel, j: Int, side: Int)?
                func attempt(_ j: Int, _ side: Int) {
                    let half = j % 2 == 0 ? 0 : Double(f.step) / 2, begin = place.at + half
                    let c = Channel(f.width, low: place.low + Double(j) * f.width / 64 + Double(side) * f.width / 200, next: from + (begin - from).truncatingRemainder(dividingBy: Double(f.step)), at: from, rate: rate); c.process(sound)
                    for which in 0..<2 where c.read[which].count >= 12 {
                        let fits = c.read[which].map(\.fit); var sum = fits[..<12].reduce(0, +), most = sum
                        for i in 12..<max(12, fits.count) { sum += fits[i] - fits[i - 12]; most = max(most, sum) }
                        if most / 12 > best?.fit ?? MT63.good { best = (most / 12, c, j, side) }
                    }
                }
                for j in [0, -1, 1, -2, 2] { attempt(j, 0) }
                // Half a step rate beside the right frequency the phases turn just as well, but the tones are weaker.
                if let j = best?.j { attempt(j, -1); attempt(j, 1) }
                guard let b = best else { continue }
                // Nothing is read twice.
                let last = stations.filter { $0.isOver && $0.isText && $0.channel.width == f.width && abs($0.hz - middle) < f.width / 4 }.map { $0.heard - Double($0.which == 1 ? 64 : 32) / f.width * 100 }.max() ?? 0
                let s = Station(b.channel, start: max(Double(end - sound.count) / rate, last), fit: b.fit); s.take()
                // Somebody who hasn't said enough yet can't show any trust, but whoever fits worse isn't right either.
                guard near.allSatisfy({ s.trust > 1.1 * $0.trust && b.fit > 0.9 * $0.first }) else { continue }
                for n in near { n.letters = []; n.isOver = true }
                stations.removeAll { s in near.contains { $0 === s } }; stations.append(s)
            }
        }
    }

    // MARK: Sending, for the tests

    /// `low` is the lowest tone. Before and after a text there are empty letters, as many as it takes to fill all the tones.
    static func sound(_ text: String, low: Double, width: Double = 1_000, isLong: Bool = true, rate: Double) -> [Float] {
        let order = delays(isLong: isLong), depth = isLong ? 64 : 32, empty = [Int](repeating: 0, count: depth), codes = empty + text.utf8.map { Int($0 & 127) } + empty, baud = width / 100, steps = codes.count + 1
        let patterns = (0..<64).map { r in (0..<64).map { n in (r & n).nonzeroBitCount % 2 == 0 } }
        var out = [Float](repeating: 0, count: Int(Double(steps + 1) / baud * rate))
        for k in 0..<tones {
            var points: [Float] = [1]
            for s in 0..<steps { let c = s - order[k], code = codes.indices.contains(c) ? codes[c] : 0; points.append(points.last! * (patterns[code & 63][63 - k] == (code >= 64) ? 1 : -1)) }
            let late = k % 2 == 0 ? 0 : 0.5, w = 2 * Double.pi * (low + Double(k) * width / 64) / rate, begin = Double(k * k) * 0.7
            for n in out.indices {
                let t = Double(n) / rate * baud - late, i = Int(max(0, t)), part = Float(1 - cos(.pi * (max(0, t) - Double(i)))) / 2, a = points[min(i, steps)], b = points[min(i + 1, steps)]
                out[n] += (a + (b - a) * part) * Float(sin((begin + w * Double(n)).truncatingRemainder(dividingBy: 2 * .pi)))
            }
        }
        return out.map { $0 / 8 }
    }
}
