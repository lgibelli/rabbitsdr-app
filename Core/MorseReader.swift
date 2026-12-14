import Accelerate
import Foundation

/// Reads Morse code that is weak, fades or is sent by hand. Instead of deciding for every moment whether the tone is on,
/// it weighs how likely that is, and then looks for the letters that explain the whole stretch best: marks of one and
/// three units, pauses of one, three and seven, none of them exact, because nobody sends like a machine.
struct MorseReader {
    private static let rate = 24_000.0, fine = 400.0            // of the sound, and of the tone once it is cut out
    /// Steps a unit is divided into.
    private static let parts = 6

    // MARK: Letters

    /// Every place in the tree of dots and dashes: what came before it, and the letter that ends there.
    private struct Node { var parent: Int, dash: Bool, letter: Character?, cost: Float }
    private static let nodes: [Node] = {
        var out = [Node(parent: -1, dash: false, letter: nil, cost: 0)], places = ["": 0]
        for sign in Morse.alphabet.keys.sorted(by: { ($0.count, $0) < ($1.count, $1) }) {
            for n in 1...sign.count {
                let part = String(sign.prefix(n))
                if places[part] == nil { places[part] = out.count; out.append(Node(parent: places[String(part.dropLast())]!, dash: part.last == "-", letter: nil, cost: 0)) }
            }
            let letter = Morse.alphabet[sign]!
            out[places[sign]!].letter = letter
            // Figures and signs are rarer than letters, but call signs are full of figures.
            out[places[sign]!].cost = Self.usual[letter] ?? (letter.isNumber ? -3.9 : letter == "?" || letter == "/" ? -4.8 : -6)
        }
        return out
    }()
    /// How common letters are in what radio amateurs send, as logarithms.
    private static let usual: [Character: Float] = {
        let share: [(String, Float)] = [("E", 0.095), ("T", 0.08), ("AINORS", 0.055), ("DCQU", 0.038), ("HLMKG", 0.03), ("PWFBY", 0.02), ("XVJZ", 0.01)]
        var out: [Character: Float] = [:]
        for (letters, s) in share { for l in letters { out[l] = log(s) } }
        return out
    }()

    // MARK: Reading

    /// `audio` at 24 kHz. `tones` is where the tone can be; the one nearest to `wanted` is preferred.
    static func read(_ x: [Float], tones: ClosedRange<Double>, wanted: Double = 700) -> Morse.Reading? {
        guard let (tone, first) = words(x, tones, wanted, least: 5) else { return nil }
        var all = first.words
        // Two who talk to each other rarely send at the same speed, or on exactly the same frequency. So what is left
        // is read again by itself, close to the first one's tone: other stations further away don't belong here.
        let near = max(tones.lowerBound, tone - 80)...min(tones.upperBound, tone + 80)
        func fill(_ from: Double, _ to: Double, _ depth: Int) {
            guard depth < 4, to - from >= 4 else { return }
            let a = Int(from * rate), piece = Array(x[a..<min(x.count, Int(to * rate))])
            guard let (_, more) = words(piece, near, tone, least: 3) else { return }
            let found = more.words.map { $0.moved(by: Double(a) / rate) }
            all += found
            fill(from, found.first!.from, depth + 1); fill(found.last!.to, to, depth + 1)
        }
        var at = 0.0
        for w in first.words { fill(at, w.from, 1); at = w.to }
        fill(at, Double(x.count) / rate, 1)
        all.sort { $0.from < $1.from }
        return Morse.Reading(speed: first.speed, words: all, length: Double(x.count) / rate)
    }

    /// The words in a short stretch with one clear tone, such as the call sign of a repeater. A zero alone is five dashes,
    /// so there may be more of them than in a longer text.
    static func once(_ x: [Float], tone: Double) -> [String] {
        let still = [Float](repeating: 0, count: Int(rate)), y = still + x + still
        return read(cut(Array(y[..<(y.count / 2_400 * 2_400)]), tone), least: 4, dashes: 0.05...0.93)?.words.map(\.text) ?? []
    }

