import Accelerate
import Foundation

/// The satellite's way of packing pictures: eight by eight points at a time, much like JPEG, with its standard tables.
enum PictureCode {
    static let order = [0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
                        35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63]
    private static let coarseness = [16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, 14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62,
                                     18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92, 49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99]
    static func steps(quality q: Int) -> [Float] {
        let k = q < 50 ? 5_000 / max(1, q) : 200 - 2 * min(q, 100)
        return coarseness.map { Float(max(1, ($0 * k / 50 + 1) / 2)) }
    }

    /// Huffman codes of JPEG's tables for brightness (ITU T.81, annex K), as length, code and value.
    struct Code { var length: Int, bits: Int, value: Int }
    private static func codes(_ counts: [Int], _ values: [Int]) -> [Code] {
        var out: [Code] = [], code = 0, k = 0
        for (i, n) in counts.enumerated() { for _ in 0..<n { out.append(Code(length: i + 1, bits: code, value: values[k])); code += 1; k += 1 }; code <<= 1 }
        return out
    }
    static let levels = codes([0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0], Array(0...11))
    static let details = codes([0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 125], [
        0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xA1, 0x08, 0x23, 0x42, 0xB1, 0xC1, 0x15, 0x52, 0xD1, 0xF0,
        0x24, 0x33, 0x62, 0x72, 0x82] + [9, 10] + [0x16...0x1A, 0x25...0x2A, 0x34...0x3A, 0x43...0x4A, 0x53...0x5A, 0x63...0x6A, 0x73...0x7A, 0x83...0x8A, 0x92...0x9A, 0xA2...0xAA, 0xB2...0xBA,
        0xC2...0xCA, 0xD2...0xDA, 0xE1...0xEA, 0xF1...0xFA].flatMap { Array($0) })
    /// For each 16 bits that may come next: length of the code and its value.
    private static func table(_ c: [Code]) -> [(UInt8, UInt8)] {
        var t = [(UInt8, UInt8)](repeating: (0, 0), count: 65_536)
        for k in c { for i in (k.bits << (16 - k.length))..<((k.bits + 1) << (16 - k.length)) { t[i] = (UInt8(k.length), UInt8(k.value)) } }
        return t
    }
    private static let levelTable = table(levels), detailTable = table(details)

    /// Waves of the cosine transform.
    private static let waves: [Float] = (0..<64).map { i -> Float in
        let wave = Double(i / 8), point = Double(i % 8)
        let height = wave == 0 ? 0.5 * 0.5.squareRoot() : 0.5
        return Float(height * cos((2 * point + 1) * wave * .pi / 16))
    }
    static func transform(_ x: [Float], forward: Bool) -> [Float] {
        var turned = waves
        vDSP_mtrans(waves, 1, &turned, 1, 8, 8)
        let (a, b) = forward ? (waves, turned) : (turned, waves)
        var half = x, out = x
        vDSP_mmul(a, 1, x, 1, &half, 1, 8, 8, 8)
        vDSP_mmul(half, 1, b, 1, &out, 1, 8, 8, 8)
        return out
    }

    /// Unpacks 14 blocks into 8 rows of 112 points. Nothing if the data makes no sense.
    static func unpack(_ data: ArraySlice<UInt8>, quality: Int) -> [UInt8]? {
        let d = Array(data) + [0, 0, 0, 0], end = data.count * 8
        var at = 0, level = 0, out = [UInt8](repeating: 0, count: 8 * 112)
        func peek(_ n: Int) -> Int {
            guard n > 0 else { return 0 }
            let i = at / 8
            guard i + 3 < d.count else { return 0 }
            let v = Int(d[i]) << 24 | Int(d[i + 1]) << 16 | Int(d[i + 2]) << 8 | Int(d[i + 3])
            return v >> (32 - n - at % 8) & ((1 << n) - 1)
        }
        func number(_ n: Int) -> Int { let v = peek(n); at += n; return n == 0 ? 0 : v >> (n - 1) == 1 ? v : v - (1 << n) + 1 }
        let steps = steps(quality: quality)
        for block in 0..<14 {
            var c = [Float](repeating: 0, count: 64)
            let l = levelTable[peek(16)]
            guard l.0 > 0, at < end else { return nil }
            at += Int(l.0)
            level += number(Int(l.1))
            c[0] = Float(level) * steps[0]
            var k = 1
            while k < 64 {
                let s = detailTable[peek(16)]
                guard s.0 > 0, at < end else { return nil }
                at += Int(s.0)
                if s.1 == 0 { break }
                k += Int(s.1 >> 4)
                let v = number(Int(s.1 & 15))
                guard k < 64 else { return nil }
                c[order[k]] = Float(v) * steps[order[k]]
                k += 1
            }
            let p = transform(c, forward: false)
            for y in 0..<8 { for x in 0..<8 { out[y * 112 + block * 8 + x] = UInt8(max(0, min(255, (p[y * 8 + x] + 128).rounded()))) } }
        }
        return out
    }

