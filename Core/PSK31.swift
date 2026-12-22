import Accelerate
import Foundation

/// PSK31, for typing to each other live: one tone that turns its phase around, or doesn't, 31.25 times a second. PSK63 and PSK125 do the same faster.
/// Written after the specification the ARRL publishes and Peter Martinez' (G3PLX) description of his mode.
enum PSK31 {
    /// How each character is sent, in the order of ASCII. The most common ones are the shortest, as in Morse code. None has two zeros
    /// in a row, so two zeros are the pause between them. A zero is a turn, a one is none.
    static let codes: [[Bool]] = """
        1010101011 1011011011 1011101101 1101110111 1011101011 1101011111 1011101111 1011111101 1011111111 11101111 11101 1101101111 1011011101 11111 1101110101 1110101011 \
        1011110111 1011110101 1110101101 1110101111 1101011011 1101101011 1101101101 1101010111 1101111011 1101111101 1110110111 1101010101 1101011101 1110111011 1011111011 1101111111 \
        1 111111111 101011111 111110101 111011011 1011010101 1010111011 101111111 11111011 11110111 101101111 111011111 1110101 110101 1010111 110101111 \
        10110111 10111101 11101101 11111111 101110111 101011011 101101011 110101101 110101011 110110111 11110101 110111101 111101101 1010101 111010111 1010101111 \
        1010111101 1111101 11101011 10101101 10110101 1110111 11011011 11111101 101010101 1111111 111111101 101111101 11010111 10111011 11011101 10101011 \
        11010101 111011101 10101111 1101111 1101101 101010111 110110101 101011101 101110101 101111011 1010101101 111110111 111101111 111111011 1010111111 101101101 \
        1011011111 1011 1011111 101111 101101 11 111101 1011011 101011 1101 111101011 10111111 11011 111011 1111 111 \
        111111 110111111 10101 10111 101 110111 1111011 1101011 11011111 1011101 111010101 1010110111 110111011 1010110101 1011010111 1110110101
        """.split(separator: " ").map { $0.map { $0 == "1" } }
    private static let characters = Dictionary(uniqueKeysWithValues: codes.enumerated().map { (i, code) in (code.reduce(0) { $0 << 1 | ($1 ? 1 : 0) }, Character(UnicodeScalar(UInt8(i)))) })
    /// What a letter's bits mean, without the two zeros after it.
    static func character(_ code: Int) -> Character? { characters[code] }

    /// The same at two and four times the speed, and as wide again.
    struct Format: Hashable {
        let kind: Message.Kind, baud: Double
        /// How much wider it is than PSK31, and everything that has to do with frequencies.
        var wide: Double { baud / plain.baud }
    }
    static let plain = Format(kind: .psk, baud: 31.25), usual = [plain, Format(kind: .psk63, baud: 62.5), Format(kind: .psk125, baud: 125)]
    /// Values for each step, once a station has been picked out.
    private static let each = 16
    /// How clean the turns have to be. Noise alone stays below 0.3, a station at the edge of being readable is at 0.6.
    static let clean: Float = 0.4

    /// One character as it was received. `quality` says how clean the turns were around it, from 0 to 1, and `isRight` whether
    /// the tone also grew and faded as it does in this mode. Others make clean turns now and then, but not that.
    /// Whoever sends after a pause begins a new `turn`.
    struct Letter { var character: Character, time: Double, quality: Float, isRight: Bool, turn: Int, hz: Double }

    // MARK: One station

