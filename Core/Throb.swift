import Accelerate
import Foundation

/// Throb and ThrobX, for typing to each other, slowly: every letter is one or two tones at once, which swell and fade. Lionel Sear (G3PPT) made them.
/// Which tones mean which letter was read from recordings whose text is known. They have no signs in them, so for those there is a gap.
enum Throb {
    struct Format: Equatable { let name: String, baud: Double, tones: Int, space: Double; var isX: Bool { tones == 11 } }
    /// Letters in a second, roughly: in the recordings a step takes 1.024 seconds, half of that or a quarter.
    private static let speeds = [1.0, 2, 4], longer = 1.024
    static let formats = speeds.flatMap { b in [Format(name: "Throb \(Int(b))", baud: b / longer, tones: 9, space: b == 4 ? 16 : 8), Format(name: "ThrobX \(Int(b))", baud: b / longer, tones: 11, space: b == 4 ? 15.625 : 7.8125)] }
    static let idle: Character = "\0", unknown: Character = "_"

    private static func table(_ text: String) -> [Int: Character] {
        Dictionary(uniqueKeysWithValues: text.split(separator: " ").map { w in (w.dropFirst().reduce(0) { $0 | 1 << (Int(String($1), radix: 16)! - 1) }, w.first!) })
    }
    /// The letter, and then its tones, counted from 1 to b.
    private static let plain = table("A45 B12 C13 D14 E9 F15 G16 H17 I37 J18 K23 L24 M28 N25 O56 P26 Q29 R34 S35 T19 U36 V89 W38 X3 Y2 Z1 139 247 348 449 557 658 759 867 968 069").merging([0b1000010: " ", 0b10000: idle]) { $1 }
    private static let extended = table("A26 B25 C27 D28 E56 F29 G2a H48 I46 J2b K34 L35 M36 N69 O6a P37 Q38 R39 S68 T67 U3a V3b W45 X47 Y49 Z4a 112 213 314 415 517 618 719 81a 923 024").merging([0b100001: " ", 0b10000100000: " "]) { $1 }
    /// Which tones a letter has, as bits. A space in ThrobX has two ways that take turns, so that several in a row can be told apart.
    static func tones(_ c: Character, _ f: Format, isOdd: Bool = false) -> Int? {
        if f.isX, c == " " || c == idle { return isOdd ? 0b100001 : 0b10000100000 }
        return (f.isX ? extended : plain).first { $0.value == c }?.key
    }
    static func character(_ tones: Int, _ f: Format) -> Character { (f.isX ? extended : plain)[tones] ?? unknown }

    // MARK: Hearing

