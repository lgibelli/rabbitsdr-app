import Foundation

/// Sound files that lose nothing and need no licence: FLAC, as far as this app needs it, with one channel of 16 bits.
/// Written after RFC 9639. Used where the system brings no AAC along.
///
/// The sound is cut into blocks. In each, every sample is guessed from the few before it, and only by how much the guess
/// was wrong is written down, with few bits for small numbers.
enum Flac {
    enum Problem: LocalizedError {
        case notFlac, unsupported
        var errorDescription: String? {
            switch self {
            case .notFlac: "This isn’t a FLAC file."
            case .unsupported: "This FLAC file is of a kind the app doesn’t write."
            }
        }
    }
    static let block = 4_096

    // MARK: Checksums

    private static let table8: [UInt8] = (0..<256).map { i in (0..<8).reduce(UInt8(i)) { c, _ in c & 0x80 != 0 ? c << 1 ^ 0x07 : c << 1 } }
    private static let table16: [UInt16] = (0..<256).map { i in (0..<8).reduce(UInt16(i) << 8) { c, _ in c & 0x8000 != 0 ? c << 1 ^ 0x8005 : c << 1 } }
    fileprivate static func crc8(_ b: ArraySlice<UInt8>) -> UInt8 { b.reduce(0) { table8[Int($0 ^ $1)] } }
    fileprivate static func crc16(_ b: ArraySlice<UInt8>) -> UInt16 {
        b.withUnsafeBufferPointer { b in table16.withUnsafeBufferPointer { t in b.reduce(0) { $0 << 8 ^ t[Int(UInt8($0 >> 8) ^ $1)] } } }
    }

    // MARK: Bits

    /// Puts numbers of any width one after the other, the highest bit first.
    fileprivate struct Bits {
        var bytes: [UInt8] = []
        private var held: UInt64 = 0, count = 0
        mutating func put(_ v: UInt64, _ n: Int) {      // up to 32 bits at once
            held = held << n | v & (1 << n - 1); count += n
            while count >= 8 { count -= 8; bytes.append(UInt8(truncatingIfNeeded: held >> count)) }
        }
        mutating func zeros(_ n: Int) { var n = n; while n > 0 { let k = min(n, 32); put(0, k); n -= k } }
        /// Fills the last byte.
        mutating func align() { if count > 0 { put(0, 8 - count) } }
    }

    fileprivate struct BitReader {
        let bytes: [UInt8]
        /// In bits.
        private(set) var at: Int
        init(_ b: [UInt8], from byte: Int) { bytes = b; at = byte * 8 }
        var byte: Int { (at + 7) / 8 }
        mutating func align() { at = byte * 8 }
        /// The next 32 bits, with zeros behind the end of the file.
        private func window() -> UInt32 {
            let i = at >> 3
            var v: UInt64 = 0
            for k in 0..<5 { v = v << 8 | (i + k < bytes.count ? UInt64(bytes[i + k]) : 0) }
            return UInt32(truncatingIfNeeded: v >> (8 - UInt64(at & 7)))
        }
        mutating func take(_ n: Int) -> UInt32? {       // up to 32
            guard at + n <= bytes.count * 8 else { return nil }
            defer { at += n }
            return n == 0 ? 0 : window() >> (32 - UInt32(n))
        }
        mutating func signed(_ n: Int) -> Int32? { take(n).map { n == 0 ? 0 : Int32(bitPattern: $0 << (32 - UInt32(n))) >> (32 - Int32(n)) } }
        /// Zeros up to the next one.
        mutating func zeros() -> Int? {
            var n = 0
            while at < bytes.count * 8 {
                let w = window()
                if w != 0 { let z = w.leadingZeroBitCount; at += z + 1; return at <= bytes.count * 8 ? n + z : nil }
                n += 32; at += 32
            }
            return nil
        }
    }

    // MARK: Blocks

    private static let rates = [88_200: 1, 176_400: 2, 192_000: 3, 8_000: 4, 16_000: 5, 22_050: 6, 24_000: 7, 32_000: 8, 44_100: 9, 48_000: 10, 96_000: 11]

