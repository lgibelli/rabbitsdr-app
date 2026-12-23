import Foundation

/// Unpacks .xz data (LZMA2), the way the app's list of JS8 words is packed. The Mac brings this along, Foundation elsewhere
/// doesn't. Written after the description of the format that is in the public domain with the LZMA SDK.
enum XZ {
    static func unpack(_ d: Data) -> Data? {
        #if canImport(Darwin) && !PORTABLE
        return try? (d as NSData).decompressed(using: .lzma) as Data
        #else
        return unpack([UInt8](d)).map { Data($0) }
        #endif
    }

    /// Nil if anything about it is wrong. A checksum of what comes out is only looked at if it is a CRC-32 or there is none;
    /// other kinds are left unchecked.
    static func unpack(_ b: [UInt8]) -> [UInt8]? {
        // The header: six bytes that say what this is, two about the checksum, and a checksum of those two.
        guard b.count >= 32, Array(b[..<6]) == [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0], b[6] == 0, b[7] < 16, little(b, 8) == Deflate.crc32(b[6..<8]) else { return nil }
        let check = Int(b[7]), size = check == 0 ? 0 : 4 << ((check - 1) / 3)
        var at = 12, out: [UInt8] = []
        // One block after the other, until the list of blocks comes, which begins with a zero.
        while at < b.count, b[at] != 0 {
            let head = (Int(b[at]) + 1) * 4
            guard at + head <= b.count, little(b, at + head - 4) == Deflate.crc32(b[at..<at + head - 4]) else { return nil }
            var i = at + 2
            func number() -> Int? {
                var v = 0
                for k in 0..<9 { guard i < at + head - 4 else { return nil }; let x = b[i]; i += 1; v |= Int(x & 127) << (7 * k); if x < 128 { return v } }
                return nil
            }
            let flags = b[at + 1]
            guard flags & 0x3F == 0 else { return nil }                 // one filter only
            if flags & 0x40 != 0, number() == nil { return nil }
            if flags & 0x80 != 0, number() == nil { return nil }
            guard number() == 0x21, number() == 1 else { return nil }   // LZMA2
            let begin = out.count
            var reader = LZMA(b, from: at + head)
            swap(&reader.out, &out)
            guard let end = reader.chunks() else { return nil }
            swap(&reader.out, &out)
            // Filled up to a multiple of four, then the checksum.
            at += (end - at + 3) / 4 * 4
            guard at + size <= b.count else { return nil }
            if check == 1, little(b, at) != Deflate.crc32(out[begin...]) { return nil }
            at += size
        }
        return at < b.count ? out : nil
    }
    private static func little(_ b: [UInt8], _ i: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(b[i + $1]) << (8 * UInt32($1)) } }
}

/// Every yes or no in the packed data is guessed from how the last ones like it went, and what was likely takes less than a bit.
private struct Coder {
    let bytes: [UInt8]
    var at: Int, end = 0, range: UInt32 = 0, code: UInt32 = 0

    @inline(__always) mutating func more() {
        guard range < 1 << 24 else { return }
        range <<= 8; code = code << 8 | (at < end ? UInt32(bytes[at]) : 0); at += 1
    }
    /// `p` says how likely a no is, in parts of 2048.
    @inline(__always) mutating func bit(_ p: inout UInt16) -> Int {
        more()
        let edge = (range >> 11) * UInt32(p)
        if code < edge { range = edge; p += (2_048 - p) >> 5; return 0 }
        range -= edge; code -= edge; p -= p >> 5
        return 1
    }
    /// Several, the highest first. Each depends on those before it.
    mutating func bits(_ n: Int, _ p: inout [UInt16], _ from: Int = 0) -> Int {
        var v = 1
        for _ in 0..<n { v = v << 1 | bit(&p[from + v]) }
        return v - 1 << n
    }
    mutating func backwards(_ n: Int, _ p: inout [UInt16], _ from: Int = 0) -> Int {
        var v = 1, out = 0
        for k in 0..<n { let b = bit(&p[from + v]); v = v << 1 | b; out |= b << k }
        return out
    }
    /// Nothing is known about these.
    mutating func even(_ n: Int) -> Int {
        var v = 0
        for _ in 0..<n { more(); range >>= 1; if code >= range { code -= range; v = v << 1 | 1 } else { v <<= 1 } }
        return v
    }
    /// Is it above 9, is it above 17, then 3, 3 or 8 bits; the short ones depend on the place.
    mutating func length(_ p: inout [UInt16], _ place: Int) -> Int {
        if bit(&p[0]) == 0 { return 2 + bits(3, &p, 2 + 8 * place) }
        if bit(&p[1]) == 0 { return 10 + bits(3, &p, 130 + 8 * place) }
        return 18 + bits(8, &p, 258)
    }
    static let lengthSize = 514
}

/// LZMA: a byte, or a repeat of what came before.
private struct LZMA {
    private var coder: Coder
    var out: [UInt8] = []
    /// Where the current dictionary begins in `out`.
    private var start = 0
    private var literalBefore = 0, literalAt = 0, turn = 0          // the three settings of a stream: lc, lp and pb
    private var state = 0, back = [0, 0, 0, 0]
    private var isMatch: [UInt16] = [], isBack: [UInt16] = [], isBack0: [UInt16] = [], isBack1: [UInt16] = [], isBack2: [UInt16] = [], isLong: [UInt16] = []
    private var slots: [UInt16] = [], special: [UInt16] = [], align: [UInt16] = [], literals: [UInt16] = [], lengths: [UInt16] = [], backLengths: [UInt16] = []

