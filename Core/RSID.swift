import Accelerate
import Foundation

/// RSID, the signature tune that some programs send before a text: 15 tones in 1.4 seconds that say which mode comes next, and where.
/// Written after the paper of Patrick Lindecker, F6CTE, who invented it ("Technical aspects of RS ID and Call ID", 2010). It doesn't say
/// how a number becomes tones, so that was worked out from broadcasts of VOA Radiogram and Shortwave Radiogram.
enum RSID {
    static let baud = 11_025.0 / 1_024, length = 15

    // MARK: From numbers to tones

    /// Arithmetic with the numbers 0 to 15, in which every one but 0 is a power of 2.
    private static let powers: [Int] = (1..<15).reduce(into: [1]) { all, _ in let x = all.last! << 1; all.append(x & 16 == 0 ? x : x ^ 0b11001) }
    private static func times(_ a: Int, _ b: Int) -> Int { a == 0 || b == 0 ? 0 : powers[(powers.firstIndex(of: a)! + powers.firstIndex(of: b)!) % 15] }
    /// The Reed-Solomon code: whatever is multiplied by this differs from everything else in at least 13 of the 15 tones.
    private static let generator: [Int] = (3...14).reduce([8]) { g, k in
        (0...g.count).map { ($0 < g.count ? g[$0] : 0) ^ ($0 > 0 ? times(g[$0 - 1], powers[k]) : 0) }
    }
    static func tones(_ number: Int) -> [Int] {
        var out = [Int](repeating: 0, count: length)
        for (i, digit) in [number >> 8 & 15, number >> 4 & 15, number & 15].enumerated() { for (j, g) in generator.enumerated() { out[i + j] ^= times(digit, g) } }
        return out
    }

    /// The list in the paper.
    static let names: [Int: String] = {
        var all = [1: "BPSK31", 2: "BPSK63", 3: "QPSK63", 4: "BPSK125", 5: "QPSK125", 7: "PSKFEC31", 8: "PSK10", 19: "PSKAM10", 20: "PSKAM31", 21: "PSKAM50", 22: "PSK63F", 23: "PSK220F", 24: "Chip 64", 25: "Chip 128", 26: "Morse code",
                   34: "Pactor 1", 35: "Packet 300", 36: "Packet 1200", 37: "ASCII 7", 38: "ASCII 8", 39: "RTTY 45", 40: "RTTY 50", 41: "RTTY 75", 42: "AMTOR", 43: "Throb 1", 44: "Throb 2", 45: "Throb 4", 46: "ThrobX 1", 47: "ThrobX 2",
                   56: "Voice", 57: "MFSK16", 60: "MFSK8", 76: "PAX", 77: "PAX2", 78: "DominoF", 79: "Fax", 81: "SSTV", 104: "Feld Hell", 105: "PSK Hell", 106: "Hell 80", 107: "FM Hell 105", 108: "FM Hell 245", 110: "QPSK31", 113: "Packet 110",
                   114: "ALE 141A", 123: "DTMF", 125: "ALE400", 126: "BPSK250", 127: "QPSK250", 131: "FDMDV", 132: "JT65-A", 134: "JT65-B", 135: "JT65-C", 136: "THOR 4", 137: "THOR 8", 138: "THOR 16", 139: "THOR 5", 143: "THOR 11", 145: "THOR 22",
                   146: "ThrobX 4", 147: "MFSK32", 148: "MFSK11", 152: "MFSK22", 153: "Call ID", 155: "Packet PSK1200", 156: "Packet PSK250", 159: "Packet PSK63", 172: "110A", 173: "BPSK500", 183: "PSK125R", 186: "PSK250R", 187: "PSK500R", 189: "Packet PSK31"]
        for (i, n) in [9, 10, 11, 12, 13, 14, 15, 17, 18].enumerated() { all[n] = "MT63-\(500 << (i / 3))" + ["L", "S", "VS"][i % 3] }
        for (i, n) in [27, 28, 29, 30, 31, 33].enumerated() { all[n] = "Coherent Morse \(12 << (i % 3))" + (i < 3 ? "" : " FSK") }
        for (i, n) in [84, 85, 86, 87, 88, 90, 92, 93, 97, 98, 99, 101].enumerated() { all[n] = "DominoEX \([4, 5, 8, 11, 16, 22][i % 6])" + (i < 6 ? "" : " FEC") }
        for (n, f) in olivia { all[n] = "Olivia \(f.tones)/\(f.width)" }
        for (n, tones, width) in [(49, 8, 250), (50, 16, 500), (51, 32, 1_000), (52, 8, 500), (53, 16, 1_000), (54, 4, 500), (55, 4, 250), (117, 8, 1_000), (169, 8, 125), (191, 64, 2_000), (193, 64, 1_000), (194, 64, 500), (201, 32, 2_000), (204, 4, 125), (247, 8, 2_000), (254, 4, 2_000), (255, 4, 1_000), (259, 16, 2_000)] { all[n] = "Contestia \(tones)/\(width)" }
        for (n, tones, width) in [(61, 8, 250), (62, 16, 500), (63, 32, 1_000), (65, 8, 500), (66, 16, 1_000), (67, 4, 500), (68, 4, 250), (119, 8, 1_000), (170, 8, 125)] { all[n] = "RTTYM \(tones)/\(width)" }
        return all
    }()
    static let olivia: [Int: (tones: Int, width: Int)] = [69: (8, 250), 70: (16, 500), 71: (32, 1_000), 72: (8, 500), 73: (16, 1_000), 74: (4, 500), 75: (4, 250), 116: (8, 1_000), 163: (8, 125), 203: (4, 125),
                                                          211: (64, 2_000), 214: (8, 2_000), 221: (32, 2_000), 229: (4, 1_000), 234: (16, 2_000), 238: (4, 2_000)]
    /// Newer than the paper: another number from a second list follows. What that list says isn't published, only that it isn't the first one.
    static let more: Set<Int> = [6, 263]

