import Foundation

/// A picture as rows of points, from top to bottom, and how it becomes a PNG file where the system has nothing for that.
struct Bitmap: Equatable {
    /// How many bytes a point has: brightness; red, green, blue; or those and how opaque it is.
    enum Kind: Int { case grey = 1, colour = 3, colourAndAlpha = 4 }
    let width: Int, height: Int, kind: Kind
    var bytes: [UInt8]

    init?(width: Int, height: Int, kind: Kind, bytes: [UInt8]) {
        guard width > 0, height > 0, bytes.count == width * height * kind.rawValue else { return nil }
        self.width = width; self.height = height; self.kind = kind; self.bytes = bytes
    }

    /// Weather maps have no colours, and are three times as small without them.
    private var withoutColour: Bitmap? {
        guard kind == .colour, stride(from: 0, to: bytes.count, by: 3).allSatisfy({ bytes[$0] == bytes[$0 + 1] && bytes[$0] == bytes[$0 + 2] }) else { return nil }
        return Bitmap(width: width, height: height, kind: .grey, bytes: stride(from: 0, to: bytes.count, by: 3).map { bytes[$0] })
    }

    /// A PNG file with these texts in it, such as `Title` and `Description`. Written after the W3C's recommendation.
    func png(_ texts: KeyValuePairs<String, String> = [:]) -> Data {
        let p = withoutColour ?? self
        func big(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(v >> (24 - 8 * $0) & 255) } }
        var out = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        func chunk(_ name: String, _ body: [UInt8]) {
            let b = Array(name.utf8) + body
            out += big(body.count); out += b; out += big(Int(Deflate.crc32(b)))
        }
        chunk("IHDR", big(width) + big(height) + [8, p.kind == .grey ? 0 : p.kind == .colour ? 2 : 6, 0, 0, 0])
        chunk("sRGB", [0])
        for (name, text) in texts where !text.isEmpty {
            // Plain letters go into the oldest kind of text, which every program knows. The other kind has all letters.
            if text.utf8.allSatisfy({ $0 == 10 || (32..<127).contains($0) }) { chunk("tEXt", Array(name.utf8) + [0] + Array(text.utf8)) }
            else { chunk("iTXt", Array(name.utf8) + [0, 0, 0, 0, 0] + Array(text.utf8)) }
        }
        chunk("IDAT", Deflate.zlib(p.filtered()))
        chunk("IEND", [])
        return out
    }

    /// Each point as its difference from its neighbours, which are often alike. For each row, the way that leaves the
    /// smallest numbers is taken, and named in front of it.
    private func filtered() -> [UInt8] {
        let n = kind.rawValue, row = width * n
        return [UInt8](unsafeUninitializedCapacity: (row + 1) * height) { out, count in
            count = (row + 1) * height
            withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 5 * row) { tries in bytes.withUnsafeBufferPointer { b in
                for y in 0..<height {
                    let at = y * row
                    var size = (0, 0, 0, 0, 0)
                    for x in 0..<row {
                        let v = b[at + x], left = x >= n ? Int(b[at + x - n]) : 0, up = y > 0 ? Int(b[at + x - row]) : 0, corner = x >= n && y > 0 ? Int(b[at + x - row - n]) : 0
                        let l = abs(up - corner), u = abs(left - corner), c = abs(left + up - 2 * corner), near = l <= u && l <= c ? left : u <= c ? up : corner
                        func put(_ k: Int, _ guess: Int) -> Int { let d = v &- UInt8(guess); tries[k * row + x] = d; return Int(Int8(bitPattern: d).magnitude) }
                        size.0 += put(0, 0); size.1 += put(1, left); size.2 += put(2, up); size.3 += put(3, (left + up) / 2); size.4 += put(4, near)
                    }
                    let sizes = [size.0, size.1, size.2, size.3, size.4], best = sizes.indices.min { sizes[$0] < sizes[$1] }!
                    out[y * (row + 1)] = UInt8(best)
                    for x in 0..<row { out[y * (row + 1) + 1 + x] = tries[best * row + x] }
                }
            } }
        }
    }
}

