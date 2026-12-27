import Foundation

/// One message received in a digital mode.
struct Message: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case ft8 = "FT8", ft4 = "FT4", js8 = "JS8", wspr = "WSPR", aprs = "APRS", packet = "Packet", acars = "ACARS", navtex = "NAVTEX", teletype = "Teletype", psk = "PSK31", psk63 = "PSK63", psk125 = "PSK125", qpsk = "QPSK", rtty = "RTTY", olivia = "Olivia", mfsk = "MFSK", thor = "THOR", domino = "DominoEX", fsq = "FSQ", mt63 = "MT63", throb = "Throb", mesh = "MeshCore", outside = "Own decoder" }
    var id = UUID()
    var time: Date
    var hz: Double
    var kind: Kind
    var from: String?
    var to: String?
    var text: String
    /// As WSJT-X reports it for FT8, FT4 and WSPR: compared with all the noise in 2,500 Hz.
    var snr: Float?
    var latitude: Double?, longitude: Double?
    /// What is at that place, if it isn't the sender: something the sender announces, such as a repeater or a meeting.
    var thing: String?
}

extension Message.Kind {
    /// What people type to each other, as they type it.
    var isTyped: Bool { Self.typed.contains(self) }
    static let typed: [Self] = [.psk, .psk63, .psk125, .qpsk, .rtty, .olivia, .mfsk, .thor, .domino, .fsq, .mt63, .throb]
}

extension Message {
    /// The message in plain words.
    var meaning: String {
        switch kind {
        case .ft8, .ft4:
            guard let (from, says, square) = spoken else { return isFree ? "Free text" : "" }
            return "\(from) \(says)" + Self.whence(from, square)
        case .wspr: return spoken.map { "\($0.from) \($0.says)" + Self.whence($0.from, $0.square) } ?? ""
        case .js8: return spoken.map { "\($0.from) \($0.says)" + Self.whence($0.from, $0.square) } ?? "Text whose sender wasn’t heard"
        case .aprs: return latitude.map { String(format: "At %.3f° ", abs($0)) + ($0 < 0 ? "S" : "N") + String(format: ", %.3f° ", abs(longitude ?? 0)) + ((longitude ?? 0) < 0 ? "W" : "E") } ?? ""
        case .packet: return to.map { "To \($0)" } ?? ""
        case .mesh: return to.map { "To everybody on \($0)" } ?? "Only to your radio"
        case .outside: return "Read by your own decoder"
        case .acars: return weather.first.map { $0.summary + (weather.count > 1 ? ", and \(weather.count - 1) more" : "") } ?? "Between an airliner and its company"
        case .navtex:
            guard let from, from.count == 4 else { return "Safety message for ships, its beginning was missed" }
            let letters = Array(from), about: [Character: String] = [
                "A": "Navigational warning", "B": "Weather warning", "C": "Ice report", "D": "Search and rescue, or piracy", "E": "Weather forecast", "F": "Pilot service", "G": "About ship positions (AIS)",
                "H": "About navigation by LORAN", "J": "About satellite navigation", "K": "About navigation", "L": "Navigational warning", "V": "Notice to fishermen", "W": "Notice to fishermen", "Z": "Nothing new"]
            return (about[letters[1]] ?? "Safety message for ships") + (letters[0] == "_" ? "" : ", from transmitter \(letters[0])") + (from.hasSuffix("00") ? ", urgent" : "")
        case .teletype:
            // The heading is the one all weather services use among themselves.
            guard let from else { return "From the weather service, its beginning was missed" }
            let about: [(String, String)] = [("FQ", "Forecast for the sea"), ("W", "Weather warning"), ("F", "Weather forecast"), ("SM", "Measurements from weather stations"), ("SI", "Measurements from weather stations"),
                                             ("SS", "Measurements from ships and buoys"), ("SN", "Measurements from weather stations"), ("SX", "Weather report"), ("S", "Measurements"), ("N", "Notice"), ("A", "Description of the weather")]
            return about.first { from.hasPrefix($0.0) }?.1 ?? "From the weather service"
        case .psk, .psk63, .psk125, .qpsk, .rtty, .olivia, .mfsk, .thor, .domino, .fsq, .mt63, .throb: return spoken.map { $0.from + " " + $0.says + Self.whence($0.from, nil) } ?? "Typed by somebody, but it isn’t clear who"
        }
    }

