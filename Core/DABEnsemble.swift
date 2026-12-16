import Foundation

/// What a DAB block carries: a name for the whole, and its stations, with what they say is playing.
struct Ensemble: Codable, Equatable {
    struct Station: Codable, Equatable, Identifiable {
        var id: UInt32
        var name: String?
        /// DAB+ (AAC) or the old DAB (MPEG layer II). Nil while unknown.
        var plus: Bool?
        var kbps: Int?
        var nowPlaying: String?
    }
    var id: UInt16?
    var name: String?
    var stations: [Station] = []

    /// This reading, with what an older one knew that this one didn't read. While somebody listens to one station, only
    /// its text is read, and the others keep theirs.
    func keeping(_ older: Ensemble?) -> Ensemble {
        guard let older else { return self }
        var e = self
        e.id = e.id ?? older.id; e.name = e.name ?? older.name
        let old = Dictionary(older.stations.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        e.stations = e.stations.map { s in
            guard let o = old[s.id] else { return s }
            var s = s
            s.name = s.name ?? o.name; s.plus = s.plus ?? o.plus; s.kbps = s.kbps ?? o.kbps; s.nowPlaying = s.nowPlaying ?? o.nowPlaying
            return s
        }
        let read = Set(e.stations.map(\.id))
        e.stations += older.stations.filter { !read.contains($0.id) }
        e.stations.sort { ($0.name ?? "~", $0.id) < ($1.name ?? "~", $1.id) }
        return e
    }
}

/// Reads an ensemble from the frames of a `DABDemodulator`: the names from the fast information channel, and the
/// texts that DAB+ stations send along with their sound.
final class EnsembleDecoder {
    private(set) var ensemble = Ensemble()
    /// Information blocks that arrived whole, and all of them. Shows how good the reception is.
    private(set) var goodBlocks = 0, blocks = 0

    private struct Subchannel: Equatable { var start: Int, size: Int, protection: DAB.Protection? }
    private var subchannels: [Int: Subchannel] = [:]
    private var labels: [UInt32: String] = [:]
    /// Each programme's main component: its subchannel, and the kind of audio (63 for DAB+, 0 for MPEG layer II).
    private var components: [UInt32: (subchannel: Int, audio: Int)] = [:]
    private var streams: [Int: PlusStream] = [:]
    /// Whether to read what the stations say is playing, which costs much more than their names.
    let readsTexts: Bool
    /// The station being listened to. Then only its subchannel is decoded, and its audio units are kept for `units()`.
    let playing: UInt32?
    private let unitLock = NSLock()
    private var heard: [(au: [UInt8], header: UInt8)] = []

    init(readsTexts: Bool = true, playing: UInt32? = nil) { self.readsTexts = readsTexts; self.playing = playing }

    /// The audio units of the station being listened to that arrived since the last call, each with the header byte of
    /// its superframe, which says how the sound is coded.
    func units() -> [(au: [UInt8], header: UInt8)] { unitLock.withLock { defer { heard = [] }; return heard } }

    func take(_ f: DABDemodulator.Frame) {
        f.fic.withUnsafeBufferPointer { p in
            for b in 0..<4 {
                let soft = DAB.Protection.fic.expand(UnsafeBufferPointer(rebasing: p[(b * DAB.ficBlockSent)..<((b + 1) * DAB.ficBlockSent)]))
                var bits = DAB.viterbi(soft, count: DAB.ficBlockBits)
                for i in bits.indices { bits[i] ^= DAB.scramble[i] }
                let bytes = DAB.bytes(bits[...])
                for k in 0..<3 {
                    let fib = bytes[(32 * k)..<(32 * k + 32)]
                    blocks += 1
                    guard DAB.checks(fib) else { continue }
                    goodBlocks += 1
                    read(fib.prefix(30))
                }
            }
        }
        if readsTexts || playing != nil { listen(f.msc) }
        refresh()
    }

    // MARK: The fast information channel

    private func read(_ fib: ArraySlice<UInt8>) {
        var i = fib.startIndex
        while i < fib.endIndex {
            let h = fib[i]
            guard h != 0xFF else { break }
            let length = Int(h & 31)
            i += 1
            guard i + length <= fib.endIndex else { break }
            let d = Array(fib[i..<(i + length)])
            i += length
            switch h >> 5 {
            case 0: fig0(d)
            case 1: fig1(d)
            default: break
            }
        }
    }

