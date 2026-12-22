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
        /// D-STAR: the repeater, the one who speaks, and the text that person set in the radio. DMR: the name the speaker
        /// set in the radio, when it sends one.
        var via: String?, speaker: String?, note: String?
        /// DMR: which of the two turns (time slots) the last call used, the number of the speaker's radio, and the talkgroup
        /// or the single radio it spoke to.
        var slot: Int?, radio: Int?, talkgroup: Int?, callee: Int?
        /// DMR and D-STAR: where the speaker's radio said it was.
        var latitude: Double?, longitude: Double?
        /// DMR: the last burst that carried a piece of who calls whom, as received.
        var burst: Burst?

        /// With whatever this doesn't know taken from what was heard before. A DMR call by another radio takes nothing
        /// of the one before it.
        func adding(_ old: Heard?) -> Heard {
            guard let old, old.kind == kind else { return self }
            var h = self
            h.repeater = repeater ?? old.repeater; h.colour = colour ?? old.colour; h.via = via ?? old.via; h.note = note ?? old.note; h.burst = burst ?? old.burst
            if radio == nil || radio == old.radio {
                if radio == nil { h.slot = old.slot; h.radio = old.radio; h.talkgroup = old.talkgroup; h.callee = old.callee }
                h.speaker = speaker ?? old.speaker; h.latitude = latitude ?? old.latitude; h.longitude = longitude ?? old.longitude
            }
            return h
        }
        var summary: String {
            var parts = ["Digital voice, \(kind.full)"]
            if repeater == true { parts.append(via.map { "from the repeater \($0)" } ?? "from a repeater") } else if repeater == false { parts.append("radio to radio") }
            if let colour { parts.append("colour code \(colour)") }
            if let radio {
                let to = talkgroup.map { " to talkgroup \($0)" } ?? callee.map { " to radio \($0) only" } ?? ""
                parts.append((speaker.map { "\($0) (radio \(radio))" } ?? "radio \(radio)") + " speaking" + to + (slot.map { " on slot \($0)" } ?? ""))
            } else if let speaker { parts.append("\(speaker) speaking") }
            return parts.joined(separator: ", ") + (note.map { ": “\($0)”" } ?? "")
        }
    }

    /// One DMR burst as the app received it, for the drawing: burst B of a superframe, the one with the first piece of
    /// who calls whom.
    struct Burst: Codable, Equatable {
        /// What each symbol measured, 20 for a level of 1: the four levels −3, −1, 1 and 3 come out near −60, −20, 20 and 60.
        var levels: [Int8]
        /// Whether the first 12 symbols are the ones in which a repeater says whose turn comes next.
        var turnBits: Bool
    }

    /// Everything is looked at 24,000 times a second, five times for each symbol.
    static let rate = 24_000.0, each = 5
    /// The app looks for DMR only from midday UTC on 20 February 2027, when it is that day all over the United States.
    /// Telling DMR by its patterns, which are the same turned upside down for speech and for data, may be covered by a
    /// patent of Motorola's in the US (US 8,306,071) until 19 February 2027. Luca chose to wait rather than take the risk.
    /// Until then a DMR signal is just a signal, and the demo's DMR repeater keeps quiet.
    static let dmrFrom = Date(timeIntervalSince1970: 1_803_124_800)
    /// Whether the app looks for DMR now. Tests switch it on.
    static var dmrOn = Date() >= dmrFrom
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
    static func rootRaisedCosine(_ n: Int, rolloff a: Double = 0.2, span: Int = 8) -> [Float] {
        let h = (-span * n...span * n).map { i -> Double in
            let t = Double(i) / Double(n)
            if t == 0 { return 1 - a + 4 * a / .pi }
            if abs(abs(t) - 1 / (4 * a)) < 1e-9 { return a / 2.squareRoot() * ((1 + 2 / .pi) * sin(.pi / (4 * a)) + (1 - 2 / .pi) * cos(.pi / (4 * a))) }
            return (sin(.pi * t * (1 - a)) + 4 * a * t * cos(.pi * t * (1 + a))) / (.pi * t * (1 - (4 * a * t) * (4 * a * t)))
        }
        // The symbols come every n samples, so a run of them adds up n samples' worth of the curve.
        let sum = h.reduce(0, +) / Double(n)
        return h.map { Float($0 / sum) }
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

    /// A DMR repeater: speech on the first turn, and on the second the pattern for "nothing to send", which tells its
    /// colour. Before each burst, 12 symbols say whose turn it is. With `call`, the speech begins with a header.
    static func dmrRepeater(colour: Int, bursts: Int, call: DMR.Call? = nil, seed s: UInt64 = 1) -> [Float] {
        var seed = s, out: [Float] = []
        let talk = DMR.transmission(call, colour: colour, sync: .base, count: (bursts + 1) / 2, &seed)
        for b in 0..<bursts {
            out += DMR.cach(turn: b % 2, &seed)
            out += b % 2 == 0 ? talk[b / 2] : DMR.dataBurst(.base, colour: colour, type: 9, info: DMR.random(196, &seed))
        }
        return out
    }
    /// A radio talking: it sends every other turn only, and nothing in between. The header and the end say who speaks to whom.
    static func dmrRadio(colour: Int, sync: Sync = .mobile, superframes: Int, call: DMR.Call? = nil, seed s: UInt64 = 2) -> [Float?] {
        var seed = s, out: [Float?] = []
        for burst in DMR.transmission(call ?? DMR.Call(from: 1, to: 1), colour: colour, sync: sync, count: superframes * 6 + 2, &seed) {
            out += burst.map { $0 } + [Float?](repeating: nil, count: 144 - 132 + 144)
        }
        return out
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

    /// A position in what a radio sends as simple data (JARL's standard, 6.7 and 6.8): a D-PRS report, which is APRS
    /// with "$$CRC" and four hex digits in front, or a GPS sentence (NMEA) with its checksum. `checked` if that agreed.
    static func place(_ line: String) -> (latitude: Double, longitude: Double, checked: Bool)? {
        if line.hasPrefix("$$CRC"), line.count > 10 {
            let crc = line.dropFirst(5).prefix(4), rest = String(line.dropFirst(10))
            guard let colon = rest.firstIndex(of: ":"), let r = APRS.read(Array(rest[rest.index(after: colon)...].utf8), to: ""), let lat = r.latitude, let lon = r.longitude else { return nil }
            // The standard doesn't say whether the line's ending counts, so either will do.
            let checked = [rest, rest + "\r"].contains { String(format: "%04X", check(Array($0.utf8))) == crc.uppercased() }
            return (lat, lon, checked)
        }
        guard line.hasPrefix("$G") else { return nil }
        let parts = line.split(separator: "*", maxSplits: 1), body = parts[0].dropFirst()
        let checked = parts.count == 2 && UInt8(parts[1].prefix(2), radix: 16) == body.utf8.reduce(0, ^)
        let f = body.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard f.count > 6 else { return nil }
        let at: Int? = switch f[0].suffix(3) {
        case "RMC": f[2] == "A" ? 3 : nil
        case "GGA": f[6] != "0" ? 2 : nil
        case "GLL": f[6] == "A" ? 1 : nil
        default: nil
        }
        func degrees(_ s: String, _ side: String, _ whole: Int, _ negative: String) -> Double? {
            guard s.count > whole + 2, let d = Double(s.prefix(whole)), let m = Double(s.dropFirst(whole)) else { return nil }
            return (d + m / 60) * (side == negative ? -1 : 1)
        }
        guard let at, let lat = degrees(f[at], f[at + 1], 2, "S"), let lon = degrees(f[at + 2], f[at + 3], 3, "W"), abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return (lat, lon, checked)
    }

    /// CRC-16 as D-STAR uses it: CCITT, from the lowest bit, starting with all ones, turned over at the end.
    static func check(_ bytes: [UInt8]) -> UInt16 {
        var c: UInt16 = 0xFFFF
        for b in bytes { c ^= UInt16(b); for _ in 0..<8 { c = c & 1 == 1 ? c >> 1 ^ 0x8408 : c >> 1 } }
        return ~c
    }

    /// The bits of a transmission: what precedes the header, the header itself as noise, then frames of voice with the slow data.
    /// The text comes first, then the header again, then filling.
    static func bits(header: Header, note: String, gps: String? = nil, superframes: Int, seed s: UInt64 = 4) -> [Float] {
        var seed = s
        var blocks: [[UInt8]] = []
        let text = Array((note + String(repeating: " ", count: 20)).utf8.prefix(20))
        for k in 0..<4 { blocks.append([0x40 | UInt8(k)] + text[k * 5..<k * 5 + 5]) }
        func add(_ kind: UInt8, _ bytes: [UInt8]) {
            var b = bytes
            while !b.isEmpty { let part = Array(b.prefix(5)); b.removeFirst(part.count); blocks.append([kind | UInt8(part.count)] + part + [UInt8](repeating: 0x66, count: 5 - part.count)) }
        }
        add(0x50, header.bytes)
        if let gps { add(0x30, Array(gps.utf8)) }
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
    /// For reading DMR's bits: the FM detector's output before the voice filter, which would smear one symbol into the
    /// next, and at 48 kHz, which gives a finer choice of the moment to read each one. `wide[0]` is at `2 * first`.
    private var wide: [Float] = [], widened = false
    /// Patterns are looked for up to here.
    private var done = 0
    private var hits: [Hit] = []
    private var stars: [Hit] = [], text: [Int: [UInt8]] = [:], header: [UInt8] = [], gps: [UInt8] = []
    /// Read from D-STAR's slow data, perhaps before the patterns have proved that it is D-STAR. A position whose check
    /// failed or was missing counts once it came the same way twice.
    private var note: String?, sender: DStar.Header?, spot: (latitude: Double, longitude: Double)?, unsure: String?
    private(set) var heard: DigitalVoice.Heard?

    /// The sound before its loudness is evened out, 48,000 times a second, and the same before the filter for voices.
    func hear(_ plain: [Float], wide: [Float]? = nil) {
        x += half(plain)
        // The two filters on the sound delay it by 47 samples, so the wide one starts with as many zeros to stay in step.
        if let wide { self.wide += (widened ? [] : [Float](repeating: 0, count: 47)) + wide; widened = true }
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
        for t in Self.templates where t.sync.kind != .dmr || DigitalVoice.dmrOn {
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
        readBursts(all: last != nil)
        // What may still be read: the slow data of D-STAR after its pattern, DMR's bursts around their patterns and the
        // four after a voice pattern, and a little before every pattern.
        let keep = min(stars.first?.at ?? end, (waiting.map(\.at).min() ?? end) - Self.before, done - Self.longest - 2 * Self.near - 200)
        if keep - first > 0 { x.removeFirst(min(x.count, keep - first)); wide.removeFirst(min(wide.count, 2 * (keep - first))); first = keep }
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
        if h.sync.kind == .dmr, h.gain > 0 { waiting.append(h) }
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
    /// What D-STAR wrote, or DMR's last call, once it's known which of them this is.
    private func written() {
        if heard?.kind == .dmr { return told() }
        guard var h = heard, h.kind == .dstar else { return }
        if let note { h.note = note }
        if let sender {
            h.repeater = !sender.isDirect
            if !sender.isDirect { h.via = sender.first }
            if !sender.me.isEmpty { h.speaker = sender.me }
        }
        if let spot { h.latitude = spot.latitude; h.longitude = spot.longitude }
        heard = h
    }

    // MARK: DMR

    /// DMR voice patterns waiting for the four bursts of their turn after them.
    private var waiting: [Hit] = []
    /// What each turn has said: 1 and 2, or 0 when a radio talks to a repeater, which doesn't tell its turn.
    private var turns: [Int: DMR.Turn] = [:], lastTurn: Int?, burst: DigitalVoice.Burst?
    /// A burst begins 66 symbols before its pattern, after the 12 in which a repeater says whose turn it is.
    private static let before = 66 * DigitalVoice.each + matched.count / 2 + DigitalVoice.each
    /// The same smoothing as the sender's, which leaves each symbol free of its neighbours (zero at the others' middles).
    private static let matched = DigitalVoice.rootRaisedCosine(DigitalVoice.each), matchedWide = DigitalVoice.rootRaisedCosine(2 * DigitalVoice.each)
    /// The next burst of the same turn comes 60 thousandths of a second, 288 symbols, later.
    private static let turnLength = 288

    private func readBursts(all: Bool) {
        waiting.sort { $0.at < $1.at }
        let end = first + x.count
        while let h = waiting.first {
            let after = (4 * Self.turnLength + 78) * DigitalVoice.each + Self.matched.count
            guard all || h.at + after < end else { break }
            waiting.removeFirst()
            read(h)
        }
        told()
    }

    private struct Scale { var middle: Float, step: Float, shift: Int }
    /// The moment to read each symbol, the middle level and the size of one step: from the pattern, where they fit best.
    private func scale(_ h: Hit) -> Scale? {
        let s = h.sync.symbols, sign: Float = h.gain < 0 ? -1 : 1
        var best: (scale: Scale, miss: Float)?
        for shift in wide.isEmpty ? 0...0 : -4...4 {
            let v = s.indices.compactMap { clean(h.at, $0, shift) }
            guard v.count == s.count else { continue }
            let middle = vDSP.mean(v), step = abs(vDSP.dot(vDSP.add(-middle, v), s) / vDSP.sumOfSquares(s))
            guard step > 0 else { continue }
            let miss = zip(v, s).map { let d = ($0 - middle) / step - sign * $1; return d * d }.reduce(0, +)
            if miss < best?.miss ?? .infinity { best = (Scale(middle: middle, step: step, shift: shift), miss) }
        }
        return best?.scale
    }
    /// Symbol `k` after the pattern at `at`, through the matched filter, `shift` samples at 48 kHz later than usual.
    private func clean(_ at: Int, _ k: Int, _ shift: Int) -> Float? {
        if wide.isEmpty {
            let h = Self.matched, r = h.count / 2, c = at + k * DigitalVoice.each + DigitalVoice.each / 2 - first
            guard c - r >= 0, c + r < x.count else { return nil }
            return vDSP.dot(x[(c - r)...(c + r)], h)
        }
        let h = Self.matchedWide, r = h.count / 2, c = 2 * (at - first + k * DigitalVoice.each) + DigitalVoice.each + shift
        guard c - r >= 0, c + r < wide.count else { return nil }
        return vDSP.dot(wide[(c - r)...(c + r)], h)
    }

    /// Only voice: bursts B to E of its turn carry a link control in four pieces, each with the colour and where it belongs.
    private func read(_ h: Hit) {
        guard h.gain > 0, let s = scale(h) else { return }
        func levels(_ r: Range<Int>) -> [Float]? {
            let v = r.compactMap { clean(h.at, $0, s.shift) }
            return v.count == r.count ? v.map { ($0 - s.middle) / s.step } : nil
        }
        func bits(_ r: Range<Int>) -> [Bool]? { levels(r)?.flatMap { l -> [Bool] in let d = DigitalVoice.dibit(l); return [d & 2 != 0, d & 1 != 0] } }
        let turn: Int? = switch h.sync {
        case .direct1: 1
        case .direct2: 2
        case .base: bits(-66 ..< -54).flatMap(DMR.turn)
        default: 0
        }
        var pieces: [[Bool]] = []
        for k in 1...4 {
            let o = k * Self.turnLength
            guard let a = bits(o ..< o + 4), let b = bits(o + 20 ..< o + 24), let emb = DMR.quadratic.decode(DMR.number(a + b)),
                  emb & 7 == [1, 3, 3, 2][k - 1], let piece = bits(o + 4 ..< o + 20) else { return }
            pieces.append(piece)
        }
        guard let lc = DMR.Spread.decode(pieces), let link = DMR.Link(lc) else { return }
        add(link, turn)
        // Burst B, the first piece, for the drawing.
        let o = Self.turnLength, from = h.sync == .base ? -66 : -54
        if let l = levels(o + from ..< o + 78) { burst = .init(levels: l.map { Int8(max(-120, min(120, ($0 * 20).rounded()))) }, turnBits: h.sync == .base) }
    }
    private func add(_ link: DMR.Link, _ turn: Int?) {
        guard let turn else { return }
        turns[turn, default: DMR.Turn()].add(link)
        lastTurn = turn
    }
    /// The last call, once DMR has kept its rhythm.
    private func told() {
        guard var h = heard, h.kind == .dmr else { return }
        if let burst { h.burst = burst }
        if let k = lastTurn, let t = turns[k], let from = t.from {
            h.slot = k == 0 ? nil : k; h.radio = from; h.talkgroup = t.group ? t.to : nil; h.callee = t.group ? nil : t.to
            h.speaker = t.alias.text; h.latitude = t.latitude; h.longitude = t.longitude
        }
        heard = h
    }

    // MARK: D-STAR

    /// Where the last pattern that kept D-STAR's rhythm began.
    private var lastStar: Int?
    private func readStars() {
        let length = (20 * DStar.frameBits + DStar.sync.count) * DigitalVoice.each, period = 21 * DStar.frameBits * DigitalVoice.each
        func near(_ a: Int, _ b: Int) -> Bool { abs(a - b) <= 3 }
        while let h = stars.first, h.at + length + DigitalVoice.each < first + x.count {
            // The slow data can look like the pattern too. A real one comes a whole number of superframes after the
            // last real one, or has another one superframe after it.
            let kept = lastStar.map { l in (1...200).contains { near(h.at - l, $0 * period) } } ?? false
            if !kept, !stars.dropFirst().contains(where: { near($0.at - h.at, period) }) {
                // Wait until the next one could be read, then let it go.
                if h.at + period + length + DigitalVoice.each >= first + x.count { break }
                stars.removeFirst(); continue
            }
            stars.removeFirst(); lastStar = h.at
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
        } else if kind == 3, (1...5).contains(n) {
            gps += b[1...n]
            while let end = gps.firstIndex(where: { $0 == 0x0D || $0 == 0x0A }) {
                let line = gps[..<end]
                gps.removeFirst(end + 1)
                guard line.allSatisfy({ (0x20...0x7E).contains($0) }), let p = DStar.place(String(decoding: line, as: UTF8.self)) else { continue }
                let s = String(decoding: line, as: UTF8.self)
                if p.checked || s == unsure { spot = (p.latitude, p.longitude) } else { unsure = s }
            }
            if gps.count > 400 { gps.removeFirst(gps.count - 200) }
        }
    }
}
