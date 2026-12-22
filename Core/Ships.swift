import Accelerate
import Foundation

/// What ships send on two marine channels: who they are, where, and where they are going (AIS).
enum AIS {
    static let channels = [161_975_000.0, 162_025_000.0]
    static let baud = 9_600.0

    enum News: Equatable {
        case place(latitude: Double?, longitude: Double?, speed: Double?, course: Double?, doing: String?, height: Double?)
        case details(name: String?, call: String?, type: String?, destination: String?, draught: Double?)
        /// A ship's answer to a question for the time. Where it is, and nothing about how it moves.
        case answer(latitude: Double?, longitude: Double?)
        /// A buoy, a lighthouse or a station on land.
        case mark(name: String?, latitude: Double?, longitude: Double?)
    }

    /// `b` without the checksum. The first bit of the message is the highest of the first byte.
    static func news(_ b: [UInt8]) -> (id: Int, news: [News])? {
        let bits = b.count * 8
        func n(_ at: Int, _ count: Int) -> Int { at + count <= bits ? ModeS.number(b, at, count) : 0 }
        func signed(_ at: Int, _ count: Int) -> Int { let v = n(at, count); return v >= 1 << (count - 1) ? v - 1 << count : v }
        func text(_ at: Int, _ signs: Int) -> String? {
            let s = (0..<signs).map { k -> Character in let v = at + 6 * k + 6 <= bits ? n(at + 6 * k, 6) : 0; return Character(UnicodeScalar(UInt8(v < 32 ? v + 64 : v))) }
            let t = String(s.prefix { $0 != "@" }).trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        }
        func place(_ at: Int) -> (Double?, Double?) {
            let x = Double(signed(at, 28)) / 600_000, y = Double(signed(at + 28, 27)) / 600_000
            return abs(x) <= 180 && abs(y) <= 90 ? (y, x) : (nil, nil)
        }
        func speed(_ v: Int) -> Double? { v < 1_023 ? Double(v) / 10 * 1.852 : nil }
        func course(_ v: Int) -> Double? { v < 3_600 ? Double(v) / 10 : nil }
        guard bits >= 38 else { return nil }
        let id = n(8, 30)
        guard id > 0 else { return nil }
        switch n(0, 6) {
        case 1, 2, 3:
            guard bits >= 168 else { return nil }
            let (y, x) = place(61)
            return (id, [.place(latitude: y, longitude: x, speed: speed(n(50, 10)), course: course(n(116, 12)), doing: doings[n(38, 4)], height: nil)])
        case 4, 11:
            guard bits >= 168 else { return nil }
            let (y, x) = place(79)
            return (id, [n(0, 6) == 4 ? .mark(name: nil, latitude: y, longitude: x) : .answer(latitude: y, longitude: x)])
        case 5:
            guard bits >= 420 else { return nil }
            let d = n(294, 8)
            return (id, [.details(name: text(112, 20), call: text(70, 7), type: kind(n(232, 8)), destination: text(302, 20), draught: d > 0 ? Double(d) / 10 : nil)])
        case 9:
            guard bits >= 168 else { return nil }
            let (y, x) = place(61), h = n(38, 12), v = n(50, 10)
            return (id, [.place(latitude: y, longitude: x, speed: v < 1_023 ? Double(v) * 1.852 : nil, course: course(n(116, 12)), doing: "Search and rescue aircraft", height: h < 4_095 ? Double(h) : nil)])
        case 18, 19:
            guard bits >= 168 else { return nil }
            let (y, x) = place(57), p = News.place(latitude: y, longitude: x, speed: speed(n(46, 10)), course: course(n(112, 12)), doing: nil, height: nil)
            return (id, n(0, 6) == 19 && bits >= 312 ? [p, .details(name: text(143, 20), call: nil, type: kind(n(263, 8)), destination: nil, draught: nil)] : [p])
        case 21:
            guard bits >= 272 else { return nil }
            let (y, x) = place(164)
            return (id, [.mark(name: text(43, 20), latitude: y, longitude: x)])
        case 24:
            guard bits >= 160 else { return nil }
            if n(38, 2) == 0 { return (id, [.details(name: text(40, 20), call: nil, type: nil, destination: nil, draught: nil)]) }
            return (id, [.details(name: nil, call: text(90, 7), type: kind(n(40, 8)), destination: nil, draught: nil)])
        case 1...27: return (id, [])
        default: return nil         // there are no others
        }
    }
    private static let doings: [Int: String] = [0: "Under way", 1: "At anchor", 2: "Not under command", 3: "Hard to manoeuvre", 4: "Deep in the water", 5: "Moored", 6: "Aground", 7: "Fishing", 8: "Sailing", 14: "Distress signal"]
    private static func kind(_ t: Int) -> String? {
        switch t {
        case 30: "Fishing boat"
        case 31, 32: "Towing"
        case 33: "Dredger"
        case 34: "Diving"
        case 35: "Navy"
        case 36: "Sailing boat"
        case 37: "Pleasure boat"
        case 40...49: "Fast ferry"
        case 50: "Pilot boat"
        case 51: "Search and rescue"
        case 52: "Tug"
        case 53: "Port tender"
        case 55: "Police"
        case 58: "Medical ship"
        case 60...69: "Passenger ship"
        case 70...79: "Cargo ship"
        case 80...89: "Tanker"
        default: nil
        }
    }

