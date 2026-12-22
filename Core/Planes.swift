import Accelerate
import Foundation

/// Short bursts on 1090 MHz in which aircraft say who and where they are, known as Mode S and ADS-B. A bit takes a
/// microsecond: the transmitter is on during its first half for a one, and during its second half for a zero.
enum ModeS {
    static let hz = 1_090_000_000.0

    // MARK: Bits

    private static let table: [UInt32] = (0..<256).map { i in
        var c = UInt32(i) << 16
        for _ in 0..<8 { c = c & 0x800000 != 0 ? c << 1 ^ 0x1FFF409 : c << 1 }
        return c & 0xFFFFFF
    }
    /// What remains after the check. Zero for a message that is undamaged and says by itself who sent it. Answers to
    /// radar have the sender's number mixed into their checksum, so that is what remains of those.
    static func rest(_ b: some Collection<UInt8>) -> UInt32 {
        var c: UInt32 = 0
        for x in b.dropLast(3) { c = (c << 8 & 0xFFFFFF) ^ table[Int(UInt8(c >> 16) ^ x)] }
        return b.suffix(3).reduce(0) { $0 << 8 | UInt32($1) } ^ c
    }
    /// What each bit of a long message does to the check if it's wrong.
    static let trace: [UInt32] = (0..<112).map { k in var b = [UInt8](repeating: 0, count: 14); b[k >> 3] = 1 << (7 - k & 7); return rest(b) }
    static func number(_ b: [UInt8], _ from: Int, _ count: Int) -> Int {
        (from..<from + count).reduce(0) { $0 << 1 | Int(b[$1 >> 3] >> (7 - $1 & 7) & 1) }
    }

    // MARK: What a message says

    enum News: Equatable {
        case seen
        case name(String, String?)
        /// `isOdd` says which of two grids the numbers refer to. Both together give the place.
        case place(isOdd: Bool, Int, Int, height: Double?, isOnGround: Bool, speed: Double?, course: Double?)
        /// `overGround` is false where the plane says how fast and which way it goes through the air, which the wind changes.
        case motion(speed: Double?, course: Double?, climb: Double?, overGround: Bool = true)
        case height(Double)
        /// It sends what should be its position, but says that it doesn't know it.
        case lost(height: Double?)
    }

    /// From a message that has passed its check.
    static func news(_ b: [UInt8]) -> News {
        let format = b[0] >> 3
        if format == 0 || format == 4 || format == 16 || format == 20 { return height(of: number(b, 19, 13)).map { .height($0) } ?? .seen }
        guard format == 17 || format == 18 && b[0] & 7 < 3, b.count == 14 else { return .seen }
        let type = number(b, 32, 5)
        switch type {
        case 0:
            let h = number(b, 40, 12)
            return .lost(height: height(of: (h & 0xFC0) << 1 | h & 0x3F))
        case 1...4:
            let signs = Array("?ABCDEFGHIJKLMNOPQRSTUVWXYZ????? ???????????????0123456789??????")
            let name = String((0..<8).map { signs[number(b, 40 + 6 * $0, 6)] }).trimmingCharacters(in: .whitespaces)
            return name.isEmpty || name.contains("?") ? .seen : .name(name, kinds[(4 - type) * 8 + number(b, 37, 3)])
        case 5...8:
            return .place(isOdd: number(b, 53, 1) == 1, number(b, 54, 17), number(b, 71, 17), height: nil, isOnGround: true, speed: pace(number(b, 37, 7)), course: number(b, 44, 1) == 1 ? Double(number(b, 45, 7)) * 360 / 128 : nil)
        case 9...18, 20...22:
            let h = number(b, 40, 12)
            // Twelve bits here, with the one left out that says feet or metres.
            return .place(isOdd: number(b, 53, 1) == 1, number(b, 54, 17), number(b, 71, 17), height: type > 18 ? Double(h) : height(of: (h & 0xFC0) << 1 | h & 0x3F), isOnGround: false, speed: nil, course: nil)
        case 19:
            let kind = number(b, 37, 3), fast = kind == 2 || kind == 4 ? 4.0 : 1, r = number(b, 69, 9), climb = r == 0 ? nil : Double(r - 1) * 64 * (number(b, 68, 1) == 1 ? -1 : 1) * 0.00508
            if kind == 1 || kind == 2 {
                let x = number(b, 46, 10), y = number(b, 57, 10)
                guard x > 0, y > 0 else { return .motion(speed: nil, course: nil, climb: climb) }
                let east = Double(x - 1) * fast * (number(b, 45, 1) == 1 ? -1 : 1), north = Double(y - 1) * fast * (number(b, 56, 1) == 1 ? -1 : 1), way = atan2(east, north) * 180 / .pi
                return .motion(speed: hypot(east, north) * 1.852, course: way < 0 ? way + 360 : way, climb: climb)
            }
            guard kind == 3 || kind == 4 else { return .seen }
            // Through the air, if the aircraft doesn't know how fast the ground goes by.
            let v = number(b, 57, 10)
            return .motion(speed: v > 0 ? Double(v - 1) * fast * 1.852 : nil, course: number(b, 45, 1) == 1 ? Double(number(b, 46, 10)) * 360 / 1_024 : nil, climb: climb, overGround: false)
        default: return .seen
        }
    }
    static let kinds: [Int: String] = [1: "Light aircraft", 2: "Small aircraft", 3: "Airliner", 4: "Airliner", 5: "Large airliner", 6: "Fast aircraft", 7: "Helicopter",
                                               9: "Glider", 10: "Balloon or airship", 11: "Parachutist", 12: "Microlight", 14: "Drone", 15: "Spacecraft", 17: "Emergency vehicle", 18: "Airport vehicle"]

