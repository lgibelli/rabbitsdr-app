import Foundation

/// Checksum shared by packet radio and ACARS, least significant bit first.
func crc16(_ bytes: some Sequence<UInt8>, start: UInt16) -> UInt16 {
    var c = start
    for b in bytes { c ^= UInt16(b); for _ in 0..<8 { c = c & 1 == 1 ? c >> 1 ^ 0x8408 : c >> 1 } }
    return c
}

/// Strength of two audio tones over the length of one bit: which of them is sounding, sample by sample.
private final class TonePair {
    private let filters: [(FIR, FIR)]

    init(_ tones: [Double], window: Int) {
        filters = tones.map { hz in
            func wave(_ f: (Double) -> Double) -> FIR { FIR((0..<window).map { Float(f(2 * .pi * hz * Double($0) / Rate.audio) / Double(window)) }) }
            return (wave(cos), wave(sin))
        }
    }
    func callAsFunction(_ x: [Float]) -> [[Float]] {
        filters.map { c, s in
            let a = c(x), b = s(x)
            return zip(a, b).map { ($0 * $0 + $1 * $1).squareRoot() }
        }
    }
}

/// Finds bits in a wave whose sign is the bit, keeping in step with the sender's clock.
private struct BitClock {
    private var phase = 0.0, last: Float = 0
    let step: Double
    init(baud: Double) { step = baud / Rate.audio }

    /// The bit's value once every bit, in its middle.
    mutating func next(_ v: Float) -> Bool? {
        if (v > 0) != (last > 0) { phase += (0.5 - phase) * 0.35 }   // bits change halfway between two middles
        last = v
        phase += step
        guard phase >= 1 else { return nil }
        phase -= 1
        return v > 0
    }
}

/// Packet radio, 1200 baud: APRS position reports, digital repeaters, mailboxes, the space station.
final class Packet: Decoder {
    private let hz: Double
    private let emit: (Decoded) -> Void
    private let tones = TonePair([1_200, 2_200], window: 40)
    /// Receivers and senders favour one tone over the other, so several balances are tried at once.
    private var slicers = [Float(0.4), 0.65, 1, 1.5, 2.4].map { Slicer(balance: $0) }
    private var recent: [(what: Data, until: Date)] = []

    init(hz: Double, emit: @escaping (Decoded) -> Void) { self.hz = hz; self.emit = emit }

    func process(_ d: Demodulator, at time: Date) { feed(d.plain, at: time) }

    func feed(_ x: [Float], at time: Date) {
        for f in frames(x) {
            recent.removeAll { time > $0.until }
            let (what, seconds) = Self.essence(f)
            guard !recent.contains(where: { $0.what == what }) else { continue }
            recent.append((what, time.addingTimeInterval(seconds)))
            if let m = Self.message(f, hz: hz, time: time) { emit(.message(m)) }
        }
    }

    func frames(_ x: [Float]) -> [Data] {
        let level = tones(x)
        return slicers.indices.flatMap { slicers[$0].feed(level[0], level[1]) }
    }

    private struct Slicer {
        let balance: Float
        private var clock = BitClock(baud: 1_200), tone = false, ones = 0, inside = false, bits = 0, byte: UInt8 = 0, data = Data()
        init(balance: Float) { self.balance = balance }

        mutating func feed(_ mark: [Float], _ space: [Float]) -> [Data] {
            var out: [Data] = []
            for i in mark.indices {
                guard let now = clock.next(mark[i] - balance * space[i]) else { continue }
                let bit = now == tone    // a change of tone is a zero
                tone = now
                if bit {
                    ones += 1
                    if ones > 6 { inside = false; continue }
                } else {
                    let before = ones
                    ones = 0
                    if before == 6 {    // the flag between frames
                        if inside, bits == 7, data.count >= 17, crc16(data, start: 0xFFFF) == 0xF0B8 { out.append(Data(data.dropLast(2))) }
                        inside = true; bits = 0; byte = 0; data = Data()
                        continue
                    }
                    if before == 5 { continue }    // inserted by the sender to keep flags unique
                }
                guard inside else { continue }
                byte = byte >> 1 | (bit ? 0x80 : 0)
                bits += 1
                if bits == 8 { data.append(byte); bits = 0; if data.count > 400 { inside = false } }
            }
            return out
        }
    }