/// Packs bytes the way PNG and zip files do. Written after RFC 1950 and 1951.
enum Deflate {
    private static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 != 0 ? c >> 1 ^ 0xEDB8_8320 : c >> 1 } }
    static func crc32(_ b: some Sequence<UInt8>) -> UInt32 { table.withUnsafeBufferPointer { t in ~b.reduce(~0) { $0 >> 8 ^ t[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] } } }

    static func zlib(_ b: [UInt8]) -> [UInt8] {
        var x: UInt32 = 1, y: UInt32 = 0
        for v in b { x += UInt32(v); if x >= 65_521 { x -= 65_521 }; y += x; if y >= 65_521 { y -= 65_521 } }
        return [0x78, 0x9C] + pack(b) + [UInt8(y >> 8), UInt8(y & 255), UInt8(x >> 8), UInt8(x & 255)]
    }

    /// The lowest bit first.
    private struct Bits {
        var bytes: [UInt8] = []
        private var held: UInt64 = 0, count: UInt64 = 0
        mutating func put(_ v: UInt32, _ n: Int) {
            held |= UInt64(v) << count; count += UInt64(n)
            while count >= 8 { bytes.append(UInt8(truncatingIfNeeded: held)); held >>= 8; count -= 8 }
        }
        mutating func align() { if count > 0 { put(0, 8 - Int(count)) } }
    }

    // Lengths and distances come in groups: the first one of each, and how many bits say which of the group it is.
    private static let lengths: [(first: Int, bits: Int)] = groups(count: 28, each: 4, first: 3) + [(258, 0)]
    private static let distances: [(first: Int, bits: Int)] = groups(count: 30, each: 2, first: 1)
    private static func groups(count: Int, each: Int, first: Int) -> [(first: Int, bits: Int)] {
        var at = first
        return (0..<count).map { i in let bits = max(0, i / each - 1); defer { at += 1 << bits }; return (at, bits) }
    }
    private static let lengthGroup: [UInt8] = (0...258).map { n in UInt8(lengths.lastIndex { $0.first <= max(3, n) }!) }
    private static func distanceGroup(_ d: Int) -> Int { guard d > 4 else { return d - 1 }; let k = Int.bitWidth - 1 - (d - 1).leadingZeroBitCount; return 2 * k + (d - 1) >> (k - 1) & 1 }

    /// Repeats what came up to 32 KB before instead of writing it again.
    static func pack(_ b: [UInt8]) -> [UInt8] {
        var out = Bits(), at = 0
        let reach = 32_768, tries = 24
        var last = [Int32](repeating: -1, count: 1 << 15), before = [Int32](repeating: -1, count: reach)
        b.withUnsafeBufferPointer { b in last.withUnsafeMutableBufferPointer { last in before.withUnsafeMutableBufferPointer { before in
            func hash(_ i: Int) -> Int { Int(((UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16) &* 0x9E37_79B1) >> 17) }
            func learn(_ i: Int) { guard i + 2 < b.count else { return }; let h = hash(i); before[i & (reach - 1)] = last[h]; last[h] = Int32(i) }
            repeat {
                /// Either a byte, or a length and a distance.
                var words: [(UInt16, UInt16)] = []
                words.reserveCapacity(65_536)
                var often = [Int](repeating: 0, count: 286), far = [Int](repeating: 0, count: 30)
                while at < b.count, words.count < 65_536 {
                    var length = 0, distance = 0
                    if at + 2 < b.count {
                        let most = min(258, b.count - at)
                        var p = Int(last[hash(at)]), left = tries
                        while p >= 0, at - p < reach, left > 0 {
                            if length == 0 || b[p + length] == b[at + length] {
                                var n = 0
                                while n < most, b[p + n] == b[at + n] { n += 1 }
                                if n > length { length = n; distance = at - p; if n == most { break } }
                            }
                            p = Int(before[p & (reach - 1)]); left -= 1
                        }
                    }
                    if length >= 3 {
                        words.append((UInt16(length), UInt16(distance)))
                        often[257 + Int(lengthGroup[length])] += 1; far[distanceGroup(distance)] += 1
                        for i in at..<at + length { learn(i) }
                        at += length
                    } else {
                        words.append((UInt16(b[at]), 0)); often[Int(b[at])] += 1
                        learn(at); at += 1
                    }
                }
                often[256] = 1
                if b.isEmpty { often[0] = 1 }
                write(words, often, far, isLast: at == b.count, &out)
            } while at < b.count
        } } }
        out.align()
        return out.bytes
    }

    private static func write(_ words: [(UInt16, UInt16)], _ often: [Int], _ far: [Int], isLast: Bool, _ out: inout Bits) {
        // Two codes are the least a tree can have.
        var far = far
        for i in 0..<2 where far.count(where: { $0 > 0 }) < 2 && far[i] == 0 { far[i] = 1 }
        let a = Huffman(often, most: 15), d = Huffman(far, most: 15)
        // The lengths of all codes, which are all that is needed to make them again: repeated ones shortened, and packed the same way.
        let all = a.lengths + d.lengths
        var short: [(code: Int, extra: Int, bits: Int)] = [], i = 0
        while i < all.count {
            var n = 1
            while i + n < all.count, all[i + n] == all[i] { n += 1 }
            i += n
            if all[i - 1] == 0 {
                while n >= 11 { let k = min(n, 138); short.append((18, k - 11, 7)); n -= k }
                if n >= 3 { short.append((17, n - 3, 3)); n = 0 }
            } else if n >= 4 {
                short.append((all[i - 1], 0, 0)); n -= 1
                while n >= 3 { let k = min(n, 6); short.append((16, k - 3, 2)); n -= k }
            }
            for _ in 0..<n { short.append((all[i - 1], 0, 0)) }
        }
        var used = [Int](repeating: 0, count: 19)
        for s in short { used[s.code] += 1 }
        let c = Huffman(used, most: 7), order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        out.put(isLast ? 1 : 0, 1); out.put(2, 2); out.put(29, 5); out.put(29, 5); out.put(15, 4)
        for k in order { out.put(UInt32(c.lengths[k]), 3) }
        for s in short { out.put(c.codes[s.code], c.lengths[s.code]); out.put(UInt32(s.extra), s.bits) }
        for (v, distance) in words {
            guard distance > 0 else { out.put(a.codes[Int(v)], a.lengths[Int(v)]); continue }
            let g = Int(lengthGroup[Int(v)]), h = distanceGroup(Int(distance))
            out.put(a.codes[257 + g], a.lengths[257 + g]); out.put(UInt32(Int(v) - lengths[g].first), lengths[g].bits)
            out.put(d.codes[h], d.lengths[h]); out.put(UInt32(Int(distance) - distances[h].first), distances[h].bits)
        }
        out.put(a.codes[256], a.lengths[256])
    }

    /// Short codes for what is frequent.
    private struct Huffman {
        var lengths: [Int], codes: [UInt32]
        init(_ often: [Int], most: Int) {
            var weights = often
            while true {
                // The two rarest go together into a new one, until only one is left.
                var parents = [Int](repeating: -1, count: often.count), alive = often.indices.filter { weights[$0] > 0 }.sorted { weights[$0] > weights[$1] }, sums = weights
                var made: [Int] = [], next = 0
                func rarest() -> Int {
                    if let l = alive.last, next >= made.count || sums[l] <= sums[made[next]] { alive.removeLast(); return l }
                    next += 1; return made[next - 1]
                }
                while alive.count + made.count - next > 1 {
                    let x = rarest(), y = rarest(), new = parents.count
                    sums.append(sums[x] + sums[y]); parents.append(-1); parents[x] = new; parents[y] = new; made.append(new)
                }
                lengths = often.indices.map { i in var n = 0, k = i; while parents[k] >= 0 { n += 1; k = parents[k] }; return n }
                if lengths.max()! <= most { break }
                weights = weights.map { $0 > 0 ? $0 / 4 + 1 : 0 }       // flatter, so that no code gets too long
            }
            var next = [UInt32](repeating: 0, count: most + 2)
            for n in 1...most { next[n + 1] = (next[n] + UInt32(lengths.count { $0 == n })) << 1 }
            codes = lengths.map { n in
                guard n > 0 else { return 0 }
                defer { next[n] += 1 }
                return (0..<n).reduce(0) { $0 << 1 | next[n] >> UInt32($1) & 1 }     // turned around, the highest bit first
            }
        }
    }
}
