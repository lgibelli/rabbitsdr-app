import Accelerate
import Foundation

/// Digital voice on the ham bands: DMR, D-STAR and Yaesu System Fusion. The voice itself is packed with a code that belongs to
/// one company, so it can't be played. But each kind sends a fixed pattern of symbols at fixed moments, and a few things
/// around the voice are written plainly.
enum DigitalVoice {
    enum Kind: String, Codable, CaseIterable {
        case dmr = "DMR", dstar = "D-STAR", fusion = "Fusion"
        var full: String { self == .fusion ? "Yaesu System Fusion" : rawValue }
    }

    /// What was understood on one frequency.
    struct Heard: Codable, Equatable {
        var kind: Kind
        /// DMR and D-STAR: whether a repeater sent it, or a radio straight to others. Nil when that can't be told.
        var repeater: Bool?
        /// DMR: which of the repeaters around, from 0 to 15. A radio only talks to a repeater of its own colour.
        var colour: Int?
        /// D-STAR: the repeater, the one who speaks, and the text that person set in the radio.
        var via: String?, speaker: String?, note: String?

        /// With whatever this doesn't know taken from what was heard before.
        func adding(_ old: Heard?) -> Heard {
            guard let old, old.kind == kind else { return self }
            return Heard(kind: kind, repeater: repeater ?? old.repeater, colour: colour ?? old.colour, via: via ?? old.via, speaker: speaker ?? old.speaker, note: note ?? old.note)
        }
        var summary: String {
            var parts = ["Digital voice, \(kind.full)"]
            if repeater == true { parts.append(via.map { "from the repeater \($0)" } ?? "from a repeater") } else if repeater == false { parts.append("radio to radio") }
            if let colour { parts.append("colour code \(colour)") }
            if let speaker { parts.append("\(speaker) speaking") }
            return parts.joined(separator: ", ") + (note.map { ": “\($0)”" } ?? "")
        }
    }

    /// Everything is looked at 24,000 times a second, five times for each symbol.
    static let rate = 24_000.0, each = 5
    /// How far apart the patterns come, in samples: DMR every 30 ms, Fusion every 100 ms and D-STAR every 420 ms.
    static func period(_ k: Kind) -> Int { switch k { case .dmr: 720; case .fusion: 2_400; case .dstar: 10_080 } }

    // MARK: The patterns

    enum Sync: CaseIterable {
        /// DMR sent by a repeater, by a radio to a repeater, and by radios to each other on either of the two turns.
        case base, mobile, direct1, direct2, fusion, dstar
        var kind: Kind { self == .fusion ? .fusion : self == .dstar ? .dstar : .dmr }
        /// For DMR, the pattern before speech. Before anything else it's the same turned upside down.
        var symbols: [Float] {
            switch self {
            case .base: levels(0x755F_D7DF_75F7, bits: 48)
            case .mobile: levels(0x7F7D_5DD5_7DFD, bits: 48)
            case .direct1: levels(0x5D57_7F77_57FF, bits: 48)
            case .direct2: levels(0x7DFF_D5F5_5D5F, bits: 48)
            case .fusion: levels(0xD4_71C9_634D, bits: 40)
            case .dstar: DStar.sync.map { $0 ? 1 : -1 }
            }
        }
    }
    /// Two bits for each of four levels.
    static func levels(_ value: UInt64, bits: Int) -> [Float] { stride(from: bits - 2, through: 0, by: -2).map { level(Int(value >> UInt64($0) & 3)) } }
    static func level(_ dibit: Int) -> Float { [1, 3, -1, -3][dibit] }
    static func dibit(_ level: Float) -> Int { level > 2 ? 1 : level > 0 ? 0 : level > -2 ? 2 : 3 }

    // MARK: Sending, for the demo and the tests