    // MARK: What a frame says

    /// What stays the same when relays repeat a report: everything but the list of relays. They need up to half a minute for that.
    /// Within a connection the same frame may be sent again on purpose, so there only what several slicers read at once is one.
    static func essence(_ f: Data) -> (what: Data, seconds: Double) {
        guard let last = stride(from: 6, to: f.count, by: 7).first(where: { f[f.startIndex + $0] & 1 == 1 }), last >= 13, last + 1 < f.count, f[f.startIndex + last + 1] & 0xEF == 0x03 else { return (f, 1.5) }
        // Whether it was relayed is noted in the byte behind each call, whether it was the last call too.
        return (Data(f.prefix(14).enumerated().map { $0.offset % 7 == 6 ? $0.element & 0x1E : $0.element }) + f.dropFirst(last + 1), 30)
    }

    static func message(_ frame: Data, hz: Double, time: Date) -> Message? {
        let f = [UInt8](frame)
        var calls: [(name: String, used: Bool)] = [], i = 0
        while i + 7 <= f.count {
            let name = String(decoding: f[i..<i + 6].map { $0 >> 1 }, as: UTF8.self).trimmingCharacters(in: .whitespaces), number = f[i + 6] >> 1 & 15
            guard !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            calls.append((number == 0 ? name : "\(name)-\(number)", f[i + 6] & 0x80 != 0))
            i += 7
            if f[i - 1] & 1 == 1 { break }
        }
        guard calls.count >= 2, i < f.count else { return nil }
        let control = f[i], via = calls.dropFirst(2).filter(\.used).map(\.name)
        var m = Message(time: time, hz: hz, kind: .packet, from: calls[1].name, to: calls[0].name, text: "")
        let relay = via.isEmpty ? "" : ", via " + via.joined(separator: ", ")
        if control & 0xEF == 0x03 || control & 1 == 0 {      // text, sent to all or within a connection
            let info = Array(f.dropFirst(i + 2))
            if control & 0xEF == 0x03, f.count > i + 1, f[i + 1] == 0xF0, let a = APRS.read(info, to: calls[0].name) {
                m.kind = .aprs; m.latitude = a.latitude; m.longitude = a.longitude; m.to = a.to; m.thing = a.thing
                // A gateway passes on what somebody else said.
                let gate = a.from == nil ? "" : ", via the gateway \(calls[1].name)"
                m.from = a.from ?? m.from
                m.text = (a.text.isEmpty ? "Position" : a.text) + gate + relay
            } else { m.text = printable(info) + relay }
        } else {
            let names: [UInt8: String] = [0x2F: "Asks to connect", 0x43: "Disconnects", 0x63: "Accepts", 0x0F: "Is busy or not connected", 0x87: "Rejects a frame"]
            m.text = (control & 3 == 1 ? "Acknowledges" : names[control & 0xEF] ?? "Control frame") + relay
        }
        return m.text.isEmpty ? nil : m
    }

