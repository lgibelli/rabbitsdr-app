import Accelerate
import Foundation

/// Reads Morse code from sound. Works on a stretch of audio at once, which lets it measure the
/// sender's speed first, and says nothing at all when the sound doesn't look like Morse.
/// Messages are read by `MorseReader`. Beacons, which repeat their name all day, have their own way here.
enum Morse {
    struct Word: Equatable {
        var text: String, from: Double, to: Double       // in seconds
        var letters: [Letter] = []
        func moved(by s: Double) -> Word {
            Word(text: text, from: from + s, to: to + s, letters: letters.map { l in Letter(sign: l.sign, marks: l.marks.map { Mark(from: $0.from + s, to: $0.to + s, isDash: $0.isDash) }) })
        }
    }
    /// A letter with its dots and dashes, and when each of them was sent, in seconds.
    struct Letter: Equatable { var sign: Character, marks: [Mark] }
    struct Mark: Equatable { var from: Double, to: Double, isDash: Bool }
    struct Reading: Equatable {
        var speed: Int            // words a minute
        var words: [Word]
        /// How many seconds were read.
        var length: Double
        var text: String { words.map(\.text).joined(separator: " ") }
    }

    static let alphabet: [String: Character] = {
        var t: [String: Character] = [:]
        for part in """
        A.- B-... C-.-. D-.. E. F..-. G--. H.... I.. J.--- K-.- L.-.. M-- N-. O--- P.--. Q--.- R.-. S... T- U..- V...- W.-- X-..- Y-.-- Z--.. \
        0----- 1.---- 2..--- 3...-- 4....- 5..... 6-.... 7--... 8---.. 9----. /-..-. ?..--.. =-...- +.-.-.
        """.split(separator: " ") { t[String(part.dropFirst())] = part.first! }
        t[".-.-.-"] = "."; t["--..--"] = ","; t["-....-"] = "-"
        return t
    }()