    /// Reads one station. The frequency needs to be right to 20 Hz or so and is followed from there.
    final class Channel {
        let format: Format
        private(set) var hz: Double
        /// Everything read since the last time somebody took it away.
        var letters: [Letter] = []
        /// Seconds it has listened, and the last moments when the turns were clean and when there was one.
        private(set) var time: Double, good = -1.0, turned = -1.0
        private(set) var quality: Float = 0
        private let source: Double, baud: Double, slow: Double, filters: (FIR, FIR)
        private var phase = 0.0, left: [Float] = [], z = IQ(), next = 2 * each, shift = 0
        private var timing = [Float](repeating: 0, count: each), last: (Float, Float) = (0, 0), square: (Float, Float) = (0, 0), bits = 0
        /// The strength of all steps and of those that turn, and how many do.
        private var size: Float = 1e-20, turning: Float = 0, turns: Float = 0
        private var waiting: [Letter] = []
        private(set) var turn: Int
        /// When the last pause began, and whether whoever sends since then turned out to be on another frequency, so that
        /// the beginning was lost.
        private(set) var paused: Double, isElsewhere = false
        private var origin: Double, isSettled: Bool
        /// How much the signal contradicts what was read, for how long it has been clean, and how fast it really goes around.
        private var wrong: Float = 0.3, clear = 0, around: (Float, Float) = (0, 0)

        /// `rate` is that of the sound, a multiple of 16 values for each step, which begins at `time`.
        init(_ format: Format = plain, hz: Double, rate: Double, time: Double = 0, turn: Int = 0) {
            self.format = format; baud = format.baud; slow = baud * Double(each)
            self.hz = hz; self.time = time; self.turn = turn; paused = time; origin = hz; isSettled = turn > 0; source = rate
            let by = Int(rate / slow), taps = lowpass(cutoff: 60 * format.wide, rate: rate, taps: 12 * by + 1)
            filters = (FIR(taps, by: by), FIR(taps, by: by))
        }

        func process(_ sound: [Float]) {
            // Two steps at a time, so that the frequency is corrected before the next ones.
            let some = Int(source / slow) * 2 * each, x = left + sound, n = x.count / some * some
            for at in stride(from: 0, to: n, by: some) { take(x[at..<(at + some)]) }
            left = Array(x[n...])
        }
        private func take(_ x: ArraySlice<Float>) {
            let n = x.count
            let step = 2 * Double.pi * hz / source, angles = (0..<n).map { Float((phase + step * Double($0)).truncatingRemainder(dividingBy: 2 * .pi)) }
            phase = (phase + step * Double(n)).truncatingRemainder(dividingBy: 2 * .pi)
            z.re += filters.0(vDSP.multiply(x, vForce.cos(angles))); z.im += filters.1(vDSP.multiply(x, vDSP.negative(vForce.sin(angles))))
            while next + 2 * each < z.count { symbol() }
            let old = next - 2 * each
            if old > 0 { z.re.removeFirst(old); z.im.removeFirst(old); next -= old; shift = (shift + old) % each }
        }

        /// What is sent grows and fades like a cosine over two steps, so it's collected the same way.
        private static let shape = (0..<2 * each).map { Float(0.5 * (1 - cos(2 * .pi * (Double($0) + 0.5) / Double(2 * each)))) / Float(each) }