    static func printable(_ bytes: some Collection<UInt8>) -> String {
        String(String(decoding: bytes, as: UTF8.self).map { $0.isNewline ? " " : $0 }.filter { !$0.unicodeScalars.contains { $0.value < 32 || $0.value == 0x7F || $0.value == 0xFFFD } })
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: Sending, for the demo and the tests

    static func frame(from: String, to: String, via: [String] = [], info: String) -> Data {
        var f: [UInt8] = []
        let all = [to, from] + via
        for (k, c) in all.enumerated() {
            let p = c.split(separator: "-"), number = p.count > 1 ? UInt8(p[1])! : 0
            f += Array(String(p[0]).padding(toLength: 6, withPad: " ", startingAt: 0).utf8).map { $0 << 1 } + [0x60 | number << 1 | (k == all.count - 1 ? 1 : 0)]
        }
        f += [0x03, 0xF0] + Array(info.utf8)
        let c = ~crc16(f, start: 0xFFFF)
        return Data(f + [UInt8(c & 255), UInt8(c >> 8)])
    }

    /// 48 kHz sound of a frame.
    static func sound(_ frame: Data) -> [Float] {
        var bits: [Bool] = []
        func flag(_ n: Int) { for _ in 0..<n { bits += [false, true, true, true, true, true, true, false] } }
        flag(30)
        var ones = 0
        for b in frame { for k in 0..<8 {
            let bit = b >> k & 1 == 1
            bits.append(bit)
            ones = bit ? ones + 1 : 0
            if ones == 5 { bits.append(false); ones = 0 }
        } }
        flag(3)
        var phase = 0.0, tone = true
        return bits.flatMap { bit -> [Float] in
            if !bit { tone.toggle() }
            return (0..<40).map { _ in phase += 2 * .pi * (tone ? 1_200 : 2_200) / Rate.audio; return Float(sin(phase)) }
        }
    }
}

/// The contents of amateur position, weather and status reports.
enum APRS {
    /// `thing` is what the position belongs to, if it isn't the sender: something it announces. `to` is who a message is for, and
    /// `from` who said it, if the sender only passes it on.
    struct Report { var text: String, latitude: Double? = nil, longitude: Double? = nil, thing: String? = nil, to: String? = nil, from: String? = nil }

    static func read(_ info: [UInt8], to destination: String) -> Report? {
        guard let first = info.first else { return nil }
        let s = info.map { Character(UnicodeScalar($0)) }
        switch Character(UnicodeScalar(first)) {
        case "!", "=": return position(Array(s.dropFirst()))
        case "/", "@": return s.count > 8 ? position(Array(s.dropFirst(8))) : nil
        // An object has nine characters for its name, and an item from three to nine. Then comes whether it's there or gone.
        case ";": return s.count > 18 && (s[10] == "*" || s[10] == "_") ? thing(info[1..<10], isGone: s[10] == "_", position(Array(s.dropFirst(18)))) : nil
        case ")":
            guard let k = s.indices.first(where: { $0 >= 4 && (s[$0] == "!" || s[$0] == "_") }), k <= 10 else { return nil }
            return thing(info[1..<k], isGone: s[k] == "_", position(Array(s.dropFirst(k + 1))))
        case "}": return passedOn(info, s)
        case ">": return Report(text: Packet.printable(info.dropFirst()))
        case ":" where s.count > 11 && s[10] == ":": return message(for: String(s[1..<10]).trimmingCharacters(in: .whitespaces), Packet.printable(info.dropFirst(11)))
        case "_" where s.count > 9:     // the weather of a station that says elsewhere where it is
            let text = comment("_", Array(s.dropFirst(9)))
            return text.hasPrefix("Weather: ") ? Report(text: text) : nil
        case "$":       // what a GPS receiver says, sent on as it is
            guard let p = DStar.place(Packet.printable(info)), p.checked else { return nil }
            return Report(text: "", latitude: p.latitude, longitude: p.longitude)
        case "T": return Report(text: "Telemetry " + Packet.printable(info.dropFirst()))
        case "`", "'": return micE(info, destination)
        default:
            // Some stations put their position after other text. There it's only believed written out, because almost any words
            // could be a compressed one.
            if let k = s.firstIndex(of: "!"), k < 40, let r = position(Array(s[(k + 1)...]), packed: false) { return r }
            return nil
        }
    }

    private static func thing(_ name: ArraySlice<UInt8>, isGone: Bool, _ at: Report?) -> Report? {
        let name = Packet.printable(name)
        guard var r = at, !name.isEmpty else { return nil }
        r.thing = name
        r.text = "Object " + name + (isGone ? " is gone" : r.text.isEmpty ? "" : ": " + r.text)
        if isGone { r.latitude = nil; r.longitude = nil }
        return r
    }

    private static func message(for whom: String, _ text: String) -> Report {
        // Stations explain to themselves, and so to everybody, what the numbers in their telemetry mean.
        if ["PARM.", "UNIT.", "EQNS.", "BITS."].contains(where: text.hasPrefix) { return Report(text: "What its telemetry means: " + text) }
        let words = text.replacingOccurrences(of: "\\{.{1,5}$", with: "", options: .regularExpression)
        if whom.hasPrefix("BLN") { return Report(text: "To everybody: " + words) }
        let isReceipt = words.range(of: "^(ack|rej).{1,5}$", options: .regularExpression) != nil
        return Report(text: "To \(whom): " + (isReceipt ? "message \(words.dropFirst(3)) \(words.hasPrefix("ack") ? "received" : "refused")" : words), to: whom)
    }