    private func fig0(_ d: [UInt8]) {
        guard d.count > 1, d[0] & 0x40 == 0 else { return }       // about another ensemble
        let data = d[0] & 0x20 != 0
        switch d[0] & 0x1F {
        case 1:     // where each subchannel is, and how it is protected
            var j = 1
            while j + 3 <= d.count {
                let id = Int(d[j] >> 2), start = Int(d[j] & 3) << 8 | Int(d[j + 1])
                if d[j + 2] & 0x80 != 0 {
                    guard j + 4 <= d.count else { return }
                    let option = Int(d[j + 2] >> 4 & 7), level = Int(d[j + 2] >> 2 & 3), size = Int(d[j + 2] & 3) << 8 | Int(d[j + 3])
                    subchannels[id] = Subchannel(start: start, size: size, protection: .equal(option: option, level: level, units: size))
                    j += 4
                } else {
                    // Unequal protection, by a table, only for the old DAB, whose texts aren't read.
                    subchannels[id] = Subchannel(start: start, size: 0, protection: nil)
                    j += 3
                }
            }
        case 2 where !data:     // which subchannel each programme is on
            var j = 1
            while j + 3 <= d.count {
                let sid = UInt32(d[j]) << 8 | UInt32(d[j + 1]), n = Int(d[j + 2] & 0x0F)
                j += 3
                for k in 0..<n {
                    guard j + 2 <= d.count else { return }
                    let tm = d[j] >> 6, primary = d[j + 1] & 0x02 != 0
                    if tm == 0, primary || (k == 0 && components[sid] == nil) {
                        components[sid] = (Int(d[j + 1] >> 2), Int(d[j] & 0x3F))
                    }
                    j += 2
                }
            }
        default: break
        }
    }

    private func fig1(_ d: [UInt8]) {
        guard d.count >= 19, d[0] & 0x08 == 0 else { return }
        let charset = Int(d[0] >> 4), id = UInt32(d[1]) << 8 | UInt32(d[2])
        let label = DAB.text(Array(d[3..<19]), charset: charset)
        switch d[0] & 7 {
        case 0: ensemble.id = UInt16(id); if let label { ensemble.name = label }
        case 1: if let label { labels[id] = label }
        default: break
        }
    }

    private func refresh() {
        let ids = Set(labels.keys).union(components.keys)
        let old = Dictionary(ensemble.stations.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        ensemble.stations = ids.map { id in
            let c = components[id], sub = c.flatMap { subchannels[$0.subchannel] }
            return Ensemble.Station(id: id, name: labels[id], plus: c.map { $0.audio == 63 }, kbps: sub?.protection?.kbps,
                                    nowPlaying: c.flatMap { streams[$0.subchannel]?.label.text } ?? old[id]?.nowPlaying)
        }.sorted { ($0.name ?? "~", $0.id) < ($1.name ?? "~", $1.id) }
    }

    // MARK: The programmes

    private func listen(_ msc: [Float]) {
        // What the air says can be wrong, or made to be: only DAB+ subchannels a station is on, side by side within the
        // frame, are decoded. So the work never exceeds one whole frame's worth.
        var taken = [Bool](repeating: false, count: DAB.units), wanted: Set<Int> = []
        let candidates = playing.map { p in components[p].map { [$0] } ?? [] } ?? Array(components.values)
        for id in Set(candidates.filter { $0.audio == 63 }.map(\.subchannel)).sorted() {
            guard let sub = subchannels[id], let p = sub.protection, sub.size > 0, sub.start + sub.size <= DAB.units,
                  !taken[sub.start..<(sub.start + sub.size)].contains(true) else { continue }
            for u in sub.start..<(sub.start + sub.size) { taken[u] = true }
            wanted.insert(id)
            if streams[id]?.matches(sub.start, sub.size, p) != true {
                let stream = PlusStream(start: sub.start, size: sub.size, protection: p)
                if playing != nil { stream.onUnit = { [unowned self] au, header in unitLock.withLock { heard.append((Array(au), header)) } } }
                streams[id] = stream
            }
        }
        streams = streams.filter { wanted.contains($0.key) }
        let all = Array(streams.values)
        msc.withUnsafeBufferPointer { p in
            DispatchQueue.concurrentPerform(iterations: all.count) { k in
                for c in 0..<DAB.cifs { all[k].take(UnsafeBufferPointer(rebasing: p[(c * DAB.cifBits)..<((c + 1) * DAB.cifBits)])) }
            }
        }
    }
}

/// One DAB+ subchannel: undoes the time interleaving and the coding, finds the superframes, and reads the
/// programme-associated data in each audio unit, which is where the station says what is playing.
final class PlusStream {
    let start: Int, size: Int, protection: DAB.Protection
    let label = DynamicLabel()
    private var ring: [[Float]] = []
    private var frames: [[UInt8]] = []
    private let pad = PAD()
    /// Frames of 24 ms a superframe ends up with, after Reed-Solomon. Counted for the tests.
    private(set) var superframes = 0, units = 0
    /// Each audio unit that arrives whole, with the header byte of its superframe.
    var onUnit: ((ArraySlice<UInt8>, UInt8) -> Void)?