    /// Metres. In steps of 25 feet, or of 100 feet in a code from the 1960s, in which neighbours differ in one bit only.
    static func height(of code: Int) -> Double? {
        guard code != 0, code & 0x40 == 0 else { return nil }
        if code & 0x10 != 0 { return Double((code & 0x1F80) >> 2 | (code & 0x20) >> 1 | code & 0xF) * 7.62 - 304.8 }
        func bit(_ k: Int) -> Int { code >> (12 - k) & 1 }       // C1 A1 C2 A2 C4 A4 – B1 D1 B2 D2 B4 D4
        func plain(_ x: [Int]) -> Int { var last = 0, out = 0; for b in x { last ^= b; out = out << 1 | last }; return out }
        let fives = plain([bit(10), bit(12), bit(1), bit(3), bit(5), bit(7), bit(9), bit(11)]), one = plain([bit(0), bit(2), bit(4)])
        var ones = one == 7 ? 5 : one
        guard (1...5).contains(ones), one != 5, one != 6 else { return nil }
        if fives % 2 == 1 { ones = 6 - ones }
        return Double(fives * 500 + ones * 100 - 1_300) * 0.3048
    }
    /// Speed on the ground, in steps that get wider.
    private static func pace(_ x: Int) -> Double? {
        let steps: [(from: Int, knots: Double, step: Double)] = [(2, 0.125, 0.125), (9, 1, 0.25), (13, 2, 0.5), (39, 15, 1), (94, 70, 2), (109, 100, 5)]
        if x == 1 { return 0 }
        guard x > 1, x < 125 else { return nil }
        if x == 124 { return 175 * 1.852 }
        let s = steps.last { $0.from <= x }!
        return (s.knots + Double(x - s.from) * s.step) * 1.852
    }

    // MARK: Where

    /// How many zones of longitude there are at a latitude, so that all are about equally wide.
    static func zones(_ latitude: Double) -> Int {
        let y = abs(latitude)
        if y < 1e-9 { return 59 }; if y > 87 { return 1 }; if y == 87 { return 2 }
        return Int(2 * .pi / acos(1 - (1 - cos(.pi / 30)) / pow(cos(.pi / 180 * y), 2)))
    }
    private static func wrap(_ a: Double, _ b: Double) -> Double { a - b * (a / b).rounded(.down) }
    private static let full = 131_072.0