    // MARK: Listening

    /// `hz` is the middle of what comes next, right to 2 Hz or so, and `end` is when the tones stopped, in seconds of sound.
    struct Found: Equatable { let number: Int, hz: Double, end: Double, share: Float }

    /// Hears every RSID between two frequencies, down to about 15 dB below the noise in 2,500 Hz.
    final class Listener {
        private static let numbers = (Array(names.keys) + more).sorted(), codes = numbers.map(tones)
        private static let full = 4_096, parts = 4, slots = (length - 1) * parts + 1
        /// Any three tones belong to one code only. If no more than four of the 15 are wrong, one of these five threes is right.
        private static let threes: [[Int]] = (0..<5).map { t in
            var table = [Int](repeating: -1, count: 4_096)
            for (c, code) in codes.enumerated() { table[code[t] << 8 | code[t + 5] << 4 | code[t + 10]] = c }
            return table
        }
        private let rate: Double, size: Int, step: Double, low: Int, wide: Int, places: [Int]
        private let dft = try! vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        private let none = [Float](repeating: 0, count: full)
        private var left: [Float] = [], taken = 0, count = 0
        /// For the last moments, how much of the strength in 16 tones each of them has, by the place of the lowest, then how much the strongest has, and which it is.
        private var shares: [Float], tops: [Float], strongest: [UInt8]
        private var best: (found: Found, at: Int)?, escaped = -10.0

        init(rate: Double, in range: ClosedRange<Double> = 200...2_800) {
            self.rate = rate; size = Int(rate / baud); step = rate / baud / Double(Self.parts)
            let bin = rate / Double(Self.full)
            places = (0..<16).map { Int((Double($0) * baud / bin).rounded()) }
            low = Int((range.lowerBound - 7.5 * baud) / bin); wide = Int((range.upperBound - range.lowerBound) / bin)
            shares = [Float](repeating: 0, count: Self.slots * 16 * wide); tops = [Float](repeating: 0, count: Self.slots * wide); strongest = [UInt8](repeating: 0, count: Self.slots * wide)
        }