    /// How far the frequency is from the middle, in hertz, at `rate` samples a second, for symbols sent 4,800 a second.
    /// DMR and Fusion smooth the steps between four levels, D-STAR between two.
    static func deviation(_ symbols: [Float], kind: Kind, rate: Double = Rate.audio) -> [Float] {
        let n = Int(rate / 4_800)
        var impulses = [Float](repeating: 0, count: symbols.count * n)
        if kind == .dstar {
            for (k, s) in symbols.enumerated() { for i in 0..<n { impulses[k * n + i] = s * 1_200 } }
            return smoothed(impulses, Self.gaussian(sigma: 0.276 * Double(n)))
        }
        for (k, s) in symbols.enumerated() { impulses[k * n + n / 2] = s * 648 }
        return smoothed(impulses, Self.rootRaisedCosine(n))
    }
    private static func smoothed(_ x: [Float], _ h: [Float]) -> [Float] {
        let pad = [Float](repeating: 0, count: h.count / 2), y = vDSP.convolve(pad + x + pad, withKernel: h)
        return Array(y.prefix(x.count))
    }
    /// Normalised so that a long run of one level gives that level.
    private static func rootRaisedCosine(_ n: Int, rolloff a: Double = 0.2, span: Int = 8) -> [Float] {
        let h = (-span * n...span * n).map { i -> Double in
            let t = Double(i) / Double(n)
            if t == 0 { return 1 - a + 4 * a / .pi }
            if abs(abs(t) - 1 / (4 * a)) < 1e-9 { return a / 2.squareRoot() * ((1 + 2 / .pi) * sin(.pi / (4 * a)) + (1 - 2 / .pi) * cos(.pi / (4 * a))) }
            return (sin(.pi * t * (1 - a)) + 4 * a * t * cos(.pi * t * (1 + a))) / (.pi * t * (1 - (4 * a * t) * (4 * a * t)))
        }
        let sum = h.reduce(0, +) / Double(n)
        return h.map { Float($0 / sum / Double(n)) }
    }
    private static func gaussian(sigma: Double) -> [Float] {
        let reach = Int((sigma * 4).rounded(.up)), h = (-reach...reach).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }, sum = h.reduce(0, +)
        return h.map { Float($0 / sum) }
    }

    /// Random symbols of four levels, the same each time for the same seed.
    static func noise(_ count: Int, seed: inout UInt64, levels four: Bool = true) -> [Float] {
        (0..<count).map { _ in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let r = Int(seed >> 33)
            return four ? level(r & 3) : r & 1 == 1 ? 1 : -1
        }
    }

    /// A DMR repeater: speech on one turn, and on the other the pattern for "nothing to send", which tells its colour.
    static func dmrRepeater(colour: Int, bursts: Int, seed s: UInt64 = 1) -> [Float] {
        var seed = s, out: [Float] = []
        for b in 0..<bursts {
            out += noise(12, seed: &seed)          // who may send next, shared by both turns
            if b % 2 == 0 { out += voiceBurst(b / 2 % 6 == 0 ? Sync.base.symbols : nil, &seed) } else { out += dataBurst(Sync.base.symbols, colour: colour, type: 9, &seed) }
        }
        return out
    }
    /// A radio talking: it sends every other turn only, and nothing in between. The header and the end say who speaks to whom.
    static func dmrRadio(colour: Int, sync: Sync = .mobile, superframes: Int, seed s: UInt64 = 2) -> [Float?] {
        var seed = s, out: [Float?] = []
        func gap() { out += [Float?](repeating: nil, count: 144 - 132) + [Float?](repeating: nil, count: 144) }
        out += dataBurst(sync.symbols, colour: colour, type: 1, &seed).map { $0 }; gap()
        for k in 0..<superframes * 6 { out += voiceBurst(k % 6 == 0 ? sync.symbols : nil, &seed).map { $0 }; gap() }
        out += dataBurst(sync.symbols, colour: colour, type: 2, &seed).map { $0 }; gap()
        return out
    }
    private static func voiceBurst(_ sync: [Float]?, _ seed: inout UInt64) -> [Float] { noise(54, seed: &seed) + (sync ?? noise(24, seed: &seed)) + noise(54, seed: &seed) }
    /// Next to the pattern, the colour and the kind of data, with protection that isn't checked here.
    private static func dataBurst(_ sync: [Float], colour: Int, type: Int, _ seed: inout UInt64) -> [Float] {
        let slot = [colour >> 2, colour & 3, type >> 2, type & 3].map(level) + noise(1, seed: &seed)
        return noise(49, seed: &seed) + slot + sync.map { -$0 } + noise(54, seed: &seed)
    }
    /// Fusion: a frame of 100 ms that begins with its pattern.
    static func fusion(frames: Int, seed s: UInt64 = 3) -> [Float] {
        var seed = s
        return (0..<frames).flatMap { _ in Sync.fusion.symbols + noise(460, seed: &seed) }
    }
}

/// What is sent next to the voice in D-STAR: a pattern every 21 frames, and the slow data in between.
enum DStar {
    static let sync: [Bool] = Array("101010101011010001101000").map { $0 == "1" }
    static let scramble: [UInt8] = [0x70, 0x4F, 0x93]
    static let frameBits = 96, voiceBits = 72