    /// From one message for each grid. On the ground the zones are a quarter as wide, so something nearby has to tell which quarter.
    static func place(even: (Int, Int), odd: (Int, Int), latestIsOdd: Bool, near: (Double, Double)? = nil, isOnGround: Bool = false) -> (Double, Double)? {
        let (y0, x0, y1, x1) = (Double(even.0) / full, Double(even.1) / full, Double(odd.0) / full, Double(odd.1) / full), circle = isOnGround ? 90.0 : 360
        let j = (59 * y0 - 60 * y1 + 0.5).rounded(.down)
        var a = circle / 60 * (wrap(j, 60) + y0), b = circle / 59 * (wrap(j, 59) + y1)
        if isOnGround {
            guard let near else { return nil }
            (a, b) = (a - 90 * ((a - near.0) / 90).rounded(), b - 90 * ((b - near.0) / 90).rounded())
        } else { if a >= 270 { a -= 360 }; if b >= 270 { b -= 360 } }
        guard abs(a) <= 90, abs(b) <= 90, zones(a) == zones(b) else { return nil }
        let y = latestIsOdd ? b : a, n = zones(y), wide = max(1, n - (latestIsOdd ? 1 : 0))
        let m = (x0 * Double(n - 1) - x1 * Double(n) + 0.5).rounded(.down)
        var x = circle / Double(wide) * (wrap(m, Double(wide)) + (latestIsOdd ? x1 : x0))
        if isOnGround { x -= 90 * ((x - near!.1) / 90).rounded() }
        if x >= 180 { x -= 360 } else if x < -180 { x += 360 }
        return (y, x)
    }
    /// From a single message, if it's known within a zone where the sender is.
    static func place(_ at: (Int, Int), isOdd: Bool, near: (Double, Double), isOnGround: Bool = false) -> (Double, Double)? {
        let circle = isOnGround ? 90.0 : 360, high = circle / (isOdd ? 59 : 60), y0 = Double(at.0) / full, x0 = Double(at.1) / full
        let y = high * ((near.0 / high - y0).rounded() + y0)
        guard abs(y) <= 90 else { return nil }
        let wide = circle / Double(max(1, zones(y) - (isOdd ? 1 : 0)))
        var x = wide * ((near.1 / wide - x0).rounded() + x0)
        if x >= 180 { x -= 360 } else if x < -180 { x += 360 }
        return (y, x)
    }

    /// A message of one grid as it would read after its sender flew `north` and `east` kilometres. `latitude`, about where it
    /// is, gives the width of the zones of longitude there.
    static func moved(_ at: (Int, Int), isOdd: Bool, north: Double, east: Double, latitude: Double) -> (Int, Int)? {
        let high = 360 / (isOdd ? 59.0 : 60), wide = 360 / Double(max(1, zones(latitude) - (isOdd ? 1 : 0))), n = Int(full)
        // Whole zones change nothing on the grid, so they are dropped before the rest becomes a whole number. Near a pole a
        // kilometre east is many degrees, and a garbled message there must not make a number too large to hold.
        func turned(_ v: Int, _ degrees: Double, _ zone: Double) -> Int? {
            let part = (degrees / zone).truncatingRemainder(dividingBy: 1)
            guard part.isFinite else { return nil }
            return ((v + Int((part * full).rounded())) % n + n) % n
        }
        guard let y = turned(at.0, north / 111.195, high), let x = turned(at.1, east / (111.195 * cos(latitude * .pi / 180)), wide) else { return nil }
        return (y, x)
    }

    // MARK: Sending, for the demo and the tests

