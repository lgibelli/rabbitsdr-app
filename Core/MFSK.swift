import Foundation

/// MFSK16 and its relatives, for typing to each other: one of 16 or 32 tones at a time, each a little higher than the last. Every bit is
/// sent twice in disguise (convolutional code), and the bits of one tone are seconds apart, so that a crackle or a short fade does no harm.
/// Written after the description by Murray Greenman, ZL1BPU, and Nino Porcino, IZ8BLY. Where that leaves open which way round something
/// goes, recordings gave the answer.
enum MFSK {
    /// The ones in use. The slow one is read if somebody announces it.
    static let usual = [Tones.Format(kind: .mfsk, name: "MFSK16", tones: 16, baud: 15.625, depth: 10), Tones.Format(kind: .mfsk, name: "MFSK32", tones: 16, baud: 31.25, depth: 10)]
    static let slow = Tones.Format(kind: .mfsk, name: "MFSK8", tones: 32, baud: 7.8125, depth: 5)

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

    // MARK: From tones to letters

    /// For every bit how much speaks for a zero, the first one first. Every step counts alike. Otherwise a few strong ones would decide, and those fit almost any text.
    static func soft(_ tones: [Float], bits: Int) -> [Float] {
        let top = max(tones.max()!, 1e-20)
        return (0..<bits).map { j in
            var none: Float = 0, one: Float = 0
            for t in tones.indices { if (t ^ t >> 1) >> (bits - 1 - j) & 1 == 0 { none = max(none, tones[t]) } else { one = max(one, tones[t]) } }
            return (none - one) / top
        }
    }

    /// Puts the bits back in order and finds the text, for MFSK and also for THOR.
    final class Reader: ToneReader {
        /// How well a text has to fit to be read, and to be certain that it is one.
        private static let clean: Float = 0.9, right: Float = 0.96
        private let bits: Int, depth: Int, weight: Float, soften: ([Float]) -> [Float]?
        private var soft: [[Float]] = [], readers: [Trellis], odd = 0
        private(set) var isRight = false, isReading = false, isClear = false
        let hasStopped = false        // a mark says so
        var letters: [(character: Character, ago: Double, quality: Float)] = []
        private var span: Int { (bits - 1) * depth }
        var delay: Double { Double(span) + Double(2 * (Trellis.depth + Trellis.around)) / Double(bits) }
        var sure: Float { readers.map(\.sure).max()! }

        /// `weight` is how much the bits have to say at least.
        init(bits: Int, depth: Int, weight: Float, soften: @escaping ([Float]) -> [Float]?) { self.bits = bits; self.depth = depth; self.weight = weight; self.soften = soften; readers = (0..<(bits % 2 + 1)).map { _ in Trellis() } }

        func take(_ tones: [Float], _ past: Tones.Past) {
            guard let new = soften(tones) else { return }
            soft.append(new)
            guard soft.count > span else { return }
            for j in 0..<bits {
                let x = soft[j * depth][j]
                for (k, r) in readers.enumerated() where odd > 0 || k == 0 { r.take(x) }
                odd = 1
            }
            soft.removeFirst()
            /// How much the strongest tone stood out while the bits of so long ago were sent.
            func share(_ ago: Int) -> Float { past.share(from: ago * 2 / bits + span, to: ago * 2 / bits) }
            // In the beginning only the last few bits can tell.
            let best = readers.max { ($0.sure, $0.quality) < ($1.sure, $1.quality) }!, old = Trellis.depth + Trellis.around
            isClear = readers.contains { $0.quality > Self.clean }
            if best.sure > Self.right, best.weight > weight, past.isEven, past.isPossible, share(0) > past.least { isRight = true }
            isReading = best.sure > Self.clean && best.quality > Self.clean && past.isMoving && share(old) > past.least
            // Where somebody else goes on beside a station that has stopped, a short piece may fit by chance, but not a long one.
            for l in best.letters where l.quality > Self.clean && share(l.ago) > past.least && (!isRight || best.sure > 0.88) { letters.append((l.character, Double(span) + Double(l.ago * 2) / Double(bits), l.quality)) }
            readers.forEach { $0.letters = [] }
        }
    }

    /// Finds the likeliest text behind the bits (Viterbi decoder for the usual code with 64 states), and how well it fits them.
    final class Trellis {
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
        /// How much these hundred bits say at all. Where several tones sound at once, most are undecided, and then almost any text fits.
        private(set) var weight: Float = 0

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
            weight = k < Self.long ? 0 : (k - Self.long...k).reduce(Float(0)) { $0 + all[$1 % Self.kept] } / Float(2 * Self.long + 2)
            while let f = waiting.first, k - f.at >= Self.around { waiting.removeFirst(); letters.append((f.character, count - 1 - f.at, quality)) }
            bits = bits << 1 | before >> 5
            if bits & 7 == 1 {
                if let c = characters[bits >> 1] { waiting.append((c, k)) }
                bits = 1
            } else if bits > 1 << 20 { bits = 1 << 19 }
        }
    }

    // MARK: Sending, for the demo and the tests

    /// A mark for the beginning, the text, one for the end, and zeros until everything is out, as the bits of one step after the other.
    static func steps(_ text: String, bits: Int, depth: Int) -> [Int] {
        let plain = ("\r\u{2}\r" + text + "\r\u{4}\r").unicodeScalars.filter(\.isASCII).flatMap { codes[Int($0.value)].map { $0 == "1" ? 1 : 0 } } + [1] + [Int](repeating: 0, count: 8 + (bits * ((bits - 1) * depth + 2)) / 2)
        var state = 0, coded: [Int] = []
        for b in plain { let r = b << 6 | state; coded += [(r & 0o133).nonzeroBitCount & 1, (r & 0o171).nonzeroBitCount & 1]; state = r >> 1 }
        return (0..<(coded.count / bits)).map { n in (0..<bits).reduce(0) { all, j in let at = (n - j * depth) * bits + j; return all << 1 | (at >= 0 ? coded[at] : 0) } }
    }
    /// It begins with the lowest tone, to tune in to.
    static func tones(_ text: String, _ f: Tones.Format) -> [Int] {
        [Int](repeating: 0, count: 8) + steps(text, bits: f.bits, depth: f.depth).map { code in (1..<f.bits).reduce(code) { $0 ^ code >> $1 } }
    }
    static func sound(_ text: String, hz: Double, _ f: Tones.Format, rate: Double) -> [Float] { Tones.sound(tones(text, f), hz: hz, f, rate: rate) }
}