    /// The 41 bytes that begin each transmission: flags, the two repeaters, to whom, who, and a check.
    struct Header: Equatable {
        var flags: [UInt8] = [0, 0, 0], second = "DIRECT", first = "DIRECT", to = "CQCQCQ", me = "", note = ""
        var bytes: [UInt8] {
            func field(_ s: String, _ n: Int) -> [UInt8] { Array((s + String(repeating: " ", count: n)).utf8.prefix(n)) }
            let body = flags + field(second, 8) + field(first, 8) + field(to, 8) + field(me, 8) + field(note, 4), c = DStar.check(body)
            return body + [UInt8(c & 0xFF), UInt8(c >> 8)]
        }
        init(flags: [UInt8] = [0, 0, 0], second: String = "DIRECT", first: String = "DIRECT", to: String = "CQCQCQ", me: String, note: String = "") {
            self.flags = flags; self.second = second; self.first = first; self.to = to; self.me = me; self.note = note
        }
        init?(_ b: [UInt8]) {
            guard b.count == 41, DStar.check(Array(b[..<39])) == UInt16(b[39]) | UInt16(b[40]) << 8 else { return nil }
            func text(_ r: Range<Int>) -> String? { b[r].allSatisfy { (0x20...0x7E).contains($0) } ? String(decoding: b[r], as: UTF8.self).trimmingCharacters(in: .whitespaces) : nil }
            guard let s = text(3..<11), let f = text(11..<19), let t = text(19..<27), let m = text(27..<35), let n = text(35..<39) else { return nil }
            flags = Array(b[0..<3]); second = s; first = f; to = t; me = m; note = n
        }
        /// Through a repeater, both repeater fields hold its call sign.
        var isDirect: Bool { first == "DIRECT" || first.isEmpty }
    }

    /// CRC-16 as D-STAR uses it: CCITT, from the lowest bit, starting with all ones, turned over at the end.
    static func check(_ bytes: [UInt8]) -> UInt16 {
        var c: UInt16 = 0xFFFF
        for b in bytes { c ^= UInt16(b); for _ in 0..<8 { c = c & 1 == 1 ? c >> 1 ^ 0x8408 : c >> 1 } }
        return ~c
    }

    /// The bits of a transmission: what precedes the header, the header itself as noise, then frames of voice with the slow data.
    /// The text comes first, then the header again, then filling.
    static func bits(header: Header, note: String, superframes: Int, seed s: UInt64 = 4) -> [Float] {
        var seed = s
        var blocks: [[UInt8]] = []
        let text = Array((note + String(repeating: " ", count: 20)).utf8.prefix(20))
        for k in 0..<4 { blocks.append([0x40 | UInt8(k)] + text[k * 5..<k * 5 + 5]) }
        var h = header.bytes
        while !h.isEmpty { let part = Array(h.prefix(5)); h.removeFirst(part.count); blocks.append([0x50 | UInt8(part.count)] + part + [UInt8](repeating: 0x66, count: 5 - part.count)) }
        var out: [Float] = [Float](repeating: 0, count: 64).enumerated().map { $0.offset % 2 == 0 ? 1 : -1 } + DigitalVoice.noise(15 + 660, seed: &seed, levels: false)
        // Two frames carry a block of six bytes, ten blocks between two patterns.
        var next = 0
        for _ in 0..<superframes {
            for frame in 0..<21 {
                out += DigitalVoice.noise(voiceBits, seed: &seed, levels: false)
                if frame == 0 { out += sync.map { $0 ? 1 : -1 }; continue }
                let six = next < blocks.count ? blocks[next] : [UInt8](repeating: 0x66, count: 6), half = (frame - 1) % 2
                if half == 1 { next += 1 }
                for (i, byte) in six[half * 3..<half * 3 + 3].enumerated() { let b = byte ^ scramble[i]; for j in 0..<8 { out.append(b >> j & 1 == 1 ? 1 : -1) } }
            }
        }
        return out
    }
}

