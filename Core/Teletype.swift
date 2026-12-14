import Accelerate
import Foundation

/// Reads three kinds of teletype, all of which jump between two tones: NAVTEX, the safety messages for ships, the
/// older kind the German weather service still uses on short wave, and the one of radio amateurs. That is the same as
/// the weather service's, only a tenth slower, so for it a second in here lasts 1.1 seconds.
enum Teletype {
    enum Kind { case navtex, weather, amateur
        var baud: Double { self == .navtex ? 100 : 50 }
        /// How many seconds on the clock one of these is.
        var second: Double { self == .amateur ? 1.1 : 1 }
        /// How long one letter takes.
        var pace: Double { self == .navtex ? 0.14 : 0.15 }
    }
    /// Everything that was sent, as far as it could be read. `shift` is how far the two tones are apart.
    static func read(_ z: IQ, _ kind: Kind, shift: Double) -> [Code] {
        let x = steps(z, shift: shift, baud: kind.baud)
        return kind == .navtex ? navtex(x) : weather(x)
    }
    /// One letter as it was received: for each of the 32 that there are, the logarithm of how well it fits.
    /// `isWhole` says whether what surrounds it was there too, and both tones.
    struct Code { var fits: [Float], time: Double, isWhole = true }
    /// Values a second, after everything else has been filtered out.
    static let rate = 1_200.0

    // MARK: Letters

    static let letters = 28, figures = 29, space = 30
    private static let others: [Character] = ["\r", "\n", "\0", "\0", " ", "\0"]
    private static let plain = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ") + others, shifted = Array("-?:_3___8_().,9014'57=2/6+") + others
    /// Five steps each, Z for the first tone. Letters, then return, new line, letter shift, figure shift, space, nothing.
    private static let five = "ZZAAA ZAAZZ AZZZA ZAAZA ZAAAA ZAZZA AZAZZ AAZAZ AZZAA ZZAZA ZZZZA AZAAZ AAZZZ AAZZA AAAZZ AZZAZ ZZZAZ AZAZA ZAZAA AAAAZ ZZZAA AZZZZ ZZAAZ ZAZZZ ZAZAZ ZAAAZ AAAZA AZAAA ZZZZZ ZZAZZ AAZAA AAAAA"
        .split(separator: " ").map { $0.map { $0 == "Z" } }
    /// NAVTEX takes seven steps, always four high and three low, so that damage shows.
    private static let seven = "BBBYYYB YBYYBBB BYBBBYY BBYYBYB YBBYBYB BBYBBYY BYBYBBY BYYBYBB BYBBYYB BBBYBYY YBBBBYY BYBYYBB BYYBBBY BYYBBYB BYYYBBB BYBBYBY YBBBYBY BYBYBYB BBYBYYB YYBYBBB YBBBYYB YYBBBBY BBBYYBY YBYBBBY BBYBYBY BBYYYBB YYYBBBB YYBBYBB YBYBBYB YBBYBBY YYBBBYB YBYBYBB BBBBYYY BBYYBBY YBBYYBB"
        .split(separator: " ").map { $0.map { $0 == "B" ? Float(1) : -1 } }
    /// Sent before a message and when there is nothing to send.
    private static let alpha = 32, idle = 33, again = 34

    // MARK: From tones to steps

