import Accelerate
import Foundation

/// Hears what a repeater sends besides the voices: its call sign in Morse code, a low tone that receivers use to tell
/// it from others, and the keys somebody presses to control it. Also how each transmission ends, and digital voice.
final class RepeaterEar {
    /// Tones below the voice, in hertz, as they are set in every radio (CTCSS).
    static let tones = [67.0, 69.3, 71.9, 74.4, 77.0, 79.7, 82.5, 85.4, 88.5, 91.5, 94.8, 97.4, 100.0, 103.5, 107.2, 110.9, 114.8, 118.8, 123.0, 127.3, 131.8, 136.5, 141.3, 146.2, 151.4, 156.7, 159.8, 162.2, 165.5,
                        167.9, 171.3, 173.8, 177.3, 179.9, 183.5, 186.2, 189.9, 192.8, 196.6, 199.5, 203.5, 206.5, 210.7, 218.1, 225.7, 229.1, 233.6, 241.8, 250.3, 254.1]

    private let low = FIR(lowpass(cutoff: 300, rate: Rate.audio, taps: 961), by: 48), mid = FIR(lowpass(cutoff: 2_400, rate: Rate.audio, taps: 97), by: 6), half = FIR(lowpass(cutoff: 10_500, rate: Rate.audio, taps: 65), by: 2)
    private var slow: [Float] = [], seconds = 0, votes: [Double: Int] = [:]
    private var quick: [Float] = [], last: (key: Character?, times: Int) = (nil, 0), pressed: Character?, quiet = 0
    private var sound: [Float] = [], unread = 0
    private let queue = DispatchQueue(label: "repeater", qos: .utility), lock = NSLock()
    private var names: [String] = []

    /// The low tone, once it was there most of the time.
    var tone: Double? { votes.max { $0.value < $1.value }.flatMap { $0.value >= 3 && $0.value * 10 >= seconds * 6 ? $0.key : nil } }
    /// Keys pressed on a radio (DTMF), in the order they came.
    private var keys = ""
    func takeKeys() -> String? { defer { keys = "" }; return keys.isEmpty ? nil : keys }

    let digital = DigitalEar()
    /// DMR, D-STAR or Fusion, once their patterns have kept their rhythm for a moment.
    var heard: DigitalVoice.Heard? { digital.heard }

    /// `x` at 48 kHz, straight from the receiver, with its lowest tones. `wide` is the same before the voice filter.
    func hear(_ x: [Float], wide: [Float]? = nil) {
        digital.hear(x, wide: wide)
        slow += low(x)
        while slow.count >= 1_000 { vote(Array(slow[..<1_000])); slow.removeFirst(1_000) }
        quick += mid(x)
        while quick.count >= 200 { press(Self.key(Array(quick[..<200]))); quick.removeFirst(80) }
        let y = half(x)
        sound += y; unread += y.count
        if unread >= Int(20 * LoopStore.rate) { read() }
    }

    // MARK: The low tone