/// Finds the patterns of digital voice in what an FM receiver hears, and reads what is written plainly around them.
final class DigitalEar {
    private struct Template { let sync: DigitalVoice.Sync, shape: [Float], symbols: [Float], size: Float }
    private struct Hit { let sync: DigitalVoice.Sync, at: Int, gain: Float, middle: Float; var colour: Int? = nil }
    private static let templates: [Template] = DigitalVoice.Sync.allCases.map { s in
        let symbols = s.symbols
        // Smoothed like a sender does.
        var shape = DigitalVoice.deviation(symbols, kind: s.kind, rate: DigitalVoice.rate).map { $0 / 1_000 }
        shape = vDSP.add(-vDSP.mean(shape), shape)
        return Template(sync: s, shape: shape, symbols: symbols, size: vDSP.sumOfSquares(shape).squareRoot())
    }
    private static let longest = templates.map(\.shape.count).max()!, near = 10, enough: Float = 0.75

    private let half = FIR(lowpass(cutoff: 4_000, rate: Rate.audio, taps: 31), by: 2)
    /// What was heard, and the number of the sample `x[0]` is since the beginning.
    private var x: [Float] = [], first = 0
    /// Patterns are looked for up to here.
    private var done = 0
    private var hits: [Hit] = []
    private var stars: [Hit] = [], text: [Int: [UInt8]] = [:], header: [UInt8] = []
    /// Read from D-STAR's slow data, perhaps before the patterns have proved that it is D-STAR.
    private var note: String?, sender: DStar.Header?
    private(set) var heard: DigitalVoice.Heard?

    /// The sound before its loudness is evened out, 48,000 times a second.
    func hear(_ plain: [Float]) {
        x += half(plain)
        if first + x.count - done >= 12_000 { search() }
    }
    /// Looks at what is left, at the end of a visit.
    func finish() { search(to: first + x.count) }

    private func search(to last: Int? = nil) {
        let end = first + x.count, from = max(first, done - Self.longest - Self.near), upTo = last ?? end - Self.longest - Self.near
        guard upTo > done else { return }
        let part = Array(x[(from - first)...]), squares = vDSP.multiply(part, part)
        var sums: [Double] = [0], sumSquares: [Double] = [0]
        sums.reserveCapacity(part.count + 1); sumSquares.reserveCapacity(part.count + 1)
        for i in part.indices { sums.append(sums[i] + Double(part[i])); sumSquares.append(sumSquares[i] + Double(squares[i])) }
        for t in Self.templates {
            let n = t.shape.count, c = vDSP.correlate(part, withKernel: t.shape)
            var score = [Float](repeating: 0, count: c.count)
            for i in c.indices {
                let mean = (sums[i + n] - sums[i]) / Double(n), spread = sumSquares[i + n] - sumSquares[i] - mean * mean * Double(n)
                score[i] = spread > 1e-12 ? c[i] / (t.size * Float(spread.squareRoot())) : 0
            }
            for i in score.indices where abs(score[i]) >= Self.enough {
                let at = from + i
                guard at > done, at <= upTo, i >= Self.near, i + Self.near < score.count || last != nil else { continue }
                guard i + Self.near < score.count else { continue }
                guard (i - Self.near...i + Self.near).allSatisfy({ abs(score[$0]) <= abs(score[i]) }) else { continue }
                if let h = measure(t, at) { found(h) }
            }
        }
        done = upTo
        // A radio writes its colour only at the beginning and the end, which may be a minute apart.
        hits.removeAll { end - $0.at > ($0.colour == nil ? 6 : 60) * Int(DigitalVoice.rate) }
        decide()
        readStars()
        // What may still be read: the slow data of D-STAR after its pattern, and a little before every pattern.
        let keep = min(stars.first?.at ?? end, done - Self.longest - 2 * Self.near - 200)
        if keep - first > 0 { x.removeFirst(min(x.count, keep - first)); first = keep }
    }

    /// How strong the pattern is and where its middle level lies, from the middle of each symbol.
    private func measure(_ t: Template, _ at: Int) -> Hit? {
        let values = t.symbols.indices.map { value(at, $0) }
        guard !values.contains(where: { $0 == nil }) else { return nil }
        let v = values.map { $0! }, middle = vDSP.mean(v), gain = vDSP.dot(vDSP.add(-middle, v), t.symbols) / vDSP.sumOfSquares(t.symbols)
        return gain == 0 ? nil : Hit(sync: t.sync, at: at, gain: gain, middle: middle)
    }
    /// The middle of symbol `k` after `at`, the beginning of a pattern.
    private func value(_ at: Int, _ k: Int) -> Float? {
        let i = at + k * DigitalVoice.each + DigitalVoice.each / 2 - first
        return x.indices.contains(i) ? x[i] : nil
    }