        func process(_ sound: [Float]) -> [Found] {
            left += sound
            var out: [Found] = []
            while true {
                let at = Int((Double(count) * step).rounded()) - taken
                guard at + size <= left.count else { let n = min(at, left.count); left.removeFirst(n); taken += n; return out }
                look(left[at..<(at + size)]); count += 1
                if let f = search() { out.append(f) }
            }
        }

        private func look(_ x: ArraySlice<Float>) {
            let (r, i) = dft.transform(real: Array(x) + none[size...], imaginary: none), span = low..<(low + wide + places[15])
            let power = vDSP.add(vDSP.square(r[span]), vDSP.square(i[span])), slot = count % Self.slots
            var all = [Float](repeating: 1e-20, count: wide), top = [Float](repeating: 0, count: wide)
            for p in places { let row = Array(power[p..<(p + wide)]); vDSP.add(all, row, result: &all); vDSP.maximum(top, row, result: &top) }
            for (q, p) in places.enumerated() {
                let row = Array(power[p..<(p + wide)])
                for k in 0..<wide where row[k] == top[k] { strongest[slot * wide + k] = UInt8(q) }
                let at = (slot * 16 + q) * wide
                vDSP.divide(row, all, result: &shares[at..<(at + wide)])
            }
            vDSP.divide(top, all, result: &tops[(slot * wide)..<((slot + 1) * wide)])
        }

        private func search() -> Found? {
            guard count >= Self.slots else { return nil }
            let slots = (0..<length).map { (count - Self.slots + $0 * Self.parts) % Self.slots }
            var top = [Float](repeating: 0, count: wide), heard = [Int](repeating: 0, count: length)
            for s in slots { vDSP.add(top, tops[(s * wide)..<((s + 1) * wide)], result: &top) }
            vDSP.divide(top, Float(length), result: &top)
            for k in 0..<wide where top[k] > 0.27 {
                for s in 0..<length { heard[s] = Int(strongest[slots[s] * wide + k]) }
                for t in 0..<5 {
                    let c = Self.threes[t][heard[t] << 8 | heard[t + 5] << 4 | heard[t + 10]]
                    guard c >= 0 else { continue }
                    var share: Float = 0, right = 0
                    for s in 0..<length { let q = Self.codes[c][s]; share += shares[(slots[s] * 16 + q) * wide + k]; if q == heard[s] { right += 1 } }
                    share /= Float(length)
                    // Noise almost never gets this far. Music, voices and other signals with several tones do, but their strongest tones are seldom the right ones.
                    guard share > 0.27, share > 0.8 * top[k], right >= 11, share > best?.found.share ?? 0 else { continue }
                    let hz = Double(low + k) * rate / Double(Self.full) + 7.5 * baud
                    best = (Found(number: Self.numbers[c], hz: hz, end: (Double(count - 1) * step + Double(size)) / rate, share: share), count)
                }
            }
            // Half of one can look like another one, so the best of all that overlap counts.
            guard let b = best, count - b.at >= length * Self.parts else { return nil }
            best = nil
            if more.contains(b.found.number) { escaped = b.found.end; return nil }
            return b.found.end - escaped < 4 ? nil : b.found
        }
    }

    /// For the demo and the tests.
    static func sound(_ number: Int, hz: Double, rate: Double) -> [Float] {
        let code = tones(number); var phase = 0.0
        return (0..<Int(Double(length) / baud * rate)).map { i in phase += 2 * .pi * (hz + (Double(code[min(length - 1, Int(Double(i) / rate * baud))]) - 7.5) * baud) / rate; return Float(sin(phase)) }
    }
}