        private func symbol() {
            // A step is strongest in its middle. Where the phase turns, there is nothing for a moment. So the strength shows where steps begin.
            for k in 0..<each { let i = next - each / 2 + k, p = (i + shift) % each; timing[p] = timing[p] * 0.97 + 0.03 * (z.re[i] * z.re[i] + z.im[i] * z.im[i]) }
            var c: Float = 0, s: Float = 0
            for p in 0..<each { let a = 2 * Float.pi * Float(p) / Float(each); c += timing[p] * cos(a); s += timing[p] * sin(a) }
            let off = remainder(Double(atan2(s, c)) / (2 * .pi) * Double(each) - Double((next + shift) % each), Double(each))
            let now = vDSP.dot(z.re[(next - each)..<(next + each)], Self.shape), over = vDSP.dot(z.im[(next - each)..<(next + each)], Self.shape)
            let r = now * last.0 + over * last.1, i = over * last.0 - now * last.1
            // The time counts how far it really went, or it would run away from the sound with a sender whose clock is fast or slow.
            last = (now, over); let far = each + (off > 0.75 ? 1 : off < -0.75 ? -1 : 0); next += far; time += Double(far) / slow

            // Turned or not looks the same after squaring. What is left then is the error of the frequency.
            let m = max(hypot(r, i), 1e-20), keep: Float = 0.97, new = 1 - keep
            square.0 = square.0 * keep + new * (r * r - i * i) / (m * m); square.1 = square.1 * keep + new * 2 * r * i / (m * m)
            quality = hypot(square.0, square.1)
            let error = atan2(square.1, square.0) / 2, isSame = r * cos(error) + i * sin(error) > 0
            size = size * keep + new * m; turning = turning * keep + (isSame ? 0 : new * m); turns = turns * keep + (isSame ? 0 : new)
            if quality > clean { hz += Double(error) / (2 * .pi) * baud * 0.05 }
            if quality > clean { good = time; if !isSame { if time - turned > 1 { if turned > 0 { paused = turned; origin = hz; isSettled = false }; turn += 1 }; turned = time } }
            check(isSame)

            // Noise ends the last letter a moment after the station has gone, so each one waits to see whether more follows.
            while let first = waiting.first, time - first.time > 1 { waiting.removeFirst(); if quality > clean { letters.append(first) } }
            bits = bits << 1 | (isSame ? 1 : 0)
            if bits & 3 == 0 {
                if quality > clean, let x = characters[bits >> 2] {
                    // A step that turns is as strong as one that doesn't, in its middle. Between them the strength dips.
                    let level = turning / max(turns, 1e-9) / size, dip = hypot(c, s) / max(vDSP.sum(timing), 1e-20)
                    waiting.append(Letter(character: x, time: time, quality: quality, isRight: (0.5...1.15).contains(level) && dip > 0.05 && (0.28...0.68).contains(turns), turn: turn, hz: hz))
                }
                bits = 0
            } else if bits > 1 << 20 { bits = 0xFFF }       // a steady tone, as at the end
        }
        /// The other one often answers some hertz beside, and 15.6 Hz too high or too low every turn looks like none and the other way
        /// round. But only where the phase turns, the strength goes through zero.
        private func check(_ isSame: Bool) {
            let k = next - each, at = k - each / 2, edge = z.re[at] * z.re[at] + z.im[at] * z.im[at], middle = (z.re[k] * z.re[k] + z.im[k] * z.im[k] + z.re[k - each] * z.re[k - each] + z.im[k - each] * z.im[k - each]) / 2
            let dip = 1 - min(1, edge / max(middle, 1e-20))
            wrong = wrong * 0.92 + 0.08 * (isSame ? dip : 1 - dip)
            for i in (k - each)..<k { around.0 += z.re[i + 1] * z.re[i] + z.im[i + 1] * z.im[i]; around.1 += z.im[i + 1] * z.re[i] - z.re[i + 1] * z.im[i] }
            around.0 *= 0.95; around.1 *= 0.95
            clear = quality > clean ? clear + 1 : 0
            if clear == 36, !isSettled { isSettled = true; isElsewhere = abs(hz - origin) > 1.5 }
            guard clear > 12, wrong > 0.6 else { return }
            hz += around.1 > 0 ? baud / 2 : -baud / 2
            wrong = 0.3; clear = 2; waiting = []; around = (0, 0)
        }
        /// Nothing more will come.
        func finish() { letters += waiting; waiting = [] }
    }

    // MARK: Finding stations