    /// The message with its checksum.
    static func sealed(_ b: [UInt8]) -> [UInt8] { let c = rest(b + [0, 0, 0]); return b + [UInt8(c >> 16), UInt8(c >> 8 & 255), UInt8(c & 255)] }
    /// Puts numbers of some bits each in a row.
    static func packed(_ x: [(Int, Int)]) -> [UInt8] {
        var out: [UInt8] = [], k = 0
        for (v, n) in x { for i in (0..<n).reversed() { if k % 8 == 0 { out.append(0) }; out[k / 8] |= UInt8(v >> i & 1) << (7 - k % 8); k += 1 } }
        return out
    }
    static func position(_ id: Int, _ y: Double, _ x: Double, feet: Int, isOdd: Bool) -> [UInt8] {
        let high = 360 / (isOdd ? 59.0 : 60), a = Int((full * wrap(y, high) / high).rounded()), seen = high * (Double(a) / full + (y / high).rounded(.down))
        let wide = 360 / Double(max(1, zones(seen) - (isOdd ? 1 : 0))), b = Int((full * wrap(x, wide) / wide).rounded()), n = (feet + 1_000) / 25
        return sealed(packed([(17, 5), (5, 3), (id, 24), (11, 5), (0, 3), (n >> 4, 7), (1, 1), (n & 15, 4), (0, 1), (isOdd ? 1 : 0, 1), (a & 0x1FFFF, 17), (b & 0x1FFFF, 17)]))
    }
    /// Without a position, because it doesn't know it.
    static func lost(_ id: Int, feet: Int) -> [UInt8] {
        let n = (feet + 1_000) / 25
        return sealed(packed([(17, 5), (5, 3), (id, 24), (0, 5), (0, 3), (n >> 4, 7), (1, 1), (n & 15, 4), (0, 36)]))
    }
    static func name(_ id: Int, _ name: String, kind: Int = 3) -> [UInt8] {
        let signs = Array("?ABCDEFGHIJKLMNOPQRSTUVWXYZ????? ???????????????0123456789")
        return sealed(packed([(17, 5), (5, 3), (id, 24), (4, 5), (kind, 3)] + name.padding(toLength: 8, withPad: " ", startingAt: 0).map { (signs.firstIndex(of: $0)!, 6) }))
    }
    static func motion(_ id: Int, east: Int, north: Int, climb: Int) -> [UInt8] {
        sealed(packed([(17, 5), (5, 3), (id, 24), (19, 5), (1, 3), (0, 5), (east < 0 ? 1 : 0, 1), (abs(east) + 1, 10), (north < 0 ? 1 : 0, 1), (abs(north) + 1, 10), (0, 1), (climb < 0 ? 1 : 0, 1), (abs(climb) / 64 + 1, 9), (0, 10)]))
    }
    /// When the transmitter is on, in microseconds from the beginning.
    static func pulses(_ b: [UInt8]) -> [ClosedRange<Double>] {
        [0, 1, 3.5, 4.5].map { $0...($0 + 0.5) } + (0..<b.count * 8).map { k in let t = 8 + Double(k) + (number(b, k, 1) == 1 ? 0 : 0.5); return t...(t + 0.5) }
    }
}

/// Finds the messages of aircraft in what the receiver hears around 1090 MHz.
final class PlaneReceiver {
    /// Samples in a microsecond.
    private let pace: Double
    private var left = IQ()
    /// Who sent an undamaged message lately. Only their damaged ones are repaired, and only their answers to radar count.
    private var known: [UInt32: Date] = [:]
    struct Heard { let id: UInt32, news: ModeS.News, snr: Float, time: Date }

    init(rate: Double) { pace = rate / 1e6 }

    /// Places looked at between two samples. The bursts begin anywhere.
    private static let fine = 4