    /// How many frames later each of 16 bits arrives.
    static let delays = [0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15]

    init(start: Int, size: Int, protection: DAB.Protection) {
        self.start = start; self.size = size; self.protection = protection
        pad.dynamicLabel = label
    }
    func matches(_ s: Int, _ n: Int, _ p: DAB.Protection) -> Bool { s == start && n == size && p == protection }

    func take(_ cif: UnsafeBufferPointer<Float>) {
        let bits = size * DAB.unitBits
        ring.append(Array(cif[(start * DAB.unitBits)..<(start * DAB.unitBits + bits)]))
        if ring.count > 16 { ring.removeFirst() }
        guard ring.count == 16 else { return }
        var sent = [Float](repeating: 0, count: bits)
        for i in 0..<bits { sent[i] = ring[Self.delays[i & 15]][i] }
        let soft = sent.withUnsafeBufferPointer { protection.expand($0) }
        var plain = DAB.viterbi(soft, count: protection.bits)
        for i in plain.indices { plain[i] ^= DAB.scramble[i] }
        frames.append(DAB.bytes(plain[...]))
        if frames.count > 5 { frames.removeFirst() }
        guard frames.count == 5 else { return }
        if superframe(frames) { frames = [] }
    }

    /// Five frames, if they are a superframe that begins with the first.
    private func superframe(_ five: [[UInt8]]) -> Bool {
        var all = five.flatMap { $0 }
        let s = protection.kbps / 8
        guard s > 0, all.count == 120 * s else { return false }
        func fired(_ a: [UInt8]) -> Bool { DAB.fire(a[2..<11]) == UInt16(a[0]) << 8 | UInt16(a[1]) && (a[0] | a[1]) != 0 }
        let looksRight = fired(all)
        for j in 0..<s {
            var c = (0..<120).map { all[j + s * $0] }
            if DAB.RS.repair(&c) != nil { for k in 0..<120 { all[j + s * k] = c[k] } }
        }
        guard looksRight || fired(all) else { return false }
        superframes += 1
        let rate48 = all[2] & 0x40 != 0, sbr = all[2] & 0x20 != 0
        let count = rate48 ? (sbr ? 3 : 6) : (sbr ? 2 : 4)
        var starts = [[5, 6, 8, 11][[2, 3, 4, 6].firstIndex(of: count)!]]
        for k in 1..<count {
            let bit = 24 + 12 * (k - 1), byte = bit / 8
            let v = bit % 8 == 0 ? Int(all[byte]) << 4 | Int(all[byte + 1] >> 4) : Int(all[byte] & 0x0F) << 8 | Int(all[byte + 1])
            starts.append(v)
        }
        starts.append(110 * s)
        for k in 0..<count {
            let a = starts[k], b = starts[k + 1]
            guard a + 3 <= b, b <= 110 * s else { continue }
            let au = all[a..<b]
            guard DAB.checks(au) else { continue }
            units += 1
            onUnit?(au.dropLast(2), all[2])
            pad.audioUnit(au.dropLast(2))
        }
        return true
    }
}

/// Programme-associated data, as DAB+ puts it in a data element at the start of each audio unit.
final class PAD {
    weak var dynamicLabel: DynamicLabel?
    private var group: [UInt8] = []
    private var lastApp = 0, lastLength = 0
    static let lengths = [4, 6, 8, 12, 16, 24, 32, 48]

