import Foundation

/// What an FM station says about itself besides its name and text.
struct StationInfo: Codable, Equatable {
    /// Kind of programme, 0 to 31 as numbered in Europe; North America has its own list.
    var type: Int?
    /// Since when the station has been reading traffic news, as it says itself.
    var traffic: Date?
    /// Since when it has been sending the alarm for disasters.
    var alarm: Date?
    /// Since when its programme has been news.
    var news: Date?
    /// Where else the same programme is, in Hz.
    var elsewhere: [Double] = []
    /// How far this Mac's clock was ahead of the station's, in seconds, and when that was.
    var ahead: Double?, compared: Date?
    /// Some stations send local time as if it were world time, so whole hours are common.
    static func span(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return seconds < 90 ? "\(Int(seconds)) s" : minutes % 60 == 0 ? minutes == 60 ? "an hour" : "\(minutes / 60) hours" : "\(minutes) min"
    }
    /// When the station last said whether there is news, traffic news or an alarm. Before that, it's not known.
    var heard: Date?

    static let types = ["", "News", "Current affairs", "Information", "Sport", "Education", "Drama", "Culture", "Science", "Varied", "Pop music", "Rock music",
                        "Easy listening", "Light classical", "Serious classical", "Other music", "Weather", "Finance", "Children’s programmes", "Social affairs", "Religion",
                        "Phone-in", "Travel", "Leisure", "Jazz", "Country", "National music", "Oldies", "Folk music", "Documentary", "Alarm test", "Alarm"]
    var kind: String? { type.flatMap { Self.types.indices.contains($0) && $0 > 0 ? Self.types[$0] : nil } }

    /// What is worth interrupting somebody for.
    enum Event: String { case alarm = "Alarm", traffic = "Traffic news", news = "News" }
    /// What has begun since `old`, the most important first. Some stations are all news, so news has only begun where there was something else before.
    func began(since old: StationInfo?) -> [Event] {
        func new(_ k: KeyPath<StationInfo, Date?>) -> Bool { self[keyPath: k] != nil && old?[keyPath: k] == nil }
        return (new(\.alarm) ? [.alarm] : []) + (new(\.traffic) ? [.traffic] : []) + (new(\.news) && old?.heard != nil && old?.type != nil ? [.news] : [])
    }

    /// What is on the air right now. A station that hasn't been heard for a minute may have moved on.
    func current(at now: Date) -> Event? {
        guard let heard, now.timeIntervalSince(heard) < 60 else { return nil }
        return alarm != nil ? .alarm : traffic != nil ? .traffic : news != nil ? .news : nil
    }
    /// One line for the player. The station's clock is only worth a word when it's wrong, or this Mac's is.
    func line(at now: Date) -> String? {
        let event = current(at: now).flatMap { $0 == .news ? nil : "\($0.rawValue) on air now" }
        let others = elsewhere.isEmpty ? nil : "also on " + elsewhere.prefix(5).map { String(format: "%.1f", $0 / 1e6) }.joined(separator: ", ") + (elsewhere.count > 5 ? " and \(elsewhere.count - 5) more" : "") + " MHz"
        let clock = ahead.flatMap { abs($0) < 5 ? nil : "its clock is \(Self.span(abs($0))) \($0 > 0 ? "behind" : "ahead of") this \(ThisComputer.name)’s" }
        let parts = [event, kind, others, clock].compactMap { $0 }.joined(separator: ", ")
        return parts.isEmpty ? nil : parts.prefix(1).uppercased() + parts.dropFirst()
    }

    /// Adds what was heard later. A new visit starts with nothing, and that doesn't mean that nothing is true.
    mutating func learn(_ later: StationInfo) {
        if let t = later.heard {
            let same = heard.map { t.timeIntervalSince($0) < 120 } ?? false     // else it's another bulletin
            func since(_ k: KeyPath<StationInfo, Date?>) -> Date? { later[keyPath: k].map { same ? self[keyPath: k] ?? $0 : $0 } }
            (traffic, alarm, news) = (since(\.traffic), since(\.alarm), since(\.news))
            type = later.type; heard = t
        }
        if !later.elsewhere.isEmpty { elsewhere = later.elsewhere }
        if later.compared != nil { ahead = later.ahead; compared = later.compared }
    }
}

