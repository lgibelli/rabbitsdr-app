import Accelerate
import Foundation

/// What an aircraft navigation transmitter between 108 and 118 MHz tells a receiver about where it is.
enum Guidance: Equatable, Codable {
    /// VOR: magnetic bearing from the beacon to the receiver, in degrees, and how far single readings scatter.
    case bearing(Double, spread: Double, turn: Turn)
    /// Landing beam: how much stronger one side's tone is. −1 is fully left of the runway line as a landing pilot sees it, +1 fully right.
    /// `tones` are the strengths of the one for left (90 Hz) and the one for right (150 Hz), as parts of the carrier.
    case landing(Double, tones: SIMD2<Double>)

    /// Both signals of a VOR as they were received, during one turn of the beam. It begins when the beam points north. From −1 to 1.
    struct Turn: Equatable, Codable { var north: [Float] = [], direction: [Float] = [] }
}

/// The turning beam of a VOR, slowed down so that the eye can follow. Everything that shows it takes the place from here, so it moves together.
enum Beam {
    /// How long a turn takes on the screen. In reality it's a thirtieth of a second.
    static let turn = 6.0

    /// Where the beam points, in degrees from north.
    static func points(at time: Double) -> Double {
        let part = (time / turn).truncatingRemainder(dividingBy: 1)
        return (part < 0 ? part + 1 : part) * 360
    }

    /// How far the beacon is heard in a direction, from 0 to 1. The shape is the sum of a circle, the carrier, and the two lobes
    /// of the turning antenna, one of which adds to it while the other takes away. `depth` is larger than the 30 % of a real beacon, or nobody would see it.
    static func strength(towards degrees: Double, beam: Double, depth: Double = 0.45) -> Double {
        (1 + depth * cos((degrees - beam) * .pi / 180)) / (1 + depth)
    }

    /// The flash of the north signal, which goes out in all directions as the beam passes north: how far it has come, from 0 to 1, or nothing in between.
    static func flash(beam: Double) -> Double? { beam < 100 ? beam / 100 : nil }
}

/// Compares the tones these transmitters send. They differ by direction, which is the whole idea.
final class Navigation: Decoder {
    private let emit: (Decoded) -> Void
    private let mixer = Mixer(shift: 9_960, rate: Rate.audio)
    private static let taps = 193
    private let filters = (FIR(lowpass(cutoff: 900, rate: Rate.audio, taps: taps)), FIR(lowpass(cutoff: 900, rate: Rate.audio, taps: taps)))
    private var strength: [Float] = []
    private var last: (Float, Float) = (1, 0)
    private var bearings: [(Double, Double)] = [], sides: [Double] = [], turn = Guidance.Turn()

    init(emit: @escaping (Decoded) -> Void) { self.emit = emit }

    func process(_ d: Demodulator, at time: Date) { if let g = feed(d.envelope) { emit(.guidance(g)) } }

    /// `x` is the strength of the received carrier at 48 kHz. Answers once a second.
    func feed(_ x: [Float]) -> Guidance? {
        strength += x
        let n = Int(Rate.audio)
        guard strength.count >= n else { return nil }
        let e = Array(strength.prefix(n)); strength.removeFirst(n)
        let mean = vDSP.mean(e)
        guard mean > 0 else { return nil }

        func tone(_ v: [Float], _ hz: Double) -> (re: Double, im: Double) {
            var re = 0.0, im = 0.0
            for (i, s) in v.enumerated() { let a = 2 * .pi * hz * Double(i) / Rate.audio; re += Double(s) * cos(a); im -= Double(s) * sin(a) }
            return (2 * re / Double(n), 2 * im / Double(n))
        }
        func depth(_ t: (re: Double, im: Double)) -> Double { (t.re * t.re + t.im * t.im).squareRoot() / Double(mean) }

        // The reference: a tone at 9960 Hz whose pitch swings 30 times a second, the same in every direction.
        let z = mixer(IQ(re: e, im: [Float](repeating: 0, count: n))), re = filters.0(z.re), im = filters.1(z.im)
        var pitch = [Float](repeating: 0, count: n), power: Float = 0
        for i in 0..<n {
            pitch[i] = atan2(im[i] * last.0 - re[i] * last.1, re[i] * last.0 + im[i] * last.1) * Float(Rate.audio / (2 * .pi))
            last = (re[i], im[i])
            power += re[i] * re[i] + im[i] * im[i]
        }
        let carried = 2 * Double((power / Float(n)).squareRoot() / mean)
        // The other 30 Hz is in the strength itself, and lags the reference by the bearing.
        let variable = tone(e, 30), reference = tone(pitch, 30), swing = (reference.re * reference.re + reference.im * reference.im).squareRoot()
        if depth(variable) > 0.1, carried > 0.06, (200...700).contains(swing) {
            let late = 360 * 30 * Double(Self.taps - 1) / 2 / Rate.audio
            let angle = (atan2(reference.im, reference.re) - atan2(variable.im, variable.re)) * 180 / .pi + late
            bearings = (bearings + [(cos(angle * .pi / 180), sin(angle * .pi / 180))]).suffix(12)
            // Where the beam points north. The filter delays the reference, so there it's a little later.
            let delay = (Self.taps - 1) / 2, peak = Int((-atan2(reference.im, reference.re) / (2 * .pi * 30) * Rate.audio).rounded())
            func blend(_ old: [Float], _ new: [Float]) -> [Float] { old.isEmpty ? new : zip(old, new).map { 0.7 * $0 + 0.3 * $1 } }
            turn = .init(north: blend(turn.north, Self.oneTurn(pitch, from: peak)), direction: blend(turn.direction, Self.oneTurn(e, from: peak - delay)))
            sides = []
            guard bearings.count >= 3 else { return nil }
            let c = bearings.reduce(0) { $0 + $1.0 } / Double(bearings.count), s = bearings.reduce(0) { $0 + $1.1 } / Double(bearings.count)
            let length = min(1, (c * c + s * s).squareRoot())
            guard length > 0.9 else { return nil }
            return .bearing((atan2(s, c) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360), spread: (-2 * log(length)).squareRoot() * 180 / .pi, turn: turn)
        }
        let left = depth(tone(e, 90)), right = depth(tone(e, 150))
        if left + right > 0.2, left + right < 1.2, depth(variable) < 0.08 {
            sides = (sides + [(right - left) / 0.155]).suffix(12)
            bearings = []; turn = .init()
            guard sides.count >= 3 else { return nil }
            return .landing(max(-1, min(1, sides.reduce(0, +) / Double(sides.count))), tones: .init(left, right))
        }
        return nil
    }