    /// Reads the first tone in which there is Morse code, at least so many letters of it.
    private static func words(_ audio: [Float], _ tones: ClosedRange<Double>, _ wanted: Double, least: Int) -> (Double, (speed: Int, words: [Morse.Word]))? {
        guard audio.count >= Int(rate * 3) else { return nil }
        let x = Array(audio[..<(audio.count / 2_400 * 2_400)])      // the filters want whole steps
        // The filters are late by 12.5 ms.
        for tone in candidates(x, tones, wanted) { if let r = read(cut(x, tone), least: least) { return (tone, (r.speed, r.words.map { $0.moved(by: -0.0125) })) } }
        return nil
    }

    /// Frequencies where something is switched on and off.
    private static func candidates(_ x: [Float], _ tones: ClosedRange<Double>, _ wanted: Double) -> [Double] {
        let size = 2_048, bin = rate / Double(size), fft = Spectrum(size), zero = [Float](repeating: 0, count: size)
        let from = size / 2 + Int(tones.lowerBound / bin), to = size / 2 + Int((tones.upperBound / bin).rounded(.up))
        // The mean over time shows where there is power, the mean of its square whether it comes and goes.
        var mean = [Float](repeating: 0, count: to - from + 1), square = mean, rounds: Float = 0
        for at in stride(from: 0, through: x.count - size, by: size / 2) {
            let p = Array(fft.power(IQ(re: Array(x[at..<at + size]), im: zero))[from...to])
            mean = vDSP.add(mean, p); square = vDSP.add(square, vDSP.multiply(p, p)); rounds += 1
        }
        mean = vDSP.divide(mean, rounds); square = vDSP.divide(square, rounds)
        let floor = mean.sorted()[mean.count / 4]
        var out: [(hz: Double, rank: Double)] = []
        for i in 1..<mean.count - 1 where mean[i] >= mean[i - 1] && mean[i] > mean[i + 1] && mean[i] > floor * 1.25 {
            // Between two bins, by the weight of the neighbours.
            let a = Double(mean[i - 1]), b = Double(mean[i]), c = Double(mean[i + 1]), shift = (c - a) / (a + b + c)
            let hz = (Double(i + from - size / 2) + shift) * bin
            out.append((hz, 10 * log10(b / Double(floor)) - abs(hz - wanted) / 12))
        }
        return out.sorted { $0.rank > $1.rank }.prefix(3).map(\.hz)
    }

    /// Cuts out one tone, 400 values a second.
    private static func cut(_ x: [Float], _ hz: Double) -> IQ {
        let z = Mixer(shift: hz, rate: rate)(IQ(re: x, im: [Float](repeating: 0, count: x.count)))
        func slow(_ v: [Float]) -> [Float] {
            FIR(lowpass(cutoff: 80, rate: 2_400, taps: 49), by: 6)(FIR(lowpass(cutoff: 400, rate: rate, taps: 121), by: 10)(v))
        }
        return IQ(re: slow(z.re), im: slow(z.im))
    }

    private struct Path { var score: Float, marks: [(from: Int, to: Int, node: Int)], ends: [(at: Int, node: Int, word: Bool)], steps: Int
        /// For each mark, how clearly the tone was there.
        var evidence: [Float] = []
    }