    private func found(_ hit: Hit) {
        var h = hit
        switch h.sync.kind {
        case .dmr where h.gain < 0:
            // Before data the pattern is upside down, and next to it come the colour and the kind of data.
            let bits = (-5 ... -2).compactMap { value(h.at, $0) }.map { DigitalVoice.dibit(($0 - h.middle) / -h.gain) }
            if bits.count == 4, bits[2] << 2 | bits[3] <= 10 { h.colour = bits[0] << 2 | bits[1] }
        case .dstar: stars.append(h)
        default: break
        }
        hits.append(h)
    }

    /// Only patterns that keep their rhythm count. Noise and voices give one now and then, but never in step.
    private func decide() {
        var best: (kind: DigitalVoice.Kind, hits: [Hit])?
        for kind in DigitalVoice.Kind.allCases {
            let mine = hits.filter { $0.sync.kind == kind }, need = kind == .dstar ? 3 : 4, every = DigitalVoice.period(kind)
            let groups = mine.map { a in mine.filter { b in
                let d = abs(b.at - a.at), r = d % every
                return min(r, every - r) <= 3 + d / 5_000
            } }
            if let group = groups.max(by: { $0.count < $1.count }), group.count >= need, group.count > best?.hits.count ?? 0 { best = (kind, group) }
        }
        guard let best else { return }
        // Now and then noise looks like a pattern, but a weak one.
        let sizes = best.hits.map { abs($0.gain) }.sorted(), usual = sizes[sizes.count / 2], good = best.hits.filter { (0.6...1.6).contains(abs($0.gain) / usual) }
        var h = DigitalVoice.Heard(kind: best.kind).adding(heard)
        if best.kind == .dmr {
            let base = good.count { $0.sync == .base }, colours = good.compactMap(\.colour)
            if good.count >= 4 { h.repeater = base * 4 >= good.count * 3 ? true : base * 4 <= good.count ? false : h.repeater }
            if let top = Dictionary(grouping: colours, by: { $0 }).max(by: { $0.value.count < $1.value.count }), colours.count >= 4 ? top.value.count * 4 >= colours.count * 3 : colours.count >= 2 && top.value.count == colours.count { h.colour = top.key }
        }
        heard = h
        written()
    }
    /// What D-STAR wrote, once it's known to be D-STAR.
    private func written() {
        guard var h = heard, h.kind == .dstar else { return }
        if let note { h.note = note }
        if let sender {
            h.repeater = !sender.isDirect
            if !sender.isDirect { h.via = sender.first }
            if !sender.me.isEmpty { h.speaker = sender.me }
        }
        heard = h
    }

    // MARK: D-STAR

    private func readStars() {
        let length = (20 * DStar.frameBits + DStar.sync.count) * DigitalVoice.each
        while let h = stars.first, h.at + length + DigitalVoice.each < first + x.count {
            stars.removeFirst()
            let from = h.at - first, middle = vDSP.mean(x[from..<from + length]), sign: Float = h.gain > 0 ? 1 : -1
            var bytes: [UInt8] = []
            for frame in 1...20 {
                for i in 0..<3 {
                    var b: UInt8 = 0
                    for j in 0..<8 where (value(h.at, frame * DStar.frameBits + i * 8 + j)! - middle) * sign > 0 { b |= 1 << j }
                    bytes.append(b ^ DStar.scramble[i])
                }
            }
            for k in stride(from: 0, to: bytes.count, by: 6) { slow(Array(bytes[k..<k + 6])) }
        }
        written()
    }
    private func slow(_ b: [UInt8]) {
        let kind = b[0] >> 4, n = Int(b[0] & 0x0F)
        if kind == 4, n < 4 {
            text[n] = Array(b[1...5])
            if text.count == 4 {
                let all = (0..<4).flatMap { text[$0]! }
                text = [:]
                guard all.allSatisfy({ (0x20...0x7E).contains($0) }) else { return }
                let read = String(decoding: all, as: UTF8.self).trimmingCharacters(in: .whitespaces)
                if !read.isEmpty { note = read }
            }
        } else if kind == 5, (1...5).contains(n) {
            header += b[1...n]
            guard header.count >= 41 else { return }
            for start in 0...(header.count - 41) {
                guard let h = DStar.Header(Array(header[start..<start + 41])) else { continue }
                header.removeFirst(start + 41)
                sender = h
                return
            }
            if header.count > 120 { header.removeFirst(header.count - 41) }
        }
    }
}