    /// Lays the thirty turns of one second on top of each other, which leaves out everything that doesn't turn with them.
    private static func oneTurn(_ x: [Float], from start: Int) -> [Float] {
        let length = Int(Rate.audio) / 30, points = 80, each = length / points
        var sum = [Float](repeating: 0, count: points)
        for i in 0..<(x.count / length * length) { sum[i % length / each] += x[((start + i) % x.count + x.count) % x.count] }
        // What is left of the 9,960 Hz would make it look rough.
        sum = (0..<points).map { k in (-2...2).reduce(0) { $0 + sum[(k + $1 + points) % points] } / 5 }
        let mean = vDSP.mean(sum), flat = vDSP.add(-mean, sum)
        return vDSP.multiply(1 / max(vDSP.rootMeanSquare(flat) * Float(2).squareRoot(), 1e-9), flat)
    }
}

/// Tells a navy's transmitter on very long waves from a power supply nearby. Both hum at much the same place,
/// but the navies send 200 bits a second as a tone that glides between two pitches. Multiplied by itself,
/// such a signal leaves two thin lines exactly 100 Hz either side of twice its frequency. What they say stays encrypted.
final class NavyRhythm: Decoder {
    private static let rate = 500.0, size = 4_096       // 8 s, so a line is seen to an eighth of a hertz
    private let emit: (Decoded) -> Void
    private let mixer = Mixer(shift: 1_400, rate: Rate.audio)       // the receiver plays the carrier as 700 Hz
    private let first = (FIR(lowpass(cutoff: 900, rate: Rate.audio, taps: 193), by: 12), FIR(lowpass(cutoff: 900, rate: Rate.audio, taps: 193), by: 12))
    private let second = (FIR(lowpass(cutoff: 200, rate: 4_000, taps: 193), by: 8), FIR(lowpass(cutoff: 200, rate: 4_000, taps: 193), by: 8))
    private let window = (0..<size).map { Float(pow(sin(.pi * Double($0) / Double(size)), 2)) }
    private let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self)
    private var re: [Float] = [], im: [Float] = [], sum = [Float](repeating: 0, count: size), rounds = 0

    init(emit: @escaping (Decoded) -> Void) { self.emit = emit }

    func process(_ d: Demodulator, at time: Date) { if feed(d.plain) { emit(.navy) } }

    func feed(_ x: [Float]) -> Bool {
        let z = mixer(IQ(re: vDSP.square(x), im: [Float](repeating: 0, count: x.count)))
        re += second.0(first.0(z.re)); im += second.1(first.1(z.im))
        guard re.count >= Self.size, let dft else { return false }
        let t = dft.transform(real: vDSP.multiply(re.prefix(Self.size), window), imaginary: vDSP.multiply(im.prefix(Self.size), window))
        re.removeFirst(Self.size / 2); im.removeFirst(Self.size / 2)
        // Newer rounds count more, so a transmitter that comes or goes is noticed.
        sum = vDSP.add(vDSP.multiply(0.9, sum), vDSP.add(vDSP.square(t.real), vDSP.square(t.imaginary)))
        rounds += 1
        guard rounds >= 4 else { return false }
        return Self.isNavy(sum)
    }

    /// Both lines must be where they belong, stand out, and have nothing as strong around them.
    private static func isNavy(_ p: [Float]) -> Bool {
        func level(_ hz: Double, _ within: Int) -> Float { let k = Int((hz / rate * Double(size)).rounded()); return (k - within...k + within).map { p[($0 + size) % size] }.max()! }
        let quiet = (Int(40 / rate * Double(size))...Int(160 / rate * Double(size))).flatMap { [p[$0], p[size - $0]] }.sorted()
        let middle = quiet[quiet.count / 2]
        return [-100.0, 100].allSatisfy { level($0, 1) > 8 * middle && level($0, 1) >= level($0, 160) } && level(0, 80) < 4 * max(level(-100, 1), level(100, 1))
    }
}