    /// Looks for turning phases everywhere between two frequencies.
    static func find(_ x: [Float], rate: Double, in range: ClosedRange<Double>, _ format: Format = plain) -> [Double] {
        let baud = format.baud
        // Two steps at a time with the shape that stations give them, at eight moments of each step.
        let step = Int(rate / baud / 8), size = 16 * step, full = 2 * size, frames = (x.count - size) / step, count = frames / 8
        guard count > 60, let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self) else { return [] }
        let bin = rate / Double(full), low = Int((range.lowerBound / bin).rounded(.up)), wide = Int(range.upperBound / bin) - low + 1
        let shape = (0..<size).map { Float(0.5 * (1 - cos(2 * .pi * (Double($0) + 0.5) / Double(size)))) }, none = [Float](repeating: 0, count: full), pad = [Float](repeating: 0, count: full - size)
        // One row for each frequency, in which the same moment of every step comes together.
        var re = [Float](repeating: 0, count: wide * frames), im = re
        for t in 0..<count * 8 {
            let (r, i) = dft.transform(real: vDSP.multiply(Array(x[(t * step)..<(t * step + size)]), shape) + pad, imaginary: none), at = t % 8 * count + t / 8
            for k in 0..<wide { re[k * frames + at] = r[low + k]; im[k * frames + at] = i[low + k] }
        }
        var best = [(fit: Float, level: Float, hz: Double)](repeating: (0, 0, 0), count: wide)
        for k in 0..<wide { for p in 0..<8 {
            let at = k * frames + p * count
            let a = re[at..<(at + count - 1)], b = im[at..<(at + count - 1)], c = re[(at + 1)..<(at + count)], d = im[(at + 1)..<(at + count)]
            let r = vDSP.add(multiplication: (a, c), multiplication: (b, d)), i = vDSP.subtract(multiplication: (a, d), multiplication: (b, c)), m = vDSP.hypot(r, i)
            var cosines: Float = 0, sines: Float = 0
            for t in r.indices where m[t] > 0 { cosines += (r[t] * r[t] - i[t] * i[t]) / (m[t] * m[t]); sines += 2 * r[t] * i[t] / (m[t] * m[t]) }
            let fit = hypot(cosines, sines) / Float(r.count), level = vDSP.sum(m)
            guard fit > 0.3, fit > best[k].fit else { continue }
            // A steady tone never turns, and Morse code hardly ever.
            let error = atan2(sines, cosines) / 2, turn = (cos(error), sin(error)), turns = r.indices.count { r[$0] * turn.0 + i[$0] * turn.1 < 0 }
            guard turns > r.count / 8 else { continue }
            // Every step the phase moves on by what the frequency is off, and that repeats every 15.6 Hz.
            let near = Double(low + k) * bin, cycles = Double(error) / (2 * .pi) * baud
            best[k] = (fit, level, cycles + ((near - cycles) / (baud / 2)).rounded() * baud / 2)
        } }
        let reach = Int((1.2 * baud / bin).rounded())
        return best.indices.filter { k in best[k].fit > 0 && (max(0, k - reach)...min(wide - 1, k + reach)).allSatisfy { $0 == k || best[$0].fit * best[$0].level < best[k].fit * best[k].level } }.map { best[$0].hz }
    }

    // MARK: Sending, for the demo and the tests

    /// A second of turns to tune in to, the text, and a second of steady tone at the end.
    static func bits(_ text: String, _ format: Format = plain) -> [Bool] {
        let second = Int(format.baud.rounded(.up))
        return [Bool](repeating: false, count: second) + text.unicodeScalars.filter(\.isASCII).flatMap { codes[Int($0.value)] + [false, false] } + [Bool](repeating: true, count: second)
    }
    /// The strength at a moment, with a sign for the phase. Where it changes the strength goes through zero, so that the signal stays narrow.
    static func levels(_ text: String, _ format: Format = plain) -> (Double) -> Double {
        var signs = [1.0]
        for b in bits(text, format) { signs.append(b ? signs.last! : -signs.last!) }
        return { [signs] seconds in
            let t = seconds * format.baud, k = Int(t)
            guard t >= 0, k + 1 < signs.count else { return 0 }
            return (signs[k] + signs[k + 1]) / 2 + (signs[k] - signs[k + 1]) / 2 * cos(.pi * (t - Double(k)))
        }
    }
    static func seconds(_ text: String, _ format: Format = plain) -> Double { Double(bits(text, format).count) / format.baud }
    static func sound(_ text: String, hz: Double, _ format: Format = plain, rate: Double) -> [Float] {
        let level = levels(text, format)
        return (0..<Int(seconds(text, format) * rate)).map { let t = Double($0) / rate; return Float(level(t) * sin(2 * .pi * hz * t)) }
    }
}