    /// For each moment how much speaks for the upper tone rather than the lower one during the length of one step:
    /// the logarithm of how many times more likely it is. Strong signals say little about when a step begins, because half
    /// a step is clear enough. So `clear` tells how close its tone comes to its usual strength, which takes a whole one.
    static func steps(_ z: IQ, shift: Double, baud: Double) -> Steps {
        let w = Int(rate / baud), n = z.count
        guard n > w * 20 else { return Steps(fits: [], clear: [], isPair: []) }
        let off = offset(z, shift, baud)
        func strength(_ hz: Double) -> [Float] {
            let x = Mixer(shift: hz, rate: rate)(z), ones = [Float](repeating: 1 / Float(w), count: w), pad = [Float](repeating: 0, count: w)
            return Array(vDSP.hypot(vDSP.convolve(x.re + pad, withKernel: ones), vDSP.convolve(x.im + pad, withKernel: ones)).prefix(n))
        }
        let high = strength(off + shift / 2), low = strength(off - shift / 2)
        // Only one tone is sent at a time, so the weaker of the two is noise. Over some seconds that shows how much there is.
        func mean(_ x: [Float], _ reach: Int) -> [Float] {
            var sums = [Float](repeating: 0, count: n + 1)
            for i in 0..<n { sums[i + 1] = sums[i] + x[i] }
            return (0..<n).map { let a = max(0, $0 - reach), b = min(n, $0 + reach); return (sums[b] - sums[a]) / Float(b - a) }
        }
        let a = vDSP.square(high), b = vDSP.square(low), power = vDSP.add(a, b)
        let noise = mean(vDSP.minimum(a, b), Int(rate * 4)), long = mean(power, Int(rate * 4))
        // Short waves fade, and each tone on its own, so their strength is measured over less than a second.
        let reach = Int(rate * 0.3), both = mean(power, reach)
        let up = zip(a, b).map { $0 > $1 ? Float(1) : 0 }, share = mean(up, reach), upper = mean(vDSP.multiply(a, up), reach)
        // Where one step changes into the next both tones are there for a moment, which isn't noise. So for every ratio
        // between tone and noise it is known how strong the weaker one looks, and that leads back to the noise.
        let mixed: Float = shift > 200 ? 0.045 : shift > 100 ? 0.08 : 0.07
        let table = (0...60).map { k -> (share: Float, sum: Float) in
            let x = 2 * pow(1.1, Float(k)); return ((1 - 0.5 * exp(-x / 2) + mixed * x) / (x + 2), x + 2)
        }
        let quiets = (0..<n).map { i -> Float in
            let seen = noise[i] / max(long[i], 1e-20), sum = table.first { $0.share <= seen }?.sum ?? table.last!.sum
            return max(long[i] / (seen > table[0].share ? 2 : sum), both[i] * 0.01, 1e-20)
        }
        let fits = (0..<n).map { i -> Float in
            let quiet = quiets[i]
            // What a tone can't show because it was hardly sent is taken from both together.
            let h = max(0, (upper[i] + 0.1 * both[i]) / (share[i] + 0.1) - 1.5 * quiet), l = max(0, (both[i] - upper[i] - quiet + 0.1 * both[i]) / (1.1 - share[i]) - 0.5 * quiet)
            func fits(_ power: Float, _ r: Float) -> Float { MorseReader.bessel(2 * power.squareRoot() * r / quiet) - power / quiet }
            return max(-40, min(40, fits(h, high[i]) - fits(l, low[i])))
        }
        // One crash of static mustn't outvote everything else, so no single step counts for more than 12.
        let clear = (0..<n).map { i -> Float in
            let usual = a[i] > b[i] ? upper[i] / max(share[i], 0.1) : (both[i] - upper[i]) / max(1 - share[i], 0.1)
            return 0.1 * abs(fits[i]) * (0.7 + 0.3 * min(1, max(a[i], b[i]) / max(usual, 1e-20)))
        }
        // A carrier that is switched on and off, as in Morse code, has only one of the tones, and its pauses pass for the other.
        // Both fade on their own, but hardly ever by that much for so long.
        let wide = Int(rate * 5), ups = mean(up, wide), highs = mean(vDSP.multiply(a, up), wide), lows = mean(vDSP.multiply(b, up.map { 1 - $0 }), wide), still = mean(quiets, wide)
        let isPair = (0..<n).map { i -> Bool in
            let h = highs[i] / max(ups[i], 0.02) - 1.5 * still[i], l = lows[i] / max(1 - ups[i], 0.02) - 1.5 * still[i]
            return min(h, l) > (shift > 200 ? 0.05 : 0.15) * max(h, l)
        }
        return Steps(fits: vDSP.clip(fits, to: -12...12), clear: clear, isPair: isPair)
    }
    struct Steps { let fits: [Float], clear: [Float], isPair: [Bool] }

    /// How far the middle between both tones is from where it should be.
    private static func offset(_ z: IQ, _ shift: Double, _ baud: Double) -> Double {
        let size = 1_024, bin = rate / Double(size)
        guard z.count >= size else { return 0 }
        var sums: [Float] = [0]
        for p in Spectrum(size).power(z) { sums.append(sums.last! + p) }
        func power(_ hz: Double) -> Float {       // of one tone, which is about as wide as its speed
            let a = Int(((hz - baud / 2) / bin).rounded()) + size / 2, b = Int(((hz + baud / 2) / bin).rounded()) + size / 2
            return sums[min(size, max(0, b))] - sums[min(size, max(0, a))]
        }
        return stride(from: -60.0, through: 60, by: 1).max {
            func score(_ f: Double) -> Float { min(power(f + shift / 2), power(f - shift / 2)) + 0.3 * max(power(f + shift / 2), power(f - shift / 2)) }
            return score($0) - Float(abs($0)) * 1e-12 < score($1) - Float(abs($1)) * 1e-12
        } ?? 0
    }

    /// How likely a step is if nothing is known about it, compared to the better of both tones at half its weight.
    private static func open(_ v: Float) -> Float { let x = abs(v) / 2; return x + log(1 + exp(-2 * x)) - 0.6931472 }

    // MARK: NAVTEX

