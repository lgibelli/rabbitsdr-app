import Foundation

/// Digital radio, DAB and DAB+, in transmission mode I, the only one used in Band III: enough of it to read the names of
/// the stations and what they say is playing, and to hand the sound of a DAB+ station to `DABSound`.
/// The numbers are those of ETSI EN 300 401 (DAB) and TS 102 563 (DAB+).
enum DAB {
    // MARK: The signal

    /// Samples a second the signal is made for. Neighbouring carriers are 1 kHz apart.
    static let rate = 2_048_000.0
    static let useful = 2_048, guardLength = 504, nullLength = 2_656
    static let symbolLength = useful + guardLength
    /// A reference symbol, three of the fast information channel, then 72 for the programmes.
    static let symbols = 76, carriers = 1_536
    static let frameLength = nullLength + symbols * symbolLength
    static let symbolBits = 2 * carriers
    static let ficSymbols = 3
    /// Each frame carries four 24 ms frames of the programmes, each of 864 units of 64 bits.
    static let cifs = 4, units = 864, unitBits = 64
    static let cifBits = units * unitBits
    /// Three blocks of 256 bits a quarter of a frame make the fast information channel.
    static let ficBlockBits = 768, ficBlockSent = 2_304

    /// The carrier, from −768 to 768 but never 0, that carries each of the 1536 values of a symbol. Neighbouring values
    /// go far apart, so that a fade on a few carriers spoils bits the error protection can mend.
    static let carrierOf: [Int] = {
        var out: [Int] = [], p = 0
        for _ in 1..<useful {
            p = (13 * p + 511) % useful
            if p >= 256, p <= 1_792, p != 1_024 { out.append(p - 1_024) }
        }
        return out
    }()

    /// The phase of each carrier in the reference symbol that follows the null, in quarter turns, by carrier from −768
    /// to 768 (index k + 768; the middle one is unused). It is the same in every frame of every transmitter, so a
    /// receiver finds by it how far off it is, to the carrier. EN 300 401, 14.3.2: the carriers go in blocks of 32, each
    /// with a row of `h` and a number to add, and the phase is a quarter turn times their sum.
    static let reference: [Int] = {
        let h: [[Int]] = [
            [0, 2, 0, 0, 0, 0, 1, 1, 2, 0, 0, 0, 2, 2, 1, 1, 0, 2, 0, 0, 0, 0, 1, 1, 2, 0, 0, 0, 2, 2, 1, 1],
            [0, 3, 2, 3, 0, 1, 3, 0, 2, 1, 2, 3, 2, 3, 3, 0, 0, 3, 2, 3, 0, 1, 3, 0, 2, 1, 2, 3, 2, 3, 3, 0],
            [0, 0, 0, 2, 0, 2, 1, 3, 2, 2, 0, 2, 2, 0, 1, 3, 0, 0, 0, 2, 0, 2, 1, 3, 2, 2, 0, 2, 2, 0, 1, 3],
            [0, 1, 2, 1, 0, 3, 3, 2, 2, 3, 2, 1, 2, 1, 3, 2, 0, 1, 2, 1, 0, 3, 3, 2, 2, 3, 2, 1, 2, 1, 3, 2],
        ]
        // For each block of 32 carriers, from the lowest: the row of h, and the number added.
        let blocks: [(i: Int, n: Int)] = [
            (0, 1), (1, 2), (2, 0), (3, 1), (0, 3), (1, 2), (2, 2), (3, 3), (0, 2), (1, 1), (2, 2), (3, 3),
            (0, 1), (1, 2), (2, 3), (3, 3), (0, 2), (1, 2), (2, 2), (3, 1), (0, 1), (1, 3), (2, 1), (3, 2),
            (0, 3), (3, 1), (2, 1), (1, 1), (0, 2), (3, 2), (2, 1), (1, 0), (0, 2), (3, 2), (2, 3), (1, 3),
            (0, 0), (3, 2), (2, 1), (1, 3), (0, 3), (3, 3), (2, 3), (1, 0), (0, 3), (3, 0), (2, 1), (1, 1),
        ]
        var phase = [Int](repeating: 0, count: 2 * 768 + 1)
        for k in -768...768 where k != 0 {
            // Below the middle the blocks begin at −768, −736, …; above it at 1, 33, ….
            let b = k < 0 ? (k + 768) / 32 : 24 + (k - 1) / 32, first = k < 0 ? -768 + 32 * b : 1 + 32 * (b - 24)
            phase[k + 768] = (h[blocks[b].i][k - first] + blocks[b].n) % 4
        }
        return phase
    }()

    // MARK: Error protection