    /// The locator, if the message gave one, and the country that gave out the call. Long calls, such as those of special
    /// stations, leave no room for a locator in FT8, so for them the country is all there is.
    private static func whence(_ call: String, _ square: String?) -> String {
        let country = CallSign.base(call) == nil ? nil : CallSign.country(call)
        return switch (square, country) {
        case let (s?, c?): ", from locator \(s) in \(c)"
        case let (s?, nil): ", from locator \(s)"
        case let (nil, c?): ", from \(c)"
        case (nil, nil): ""
        }
    }

    /// In FT8 and FT4, free text such as TNX BOB 73 has words where a contact has calls. A call that wasn't sent in full is a <...>.
    private var isFree: Bool {
        guard exchange == nil else { return false }
        let w = text.split(separator: " ").map(String.init).filter { !Locator.isSquare($0) }, from = w.first == "CQ" ? w.last! : w.count > 1 ? w[1] : ""
        return from != "<...>" && CallSign.base(from) == nil
    }

    /// Who sends a message in FT8, FT4, WSPR or a mode for typing, and what: the rest of a sentence that begins with the call sign.
    var spoken: (from: String, says: String, square: String?)? {
        if kind == .js8 { return JS8Messages.spoken(self) }
        var w = text.split(separator: " ").map(String.init)
        if kind == .wspr { return w.last.flatMap(Int.init).map { (w[0], "sends with " + WSPR.power($0), w.count > 2 ? w[1] : nil) } }
        if kind.isTyped { return from.map { f in (f, to.map { "writes to " + $0 } ?? (kind == .fsq && text.hasSuffix(":") ? "says it’s there" : text.contains(":cqcqcq") || w.contains { $0.uppercased() == "CQ" } ? "calls anyone" : "writes"), Typing.square(text)) } }
        if isFree { return nil }
        let square = w.last.flatMap { Locator.isSquare($0) ? $0 : nil }
        if square != nil { w.removeLast() }
        if w.first == "CQ" {
            let wanted = w.count > 2 ? w[1] : ""
            return (w.last!, "calls " + (wanted.isEmpty ? "anyone" : wanted == "DX" ? "distant stations" : "“\(wanted)” stations"), square)
        }
        guard w.count >= 2 else { return nil }
        let to = w[0], from = w[1]
        guard w.count > 2 else { return (from, (square == nil ? "calls " : "answers ") + to, square) }
        switch w[2] {
        case "73": return (from, "says goodbye to \(to)", nil)
        case "RR73", "RRR": return (from, "confirms and says goodbye to \(to)", nil)
        case let r where r.hasPrefix("R+") || r.hasPrefix("R-"): return (from, "confirms; hears \(to) at \(r.dropFirst()) dB", nil)
        case let r where r.hasPrefix("+") || r.hasPrefix("-"): return (from, "hears \(to) at \(r) dB", nil)
        default: return nil
        }
    }

    /// Longer than one line, so it needs a place of its own.
    var isLong: Bool { isBulletin || kind.isTyped || [.mesh, .outside].contains(kind) && text.count > 60 }
    var isBulletin: Bool { kind == .navtex || kind == .teletype }
    /// For lists, where a message has only one line.
    var line: String { isLong && ![.mesh, .outside].contains(kind) ? text.onOneLine : [from, text].compactMap { $0 }.joined(separator: ": ") }

    /// Safety messages are sent again every few hours, and the weather service sends the same on several frequencies.
    func repeats(_ old: Message) -> Bool {
        guard isBulletin, kind == old.kind, let from, from == old.from, !from.contains("_"), abs(time.timeIntervalSince(old.time)) < 43_200 else { return false }
        // The number 00 is for what can't wait, and is used for one message after the other.
        guard from.hasSuffix("00"), kind == .navtex else { return true }
        let a = text.prefix(60), b = old.text.prefix(60)
        return zip(a, b).filter { $0 == $1 || $0 == "_" || $1 == "_" }.count * 10 >= max(a.count, b.count) * 9
    }
    private var gaps: Int { text.filter { $0 == "_" }.count + (text.hasSuffix(" …") ? 10_000 : 0) }

    /// Puts new messages in front of those already there, both newest first. Of a repeated one the better copy stays.
    static func adding(_ new: [Message], to list: [Message]) -> (list: [Message], added: [Message]) {
        guard new.contains(where: \.isBulletin) else { return (new + list, new) }
        // Turned round while it works, because putting something in front of thousands of messages moves them all. And only a bulletin with
        // the same heading can be the same one, so it remembers where those are.
        var all: [Message?] = list.reversed(), added: [Message] = [], places: [String: [Int]] = [:]
        for (i, m) in all.enumerated() { if let m, m.isBulletin, let from = m.from { places[from, default: []].append(i) } }
        for m in new.reversed() {
            if m.isBulletin, let from = m.from {
                if let k = places[from]?.lastIndex(where: { m.repeats(all[$0]!) }), let i = places[from]?[k] { if all[i]!.gaps <= m.gaps { continue }; all[i] = nil; places[from]!.remove(at: k) }
                places[from, default: []].append(all.count)
            }
            all.append(m); added.append(m)
        }
        return (all.reversed().compactMap { $0 }, added.reversed())
    }
}