    /// How a block is cut into parts, and with how many bits the small numbers of each are written.
    private struct Rice { var order: Int, widths: [Int], bits: Int }
    private static func rice(_ e: UnsafeBufferPointer<UInt32>, guessed: Int, of n: Int) -> Rice {
        // Every part has the same number of samples, and the first one lacks those that nothing was guessed for.
        var order = min(8, n.trailingZeroBitCount)
        while order > 0, n >> order <= guessed { order -= 1 }
        var sums = [UInt64](repeating: 0, count: 1 << order)
        let size = n >> order
        for (i, v) in e.enumerated() { sums[(i + guessed) / size] += UInt64(v) }
        var best: Rice?
        while true {
            let size = n >> order
            var widths: [Int] = [], bits = 6
            for (k, sum) in sums.enumerated() {
                let count = UInt64(size - (k == 0 ? guessed : 0))
                // The bits this takes, to within one for each number.
                func cost(_ w: Int) -> UInt64 { count * UInt64(w + 1) + (w == 0 ? sum : (sum - min(sum, count >> 1)) >> UInt64(w)) }
                let middle = count == 0 ? 0 : max(0, 63 - (sum / count + 1).leadingZeroBitCount)
                let w = (max(0, middle - 1)...max(0, middle + 1)).map { min(14, $0) }.min { cost($0) < cost($1) }!
                widths.append(w); bits += 4 + Int(cost(w))
            }
            if best == nil || bits < best!.bits { best = Rice(order: order, widths: widths, bits: bits) }
            guard order > 0 else { return best! }
            order -= 1
            sums = stride(from: 0, to: sums.count, by: 2).map { sums[$0] + sums[$0 + 1] }
        }
    }

    fileprivate static func frame(_ x: ArraySlice<Int16>, number: Int, rate: Int) -> [UInt8] {
        let n = x.count
        var out = Bits()
        out.bytes.reserveCapacity(2 * n + 32)
        out.put(0xFFF8, 16)
        out.put(n == block ? 0b1100 : 0b0111, 4)
        let known = rates[rate]
        out.put(UInt64(known ?? 0b1101), 4)
        out.put(0b0000_1000, 8)                         // one channel, 16 bits
        // Which block it is, written like a letter in UTF-8.
        if number < 0x80 { out.put(UInt64(number), 8) } else {
            var more = 1
            while number >> (6 * more + 6 - more) > 0 { more += 1 }
            out.put(UInt64((0xFF00 >> (more + 1)) & 0xFF | number >> (6 * more)), 8)
            for k in stride(from: more - 1, through: 0, by: -1) { out.put(UInt64(0x80 | number >> (6 * k) & 0x3F), 8) }
        }
        if n != block { out.put(UInt64(n - 1), 16) }
        if known == nil { out.put(UInt64(rate), 16) }
        out.put(UInt64(crc8(out.bytes[...])), 8)

        x.withUnsafeBufferPointer { x in
            if x.allSatisfy({ $0 == x[0] }) { out.put(0, 8); out.put(UInt64(UInt16(bitPattern: x[0])), 16); return }
            // Guesses: nothing, the last sample, a straight line through the last two, a curve through the last three or four.
            var size = [UInt64](repeating: 0, count: 5), before: (Int32, Int32, Int32, Int32) = (0, 0, 0, 0)
            for i in 0..<n {
                let e0 = Int32(x[i]), e1 = e0 - before.0, e2 = e1 - before.1, e3 = e2 - before.2, e4 = e3 - before.3
                before = (e0, e1, e2, e3)
                if i >= 4 { size[0] += UInt64(e0.magnitude); size[1] += UInt64(e1.magnitude); size[2] += UInt64(e2.magnitude); size[3] += UInt64(e3.magnitude); size[4] += UInt64(e4.magnitude) }
            }
            let guess = n <= 4 ? 0 : size.indices.min { size[$0] < size[$1] }!
            let wrong = [UInt32](unsafeUninitializedCapacity: n - guess) { e, count in
                func at(_ i: Int) -> Int32 { Int32(x[i]) }
                for i in guess..<n {
                    let v: Int32 = switch guess {
                    case 0: at(i)
                    case 1: at(i) - at(i - 1)
                    case 2: at(i) - 2 * at(i - 1) + at(i - 2)
                    case 3: at(i) - 3 * at(i - 1) + 3 * at(i - 2) - at(i - 3)
                    default: at(i) - 4 * at(i - 1) + 6 * at(i - 2) - 4 * at(i - 3) + at(i - 4)
                    }
                    e[i - guess] = UInt32(bitPattern: v << 1 ^ v >> 31)       // 0, -1, 1, -2, 2 become 0, 1, 2, 3, 4
                }
                count = n - guess
            }
            wrong.withUnsafeBufferPointer { e in
                let r = rice(e, guessed: guess, of: n)
                guard r.bits + 16 * guess < 16 * n else {
                    // Nothing can be guessed in it, such as in loud noise, so it's written as it is.
                    out.put(0b0000_0010, 8)
                    for v in x { out.put(UInt64(UInt16(bitPattern: v)), 16) }
                    return
                }
                out.put(UInt64(0b0001_0000 | guess << 1), 8)
                for i in 0..<guess { out.put(UInt64(UInt16(bitPattern: x[i])), 16) }
                out.put(0, 2); out.put(UInt64(r.order), 4)
                var i = 0
                for (k, w) in r.widths.enumerated() {
                    out.put(UInt64(w), 4)
                    let end = (k + 1) * (n >> r.order) - guess
                    while i < end {
                        let v = e[i], high = Int(v >> UInt32(w)), low = UInt64(v & (1 << UInt32(w) - 1))
                        if high + 1 + w <= 32 { out.put(1 << UInt64(w) | low, high + 1 + w) } else { out.zeros(high); out.put(1, 1); out.put(low, w) }
                        i += 1
                    }
                }
            }
        }
        out.align()
        let sum = crc16(out.bytes[...])
        return out.bytes + [UInt8(sum >> 8), UInt8(sum & 255)]
    }