    /// How strong every frequency was, eight times in each step of one speed.
    fileprivate final class Spectrum {
        let baud: Double, step: Int, full: Int, hop: Int, bin: Double, low: Int, wide: Int, kept: Int
        private let dft: vDSP.DiscreteFourierTransform<Float>, shape: [Float], none: [Float], pad: [Float]
        private var sound: [Float] = []
        /// For each place the strength of a tone there, and the sum of everything below it.
        private(set) var frames: [(tones: [Float], sums: [Float])] = [], first = 0
        var end: Int { first + frames.count }
        init(_ baud: Double, rate: Double, in range: ClosedRange<Double>) {
            self.baud = baud; step = Int((rate / baud).rounded()); full = step * 5 / 4; hop = step / 8; bin = rate / Double(full); low = Int(range.lowerBound / bin); wide = Int(range.upperBound / bin) - low; kept = 8 * 50
            dft = try! vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self)
            let n = step; shape = (0..<n).map { Float(0.5 * (1 - cos(2 * .pi * (Double($0) + 0.5) / Double(n)))) }; none = [Float](repeating: 0, count: full); pad = [Float](repeating: 0, count: full - n)
        }
        func time(_ frame: Int) -> Double { Double(frame) / 8 / baud }
        func take(_ new: [Float]) {
            sound += new; var at = 0
            while at + step <= sound.count {
                let piece = vDSP.multiply(Array(sound[at..<(at + step)]), shape), (r, i) = dft.transform(real: piece + pad, imaginary: none), span = low..<(low + wide)
                // Without any noise, even the rounding errors of a loud station look like one. So whatever is 100 dB weaker than everything together counts as noise.
                let p = vDSP.add(vDSP.sumOfSquares(piece) * 1e-10, vDSP.add(vDSP.square(r[span]), vDSP.square(i[span])))
                var sums = [Float](repeating: 0, count: wide + 1), tones = [Float](repeating: 0, count: wide)
                for k in 0..<wide { sums[k + 1] = sums[k] + p[k] }
                for k in 2..<(wide - 2) { tones[k] = p[k - 2] + p[k - 1] + p[k] + p[k + 1] + p[k + 2] }
                frames.append((tones, sums)); at += hop
            }
            sound.removeFirst(at); let old = max(0, frames.count - kept); frames.removeFirst(old); first += old
        }
        /// For all places at once, which share the two strongest of a station's tones have of everything around it.
        func shares(_ f: Format, _ count: Int, _ frame: Int) -> [Float] {
            let (tones, sums) = frames[frame - first], g = f.space / bin; var x = [Float](repeating: 0, count: count), y = x
            for k in 0..<f.tones { let at = Int((Double(k) * g).rounded()), v = Array(tones[at..<(at + count)]); y = vDSP.maximum(y, vDSP.minimum(x, v)); x = vDSP.maximum(x, v) }
            let below = Int(4 * g), above = Int(Double(f.tones + 3) * g), all = (0..<count).map { sums[min(wide, $0 + above)] - sums[max(0, $0 - below)] + 1e-12 }
            return vDSP.divide(vDSP.add(x, y), all)
        }
        /// The strongest two of a station's tones, how strong they are, and how strong everything around the station is, both without the noise.
        /// `p` is the place of the lowest tone.
        func look(_ f: Format, _ p: Int, _ frame: Int) -> (a: Int, b: Int, tones: Float, all: Float, noise: Float, second: Float) {
            let (tones, sums) = frames[frame - first], g = f.space / bin; var a = -1, b = -1, x: Float = -1, y: Float = -1
            for k in 0..<f.tones { let v = tones[p + Int((Double(k) * g).rounded())]; if v > x { b = a; y = x; a = k; x = v } else if v > y { b = k; y = v } }
            let from = max(0, p - Int(4 * g)), to = min(wide, p + Int(Double(f.tones + 3) * g)), all = sums[to] - sums[from]
            // Most of the other places have only noise, so the strength in the middle of them tells how much there is.
            var some: [Float] = []; some.reserveCapacity(f.tones + 8); for k in -4..<(f.tones + 4) where k != a && k != b { let i = p + Int((Double(k) * g).rounded()); if i >= 2, i < wide - 2 { some.append(tones[i]) } }
            some.sort(); let noise = some.isEmpty ? 0 : some[some.count / 2] * 1.1
            return (a, b, max(0, x + y - 2 * noise), max(0, all - noise / 5 * Float(to - from)), noise, y / max(x, 1e-20))
        }
    }

    /// What was found in some steps: the strength of the tones, of everything, and how far the tones stand above the noise.
    fileprivate struct Sum {
        var tones: Float = 0, all: Float = 0, above: Float = 0, count: Float = 0
        mutating func add(_ l: (a: Int, b: Int, tones: Float, all: Float, noise: Float, second: Float), keeping part: Float = 1) {
            // Every step counts the same, so that nothing loud hides the rest.
            let size = max(l.tones, l.all, 1e-20); tones = tones * part + l.tones / size; all = all * part + max(l.tones, l.all) / size; above = above * part + log2(1 + l.tones / max(l.noise, 1e-20)); count = count * part + 1
        }
        /// Which share the tones have, and by how much they stand above the noise, as powers of two.
        var share: Float { tones / max(all, 1e-9) }
        var height: Float { above / max(count, 1) }
        var isGood: Bool { share > Throb.share && height > Throb.height }
    }
    /// What a station has to reach. In noise the tones have almost no share, and the two strongest stand out by 2.6 at most. Other modes reach more, but the weakest that can be read has 5.
    fileprivate static let share: Float = 0.7, height: Float = 4.4

    final class Station: TypingStation {
        let kind = Message.Kind.throb, format: Format, start: Double
        fileprivate(set) var heard: Double, isOver = false
        var letters: [Typing.Letter] = []
        fileprivate let spectrum: Spectrum
        fileprivate var place: Int, next: Int, weak = 0, sides = [Sum](repeating: Sum(), count: 5), sum = Sum(), recent = Sum()
        var hz: Double { (Double(spectrum.low + place)) * spectrum.bin + Double(format.tones / 2) * format.space }
        /// How much of what it said were letters, and how well the tones stood out. The right kind beats the others at the same place.
        fileprivate private(set) var known = 0, read = 0
        fileprivate var sense: Float { sum.share * Float(known) / Float(max(1, read)) }
        /// Words count for more than a good fit. Read twice as fast as it's sent, every letter is there twice. Read too slowly, it only fits a little worse.
        fileprivate var score: Float { sense + (hasWords ? 0.15 : 0) - (fades || gaps < 5 ? 0 : 0.3) + (twice * 10 > solid * 3 ? -0.2 : Float(format.baud) * 0.015) }
        private var solid = 0, twice = 0, previous: Character = " "
        fileprivate var isCertain: Bool { read >= 20 && fades && known * 10 >= read * 9 && hasWords }
        fileprivate var isBeaten = false
        /// How much is left between two letters, compared with the letters themselves. Throb swells and fades, other modes go on.
        private var between: Float = 0, gaps = 0, last: (frame: Int, all: Float) = (-99, 0)
        /// In recordings, and in signals that can just be read, 0.43 of the strength is left at most, and 0.27 in the quick kinds with their softer edges. In other modes it's 0.75 and more.
        private var fades: Bool { gaps >= 5 && between < Float(gaps) * (format.baud > 3 ? 0.35 : 0.6) }
        var isText: Bool { read >= 10 && sum.isGood && fades && !isBeaten && known * 10 >= read * 9 && hasWords }
        /// How often each letter came so far, also of those taken away already.
        private var often: [Character: Int] = [:]
        /// In every language half of all letters are among the same dozen, and there are more letters than digits. The tones of other modes don't care.
        private var hasWords: Bool { let all = often.values.reduce(0, +); return often.count >= 5 && all * 5 >= solid * 3 && often.reduce(0) { $0 + ("ETAOINSRHLDCU".contains($1.key) ? $1.value : 0) } * 20 >= all * 9 }
        var facts: (share: Float, height: Float) { (sum.share, sum.height) }
        fileprivate init(_ f: Format, _ s: Spectrum, place: Int, next: Int) { format = f; spectrum = s; self.place = place; self.next = next; start = s.time(next); heard = start }

        fileprivate func advance() {
            while next + 1 < spectrum.end, !isOver {
                guard next - 1 >= spectrum.first else { next += 8; continue }
                let l = spectrum.look(format, place, next); var one = Sum(); one.add(l); recent.add(l, keeping: 0.75)
                if one.height > Throb.height - 0.8, one.share > 0.4 {
                    if abs(next - 8 - last.frame) < 3, next - 4 >= spectrum.first { between += min(2, 2 * spectrum.look(format, place, next - 4).all / max(l.all + last.all, 1e-20)); gaps += 1 }
                    last = (next, l.all); weak = 0; heard = spectrum.time(next + 8); sum.add(l); let c = Throb.character(code(l, format), format); read += 1; if c != Throb.unknown { known += 1 }; if c.isLetter { often[c, default: 0] += 1 }
                    if c != " ", c != Throb.idle { solid += 1; if c == previous { twice += 1 } }; previous = c
                    letters.append(Typing.Letter(character: c == Throb.idle ? " " : c, time: spectrum.time(next), quality: min(1, one.share)))
                } else { weak += 1; letters.append(Typing.Letter(character: " ", time: spectrum.time(next), quality: 0)); if weak > 4 { isOver = true } }
                // Follows it if its clock or its frequency wander.
                for (k, (p, t)) in [(0, -1), (0, 1), (-1, 0), (1, 0), (0, 0)].enumerated() where place + p >= 0 && place + p + Int(Double(format.tones) * format.space / spectrum.bin) < spectrum.wide { sides[k].add(spectrum.look(format, place + p, next + t), keeping: 0.85) }
                next += 8
                if let best = (0..<4).max(by: { sides[$0].tones < sides[$1].tones }), sides[best].share > 1.03 * sides[4].share, sides[best].height > sides[4].height { if best < 2 { next += best == 0 ? -1 : 1 } else { place += best == 2 ? -1 : 1 }; sides = [Sum](repeating: Sum(), count: 5) }
            }
        }
    }
    /// One tone alone, or two.
    private static func code(_ l: (a: Int, b: Int, tones: Float, all: Float, noise: Float, second: Float), _ f: Format) -> Int { 1 << l.a | (!f.isX && l.second < 0.22 ? 0 : 1 << l.b) }

    // MARK: Everybody

    final class Band: TypingBand {
        private let range: ClosedRange<Double>, spectra: [Spectrum]
        /// Which share the two strongest tones had in the last steps, noise and all, for each format, each eighth of a step and each place.
        private var rough: [[[Float]]], counted = [0, 0, 0]
        private(set) var stations: [Station] = []
        var everybody: [TypingStation] { stations.filter { range.contains($0.hz) } }
        /// So many steps have to be there before anything is read. Only then have most of the tones been used, and the place is certain.
        private static let least = 14
        /// In noise the two strongest have 0.3 of everything.
        private static let worth: Float = 0.42

        /// `rate` has to be 12,000. The range is that of the middle of a station.
        init(rate: Double, in range: ClosedRange<Double>) {
            self.range = range; let s = Throb.speeds.map { Spectrum($0 / Throb.longer, rate: rate, in: max(20, range.lowerBound - 160)...(range.upperBound + 160)) }; spectra = s
            rough = (0..<6).map { [[Float]](repeating: [Float](repeating: 0, count: max(0, s[$0 / 2].wide - Int(Double(Throb.formats[$0].tones) * Throb.formats[$0].space / s[$0 / 2].bin) - 1)), count: 8) }
        }
        func process(_ new: [Float]) {
            for (k, s) in spectra.enumerated() {
                s.take(new)
                for t in stations where !t.isOver && t.spectrum === s { t.advance() }
                while counted[k] < s.end {
                    if counted[k] >= s.first { let o = counted[k] % 8; for j in [2 * k, 2 * k + 1] { rough[j][o] = vDSP.add(multiplication: (rough[j][o], 0.9), multiplication: (s.shares(Throb.formats[j], rough[j][o].count, counted[k]), 0.1)) } }
                    counted[k] += 1; if counted[k] % 8 == 0 { search(k) }
                }
            }
            for s in stations where !s.isOver {
                s.isBeaten = stations.contains { $0 !== s && abs($0.hz - s.hz) < 100 && $0.heard > s.start && $0.start < s.heard && $0.score > s.score && Double($0.read) / $0.format.baud > 0.5 * Double(s.read) / s.format.baud }
            }
        }
        func finish() { for s in stations where !s.isOver { s.isOver = true } }
        func clean(at now: Double) { stations.removeAll { $0.isOver && ($0.letters.isEmpty || !range.contains($0.hz)) } }

        private func search(_ k: Int) {
            let s = spectra[k]; guard counted[k] > 8 * (Self.least + 1) else { return }
            for j in [2 * k, 2 * k + 1] {
                let f = Throb.formats[j], near = Int(f.space / s.bin / 2); var all: [(place: Int, eighth: Int, share: Float)] = []
                for o in 0..<8 {
                    // A close look only where it could be something, at the best place of each neighbourhood.
                    let row = rough[j][o], newest = counted[k] - 1 - (counted[k] - 1 - o + 8) % 8
                    for p in row.indices where row[p] > Self.worth && row[p] >= row[max(0, p - near)...min(row.count - 1, p + near)].max()! {
                        var sum = Sum(), at = newest; for _ in 0..<Self.least where at >= s.first { sum.add(s.look(f, p, at)); at -= 8 }
                        if sum.isGood { all.append((p, o, sum.share)) }
                    }
                }
                for a in all.sorted(by: { $0.share > $1.share }) {
                    let hz = Double(s.low + a.place) * s.bin + Double(f.tones / 2) * f.space
                    // A fast kind may be what a slow one looks like. So each looks for itself, and what is read tells which was right.
                    let near = stations.filter { !$0.isOver && $0.format == f && abs($0.hz - hz) < 100 }; guard !near.contains(where: \.isCertain) else { continue }
                    // Back to where it began. A steady tone and Morse code are always the same, but letters aren't.
                    let newest = counted[k] - 1 - (counted[k] - 1 - a.eighth + 8) % 8; var at = newest, codes: Set<Int> = [], bad = 0, begin = at, some = 0
                    while at >= s.first + 1, bad < 2 { let l = s.look(f, a.place, at); var one = Sum(); one.add(l); if one.height > Throb.height - 0.8, one.share > 0.4 { bad = 0; begin = at; some += 1; codes.insert(Throb.code(l, f)) } else { bad += 1 }; at -= 8 }
                    guard some >= Self.least, codes.count > 4 else { continue }
                    // Some tones beside, most of them still fit, but many of them are no letters.
                    let g = Int((f.space / s.bin).rounded()); var best = (place: a.place, share: Float(0), sense: Float(0))
                    for shift in -5...5 {
                        let p = a.place + shift * g; guard rough[j][0].indices.contains(p) else { continue }
                        var sum = Sum(), known = 0; for t in stride(from: begin, through: newest, by: 8) { let l = s.look(f, p, t); sum.add(l); if Throb.character(Throb.code(l, f), f) != Throb.unknown { known += 1 } }
                        let sense = sum.share * Float(known) / max(1, sum.count); if sense > best.sense { best = (p, sum.share, sense) }
                    }
                    guard near.allSatisfy({ abs($0.place - best.place) > 2 && best.sense > 1.1 * $0.sense }) else { continue }
                    // Half a step later there has to be something of two letters, or it's another mode, or the same one slower.
                    var half = Sum(); for t in stride(from: begin + 4, to: newest, by: 8) { half.add(s.look(f, best.place, t)) }
                    guard half.share < 0.95 * best.share else { continue }
                    stations.removeAll { s in near.contains { $0 === s } }
                    let last = stations.filter { $0.format == f && abs($0.hz - hz) < 100 }.map(\.heard).max() ?? 0; while s.time(begin) < last - 0.01 { begin += 8 }
                    let t = Station(f, s, place: best.place, next: begin); t.advance(); stations.append(t)
                }
            }
        }
    }

    // MARK: Sending, for the tests

    static func sound(_ text: String, hz: Double, _ f: Format = formats[2], rate: Double) -> [Float] {
        let all = [idle, idle, idle, idle] + Array(text.uppercased()) + [idle, idle], n = Int((rate / f.baud).rounded())
        return all.enumerated().flatMap { i, c -> [Float] in
            let set = tones(c, f, isOdd: i % 2 == 1) ?? 0, some = (0..<f.tones).filter { set >> $0 & 1 == 1 }
            return (0..<n).map { k in
                let t = Double(k) / Double(n), edge = f.baud > 3 ? 0.5 : 0.25, part = min(t, 1 - t) / edge, high = part >= 1 ? 1 : (1 - cos(.pi * part)) / 2, at = Double(i * n + k) / rate
                return some.reduce(Float(0)) { $0 + Float(high * sin((2 * .pi * (hz + Double($1 - f.tones / 2) * f.space) * at).truncatingRemainder(dividingBy: 2 * .pi))) } / Float(Double(max(1, some.count)).squareRoot())
            }
        }
    }
}