    /// Which of each 32 bits of the mother code are sent, for the 24 rates the standard numbers from 1 to 24. The first
    /// keeps 9 of them, the last all 32.
    static let punctures: [[Bool]] = (0...24).map { index in
        guard index > 0 else { return [] }
        let order = [0, 4, 2, 6, 1, 5, 3, 7]
        var ones = [Int](repeating: 1, count: 8)
        for k in 0..<index { ones[order[k % 8]] += 1 }
        return ones.flatMap { n in (0..<4).map { $0 < n } }
    }
    /// The six bits that empty the coder at the end are sent at half rate.
    static let tailPuncture: [Bool] = (0..<6).flatMap { _ in [true, true, false, false] }

    /// How a stretch of bits is protected: so many blocks of 32 bits at one rate, so many at another, then the tail.
    struct Protection: Equatable {
        struct Part: Equatable { var blocks: Int, index: Int }
        var parts: [Part]
        /// Bits before coding, without the tail.
        var bits: Int { parts.reduce(0) { $0 + $1.blocks * 32 } }
        /// Bits sent.
        var sent: Int { parts.reduce(0) { $0 + $1.blocks * 4 * (8 + $1.index) } + 12 }
        var kbps: Int { bits / 24 }

        static let fic = Protection(parts: [Part(blocks: 21, index: 16), Part(blocks: 3, index: 15)])

        /// Equal error protection, as FIG 0/1 gives it: `option` 0 is the A profiles, 1 the B ones, and `level` 0 the
        /// strongest. Nil for what doesn't fit.
        static func equal(option: Int, level: Int, units: Int) -> Protection? {
            guard (0..<4).contains(level), units > 0 else { return nil }
            func two(_ a: Int, _ i: Int, _ b: Int, _ j: Int) -> Protection? {
                a >= 0 && b > 0 ? Protection(parts: [Part(blocks: a, index: i), Part(blocks: b, index: j)]) : nil
            }
            switch option {
            case 0:
                let per = [12, 8, 6, 4][level]
                guard units % per == 0 else { return nil }
                let n = units / per
                switch level {
                case 0: return two(6 * n - 3, 24, 3, 23)
                case 1: return n == 1 ? two(5, 13, 1, 12) : two(2 * n - 3, 14, 4 * n + 3, 13)
                case 2: return two(6 * n - 3, 8, 3, 7)
                default: return two(4 * n - 3, 3, 2 * n + 3, 2)
                }
            case 1:
                let per = [27, 21, 18, 15][level]
                guard units % per == 0 else { return nil }
                let n = units / per, rates = [(10, 9), (6, 5), (4, 3), (2, 1)][level]
                return two(24 * n - 3, rates.0, 3, rates.1)
            default: return nil
            }
        }

        /// Soft values of the mother code from those sent, with nothing known (0) where a bit wasn't sent.
        func expand(_ x: UnsafeBufferPointer<Float>) -> [Float] {
            var out = [Float](repeating: 0, count: 4 * (bits + 6))
            var i = 0, o = 0
            func apply(_ keep: [Bool]) { for k in keep { if k { out[o] = x[i]; i += 1 }; o += 1 } }
            for p in parts { for _ in 0..<(4 * p.blocks) { apply(DAB.punctures[p.index]) } }
            apply(DAB.tailPuncture)
            return out
        }
        /// The bits sent of the mother code, for making a signal.
        func puncture(_ mother: [UInt8]) -> [UInt8] {
            var out: [UInt8] = [], o = 0
            func apply(_ keep: [Bool]) { for k in keep { if k { out.append(mother[o]) }; o += 1 } }
            for p in parts { for _ in 0..<(4 * p.blocks) { apply(DAB.punctures[p.index]) } }
            apply(DAB.tailPuncture)
            return out
        }
    }

    /// The four bits the coder sends for each of the 128 states of its register, the newest bit on top: x0 first.
    static let mother: [UInt8] = (0..<128).map { r in
        [0o133, 0o171, 0o145, 0o133].reduce(UInt8(0)) { ($0 << 1) | UInt8((r & $1).nonzeroBitCount & 1) }
    }

    /// The convolutional code at a quarter of the rate, with six zeros that empty it at the end.
    static func encode(_ bits: [UInt8]) -> [UInt8] {
        var s = 0, out: [UInt8] = []
        out.reserveCapacity(4 * (bits.count + 6))
        for b in bits + [UInt8](repeating: 0, count: 6) {
            let r = Int(b & 1) << 6 | s, o = mother[r]
            out += [o >> 3 & 1, o >> 2 & 1, o >> 1 & 1, o & 1]
            s = r >> 1
        }
        return out
    }