    /// The samples of one block. Nil if it's damaged or the file ends in it.
    fileprivate static func unpack(_ r: inout BitReader) -> [Int16]? {
        let begin = r.byte
        guard r.take(16) == 0xFFF8, let size = r.take(4), let rate = r.take(4), r.take(8) == 0b0000_1000, let first = r.take(8) else { return nil }
        for _ in 0..<max(0, (~UInt8(first)).leadingZeroBitCount - 1) { guard let b = r.take(8), b >> 6 == 0b10 else { return nil } }
        var n = block
        if size == 0b0111 { guard let v = r.take(16) else { return nil }; n = Int(v) + 1 } else { guard size == 0b1100 else { return nil } }
        if rate == 0b1101 { guard r.take(16) != nil else { return nil } }
        guard crc8(r.bytes[begin..<r.byte]) == r.take(8).map({ UInt8($0) }), let kind = r.take(8) else { return nil }
        var x: [Int16] = []
        switch kind {
        case 0:
            guard let v = r.signed(16) else { return nil }
            x = [Int16](repeating: Int16(v), count: n)
        case 0b10:
            x.reserveCapacity(n)
            for _ in 0..<n { guard let v = r.signed(16) else { return nil }; x.append(Int16(v)) }
        case 0b1_0000...0b1_1000 where kind & 1 == 0:
            let guess = Int(kind - 0b1_0000) >> 1
            guard guess <= n else { return nil }
            x.reserveCapacity(n)
            for _ in 0..<guess { guard let v = r.signed(16) else { return nil }; x.append(Int16(v)) }
            guard r.take(2) == 0, let order = r.take(4), n % (1 << order) == 0, n >> order >= guess else { return nil }
            func at(_ back: Int) -> Int32 { Int32(x[x.count - back]) }
            for part in 1...(1 << Int(order)) {
                guard let w = r.take(4), w < 15 else { return nil }
                for _ in x.count..<max(x.count, part * (n >> Int(order))) {
                    guard let high = r.zeros(), high < 1 << 20, let low = r.take(Int(w)) else { return nil }
                    let e = UInt32(truncatingIfNeeded: high) &<< w | low, wrong = Int32(bitPattern: e >> 1) ^ -Int32(bitPattern: e & 1)
                    let v: Int32 = switch guess {
                    case 0: 0
                    case 1: at(1)
                    case 2: 2 * at(1) - at(2)
                    case 3: 3 * at(1) - 3 * at(2) + at(3)
                    default: 4 * at(1) - 6 * at(2) + 4 * at(3) - at(4)
                    }
                    guard let s = Int16(exactly: v &+ wrong) else { return nil }
                    x.append(s)
                }
            }
        default: return nil
        }
        r.align()
        let end = r.byte
        return r.take(16).map { UInt16($0) == crc16(r.bytes[begin..<end]) } == true ? x : nil
    }

