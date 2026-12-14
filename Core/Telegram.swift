import Foundation

/// One message of a sensor as it was received, and what each of its bits says. Kept in memory only.
struct Telegram: Equatable {
    /// How a bit looks on the air. Frequencies in Hz, lengths in seconds.
    enum Code: Equatable {
        /// The frequency jumps at the beginning of every bit, and for a 0 once more in its middle.
        case jumps(apart: Double)
        /// All flashes are equal. The pause after one is the bit.
        case pauses(zero: Double, one: Double)
        case flashes(zero: Double, one: Double)
    }
    struct Part: Equatable {
        var name: String, bits: Range<Int>
        /// What it says in a word, if that can be said, and how it's worked out.
        var value: String, how: String
        /// Written as digits from 0 to F, one for every four bits.
        var isHex = false
    }
    var code: Code, bits: [UInt8], parts: [Part]
    /// Seconds from the beginning of `curve`: where the pattern before the message begins, and where each bit does. The
    /// last one is the end.
    var start: Double, edges: [Double]
    /// What was measured: 0 is dark or the lower frequency, 1 is bright or the higher one. `rate` values a second.
    var curve: [Float], rate: Double
    /// How often the message came in one transmission.
    var times = 1

    /// Parts that follow each other, each with the number of its bits.
    static func parts(_ p: [(name: String, count: Int, value: String, how: String)]) -> [Part] {
        var at = 0
        return p.map { x in defer { at += x.count }; return Part(name: x.name, bits: at..<at + x.count, value: x.value, how: x.how) }
    }

    // MARK: Reading it

    func number(_ p: Part) -> Int { bits[p.bits].reduce(0) { $0 << 1 | Int($1) } }
    /// The digits from 0 to F of a part, each with the bits it stands for.
    func digits(_ p: Part) -> [(digit: String, bits: Range<Int>)] {
        stride(from: p.bits.lowerBound, to: p.bits.upperBound - 3, by: 4).map { (String(bits[$0..<$0 + 4].reduce(0) { $0 << 1 | Int($1) }, radix: 16).uppercased(), $0..<$0 + 4) }
    }
    func height(at t: Double) -> Float {
        let x = t * rate - 0.5, i = Int(x.rounded(.down))
        guard i >= 0, i + 1 < curve.count else { return curve.indices.contains(i) ? curve[i] : curve.indices.contains(i + 1) ? curve[i + 1] : 0 }
        return curve[i] + (curve[i + 1] - curve[i]) * Float(x - Double(i))
    }
    /// The bit that is sent at a moment.
    func bit(at t: Double) -> Int? { t < edges[0] || t >= edges.last! ? nil : edges.lastIndex { $0 <= t } }

    /// Lines of about the same length, broken only between parts. `longest` is how many seconds fit into one.
    func lines(longest: Double) -> [Range<Int>] {
        func fill(_ most: Double) -> [Range<Int>] {
            var out: [Range<Int>] = []
            for p in parts {
                let from = out.last.map { $0.lowerBound == 0 ? start : edges[$0.lowerBound] } ?? start
                if let l = out.last, edges[p.bits.upperBound] - from <= most { out[out.count - 1] = l.lowerBound..<p.bits.upperBound } else { out.append(p.bits) }
            }
            return out
        }
        let least = fill(longest).count
        return (1...60).lazy.map { fill(longest * Double($0) / 60) }.first { $0.count <= least } ?? fill(longest)
    }

    // MARK: Explaining it

    private static func milliseconds(_ s: Double) -> String { (s * 1_000).formatted(.number.precision(.fractionLength(0...2))) + " ms" }
    var explanation: String {
        let how = switch code {
        case .jumps(let apart): "The transmitter jumps between two frequencies, about \(Int((apart / 1_000).rounded())) kHz apart. Each bit lasts \(Self.milliseconds((edges.last! - edges[0]) / Double(bits.count))) and begins with a jump. If the frequency jumps again in the middle of the bit, it’s a 0. If it stays, it’s a 1."
        case .pauses(let zero, let one): "The transmitter flashes like a torch, and all flashes are equally long. The pause after each flash is the bit: about \(Self.milliseconds(zero)) is a 0, \(Self.milliseconds(one)) is a 1."
        case .flashes(let zero, let one): "The transmitter flashes like a torch. The length of each flash is the bit: about \(Self.milliseconds(zero)) is a 0, \(Self.milliseconds(one)) is a 1."
        }
        return times > 1 ? how + " The same message came \(times) times in a row. This is one of them." : how
    }
    /// What comes before the first bit, if anything was received of it.
    var opening: String? {
        guard start < edges[0] else { return nil }
        return switch code {
        case .jumps: "Always the same pattern. It ends with four steps on one frequency, which never happens within a message, so the receiver knows where the first bit begins."
        case .pauses: "A much longer pause tells the receiver that a message begins."
        case .flashes: "A few longer flashes tell the receiver that a message begins."
        }
    }

    // MARK: Hearing it

    /// How much longer it has to last so that every bit can be followed by ear.
    var slowness: Double { [20.0, 50, 100, 200, 500, 1_000].first { (edges.last! - start) * $0 >= 5 } ?? 1_000 }

    /// The message that many times slower. The pitch follows the frequency as it was measured, or the loudness the strength.
    func slowly(_ rate: Double = 24_000) -> [Float] {
        let n = Int((edges.last! - start) * slowness * rate)
        var phase = 0.0
        return (0..<n).map { i in
            let h = Double(max(-0.3, min(1.3, height(at: start + Double(i) / rate / slowness)))), edge = min(1, Double(i) / 240, Double(n - i) / 240)
            if case .jumps = code { phase += (500 + 400 * h) / rate; return Float(0.4 * edge * sin(2 * .pi * phase)) }
            phase += 700 / rate
            return Float(0.4 * edge * max(0, h) * sin(2 * .pi * phase))
        }
    }
    /// The whole transmission the way a radio would sound: the strength, or the frequency, becomes the sound itself.
    func really(_ rate: Double = 24_000) -> [Float] {
        let step = self.rate / rate, n = Int(Double(curve.count) / step)
        var last: Float = 0, y: Float = 0
        let x = (0..<n).map { i -> Float in
            let from = Int(Double(i) * step), to = max(from + 1, min(curve.count, Int(Double(i + 1) * step)))
            let h = max(-0.3, min(1.3, curve[from..<to].reduce(0, +) / Float(to - from)))
            y = 0.98 * (y + h - last); last = h            // only changes are heard
            return 0.5 * y
        }
        return x + [Float](repeating: 0, count: Int(rate / 4))
    }
}