    /// The reverse, for the demo and the tests.
    static func pack(_ points: [UInt8], quality: Int) -> [UInt8] {
        var bits: [Bool] = [], level = 0
        func put(_ v: Int, _ n: Int) { for i in stride(from: n - 1, through: 0, by: -1) { bits.append(v >> i & 1 == 1) } }
        func put(_ c: [Code], _ value: Int) { let k = c.first { $0.value == value }!; put(k.bits, k.length) }
        func size(_ v: Int) -> Int { v == 0 ? 0 : Int.bitWidth - abs(v).leadingZeroBitCount }
        func number(_ v: Int) { let n = size(v); put(v < 0 ? v + (1 << n) - 1 : v, n) }
        let steps = steps(quality: quality)
        for block in 0..<14 {
            let x = (0..<64).map { Float(points[$0 / 8 * 112 + block * 8 + $0 % 8]) - 128 }, t = transform(x, forward: true)
            let c = order.map { Int((t[$0] / steps[$0]).rounded()) }
            put(levels, size(c[0] - level)); number(c[0] - level)
            level = c[0]
            var zeros = 0
            for v in c[1...] {
                if v == 0 { zeros += 1; continue }
                while zeros > 15 { put(details, 0xF0); zeros -= 16 }
                put(details, zeros << 4 | size(v)); number(v)
                zeros = 0
            }
            if zeros > 0 { put(details, 0) }
        }
        while bits.count % 8 != 0 { bits.append(true) }
        return stride(from: 0, to: bits.count, by: 8).map { i in (0..<8).reduce(0) { $0 << 1 | (bits[i + $1] ? 1 : 0) } }
    }
}

/// Puts the strips of one pass together.
struct WeatherPicture {
    static let width = 1_568
    /// Strips in one picture. The longest pass brings some 800.
    static let most = 1_000
    /// Strips of eight lines by channel (64 and 65 visible light, 66 near infrared, 67 to 69 heat) and by the number their first packet would have.
    private var strips: [Int: [Int: [UInt8]]] = [:]
    private var last: Int?
    private(set) var packets = 0
    /// Lines received so far, in the channel with most of them.
    var lines: Int { (strips.values.map(\.count).max() ?? 0) * 8 }

    mutating func add(_ p: LRPTFrames.Packet) {
        let count = last.map { $0 + (p.count - $0 % 16_384 + 16_384 + 8_192) % 16_384 - 8_192 } ?? p.count + 16_384
        last = count
        guard (64...69).contains(p.channel), p.data.count > 8 else { return }
        let place = Int(p.data[0])
        guard place % 14 == 0, place < 196, p.data[5] > 0, let part = PictureCode.unpack(p.data[6...], quality: Int(p.data[5])) else { return }
        let start = count - place / 14
        var s = strips[p.channel]?[start] ?? [UInt8](repeating: 0, count: 8 * Self.width)
        for y in 0..<8 { for x in 0..<112 { s[y * Self.width + place * 8 + x] = max(1, part[y * 112 + x]) } }     // 0 stays "not received"
        strips[p.channel, default: [:]][start] = s
        packets += 1
    }

