import Accelerate
import Foundation

/// Hellschreiber, as radio amateurs use it since they found the field telex of the 1930s: letters are drawn, not sent as a code. Each is seven
/// columns wide, and a tone is on wherever there is ink, from the bottom to the top of one column and then of the next, 17.5 columns a second.
/// Written after the specification Murray Greenman (ZL1BPU) published.
enum Hell {
    /// Columns a second, and values for each column. Two are half a dot, the finest there is.
    static let speed = 17.5, rows = 28, mode = "Hellschreiber"
    /// After so many columns, almost six minutes, the rest comes as another picture.
    static let longest = 6_000
    private static let pace = speed * Double(rows)

    /// Where a station is: the rows above and below the letters are always empty.
    private struct Place { let hz: Double, phase: Int, empty: Float }

    // MARK: One station

    final class Station {
        let id = UUID(), hz: Double, start: Double
        /// How dark each place is, column after column, each from its bottom to its top: 0 is as faint as the empty rows, 1 as strong as the ink.
        private(set) var columns: [[Float]] = []
        fileprivate(set) var isOver = false, good: Double
        /// How strong it usually is. After a second without ink, the frame since when, and how often what came then did or didn't fit.
        fileprivate var level: Float = 0, rest: Int?, isSilent = false, fits = 0, fails = 0, isAnswer = false
        /// When something was last audible. After a pause, a short ending like PSE K is too little to tell who sends it, so it stays on this strip.
        fileprivate var heard = 0.0
        fileprivate var end: Double { max(good, heard) }
        /// Voices and music sometimes leave the same rows empty for some seconds. But their tones waver, and a text of fewer than ten letters says little.
        /// An answer to somebody who drew letters is most likely drawn too, so it can be short and weak.
        var isText: Bool { columns.count >= (isAnswer ? 20 : 70) && steady > (isAnswer ? 0.1 : 0.2) }
        var seconds: Double { Double(columns.count) / Hell.speed }
        /// How well the phase of the ink agrees with that of the column before: 1 for a tone that is only switched on and off, little for voices and music.
        var steady: Float { Float((steadyBefore + hypot(turns.re, turns.im)) / max(turns.all, 1e-20)) }
        private var turns = (re: 0.0, im: 0.0, all: 0.0), steadyBefore = 0.0, dots = IQ(), before = IQ()
        private let rate: Double, filters: (FIR, FIR), taps: Int
        private var tops: [Float] = [], phase = 0.0, z = IQ(), first = 0, next: Double, some: [Float] = [], ink: Float = 0, ground: Float = 0
        /// `sound` begins at sample `at`, and a column at `begin`.
        fileprivate init(_ hz: Double, rate: Double, at: Int, begin: Double) {
            self.hz = hz; self.rate = rate; first = at; next = begin; start = begin / rate; good = begin / rate
            // As long as one dot, and round like it.
            taps = Int(rate / Hell.speed / 7) | 1; let n = taps
            let shape = (0..<n).map { Float(0.5 * (1 - cos(2 * .pi * (Double($0) + 1) / Double(n + 1)))) }, all = vDSP.sum(shape)
            filters = (FIR(shape.map { $0 / all }, by: 1), FIR(shape.map { $0 / all }, by: 1))
        }
        fileprivate func process(_ x: [Float]) {
            let step = 2 * Double.pi * hz / rate, angles = x.indices.map { Float(phase + step * Double($0)) }
            phase = (phase + step * Double(x.count)).truncatingRemainder(dividingBy: 2 * .pi)
            z.re += filters.0(vDSP.multiply(x, vForce.cos(angles))); z.im += filters.1(vDSP.multiply(x, vDSP.negative(vForce.sin(angles))))
            while true {
                let i = Int(next.rounded()) - first
                guard i < z.count else { break }
                some.append(i < 0 ? 0 : hypot(z.re[i], z.im[i])); dots.re.append(i < 0 ? 0 : z.re[i]); dots.im.append(i < 0 ? 0 : z.im[i]); next += rate / Hell.pace
                if some.count == Hell.rows { compare(); add(some); some = []; before = dots; dots = IQ() }
            }
            let old = min(z.count, max(0, Int(next) - first - 4)); z.re.removeFirst(old); z.im.removeFirst(old); first += old
        }
        /// Moves everything up or down by one row, because the clocks of two sound cards never agree.
        fileprivate func shift(_ rows: Int) { next += Double(rows) * rate / Hell.pace }
        /// The row of the next value, counted as the rows of the whole reader are.
        fileprivate var phase0: Double { (next - Double(some.count) * rate / Hell.pace) / rate * Hell.pace }
        /// After a pause somebody else may go on, on a frequency that is a little different.
        fileprivate func pause() { steadyBefore += hypot(turns.re, turns.im); turns.re = 0; turns.im = 0 }
        private func compare() {
            guard before.count == Hell.rows else { return }
            var r: Float = 0, i: Float = 0, all: Float = 0
            for k in 0..<Hell.rows { r += dots.re[k] * before.re[k] + dots.im[k] * before.im[k]; i += dots.im[k] * before.re[k] - dots.re[k] * before.im[k]; all += hypot(dots.re[k], dots.im[k]) * hypot(before.re[k], before.im[k]) }
            turns.re += Double(r); turns.im += Double(i); turns.all += Double(all)
        }
        private func add(_ c: [Float]) {
            // The ink is as strong as the strongest places, the paper as the empty rows at both ends. Both change when the waves do.
            let top = c.max()!, bottom = (c[0] + c[1] + c[Hell.rows - 2] + c[Hell.rows - 1]) / 4
            ink = max(top, ink * 0.993); tops.append(top); ground = columns.isEmpty ? bottom : ground * 0.96 + 0.04 * bottom
            let range = max(ink - ground, 1e-9)
            columns.append(c.map { max(0, min(1, ($0 - ground) / range)) })
        }
        /// Takes what came after the last letter away.
        fileprivate func close(at time: Double) {
            let some = tops.prefix(max(0, Int((time - start) * Hell.speed))), usual = some.sorted().dropFirst(some.count * 3 / 4).first ?? 0
            let last = some.lastIndex { $0 > usual / 2 } ?? 0
            columns.removeLast(max(0, columns.count - last - 4)); tops = []; isOver = true
        }
    }