    init(_ b: [UInt8], from: Int) { coder = Coder(bytes: b, at: from) }

    private mutating func forget() {
        func half(_ n: Int) -> [UInt16] { [UInt16](repeating: 1_024, count: n) }
        state = 0; back = [0, 0, 0, 0]
        isMatch = half(192); isBack = half(12); isBack0 = half(12); isBack1 = half(12); isBack2 = half(12); isLong = half(192)
        slots = half(256); special = half(128); align = half(16); literals = half(0x300 << (literalBefore + literalAt)); lengths = half(Coder.lengthSize); backLengths = half(Coder.lengthSize)
    }

    /// LZMA2: pieces of up to 2 MB, packed or not. Returns where they end.
    mutating func chunks() -> Int? {
        var isReady = false, hasDictionary = false
        let bytes = coder.bytes
        while coder.at < bytes.count {
            var at = coder.at
            let kind = bytes[at]
            if kind == 0 { return at + 1 }
            guard at + 6 <= bytes.count else { return nil }
            let low = Int(bytes[at + 1]) << 8 | Int(bytes[at + 2])
            if kind < 0x80 {
                guard kind < 3, kind == 1 || hasDictionary, at + 4 + low <= bytes.count else { return nil }
                if kind == 1 { start = out.count; hasDictionary = true }
                out += bytes[at + 3..<at + 4 + low]
                coder.at += 4 + low
                continue
            }
            let size = Int(kind & 0x1F) << 16 | low, packed = Int(bytes[at + 3]) << 8 | Int(bytes[at + 4]), what = kind >> 5 & 3
            at += 5
            if what == 3 { start = out.count; hasDictionary = true }
            if what >= 2 {
                let p = Int(bytes[at]); at += 1
                guard p < 225 else { return nil }
                literalBefore = p % 9; literalAt = p / 9 % 5; turn = p / 45
                guard literalBefore + literalAt <= 4 else { return nil }
                isReady = true
            }
            guard isReady, hasDictionary, packed >= 4, at + packed + 1 <= bytes.count, bytes[at] == 0 else { return nil }
            if what >= 1 { forget() }
            coder.range = .max; coder.code = (1..<5).reduce(0) { $0 << 8 | UInt32(bytes[at + $1]) }
            coder.at = at + 5; coder.end = at + packed + 1
            guard unpack(size + 1), coder.at == coder.end, coder.code == 0 else { return nil }
        }
        return nil
    }

    private mutating func unpack(_ size: Int) -> Bool {
        let whole = out.count + size
        out.reserveCapacity(whole)
        while out.count < whole {
            guard coder.at <= coder.end + 1 else { return false }
            let here = out.count - start, place = here & (1 << turn - 1), last = here > 0 ? Int(out[out.count - 1]) : 0
            if coder.bit(&isMatch[state << 4 | place]) == 0 {
                let base = 0x300 * ((here & (1 << literalAt - 1)) << literalBefore | last >> (8 - literalBefore))
                var v = 1
                if state >= 7 {
                    // After a repeat, the byte that would have come next is a good hint, because it's another one.
                    guard back[0] < here else { return false }
                    var hint = Int(out[out.count - back[0] - 1])
                    while v < 256 {
                        let h = hint >> 7 & 1, b = coder.bit(&literals[base + (1 + h) << 8 + v])
                        hint <<= 1; v = v << 1 | b
                        if h != b { break }
                    }
                }
                while v < 256 { v = v << 1 | coder.bit(&literals[base + v]) }
                out.append(UInt8(v & 255))
                state = state < 4 ? 0 : state < 10 ? state - 3 : state - 6
                continue
            }
            let n: Int
            if coder.bit(&isBack[state]) == 0 {
                n = coder.length(&lengths, place)
                let slot = coder.bits(6, &slots, min(n - 2, 3) << 6)
                var far = slot
                if slot >= 4 {
                    let more = slot >> 1 - 1
                    far = (2 | slot & 1) << more
                    if slot < 14 { far += coder.backwards(more, &special, far - slot) } else { far += coder.even(more - 4) << 4; far += coder.backwards(4, &align) }
                }
                guard far != 0xFFFF_FFFF else { return false }          // an end that LZMA2 doesn't use
                back = [far, back[0], back[1], back[2]]
                state = state < 7 ? 7 : 10
            } else {
                if coder.bit(&isBack0[state]) == 0 {
                    if coder.bit(&isLong[state << 4 | place]) == 0 {
                        guard back[0] < here else { return false }
                        out.append(out[out.count - back[0] - 1])
                        state = state < 7 ? 9 : 11
                        continue
                    }
                } else if coder.bit(&isBack1[state]) == 0 { back.swapAt(0, 1) }
                else if coder.bit(&isBack2[state]) == 0 { back = [back[2], back[0], back[1], back[3]] }
                else { back = [back[3], back[0], back[1], back[2]] }
                n = coder.length(&backLengths, place)
                state = state < 7 ? 8 : 11
            }
            guard back[0] < here, out.count + n <= whole else { return false }
            for _ in 0..<n { out.append(out[out.count - back[0] - 1]) }
        }
        coder.more()
        return true
    }
}
