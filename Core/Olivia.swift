import Accelerate
import Foundation

/// Olivia, for typing to each other when hardly anything gets through: one of several tones at a time, and every letter spread over 64 of them.
/// Written after the specification of its inventor Pawel Jalocha, SP9VRC, as the ARRL publishes it. Which way round the bits go was found
/// out with recordings.
enum Olivia {
    struct Format: Hashable {
        let tones: Int, width: Int
        var baud: Double { Double(width) / Double(tones) }
        /// Each tone stands for so many bits, and as many letters are sent together.
        var bits: Int { tones.trailingZeroBitCount }
        /// Seconds for those letters.
        var block: Double { 64 / baud }
        var name: String { "\(tones)/\(width)" }
    }
    /// The ones in use. Others are read if somebody announces them.
    static let usual = [(8, 250), (16, 500), (32, 1_000), (8, 500), (16, 1_000), (4, 250)].map { Format(tones: $0.0, width: $0.1) }

    /// Makes the pattern look random, so that only the right beginning fits.
    private static let key: UInt64 = 0xE257_E6D0_2915_74EC
    private static func isTurned(_ letter: Int, _ step: Int) -> Bool { key >> UInt64((step + 13 * letter) % 64) & 1 == 1 }

    typealias Letter = Typing.Letter
    final class Station: TypingStation {
        let kind = Message.Kind.olivia
        let format: Format, hz: Double, start: Double
        fileprivate let place: Int, slot: Int
        fileprivate(set) var heard: Double, isOver = false
        fileprivate var missed = 0, isEcho = false, sum: Float = 0, blocks: Float = 0
        fileprivate var fit: Float { sum / max(blocks, 1) }
        /// Everything read since the last time somebody took it away.
        var letters: [Letter] = []
        fileprivate init(_ format: Format, hz: Double, start: Double, heard: Double, place: Int, slot: Int) { self.format = format; self.hz = hz; self.start = start; self.heard = heard; self.place = place; self.slot = slot }
    }

    /// Reads everybody who uses one format, wherever they are. It tries every beginning, a quarter of a step apart, and every
    /// frequency, a quarter of a tone apart. Only where both are right do 64 steps in a row fit a letter.
    final class Receiver {
        private static let parts = 4, slots = 64 * parts, kept = 4
        /// How well the best letter fits on average if there is only noise, and how much that varies.
        private static let chance: Float = 0.335, spread: Float = 0.05
        let format: Format
        private(set) var stations: [Station] = []
        /// When the sound began.
        let began: Double
        fileprivate let range: ClosedRange<Double>
        private let rate: Double, each: Int, full: Int, low: Int, wide: Int, bits: Int
        private let dft: vDSP.DiscreteFourierTransform<Float>, shape: [Float], none: [Float]
        private var left: [Float] = [], count = 0
        private var soft: [Float], fits: [Float], codes: [UInt8], table: [Float], loud: [Float]
        /// When a station that has stopped was last heard, for the places around it. Nothing from before that is a new one.
        private var gone: [Int]
        private var waiting: [(place: Int, slot: Int, blocks: Int, sure: Float, at: Int)] = []

        /// `range` is for the middle of a station. `time` is when the sound begins.
        init(_ format: Format, rate: Double, in range: ClosedRange<Double>, time: Double = 0) {
            self.format = format; self.rate = rate; self.range = range; began = time; bits = format.bits
            each = Int(rate / format.baud); full = 4 * each
            let bin = rate / Double(full), half = 2 * Double(format.tones - 1)
            let first = max(1, Int((range.lowerBound / bin - half).rounded(.up))), last = min(full / 2 - 4 * format.tones, Int((range.upperBound / bin - half).rounded(.down)))
            low = first; wide = max(1, last - first + 1)
            dft = try! vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self)
            let size = 2 * each
            shape = (0..<size).map { Float(0.5 * (1 - cos(2 * .pi * (Double($0) + 0.5) / Double(size)))) }; none = [Float](repeating: 0, count: full)
            soft = [Float](repeating: 0, count: bits * Self.slots * wide); fits = [Float](repeating: 0, count: Self.kept * Self.slots * wide)
            codes = [UInt8](repeating: 0, count: Self.kept * Self.slots * wide * bits); table = [Float](repeating: 0, count: 64 * wide); loud = [Float](repeating: 0, count: wide); gone = [Int](repeating: .min / 2, count: wide)
        }

        func process(_ sound: [Float]) {
            left += sound
            let step = each / Self.parts; var at = 0
            while at + 2 * each <= left.count { take(Array(left[at..<(at + 2 * each)])); at += step; count += 1 }
            left.removeFirst(at)
        }
        /// Forgets those that have stopped.
        func clean() { stations.removeAll { $0.isOver && $0.letters.isEmpty } }

