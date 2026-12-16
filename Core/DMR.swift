import Foundation

/// DMR as ETSI publishes it for anyone to read, in TS 102 361-1 and -2: what a transmission says besides the voice.
/// Who speaks (the number of their radio, and the name they set in it, the "talker alias"), to which talkgroup or radio,
/// on which of the two turns, and sometimes where. Every part carries its own protection against wrong bits, and the
/// tables for them are copied here as the standard prints them.
///
/// All of it is read from the pieces sent during the voice. The header before the voice says the same again, but the
/// check of its contents is covered by a patent (US 7,500,170 and EP 2 052 482, until 2027), so the app leaves the
/// header closed, and doesn't make one either. The voice itself (AMBE+2) stays unplayed for the same kind of reason.
enum DMR {
    // MARK: Bits

    /// `count` bits of `value`, the highest first.
    static func bits(_ value: Int, _ count: Int) -> [Bool] { (0..<count).map { value >> (count - 1 - $0) & 1 == 1 } }
    static func bits(_ bytes: [UInt8]) -> [Bool] { bytes.flatMap { bits(Int($0), 8) } }
    static func number<C: Collection>(_ bits: C) -> Int where C.Element == Bool { bits.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
    static func bytes(_ bits: [Bool]) -> [UInt8] { stride(from: 0, to: bits.count - 7, by: 8).map { UInt8(number(bits[$0..<$0 + 8])) } }

    // MARK: Protection against wrong bits

    /// A code that sends the information as it is, followed by check bits. Each row of the table belongs to one bit of the
    /// information, the first row to the first bit: where that bit is 1, its row is added to the checks.
    struct Code {
        let n: Int, k: Int
        /// The left part of each row, which the standard makes the identity, and the checks of each row.
        let left: [Int], rows: [Int]
        /// The wrong bits that give each disagreement, as long as there are no more than the code can put right.
        private let mistakes: [Int: Int]

        init(_ table: [String], putsRight most: Int) {
            let t = table.map { $0.split(separator: " ").map { $0 == "1" } }
            let n = t[0].count, k = t.count, rows = t.map { DMR.number($0[k...]) }
            self.n = n; self.k = k; self.rows = rows; left = t.map { DMR.number($0[..<k]) }
            func syndrome(_ w: Int) -> Int { Code.parity(w >> (n - k), rows, k) ^ w & (1 << (n - k) - 1) }
            var m: [Int: Int] = [:]
            func all(_ left: Int, from: Int, _ e: Int) {
                if left == 0 { let s = syndrome(e); if m[s] == nil { m[s] = e }; return }
                for i in from..<n { all(left - 1, from: i + 1, e | 1 << i) }
            }
            for w in 0...most { all(w, from: 0, 0) }
            mistakes = m
        }
        private static func parity(_ info: Int, _ rows: [Int], _ k: Int) -> Int {
            var p = 0
            for i in 0..<k where info >> (k - 1 - i) & 1 == 1 { p ^= rows[i] }
            return p
        }
        var checks: Int { n - k }
        func encode(_ info: Int) -> Int { info << checks | Self.parity(info, rows, k) }
        /// The word put right, or nil if more bits are wrong than the code can mend.
        func corrected(_ word: Int) -> Int? {
            let s = Self.parity(word >> checks, rows, k) ^ word & (1 << checks - 1)
            return mistakes[s].map { word ^ $0 }
        }
        func decode(_ word: Int) -> Int? { corrected(word).map { $0 >> checks } }
    }

    /// Table B.11: colour code and kind of data next to the pattern of a data burst. Used here only to send them.
    static let golay = Code([
        "1 0 0 0 0 0 0 0 0 0 1 1 1 1 0 1 1 0 1 0",
        "0 1 0 0 0 0 0 0 1 1 0 1 1 0 0 1 1 0 0 1",
        "0 0 1 0 0 0 0 0 0 1 1 0 1 1 0 0 1 1 0 1",
        "0 0 0 1 0 0 0 0 0 0 1 1 0 1 1 0 0 1 1 1",
        "0 0 0 0 1 0 0 0 1 1 0 1 1 1 0 0 0 1 1 0",
        "0 0 0 0 0 1 0 0 1 0 1 0 1 0 0 1 0 1 1 1",
        "0 0 0 0 0 0 1 0 1 0 0 1 0 0 1 1 1 1 1 0",
        "0 0 0 0 0 0 0 1 1 0 0 0 1 1 1 0 1 0 1 1",
    ], putsRight: 3)
    /// Table B.12: colour code and the piece of link control in a voice burst.
    static let quadratic = Code([
        "1 0 0 0 0 0 0 0 0 1 0 0 1 1 1 1",
        "0 1 0 0 0 0 0 1 0 0 0 1 1 1 1 0",
        "0 0 1 0 0 0 0 1 1 0 1 1 0 1 1 1",
        "0 0 0 1 0 0 0 1 1 1 1 0 0 0 1 0",
        "0 0 0 0 1 0 0 1 1 1 0 0 1 0 0 1",
        "0 0 0 0 0 1 0 0 1 1 1 0 0 1 0 1",
        "0 0 0 0 0 0 1 0 0 1 1 1 0 0 1 1",
    ], putsRight: 2)
    /// Table B.16: each row of the link control spread over a voice superframe.
    static let hamming16 = Code([
        "1 0 0 0 0 0 0 0 0 0 0 1 0 0 1 1",
        "0 1 0 0 0 0 0 0 0 0 0 1 1 0 1 0",
        "0 0 1 0 0 0 0 0 0 0 0 1 1 1 1 1",
        "0 0 0 1 0 0 0 0 0 0 0 1 1 1 0 0",
        "0 0 0 0 1 0 0 0 0 0 0 0 1 1 1 0",
        "0 0 0 0 0 1 0 0 0 0 0 1 0 1 0 1",
        "0 0 0 0 0 0 1 0 0 0 0 0 1 0 1 1",
        "0 0 0 0 0 0 0 1 0 0 0 1 0 1 1 0",
        "0 0 0 0 0 0 0 0 1 0 0 1 1 0 0 1",
        "0 0 0 0 0 0 0 0 0 1 0 0 1 1 0 1",
        "0 0 0 0 0 0 0 0 0 0 1 0 0 1 1 1",
    ], putsRight: 1)
    /// Table B.17: which turn comes next, in the 24 bits a repeater sends between bursts.
    static let hamming7 = Code([
        "1 0 0 0 1 0 1",
        "0 1 0 0 1 1 1",
        "0 0 1 0 1 1 0",
        "0 0 0 1 0 1 1",
    ], putsRight: 1)

    // MARK: Link control during the voice

    /// Figure B.3: the 72 bits of a link control and a 5-bit checksum in 7 rows of 16, each with its Hamming code, and an
    /// eighth row that makes every column even. Sent column by column, in four pieces of 32 bits: bursts B, C, D and E.
    enum Spread {
        static func encode(_ lc: [UInt8]) -> [[Bool]] {
            let b = DMR.bits(lc), sum = DMR.bits(lc.reduce(0) { $0 + Int($1) } % 31, 5)
            var rows = [Array(b[0..<11]), Array(b[11..<22])] + (0..<5).map { Array(b[22 + 10 * $0..<32 + 10 * $0]) + [sum[$0]] }
            rows = rows.map { DMR.bits(DMR.hamming16.encode(DMR.number($0)), 16) }
            rows.append((0..<16).map { c in rows.reduce(false) { $0 != $1[c] } })
            let sent = (0..<128).map { rows[$0 % 8][$0 / 8] }
            return (0..<4).map { Array(sent[32 * $0..<32 * $0 + 32]) }
        }
        static func decode(_ pieces: [[Bool]]) -> [UInt8]? {
            let sent = pieces.flatMap { $0 }
            guard sent.count == 128 else { return nil }
            var rows = (0..<8).map { r in (0..<16).map { sent[$0 * 8 + r] } }
            for r in 0..<7 {
                guard let right = DMR.hamming16.corrected(DMR.number(rows[r])) else { return nil }
                rows[r] = DMR.bits(right, 16)
            }
            // The bottom row makes each column even. One odd column is a wrong bit in that row; more mean a row was
            // mended into another word.
            guard (0..<16).count(where: { c in rows.reduce(false) { $0 != $1[c] } }) <= 1 else { return nil }
            let lc = DMR.bytes(Array(rows[0][..<11]) + Array(rows[1][..<11]) + (2..<7).flatMap { rows[$0][..<10] })
            return lc.reduce(0) { $0 + Int($1) } % 31 == DMR.number((2..<7).map { rows[$0][10] }) ? lc : nil
        }
    }

    // MARK: What a link control says

    /// Table 7.1 to 7.5 of part 2. Only the standard feature set: makers may define their own meanings.
    enum Link: Equatable {
        /// To a talkgroup (`group`) or to one radio, from one radio, by their numbers.
        case call(group: Bool, to: Int, from: Int)
        /// The first part of the name the speaker set: its coding (7-bit, ISO 8-bit, UTF-8, UTF-16), length and 49 bits.
        case aliasStart(format: Int, length: Int, bits: [Bool])
        /// Parts 1 to 3 of the rest, 56 bits each.
        case alias(part: Int, bits: [Bool])
        /// Where the speaker's radio is, and how sure it is of that: 0 means within 2 m, 6 more than 200 km, 7 unknown.
        case place(latitude: Double, longitude: Double, error: Int)

        init?(_ lc: [UInt8]) {
            guard lc.count == 9 else { return nil }
            let opcode = Int(lc[0] & 0x3F), standard = lc[1] == 0, data = DMR.bits(Array(lc[2...]))
            switch opcode {
            // Calls look the same under every maker's feature set.
            case 0, 3: self = .call(group: opcode == 0, to: DMR.number(data[8..<32]), from: DMR.number(data[32..<56]))
            case 4 where standard: self = .aliasStart(format: DMR.number(data[0..<2]), length: DMR.number(data[2..<7]), bits: Array(data[7...]))
            case 5...7 where standard: self = .alias(part: opcode - 4, bits: data)
            case 8 where standard:
                func signed(_ r: Range<Int>) -> Double { let v = DMR.number(data[r]), top = 1 << (r.count - 1); return Double(v >= top ? v - 2 * top : v) }
                let latitude = signed(32..<56) * 180 / Double(1 << 24), longitude = signed(7..<32) * 360 / Double(1 << 25)
                self = .place(latitude: latitude, longitude: longitude, error: DMR.number(data[4..<7]))
            default: return nil
            }
        }
        var bytes: [UInt8] {
            func head(_ opcode: Int) -> [Bool] { DMR.bits(opcode, 8) + DMR.bits(0, 8) }
            switch self {
            case .call(let group, let to, let from): return DMR.bytes(head(group ? 0 : 3) + DMR.bits(0, 8) + DMR.bits(to, 24) + DMR.bits(from, 24))
            case .aliasStart(let format, let length, let bits): return DMR.bytes(head(4) + DMR.bits(format, 2) + DMR.bits(length, 5) + bits)
            case .alias(let part, let bits): return DMR.bytes(head(4 + part) + bits)
            case .place(let latitude, let longitude, let error):
                func steps(_ degrees: Double, _ whole: Double, _ n: Int) -> Int { (Int((degrees / whole * Double(1 << n)).rounded()) + (1 << n)) % (1 << n) }
                return DMR.bytes(head(8) + DMR.bits(0, 4) + DMR.bits(error, 3) + DMR.bits(steps(longitude, 360, 25), 25) + DMR.bits(steps(latitude, 180, 24), 24))
            }
        }

        /// A name in as many parts as it needs. The 8 and 16-bit codings leave the first bit of the first part spare.
        static func alias(_ text: String, format: Int = 0) -> [Link] {
            let units: [Int] = switch format {
            case 0, 1: text.unicodeScalars.map { Int($0.value) & (format == 0 ? 0x7F : 0xFF) }
            case 2: text.utf8.map(Int.init)
            default: text.utf16.map(Int.init)
            }
            let size = [7, 8, 8, 16][format], all = (format == 0 ? [] : [false]) + units.flatMap { DMR.bits($0, size) }
            let padded = all + [Bool](repeating: false, count: 49 + 3 * 56)
            let parts = max(0, (all.count - 49 + 55) / 56)
            return [.aliasStart(format: format, length: min(31, units.count), bits: Array(padded[..<49]))] + (0..<min(3, parts)).map { .alias(part: $0 + 1, bits: Array(padded[49 + 56 * $0..<105 + 56 * $0])) }
        }
    }

    /// The name a speaker set, put together from its parts once they have all come.
    struct Alias: Equatable {
        var format = 0, length = 0, start: [Bool]?, parts: [Int: [Bool]] = [:]

        mutating func add(_ link: Link) {
            switch link {
            case .aliasStart(let f, let l, let b):
                if (f, l, b) != (format, length, start ?? []) { parts = [:] }
                format = f; length = l; start = b
            case .alias(let p, let b): parts[p] = b
            default: break
            }
        }
        var text: String? {
            guard let start, length > 0 else { return nil }
            let size = [7, 8, 8, 16][format], need = size * length
            var all = Array(start.dropFirst(format == 0 ? 0 : 1))
            for p in 1...3 where all.count < need { guard let b = parts[p] else { return nil }; all += b }
            guard all.count >= need else { return nil }
            let units = (0..<length).map { DMR.number(all[$0 * size..<($0 + 1) * size]) }
            let s: String? = switch format {
            case 0, 1: String(String.UnicodeScalarView(units.compactMap { Unicode.Scalar(UInt32($0)) }))
            case 2: String(bytes: units.map { UInt8($0) }, encoding: .utf8)
            default: String(utf16CodeUnits: units.map { UInt16($0) }, count: units.count)
            }
            guard let s, !s.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        }
    }

    /// What one turn (time slot) has said lately: who called whom, the speaker's name and place.
    struct Turn: Equatable {
        var group = true, to: Int?, from: Int?, alias = Alias(), latitude: Double?, longitude: Double?

        mutating func add(_ link: Link) {
            switch link {
            case .call(let g, let t, let f):
                // Somebody else speaks: forget the name and place of the one before.
                if f != from { self = Turn() }
                group = g; to = t; from = f
            case .aliasStart, .alias: alias.add(link)
            case .place(let lat, let lon, let error):
                if error < 7, abs(lat) <= 90 { latitude = lat; longitude = lon }
            }
        }
    }

    // MARK: Sending, for the demo and the tests

    /// Who talks to whom in a made-up transmission, with what they set in their radio.
    struct Call {
        var from: Int, to: Int, group = true, alias: String? = nil, latitude: Double? = nil, longitude: Double? = nil
        /// What the bursts B to E of each superframe carry, in turn.
        var links: [Link] {
            var all: [Link] = [.call(group: group, to: to, from: from)]
            if let alias { all += Link.alias(alias) }
            if let latitude, let longitude { all.append(.place(latitude: latitude, longitude: longitude, error: 1)) }
            return all
        }
    }

    static func levels(_ b: [Bool]) -> [Float] { stride(from: 0, to: b.count, by: 2).map { DigitalVoice.level((b[$0] ? 2 : 0) | (b[$0 + 1] ? 1 : 0)) } }
    static func random(_ count: Int, _ seed: inout UInt64) -> [Bool] {
        (0..<count).map { _ in seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return seed >> 40 & 1 == 1 }
    }

    /// Figure 6.5: data in two halves of 98 bits, and between them the colour and the kind of data around the pattern,
    /// which is the voice pattern turned upside down.
    static func dataBurst(_ sync: DigitalVoice.Sync, colour: Int, type: Int, info: [Bool]) -> [Float] {
        let slot = bits(golay.encode(colour << 4 | type), 20)
        return levels(Array(info[..<98]) + slot[..<10]) + sync.symbols.map { -$0 } + levels(Array(slot[10...]) + info[98...])
    }
    /// Figure 6.4: 108 bits of voice on each side of the middle, where the pattern or a piece of link control goes.
    static func voiceBurst(middle: [Float], _ seed: inout UInt64) -> [Float] { levels(random(108, &seed)) + middle + levels(random(108, &seed)) }
    /// The middle of bursts B to F: colour code, whether this begins, goes on or ends a link control, and the piece itself.
    static func embedded(colour: Int, lcss: Int, piece: [Bool]) -> [Float] {
        let emb = bits(quadratic.encode(colour << 3 | lcss), 16)
        return levels(Array(emb[..<8]) + piece + emb[8...])
    }
    /// Figure B.9: before each burst a repeater says which turn it is, spread over 24 bits between 17 others.
    static let turnPlaces = [0, 4, 8, 12, 14, 18, 22]
    static func cach(turn: Int, _ seed: inout UInt64) -> [Float] {
        var b = random(24, &seed)
        for (place, bit) in zip(turnPlaces, bits(hamming7.encode(1 << 3 | turn << 2), 7)) { b[place] = bit }
        return levels(b)
    }
    /// The turn (1 or 2) of the burst after these 24 bits.
    static func turn(cach b: [Bool]) -> Int? { hamming7.decode(number(turnPlaces.map { b[$0] })).map { (($0 >> 2) & 1) + 1 } }

    /// The bursts of one transmission on one turn: with `call`, a header, superframes of six bursts and an ending, then
    /// "nothing to send" to fill `count`. Without, only voice, its pieces of link control made up.
    static func transmission(_ call: Call?, colour: Int, sync: DigitalVoice.Sync, count: Int, _ seed: inout UInt64) -> [[Float]] {
        func superframe(_ n: Int) -> [[Float]] {
            let pieces = call.map { Spread.encode($0.links[n % $0.links.count].bytes) }
            return (0..<6).map { b in
                if b == 0 { return voiceBurst(middle: sync.symbols, &seed) }
                if b == 5 { return voiceBurst(middle: embedded(colour: colour, lcss: 0, piece: [Bool](repeating: false, count: 32)), &seed) }
                return voiceBurst(middle: embedded(colour: colour, lcss: [1, 3, 3, 2][b - 1], piece: pieces?[b - 1] ?? random(32, &seed)), &seed)
            }
        }
        guard call != nil else { return (0..<(count + 5) / 6).flatMap(superframe).prefix(count).map { $0 } }
        // The header and the ending are only there for their kind and colour: their contents are made up.
        let frames = max(1, (count - 2) / 6)
        var out = [dataBurst(sync, colour: colour, type: 1, info: random(196, &seed))] + (0..<frames).flatMap(superframe) + [dataBurst(sync, colour: colour, type: 2, info: random(196, &seed))]
        while out.count < count { out.append(dataBurst(sync, colour: colour, type: 9, info: random(196, &seed))) }
        return out
    }
}
