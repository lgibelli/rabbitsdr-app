import Accelerate
import Foundation

/// What a sensor inside a car's tyre says.
struct Tyre: Equatable {
    var make: String
    var id: String
    /// Above the air around it, bar. That is what a pump shows.
    var pressure: Double
    var temperature: Double?
}

/// The wheels that belong together. The sensors of a car usually come from one batch, so their numbers begin the same.
struct Car: Identifiable {
    struct Wheel: Identifiable { var id: String, tyre: Tyre, snr: Float, lastSeen: Date, telegram: Telegram? }
    let id: String
    var wheels: [Wheel]
    var lastSeen: Date { wheels.map(\.lastSeen).max() ?? .distantPast }
    var snr: Float { wheels.map(\.snr).max() ?? 0 }
    /// How much lower the softest tyre is than the hardest, if that is more than front and rear usually differ.
    var gap: Double? {
        let p = wheels.map(\.tyre.pressure)
        guard let low = p.min(), let high = p.max(), high - low >= 0.4 else { return nil }
        return high - low
    }

    /// Adds what was heard. Other people's cars are nobody's business, so whatever is an hour old is forgotten.
    static func add(_ h: TyreCatcher.Heard, to cars: inout [Car]) {
        let wheel = Wheel(id: h.tyre.id, tyre: h.tyre, snr: h.snr, lastSeen: h.time, telegram: h.telegram), id = h.tyre.make + h.tyre.id.prefix(4)
        if let c = cars.firstIndex(where: { $0.id == id }) {
            if let w = cars[c].wheels.firstIndex(where: { $0.id == wheel.id }) { cars[c].wheels[w] = wheel } else { cars[c].wheels.append(wheel); cars[c].wheels.sort { $0.id < $1.id } }
        } else { cars.append(Car(id: id, wheels: [wheel])) }
        forget(&cars, now: h.time)
    }
    /// Has to be called from time to time as well, because on a quiet night nothing new is heard.
    static func forget(_ cars: inout [Car], now: Date = Date()) {
        for c in cars.indices { cars[c].wheels.removeAll { now.timeIntervalSince($0.lastSeen) > 3_600 } }
        cars.removeAll(where: \.wheels.isEmpty)
    }
}

/// Finds the tyre pressure sensors of cars near 433.92 MHz. Unlike thermometers they never pause within a message:
/// they switch between two frequencies some 40 to 80 kHz apart, 20,000 times a second, for a hundredth of a second.
final class TyreCatcher {
    struct Heard { var tyre: Tyre, time: Date, snr: Float, telegram: Telegram? = nil }

    static let rate = 256_000.0
    private static let step = 64                                   // a quarter of a millisecond
    private var kept = IQ(), noise: Float = 0, began: Int?, quiet = 0
    private static let shortest = Int(0.005 * rate), longest = Int(0.05 * rate), margin = Int(0.001 * rate)