    /// "}CALL>APRS,TCPIP,GATE*:" and then what that station said, from the internet or from another frequency.
    private static func passedOn(_ info: [UInt8], _ s: [Character]) -> Report? {
        guard let colon = s.firstIndex(of: ":"), let arrow = s[..<colon].firstIndex(of: ">") else { return nil }
        let from = String(s[1..<arrow]), to = String(s[(arrow + 1)..<colon].prefix { $0 != "," }), said = Array(info.dropFirst(colon + 1))
        guard from.range(of: "^[A-Z0-9]{3,9}(-[A-Z0-9]{1,2})?$", options: .regularExpression) != nil, said.first != UInt8(ascii: "}"), var r = read(said, to: to) else { return nil }
        r.from = from
        return r
    }

    private static func position(_ s: [Character], packed: Bool = true) -> Report? {
        func report(_ text: String, _ latitude: Double, _ longitude: Double) -> Report? {
            abs(latitude) <= 90 && abs(longitude) <= 180 ? Report(text: text, latitude: latitude, longitude: longitude) : nil
        }
        // 4903.50N/07201.75W-comment
        if s.count >= 19, s[7] == "N" || s[7] == "S", s[17] == "E" || s[17] == "W", (s[0..<7] + s[9..<17]).allSatisfy({ "0123456789. ".contains($0) }) {
            let blank = { (c: Character) -> Character in c == " " ? "5" : c }   // digits left out on purpose
            guard let a = Double(String(s[0..<2])), let b = Double(String(s[2..<7].map(blank))), let c = Double(String(s[9..<12])), let d = Double(String(s[12..<17].map(blank))),
                  a <= 90, b < 60, c <= 180, d < 60 else { return nil }
            return report(comment(s[18], Array(s.dropFirst(19))), (a + b / 60) * (s[7] == "S" ? -1 : 1), (c + d / 60) * (s[17] == "W" ? -1 : 1))
        }
        // Compressed: symbol table, 4 + 4 characters in base 91, symbol. A digit in the place of the table is sent as a letter from
        // a to j, so that it isn't taken for a position written out.
        guard packed, s.count >= 13, s[0] == "/" || s[0] == "\\" || ("A"..."Z").contains(s[0]) || ("a"..."j").contains(s[0]) else { return nil }
        let v = s[1..<9].map { Double($0.asciiValue ?? 0) - 33 }
        guard v.allSatisfy({ (0...90).contains($0) }) else { return nil }
        func number(_ k: Int) -> Double { v[k..<k + 4].reduce(0) { $0 * 91 + $1 } }
        return report(comment(s[9], Array(s.dropFirst(13))), 90 - number(0) / 380_926, -180 + number(4) / 190_463)
    }

    private static func comment(_ symbol: Character, _ rest: [Character]) -> String {
        // One character stands for each byte up to here. Letters with accents take two bytes today, and one in older programs.
        var text = String(validating: rest.compactMap { $0.unicodeScalars.first.map { UInt8(truncatingIfNeeded: $0.value) } }, as: UTF8.self) ?? String(rest), parts: [String] = []
        if symbol == "_" {    // a weather station
            func value(_ letter: String, _ n: Int) -> Double? {
                text.range(of: letter + "-?[0-9]{\(n - 1),\(n)}", options: .regularExpression).flatMap { Double(text[$0].dropFirst()) }
            }
            if let f = value("t", 3) { parts.append(String(format: "%.0f °C", (f - 32) / 1.8)) }
            if let h = value("h", 2) { parts.append("\(Int(h == 0 ? 100 : h)) % humidity") }
            if let b = value("b", 5) { parts.append(String(format: "%.0f hPa", b / 10)) }
            if let w = text.range(of: "^[0-9]{3}/[0-9]{3}", options: .regularExpression).map({ text[$0].split(separator: "/") }), let v = Double(w[1]) { parts.append(String(format: "wind %.0f km/h from %@°", v * 1.609, String(Int(w[0]) ?? 0))) }
            else if let from = value("c", 3), let v = value("s", 3) { parts.append(String(format: "wind %.0f km/h from %.0f°", v * 1.609, from)) }
            if !parts.isEmpty { return "Weather: " + parts.joined(separator: ", ") }
        } else if let m = text.range(of: "^[0-9]{3}/[0-9]{3}", options: .regularExpression) {
            let v = text[m].split(separator: "/")
            if let knots = Double(v[1]), knots > 0 { parts.append(String(format: "%.0f km/h, heading %d°", knots * 1.852, Int(v[0]) ?? 0)) }
            text.removeSubrange(m)
        }
        if let m = text.range(of: "/A=-?[0-9]{5,6}", options: .regularExpression), let feet = Double(text[m].dropFirst(3)) {
            parts.append(String(format: "%.0f m above sea level", feet * 0.3048))
            text.removeSubrange(m)
        }
        let words = Packet.printable(text.utf8)
        return (parts + (words.isEmpty ? [] : [words])).joined(separator: ", ")
    }

