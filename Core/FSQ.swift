import Accelerate
import Foundation

/// FSQ, for short sentences to each other: 33 tones, one at a time, and every letter is how far the next tone is from the last one.
/// Written after the description by Con Wassilieff (ZL2AFP) and Murray Greenman (ZL1BPU), who made it.
enum FSQ {
    static let step = 8.7890625, tones = 33

    // MARK: Letters

    /// What a number means alone, and what it means with 29, 30 or 31 after it.
    private static let alone = Array(" abcdefghijklmnopqrstuvwxyz.\n"), capitals = Array("@ABCDEFGHIJKLMNOPQRSTUVWXYZ,?"), digits = Array("~1234567890!\"#$%&'()*+-/:;<>"), signs = Array("=[\\]^_{|}`")
    /// Says that the sentence is over.
    static let over: Character = "\u{8}"
    private static func character(_ a: Int, _ b: Int) -> Character? {
        if b == 31, a == 27 { return over }
        let table = [capitals, digits, signs][b - 29]
        return table.indices.contains(a) ? table[a] : nil
    }
    /// The numbers for a text.
    static func codes(_ text: String) -> [Int] {
        text.flatMap { c -> [Int] in
            if c == over { return [27, 31] }
            if let i = alone.firstIndex(of: c) { return [i] }
            for (k, table) in [capitals, digits, signs].enumerated() { if let i = table.firstIndex(of: c) { return [i, 29 + k] } }
            return []
        }
    }
    /// Two digits that are sent after the own call sign, so that everybody can tell whether they read it right.
    static func check(_ call: String) -> String {
        var c: UInt8 = 0
        for b in call.utf8 { c ^= b; for _ in 0..<8 { c = c & 128 > 0 ? c << 1 ^ 7 : c << 1 } }
        return String(format: "%02x", c)
    }

    // MARK: Hearing

    /// How strong every frequency was, 47 times a second.
    fileprivate final class Spectrum {
        static let size = 2_048, full = 4_096, hop = 256, rate = 12_000.0, bin = rate / Double(full)
        /// Four tones are twelve of these.
        static let each = 3
        let low: Int, wide: Int
        private let dft = try! vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        private let shape = (0..<size).map { Float(sin(.pi * (Double($0) + 0.5) / Double(size))) }, none = [Float](repeating: 0, count: full), pad = [Float](repeating: 0, count: full - size)
        private var sound: [Float] = []
        /// Amplitudes, and the sum of the power up to each place.
        private(set) var frames: [(heights: [Float], sums: [Float])] = [], first = 0
        var end: Int { first + frames.count }
        init(_ range: ClosedRange<Double>) { low = Int(range.lowerBound / Self.bin); wide = Int(range.upperBound / Self.bin) - low }
        /// When the middle of a frame was, in seconds.
        static func time(_ frame: Int) -> Double { Double(frame * hop + size / 2) / rate }

        func take(_ new: [Float]) {
            sound += new; var at = 0
            while at + Self.size <= sound.count {
                let (r, i) = dft.transform(real: vDSP.multiply(Array(sound[at..<(at + Self.size)]), shape) + pad, imaginary: none), span = low..<(low + wide)
                let power = vDSP.add(vDSP.square(r[span]), vDSP.square(i[span])); var sums = [Float](repeating: 0, count: wide + 1)
                for k in 0..<wide { sums[k + 1] = sums[k] + power[k] }
                frames.append((vForce.sqrt(power), sums)); at += Self.hop
            }
            sound.removeFirst(at)
        }
        func forget(before frame: Int) { let n = min(max(0, frame - first), frames.count); frames.removeFirst(n); first += n }
        /// What to multiply with, so that noise has about 1 everywhere.
        func scale(_ frame: Int, _ from: Int, _ count: Int) -> Float { let s = frames[frame - first].sums; return 1 / max((s[from + count] - s[from]) / Float(count), 1e-18).squareRoot() }
    }