    // MARK: Everybody

    /// Finds and draws everybody between two frequencies.
    final class Band {
        private static let size = 98, full = 256, kept = 12.0, beside = 6
        /// How empty the empty rows have to be, compared with all. Noise never gets below 0.75.
        static let least: Float = 0.45
        private let rate: Double, low: Int, wide: Int, bin: Double, dft = try! vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        private let shape = (0..<size).map { Float(0.5 * (1 - cos(2 * .pi * (Double($0) + 0.5) / Double(size)))) }, none = [Float](repeating: 0, count: full), pad = [Float](repeating: 0, count: full - size)
        private var sound: [Float] = [], first = 0, frame = 0, searched = 0
        /// Strengths at each frequency, the latest last, and their means for each place in a column.
        private var power: [[Float]] = [], folds: [[Float]]
        /// How many columns each mean is made of.
        private var counts: [Float]
        private(set) var stations: [Station] = []
        private var cut: [(hz: Double, at: Double)] = []

        /// `rate` has to be 12,000.
        init(rate: Double, in range: ClosedRange<Double>) {
            self.rate = rate; bin = rate / Double(Self.full); low = Int((range.lowerBound / bin).rounded(.up)) - Self.beside; wide = Int(range.upperBound / bin) + Self.beside - low + 1
            folds = [[Float]](repeating: [Float](repeating: 0, count: wide), count: Hell.rows); counts = [Float](repeating: 0, count: wide)
        }
        private func sample(_ frame: Int) -> Double { Double(frame) * rate / Hell.pace }

        func process(_ new: [Float]) {
            sound += new
            for s in stations where !s.isOver {
                s.process(new)
                if s.columns.count >= Hell.longest { cut.append((s.hz, s.start * rate + Double(s.columns.count) * rate / Hell.speed)); s.isOver = true }
            }
            while Int(sample(frame)) + Self.size <= first + sound.count {
                let at = Int(sample(frame)) - first, (r, i) = dft.transform(real: vDSP.multiply(Array(sound[at..<(at + Self.size)]), shape) + pad, imaginary: none), span = low..<(low + wide)
                let p = vDSP.add(vDSP.square(r[span]), vDSP.square(i[span])); power.append(p)
                // A mean over the last five seconds.
                let row = frame % Hell.rows; if row == 0 { counts = counts.map { min(90, $0 + 1) } }
                folds[row] = vDSP.add(folds[row], vDSP.divide(vDSP.subtract(p, folds[row]), counts.map { max(1, $0) }))
                frame += 1
                if frame % Int(Hell.pace / 5) == 0 { rest() }
            }
            if frame - searched >= Int(Hell.pace / 2) { searched = frame; search() }
            let old = max(0, Int(sample(frame)) - Int(Self.kept * rate) - first); sound.removeFirst(min(old, sound.count)); first += old
            power.removeFirst(max(0, power.count - Int(Self.kept * Hell.pace))); cut.removeAll { $0.at < Double(first) }
        }
        func finish() { for s in stations where !s.isOver { s.close(at: s.end) } }
        func clean() { stations.removeAll(where: \.isOver) }