    /// Finds the likeliest `count` bits behind four soft values a bit, positive for 0. The six of the tail follow them.
    static func viterbi(_ soft: [Float], count: Int) -> [UInt8] {
        let steps = count + 6
        guard soft.count >= 4 * steps else { return [] }
        var metric = [Float](repeating: -1e9, count: 64), next = metric
        metric[0] = 0
        var choices = [UInt64](repeating: 0, count: steps)
        // Each new state comes from two old ones; what the coder sent on each way.
        let from0 = (0..<64).map { Int(mother[($0 >> 5) << 6 | ($0 & 31) << 1]) }
        let from1 = (0..<64).map { Int(mother[($0 >> 5) << 6 | ($0 & 31) << 1 | 1]) }
        var branch = [Float](repeating: 0, count: 16)
        soft.withUnsafeBufferPointer { s in
            for i in 0..<steps {
                let a = s[4 * i], b = s[4 * i + 1], c = s[4 * i + 2], d = s[4 * i + 3]
                for o in 0..<16 { branch[o] = (o & 8 == 0 ? a : -a) + (o & 4 == 0 ? b : -b) + (o & 2 == 0 ? c : -c) + (o & 1 == 0 ? d : -d) }
                var chose: UInt64 = 0
                for n in 0..<64 {
                    let p = (n & 31) << 1
                    let m0 = metric[p] + branch[from0[n]], m1 = metric[p | 1] + branch[from1[n]]
                    if m1 > m0 { next[n] = m1; chose |= 1 << UInt64(n) } else { next[n] = m0 }
                }
                choices[i] = chose
                swap(&metric, &next)
                if i & 63 == 63 { let top = metric.max() ?? 0; for n in 0..<64 { metric[n] -= top } }
            }
        }
        var out = [UInt8](repeating: 0, count: steps), state = 0
        for i in stride(from: steps - 1, through: 0, by: -1) {
            out[i] = UInt8(state >> 5)
            state = (state & 31) << 1 | Int(choices[i] >> UInt64(state) & 1)
        }
        return Array(out[0..<count])
    }

    /// Energy dispersal: what is added to the bits so that long runs of the same don't make a tone.
    static let scramble: [UInt8] = {
        var r = 0x1FF
        return (0..<65_536).map { _ in let b = (r >> 8 ^ r >> 4) & 1; r = (r << 1 | b) & 0x1FF; return UInt8(b) }
    }()

    static func bytes(_ bits: ArraySlice<UInt8>) -> [UInt8] {
        stride(from: bits.startIndex, to: bits.endIndex - 7, by: 8).map { i in bits[i..<(i + 8)].reduce(UInt8(0)) { $0 << 1 | $1 } }
    }
    static func bits(_ bytes: [UInt8]) -> [UInt8] { bytes.flatMap { b in (0..<8).map { b >> (7 - $0) & 1 } } }

    /// The check of information blocks, labels and audio units: CCITT, starting from ones, sent inverted.
    static func crc(_ b: some Sequence<UInt8>) -> UInt16 {
        var c: UInt16 = 0xFFFF
        for x in b { c ^= UInt16(x) << 8; for _ in 0..<8 { c = c & 0x8000 != 0 ? c << 1 ^ 0x1021 : c << 1 } }
        return ~c
    }
    static func checks(_ b: ArraySlice<UInt8>) -> Bool {
        b.count > 2 && crc(b.dropLast(2)) == UInt16(b[b.endIndex - 2]) << 8 | UInt16(b[b.endIndex - 1])
    }

    /// The fire code that marks where a DAB+ superframe begins: over the nine bytes after it.
    static func fire(_ b: some Sequence<UInt8>) -> UInt16 {
        var c: UInt16 = 0
        for x in b { c ^= UInt16(x) << 8; for _ in 0..<8 { c = c & 0x8000 != 0 ? c << 1 ^ 0x782F : c << 1 } }
        return c
    }

    // MARK: Reed-Solomon (120, 110) of DAB+

    enum RS {
        static let roots = 10, length = 120
        static let (power, log): ([Int], [Int]) = {
            var p = [Int](repeating: 0, count: 512), l = [Int](repeating: 0, count: 256), x = 1
            for i in 0..<255 { p[i] = x; l[x] = i; x <<= 1; if x & 0x100 != 0 { x ^= 0x11D } }
            for i in 255..<512 { p[i] = p[i - 255] }
            return (p, l)
        }()
        static func mul(_ a: Int, _ b: Int) -> Int { a == 0 || b == 0 ? 0 : power[log[a] + log[b]] }
        static func div(_ a: Int, _ b: Int) -> Int { a == 0 ? 0 : power[log[a] + 255 - log[b]] }
        /// Π (x + αⁱ) for i from 0, highest power first.
        static let generator: [Int] = (0..<roots).reduce([1]) { g, i in
            var n = [Int](repeating: 0, count: g.count + 1)
            for (j, c) in g.enumerated() { n[j] ^= c; n[j + 1] ^= mul(c, power[i]) }
            return n
        }