    /// Finds the likeliest tones behind what was heard (Viterbi). It doesn't need to know how long each tone lasts, as long as it isn't too short.
    fileprivate final class Path {
        /// The shortest tone in frames, how long to wait until it's certain, and what a change has to bring.
        static let least = 5, depth = 60, change: Float = 6
        let from: Int, count: Int
        private var score: [Float], since: [Int], ends: [(bin: Int, since: Int)] = [], begin: Int, next: Int, done: Int
        /// Tones that are certain now, with their first and last frame.
        var found: [(bin: Int, first: Int, last: Int)] = []
        /// Listens to some of the places, from a frame on.
        init(_ places: Range<Int>, at frame: Int) { from = places.lowerBound; count = places.count; score = [Float](repeating: 0, count: count); since = [Int](repeating: frame, count: count); begin = frame; next = frame; done = frame - 1 }

        func take(_ s: Spectrum) {
            while next < s.end {
                var top = -Float.infinity, which = 0
                for b in 0..<count where next - since[b] >= Self.least && score[b] > top { top = score[b]; which = b }
                // ends[i] belongs to frame begin + i: the best tone that could have been the last one up to there.
                if next > begin { ends.append((which, since[which])) }
                let heights = s.frames[next - s.first].heights, scale = s.scale(next, from, count), start = top - Self.change; var most = -Float.infinity
                for b in 0..<count {
                    if start > score[b] { score[b] = start; since[b] = next }
                    score[b] += heights[from + b] * scale; most = max(most, score[b])
                }
                for b in 0..<count { score[b] -= most }
                next += 1
                if next % 8 == 0 { settle(Self.depth) }
            }
        }
        /// Goes back to where everything is certain.
        func settle(_ depth: Int) {
            guard next - begin > Self.least else { return }
            var b = score.indices.max { score[$0] < score[$1] }!, first = since[b], last = next - 1, all: [(bin: Int, first: Int, last: Int)] = []
            while last > done {
                if last <= next - 1 - depth { all.append((from + b, max(first, done + 1), last)) }
                guard first > begin, first - 1 > done else { break }
                last = first - 1; (b, first) = ends[last - begin]
            }
            if let end = all.first?.last { found += all.reversed(); done = end }
            let old = min(done - begin - Self.depth, ends.count - 1)
            if old > 400 { ends.removeFirst(old); begin += old }
        }
    }

    /// Makes letters of tones.
    fileprivate struct Speller {
        private var last: Double?, waiting: (code: Int, frame: Int)?
        mutating func take(_ t: (bin: Int, first: Int, last: Int)) -> (character: Character, frame: Int)? {
            guard let before = last else { last = Double(t.bin); return nil }
            let far = Int(((Double(t.bin) - before) / Double(Spectrum.each)).rounded())
            // The same tone never comes twice. It was interrupted, or went a little beside.
            last = Double(t.bin); if far == 0 { return nil }
            let code = (far - 1 + 2 * FSQ.tones) % FSQ.tones
            defer { waiting = code < 29 ? (code, t.first) : nil }
            guard let w = waiting else { return nil }
            return (code < 29 ? alone[w.code] : code < 32 ? FSQ.character(w.code, code) : nil).map { ($0, w.frame) }
        }
        /// Nothing more will come.
        mutating func rest() -> (character: Character, frame: Int)? { defer { waiting = nil }; return waiting.map { (alone[$0.code], $0.frame) } }
    }

    // MARK: Everybody

    final class Station: TypingStation {
        let kind = Message.Kind.fsq, start: Double, from: String
        var addressed: (from: String, to: String?)? { (from, to) }
        fileprivate(set) var to: String?, hz: Double, heard: Double, isOver = false
        var letters: [Typing.Letter] = []
        fileprivate let path: Path
        fileprivate var speller = Speller(), header = "", isReading = false, address: String? = "", level: Float = 3
        /// The lowest and the highest place used so far.
        fileprivate var lowest = Int.max, highest = Int.min
        fileprivate init(_ call: String, _ p: Path, hz: Double, start: Double) { from = call.uppercased(); path = p; self.hz = hz; self.start = start; heard = start }
    }

    /// Listens at all places between two frequencies at once. A sentence counts once the two digits after a call sign are right.
    final class Band: TypingBand {
        private let spectrum: Spectrum, range: ClosedRange<Double>
        private var places: [(path: Path, speller: Speller, text: [(character: Character, frame: Int)])]
        private(set) var stations: [Station] = []
        var everybody: [TypingStation] { stations.filter { range.contains($0.hz) } }
        /// How much a tone has to stand out on average. Noise reaches less, even where it's strongest.
        static let least: Float = 2

        /// `rate` has to be 12,000. The range is that of the middle between a station's tones.
        init(rate: Double, in range: ClosedRange<Double>) {
            let half = Double(FSQ.tones / 2) * step + 5, s = Spectrum((range.lowerBound - half)...(range.upperBound + half)), each = (FSQ.tones + 4) * Spectrum.each, last = s.wide - each      // a little wider, because they don't begin at every tone
            spectrum = s; self.range = range; places = stride(from: 0, through: max(0, last), by: 12).filter { $0 + each <= s.wide }.map { (Path($0..<($0 + each), at: 0), Speller(), []) }
        }

        func process(_ sound: [Float]) {
            spectrum.take(sound)
            for s in stations where !s.isOver { read(s) }
            for i in places.indices { listen(i) }
            spectrum.forget(before: spectrum.end - 900)
        }
        func finish() { for s in stations where !s.isOver { s.path.settle(0); read(s); if let l = s.speller.rest() { tell(s, l) }; s.isOver = true } }
        func clean(at now: Double) { stations.removeAll { $0.isOver && ($0.letters.isEmpty || !range.contains($0.hz)) } }