    /// A text as dots and dashes, for people who want to see what they hear.
    static func written(_ text: String) -> String {
        text.uppercased().compactMap { c in alphabet.first { $0.value == c }?.key.replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: ".", with: "·") }.joined(separator: "  ")
    }

    /// `audio` at 24 kHz. `tones` is where the tone can be.
    static func read(_ audio: [Float], tones: ClosedRange<Double>) -> Reading? {
        MorseReader.read(audio, tones: tones)
    }

    /// The name of a navigation beacon: the same two to four letters again and again, always in the same rhythm.
    /// Laying the repetitions on top of each other removes whatever disturbs them one at a time.
    /// The reader for weak signals goes first: it's right nearly always, where the other way now and then reads MMT for DMO.
    static func name(_ audio: [Float], tones: ClosedRange<Double>) -> String? { twice(audio, tones) ?? often(audio, tones) }

    /// How many dots and dashes a name has.
    private static func marks(_ name: String) -> Int { name.reduce(0) { n, c in n + (alphabet.first { $0.value == c }?.key.count ?? 0) } }

    private static func often(_ audio: [Float], _ tones: ClosedRange<Double>) -> String? {
        guard var level = level(audio, tones) else { return nil }
        func names(_ l: [Float]) -> [String] { whole(l).filter { (2...4).contains($0.count) } }
        let heard = names(level), plain = Dictionary(grouping: heard, by: { $0 }).max { $0.value.count < $1.value.count }
        // A few clicks make an EE or IE, sometimes even twice. So a name of only a few marks has to come more often than anything else.
        if let plain, plain.value.count > 1, marks(plain.key) > 4 || plain.value.count > 2 && plain.value.count * 2 > heard.count { return plain.key }

        let top = level.sorted()[level.count * 98 / 100]
        level = level.map { min($0, top) }
        guard let round = repetition(level), level.count / round >= 4 else { return nil }
        let rounds = level.count / round
        /// The middle value of an odd number of rounds, three times in a row so that the name is whole at least once.
        func folded(_ which: [Int]) -> [Float] {
            let one = (0..<round).map { i in which.map { level[$0 * round + i] }.sorted()[which.count / 2] }
            return one + one + one
        }
        let all = Array(0..<rounds), odd = all.prefix(rounds - (rounds + 1) % 2)
        guard let name = names(folded(Array(odd))).first else { return nil }
        // It has to stay the same whichever rounds are left out, or nearly.
        let same = all.filter { i in
            let rest = all.filter { $0 != i && (rounds % 2 == 0 || $0 != (i + 1) % rounds) }
            return names(folded(rest)).first == name
        }.count
        return same * 3 >= rounds * 2 ? name : nil
    }

    /// In a short or noisy recording: the reader for weak signals finds the same letters twice, and the rhythm of the whole
    /// name fits at just those moments.
    private static func twice(_ audio: [Float], _ tones: ClosedRange<Double>) -> String? {
        let words = (read(audio, tones: tones)?.words ?? []).filter { (2...4).contains($0.text.count) && $0.text.allSatisfy(\.isLetter) && $0.letters.reduce(0) { $0 + $1.marks.count } > 4 }
        guard let (name, all) = Dictionary(grouping: words, by: \.text).max(by: { ($0.value.count, $0.key) < ($1.value.count, $1.key) }), all.count > 1, all.count * 2 > words.count else { return nil }
        let places = find(name, in: audio, tones: tones)
        return all.count { w in places.contains { abs($0.from - w.from) < 0.2 && abs($0.to - w.to) < 0.2 } } > 1 ? name : nil
    }

    /// Where a name that is already known was sent in a recording, dot by dot. It looks for the rhythm of the whole name,
    /// so it works also where single dots are lost.
    static func find(_ name: String, in audio: [Float], tones: ClosedRange<Double>) -> [Word] {
        let signs = Dictionary(alphabet.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a }), keys = name.compactMap { signs[$0] }
        guard keys.count == name.count, keys.joined().count > 1, let fine = level(audio, tones) else { return [] }
        let step = 0.01, top = fine.sorted()[fine.count * 98 / 100]
        let e = stride(from: 0, to: fine.count - 4, by: 5).map { min(top, vDSP.mean(fine[$0..<$0 + 5])) }
        /// Sums up to each moment, for the mean and the spread of any stretch.
        func sums(_ v: [Float]) -> [Double] { var t = 0.0; return [0] + v.map { t += Double($0); return t } }
        let all = sums(e), squares = sums(e.map { $0 * $0 })
        let rhythm = [false, false] + keying(name)
        /// How alike the sound is to the name at this speed, wherever it may begin.
        func likeness(_ unit: Double) -> [Float] {
            let n = Int(Double(rhythm.count) * unit / step)
            guard n < e.count else { return [] }
            let on = (0..<n).map { rhythm[min(rhythm.count - 1, Int(Double($0) * step / unit))] ? Float(1) : 0 }, mean = vDSP.mean(on), shape = vDSP.add(-mean, on), size = Double(vDSP.sumOfSquares(shape)).squareRoot()
            return vDSP.convolve(e, withKernel: shape.reversed()).enumerated().map { i, v in
                let m = (all[i + n] - all[i]) / Double(n), spread = squares[i + n] - squares[i] - Double(n) * m * m
                return spread > 0 ? Float(Double(v) / (spread.squareRoot() * size)) : 0
            }
        }
        func best(_ units: [Double]) -> (unit: Double, r: [Float], top: Float) { units.map { u in let r = likeness(u); return (u, r, r.max() ?? 0) }.max { $0.2 < $1.2 }! }
        let rough = best((0..<33).map { 0.05 * pow(1.05, Double($0)) }), found = best((-4...4).map { rough.unit * (1 + 0.01 * Double($0)) })
        guard found.top > 0.5 else { return [] }
        let unit = found.unit, apart = Int(Double(rhythm.count) * unit / step * 0.9)
        var r = found.r, starts: [Int] = []
        while let i = r.indices.max(by: { r[$0] < r[$1] }), r[i] > max(0.45, 0.6 * found.top) {
            starts.append(i)
            for k in max(0, i - apart)...min(r.count - 1, i + apart) { r[k] = 0 }
        }
        /// How far the tone's beginning, or its end, is from where it should be.
        func off(_ t: Double, begins: Bool) -> Double {
            let wide = max(2, Int(0.45 * unit / step)), at = Int((t / step).rounded())
            func change(_ d: Int) -> Double {
                let k = at + d
                guard k - wide >= 0, k + wide < all.count else { return 0 }
                return (all[k + wide] - 2 * all[k] + all[k - wide]) * (begins ? 1 : -1) * (1 - 0.3 * abs(Double(d)) / Double(wide))
            }
            return Double((-wide...wide).max { change($0) < change($1) }!) * step
        }
        return starts.sorted().map { i in
            // Transmitters aren't exact about the three dots of a dash. Whatever adds up is carried on to the next mark.
            var t = (Double(i) * step) + 2 * unit, late = 0.0, letters: [Letter] = []
            for (c, key) in zip(name, keys) {
                var marks: [Mark] = []
                for k in key {
                    let long = k == "-" ? 3 * unit : unit, a = t + late, from = a + off(a, begins: true), to = max(from + unit / 3, from + long + off(from + long, begins: false))
                    marks.append(Mark(from: from, to: to, isDash: k == "-"))
                    late = to - (t + long); t += long + unit
                }
                letters.append(Letter(sign: c, marks: marks)); t += 2 * unit
            }
            return Word(text: name, from: letters.first!.marks.first!.from, to: letters.last!.marks.last!.to, letters: letters).moved(by: begins)
        }
    }

    /// How strong the strongest of these tones is, 500 times a second. Clicks and voices are as strong beside the tone as on it; the Morse is not.
    private static func level(_ audio: [Float], _ tones: ClosedRange<Double>) -> [Float]? {
        guard let (tone, x) = strongest(audio, tones) else { return nil }
        let below = strength(x, tone - 160), above = strength(x, tone + 160)
        return zip(strength(x, tone), zip(below, above)).map { max(0, $0 - max($1.0, $1.1)) }
    }
    /// When the first value of `level` is from: 40 values are left out at the beginning, and the filters are late by 35 ms.
    private static let begins = 0.045

    /// The strongest tone within `tones`, and the audio cut to whole tenths of a second.
    private static func strongest(_ audio: [Float], _ tones: ClosedRange<Double>) -> (Double, [Float])? {
        let n = audio.count / 2_400 * 2_400
        guard n >= Int(rate * 2) else { return nil }
        let x = Array(audio[..<n])
        let power = Spectrum(4096).power(IQ(re: x, im: [Float](repeating: 0, count: n)))
        let bin = rate / 4096, at = { (hz: Double) in 2048 + Int((hz / bin).rounded()) }
        guard let top = (at(tones.lowerBound)...at(tones.upperBound)).max(by: { power[$0] < power[$1] }) else { return nil }
        return (Double(top - 2048) * bin, x)
    }
    private static let rate = 24_000.0

    /// Follows the strength of one tone, 500 times a second.
    private static func strength(_ x: [Float], _ hz: Double) -> [Float] {
        let z = Mixer(shift: hz, rate: rate)(IQ(re: x, im: [Float](repeating: 0, count: x.count)))
        func slow(_ v: [Float]) -> [Float] {
            FIR(lowpass(cutoff: 45, rate: 1_000, taps: 61), by: 2)(FIR(lowpass(cutoff: 250, rate: rate, taps: 241), by: 24)(v))
        }
        return zip(slow(z.re), slow(z.im)).map { ($0 * $0 + $1 * $1).squareRoot() }.suffix(from: 40).map { $0 }
    }

    /// After how many steps the same comes again, between 3 and 15 seconds.
    private static func repetition(_ level: [Float]) -> Int? {
        // A fiftieth of a second is fine enough to find it, and then it is measured exactly.
        let mean = vDSP.mean(level), v = level.map { $0 - mean }
        let coarse = stride(from: 0, to: v.count - 9, by: 10).map { vDSP.mean(v[$0..<$0 + 10]) }
        func likeness(_ x: [Float], _ lag: Int) -> Float {
            guard lag > 0, lag < x.count else { return -1 }
            return vDSP.dot(x[..<(x.count - lag)], x[lag...]) / Float(x.count - lag)
        }
        let all = likeness(coarse, 0 + 1), lags = Array(150...min(750, max(150, coarse.count * 2 / 5)))
        guard lags.count > 2, all > 0 else { return nil }
        let found = lags.map { likeness(coarse, $0) }, best = found.max()!
        guard best > 0.2 * all else { return nil }
        // Twice the time fits as well; the shortest one that does is right.
        guard let i = found.indices.first(where: { i in found[i] > 0.65 * best && found[i] == found[max(0, i - 20)...min(found.count - 1, i + 20)].max()! }) else { return nil }
        return (lags[i] * 10 - 10...lags[i] * 10 + 10).max { likeness(v, $0) < likeness(v, $1) }
    }

    /// The words with a pause on both sides, so certainly not cut off, from the strength of a tone, 500 values a second.
    private static func whole(_ level: [Float]) -> [String] {
        guard level.count > 500 else { return [] }
        let sorted = level.sorted()
        let quiet = sorted[sorted.count / 4], loud = sorted[sorted.count * 98 / 100]
        guard loud > quiet * 3.5 else { return [] }       // a steady tone or plain noise

        // Short-wave signals fade, so judge each moment against its surroundings.
        let e = level, reach = 400
        var blockTop: [Float] = stride(from: 0, to: e.count, by: 100).map { e[$0..<min(e.count, $0 + 100)].max()! }
        let tops = blockTop
        for i in tops.indices { blockTop[i] = tops[max(0, i - reach / 100)...min(tops.count - 1, i + reach / 100)].max()! }
        var runs: [(on: Bool, ms: Double)] = []
        for (i, v) in e.enumerated() {
            let on = v > max(0.45 * blockTop[i / 100], 0.3 * loud)
            if runs.last?.on == on { runs[runs.count - 1].ms += 2 } else { runs.append((on, 2)) }
        }
        // Drop clicks and dropouts. Beacons send slowly: their dots and gaps last about 100 ms or more.
        var clean: [(on: Bool, ms: Double)] = []
        for (on, limit) in [(false, 60.0), (true, 50.0)] {
            clean = []
            for r in runs { if let l = clean.last, l.on == r.on || r.on == on && r.ms < limit { clean[clean.count - 1].ms += r.ms } else { clean.append(r) } }
            runs = clean
        }
        if clean.first?.on == false { clean.removeFirst() } else if !clean.isEmpty { clean.removeFirst(min(2, clean.count)) }   // cut off by the start
        if clean.last?.on == true { clean.removeLast() }
        let marks = clean.filter(\.on).map(\.ms).sorted()
        guard marks.count >= 5 else { return [] }

        // Two lengths of mark, one about three times the other.
        let low = marks[marks.count / 10], high = marks[marks.count * 9 / 10]
        guard high > low * 1.8 else { return [] }
        let border = (low * high).squareRoot()
        let short = marks.filter { $0 < border }, long = marks.filter { $0 >= border }
        let dot = short[short.count / 2], dash = long[long.count / 2]
        guard (2.1...4.6).contains(dash / dot), (20...260).contains(dot) else { return [] }
        let fits = marks.filter { abs($0 - dot) < dot * 0.4 || abs($0 - dash) < dash * 0.3 }.count
        guard Double(fits) >= Double(marks.count) * 0.85 else { return [] }
        let unit = (dot + dash / 3) / 2
        let inner = clean.filter { !$0.on && $0.ms < 2 * unit }.map(\.ms)
        guard !inner.isEmpty, Double(inner.filter { abs($0 - unit) < unit * 0.5 }.count) >= Double(inner.count) * 0.75 else { return [] }

        var words: [(text: String, whole: Bool)] = [], word = "", sign = "", started = false
        func endSign() { if !sign.isEmpty { word.append(alphabet[sign] ?? "\u{FFFD}"); sign = "" } }
        for r in clean {
            if r.on { sign.append(r.ms < border ? "." : "-"); continue }
            if r.ms >= 2 * unit { endSign() }
            if r.ms >= 5 * unit { if !word.isEmpty { words.append((word, started)) }; word = ""; started = true }
        }
        endSign()
        if !word.isEmpty { words.append((word, false)) }
        let letters = words.map(\.text).joined()
        let unknown = letters.filter { $0 == "\u{FFFD}" }.count
        // Noise mostly turns into E and T.
        let simple = letters.filter { $0 == "E" || $0 == "T" }.count
        guard letters.count >= 2, unknown * 8 <= letters.count, simple * 2 <= letters.count else { return [] }
        return words.filter { $0.whole && !$0.text.contains("\u{FFFD}") }.map(\.text)
    }

    /// On and off times of a message in units of one dot, for the demo and the tests.
    static func keying(_ text: String) -> [Bool] {
        let signs = Dictionary(uniqueKeysWithValues: alphabet.map { ($0.value, $0.key) })
        var out: [Bool] = []
        for c in text.uppercased() {
            guard let s = signs[c] else { out += [Bool](repeating: false, count: 4); continue }
            for m in s { out += [Bool](repeating: true, count: m == "." ? 1 : 3) + [false] }
            out += [false, false]
        }
        return out
    }
}