    /// Takes samples at 256 kHz with 433.92 MHz in the middle.
    func process(_ x: IQ, at time: Date = Date()) -> [Heard] {
        var out: [Heard] = []
        let first = kept.count / Self.step
        kept.re += x.re; kept.im += x.im
        let steps = kept.count / Self.step
        guard steps > first else { return [] }
        var power = [Float](repeating: 0, count: steps - first)
        for k in first..<steps {
            let r = k * Self.step..<(k + 1) * Self.step
            power[k - first] = (vDSP.sumOfSquares(kept.re[r]) + vDSP.sumOfSquares(kept.im[r])) / Float(Self.step)
        }
        let low = power.sorted()[power.count * 3 / 10]
        noise = noise == 0 || low < noise ? low : noise * 0.98 + min(low, noise * 2) * 0.02
        for k in first..<steps {
            let here = k * Self.step
            if power[k - first] > noise * 2 { if began == nil { began = here }; quiet = 0 } else if let b = began {
                quiet += 1
                guard quiet >= 4 else { continue }
                let end = here - 3 * Self.step
                if (Self.shortest...Self.longest).contains(end - b) {
                    let from = max(0, b - Self.margin), to = min(kept.count, end + Self.margin)
                    let piece = IQ(re: Array(kept.re[from..<to]), im: Array(kept.im[from..<to]))
                    let strength = (vDSP.sumOfSquares(kept.re[b..<end]) + vDSP.sumOfSquares(kept.im[b..<end])) / Float(end - b)
                    let snr = dB(max(0.1, strength / noise - 1))
                    if let f = Self.find(piece) { out.append(Heard(tyre: f.tyre, time: time, snr: snr, telegram: f.telegram)) }
                }
                began = nil; quiet = 0
            }
        }
        // Only what may still belong to a message is kept.
        if let b = began, kept.count - b > Self.longest { began = nil }
        let keep = max(kept.count - (began ?? kept.count), 0) + Self.margin
        if keep < kept.count {
            let drop = (kept.count - keep) / Self.step * Self.step
            kept.re.removeFirst(drop); kept.im.removeFirst(drop)
            if let b = began { began = b - drop }
        }
        return out
    }

    /// The message in a transmission, if it is one.
    static func read(_ z: IQ) -> Tyre? { find(z)?.tyre }
    static func find(_ z: IQ) -> (tyre: Tyre, telegram: Telegram)? {
        guard let (low, high) = tones(z) else { return nil }
        let v = lean(z, low, high)
        // With hundreds of places to begin, a wrong one passes the checksum now and then, so the first that does
        // isn't good enough. The right one fits the signal best.
        var best: (tyre: Tyre, fit: Float, bits: [UInt8], start: Double, length: Double, format: Format)?
        for format in formats {
            // Cheap clocks are off by a percent or two.
            for length in stride(from: format.symbol * 0.985, through: format.symbol * 1.016, by: 0.04) {
                for start in starts(v, format, length) {
                    if let (bits, fit) = follow(v, start, length, format.bits), fit > best?.fit ?? 0, let t = format.read(bytes(bits)) { best = (t, fit, bits, start, length, format) }
                }
            }
        }
        guard let best else { return nil }
        // Only the message itself and a little around it.
        let lead = Double(best.format.lead.count) * best.length, from = max(0, Int(best.start - lead - 4 * best.length)), to = min(v.count, Int(best.start + (Double(2 * best.format.bits) + 4) * best.length))
        let usual = v[Int(best.start)..<to].map(abs).sorted()[(to - Int(best.start)) / 2], begin = best.start - Double(from)
        return (best.tyre, Telegram(code: .jumps(apart: high - low), bits: best.bits, parts: best.format.parts(bytes(best.bits)), start: (begin - lead) / rate,
                                    edges: (0...best.format.bits).map { (begin + Double(2 * $0) * best.length) / rate }, curve: v[from..<to].map { (1 + $0 / usual) / 2 }, rate: rate))
    }

    /// The two frequencies, from how fast the phase turns.
    private static func tones(_ z: IQ) -> (Double, Double)? {
        let n = z.count
        guard n > 1_000 else { return nil }
        // A spectrum of the whole transmission has a peak at each of them.
        let size = 1_024
        var sum = [Float](repeating: 0, count: size)
        let fft = Spectrum(size)
        for at in stride(from: 0, through: n - size, by: size / 2) {
            sum = vDSP.add(sum, fft.power(IQ(re: Array(z.re[at..<at + size]), im: Array(z.im[at..<at + size]))))
        }
        let smooth = sum.indices.map { i in sum[max(0, i - 12)...min(size - 1, i + 12)].reduce(0, +) }
        let bin = rate / Double(size)
        guard let a = smooth.indices.max(by: { smooth[$0] < smooth[$1] }) else { return nil }
        let far = smooth.indices.filter { (25_000.0...110_000).contains(abs(Double($0 - a)) * bin) }
        guard let b = far.max(by: { smooth[$0] < smooth[$1] }), smooth[b] > smooth[a] * 0.12 else { return nil }
        let f = [a, b].map { Double($0 - size / 2) * bin }.sorted()
        return (f[0], f[1])
    }