    // MARK: Reading

    struct Sound: Equatable {
        var samples: [Int16] = [], rate = 0
        /// Title, artist and so on, with their names in capitals.
        var tags: [String: String] = [:]
        /// The checksum of all the sound fits. False if the program was ended while writing.
        var isWhole = false
    }
    /// Everything up to the end, or to where a damaged file stops making sense.
    static func read(_ url: URL) throws -> Sound { try read([UInt8](Data(contentsOf: url))) }
    static func read(_ b: [UInt8]) throws -> Sound {
        guard b.count >= 42, Array(b[..<4]) == Array("fLaC".utf8), b[4] & 127 == 0 else { throw Problem.notFlac }
        func number(_ i: Int, _ n: Int) -> Int { (0..<n).reduce(0) { $0 << 8 | Int(b[i + $1]) } }
        func little(_ i: Int) -> Int { (0..<4).reduce(0) { $0 | Int(b[i + $1]) << (8 * $1) } }
        var out = Sound(), at = 4, isLast = false
        let info = number(18, 8)
        out.rate = info >> 44 & 0xF_FFFF
        guard info >> 41 & 7 == 0, info >> 36 & 31 == 15, out.rate > 0 else { throw Problem.unsupported }
        while !isLast {
            guard at + 4 <= b.count, at + 4 + number(at + 1, 3) <= b.count else { throw Problem.notFlac }
            let kind = b[at] & 127, end = at + 4 + number(at + 1, 3)
            isLast = b[at] & 128 != 0
            if kind == 4, end - at >= 12 {
                var i = at + 8 + little(at + 4)
                guard i + 4 <= end else { throw Problem.notFlac }
                let many = little(i); i += 4
                for _ in 0..<many {
                    guard i + 4 <= end, i + 4 + little(i) <= end else { break }
                    let p = String(decoding: b[i + 4..<i + 4 + little(i)], as: UTF8.self).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    if p.count == 2 { out.tags[p[0].uppercased()] = String(p[1]) }
                    i += 4 + little(i)
                }
            }
            at = end
        }
        var r = BitReader(b, from: at), sum = MD5()
        out.samples.reserveCapacity(min(info & 0xF_FFFF_FFFF, 4 * b.count))        // a damaged file may promise any number
        while r.byte < b.count, let x = unpack(&r) { out.samples += x; sum.add(x) }
        out.isWhole = sum.finish() == Array(b[26..<42])
        return out
    }
}

/// Writes a FLAC file piece by piece. Every full block goes to the disk at once, and the file can be played from the first
/// one on, also when the program ends before `finish`: then only the length and the checksum are missing at the front.
final class FlacWriter {
    private let file: FileHandle, rate: Int
    private var waiting: [Int16] = [], number = 0, count = 0, sum = MD5(), smallest = Int.max, largest = 0

    init(_ url: URL, rate: Double, tags: [(name: String, text: String)] = []) throws {
        self.rate = Int(rate)
        func little(_ n: Int) -> [UInt8] { (0..<4).map { UInt8(n >> (8 * $0) & 255) } }
        func text(_ s: String) -> [UInt8] { let b = Array(s.utf8); return little(b.count) + b }
        let notes = text("RabbitSDR") + little(tags.count) + tags.flatMap { text("\($0.name)=\($0.text)") }
        guard notes.count < 1 << 24 else { throw CocoaError(.fileWriteUnknown) }
        let head = Array("fLaC".utf8) + [0, 0, 0, 34] + Self.info(rate: self.rate) + [0x84, UInt8(notes.count >> 16), UInt8(notes.count >> 8 & 255), UInt8(notes.count & 255)] + notes
        try Data(head).write(to: url)
        file = try FileHandle(forWritingTo: url)
        try file.seekToEnd()
    }
    deinit { try? file.close() }

