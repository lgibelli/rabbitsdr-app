import XCTest

/// What the tests of all modes for typing share: sound with noise, and a reader that hears it piece by piece.
class TypingCase: XCTestCase {
    let rate = 12_000.0, start = Date(timeIntervalSince1970: 1_780_000_000)

    /// Always the same noise, so that the tests always give the same result.
    struct Dice: RandomNumberGenerator {
        var state: UInt64 = 42
        mutating func next() -> UInt64 { state &+= 0x9E37_79B9_7F4A_7C15; var z = state; z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB; return z ^ z >> 31 }
        mutating func normal() -> Float { Float((-2 * log(Double.random(in: 1e-12..<1, using: &self))).squareRoot() * cos(Double.random(in: 0..<2 * .pi, using: &self))) }
    }
    func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * rate)) }
    /// Noise so strong that a signal with the power of `like` is so many dB above it in 2,500 Hz, as amateurs count.
    func noisy(_ x: [Float], _ snr: Double, like: [Float]) -> [Float] {
        let power = like.reduce(Float(0)) { $0 + $1 * $1 } / Float(like.count), sigma = (power / Float(pow(10, snr / 10)) * Float(rate) / 5_000).squareRoot()
        var dice = Dice()
        return x.map { $0 + sigma * dice.normal() }
    }
    func read(_ x: [Float], above: Double? = nil, live: ((String) -> Void)? = nil) -> [Message] {
        var got: [Message] = []; let lock = NSLock()
        let r = TypingReader(dial: 14_071_500, above: above) { if case .message(let m) = $0 { lock.withLock { got.append(m) } } }, n = 13_200
        for i in stride(from: 0, to: x.count, by: n) {
            r.hear(Array(x[i..<min(x.count, i + n)]), at: start.addingTimeInterval(Double(min(x.count, i + n)) / rate))
            r.wait(); if let live, let t = r.text { live(t) }
        }
        r.finish()
        return got.sorted { $0.time < $1.time }
    }
    /// A minute of a busy FT8 channel.
    var ft8: [Float] {
        var all = [Float](repeating: 0, count: Int(60 * FT8.rate))
        for slot in 0..<4 { for (i, hz) in stride(from: 350.0, to: 2_700, by: 170).enumerated() {
            let text = ["CQ Q1DEM JJ00", "Q1DEM Q3NOT JJ01", "Q3NOT Q1DEM -07", "Q1DEM Q3NOT R-12", "Q3NOT Q1DEM RR73"][(i + slot) % 5], from = Int((Double(slot) * 15 + 0.5) * FT8.rate)
            for (k, v) in FT8.sound(text, hz: hz + Double(slot * 11)).enumerated() where from + k < all.count { all[from + k] += v * Float(1 + i % 4) }
        } }
        return (0..<Int(59 * rate)).map { let t = Double($0) * FT8.rate / rate, i = Int(t), part = Float(t - Double(i)); return all[i] * (1 - part) + all[i + 1] * part }
    }
}