    /// Trackers squeeze half of the position into the address the packet is sent to.
    private static func micE(_ info: [UInt8], _ to: String) -> Report? {
        let d = Array(to.prefix(6).utf8)
        guard d.count == 6, info.count >= 9 else { return nil }
        var digits: [Int] = []
        for c in d {
            switch c {
            case 48...57: digits.append(Int(c) - 48)
            case 65...74: digits.append(Int(c) - 65)
            case 80...89: digits.append(Int(c) - 80)
            case 75, 76, 90: digits.append(0)
            default: return nil
            }
        }
        let high = d.map { $0 >= 80 }
        var lat = Double(digits[0] * 10 + digits[1]) + (Double(digits[2] * 10 + digits[3]) + Double(digits[4] * 10 + digits[5]) / 100) / 60
        if !high[3] { lat = -lat }
        var deg = Int(info[1]) - 28 + (high[4] ? 100 : 0)
        if (180...189).contains(deg) { deg -= 80 } else if (190...199).contains(deg) { deg -= 190 }
        var minutes = Int(info[2]) - 28
        if minutes >= 60 { minutes -= 60 }
        let hundredths = Int(info[3]) - 28
        guard (0...179).contains(deg), (0...59).contains(minutes), (0...99).contains(hundredths), abs(lat) <= 90 else { return nil }
        var lon = Double(deg) + (Double(minutes) + Double(hundredths) / 100) / 60
        if high[5] { lon = -lon }
        var knots = (Int(info[4]) - 28) * 10 + (Int(info[5]) - 28) / 10, course = (Int(info[5]) - 28) % 10 * 100 + Int(info[6]) - 28
        if knots >= 800 { knots -= 800 }
        if course >= 400 { course -= 400 }
        var rest = Array(info.dropFirst(9))
        if let f = rest.first, "`'>]T ".utf8.contains(f) { rest.removeFirst() }
        var height = ""
        if rest.count >= 4, rest[3] == UInt8(ascii: "}") {       // in base 91, from 10 km below the sea
            if rest[..<3].allSatisfy({ (33...123).contains($0) }) { height = "\(rest[..<3].reduce(0) { $0 * 91 + Int($1) - 33 } - 10_000) m above sea level" }
            rest.removeFirst(4)
        }
        let words = Packet.printable(rest), moving = knots > 0 ? String(format: "%.0f km/h, heading %d°", Double(knots) * 1.852, course) : ""
        return Report(text: [moving, height, words].filter { !$0.isEmpty }.joined(separator: ", "), latitude: lat, longitude: lon)
    }
}

/// ACARS: short text messages between airliners and their companies. 2400 bits a second, as two tones on AM.
final class ACARS: Decoder {
    private let hz: Double
    private let emit: (Decoded) -> Void
    private let mixer = Mixer(shift: 1_800, rate: Rate.audio)
    private let filters = (FIR(lowpass(cutoff: 1_450, rate: Rate.audio, taps: 71)), FIR(lowpass(cutoff: 1_450, rate: Rate.audio, taps: 71)))
    private var clock = BitClock(baud: 2_400), before = IQ(re: [Float](repeating: 0, count: 20), im: [Float](repeating: 0, count: 20))
    private var level = true, window: UInt32 = 0, bits = 0, byte: UInt8 = 0, data: [UInt8]?, inverted = false