        private func place(_ s: Station) -> Int { max(Self.beside, min(wide - 1 - Self.beside, Int((s.hz / bin).rounded()) - low)) }
        /// The strength in the last second, and that of the noise beside it.
        private func lately(_ k: Int) -> (all: Float, noise: Float) {
            let n = Int(Hell.pace); var all: Float = 0, left: Float = 0, right: Float = 0
            for p in power.suffix(n) { all += p[k]; left += p[k - Self.beside]; right += p[k + Self.beside] }
            return (all / Float(n), min(left, right) / Float(n))
        }
        /// After a second without ink somebody else may answer, whose columns begin at another moment. So what was learnt here is
        /// forgotten until there are letters again.
        private func rest() {
            guard power.count > Int(Hell.pace) else { return }
            for s in stations where !s.isOver {
                let k = place(s), (all, noise) = lately(k), level = all - noise, isFaint = level < 0.12 * s.level
                let begins = s.rest == nil; if level > max(0.2 * s.level, 0.4 * noise) { s.heard = sample(frame) / rate }
                if begins { if isFaint { s.rest = frame - Int(0.9 * Hell.pace); s.isSilent = false; s.fits = 0; s.fails = 0; s.pause() } else { s.level += 0.05 * (level - s.level); continue } }
                else if s.fits + s.fails > 0 || all > 2.5 * noise || level > 0.3 * s.level { continue }
                // A signal that fades is still there.
                if all < 2.5 * noise { s.isSilent = true }
                // At first its faint edges too, however far they reach, or they would be taken for stations.
                for i in begins ? 0..<wide : (k - 5)..<(k + 6) where !stations.contains(where: { o in o !== s && !o.isOver && o.rest == nil && abs(place(o) - i) <= abs(k - i) }) { counts[i] = 0; for r in 0..<Hell.rows { folds[r][i] = 0 } }
            }
        }

        /// The strength in four rows and two on either side. Where it is least is the middle of the empty ones, however many there are.
        private func around(_ p: Int, _ k: Int) -> Float { (-2..<6).reduce(Float(0)) { $0 + folds[((p + $1) % Hell.rows + Hell.rows) % Hell.rows][k] } / 8 }
        private func middle(_ k: Int) -> Int { (0..<Hell.rows).min { around($0, k) < around($1, k) }! }