    private static func read(_ z: IQ, least: Int, dashes: ClosedRange<Double> = 0.08...0.77) -> (speed: Int, words: [Morse.Word])? {
        // Every speed from 8 to 45 words a minute is tried on the same sound.
        let units = (0..<14).map { 0.150 * pow(0.871, Double($0)) }
        var results = [(Float, Double, Path?)](repeating: (0, 0, nil), count: units.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: units.count) { i in
            let p = search(chances(z, units[i], smooth: 0.028), units[i])
            lock.withLock { results[i] = (p?.score ?? 0, units[i], p) }
        }
        guard let best = results.max(by: { $0.0 < $1.0 }) else { return nil }
        // In much noise a wrong speed can fit nearly as well at first. Then both are looked at closely.
        let other = results.filter { $0.0 > best.0 * 0.8 && abs(log($0.1 / best.1)) > 0.3 }.max { $0.0 < $1.0 }
        var found: [(path: Path, unit: Double, rank: Double)] = []
        for r in [best, other].compactMap({ $0 }) {
            guard let p = r.2, p.score > 1.2 * Float(p.marks.count), let closer = refined(z, p, r.1) else { continue }
            // In a clear signal a speed that is too high finds more to count, but the lengths don't suit it.
            let uneven = unevenness(closer.path)
            found.append((closer.path, closer.unit, Double(closer.path.score) * max(0.1, 1 - uneven.mark - uneven.pause)))
        }
        for f in found.sorted(by: { $0.rank > $1.rank }) { if let w = words(f.path, f.unit, least: least, dashes) { return w } }
        return nil
    }
    /// Now with the filter that suits this speed, the speed measured from what was found, and the phase of the tone.
    private static func refined(_ z: IQ, _ first: Path, _ speed: Double) -> (path: Path, unit: Double)? {
        var path = first, unit = speed, tone = z
        for round in 0..<3 {
            let longer = measured(path, unit)
            if round > 0 { tone = steadied(tone, path, unit) }
            // Fading can turn the phase faster than it can be followed. Then it's better not to look at it.
            let before = stretched(path, unit / longer)
            let both = [true, false].compactMap { search(chances(tone, longer, smooth: longer * 0.8, known: before, phase: $0), longer) }
            guard let p = both.max(by: { $0.score < $1.score }) else { return nil }
            path = p; unit = longer
        }
        return (path, unit)
    }
    private static func stretched(_ p: Path, _ by: Double) -> Path {
        func f(_ k: Int) -> Int { Int((Double(k) * by).rounded()) }
        return Path(score: p.score, marks: p.marks.map { (f($0.from), f($0.to), $0.node) }, ends: p.ends, steps: f(p.steps))
    }

    /// Follows small changes of the tone's frequency during the marks already found, and takes them out.
    private static func steadied(_ z: IQ, _ p: Path, _ unit: Double) -> IQ {
        let step = unit / Double(parts) * fine, stretch = Int(3 * fine)
        var on = [Float](repeating: 0, count: z.count)
        for m in p.marks { for i in (Int(Double(m.from) * step)..<Int(Double(m.to) * step)).clamped(to: 0..<z.count) { on[i] = 1 } }
        let re = vDSP.multiply(z.re, on), im = vDSP.multiply(z.im, on)
        let count = max(1, z.count / stretch)
        let tries = stride(from: -24.0, through: 24.0, by: 0.25).map { $0 }
        // For each few seconds the power at every small shift, in pieces short enough for the phase to hold.
        var rows: [[Double]] = []
        for k in 0..<count {
            let a = k * stretch, b = k == count - 1 ? z.count : a + stretch
            rows.append(tries.map { hz in
                var sum = 0.0, at = a
                while at < b {
                    let e = min(b, at + Int(0.8 * fine)); var r = 0.0, i = 0.0
                    let turn = -2 * .pi * hz / fine; var c = 1.0, s = 0.0; let dc = cos(turn), ds = sin(turn)
                    for j in at..<e { let x = Double(re[j]), y = Double(im[j]); r += x * c - y * s; i += x * s + y * c; let t = c * dc - s * ds; s = c * ds + s * dc; c = t }
                    sum += r * r + i * i; at = e
                }
                return sum
            })
        }
        // The shift changes little from one stretch to the next.
        var score = rows[0], from: [[Int]] = []
        for k in stride(from: 1, to: count, by: 1) {
            let scale = max(1e-12, rows[k].max()!)
            var next = [Double](), back = [Int]()
            for j in tries.indices {
                var best = -1.0, at = j
                for q in max(0, j - 16)...min(tries.count - 1, j + 16) { let s = score[q] - 0.002 * Double((q - j) * (q - j)) * scale; if s > best { best = s; at = q } }
                next.append(best + rows[k][j]); back.append(at)
            }
            score = next; from.append(back)
        }
        var j = score.indices.max { score[$0] < score[$1] }!, shifts = [tries[j]]
        for b in from.reversed() { j = b[j]; shifts.append(tries[j]) }
        shifts.reverse()
        var out = z, phase = 0.0
        for i in 0..<z.count {
            let t = Double(i) / Double(stretch) - 0.5, k = min(count - 1, max(0, Int(t.rounded(.down)))), f = min(1, max(0, t - Double(k)))
            phase -= 2 * .pi * (shifts[k] * (1 - f) + shifts[min(count - 1, k + 1)] * f) / fine
            let c = Float(cos(phase)), s = Float(sin(phase))
            out.re[i] = z.re[i] * c - z.im[i] * s; out.im[i] = z.re[i] * s + z.im[i] * c
        }
        return out
    }