    func process(_ new: IQ, at time: Date) -> [Heard] {
        let x = IQ(re: left.re + new.re, im: left.im + new.im), span = Int(121 * pace) + 4, n = x.count - span
        guard n > 0 else { left = x; return [] }
        left = IQ(re: Array(x.re[n...]), im: Array(x.im[n...]))
        let p = pulses(x), fine = Self.fine, pace = pace * Double(fine), last = n * fine
        // Four pulses come first, with silence between them.
        func sum(_ at: [Double]) -> [Float] {
            var out = [Float](repeating: 0, count: last)
            for t in at { let k = Int((t * pace).rounded()); vDSP.add(out, p[k..<k + last], result: &out) }
            return vDSP.divide(out, Float(at.count))
        }
        let on = sum([0, 1, 3.5, 4.5]), off = sum([2, 2.75, 5.25, 6, 6.75, 7.4]), quiet = max(quietness(p), 1e-20)
        var out: [Heard] = [], i = 1
        while i < last - 1 {
            guard on[i] > 3 * quiet, on[i] > 2 * off[i], on[i] >= on[i - 1], on[i] > on[i + 1] else { i += 1; continue }
            // Noise moves the peak a little, and half a sample makes a difference.
            guard let b = [0, 1, -1, 2, -2].lazy.compactMap({ d in i + d < 0 ? nil : self.message(p, i + d, pace, on[i] / quiet, time) }).first else { i += 1; continue }
            let format = b[0] >> 3, isOwn = format == 17 || format == 18 || format == 11
            let id = isOwn ? b[1...3].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } : ModeS.rest(b)
            out.append(Heard(id: id, news: ModeS.news(b), snr: dB(on[i] / quiet), time: time.addingTimeInterval(Double(i - last) / pace / 1e6)))
            i += Int(Double(8 + 8 * b.count) * pace)
        }
        if known.count > 2_000 { known = known.filter { time.timeIntervalSince($0.value) < 300 } }
        return out
    }

    /// How strong a pulse of half a microsecond would be that begins there, for every quarter of a sample.
    private func pulses(_ x: IQ) -> [Float] {
        let fine = Self.fine, half = 0.5 * pace, n = x.count - Int(half) - 3
        func sums(_ v: [Float]) -> [Float] { var out = [Float](repeating: 0, count: v.count + 1), t: Float = 0; for i in v.indices { t += v[i]; out[i + 1] = t }; return out }
        let re = sums(x.re), im = sums(x.im)
        var all = [Float](repeating: 0, count: n * fine)
        for f in 0..<fine {
            let a = Double(f) / Double(fine), b = a + half, j = Int(b), u = Float(a), v = Float(b - Double(j))
            func between(_ s: [Float]) -> [Float] {
                vDSP.subtract(vDSP.add(multiplication: (s[(j + 1)..<(j + 1 + n)], v), multiplication: (s[j..<(j + n)], 1 - v)),
                              vDSP.add(multiplication: (s[1..<(1 + n)], u), multiplication: (s[0..<n], 1 - u)))
            }
            let y = between(re), z = between(im)
            all.withUnsafeMutableBufferPointer { o in
                for i in 0..<n { o[i * fine + f] = y[i] * y[i] + z[i] * z[i] }
            }
        }
        return all
    }
    /// Transmissions are short, so most of it is noise. Its mean follows from the middle of a few values.
    private func quietness(_ x: [Float]) -> Float {
        let some = stride(from: 0, to: x.count, by: max(1, x.count / 500)).map { x[$0] }.sorted()
        return some[some.count / 2] / 0.6931
    }

    private func message(_ p: [Float], _ from: Int, _ pace: Double, _ strength: Float, _ time: Date) -> [UInt8]? {
        var bits = [Float](repeating: 0, count: 112)
        func read(_ r: Range<Int>) {
            for k in r { let t = Double(from) + (8 + Double(k)) * pace; bits[k] = p[Int(t.rounded())].squareRoot() - p[Int((t + 0.5 * pace).rounded())].squareRoot() }
        }
        read(0..<5)
        let format = (0..<5).reduce(0) { $0 << 1 | (bits[$1] > 0 ? 1 : 0) }
        guard [0, 4, 11, 16, 17, 18, 20].contains(format) else { return nil }
        let count = format < 16 ? 56 : 112
        read(5..<count)
        var b = [UInt8](repeating: 0, count: count / 8)
        for k in 0..<count where bits[k] > 0 { b[k >> 3] |= 1 << (7 - k & 7) }
        let rest = ModeS.rest(b), isOwn = format == 17 || format == 18
        func isKnown(_ id: UInt32) -> Bool { known[id].map { time.timeIntervalSince($0) < 60 } ?? false }
        let id = b[1...3].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        if isOwn {
            if rest == 0 { known[id] = time; return b }
            // Up to four of the least certain bits may be wrong. What is left of the checksum tells which.
            let weak = Array((5..<count).sorted { abs(bits[$0]) < abs(bits[$1]) }.prefix(14)), marks = weak.map { ModeS.trace[$0] }
            func repaired(_ which: [Int]) -> [UInt8]? {
                var c = b
                for i in which { c[weak[i] >> 3] ^= 1 << (7 - weak[i] & 7) }
                return isKnown(c[1...3].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) ? c : nil
            }
            for i in weak.indices {
                let x = rest ^ marks[i]
                if x == 0, let c = repaired([i]) { return c }
                for j in 0..<i {
                    let y = x ^ marks[j]
                    if y == 0, let c = repaired([i, j]) { return c }
                    for k in 0..<j {
                        let z = y ^ marks[k]
                        if z == 0, let c = repaired([i, j, k]) { return c }
                        for l in 0..<k where marks[l] == z { if let c = repaired([i, j, k, l]) { return c } }
                    }
                }
            }
            return nil
        }
        // The answer to a radar that asks everybody has the radar's number in its checksum.
        if format == 11 { if rest == 0 { known[id] = time; return b }; return rest < 80 && isKnown(id) ? b : nil }
        // Noise gives the number of somebody known by accident now and then.
        return strength > 6 && isKnown(rest) ? b : nil
    }
}