    /// Every letter is sent twice, the second time five letters later. Where letters begin, and which of the two
    /// one is, comes from the way through the whole stretch on which most of that is right.
    static func navtex(_ all: Steps) -> [Code] {
        let steps = all.fits, clear = all.clear, w = 12, half = 7 * w, round = 2 * half, n = steps.count, later = 5 * half
        let count = (n - later - half) / round
        guard count > 10 else { return [] }
        // Both copies of a letter together, for every moment at which it could begin.
        let last = n - later - 6 * w, many = Float(seven.count)
        let free = steps.map(open)
        func fits(_ turn: Float, _ s: Int, _ out: inout [Float]) {
            for c in 0..<32 {
                var sum: Float = 0
                for i in 0..<7 { sum += seven[c][i] * (steps[s + i * w] + steps[s + later + i * w]) }
                out[c] = turn * sum / 2
            }
            var a: Float = 0, b: Float = 0, c: Float = 0
            for i in 0..<7 {
                let x = steps[s + i * w], y = steps[s + later + i * w]
                a += seven[idle][i] * (x + y); b += seven[again][i] * x + seven[alpha][i] * y; c += seven[alpha][i] * (x + y)
            }
            out[31] = max(out[31], turn * a / 2, turn * b / 2, turn * c / 2)
        }
        func way(_ turn: Float) -> (Float, [Int]) {
            var one = [Float](repeating: 0, count: 32), proof = [Float](repeating: 0, count: last)
            for s in 0..<last {
                fits(turn, s, &one)
                let top = one.max()!
                var sum: Float = 0
                for x in one where x > top - 8 { sum += exp(x - top) }
                var none: Float = 0, sharp: Float = 0
                for i in 0..<7 { none += free[s + i * w] + free[s + later + i * w]; sharp += clear[s + i * w] }
                proof[s] = max(-12, top + log(sum / many) - none) + sharp
            }
            var score = [Float](repeating: 0, count: round), from: [[Int16]] = []
            for k in 0..<count {
                let best = score.indices.max { score[$0] < score[$1] }!
                var next = score, back = [Int16](repeating: 0, count: round)
                for p in 0..<round {
                    // Clocks drift by a step now and then. Another station begins anywhere.
                    var top = score[p], at = p
                    for q in [p > 0 ? p - 1 : round - 1, p < round - 1 ? p + 1 : 0] where score[q] - 4 > top { top = score[q] - 4; at = q }
                    if score[best] - 18 > top { top = score[best] - 18; at = best }
                    let s = k * round + p
                    next[p] = top + (s < last ? proof[s] : 0); back[p] = Int16(at)
                }
                score = next; from.append(back)
            }
            var p = score.indices.max { score[$0] < score[$1] }!, out = [p]
            let total = score[p]
            for b in from.dropFirst().reversed() { p = Int(b[p]); out.append(p) }
            return (total, out.reversed())
        }
        let a = way(1), b = way(-1), turn: Float = a.0 >= b.0 ? 1 : -1
        return (turn > 0 ? a.1 : b.1).enumerated().compactMap { k, p in
            let s = k * round + p
            guard s < last else { return nil }
            var one = [Float](repeating: 0, count: 32)
            fits(turn, s, &one)
            return Code(fits: one, time: Double(s) / rate, isWhole: all.isPair[s])
        }
    }

    // MARK: Weather service

    /// Each letter begins with a low step and ends with one and a half high ones, with five in between.
    static func weather(_ all: Steps) -> [Code] {
        let steps = all.fits, clear = all.clear, w = 24, letter = 180, n = steps.count, sure: Float = 0.6931472
        guard n > letter * 10 else { return [] }
        let free = steps.map(open)
        func way(_ turn: Float) -> (Float, [Int]) {
            var best = [Float](repeating: 0, count: n + 1), from = [Int16](repeating: 0, count: n + 1)
            func known(_ i: Int, _ high: Float) -> Float { high * turn * steps[i] / 2 - free[i] + sure + clear[i] }
            for t in 1...n {
                // Between two letters the upper tone stays on, or nothing at all is sent. That counts half, because the sign
                // for letters looks much the same, and without it everything after would be read as figures.
                var top = best[t - 1] + 0.5 * max(known(t - 1, 1), 0) / Float(w) - 0.05, long = 0
                if t >= letter + 2 {
                    for d in letter - 2...letter + 2 {
                        let s = t - d
                        var fit = known(s, -1) + known(s + 6 * w, 1) + 0.5 * known(min(n - 1, s + 6 * w + 12), 1) - 2 * Float(abs(d - letter))
                        for i in 1...5 { fit += clear[s + i * w] }
                        if best[s] + fit > top { top = best[s] + fit; long = d }
                    }
                }
                best[t] = top; from[t] = Int16(long)
            }
            var out: [Int] = [], t = n
            while t > 0 { if from[t] == 0 { t -= 1 } else { t -= Int(from[t]); out.append(t) } }
            return (best[n], out.reversed())
        }
        let a = way(1), b = way(-1), turn: Float = a.0 >= b.0 ? 1 : -1
        return (turn > 0 ? a.1 : b.1).map { s in
            Code(fits: five.map { c in (0..<5).reduce(Float(0)) { $0 + (c[$1] ? 1 : -1) * turn * steps[s + ($1 + 1) * w] / 2 } }, time: Double(s) / rate,
                 isWhole: turn * steps[s] < -2 && turn * steps[s + 6 * w] > 2 && all.isPair[s])
        }
    }