    /// The length of a unit, from the marks of a first reading.
    private static func measured(_ p: Path, _ unit: Double) -> Double {
        let lengths = p.marks.map { Double($0.to - $0.from) / Double(parts) / (nodes[$0.node].dash ? 3 : 1) }.sorted()
        guard lengths.count > 4 else { return unit }
        return unit * min(1.15, max(0.87, lengths[lengths.count / 2]))
    }

    /// For each step, how much likelier it is that the tone is on than that it is off (a logarithm).
    private static func chances(_ z: IQ, _ unit: Double, smooth: Double, known: Path? = nil, phase: Bool = true) -> [Float] {
        // A filter about as long as a dot lets the least noise through.
        let w = max(3, Int(smooth * fine) | 1)
        let shape = (0..<w).map { Float(0.5 - 0.5 * cos(2 * .pi * (Double($0) + 1) / Double(w + 1))) }, sum = shape.reduce(0, +)
        let pad = [Float](repeating: 0, count: w / 2)
        let re = vDSP.convolve(pad + z.re + pad, withKernel: shape.map { $0 / sum }), im = vDSP.convolve(pad + z.im + pad, withKernel: shape.map { $0 / sum })
        let level = vDSP.hypot(re, im)
        // The noise is what remains in the quieter third; it has a Rayleigh distribution there.
        let sorted = level.sorted()
        let step = unit / Double(parts) * fine
        let count = Int(Double(level.count - 1) / step)
        var loud = [Float](repeating: 0, count: level.count / 100 + 1)
        let reach = 5                                         // quarters of a second to both sides
        for k in loud.indices { let r = k * 100..<min(level.count, k * 100 + 100); loud[k] = r.isEmpty ? 0 : level[r].max()! }
        let tops = loud.indices.map { k -> Float in let s = loud[max(0, k - reach)...min(loud.count - 1, k + reach)].sorted(); return s[s.count * 3 / 4] }
        let noise = max(sorted[sorted.count / 5] / 0.668, sorted[sorted.count * 95 / 100] * 0.04)
        // Neighbouring steps see nearly the same noise, so each one counts only for its share.
        let share = Float(min(1, step / (Double(w) * 0.62)))
        func at(_ v: [Float], _ k: Int) -> Float { let t = Double(k) * step, i = Int(t), f = Float(t - Double(i)); return v[i] * (1 - f) + v[min(i + 1, v.count - 1)] * f }
        guard let known else {
            return (0..<count).map { k in
                let top = max(tops[min(tops.count - 1, Int(Double(k) * step) / 100)] * 0.9, noise * 1.8), sigma = max(noise, top * 0.16), a = top / sigma
                return max(-5, min(5, bessel(a * at(level, k) / sigma) - a * a / 2)) * share
            }
        }
        // The marks found before tell how strong the tone is around each moment, and what phase it should have.
        var x = [Float](repeating: 0, count: count + 1), y = x, strength = x, number = x, mark = [Int](repeating: -1, count: count)
        for (j, m) in known.marks.enumerated() { for k in (m.from..<m.to).clamped(to: 0..<count) { mark[k] = j } }
        for k in 0..<count {
            let inside = mark[k] >= 0
            x[k + 1] = x[k] + (inside ? at(re, k) : 0); y[k + 1] = y[k] + (inside ? at(im, k) : 0)
            strength[k + 1] = strength[k] + (inside ? at(level, k) : 0); number[k + 1] = number[k] + (inside ? 1 : 0)
        }
        // How much the strength changes from mark to mark, more than noise alone would do.
        var middles: [Float] = []
        for m in known.marks { let a = min(count, m.from), b = min(count, m.to); if b - a >= 3 { middles.append((strength[b] - strength[a]) / Float(b - a)) } }
        let usual = max(1e-9, middles.reduce(0, +) / Float(max(1, middles.count)))
        let spread = middles.map { ($0 / usual - 1) * ($0 / usual - 1) }.reduce(0, +) / Float(max(1, middles.count))
        let wobble = max(0, spread - 0.35 * noise * noise / (usual * usual)).squareRoot()
        let fades = min(1, max(0, (wobble - 0.1) / 0.12))
        let near = 9 * parts, far = Int(14 - 6 * fades) * parts
        return (0..<count).map { k in
            // Without the mark this moment belongs to, so that nothing confirms itself.
            var skip = (k, k + 1)
            if mark[k] >= 0 { let m = known.marks[mark[k]]; skip = (max(0, m.from), min(count, m.to)) }
            func sum(_ v: [Float], _ reach: Int) -> Float { v[min(count, k + reach)] - v[max(0, k - reach)] - (v[min(count, skip.1)] - v[skip.0]) }
            let n = sum(number, far)
            let mean = n > 6 ? sum(strength, far) / n : tops[min(tops.count - 1, Int(Double(k) * step) / 100)] * 0.8
            let top = max(mean * 1.08, noise * 1.3), sigma = max(noise, top * 0.16), a = top / sigma
            var px = sum(x, near), py = sum(y, near)
            let size = (px * px + py * py).squareRoot()
            // How well the marks around here agree about the phase.
            let agreed = min(0.97, size / max(1e-9, sum(strength, near))), bound = agreed * (2 - agreed * agreed) / (1 - agreed * agreed)
            let trust = phase ? min(10, size / sigma * a * share, bound * 1.5) : 0
            if size > 0 { px *= trust / size; py *= trust / size }
            func chance(_ a: Float) -> Float {
                let vx = px + a * at(re, k) / sigma, vy = py + a * at(im, k) / sigma
                return bessel((vx * vx + vy * vy).squareRoot()) - bessel(trust) - a * a / 2
            }
            var c = chance(a)
            // Where the strength comes and goes, this may also be a mark at less than half the usual strength.
            if fades > 0 { c = max(c, chance(max(1.3, a * 0.45)) - 0.5 - 6 * (1 - fades)) }
            return max(-5, min(5, c)) * share
        }
    }
    /// The logarithm of the Bessel function that describes the strength of a tone in noise.
    static func bessel(_ q: Float) -> Float { q < 2 ? log(1 + q * q / 4 + q * q * q * q / 64) : q - 0.5 * log(2 * .pi * q) + 0.125 / q }