        static func parity(_ data: [UInt8]) -> [UInt8] {
            var r = [Int](repeating: 0, count: roots)
            for d in data {
                let f = Int(d) ^ r[0]
                r.removeFirst(); r.append(0)
                if f != 0 { for j in 0..<roots { r[j] ^= mul(f, generator[j + 1]) } }
            }
            return r.map { UInt8($0) }
        }

        /// Mends up to five wrong bytes of a codeword of 120. The number mended, or nil if there were too many.
        static func repair(_ c: inout [UInt8]) -> Int? {
            let n = c.count
            let s = (0..<roots).map { j in c.reduce(0) { mul($0, power[j]) ^ Int($1) } }
            guard s.contains(where: { $0 != 0 }) else { return 0 }
            // Berlekamp–Massey: the polynomial whose roots say where the errors are, lowest power first.
            var lambda = [1], b = [1], l = 0, m = 1, last = 1
            for k in 0..<roots {
                var d = s[k]
                for i in stride(from: 1, through: l, by: 1) where i < lambda.count { d ^= mul(lambda[i], s[k - i]) }
                if d == 0 { m += 1; continue }
                let t = lambda, f = div(d, last)
                if lambda.count < b.count + m { lambda += [Int](repeating: 0, count: b.count + m - lambda.count) }
                for (i, x) in b.enumerated() { lambda[i + m] ^= mul(f, x) }
                if 2 * l <= k { l = k + 1 - l; b = t; last = d; m = 1 } else { m += 1 }
            }
            guard l <= roots / 2 else { return nil }
            func at(_ p: [Int], _ x: Int) -> Int { p.reversed().reduce(0) { mul($0, x) ^ $1 } }
            // Ω = S·Λ, below x^roots.
            var omega = [Int](repeating: 0, count: roots)
            for i in 0..<roots { for j in 0...i where j < lambda.count { omega[i] ^= mul(lambda[j], s[i - j]) } }
            let derivative = lambda.indices.map { $0 % 2 == 1 ? lambda[$0] : 0 }.dropFirst().map { $0 }
            var found = 0
            for i in 0..<n {
                let e = n - 1 - i, inverse = power[(255 - e) % 255]
                guard at(lambda, inverse) == 0 else { continue }
                let below = at(derivative, inverse)
                guard below != 0 else { return nil }
                c[i] ^= UInt8(mul(power[e], div(at(omega, inverse), below)))
                found += 1
            }
            return found == l ? found : nil
        }
    }

    // MARK: Text

    /// The complete EBU Latin set as DAB has it since 2015 (ETSI TS 101 756): mostly that of RDS, with a few letters
    /// where ASCII has signs. The letters below 0x20 are left out, and so are the codes for line breaks.
    private static let latinUpper = Array("áàéèíìóòúùÑÇŞß¡Ÿâäêëîïôöûüñçşğıÿ")
    private static let latinChanged: [UInt8: Character] = [0x24: "ł", 0x5C: "Ů", 0x5E: "Ł", 0x60: "Ą", 0x7B: "«", 0x7C: "ů", 0x7D: "»", 0x7E: "Ľ", 0x7F: "Ħ"]
    private static func latin(_ b: UInt8) -> Character? {
        if let c = latinChanged[b] { return c }
        if b >= 0x20, b < 0x80 { return Character(UnicodeScalar(b)) }
        if b >= 0x80, b < 0xA0 { return latinUpper[Int(b) - 0x80] }
        if b >= 0xA0 { return RDS.latin([b]).flatMap(\.first) }
        return b == 0x0A || b == 0x0B ? " " : nil
    }

    /// Labels and texts: EBU Latin (as RDS), UCS-2 or UTF-8.
    static func text(_ b: [UInt8], charset: Int) -> String? {
        let s: String
        switch charset {
        case 15: s = String(decoding: b, as: UTF8.self)
        case 6: s = String(decoding: stride(from: 0, to: b.count - 1, by: 2).map { UInt16(b[$0]) << 8 | UInt16(b[$0 + 1]) }, as: UTF16.self)
        case 4: s = String(b.map { Character(UnicodeScalar($0)) })
        default: s = String(b.compactMap(latin))
        }
        let t = String(s.map { $0.isNewline || $0.asciiValue.map { $0 < 0x20 } == true ? " " : $0 })
            .split(separator: " ").joined(separator: " ")
        return t.isEmpty ? nil : t
    }
}