        private func listen(_ i: Int) {
            places[i].path.take(spectrum)
            for t in places[i].path.found {
                guard let l = places[i].speller.take(t) else { continue }
                places[i].text.append(l); if places[i].text.count > 40 { places[i].text.removeFirst() }
                if let from = Self.header(places[i].text.map(\.character)) { begin(places[i].text[from].frame, t, places[i].path) }
            }
            places[i].path.found = []
        }
        /// Where a sentence begins whose checksum has just arrived: a new line, the call sign, a colon and two digits.
        private static func header(_ text: [Character]) -> Int? {
            guard text.count > 6, text[text.count - 3] == ":", let line = text.lastIndex(of: "\n"), line < text.count - 3 else { return nil }
            let call = text[(line + 1)..<(text.count - 3)]
            guard call.count > 2, call.count < 21, call.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "/" || $0 == "-") }), check(String(call)) == String(text.suffix(2)) else { return nil }
            return line
        }
        /// Reads it once more from its beginning, at all places where its tones can be.
        private func begin(_ frame: Int, _ now: (bin: Int, first: Int, last: Int), _ p: Path) {
            let time = Spectrum.time(frame), middle = Spectrum.bin * Double(spectrum.low + p.from + p.count / 2)
            guard !stations.contains(where: { abs($0.start - time) < 1.5 && abs($0.hz - middle) < 300 }) else { return }
            let path = Path(max(0, p.from - 24)..<min(spectrum.wide, p.from + p.count + 24), at: max(spectrum.first, frame - 30)); path.take(spectrum)
            var speller = Speller(), text: [Character] = []
            for t in path.found { if let l = speller.take(t) { text.append(l.character); if let line = Self.header(text) {
                let s = Station(String(text[(line + 1)..<(text.count - 3)]), path, hz: middle, start: time)
                s.speller = Speller(); stations.append(s); read(s)
                return
            } } }
        }
        private func read(_ s: Station) {
            s.path.take(spectrum)
            for t in s.path.found where !s.isOver {
                // How well this tone stood out.
                let frames = (t.first...t.last).filter { $0 >= spectrum.first }
                let level = frames.reduce(Float(0)) { $0 + spectrum.frames[$1 - spectrum.first].heights[t.bin] * spectrum.scale($1, s.path.from, s.path.count) } / Float(max(1, frames.count))
                s.level += (level - s.level) * min(0.5, Float(frames.count) / 60)
                if s.level < Self.least, s.isReading { s.isOver = true; break }
                if let l = s.speller.take(t) { tell(s, l) }
                s.heard = Spectrum.time(t.last)
                if level > 2.5 { s.lowest = min(s.lowest, t.bin); s.highest = max(s.highest, t.bin); s.hz = Spectrum.bin * (Double(spectrum.low) + Double(s.lowest + s.highest) / 2) }
            }
            s.path.found = []
        }
        private func tell(_ s: Station, _ l: (character: Character, frame: Int)) {
            guard s.isReading else {
                // What noise said before the call sign goes away, and so do the two digits.
                s.header.append(l.character)
                let all = Array(s.header)
                if let line = Self.header(all) { s.isReading = true; s.letters = all[(line + 1)..<(all.count - 2)].map { Typing.Letter(character: $0, time: s.start, quality: 1) } }
                return
            }
            if l.character == over { s.isOver = true; return }
            if let a = s.address { if l.character.isLetter || l.character.isNumber || "/-".contains(l.character) { s.address = a + String(l.character) } else { s.to = ["", "cqcqcq", "allcall"].contains(a.lowercased()) ? nil : a.uppercased(); s.address = nil } }
            s.letters.append(Typing.Letter(character: l.character, time: Spectrum.time(l.frame), quality: min(1, s.level / 5)))
        }
    }

    // MARK: Sending, for the tests

    /// A sentence as FSQCall sends it.
    static func sentence(_ call: String, _ rest: String) -> String { " \n" + call + ":" + check(call) + rest + "  " + String(over) + "  " }
    static func sound(_ text: String, hz: Double, baud: Double = 3.90625, rate: Double) -> [Float] {
        var tone = 0, all = [0], phase = 0.0
        for c in codes(text) { tone = (tone + c + 1) % tones; all.append(tone) }
        return (0..<Int(Double(all.count) / baud * rate)).map { i in
            phase += 2 * .pi * (hz + Double(all[min(all.count - 1, Int(Double(i) / rate * baud))] - tones / 2) * step) / rate
            return Float(sin(phase.truncatingRemainder(dividingBy: 2 * .pi)))
        }
    }
}