    // MARK: Sending, for the demo and the tests

    static func position(_ id: Int, _ y: Double, _ x: Double, knots: Double, course: Double) -> [UInt8] {
        func s(_ v: Double, _ n: Int) -> (Int, Int) { (Int((v * 600_000).rounded()) & (1 << n - 1), n) }
        return ModeS.packed([(1, 6), (0, 2), (id, 30), (0, 4), (128, 8), (Int((knots * 10).rounded()), 10), (1, 1), s(x, 28), s(y, 27), (Int((course * 10).rounded()), 12), (Int(course), 9), (0, 6), (0, 2), (0, 3), (0, 1), (0, 19)])
    }
    static func details(_ id: Int, name: String, type: Int, destination: String) -> [UInt8] {
        func t(_ s: String, _ n: Int) -> [(Int, Int)] { s.padding(toLength: n, withPad: "@", startingAt: 0).map { (Int($0.asciiValue!) & 63, 6) } }
        return ModeS.packed([(5, 6), (0, 2), (id, 30), (0, 2), (0, 30)] + t("", 7) + t(name, 20) + [(type, 8), (0, 30), (1, 4), (0, 20), (52, 8)] + t(destination, 20) + [(0, 2)])
    }
    static func mark(_ id: Int, name: String, _ y: Double, _ x: Double) -> [UInt8] {
        func s(_ v: Double, _ n: Int) -> (Int, Int) { (Int((v * 600_000).rounded()) & (1 << n - 1), n) }
        return ModeS.packed([(21, 6), (0, 2), (id, 30), (14, 5)] + name.padding(toLength: 20, withPad: "@", startingAt: 0).map { (Int($0.asciiValue!) & 63, 6) } + [(0, 1), s(x, 28), s(y, 27), (0, 30), (0, 4), (60, 6), (0, 1), (0, 8), (0, 4)])
    }
    /// How the frequency turns, in cycles a second, for each sample at `rate`: up and down, with rounded corners.
    static func sound(_ message: [UInt8], rate: Double) -> [Double] {
        let check = crc16(message, start: 0xFFFF) ^ 0xFFFF
        var bits = (0..<24).map { $0 % 2 == 1 }, ones = 0
        let flag = [false, true, true, true, true, true, true, false]
        bits += flag
        for b in message + [UInt8(check & 255), UInt8(check >> 8)] { for k in 0..<8 {
            let on = b >> k & 1 == 1
            bits.append(on); ones = on ? ones + 1 : 0
            if ones == 5 { bits.append(false); ones = 0 }
        } }
        bits += flag + [false, false, false, false]
        var level = 1.0
        let wave = bits.map { on -> Double in if !on { level = -level }; return level }
        let step = rate / baud, n = Int(Double(wave.count) * step), width = sqrt(log(2)) / (2 * .pi * 0.4) * step        // BT 0.4
        let reach = Int(3 * width), bell = (-reach...reach).map { exp(-0.5 * pow(Double($0) / width, 2)) }, all = bell.reduce(0, +)
        return (0..<n).map { i in
            2_400 * zip(-reach...reach, bell).reduce(0.0) { $0 + $1.1 * wave[min(wave.count - 1, max(0, Int(Double(i + $1.0) / step)))] } / all
        }
    }
}

/// Finds the messages on one of the two channels.
final class ShipReceiver {
    struct Heard { let id: Int, news: [AIS.News], snr: Float, time: Date }
    private static let rate = 48_000.0, perBit = 5
    private let mixer: Mixer, filters: (FIR, FIR), smooth = FIR(lowpass(cutoff: 6_500, rate: ShipReceiver.rate, taps: 25))
    private var last: (Float, Float) = (0, 0), index = 0, quiet: Float = 0
    /// For every place within a bit, and for senders that are a little too high or too low.
    private var slicers: [Slicer]
    private var recent: [([UInt8], Date)] = [], powers: [Float] = []

    /// `offset` is where the channel lies from the middle of what the receiver hears.
    init(offset: Double, rate: Double = Rate.radio) {
        mixer = Mixer(shift: offset, rate: rate)
        let by = Int(rate / Self.rate), taps = lowpass(cutoff: 8_500, rate: rate, taps: by * 12 + 1)
        filters = (FIR(taps, by: by), FIR(taps, by: by))
        slicers = (0..<Self.perBit).flatMap { p in [-1_000, -500, 0, 500, 1_000].map { Slicer(place: p, level: Float($0)) } }
    }