    /// The logarithm of how likely a length is, if `usual` units are meant.
    private static func lengths(_ usual: Double, _ spread: Double, _ range: ClosedRange<Double>) -> [(Int, Float)] {
        (Int((range.lowerBound * Double(parts)).rounded())...Int((range.upperBound * Double(parts)).rounded())).map { d in
            let off = log(Double(d) / Double(parts) / usual) / spread
            return (d, Float(-0.5 * off * off - log(spread * Double(d))))
        }
    }
    private static let dot = lengths(1, 0.22, 0.5...1.9), dash = lengths(3, 0.2, 1.8...5), inner = lengths(0.98, 0.26, 0.4...2.2)
    private static let between = lengths(3.1, 0.3, 1.7...6), apart = lengths(7.5, 0.35, 4.5...16)

    /// The most likely sequence of letters, by looking at every way to fill the time with marks and pauses.
    private static func search(_ on: [Float], _ unit: Double) -> Path? {
        let n = on.count, m = nodes.count
        guard n > parts * 20 else { return nil }
        var sums = [Float](repeating: 0, count: n + 1)
        for i in 0..<n { sums[i + 1] = sums[i] + on[i] }
        let never: Float = -1e9
        // Best score with a pause, or a mark, ending here, at each place of the tree; and how long that pause or mark was.
        var ready = [Float](repeating: never, count: (n + 1) * m), ended = ready
        var readyFrom = [Int16](repeating: 0, count: (n + 1) * m), endedFrom = readyFrom
        var top = [Float](repeating: never, count: n + 1), topNode = [Int16](repeating: 0, count: n + 1)
        // Silence after a word may last as long as it likes: the best score there, and the pause it began with, or 0 if it just goes on.
        var silent = [Float](repeating: 0, count: n + 1), silentFrom = [Int16](repeating: 0, count: n + 1), isSilent = [Bool](repeating: true, count: n + 1)
        let letterCost: Float = -0.3, wordCost: Float = -1.6
        let parents = nodes.map(\.parent), dashes = nodes.map(\.dash), letters = nodes.map { $0.letter != nil }, costs = nodes.map(\.cost)
        ready.withUnsafeMutableBufferPointer { ready in ended.withUnsafeMutableBufferPointer { ended in
        readyFrom.withUnsafeMutableBufferPointer { readyFrom in endedFrom.withUnsafeMutableBufferPointer { endedFrom in
            ready[0] = 0
            for t in 1...n {
                let row = t * m
                for k in 1..<m {
                    let p = parents[k]
                    var best = never, long = 0
                    for (d, c) in dashes[k] ? dash : dot where d <= t {
                        let s = ready[(t - d) * m + p] + c + sums[t] - sums[t - d]
                        if s > best { best = s; long = d }
                    }
                    ended[row + k] = best; endedFrom[row + k] = Int16(long)
                    if letters[k], best + costs[k] > top[t] { top[t] = best + costs[k]; topNode[t] = Int16(k) }
                    best = never
                    for (d, c) in inner where d < t {
                        let s = ended[(t - d) * m + k] + c
                        if s > best { best = s; long = d }
                    }
                    ready[row + k] = best; readyFrom[row + k] = Int16(long)
                }
                var best = silent[t - 1], long = 0
                for (d, c) in apart where d < t { let s = top[t - d] + c + wordCost; if s > best { best = s; long = d } }
                silent[t] = best; silentFrom[t] = Int16(long)
                long = 0
                for (d, c) in between where d < t { let s = top[t - d] + c + letterCost; if s > best { best = s; long = d } }
                ready[row] = best; readyFrom[row] = Int16(long); isSilent[t] = long == 0
            }
        } } } }
        // The sound may end in silence, soon after a letter, or within one. A letter that isn't complete yet doesn't count.
        enum Ending { case silence, letter, pause(Int), mark(Int) }
        var last = (score: silent[n], at: n, how: Ending.silence)
        func end(_ score: Float, _ at: Int, _ how: Ending) { if score > last.score { last = (score, at, how) } }
        for d in 2 * parts..<9 * parts / 2 where d < n { end(top[n - d], n - d, .letter) }
        for d in 0..<4 * parts where d < n {
            let row = (n - d) * m
            for k in 0..<m {
                if k > 0, d < 2 * parts { end(ended[row + k], n - d, .pause(k)) }
                if d > 0 { end(ready[row + k] + sums[n] - sums[n - d], n - d, .mark(k)) }
            }
        }
        // Back from there.
        var t = last.at, out = Path(score: last.score, marks: [], ends: [], steps: n), quiet = false
        /// Goes back to where the letter began that has come to place `k`.
        func back(_ from: Int, keep: Bool) {
            var k = from
            while k > 0 {
                let on = Int(endedFrom[t * m + k])
                if keep { out.marks.append((t - on, t, k)) }
                t -= on
                k = parents[k]
                if k > 0 { t -= Int(readyFrom[t * m + k]) }
            }
        }
        func letter(word: Bool) { out.ends.append((t, Int(topNode[t]), word)); back(Int(topNode[t]), keep: true) }
        switch last.how {
        case .silence: quiet = true
        case .letter: letter(word: false)
        case .pause(let k): back(k, keep: false)
        case .mark(let k): if k > 0 { t -= Int(readyFrom[t * m + k]); back(k, keep: false) }
        }
        while t > 0 {
            var d = Int(readyFrom[t * m]), word = false
            if quiet || isSilent[t] {
                d = Int(silentFrom[t]); word = true; quiet = true
                if d == 0 { t -= 1; continue }
            }
            t -= d; quiet = false
            letter(word: word)
        }
        out.marks.reverse(); out.ends.reverse()
        out.evidence = out.marks.map { sums[$0.to] - sums[$0.from] }
        return out.score > 0 ? out : nil
    }