    func audioUnit(_ au: ArraySlice<UInt8>) {
        let a = Array(au)
        guard a.count >= 2, a[0] >> 5 == 4 else { return }        // a data stream element
        var count = Int(a[1]), at = 2
        if count == 255, a.count > 2 { count += Int(a[2]); at = 3 }
        guard count >= 2, at + count <= a.count else { return }
        take(Array(a[at..<(at + count)]))
    }

    /// The bytes of one PAD: the extended part backwards, then two fixed bytes.
    func take(_ p: [UInt8]) {
        let f0 = p[p.count - 2], f1 = p[p.count - 1]
        let x = Array(p[..<(p.count - 2)].reversed())
        guard f0 >> 6 == 0 else { return }
        let indicator = f0 >> 4 & 3, contents = f1 & 0x02 != 0
        var parts: [(app: Int, bytes: ArraySlice<UInt8>)] = []
        switch indicator {
        case 1:     // short: four bytes
            guard x.count >= 4 else { return }
            parts = contents ? [(Int(x[0] & 0x1F), x[1..<4])] : [(continuing(lastApp), x[0..<4])]
        case 2:     // variable
            if contents {
                var i = 0, list: [(Int, Int)] = []
                while i < min(4, x.count) {
                    let c = x[i]; i += 1
                    if c & 0x1F == 0 { break }
                    list.append((Int(c & 0x1F), Self.lengths[Int(c >> 5)]))
                }
                for (app, n) in list {
                    guard i < x.count else { break }
                    parts.append((app, x[i..<min(i + n, x.count)])); i += n
                }
                if let last = list.last { lastLength = last.1 }
            } else if lastLength > 0 {
                parts = [(continuing(lastApp), x[0..<min(lastLength, x.count)])]
            }
        default: return
        }
        for (app, bytes) in parts {
            lastApp = app
            switch app {
            case 2: group = Array(bytes); finish()
            case 3: if !group.isEmpty { group += bytes; finish() }
            default: break
            }
        }
    }

    private func continuing(_ app: Int) -> Int { app == 2 ? 3 : app }

    /// A dynamic label segment once all of it is in: two bytes of heading, its characters, two of check.
    private func finish() {
        guard group.count >= 2 else { return }
        let c = group[0] & 0x10 != 0, field = Int(group[0] & 0x0F)
        let size = c ? (field == 2 ? 2 + Int(group[1] & 0x0F) + 1 + 2 : 4) : 2 + field + 1 + 2
        guard group.count >= size else { return }
        let g = group[..<size]
        group = []
        if DAB.checks(g) { dynamicLabel?.take(g) }
    }
}

/// The text a station sends about what is playing, in segments of up to 16 characters.
final class DynamicLabel {
    private var toggle: Bool?
    private var segments: [Int: [UInt8]] = [:]
    private var last: Int?, charset = 0
    private let lock = NSLock()
    private var shown: String?
    var text: String? { lock.withLock { shown } }

    func take(_ g: ArraySlice<UInt8>) {
        let h0 = g[g.startIndex], h1 = g[g.startIndex + 1]
        if h0 & 0x10 != 0 {
            if h0 & 0x0F == 1 { lock.withLock { shown = nil } }     // the station clears its text
            return
        }
        let t = h0 & 0x80 != 0, first = h0 & 0x40 != 0, isLast = h0 & 0x20 != 0
        if toggle != t { toggle = t; segments = [:]; last = nil }
        let n = first ? 0 : Int(h1 >> 4 & 7)
        if first { charset = Int(h1 >> 4) }
        segments[n] = Array(g[(g.startIndex + 2)..<(g.endIndex - 2)])
        if isLast { last = n }
        guard let l = last, (0...l).allSatisfy({ segments[$0] != nil }) else { return }
        let s = DAB.text((0...l).flatMap { segments[$0]! }, charset: charset)
        lock.withLock { shown = s }
    }
}