        private func take(_ x: [Float]) {
            let (r, i) = dft.transform(real: vDSP.multiply(x, shape) + none[(2 * each)...], imaginary: none)
            let power = vDSP.add(vDSP.square(r[0..<(full / 2)]), vDSP.square(i[0..<(full / 2)])), slot = count % Self.slots, wide = wide
            var all = [Float](repeating: 1e-20, count: wide), sums = [[Float]](repeating: [Float](repeating: 0, count: wide), count: bits)
            for t in 0..<format.tones {
                let row = Array(power[(low + 4 * t)..<(low + 4 * t + wide)]), code = (1..<bits).reduce(t) { $0 ^ t >> $1 }       // undoes the Gray code
                vDSP.add(all, row, result: &all)
                for b in 0..<bits { if code >> b & 1 == 1 { vDSP.subtract(sums[b], row, result: &sums[b]) } else { vDSP.add(sums[b], row, result: &sums[b]) } }
            }
            for b in 0..<bits { let at = (b * Self.slots + slot) * wide; vDSP.divide(sums[b], all, result: &soft[at..<(at + wide)]) }
            vDSP.add(multiplication: (loud, 1 - 1 / Float(Self.slots)), multiplication: (all, 1 / Float(Self.slots)), result: &loud)
            guard count >= 63 * Self.parts else { return }
            read(); follow()
        }

        /// The letters of the 64 steps that end now, for every frequency.
        private func read() {
            let wide = wide, bits = bits, slot = count % Self.slots, base = (count / Self.slots % Self.kept * Self.slots + slot) * wide
            var sum = [Float](repeating: 0, count: wide)
            for c in 0..<bits {
                var power = [Float](repeating: 1e-12, count: wide), best = [Float](repeating: -1, count: wide), which = [UInt8](repeating: 0, count: wide)
                table.withUnsafeMutableBufferPointer { v in
                    soft.withUnsafeBufferPointer { s in
                        for j in 0..<64 {
                            let from = ((c + j) % bits * Self.slots + (count - Self.parts * (63 - j)) % Self.slots) * wide, sign: Float = Olivia.isTurned(c, j) ? -1 : 1
                            for k in 0..<wide { let y = s[from + k]; v[j * wide + k] = sign * y; power[k] += y * y }
                        }
                    }
                    // Compares them with all letters at once (Walsh-Hadamard transform).
                    var h = 1
                    while h < 64 {
                        for i in stride(from: 0, to: 64, by: 2 * h) { for j in i..<(i + h) {
                            let a = j * wide, b = (j + h) * wide
                            for k in 0..<wide { let x = v[a + k], y = v[b + k]; v[a + k] = x + y; v[b + k] = x - y }
                        } }
                        h *= 2
                    }
                    for i in 0..<64 {
                        let odd = i.nonzeroBitCount & 1 == 1
                        for k in 0..<wide { let x = v[i * wide + k], m = abs(x); if m > best[k] { best[k] = m; which[k] = UInt8((x < 0) != odd ? i + 64 : i) } }
                    }
                }
                for k in 0..<wide { sum[k] += best[k] / (64 * power[k]).squareRoot(); codes[(base + k) * bits + c] = which[k] }
            }
            for k in 0..<wide { fits[base + k] = sum[k] / Float(bits) }
        }

        private func sure(_ fit: Float, _ blocks: Int) -> Float { (fit - Self.chance) / Self.spread * Float(blocks * bits).squareRoot() }
        private var now: Double { began + Double(count * (each / Self.parts) + 2 * each) / rate }
        private func add(_ s: Station, _ ago: Int) {
            let at = ((count / Self.slots - ago) % Self.kept * Self.slots + s.slot) * wide + s.place, end = now - Double(ago) * format.block
            s.sum += fits[at]; s.blocks += 1
            for c in 0..<bits {
                let code = codes[at * bits + c]
                if code != 0 { s.letters.append(Letter(character: Character(UnicodeScalar(code)), time: end - format.block * (1 - Double(c) / Double(bits)), quality: fits[at])) }
            }
        }