    /// Takes out everything that was sent while the receiver was elsewhere, at least in part. What is left of such a
    /// letter may look like another one, so it counts as not received at all.
    static func without(_ gaps: [ClosedRange<Double>], _ codes: [Code], _ kind: Kind) -> [Code] {
        func isSteady(_ a: Code, _ b: Code) -> Bool { abs(b.time - a.time - kind.pace) < 0.002 }
        return gaps.reduce(codes) { codes, gap in
            // The second copy of a letter ends 0.42 s after the first one began. Nobody knows to the millisecond how long the gap was.
            var from = gap.lowerBound - (kind == .navtex ? 0.42 : kind.pace) - 0.03, to = gap.upperBound
            var before = codes.prefix { $0.time < from - kind.pace / 2 }, after = codes.drop { $0.time < to + 0.05 }
            // Letters begin at another moment afterwards. Near the gap it isn't clear when that changed, so only those count that come evenly.
            if let cut = before.indices.suffix(12).first(where: { $0 > 0 && !isSteady(codes[$0 - 1], codes[$0]) }) { before = codes[..<cut]; from = codes[cut - 1].time + kind.pace }
            if let cut = after.indices.prefix(12).dropFirst().last(where: { !isSteady(codes[$0 - 1], codes[$0]) }) { after = codes[cut...] }
            if let first = after.first { to = first.time - kind.pace / 2 }
            return before + stride(from: from, to: to, by: kind.pace).map { Code(fits: [Float](repeating: 0, count: 32), time: $0, isWhole: false) } + after
        }
    }

    // MARK: Text

    /// `usual` tells how common it is, as a logarithm, and `isSteady` whether it came exactly when it was due.
    struct Letter: Equatable { var character: Character, time: Double, sure: Bool, usual: Float, isSteady: Bool }

    /// How often each letter is sent, in both shifts, as logarithms.
    private static let usual: [[Float]] = {
        let a: [Float] = [7, 2, 3, 4, 11, 2, 2.5, 4, 7, 0.4, 1.2, 4, 3, 7, 5.5, 2, 0.2, 6.5, 6.5, 7, 3.5, 1.2, 2, 0.4, 1, 1]
        let b: [Float] = [4, 0.3, 1, 0.05, 7, 0.05, 0.05, 0.05, 7, 0.05, 0.7, 0.7, 5, 2, 7, 7, 7, 7, 0.3, 7, 7, 0.3, 7, 3, 7, 0.7]
        return [a + [2, 2, 0.5, 2, 15, 0.5], b + [2, 2, 6, 1, 12, 0.5]].map { x in x.map { log($0 / x.reduce(0, +)) } }
    }()
    /// Radio amateurs send their call signs again and again, and call everybody with CQ, so no letter is rare.
    private static let usualAmongAmateurs: [[Float]] = {
        let a: [Float] = [7, 2, 4, 5, 11, 2, 3, 3.5, 6, 1, 4, 3.5, 3, 6.5, 6.5, 2.5, 3, 6, 5.5, 8, 3.5, 1.5, 2.5, 1.5, 2.5, 1.5]
        let b: [Float] = [3, 2, 1, 0.05, 5, 0.1, 0.1, 0.1, 5, 0.3, 0.5, 0.5, 4, 2, 9, 7, 7, 5, 0.3, 8, 6, 0.5, 7, 3, 5, 0.5]
        return [a + [2, 2, 3, 2, 17, 0.5], b + [2, 2, 6, 3, 12, 0.5]].map { x in x.map { log($0 / x.reduce(0, +)) } }
    }()