/// Puts together what each aircraft has said.
struct Planes {
    /// Where the receiver is, from Settings. Nothing at 1090 MHz is heard from further than `reach` kilometres.
    static var home: (Double, Double)? {
        get { lock.withLock { _home } }
        set { lock.withLock { _home = newValue } }
    }
    private static let lock = NSLock()
    private static var _home: (Double, Double)?
    static let reach = 500.0

    private(set) var all: [UInt32: Craft] = [:]
    private var grids: [UInt32: (even: (Int, Int, Date)?, odd: (Int, Int, Date)?, ground: Bool, misses: Int)] = [:]

    /// Heard once only.
    private var doubtful: [UInt32: PlaneReceiver.Heard] = [:]
    /// How fast and which way each plane said it flew over the ground, in the last minutes.
    private var flown: [UInt32: [(time: Date, speed: Double, course: Double)]] = [:]

    /// The checksum fits once a minute or so in what isn't a message at all. No such plane is heard again, and real ones
    /// send several times a second, so a plane counts from its second message.
    mutating func add(_ h: PlaneReceiver.Heard) {
        if all[h.id] == nil {
            guard let first = doubtful.removeValue(forKey: h.id) else { doubtful[h.id] = h; return }
            take(first)
        }
        take(h)
    }
    private mutating func take(_ h: PlaneReceiver.Heard) {
        var c = all[h.id] ?? Craft(id: String(format: "%06X", h.id), kind: .plane)
        defer { all[h.id] = c }
        c.lastSeen = h.time; c.messages += 1
        c.snr += (h.snr - c.snr) * (c.messages == 1 ? 1 : 0.2)
        switch h.news {
        case .seen: break
        case .height(let m): c.height = m
        case .lost(let m): c.lost = h.time; c.height = m ?? c.height
        case .name(let n, let t): c.name = n; c.type = t ?? c.type
        case .motion(let v, let d, let u, let ground):
            c.speed = v ?? c.speed; c.course = d ?? c.course; c.climb = u
            if ground, let v, let d { flown[h.id, default: []].append((h.time, v, d)); flown[h.id]!.removeAll { h.time.timeIntervalSince($0.time) > 150 } }
        case .place(let isOdd, let y, let x, let height, let isOnGround, let speed, let course):
            c.isOnGround = isOnGround
            if let height { c.height = height } else if isOnGround { c.height = nil; c.climb = nil }
            if let speed { c.speed = speed }; if let course { c.course = course }
            var g = grids[h.id] ?? (nil, nil, isOnGround, 0)
            if g.ground != isOnGround { g = (nil, nil, isOnGround, g.misses) }
            if isOdd { g.odd = (y, x, h.time) } else { g.even = (y, x, h.time) }
            defer { grids[h.id] = g }
            let last = c.placed.flatMap { p in c.latitude.map { ($0, c.longitude!, h.time.timeIntervalSince(p)) } }
            var place: (Double, Double)?
            // Nothing flies out of its zone within three minutes, so from then on one message is enough.
            if let l = last, l.2 < 180 { place = ModeS.place((y, x), isOdd: isOdd, near: (l.0, l.1), isOnGround: isOnGround) }
            else if let e = g.even, let o = g.odd, abs(e.2.timeIntervalSince(o.2)) < (isOnGround ? 25 : 10) {
                // Whatever is heard here isn't a quarter of the world apart.
                let near = last.map { ($0.0, $0.1) } ?? all.values.first { $0.placed != nil }.map { ($0.latitude!, $0.longitude!) } ?? Self.home
                place = ModeS.place(even: (e.0, e.1), odd: (o.0, o.1), latestIsOdd: isOdd, near: near, isOnGround: isOnGround)
            } else if !isOnGround, let e = g.even, let o = g.odd, let home = Self.home, let (v, course) = flight(h.id, c, from: min(e.2, o.2), to: h.time) {
                // A weak plane may not get two through within ten seconds. Then the older one is moved on by how fast and which way
                // the plane flies, as if it had been sent now too.
                let km = v * h.time.timeIntervalSince(min(e.2, o.2)) / 3_600, north = km * cos(course * .pi / 180), east = km * sin(course * .pi / 180)
                let older = isOdd ? (e.0, e.1) : (o.0, o.1)
                func pair(_ moved: (Int, Int)) -> (Double, Double)? { isOdd ? ModeS.place(even: moved, odd: (y, x), latestIsOdd: true) : ModeS.place(even: (y, x), odd: moved, latestIsOdd: false) }
                // First the latitude, which doesn't need the longitude, then the width of the zones of longitude there.
                if let up = ModeS.moved(older, isOdd: !isOdd, north: north, east: 0, latitude: 0), let rough = pair(up),
                   let moved = ModeS.moved(older, isOdd: !isOdd, north: north, east: east, latitude: rough.0) {
                    place = pair(moved)
                }
                // Moved wrong, it would come out in the next zone, hundreds of kilometres away.
                if let p = place, Craft.distance(home, p) > Self.reach { place = nil }
            }
            guard let place else { c.unread += 1; return }
            // Faster than any aircraft means that one of the messages was wrong. Three in a row mean that it was the first. So
            // do three or four among others that fit: near a place in the wrong zone, those of one of the two grids always do.
            if let l = last, l.2 < 180, Craft.distance((l.0, l.1), place) > 3 + 0.6 * max(0, l.2) {
                g.misses += 2
                if g.misses > 4 { c.latitude = nil; c.longitude = nil; c.placed = nil; c.track = []; g = (nil, nil, isOnGround, 0) }
                return
            }
            g.misses = max(0, g.misses - 1)
            c.move(to: place.0, place.1, at: h.time)
        }
    }
    mutating func forget(before: Date) {
        all = all.filter { $0.value.lastSeen > before }; grids = grids.filter { all[$0.key] != nil }; flown = flown.filter { all[$0.key] != nil }
        doubtful = doubtful.filter { $0.value.time > before }
    }

    /// How fast and which way a plane flew between two moments, if that is sure enough to move a message on by. Half a minute
    /// is short enough for what it last said. Up to two minutes only if all it said in between, over the ground, shows it flying
    /// straight: in a gentle turn it would end up more than 5 km from where it was thought to be, and that is already a zone off.
    private func flight(_ id: UInt32, _ c: Craft, from: Date, to: Date) -> (Double, Double)? {
        let gap = to.timeIntervalSince(from)
        if gap < 30 { return c.speed.flatMap { v in c.course.map { (v, $0) } } }
        guard gap < 120 else { return nil }
        let said = (flown[id] ?? []).filter { $0.time >= from.addingTimeInterval(-10) && $0.time <= to }
        guard said.count >= 2, said.last!.time.timeIntervalSince(said.first!.time) >= gap / 2 else { return nil }
        let first = said[0].course, turns = said.map { remainder($0.course - first, 360) }
        guard turns.max()! - turns.min()! <= 4 else { return nil }
        let course = first + turns.reduce(0, +) / Double(turns.count)
        return (said.map(\.speed).reduce(0, +) / Double(said.count), (course.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360))
    }
}