    /// Each channel as rows of `width` points, all of the same height. 0 is missing.
    func channels() -> (rows: Int, points: [Int: [UInt8]]) {
        // Packets are numbered across channels, so one strip to the next is always the same step.
        let steps = strips.values.flatMap { s -> [Int] in let k = s.keys.sorted(); return zip(k.dropFirst(), k).map { $0 - $1 } }
        guard let step = steps.min(), let lead = strips.keys.min() else { return (0, [:]) }
        // A number that isn't a whole step away comes from a damaged packet.
        let first = strips[lead]!.keys.min()!
        var numbered: [Int: [Int: [UInt8]]] = [:]
        for (c, s) in strips {
            let phases = Dictionary(grouping: s.keys) { (($0 - first) % step + step) % step }, usual = phases.max { $0.value.count < $1.value.count }!
            for k in usual.value { numbered[c, default: [:]][Int((Double(k - first - usual.key) / Double(step)).rounded())] = s[k] }
        }
        let all = numbered.values.flatMap(\.keys), from = all.min()!, rows = min(all.max()! - from + 1, Self.most)
        return (rows * 8, numbered.mapValues { s in
            var out = [UInt8](repeating: 0, count: rows * 8 * Self.width)
            for (k, v) in s where k - from < rows { out.replaceSubrange((k - from) * 8 * Self.width..<(k - from + 1) * 8 * Self.width, with: v) }
            return out
        })
    }

    /// The scanner turns at a constant speed and looks sideways at the edges, where a point covers more ground.
    /// For each kilometre from left to right: where it is in a line as received.
    private static let ground: [Float] = {
        let radius = 6_371.0, height = 820.0, edge = 55.0 * .pi / 180
        func km(_ p: Double) -> Double { let a = (p - 783.5) / 784 * edge; return radius * (asin((radius + height) / radius * sin(a)) - a) }
        let half = Int(km(1_567)), steps = (0..<width).map { km(Double($0)) }
        var out: [Float] = [], i = 0
        for k in -half...half {
            while i < width - 2, steps[i + 1] < Double(k) { i += 1 }
            out.append(Float(Double(i) + (Double(k) - steps[i]) / (steps[i + 1] - steps[i])))
        }
        return out
    }()

    /// What is worth looking at, best first. `turned` puts north on top when the satellite flew north.
    func pictures(turned: Bool) -> [(name: String, picture: Picture)] {
        let (rows, c) = channels()
        guard rows > 0 else { return [] }
        /// Darkest and brightest points that matter.
        func limits(_ p: [UInt8]) -> (Float, Float) {
            var n = [Int](repeating: 0, count: 256)
            for v in p { n[Int(v)] += 1 }
            let all = n[1...].reduce(0, +)
            func at(_ part: Double) -> Float { var s = 0; for i in 1..<256 { s += n[i]; if Double(s) >= part * Double(all) { return Float(i) } }; return 255 }
            return (at(0.01), at(0.99))
        }
        let wide = Self.ground.count
        func draw(_ use: [Int], inverted: Bool) -> Picture {
            let scaled = use.map { k -> [UInt8] in
                let p = c[k]!, (low, high) = limits(p), gain = 254 / max(high - low, 12)
                let curve = (0..<256).map { v -> UInt8 in
                    let x = max(0, min(254, (Float(v) - low) * gain))
                    return v == 0 ? 0 : UInt8((inverted ? 254 - x : x) + 1)
                }
                var out = [UInt8](repeating: 0, count: rows * wide)
                for y in 0..<rows { for x in 0..<wide {
                    let f = Self.ground[x], i = Int(f), a = p[y * Self.width + i], b = p[y * Self.width + i + 1]
                    let v = a == 0 || b == 0 ? max(a, b) : UInt8((Float(a) + (Float(b) - Float(a)) * (f - Float(i))).rounded())
                    out[turned ? rows * wide - 1 - y * wide - x : y * wide + x] = curve[Int(v)]
                } }
                return out
            }
            var rgb = [UInt8](repeating: 0, count: rows * wide * 3)
            for (k, s) in scaled.enumerated() { for i in s.indices { rgb[i * 3 + k] = s[i] } }
            return Picture(mode: "Meteor-M", width: wide, height: rows, rgb: rgb, progress: 1)
        }
        // In the dark the channels for visible light are still sent, but nearly black.
        let lit = [64, 65, 66].filter { k in c[k].map { let l = limits($0); return l.1 > 24 && l.1 - l.0 > 16 } ?? false }
        var out: [(String, Picture)] = []
        if lit.contains(64), lit.contains(65) { out.append(("Daylight", draw([65, 65, 64], inverted: false))) }
        else if let k = lit.first { out.append(("Daylight", draw([k, k, k], inverted: false))) }
        // Cold clouds send little heat, so they come out dark. Turned around they are white, as everybody expects.
        if let k = [68, 67, 69].first(where: { c[$0] != nil }) { out.append(("Infrared", draw([k, k, k], inverted: true))) }
        return out
    }
}