    /// Letters and figures share the same 32 signs, and a special sign changes from one to the other. If that one is
    /// lost, the rest is nonsense, so both possibilities are followed. What isn't certain becomes a low line.
    static func text(_ codes: [Code], _ kind: Kind = .weather) -> [Letter] {
        guard !codes.isEmpty else { return [] }
        let usual = kind == .amateur ? usualAmongAmateurs : usual
        var score: [Float] = [0, -1], from: [[(state: Int, code: Int)]] = []
        for c in codes {
            var next: [Float] = [-.infinity, -.infinity], back = [(state: 0, code: 31), (state: 0, code: 31)]
            for s in 0..<2 {
                var keep = (code: 31, fit: -Float.infinity)
                func offer(_ to: Int, _ x: Float, _ code: Int) { if x > next[to] { next[to] = x; back[to] = (s, code) } }
                for k in 0..<32 {
                    let x = c.fits[k] + usual[s][k]
                    if k == letters { offer(0, score[s] + x, k) } else if k == figures { offer(1, score[s] + x, k) } else if x > keep.fit { keep = (k, x) }
                }
                offer(s, score[s] + keep.fit, keep.code)
                offer(1 - s, score[s] + keep.fit - 9, keep.code)        // the sign for it was lost
                // Some amateurs' programs go back to letters after a space, without a word about it.
                if kind == .amateur, s == 1 { offer(0, score[1] + c.fits[space] + usual[1][space] - 4, space) }
            }
            score = next; from.append(back)
        }
        var s = score[0] >= score[1] ? 0 : 1, chosen: [(shift: Int, code: Int)] = []
        for b in from.reversed() { chosen.append((b[s].state, b[s].code)); s = b[s].state }
        chosen.reverse()
        // How sure it is which of both a code stands for. Spaces and new lines are the same in both, and as figures
        // the words around a message would be +:+: and ,,,, which nobody sends.
        var known = zip(chosen, shifts(codes, usual, backAfterSpace: kind == .amateur)).map { $0.code >= 26 || $1[$0.shift] > 0.95 }
        for i in chosen.indices.dropLast(3) where chosen[i].shift == 0 {
            let four = chosen[i..<(i + 4)]
            if [[25, 2, 25, 2], [13, 13, 13, 13]].contains(four.map(\.code)), four.allSatisfy({ $0.shift == 0 }) { for k in i..<(i + 4) { known[k] = true } }
        }
        var out: [Letter] = [], last = -1.0
        for (i, c) in codes.enumerated() {
            let choice = chosen[i]
            let wait = c.time - last, isSteady = c.isWhole && (abs(wait - Kind.navtex.pace) < 0.002 || abs(wait - Kind.weather.pace) < 0.002)
            last = c.time
            let all = zip(c.fits, usual[choice.shift]).map(+), top = all[choice.code]
            let sure = known[i] && 1 / all.reduce(Float(0)) { $0 + exp(min(20, $1 - top)) } > 0.9
            let x = sure ? (choice.shift == 1 ? shifted : plain)[choice.code] : "_"
            if x == "\0" || x == "\r" || x == "\n" && out.last?.character == "\n" { continue }
            out.append(Letter(character: x, time: c.time, sure: sure, usual: usual[choice.shift][choice.code], isSteady: isSteady))
        }
        return out
    }

    /// For each code, how likely it stands for a letter and how likely for a figure, from everything before and after it.
    private static func shifts(_ codes: [Code], _ usual: [[Float]], backAfterSpace: Bool) -> [[Float]] {
        func sum(_ a: Float, _ b: Float) -> Float { let top = max(a, b); return top + log(1 + exp(min(a, b) - top)) }
        // How well a code fits if the state before it is the first one, and the state after it the second.
        let ways = codes.map { c in
            (0..<2).map { s -> [Float] in
                // Names and headings have rare letters too, so how common they are counts only half as much here.
                let x = zip(c.fits, usual[s]).map { $0 + $1 / 2 }, top = x.max()!
                var other: Float = 0
                for k in 0..<32 where k != letters && k != figures && x[k] > top - 12 { other += exp(x[k] - top) }
                let stays = top + log(max(other, 1e-6))
                let back = backAfterSpace && s == 1 ? sum(stays - 9, x[space] - 4) : stays - (s == 0 ? 0 : 9)
                return [sum(x[letters], back), sum(x[figures], stays - (s == 1 ? 0 : 9))]
            }
        }
        var after = [[Float]](repeating: [0, 0], count: codes.count + 1)
        for k in codes.indices.reversed() {
            let w = ways[k], a = (0..<2).map { sum(w[$0][0] + after[k + 1][0], w[$0][1] + after[k + 1][1]) }, top = max(a[0], a[1])
            after[k] = [a[0] - top, a[1] - top]
        }
        var before: [Float] = [0, -1]
        return codes.indices.map { k in
            let w = ways[k], d = before[1] + after[k][1] - before[0] - after[k][0], second = 1 / (1 + exp(-max(-40, min(40, d))))
            let b = [sum(before[0] + w[0][0], before[1] + w[1][0]), sum(before[0] + w[0][1], before[1] + w[1][1])], top = max(b[0], b[1])
            before = [b[0] - top, b[1] - top]
            return [1 - second, second]
        }
    }