/// What a decoder got out of a signal.
enum Decoded {
    /// Everything heard in one slot of FT8, FT4 or WSPR, possibly nothing.
    case slot(Message.Kind, [Message])
    case message(Message)
    case picture(Picture)
    /// How a weather satellite comes in, whether or not there is a picture yet.
    case satellite(WeatherSatellite.State)
    case guidance(Guidance)
    /// A very long wave signal with the rhythm navies use to reach submarines.
    case navy
    /// The time sent, at the moment it became valid.
    case clock(Date)
    /// One of the international beacons, recognised in its turn.
    case beacon(String, BeaconProject.Heard)
    /// What a time signal looks like, whether or not it can be read.
    case ticking(TimeSignal.State)
    /// Its strength, ten times a second.
    case beat(ClockCheck.Beat)
    /// The names in a DAB block, and what its stations say is playing.
    case ensemble(Ensemble)
}

/// Turns one kind of transmission into something readable. Fed with every 10 ms block of a signal.
protocol Decoder: AnyObject {
    func process(_ d: Demodulator, at time: Date)
    /// The visit is over; whatever is complete should be reported.
    func finish()
}
extension Decoder { func finish() {} }

enum Decoders {
    /// Picks what can make sense of a signal. Where several formats are possible all of them listen:
    /// each checks what it finds, so only the right one ever says something.
    static func suitable(for s: Signal, live: Bool = false, emit: @escaping (Decoded) -> Void) -> [Decoder] {
        let mark = BandPlan.landmark(near: s.hz), band = BandPlan.band(at: s.hz)
        switch s.mode {
        case .usb where mark?.isMap == true: return [Fax(title: WeatherMaps.title, emit: emit)]
        case .usb, .lsb:
            var out: [Decoder] = []
            if s.mode == .usb {
                if mark?.name == "WSPR", abs(s.hz - mark!.hz) < 60 { out.append(WSPRReader(dial: s.hz, emit: emit)) }
                if live || mark?.name == "FT8" { out.append(FT8(four: false, dial: s.hz, emit: emit)) }
                if live || mark?.name == "FT4" { out.append(FT8(four: true, dial: s.hz, emit: emit)) }
                if live || mark?.name == "JS8" { out.append(JS8Reader(dial: s.hz, emit: emit)) }
            }
            if mark?.isTyping == true || live && band?.category == .ham && mark?.isText != true {
                // The scanner listens to all the known places around it at once, and some of them overlap.
                let below = live ? nil : BandPlan.landmarks.first { $0.isTyping && $0.mode == s.mode && (1...2_000).contains(s.hz - $0.hz) }
                out.append(TypingReader(dial: s.hz, isLower: s.mode == .lsb, above: below?.hz, emit: emit))
            }
            if live || out.isEmpty && band?.category == .ham { out.append(SSTV(emit: emit)) }
            // Other weather services send maps as well. Away from the known places it waits for the tone at the beginning.
            if live, s.mode == .usb, s.hz < 30e6 { out.append(Fax(joins: false, emit: emit)) }
            return out
        case .nfm:
            guard live || band?.category == .ham || band?.category == .satellite || mark?.category == .digital else { return [] }
            return [Packet(hz: s.hz, emit: emit), SSTV(emit: emit)]
        case .am:
            if (108e6...117.975e6).contains(s.hz) { return [Navigation(emit: emit)] }
            if live && band?.name == "Airband" || mark?.name.contains("ACARS") == true { return [ACARS(hz: s.hz, emit: emit)] }
            return []
        case .cw:
            if let t = mark?.teletype { return [TeletypeReader(t.kind, shift: t.shift, hz: mark!.hz, emit: emit)] }
            if mark?.isNavy == true { return [NavyRhythm(emit: emit)] }
            if mark?.isProject == true { return [BeaconTurns(hz: s.hz, emit: emit)] }
            return mark?.isClock == true ? [TimeSignal(.init(hz: s.hz), emit: emit)] : []
        case .lrpt: return [WeatherSatellite(emit: emit)]
        case .wfm, .none, .dab: return []
        }
    }
}