        private func follow() {
            let slot = count % Self.slots, row = count / Self.slots, reach = 4 * format.tones
            for s in stations where !s.isOver && s.slot == slot {
                if sure(fits[(row % Self.kept * Self.slots + slot) * wide + s.place], 1) > 3 { add(s, 0); s.heard = now; s.missed = 0; continue }
                s.missed += 1; s.isOver = s.missed == 2
                if s.isOver { for k in max(0, s.place - reach)..<min(wide, s.place + reach + 1) { gone[k] = max(gone[k], count - 2 * Self.slots) } }
            }
            // Strong signals leave faint copies of themselves elsewhere.
            let least = vDSP.maximum(loud) / 1_000
            for k in 0..<wide where loud[k] > least && !stations.contains(where: { !$0.isOver && abs($0.place - k) < reach }) {
                var sum: Float = 0, best: (sure: Float, blocks: Int) = (0, 0)
                for n in 1...min(Self.kept, (count - 63 * Self.parts) / Self.slots + 1) {
                    guard count - n * Self.slots >= gone[k] - Self.slots / 8 else { break }
                    let fit = fits[((row - n + 1) % Self.kept * Self.slots + slot) * wide + k]
                    if sure(fit, 1) < 1 { break }       // it began after this
                    sum += fit
                    let x = sure(sum / Float(n), n); if x > best.sure { best = (x, n) }
                }
                // Three letters are too few to tell.
                guard best.sure > 7.5, best.blocks * bits >= 4, !waiting.contains(where: { abs($0.place - k) < reach && $0.sure >= best.sure }) else { continue }
                // It may have a ghost on either side.
                waiting.removeAll { abs($0.place - k) < reach }
                waiting.append((k, slot, best.blocks, best.sure, count))
            }
            // A little later or beside it could fit even better.
            for w in waiting where count - w.at == Self.slots / 2 {
                let hz = (Double(low + w.place) + 2 * Double(format.tones - 1)) * rate / Double(full), end = now - format.block / 2
                let s = Station(format, hz: hz, start: end - Double(w.blocks) * format.block, heard: end, place: w.place, slot: w.slot)
                // Its last block ended half a block ago.
                let here = count; count = w.at
                for ago in (0..<w.blocks).reversed() { add(s, ago) }
                count = here; stations.append(s)
            }
            waiting.removeAll { w in count - w.at >= Self.slots / 2 || stations.contains { !$0.isOver && abs($0.place - w.place) < reach } }
        }
    }

    /// Reads all the usual kinds at once, and others once they are announced.
    final class Band: TypingBand {
        private var receivers: [Receiver]
        private let rate: Double
        init(rate: Double, in range: ClosedRange<Double>) { self.rate = rate; receivers = usual.map { Receiver($0, rate: rate, in: range) } }

        var stations: [Station] { receivers.flatMap(\.stations).filter { !$0.isEcho } }
        var everybody: [TypingStation] { stations }
        func process(_ sound: [Float]) {
            let all = receivers; DispatchQueue.concurrentPerform(iterations: all.count) { all[$0].process(sound) }
            // At the same speed, one kind looks a little like another. Where two overlap, the one that fits better is right.
            let found = receivers.flatMap(\.stations)
            for (i, a) in found.enumerated() { for b in found[..<i] where a.format != b.format && !a.isEcho && !b.isEcho {
                if a.start < b.heard, b.start < a.heard, abs(a.hz - b.hz) < Double(a.format.width + b.format.width) / 2 { (a.fit < b.fit ? a : b).isEcho = true }
            } }
            for s in found where s.isEcho { s.letters = [] }
        }
        /// Somebody said that this kind comes at this place. `sound` is what was received since, from `time` on.
        func expect(_ f: Format, at hz: Double, _ sound: [Float], from time: Double) {
            guard !receivers.contains(where: { $0.format == f && $0.range.contains(hz) }) else { return }
            let r = Receiver(f, rate: rate, in: max(1, hz - 15)...(hz + 15), time: time)
            r.process(sound); receivers.append(r)
        }
        /// Forgets stations that have stopped, and a kind that was announced more than a minute ago and isn't used.
        func clean(at now: Double) {
            receivers.forEach { $0.clean() }
            receivers.removeAll { !usual.contains($0.format) && $0.stations.isEmpty && now - $0.began > 60 }
        }
    }

    // MARK: Sending, for the demo and the tests

    static func tones(_ text: String, _ f: Format) -> [Int] {
        var all = text.unicodeScalars.filter(\.isASCII).map { Int($0.value) }
        while all.count % f.bits != 0 { all.append(0) }
        return stride(from: 0, to: all.count, by: f.bits).flatMap { at in
            (0..<64).map { j -> Int in
                var code = 0
                for c in 0..<f.bits {
                    let letter = all[at + c], i = letter & 63
                    let isMinus = ((letter > 63) != (i.nonzeroBitCount & 1 == 1)) != (((i & j).nonzeroBitCount & 1 == 1) != isTurned(c, j))
                    if isMinus { code |= 1 << ((c + j) % f.bits) }
                }
                return code ^ code >> 1         // Gray code
            }
        }
    }
    static func sound(_ text: String, hz: Double, _ f: Format, rate: Double) -> [Float] {
        let all = tones(text, f), each = Int(rate / f.baud)
        var out = [Float](repeating: 0, count: (all.count + 1) * each)
        for (n, t) in all.enumerated() {
            let w = 2 * .pi * (hz + (Double(t) - Double(f.tones - 1) / 2) * f.baud) / rate, turn = Double(n * n % 7)
            for i in 0..<(2 * each) { out[n * each + i] += Float(0.5 * (1 - cos(.pi * (Double(i) + 0.5) / Double(each))) * sin(w * Double(i) + turn)) }
        }
        return out
    }
}