    /// For each sample how much more there is of the higher tone than of the lower one, around it.
    private static func lean(_ z: IQ, _ low: Double, _ high: Double) -> [Float] {
        func strength(_ hz: Double) -> [Float] {
            let m = Mixer(shift: hz, rate: rate)(z), w = 11
            // The sum over most of one symbol is the filter that suits it best.
            func sums(_ v: [Float]) -> [Float] {
                var out = [Float](repeating: 0, count: v.count), s: Float = 0
                for i in v.indices { s += v[i]; if i >= w { s -= v[i - w] }; if i >= w / 2 { out[i - w / 2] = s } }
                return out
            }
            return vDSP.hypot(sums(m.re), sums(m.im))
        }
        return vDSP.subtract(strength(high), strength(low))
    }

    /// Where the symbols before every message fit well enough for a message to begin, best first.
    private static func starts(_ v: [Float], _ format: Format, _ length: Double) -> [Double] {
        let lead = format.lead, first = Int(Double(lead.count) * length) + 1, last = v.count - Int(Double(2 * format.bits) * length) - 1
        guard last > first else { return [] }
        var fits: [(Double, Float)] = []
        for p in first..<last {
            var sum: Float = 0, all: Float = 0, wrong = 0
            for k in lead.indices {
                let x = v[Int(Double(p) + (Double(k - lead.count) + 0.5) * length)]
                sum += lead[k] ? x : -x; all += abs(x)
                if (x > 0) != lead[k] { wrong += 1 }
            }
            if wrong <= 3, sum > 0.5 * all { fits.append((Double(p), sum)) }
        }
        return fits.sorted { $0.1 > $1.1 }.prefix(24).map(\.0)
    }

    /// Differential Manchester code: every bit begins with a change, and a zero has another one in its middle.
    /// Knowing that, the most likely bits can be found even where some symbols are lost in noise.
    /// Also says how well they fit, at most 1.
    static func follow(_ v: [Float], _ start: Double, _ length: Double, _ count: Int) -> (bits: [UInt8], fit: Float)? {
        func at(_ k: Int) -> Float { v[Int(start + (Double(k) + 0.5) * length)] }
        // How well it fits if the last symbol so far was low, or high, and the bits that led there.
        var score: [Float] = [0, 0], paths: [[UInt8]] = [[], []], all: Float = 0
        for k in 0..<count {
            let a = at(2 * k), b = at(2 * k + 1)
            all += abs(a) + abs(b)
            var next: [Float] = [0, 0], from = [(0, UInt8(0)), (0, UInt8(0))]
            for end in 0...1 {
                let sign: Float = end == 1 ? 1 : -1
                // A one stays at its level, after a change from the other. A zero comes from the same level and goes back to it.
                let one = score[1 - end] + sign * (a + b), zero = score[end] + sign * (b - a)
                next[end] = max(one, zero); from[end] = one > zero ? (1 - end, 1) : (end, 0)
            }
            paths = from.map { paths[$0.0] + [$0.1] }
            score = next
        }
        let best = score[1] > score[0] ? 1 : 0
        return score[best] > 0.8 * all ? (paths[best], score[best] / all) : nil
    }

    static func bytes(_ b: [UInt8]) -> [UInt8] { stride(from: 0, to: b.count - 7, by: 8).map { b[$0..<$0 + 8].reduce(0) { $0 << 1 | $1 } } }
    static func crc(_ b: some Sequence<UInt8>, start: UInt8) -> UInt8 {
        b.reduce(start) { c, x in (0..<8).reduce(c ^ x) { v, _ in v & 0x80 != 0 ? v << 1 ^ 0x07 : v << 1 } }
    }

    // MARK: Formats