/// Reads the Radio Data System that FM stations send along with their sound (IEC 62106):
/// 1187.5 bits a second on a suppressed carrier at 57 kHz.
final class RDS {
    /// Everything else understood so far; nil until there is anything.
    private(set) var info: StationInfo?
    private(set) var name: String?
    private(set) var text: String?
    /// The number that identifies a programme, the same on all of its transmitters.
    private(set) var programme: UInt16?
    /// Every name seen since the last call, with how often.
    func takeNames() -> [String: Int] { defer { fresh = [:] }; return fresh }
    private var fresh: [String: Int] = [:]
    /// Groups received with the parts that matter intact.
    private(set) var groups = 0

    static let bitRate = 1_187.5
    static let input = 192_000.0
    private static let rate = 24_000.0, bins = 20

    private let down = Mixer(shift: 57_000, rate: RDS.input)
    private let filter = (FIR(lowpass(cutoff: 2_600, rate: RDS.input, taps: 321), by: 8), FIR(lowpass(cutoff: 2_600, rate: RDS.input, taps: 321), by: 8))

    // MARK: Samples to bits

    /// One bit is one cycle of a sine, so that is also the filter that fits it best.
    private static let shape: [Float] = (0..<20).map { Float(sin(2 * Double.pi * (Double($0) + 0.5) / (rate / bitRate))) }
    private var tail = IQ(re: [Float](repeating: 0, count: 19), im: [Float](repeating: 0, count: 19))
    private var phase = 0.0, sinceBit = 0
    private var energy = [Float](repeating: 0, count: bins), best = 0
    private var last: (re: Float, im: Float) = (0, 0)

    /// `multiplex` is the FM discriminator's output at 192 kHz.
    func process(_ multiplex: [Float], at time: Date = Date()) {
        now = time
        let z = down(IQ(re: multiplex, im: [Float](repeating: 0, count: multiplex.count)))
        tail.re += filter.0(z.re); tail.im += filter.1(z.im)
        let n = tail.count - 19
        for i in 0..<n {
            var re: Float = 0, im: Float = 0
            for k in 0..<20 { re += tail.re[i + k] * Self.shape[k]; im += tail.im[i + k] * Self.shape[k] }
            phase += Self.bitRate / Self.rate
            if phase >= 1 { phase -= 1 }
            sinceBit += 1
            // The moment in the bit at which the filter fits best is where its output is strongest on average.
            let bin = min(Self.bins - 1, Int(phase * Double(Self.bins)))
            energy[bin] += 0.02 * (re * re + im * im - energy[bin])
            guard bin == best, sinceBit > 12 else { continue }
            sinceBit = 0
            // Each bit says whether the phase turned over since the one before, so the carrier's own phase doesn't matter.
            receive(re * last.re + im * last.im < 0 ? 1 : 0)
            last = (re, im)
            let top = energy.indices.max { energy[$0] < energy[$1] }!
            if energy[top] > 1.15 * energy[best] { best = top }
        }
        tail.re.removeFirst(n); tail.im.removeFirst(n)
    }

    // MARK: Bits to blocks

    /// What is added to the checkword of blocks A, B, C, D, and of C in version B groups.
    static let offsets: [UInt32] = [0x0FC, 0x198, 0x168, 0x1B4, 0x350]

    static func checkword(_ data: UInt32) -> UInt32 {
        var r = data << 10
        for bit in stride(from: 25, through: 10, by: -1) where r & (1 << bit) != 0 { r ^= 0x5B9 << (bit - 10) }
        return r & 0x3FF
    }

    private var register: UInt32 = 0, count = 0
    private var synced = false, expected = 0, bitsLeft = 0, failures = 0
    private var sighting: (at: Int, block: Int)?
    private var blocks = [UInt16?](repeating: nil, count: 4)

    private func receive(_ bit: UInt32) {
        register = (register << 1 | bit) & 0x3FF_FFFF
        count += 1
        let data = register >> 10, offset = Self.checkword(data) ^ (register & 0x3FF)
        guard synced else {
            guard count >= 26, let k = Self.offsets.firstIndex(of: offset) else { return }
            let block = k == 4 ? 2 : k
            if let s = sighting, (count - s.at) % 26 == 0, count - s.at <= 26 * 6, (s.block + (count - s.at) / 26) % 4 == block {
                synced = true; failures = 0; expected = block; blocks = [nil, nil, nil, nil]
                accept(UInt16(data), ok: true)
            }
            sighting = (count, block)
            return
        }
        bitsLeft -= 1
        if bitsLeft == 0 { accept(UInt16(data), ok: offset == Self.offsets[expected] || expected == 2 && offset == Self.offsets[4]) }
    }