    /// How unevenly something is sent: the usual deviation from the lengths that belong to it, as a share.
    private static func unevenness(_ p: Path) -> (mark: Double, pause: Double) {
        func spread(_ v: [Double]) -> Double { v.isEmpty ? 0 : (v.map { $0 * $0 }.reduce(0, +) / Double(v.count)).squareRoot() }
        func middle(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }
        func off(_ v: [Double]) -> [Double] { let m = middle(v); return v.map { $0 - m } }
        let marks = p.marks.map { (log(Double($0.to - $0.from)), nodes[$0.node].dash) }
        var inner: [Double] = []
        for (a, b) in zip(p.marks, p.marks.dropFirst()) where nodes[b.node].parent == a.node && nodes[b.node].parent != 0 { inner.append(log(Double(max(1, b.from - a.to)))) }
        return (spread(off(marks.filter { !$0.1 }.map(\.0)) + off(marks.filter(\.1).map(\.0))), spread(off(inner)))
    }

    private static func words(_ p: Path, _ unit: Double, least: Int, _ usualDashes: ClosedRange<Double>) -> (speed: Int, words: [Morse.Word])? {
        let uneven = unevenness(p), marks = p.marks.count, dashes = Double(p.marks.filter { nodes[$0.node].dash }.count) / Double(max(1, marks))
        // Other things that come and go fit Morse code here and there. Real Morse fits all the time, and even sloppy
        // hands keep their dots and dashes apart.
        let sure = p.score / Float(max(1, marks))
        // The fewer letters there are, and the more uneven they are, the better they have to fit.
        let few = p.ends.count < 12, demand = (few ? 9 : 7) + 40 * max(0, uneven.mark + uneven.pause - 0.25)
        guard p.ends.count >= 3, Double(sure) > demand, uneven.mark + uneven.pause < min(0.48, 0.25 + 0.004 * Double(p.ends.count)), usualDashes.contains(dashes) else { return nil }
        var out: [Morse.Word] = [], word = Morse.Word(text: "", from: 0, to: 0), at = 0
        let step = unit / Double(parts)
        // Beginners are taught to send each letter fast and to leave wide gaps. Most gaps are between letters, so the
        // middle one tells how wide those are here, and only clearly wider ones end a word.
        var gaps: [Int] = []
        for (a, b) in zip(p.marks, p.marks.dropFirst()) where nodes[b.node].parent == 0 { gaps.append(b.from - a.to) }
        let usual = gaps.isEmpty ? 0 : gaps.sorted()[gaps.count / 2], wide = usual > parts * 43 / 10 && uneven.mark < 0.12 && uneven.pause < 0.14
        for (i, e) in p.ends.enumerated() {
            // A letter that barely stands out of the noise is shown as a dot in its place.
            let first = at
            var evidence: Float = 0
            while at < marks, p.marks[at].to <= e.at { evidence += p.evidence[at]; at += 1 }
            let from = first < marks ? p.marks[first].from : e.at
            // A letter at the very beginning or end may have lost a part, and would be another one.
            if from >= 2 * parts, e.at <= p.steps - 2 * parts {
                if word.text.isEmpty { word.from = Double(from) * step }
                word.text.append(evidence > 4 * Float(at - first) ? nodes[e.node].letter! : "·")
                word.letters.append(Morse.Letter(sign: word.text.last!, marks: p.marks[first..<at].map { Morse.Mark(from: Double($0.from) * step, to: Double($0.to) * step, isDash: nodes[$0.node].dash) }))
                word.to = Double(e.at) * step
            }
            if wide && i < gaps.count ? gaps[i] * 10 > usual * 17 : e.word, !word.text.isEmpty { out.append(word); word.text = ""; word.letters = [] }
        }
        if !word.text.isEmpty { out.append(word) }
        let letters = out.map(\.text).joined(), known = letters.filter { $0 != "·" }
        guard known.count >= least, known.count * 2 > letters.count else { return nil }
        // Voices turn into single letters far apart. Only an even hand may send those.
        guard Double(letters.count) >= 1.7 * Double(out.count) || uneven.mark < 0.1 && uneven.pause < 0.12 else { return nil }
        // Noise mostly turns into E and T, and steady pulsing into the same letters over and over.
        let simple = known.filter { $0 == "E" || $0 == "T" }.count, doubled = zip(letters, letters.dropFirst()).filter { $0 == $1 && $0 != "·" }.count
        // Other sounds also make more figures than anybody sends. A long and clear text may be anything.
        guard !few && sure > 12 || simple * 2 <= known.count && known.filter(\.isLetter).count * 2 >= known.count else { return nil }
        guard letters.count < 8 || doubled * 3 <= letters.count, letters.count < 15 * out.count else { return nil }
        return (Int((1.2 / unit).rounded()), out)
    }
}