    /// The parts that can be read. Other sounds turn into letters here and there too, but mostly into those that
    /// languages use little, such as K, V and X, or into the same one over and over.
    static func readable(_ all: [Letter]) -> [Bool] {
        let reach = 10, size = 2 * reach + 1
        guard all.count >= size else { return all.map { _ in false } }
        let clear = (0...all.count - size).map { a -> Bool in
            // A machine sends at an even pace. Music doesn't, even where it has two tones.
            guard all[a..<a + size].filter(\.isSteady).count >= steady else { return false }
            let sure = all[a..<a + size].filter(\.sure), common = sure.reduce(0) { $0 + $1.usual } / Float(max(1, sure.count))
            let kinds = Dictionary(grouping: sure, by: \.character).values.map(\.count)
            return kinds.count > 4 && kinds.max()! < 14 && (sure.count > 15 && common > Self.common || sure.count > 19 && common > Self.common - 0.5)
        }
        // One such stretch may be luck. Several in a row are a text, all of them together.
        var out = all.map { _ in false }, from: Int?
        for a in 0...clear.count {
            if a < clear.count, clear[a] { from = from ?? a; continue }
            if let f = from, a - f >= 6 { for i in f..<(a - 1 + size) { out[i] = true } }
            from = nil
        }
        return out
    }
    private static let common: Float = -3.4, steady = 16

    struct Found: Equatable { let from: String?; let text: String; let time: Double; let isWhole: Bool }

    /// Messages begin with ZCZC and end with NNNN. Returns those that are complete, and where the rest begins that may
    /// still be going on. With `isOver` nothing more will come.
    static func messages(_ all: [Letter], _ kind: Kind, isOver: Bool) -> (found: [Found], rest: Int) {
        let text = all.map(\.character), good = readable(all), n = all.count
        func missing(_ i: Int, _ word: String) -> Int? {
            var out = 0
            for (k, c) in word.enumerated() { guard i + k < n, text[i + k] == c || text[i + k] == "_" else { return nil }; if text[i + k] == "_" { out += 1 } }
            return out
        }
        /// One letter may be missing, unless the whole word follows right after.
        func fits(_ i: Int, _ word: String) -> Bool {
            guard let m = missing(i, word), m < 2 else { return false }
            return m == 0 || !(1...3).contains { missing(i + $0, word) == 0 }
        }
        var out: [Found] = [], rest = 0, start: (at: Int, isHead: Bool)?, i = 0
        func close(_ end: Int, whole: Bool) {
            defer { start = nil; rest = end }
            guard let s = start, let m = message(Array(all[s.at..<end]), kind, hasHead: s.isHead, whole: whole) else { return }
            out.append(m)
        }
        while i < n {
            // The same signs mean +:+: as figures, if the sign for letters was lost.
            if fits(i, "ZCZC") || fits(i, "+:+:") { close(i, whole: false); start = (i, true); i += 4; continue }
            if fits(i, "NNNN") || fits(i, "NNN\n") { close(i, whole: true); i += 4; rest = min(n, i); continue }
            // Silence, or too much noise.
            if i > 0, all[i].time - all[i - 1].time > 20 { close(i, whole: false) }
            if good[i] { if start == nil { start = (i, false) } }
            else if let s = start, i > s.at + 8, i + 45 < n, !good[i..<(i + 45)].contains(true) { close(i, whole: false) }
            i += 1
        }
        if isOver { close(n, whole: false); rest = n }
        return (out, start?.at ?? rest)
    }

    /// Amateurs send no mark at the beginning or the end, and in contests only a few words. What one of them says ends when
    /// the letters do. Noise before and after also makes letters, but they don't come at an even pace.
    static func turns(_ all: [Letter]) -> [(letters: ClosedRange<Int>, isText: Bool)] {
        // Whether four letters in a row came when they were due, and all but one of them are certain.
        let even = all.indices.map { i in i + 3 < all.count && all[(i + 1)...(i + 3)].allSatisfy(\.isSteady) && all[i...(i + 3)].count(where: \.sure) >= 3 }
        let good = readable(all)
        var out: [ClosedRange<Int>] = []
        for i in all.indices where (max(0, i - 3)...i).contains(where: { even[$0] }) {
            if let last = out.last, all[i].time - all[last.upperBound].time < 1.8 { out[out.count - 1] = last.lowerBound...i } else { out.append(i...i) }
        }
        return out.map { r in
            let turn = all[r], isEven = turn.count >= 10 && turn.count(where: { $0.isSteady && $0.sure }) * 10 >= turn.count * 8 && Set(turn.map(\.character).filter { $0.isLetter || $0.isNumber }).count > 4
            return (r, (isEven || good[r].contains(true)) && Typing.isLanguage(String(turn.map(\.character))))
        }
    }
    static func overs(_ all: [Letter], until now: Double) -> (found: [Found], rest: Int) {
        let turns = turns(all), isLastOver = turns.last.map { now - all[$0.letters.upperBound].time > 8 } ?? false
        let over = isLastOver ? turns[...] : turns.dropLast()
        // The first letters of a turn only become certain with those after them. So what comes before it stays for now, back to the turn before.
        let done = over.last.map { $0.letters.upperBound + 1 } ?? 0, rest = isLastOver ? done : max(done, (turns.last?.letters.lowerBound ?? 0) - 12)
        return (over.filter(\.isText).map { t in
            Found(from: nil, text: String(all[t.letters].map(\.character)).trimmingCharacters(in: .whitespacesAndNewlines), time: all[t.letters.lowerBound].time, isWhole: true)
        }, rest)
    }