    func process(_ x: IQ, at time: Date) -> [Heard] {
        let m = mixer(x), re = filters.0(m.re), im = filters.1(m.im), gain = Float(Self.rate / (2 * .pi))
        var turns = [Float](repeating: 0, count: re.count)
        for i in re.indices {
            turns[i] = gain * atan2(im[i] * last.0 - re[i] * last.1, re[i] * last.0 + im[i] * last.1)
            last = (re[i], im[i])
        }
        // A burst lasts at least 27 ms, so the strongest of the last few blocks is the one that brought it.
        let power = (vDSP.meanSquare(re) + vDSP.meanSquare(im))
        powers.append(power); if powers.count > 300 { powers.removeFirst(100) }
        let y = smooth(turns)
        var out: [Heard] = []
        for (i, v) in y.enumerated() {
            let place = (index + i) % Self.perBit
            for s in slicers.indices where slicers[s].place == place {
                guard let f = slicers[s].add(v), !recent.contains(where: { $0.0 == f && time.timeIntervalSince($0.1) < 0.1 }) else { continue }
                recent.append((f, time)); if recent.count > 20 { recent.removeFirst(10) }
                guard let m = AIS.news(f) else { continue }
                out.append(Heard(id: m.id, news: m.news, snr: dB(powers.suffix(5).max()! / max(1e-20, powers.sorted()[powers.count / 4])), time: time))
            }
        }
        index = (index + y.count) % Self.perBit
        return out
    }

    /// Cuts the wave into bits at one place in each, and finds whole messages between two flags.
    private struct Slicer {
        let place: Int, level: Float
        private var tone = false, ones = 0, inside = false, bits = 0, byte: UInt8 = 0, data: [UInt8] = []
        init(place: Int, level: Float) { self.place = place; self.level = level }

        /// The message, once its end has come and the checksum fits.
        mutating func add(_ v: Float) -> [UInt8]? {
            let now = v > level, bit = now == tone      // a change is a zero
            tone = now
            if bit { ones += 1; if ones > 6 { inside = false; return nil } } else {
                let before = ones
                ones = 0
                if before == 6 {
                    // The flag's first seven bits have been taken for data.
                    let whole = inside && bits == 7 && data.count >= 8 && crc16(data, start: 0xFFFF) == 0xF0B8 ? Array(data.dropLast(2)) : nil
                    inside = true; bits = 0; byte = 0; data = []
                    return whole
                }
                if before == 5 { return nil }           // put in by the sender so that nothing looks like a flag
            }
            guard inside else { return nil }
            byte = byte >> 1 | (bit ? 0x80 : 0); bits += 1
            if bits == 8 { data.append(byte); bits = 0; byte = 0; if data.count > 140 { inside = false } }
            return nil
        }
    }
}

/// Puts together what each ship has said.
struct Ships {
    private(set) var all: [Int: Craft] = [:]
    private var misses: [Int: Int] = [:]
    /// As weak as noise, and nobody who has been heard before.
    private var doubtful: [Int: ShipReceiver.Heard] = [:]

    /// Twice an hour or so the checksum fits in plain noise, but hardly ever twice for the same ship. Real messages can
    /// look as weak as that where so many ships send that it's never quiet. They wait until there is a second one.
    mutating func add(_ h: ShipReceiver.Heard) {
        if h.snr < 3, all[h.id] == nil {
            guard let first = doubtful[h.id] else { doubtful[h.id] = h; return }
            take(first)
        }
        doubtful[h.id] = nil
        take(h)
    }
    private mutating func take(_ h: ShipReceiver.Heard) {
        // Numbers of stations on land begin with two zeros, those of buoys and lighthouses with 99.
        var c = all[h.id] ?? Craft(id: String(format: "%09d", h.id), kind: h.id < 10_000_000 || h.id / 10_000_000 == 99 ? .mark : .ship)
        defer { all[h.id] = c }
        c.lastSeen = h.time; c.messages += 1
        c.snr += (h.snr - c.snr) * (c.messages == 1 ? 1 : 0.2)
        func move(_ y: Double?, _ x: Double?) {
            guard let y, let x else { return }
            // A checksum of 16 bits lets a wrong message through now and then. Three in a row mean that it was the first.
            if let p = c.placed, let a = c.latitude, let b = c.longitude, h.time.timeIntervalSince(p) < 600, Craft.distance((a, b), (y, x)) > 2 + 0.03 * h.time.timeIntervalSince(p) {
                misses[h.id, default: 0] += 1
                if misses[h.id]! < 3 { return }
                c.track = []
            }
            misses[h.id] = nil
            c.move(to: y, x, at: h.time)
        }
        for n in h.news {
            switch n {
            case .place(let y, let x, let speed, let course, let doing, let height):
                move(y, x)
                c.speed = speed; c.course = course; c.height = height; c.doing = doing ?? c.doing
            case .details(let name, let call, let type, let destination, _):
                c.name = name ?? c.name; c.call = call ?? c.call; c.type = type ?? c.type; c.destination = destination ?? c.destination
            case .answer(let y, let x): move(y, x)
            case .mark(let name, let y, let x):
                c.kind = .mark; c.name = name ?? c.name
                move(y, x)
            }
        }
    }
    mutating func forget(before: Date) { all = all.filter { $0.value.lastSeen > before }; misses = misses.filter { all[$0.key] != nil }; doubtful = doubtful.filter { $0.value.time > before } }
}