        private func search() {
            let now = sample(frame) / rate; guard frame > 60 * Hell.rows else { return }
            let all = (0..<wide).map { k in folds.reduce(Float(0)) { $0 + $1[k] } / Float(Hell.rows) }
            let places = (Self.beside..<(wide - Self.beside)).compactMap { k -> (k: Int, phase: Int, empty: Float)? in
                // Every sudden tone has faint edges far from itself, which come and go. A station is stronger than what is beside it.
                guard all[k] >= all[(k - 3)...(k + 3)].max()!, all[(k - Self.beside)..<k].min()! < all[k] / 2, all[(k + 1)...(k + Self.beside)].min()! < all[k] / 2 else { return nil }
                // Two dots in a row that are empty in all columns.
                let sums = (0..<Hell.rows).map { p in (0..<4).reduce(Float(0)) { $0 + folds[(p + $1) % Hell.rows][k] } / 4 }, p = sums.indices.min { sums[$0] < sums[$1] }!
                return sums[p] < Self.least * all[k] ? (k, middle(k), sums[p] / max(all[k], 1e-20)) : nil
            }
            for s in stations where !s.isOver {
                guard let c = places.first(where: { abs(Double(low + $0.k) * bin - s.hz) < 70 }) else { if now - s.good > 15 { s.close(at: s.end) }; continue }
                // Too little has been seen again since the pause.
                if s.rest != nil, counts[c.k] < 40 { continue }
                s.good = now
                // Its columns begin half way through the empty rows, as below.
                let own = Int((s.phase0 - Double(Self.size) / 2 / rate * Hell.pace).rounded()) - 2, off = ((c.phase - own) % Hell.rows + Hell.rows + Hell.rows / 2) % Hell.rows - Hell.rows / 2
                if s.rest != nil {
                    if s.fails >= 2 { continue }
                    // Ink where it has to be empty, or a much weaker signal: that is somebody else.
                    let (_, noise) = lately(c.k), mean = all[c.k] - noise, isOther = abs(off) > 3 && around(own, c.k) - noise > 0.4 * mean || s.isSilent && mean < 0.15 * s.level
                    if isOther { s.fails += 1 } else { s.fits += 1 }       // decided after two seconds. Until somebody else is found, below, everything stays on this strip.
                    if s.fits >= 3 { s.rest = nil; s.level = max(0, mean) }
                    if isOther { continue }
                }
                if off != 0, around(own, c.k) > 1.1 * around(c.phase, c.k), around(own, c.k) > 0.04 * all[c.k] { s.shift(off > 0 ? 1 : -1) }
            }
            for c in places.sorted(by: { all[$0.k] > all[$1.k] }) {
                let hz = center(c.k, all)
                let near = stations.filter { !$0.isOver && abs($0.hz - hz) < 150 }; guard near.allSatisfy({ $0.fails >= 2 }), counts[c.k] > 50 else { continue }
                let stop = near.compactMap(\.rest).max() ?? 0; guard isDrawn(c.k, c.phase, since: stop) else { continue }
                // Letters begin after the middle of the empty rows. Everything that is still there is drawn too, from where the station began.
                let from = frame - power.count, skip = ((c.phase + 2 - from) % Hell.rows + Hell.rows) % Hell.rows, columns = (power.count - skip) / Hell.rows, early = max(0, min(columns, (stop - from - skip + Hell.rows - 1) / Hell.rows))
                // How strong each column is, at its strongest place and on the whole, and how strong they were in the last two seconds.
                let strengths = (0..<columns).map { j in power[(skip + j * Hell.rows)..<(skip + (j + 1) * Hell.rows)].map { $0[c.k] } }, tops = strengths.map { $0.max()! }, means = strengths.map(vDSP.mean)
                let noise = lately(c.k).noise, ink = tops.suffix(40).sorted()[30], usual = max(0, vDSP.mean(means.suffix(40)) - noise), limit = max(0.15 * ink, min(7 * noise, 0.5 * ink))
                // Within three letters there's ink in nine columns at least, and more than noise. A click has less, and there may be a space after the first letter.
                let begin = (early..<max(early, columns - 20)).first { j in tops[j] > limit && tops[j..<(j + 21)].count { $0 > limit } >= 9 && vDSP.mean(means[j..<(j + 21)]) > 1.25 * noise + 0.15 * usual } ?? early
                let place = sample(from + skip + max(early, begin - 2) * Hell.rows) + Double(Self.size) / 2, column = rate / Hell.speed
                let at = cut.last { abs($0.hz - hz) < 100 && $0.at > place }.map { place + (($0.at - place) / column).rounded() * column } ?? place
                let s = Station(hz, rate: rate, at: first, begin: at); s.process(sound); s.good = now; s.level = max(0, all[c.k] - lately(c.k).noise); s.isAnswer = near.contains(where: \.isText); stations.append(s)
                // If the beginning is too long ago to be drawn again, it's on the other strip.
                for o in near { o.close(at: (begin > 0 ? sample(stop) : at) / rate) }
            }
        }
        /// The middle of the strength around a place.
        private func center(_ k: Int, _ all: [Float]) -> Double {
            let floor = all.sorted()[wide / 4]; var sum: Float = 0, off: Float = 0
            for i in max(0, k - 3)...min(wide - 1, k + 3) { let v = max(0, all[i] - floor); sum += v; off += v * Float(i - k) }
            return (Double(low + k) + Double(sum > 0 ? off / sum : 0)) * bin
        }
        /// Morse can have the same rhythm, but there a column is all ink or all paper. And a single click must not count for everything.
        private func isDrawn(_ k: Int, _ phase: Int, since stop: Int) -> Bool {
            let from = frame - power.count, skip = ((phase + 4 - from) % Hell.rows + Hell.rows) % Hell.rows, oldest = max(0, power.count - 100 * Hell.rows, stop - from) / Hell.rows * Hell.rows; var full = 0, broken = 0
            let tops = stride(from: oldest + skip, to: power.count - Hell.rows, by: Hell.rows).map { a in power[a..<(a + Hell.rows - 4)].map { $0[k] } }, ink = (tops.compactMap { $0.max() }.sorted().dropLast(tops.count / 20).last ?? 0)
            for c in tops where c.max()! > 0.4 * ink { if c.contains(where: { $0 < 0.12 * c.max()! }) { broken += 1 } else { full += 1 } }
            guard broken > 15, broken * 2 > full else { return false }
            // At 42 words a minute a dot is half a column, and then half of each column can look empty. But dashes run right through it, while in
            // drawn letters there's never any ink. The noise doesn't count, it's as strong beside the station.
            var rows = [Float](repeating: 0, count: Hell.rows), left: Float = 0, right: Float = 0
            for i in oldest..<power.count { rows[(from + i) % Hell.rows] += min(power[i][k], ink); left += power[i][k - Self.beside]; right += power[i][k + Self.beside] }
            let noise = min(left, right) / Float(Hell.rows), mean = vDSP.mean(rows), empty = (0..<4).reduce(Float(0)) { $0 + rows[(phase + $1) % Hell.rows] } / 4
            return empty < Self.least * mean && empty - noise < 0.15 * (mean - noise)
        }
    }