    private static func message(_ all: [Letter], _ kind: Kind, hasHead: Bool, whole: Bool) -> Found? {
        var text = String(all.map(\.character)), from: String?
        if hasHead {
            text.removeFirst(4)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let line = text.prefix { $0 != "\n" }
            if kind == .navtex {
                let id = text.prefix(4)
                // Two letters and two figures: who sends it, what it is about, and its number.
                guard id.count == 4, zip(id, [true, true, false, false]).allSatisfy({ $0 == "_" || $1 ? $0.isLetter || $0 == "_" : $0.isNumber }) else { return nil }
                from = String(id); text.removeFirst(4)
            } else {
                // A number, then a heading such as FQEN70 EDZW 130800.
                if line.allSatisfy({ $0.isNumber || $0 == " " || $0 == "_" }) { text.removeFirst(line.count); text = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                let head = text.prefix { $0 != "\n" }, words = head.split(separator: " ")
                if words.count >= 3, words[0].count == 6, words[1].count == 4, words[2].count == 6 { from = words.prefix(3).joined(separator: " "); text.removeFirst(head.count) }
            }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let letters = text.filter { !$0.isWhitespace }, missing = letters.filter { $0 == "_" }.count
        // Without its beginning or its end it takes more to show that there was something.
        guard letters.count >= (from != nil && whole ? 10 : 40), Double(missing) < 0.3 * Double(letters.count) else { return nil }
        // Between two messages the weather service repeats its frequencies, and a line for tuning.
        if kind == .weather, !hasHead, text.contains("RYRYRY") || text.contains("FREQUENC") { return nil }
        return Found(from: from, text: (hasHead ? "" : "… ") + text + (whole ? "" : " …"), time: all[0].time, isWhole: hasHead && whole)
    }

    // MARK: Sending, for the demo and the tests

    /// The numbers a text is sent as. The shifts between letters and figures are added.
    static func codes(_ text: String) -> [Int] {
        var out = [letters], isShifted = false
        for c in text.uppercased() {
            if c == "\n" { out += [26, 27]; continue }
            if c == " " { out.append(space); continue }
            if let n = plain.firstIndex(of: c) { if isShifted { out.append(letters); isShifted = false }; out.append(n) }
            else if let n = shifted.firstIndex(of: c) { if !isShifted { out.append(figures); isShifted = true }; out.append(n) }
        }
        return out
    }
    /// Which tone is sent in each step, true for the upper one. A step of the older kind is cut in two, because it ends with one and a half.
    static func sending(_ text: String, as kind: Kind) -> [Bool] {
        let codes = codes(text)
        if kind != .navtex { return codes.flatMap { c in [false, false] + five[c].flatMap { [$0, $0] } + [true, true, true] } }
        // The second copy comes five letters after the first, so a few empty ones go before and after.
        let first = Array(repeating: again, count: 12) + codes + Array(repeating: alpha, count: 4)
        return first.indices.flatMap { k -> [Bool] in
            let repeated = k < 2 + 12 ? alpha : k < 2 + 12 + codes.count ? codes[k - 14] : alpha
            return (seven[first[k]] + seven[repeated]).map { $0 > 0 }
        }
    }
}

/// Listens to one teletype station, as long as it takes.
final class TeletypeReader: Decoder {
    private let kind: Teletype.Kind, shift: Double, hz: Double, emit: (Decoded) -> Void
    private let mixer: Mixer, filters: (FIR, FIR)
    private let lock = NSLock(), queue = DispatchQueue(label: "teletype", qos: .utility)
    private var fresh = IQ(), last = Date(), busy = false, shown = "", read: Double?, taken = 0, gaps: [ClosedRange<Double>] = []
    // Only used on the queue.
    private var sound = IQ(), dropped = 0, settled = -1.0, codes: [Teletype.Code] = []

    /// `tone` is where the middle between both tones is in the sound, which has `rate` values a second.
    init(_ kind: Teletype.Kind, shift: Double, hz: Double, tone: Double = 700, rate: Double = Rate.audio, emit: @escaping (Decoded) -> Void) {
        self.kind = kind; self.shift = shift * kind.second; self.hz = hz; self.emit = emit
        mixer = Mixer(shift: tone, rate: rate)
        let by = Int((rate * kind.second / Teletype.rate).rounded()), taps = lowpass(cutoff: kind == .amateur ? 220 : 450, rate: rate, taps: Int(rate * 0.0107) | 1)
        filters = (FIR(taps, by: by), FIR(taps, by: by))
    }

    /// What can be read so far, for somebody who is listening. The last few seconds aren't in it yet.
    var text: String? { lock.withLock { shown.isEmpty ? nil : shown } }
    /// How many seconds have gone by since something could be read. Nil if nothing ever could.
    var quiet: Double? { lock.withLock { read } }
    /// How many seconds it has listened.
    private(set) var listened = 0.0

    func process(_ d: Demodulator, at time: Date) { hear(d.plain, at: time) }
    /// As many values at once as can be divided by 40, or 11 for amateurs.
    func hear(_ sound: [Float], at time: Date) {
        let x = mixer(IQ(re: sound, im: [Float](repeating: 0, count: sound.count))), re = filters.0(x.re), im = filters.1(x.im)
        let due = lock.withLock {
            fresh.re += re; fresh.im += im; taken += re.count; last = time
            if busy || fresh.count < Int(Teletype.rate * 3) { return false }
            busy = true
            return true
        }
        if due { queue.async { [weak self] in self?.read(isOver: false) } }
    }
    func finish() { queue.sync { read(isOver: true) } }
    func wait() { queue.sync {} }
    /// The receiver was elsewhere for so many seconds.
    func missed(_ seconds: Double) {
        let silence = [Float](repeating: 0, count: max(0, Int(seconds * Teletype.rate)))
        lock.withLock {
            let from = Double(taken) / Teletype.rate
            fresh.re += silence; fresh.im += silence; taken += silence.count
            gaps.append(from...Double(taken) / Teletype.rate)
        }
    }

    private func read(isOver: Bool) {
        let (new, now, gaps) = lock.withLock { () -> (IQ, Date, [ClosedRange<Double>]) in
            defer { fresh = IQ() }
            gaps.removeAll { $0.upperBound < settled - 1 }
            return (fresh, last, gaps)
        }
        sound.re += new.re; sound.im += new.im
        let end = Double(dropped + sound.count) / Teletype.rate
        defer { lock.withLock { busy = false } }
        guard sound.count > Int(Teletype.rate * 8) else { return }
        // What comes next tells more about what was before, so the last few seconds are read again.
        let until = isOver ? end : end - 5
        let all = Teletype.read(sound, kind, shift: shift).map { c in var c = c; c.time += Double(dropped) / Teletype.rate; return c }
        for c in Teletype.without(gaps, all, kind) {
            if c.time > settled + kind.pace / 2, c.time < until { codes.append(c); settled = c.time }
        }
        settled = max(settled, until - kind.pace)
        let old = Int((settled - 10) * Teletype.rate) - dropped
        if old > 0 { sound.re.removeFirst(old); sound.im.removeFirst(old); dropped += old }

        let letters = Teletype.text(codes, kind), (found, rest) = kind == .amateur ? Teletype.overs(letters, until: isOver ? .infinity : end) : Teletype.messages(letters, kind, isOver: isOver)
        for m in found {
            let time = now.addingTimeInterval((m.time - end) * kind.second)
            if kind == .amateur { if let m = Typing.message(m.text, .rtty, at: time, hz: hz) { emit(.message(m)) } }
            else { emit(.message(Message(time: time, hz: hz, kind: kind == .navtex ? .navtex : .teletype, from: m.from, text: m.text))) }
        }
        // What belongs to a finished message needn't be read again, and nobody needs noise for long.
        var cut = found.isEmpty && (kind != .amateur || rest == 0) ? -1 : letters.indices.contains(rest) ? letters[rest].time : end
        if cut < 0, codes.count > 6_000 { cut = codes[1_000].time }
        var good = Teletype.readable(letters)
        if kind == .amateur {
            good = letters.map { _ in false }
            for t in Teletype.turns(letters) where t.isText { for i in t.letters { good[i] = true } }
        }
        func readable(_ wanted: (Double) -> Bool) -> String {
            var out = "", gap = false
            for (l, ok) in zip(letters, good) where wanted(l.time) { if ok { if gap { out += "\n…\n" }; out.append(l.character); gap = false } else { gap = !out.isEmpty } }
            return out
        }
        let before = cut < 0 ? "" : readable { $0 < cut }
        if !before.isEmpty { history = String((history + before + "\n\n").suffix(6_000)) }
        codes.removeAll { $0.time < cut }
        let whole = history + readable { $0 >= cut }
        if let i = good.lastIndex(of: true) { latest = letters[i].time }
        lock.withLock { shown = String(whole.suffix(6_000)); read = latest.map { end - $0 }; listened = end }
    }
    private var latest: Double?
    private var history = ""        // from before the letters that are still kept
}