    private func vote(_ x: [Float]) {
        seconds += 1
        if let t = Self.tone(x) { votes[t, default: 0] += 1 }
    }
    private static let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 1_000, isHalfWindow: false)
    /// From one second at 1 kHz. Voices reach down here too, but none stays on one note for that long.
    static func tone(_ x: [Float]) -> Double? {
        let y = vDSP.multiply(vDSP.add(-vDSP.mean(x), x), window), all = vDSP.sumOfSquares(y)
        guard all > 0 else { return nil }
        let best = stride(from: 64.0, through: 258, by: 0.5).map { ($0, power(y, $0 / 1_000)) }.max { $0.1 < $1.1 }!
        let t = tones.min { abs($0 - best.0) < abs($1 - best.0) }!
        // A single tone would give a third of the number of samples.
        return abs(t - best.0) <= 0.8 && best.1 / all > 0.5 * Float(x.count) / 3 ? t : nil
    }
    /// How much of one frequency is in there. `turns` is for one sample.
    private static func power(_ x: [Float], _ turns: Double) -> Float {
        let k = Float(2 * cos(2 * .pi * turns))
        var a: Float = 0, b: Float = 0
        for v in x { (a, b) = (v + k * a - b, a) }
        return a * a + b * b - k * a * b
    }

    // MARK: Keys

    private static let rows = [697.0, 770, 852, 941], columns = [1_209.0, 1_336, 1_477, 1_633], pad = Array("123A456B789C*0#D")
    /// From 25 ms at 8 kHz: two tones together, and nothing else.
    static func key(_ x: [Float]) -> Character? {
        let all = vDSP.sumOfSquares(x)
        guard all > 1e-3 else { return nil }
        let r = rows.map { power(x, $0 / 8_000) }, c = columns.map { power(x, $0 / 8_000) }, i = r.indices.max { r[$0] < r[$1] }!, j = c.indices.max { c[$0] < c[$1] }!
        // Radios raise the upper one.
        guard (r[i] + c[j]) / all > 0.8 * Float(x.count) / 2, r[i] > c[j] * 0.05, c[j] > r[i] * 0.15 else { return nil }
        guard r.indices.allSatisfy({ $0 == i || r[$0] < r[i] * 0.15 }), c.indices.allSatisfy({ $0 == j || c[$0] < c[j] * 0.15 }) else { return nil }
        return pad[i * 4 + j]
    }
    private func press(_ k: Character?) {
        last = k == last.key ? (k, last.times + 1) : (k, 1)
        if let k, last.times >= 3, pressed != k { pressed = k; keys.append(k); if keys.count > 60 { keys.removeFirst(20) } }
        quiet = k == nil ? quiet + 1 : 0
        if quiet >= 3 { pressed = nil }
    }

    // MARK: The call sign

    private func read() {
        let x = sound
        // The next stretch begins with the end of this one, in case the call sign is right there.
        sound = Array(sound.suffix(Int(8 * LoopStore.rate))); unread = 0
        guard x.count > Int(1.5 * LoopStore.rate) else { return }
        queue.async { [self] in
            guard let call = Self.call(x) else { return }
            lock.withLock { names.append(call) }
        }
    }
    static func call(_ x: [Float]) -> String? { keyed(x).flatMap { MorseReader.once($0.1, tone: $0.0).first(where: isCall) } }

    private static let size = 1_024, hop = 512, fourier = vDSP.FFT(log2n: 10, radix: .radix2, ofType: DSPSplitComplex.self)!
    private static let edge = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
    /// The stretch in which one pure tone comes and goes, and its frequency. Before and after it somebody speaks, which
    /// would confuse the reader.
    static func keyed(_ x: [Float]) -> (Double, [Float])? {
        guard x.count > size else { return nil }
        let width = LoopStore.rate / Double(size), from = Int(400 / width), to = Int(1_700 / width), top = Int(3_000 / width)
        /// For each frame the place of its only tone, or 0.
        let pure = stride(from: 0, to: x.count - size, by: hop).map { i -> Int in
            let y = vDSP.multiply(x[i..<i + size], edge)
            var re = [Float](repeating: 0, count: size / 2), im = re, power = re
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in
                var z = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
                y.withUnsafeBytes { vDSP.convert(interleavedComplexVector: Array($0.bindMemory(to: DSPComplex.self)), toSplitComplexVector: &z) }
                fourier.forward(input: z, output: &z)
                vDSP.squareMagnitudes(z, result: &power)
            } }
            let all = power[6...top].reduce(0, +), k = (from...to).max { power[$0] < power[$1] }!
            return all > 0 && power[k - 2...k + 2].reduce(0, +) > all * 0.75 ? k : 0
        }
        var often = [Int](repeating: 0, count: to + 2)
        for k in pure where k > 0 { often[k] += 1 }
        func near(_ k: Int) -> Int { often[k - 1] + often[k] + often[k + 1] }
        // Of neighbours with the same sum, the middle one.
        let k = (from...to).max { (near($0), often[$0]) < (near($1), often[$1]) }!
        guard near(k) >= 15 else { return nil }
        // The longest run without a pause of more than a second.
        var runs: [(from: Int, to: Int, count: Int)] = []
        for (i, p) in pure.enumerated() where p > 0 && abs(p - k) <= 1 {
            if let r = runs.last, Double((i - r.to) * hop) < LoopStore.rate { runs[runs.count - 1] = (r.from, i, r.count + 1) } else { runs.append((i, i, 1)) }
        }
        let run = runs.max { $0.count < $1.count }!, length = Double((run.to - run.from) * hop) / LoopStore.rate
        // Not a beep, and not a whistle either.
        guard run.count >= 15, length > 1.2, Double(run.count * hop) / LoopStore.rate < length * 0.85 else { return nil }
        let around = (k - 1...k + 1).reduce(0.0) { $0 + Double($1 * often[$1]) } / Double(near(k))
        return (around * width, Array(x[run.from * hop..<min(x.count, run.to * hop + size)]))
    }

    /// One or two signs for the country, a figure, then letters.
    static func isCall(_ s: String) -> Bool { (4...7).contains(s.count) && s.wholeMatch(of: /([A-Z]{1,2}|[A-Z][0-9]|[0-9][A-Z])[0-9][A-Z]{1,4}/) != nil }

    /// Call signs read since the last time, one for each time it was sent. With `waiting`, everything heard so far is read first.
    func takeCalls(waiting: Bool) -> [String] {
        if waiting { if unread > 0 { read() }; queue.sync {}; digital.finish() }
        return lock.withLock { defer { names = [] }; return names }
    }

    // MARK: How each transmission ends

    /// A repeater keeps sending for a moment after somebody stops talking, in case the next one answers. A radio stops as soon
    /// as its button is let go. For each transmission with a voice: seconds from the end of the voice to the end of the carrier.
    private var tails: [Double] = []
    private var carrier = false, gone = 0, levels: [Float] = []
    private var memory: (Float, Float, Float, Float) = (0, 0, 0, 0)
    func takeTails() -> [Double] { defer { tails = [] }; return tails }

    /// Every 10 ms: the strength of the signal, that of the noise in the same width, and the sound.
    func block(power: Float, quiet: Float, plain: [Float]) {
        let on = power > quiet * (carrier ? 3 : 10)
        guard on || carrier else { return }
        if on {
            if !carrier { carrier = true; levels = [] }
            // A moment of fading is no end, but nobody knows what was said in it.
            levels += [Float](repeating: .infinity, count: gone); gone = 0
            levels.append(loudness(plain))
            if levels.count > 12_000 { levels.removeFirst(6_000) }
        } else {
            gone += 1
            if gone >= 30 { carrier = false; gone = 0; if let t = Self.tail(levels) { tails.append(t) } }
        }
    }
    /// Above the low tone, where voices are: a high pass of 300 Hz.
    private func loudness(_ x: [Float]) -> Float {
        let w = 2 * Float.pi * 300 / Float(Rate.audio), a = (1 - w / 2) / (1 + w / 2)
        var sum: Float = 0
        for v in x {
            // Two first-order steps.
            let y1 = a * (memory.1 + v - memory.0), y2 = a * (memory.3 + y1 - memory.2)
            memory = (v, y1, y1, y2)
            sum += y2 * y2
        }
        return (sum / Float(max(1, x.count))).squareRoot()
    }
    /// How long the carrier stayed after the voice, if there was a voice. The voice ends where, looking back from the end,
    /// a fifth of a second is loud again: a short beep of a repeater, or a crackle, doesn't count.
    static func tail(_ levels: [Float]) -> Double? {
        guard levels.count >= 150 else { return nil }
        let quietest = levels.sorted()[levels.count / 10], limit = max(quietest * 4, quietest + 0.02)
        let loud = levels.map { $0 > limit }
        guard loud.count(where: \.self) >= 50 else { return nil }
        var inWindow = loud.suffix(100).count(where: \.self), end = loud.count - 1
        while end >= 100, inWindow < 22 {
            if loud[end] { inWindow -= 1 }
            if loud[end - 100] { inWindow += 1 }
            end -= 1
        }
        guard inWindow >= 22 else { return nil }
        while !loud[end] { end -= 1 }
        return Double(loud.count - 1 - end) * 0.01
    }
}