    /// Block and frame sizes, rate, channels, bits, how many samples, and their checksum. 0 stands for "not known".
    private static func info(rate: Int, count: Int = 0, smallest: Int = 0, largest: Int = 0, sum: [UInt8] = .init(repeating: 0, count: 16)) -> [UInt8] {
        func big(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(v >> (8 * (n - 1 - $0)) & 255) } }
        return big(Flac.block, 2) + big(Flac.block, 2) + big(smallest, 3) + big(largest, 3) + big(rate << 44 | 15 << 36 | count & 0xF_FFFF_FFFF, 8) + sum
    }

    func write(_ x: some Collection<Int16>) throws {
        waiting += x
        var done = 0, out = Data()
        while waiting.count - done >= Flac.block { pack(waiting[done..<done + Flac.block], &out); done += Flac.block }
        guard done > 0 else { return }
        waiting.removeFirst(done)
        try file.write(contentsOf: out)
    }
    private func pack(_ x: ArraySlice<Int16>, _ out: inout Data) {
        let f = Flac.frame(x, number: number, rate: rate)
        sum.add(x)
        number += 1; count += x.count; smallest = min(smallest, f.count); largest = max(largest, f.count)
        out += f
    }

    func finish() throws {
        var out = Data()
        if !waiting.isEmpty { pack(waiting[...], &out); waiting = [] }
        if !out.isEmpty { try file.write(contentsOf: out) }
        try file.seek(toOffset: 8)
        try file.write(contentsOf: Self.info(rate: rate, count: count, smallest: count == 0 ? 0 : smallest, largest: largest, sum: sum.finish()))
        try file.close()
    }
}

/// The checksum FLAC keeps of its sound. Too weak against people with bad intentions, but good against accidents.
struct MD5 {
    private static let steps: [UInt32] = (0..<64).map { UInt32(abs(sin(Double($0 + 1))) * 4_294_967_296) }
    private static let turns: [[UInt32]] = [[7, 12, 17, 22], [5, 9, 14, 20], [4, 11, 16, 23], [6, 10, 15, 21]]
    private var state: (UInt32, UInt32, UInt32, UInt32) = (0x6745_2301, 0xEFCD_AB89, 0x98BA_DCFE, 0x1032_5476), waiting: [UInt8] = [], count = 0

    mutating func add(_ samples: some Collection<Int16>) {
        var b: [UInt8] = []
        b.reserveCapacity(2 * samples.count)
        for v in samples { b.append(UInt8(truncatingIfNeeded: v)); b.append(UInt8(truncatingIfNeeded: v >> 8)) }
        add(b)
    }
    mutating func add(_ b: [UInt8]) {
        count += b.count
        waiting += b
        let whole = waiting.count / 64 * 64
        waiting.withUnsafeBufferPointer { p in for i in stride(from: 0, to: whole, by: 64) { mix(p.baseAddress! + i) } }
        waiting.removeFirst(whole)
    }
    private mutating func mix(_ p: UnsafePointer<UInt8>) {
        var (a, b, c, d) = state
        withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 16) { m in
            for i in 0..<16 { m[i] = UInt32(p[4 * i]) | UInt32(p[4 * i + 1]) << 8 | UInt32(p[4 * i + 2]) << 16 | UInt32(p[4 * i + 3]) << 24 }
            Self.steps.withUnsafeBufferPointer { steps in
                for i in 0..<64 {
                    let f: UInt32, g: Int
                    switch i >> 4 {
                    case 0: f = b & c | ~b & d; g = i
                    case 1: f = d & b | ~d & c; g = (5 * i + 1) & 15
                    case 2: f = b ^ c ^ d; g = (3 * i + 5) & 15
                    default: f = c ^ (b | ~d); g = 7 * i & 15
                    }
                    let s = a &+ f &+ steps[i] &+ m[g], t = Self.turns[i >> 4][i & 3]
                    (a, d, c, b) = (d, c, b, b &+ (s << t | s >> (32 - t)))
                }
            }
        }
        state = (state.0 &+ a, state.1 &+ b, state.2 &+ c, state.3 &+ d)
    }
    /// 16 bytes. Nothing can be added afterwards.
    mutating func finish() -> [UInt8] {
        let bits = count * 8
        add([0x80] + [UInt8](repeating: 0, count: (119 - count % 64) % 64) + (0..<8).map { UInt8(bits >> (8 * $0) & 255) })
        return [state.0, state.1, state.2, state.3].flatMap { v in (0..<4).map { UInt8(v >> (8 * $0) & 255) } }
    }
}