extension String {
    /// For lists, where a Morse conversation has only one line.
    var onOneLine: String { replacingOccurrences(of: "\n", with: "  ") }
}

/// Everything a Morse station has sent since somebody began to listen. Reads the last half minute again and again,
/// because what comes next tells more about what was before, and keeps what can't change any more.
final class MorseText {
    private static let rate = 24_000.0
    private let lock = NSLock(), queue = DispatchQueue(label: "morse", qos: .utility)
    private var sound: [Float] = [], dropped = 0          // not yet settled, and how many samples went before it
    private var kept: [Morse.Word] = [], latest: [Morse.Word] = []
    private var busy = false, changed = false

    /// `x` at 24 kHz.
    func hear(_ x: [Float]) {
        lock.withLock {
            sound += x; changed = true
            if sound.count > Int(40 * Self.rate) { let n = sound.count - Int(32 * Self.rate); sound.removeFirst(n); dropped += n }
        }
    }

    /// Reads what has come in. With `waiting`, the result is there afterwards, otherwise a little later.
    func read(waiting: Bool) {
        guard waiting else {
            guard lock.withLock({ if busy || !changed { return false }; busy = true; return true }) else { return }
            queue.async { self.update(); self.lock.withLock { self.busy = false } }
            return
        }
        queue.sync { if lock.withLock({ changed }) { update() } }
    }
    private func update() {
        let (x, start) = lock.withLock { changed = false; return (sound, Double(dropped) / Self.rate) }
        let end = start + Double(x.count) / Self.rate
        let found = (Morse.read(x, tones: 450...950)?.words ?? []).map { $0.moved(by: start) }
        lock.withLock {
            let settled = kept.last?.to ?? -1
            latest = found.filter { $0.from > settled }
            // Whatever is about to leave the stretch that is read again won't be read better any more.
            while let w = latest.first, w.to < end - 16 { kept.append(w); latest.removeFirst() }
            if kept.count > 1_000 { kept.removeFirst(200) }
        }
    }

    /// Every word so far, with the time of each dot and dash.
    var words: [Morse.Word] { lock.withLock { kept + latest } }

    /// A new line for every pause of several seconds, when usually the other one begins.
    var text: String? {
        let all = lock.withLock { kept + latest }
        guard !all.isEmpty else { return nil }
        var out = all[0].text
        for (a, b) in zip(all, all.dropFirst()) { out += (b.from - a.to > 2.5 ? "\n" : " ") + b.text }
        return out
    }
}