    init(hz: Double, emit: @escaping (Decoded) -> Void) { self.hz = hz; self.emit = emit }

    func process(_ d: Demodulator, at time: Date) { feed(d.plain, at: time) }
    func feed(_ x: [Float], at time: Date) { for m in messages(x) { if let m = Self.message(m, hz: hz, time: time) { emit(.message(m)) } } }

    func messages(_ x: [Float]) -> [[UInt8]] {
        // Halfway between the tones, each bit turns the phase a quarter: forwards for the upper tone, backwards for the lower.
        let z = mixer(IQ(re: x, im: [Float](repeating: 0, count: x.count)))
        let re = before.re + filters.0(z.re), im = before.im + filters.1(z.im)
        before = IQ(re: Array(re.suffix(20)), im: Array(im.suffix(20)))
        var out: [[UInt8]] = []
        for i in x.indices {
            guard let high = clock.next(im[i + 20] * re[i] - re[i + 20] * im[i]) else { continue }
            if !high { level.toggle() }     // the lower tone means the bit differs from the last one
            let bit = level
            if data != nil {
                byte = byte >> 1 | (bit != inverted ? 0x80 : 0)
                bits += 1
                guard bits == 8 else { continue }
                bits = 0
                data!.append(byte)
                // The text ends with ETX or ETB, then two bytes of checksum.
                if data!.count > 250 { data = nil } else if data!.count >= 15, let end = data!.firstIndex(where: { $0 & 0x7F == 0x03 || $0 & 0x7F == 0x17 }), data!.count == end + 3 {
                    if crc16(data!, start: 0) == 0 { out.append(data!.dropLast(2).map { $0 & 0x7F }) }
                    data = nil
                }
            } else {
                // SYN SYN SOH, sent lowest bit first with odd parity
                window = window >> 1 | (bit ? 1 << 23 : 0)
                if window == 0x011616 || window == ~0x011616 & 0xFFFFFF { inverted = window != 0x011616; data = []; bits = 0 }
            }
        }
        return out
    }

    static func message(_ b: [UInt8], hz: Double, time: Date) -> Message? {
        guard b.count >= 13 else { return nil }
        func text(_ r: Range<Int>) -> String { Packet.printable(b[r]).trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
        let plane = text(1..<8), label = text(9..<11)
        var body = b.count > 13 ? Array(b[13..<(b.count - 1)]) : [], flight = ""
        // From an aircraft: four characters of message number, six of flight number, then the text.
        if (48...57).contains(b[11]), body.count >= 10 { flight = Packet.printable(body[4..<10]); body.removeFirst(10) }
        let words = Packet.printable(body)
        return Message(time: time, hz: hz, kind: .acars, from: flight.isEmpty ? plane : "\(plane), flight \(flight)", to: nil,
                       text: words.isEmpty ? (label == "_" || label == "Q0" ? "Link test" : "No text, label \(label)") : words)
    }

    /// 48 kHz sound of a message, for the demo and the tests.
    static func sound(plane: String, label: String, block: String, text: String) -> [Float] {
        var b = Array(("2" + String(repeating: ".", count: max(0, 7 - plane.count)) + plane + "\u{15}" + label + block + "\u{2}" + text + "\u{3}").utf8)
        b = b.map { $0.nonzeroBitCount % 2 == 0 ? $0 | 0x80 : $0 }
        let c = crc16(b, start: 0), all = [UInt8](repeating: 0xFF, count: 16) + [0xAB, 0x2A, 0x16, 0x16, 0x01] + b + [UInt8(c & 255), UInt8(c >> 8), 0x7F]
        var last = true, phase = 0.0
        return all.flatMap { v in (0..<8).flatMap { k -> [Float] in
            let bit = v >> k & 1 == 1, hz = bit == last ? 2_400.0 : 1_200
            last = bit
            return (0..<20).map { _ in phase += 2 * .pi * hz / Rate.audio; return Float(sin(phase)) }
        } }
    }
}