    // MARK: The picture

    /// The strip of paper, cut into lines between two words, or between two letters.
    static func picture(_ s: Station, isOver: Bool, note: String) -> Picture {
        let wide = 200, across = 6, down = 2, edge = 8, all = s.columns, blank = all.map { c in c.allSatisfy { $0 < 0.5 } }
        var lines: [Range<Int>] = [], from = 0
        while from < all.count {
            while from < all.count, !lines.isEmpty, blank[from] { from += 1 }
            var to = min(all.count, from + wide)
            if to < all.count {
                var runs: [(at: Int, long: Int)] = [], k = from + wide * 2 / 3
                while k < to { if blank[k] { let a = k; while k < to, blank[k] { k += 1 }; runs.append((a, k - a)) } else { k += 1 } }
                if let best = runs.last(where: { $0.long > 4 }) ?? runs.last { to = best.at + 1 }
            }
            if to > from { lines.append(from..<to) }
            from = max(to, from + 1)
        }
        let width = wide * across + 2 * edge, each = rows * down + edge, height = max(1, lines.count) * each + edge
        var rgb = [UInt8](repeating: 255, count: width * height * 3)
        for (n, line) in lines.enumerated() { for (i, c) in all[line].enumerated() { for (y, v) in c.enumerated() {
            let grey = UInt8(255 * (1 - v))
            guard grey < 255 else { continue }
            for dy in 0..<down { let start = ((edge + n * each + (rows - 1 - y) * down + dy) * width + edge + i * across) * 3; for k in start..<(start + 3 * across) { rgb[k] = grey } }
        } } }
        return Picture(id: s.id, mode: mode, width: width, height: height, rgb: rgb, progress: isOver ? 1 : 0.5, note: note)
    }

    // MARK: Sending, for the tests


    /// `ink` says for each column, from its bottom to its top, which of the 14 half dots are black.
    static func sound(_ ink: [[Bool]], hz: Double, rate: Double) -> [Float] {
        let half = rate / speed / 14, all = ink.flatMap { $0 }, n = Int(Double(all.count) * half), round = Int(half) | 1
        var x = (0..<n).map { all[min(all.count - 1, Int(Double($0) / half))] ? Float(1) : 0 }
        // Round edges, so that it isn't wider than it has to be.
        let shape = (0..<round).map { Float(1 - cos(2 * .pi * (Double($0) + 1) / Double(round + 1))) }, sum = vDSP.sum(shape), pad = [Float](repeating: 0, count: round / 2)
        x = vDSP.convolve(pad + x + pad, withKernel: shape.map { $0 / sum })
        return x.indices.map { x[$0] * Float(sin((2 * .pi * hz * Double($0) / rate).truncatingRemainder(dividingBy: 2 * .pi))) }
    }
}