    private func accept(_ data: UInt16, ok: Bool) {
        blocks[expected] = ok ? data : nil
        failures = ok ? max(0, failures - 1) : failures + 1
        if failures > 12 { synced = false; sighting = nil; return }
        if expected == 3 { group(); blocks = [nil, nil, nil, nil] }
        expected = (expected + 1) % 4
        bitsLeft = 26
    }

    // MARK: Blocks to words

    private var programmes: [UInt16: Int] = [:]
    private var spelling: [UInt8] = [], names: [[UInt8]: Int] = [:]
    private var message = [Int: [UInt8]](), messageFlag: UInt16 = 2
    private var now = Date()
    /// The last few answers to a question, because one wrong bit in a thousand blocks slips through the checks.
    private var kinds: [Int] = [], announcing: [Bool] = []
    private var others: [Double: Int] = [:]

    /// Programme type, traffic news and alarm. These decide whether somebody gets an alert, so they have to be said several times in a row.
    private func flags(_ b: UInt16) {
        var i = info ?? StationInfo()
        func steady<T: Equatable>(_ list: inout [T], _ new: T, _ times: Int) -> T? {
            list = (list + [new]).suffix(times)
            return list.count == times && list.allSatisfy { $0 == new } ? new : nil
        }
        if let k = steady(&kinds, Int(b >> 5 & 31), 5) {
            i.type = k
            i.alarm = k == 31 ? i.alarm ?? now : nil
            i.news = k == 1 ? i.news ?? now : nil
        }
        // Said in the groups that carry the name. Without the first flag, the second one is about another station.
        if b >> 12 == 0 || b >> 11 == 31, let on = steady(&announcing, b & 0x410 == 0x410, 4) {
            i.traffic = on ? i.traffic ?? now : nil
            if i.type != nil { i.heard = now }
        }
        info = i
    }

    /// Other frequencies: up to 25 in pairs, 100 kHz apart from 87.6 MHz on. The rest of the numbers mean something else.
    private func frequencies(_ c: UInt16) {
        let pair = [Int(c >> 8), Int(c & 255)]
        guard pair[0] != 250 else { return }       // a long or medium wave frequency follows
        for k in pair where (1...204).contains(k) { others[87.5e6 + Double(k) * 1e5, default: 0] += 1 }
        let sure = others.filter { $0.value >= 2 }.keys.sorted()
        if info?.elsewhere != sure { info = info ?? StationInfo(); info!.elsewhere = sure }
    }

    /// Day, hour and minute in one number, sent so that the group ends as the minute begins.
    static func time(_ b: UInt16, _ c: UInt16, _ d: UInt16) -> Date? {
        let day = Int(b & 3) << 15 | Int(c >> 1), hour = Int(c & 1) << 4 | Int(d >> 12), minute = Int(d >> 6 & 63)
        guard hour < 24, minute < 60 else { return nil }
        return Date(timeIntervalSince1970: Double((day - 40_587) * 86_400 + hour * 3_600 + minute * 60))     // days counted since 1858
    }

    private func group() {
        if let a = blocks[0] {
            programmes[a, default: 0] += 1
            programme = programmes.filter { $0.value >= 3 }.max { $0.value < $1.value }?.key
        }
        guard let b = blocks[1] else { return }
        groups += 1
        let kind = b >> 12, versionB = b & 0x800 != 0
        func pair(_ x: UInt16) -> [UInt8] { [UInt8(x >> 8), UInt8(x & 255)] }
        flags(b)
        if kind == 0, !versionB, let c = blocks[2] { frequencies(c) }
        if kind == 4, !versionB, let c = blocks[2], let d = blocks[3], let sent = Self.time(b, c, d), abs(now.timeIntervalSince(sent)) < 43_200 {
            info!.ahead = now.timeIntervalSince(sent); info!.compared = now
        }
        if kind == 0, let d = blocks[3] {
            // The name comes in four pieces. Only pieces received in order are put together, and
            // only a spelling seen twice counts, because some stations keep changing it.
            let segment = Int(b & 3)
            if segment == 0 { spelling = [] }
            guard spelling.count == segment * 2 else { spelling = []; return }
            spelling += pair(d)
            if spelling.count == 8 {
                names[spelling, default: 0] += 1
                if let n = Self.string(spelling) { fresh[n, default: 0] += 1 }
                if let (bytes, times) = names.max(by: { $0.value < $1.value }), times >= 2 { name = Self.string(bytes) }
            }
        } else if kind == 2 {
            if b & 0x10 != messageFlag { messageFlag = b & 0x10; message = [:] }   // a new message begins
            let segment = Int(b & 15)
            if versionB { if let d = blocks[3] { message[segment] = pair(d) } }
            else if let c = blocks[2], let d = blocks[3] { message[segment] = pair(c) + pair(d) }
            var all: [UInt8] = []
            for k in 0..<16 {
                guard let part = message[k] else { return }
                all += part
                if let end = all.firstIndex(of: 0x0D) { all = Array(all[..<end]); break }
            }
            text = Self.string(all)
        }
    }