    struct Format {
        /// Samples a symbol lasts, the symbols before every message, and the bits in it.
        var symbol: Double, lead: [Bool], bits: Int
        var read: ([UInt8]) -> Tyre?, parts: ([UInt8]) -> [Telegram.Part]
    }
    static let formats = [Format(symbol: 12.8, lead: "010101001111".map { $0 == "1" }, bits: 72, read: toyota, parts: toyotaParts)]

    /// Toyota, and other makes with the same sensors: the number, the pressure in quarters of a psi from -7 on, the
    /// temperature from -40 °C on, some flags, the pressure again upside down, and a checksum.
    static func toyota(_ b: [UInt8]) -> Tyre? {
        guard crc(b[0..<8], start: 0x80) == b[8] else { return nil }
        let pressure = b[4] << 1 | b[5] >> 7, heat = b[5] << 1 | b[6] >> 7
        guard pressure == ~b[7], pressure >= 28, heat < 160 else { return nil }
        return Tyre(make: "Toyota type", id: b[0..<4].map { String(format: "%02x", $0) }.joined(), pressure: (Double(pressure) / 4 - 7) * 0.0689476, temperature: Double(heat) - 40)
    }

    private static func toyotaParts(_ b: [UInt8]) -> [Telegram.Part] {
        let pressure = Int(b[4] << 1 | b[5] >> 7), heat = Int(b[5] << 1 | b[6] >> 7), psi = Double(pressure) / 4 - 7
        func text(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...2))) }
        let digit = { (v: UInt8) in String(v, radix: 16).uppercased() }, four = { (v: UInt8) in String(repeating: "0", count: 4 - String(v, radix: 2).count) + String(v, radix: 2) }
        var p = Telegram.parts([
            ("Number", 32, "", "The sensor’s own, for life. Every four bits make one digit from 0 to F: \(four(b[0] >> 4)) is \(digit(b[0] >> 4)), \(four(b[0] & 15)) is \(digit(b[0] & 15))."),
            ("Flag", 1, "", "The app doesn’t know what it means"),
            ("Pressure", 8, "\((psi * 0.0689476).formatted(.number.precision(.fractionLength(2)))) bar", "\(pressure) ÷ 4 − 7 = \(text(psi)) psi, which is \((psi * 0.0689476).formatted(.number.precision(.fractionLength(2)))) bar"),
            ("Temperature", 8, "\(heat - 40) °C", "\(heat) − 40 = \(heat - 40) °C. The sensor adds the 40, because this number can’t be negative."),
            ("Flags", 7, "", "The app doesn’t know what they mean"),
            ("Pressure again", 8, "", "The same with every 0 and 1 exchanged, to make sure"),
            ("Checksum", 8, "", "Calculated from all the bits before it. It fits, so every bit was received correctly.")])
        p[0].isHex = true
        return p
    }

    /// A transmission, for the demo and the tests.
    static func send(id: UInt32, pressure: Double, temperature: Double, shift: Double = 0, at rate: Double = rate) -> IQ {
        let p = UInt8((pressure / 0.0689476 + 7) * 4), t = UInt8(temperature + 40)
        var b = [UInt8(id >> 24), UInt8(id >> 16 & 255), UInt8(id >> 8 & 255), UInt8(id & 255), p >> 1 | 0x80, p << 7 | t >> 1, t << 7, ~p]
        b.append(crc(b, start: 0x80))
        var symbols = formats[0].lead
        for x in b { for k in (0..<8).reversed() { symbols.append(!symbols.last!); symbols.append(x >> k & 1 == 1 ? symbols.last! : !symbols.last!) } }
        var out = IQ(), phase = 0.0
        let length = formats[0].symbol * rate / Self.rate
        for i in 0..<Int(Double(symbols.count) * length) {
            phase += 2 * .pi * (shift + (symbols[Int(Double(i) / length)] ? 8_000 : -38_000)) / rate
            out.re.append(Float(cos(phase))); out.im.append(Float(sin(phase)))
        }
        return out
    }
}