    /// The character set of RDS: ASCII, with its own upper half.
    private static let upper = Array("áàéèíìóòúùÑÇŞβ¡Ĳâäêëîïôöûüñçşǧıĳªα©‰Ǧěňőπ€£$←↑→↓º¹²³±İńűµ¿÷°¼½¾§ÁÀÉÈÍÌÓÒÚÙŘČŠŽÐĿÂÄÊËÎÏÔÖÛÜřčšžđŀÃÅÆŒŷÝÕØÞŊŔĆŚŹŦðãåæœŵýõøþŋŕćśźŧ")
    /// DAB shares the upper half from 0xA0.
    static func latin(_ bytes: [UInt8]) -> String? { string(bytes) }
    private static func string(_ bytes: [UInt8]) -> String? {
        let s = String(bytes.map { b -> Character in
            b >= 0x80 ? (Int(b) - 0x80 < upper.count ? upper[Int(b) - 0x80] : " ") : b >= 0x20 && b < 0x7F ? Character(UnicodeScalar(b)) : " "
        }).split(separator: " ").joined(separator: " ")
        return s.isEmpty ? nil : s
    }

    // MARK: Sending, for the demo and the tests

    /// The bits of a station that sends `name` (8 characters), `text` and what `info` says over and over, ready to modulate.
    static func transmission(programme: UInt16, name: String, text: String, info: StationInfo = .init()) -> [UInt8] {
        let n = Array(name.padding(toLength: 8, withPad: " ", startingAt: 0).utf8), t = Array((text + "\r").utf8)
        let message = t + [UInt8](repeating: 0x20, count: (4 - t.count % 4) % 4)
        let about = UInt16(info.type ?? 0) << 5 | (info.traffic == nil ? 0 : 0x400), flag: UInt16 = info.traffic == nil ? 0 : 0x10
        // How many other frequencies follow, then the frequencies, in pairs.
        var list = [UInt8(224 + info.elsewhere.count)] + info.elsewhere.map { UInt8((($0 - 87.5e6) / 1e5).rounded()) }
        if list.count % 2 == 1 { list.append(205) }
        var groups: [[UInt16]] = []
        func word(_ a: UInt8, _ b: UInt8) -> UInt16 { UInt16(a) << 8 | UInt16(b) }
        func naming(_ k: Int) -> [UInt16] { let s = k % 4, f = k * 2 % list.count; return [programme, about | flag | UInt16(s), word(list[f], list[f + 1]), word(n[s * 2], n[s * 2 + 1])] }
        for k in 0..<max(4, message.count / 4, list.count / 2) {
            let m = k % (message.count / 4) * 4
            groups.append(naming(k))
            groups.append([programme, 0x2000 | about | UInt16(m / 4), word(message[m], message[m + 1]), word(message[m + 2], message[m + 3])])
        }
        // Names need all four pieces in a row, so finish the last round.
        while groups.count % 8 != 0 { groups += [naming(groups.count / 2), groups[1]] }
        let bits = bits(groups)
        return coded(bits + bits)       // twice, so that the pattern also joins up with itself
    }

    /// The group that says when the next minute begins.
    static func clock(programme: UInt16, _ minute: Date) -> [UInt16] {
        let t = Int(minute.timeIntervalSince1970) / 60, day = t / 1_440 + 40_587, hour = t / 60 % 24
        return [programme, 0x4000 | UInt16(day >> 15), UInt16(day << 1 & 0xFFFE | hour >> 4), UInt16((hour & 15) << 12 | (t % 60) << 6)]
    }

    static func bits(_ groups: [[UInt16]]) -> [UInt8] {
        groups.flatMap { g in g.enumerated().flatMap { i, d in
            let w = UInt32(d) << 10 | (checkword(UInt32(d)) ^ offsets[i])
            return stride(from: 25, through: 0, by: -1).map { UInt8(w >> UInt32($0) & 1) }
        } }
    }
    /// A one turns the phase over, a zero leaves it.
    static func coded(_ bits: [UInt8]) -> [UInt8] { var state: UInt8 = 0; return bits.map { state ^= $0; return state } }
}
