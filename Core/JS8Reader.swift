import Foundation

/// Listens for JS8 at its three speeds, each in its own turns, and puts the frames of each sender together.
final class JS8Reader: Decoder {
    private let dial: Double
    private let emit: (Decoded) -> Void
    private let reduce = FIR(lowpass(cutoff: 3_600, rate: Rate.audio, taps: 161), by: Int(Rate.audio / JS8.rate))
    private var turns = JS8.Speed.allCases.map { Turn(speed: $0) }
    /// One at a time, so that the frames of a message are put together in the order they came.
    private let queue = DispatchQueue(label: "js8", qos: .utility)
    private var messages = JS8Messages()

    private struct Turn {
        let speed: JS8.Speed
        var samples: [Float] = []
        var number = -1.0
    }

    init(dial: Double, emit: @escaping (Decoded) -> Void) { self.dial = dial; self.emit = emit }

    func process(_ d: Demodulator, at time: Date) {
        let small = reduce(d.plain), now = time.timeIntervalSince1970
        for i in turns.indices {
            let period = turns[i].speed.period, current = (now / period).rounded(.down)
            if current != turns[i].number {
                end(i)
                turns[i].number = current
                // What was missed of a turn already under way stays silent.
                turns[i].samples = [Float](repeating: 0, count: Int((now - current * period) * JS8.rate))
            }
            turns[i].samples += small
        }
    }

    /// A turn is read if most of it was heard, from the beginning of its tones.
    private func end(_ i: Int) {
        let t = turns[i], period = t.speed.period
        turns[i].samples = []
        guard t.number >= 0, t.samples.count > Int(JS8.rate * period * 0.85), t.samples.prefix(Int(JS8.rate * (t.speed.delay + 2))).contains(where: { $0 != 0 }) else { return }
        let start = Date(timeIntervalSince1970: t.number * period)
        queue.async { [self] in
            let frames = JS8.decode(t.samples, speed: t.speed)
            emit(.slot(.js8, messages.add(frames, speed: t.speed, turn: start, dial: dial)))
        }
    }

    /// The visit is over: what was begun is told as far as it got.
    func finish() {
        for i in turns.indices { end(i) }
        queue.async { [self] in emit(.slot(.js8, messages.flush())) }
    }
}

/// The frames of one sender, one per turn and all on the same tone, become one message.
struct JS8Messages {
    private struct Draft {
        /// The turn of the last frame heard, which is the time of the message, so that the list stays in order.
        var speed: JS8.Speed, dial: Double, hz: Double, last: Date
        var parts: [JS8Text.Part] = []
        /// Its first frame was heard.
        var begun: Bool
        var snr: Float
    }
    private var drafts: [Draft] = []

    /// The messages whose last frame came in this turn, and those that stopped coming.
    mutating func add(_ frames: [JS8.Frame], speed: JS8.Speed, turn: Date, dial: Double) -> [Message] {
        var out: [Message] = []
        // A sender who missed a turn won't go on with the same message.
        for d in drafts where d.speed == speed && turn.timeIntervalSince(d.last) > speed.period * 1.5 { out += Self.message(d, ended: false) }
        drafts.removeAll { $0.speed == speed && turn.timeIntervalSince($0.last) > speed.period * 1.5 }
        for f in frames.sorted(by: { $0.hz < $1.hz }) {
            guard let part = JS8Text.read(f.text, flags: f.flags) else { continue }
            var i = drafts.firstIndex { $0.speed == speed && abs($0.hz - f.hz) <= speed.spacing }
            if f.flags & 1 != 0, let old = i { out += Self.message(drafts.remove(at: old), ended: false); i = nil }
            if i == nil { drafts.append(Draft(speed: speed, dial: dial, hz: f.hz, last: turn, begun: f.flags & 1 != 0, snr: f.snr)); i = drafts.count - 1 }
            drafts[i!].parts.append(part)
            drafts[i!].last = turn
            drafts[i!].snr = max(drafts[i!].snr, f.snr)
            if f.flags & 2 != 0 { out += Self.message(drafts.remove(at: i!), ended: true) }
        }
        return out.sorted { $0.time > $1.time }
    }

    mutating func flush() -> [Message] {
        defer { drafts = [] }
        return drafts.flatMap { Self.message($0, ended: false) }.sorted { $0.time > $1.time }
    }

    /// Written as JS8Call writes it: the sender, then a colon and what it says, which is the text.
    private static func message(_ d: Draft, ended: Bool) -> [Message] {
        var from: String?, to: String?, words: [String] = [], text = "", command: Int?
        for p in d.parts {
            switch p {
            case let .beacon(call, square, cq):
                from = call
                words = [cq ?? "@HB HEARTBEAT"] + [square].compactMap { $0 }
            case let .compound(call, _): from = call
            case let .compoundDirected(target, c, n):
                to = target; command = c
                words = [target + (c.map(phrase) ?? "")] + [n.map { number($0, command: c) }].compactMap { $0 }
            case let .directed(sender, target, c, n):
                from = sender; to = target; command = c
                words = [target + phrase(c)] + [n.map { number($0, command: c) }].compactMap { $0 }
            case let .text(t): text += t
            }
        }
        text = text.trimmingCharacters(in: .whitespaces)
        if let c = command, JS8Tables.checked.contains(c), ended, let body = JS8Text.checked(text) { text = body }
        // Plain text often begins with its sender.
        if from == nil, let colon = text.firstIndex(of: ":"), CallSign.base(String(text[..<colon])) != nil {
            from = String(text[..<colon])
            text = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        var line = (words + [text]).filter { !$0.isEmpty }.joined(separator: " ")
        guard !line.isEmpty || from != nil else { return [] }
        if !d.begun { line = "… " + line }
        if !ended && !text.isEmpty { line += " …" }
        return [Message(time: d.last, hz: d.dial + d.hz, kind: .js8, from: from, to: to, text: line, snr: d.snr)]
    }

    /// After the call sign it follows: " SNR", " HEARING?", or ">" for a relay. Text follows a space.
    private static func phrase(_ command: Int) -> String { command == 31 ? "" : JS8Tables.commands[command] ?? "" }
    private static func number(_ n: Int, command: Int?) -> String {
        JS8Tables.reports.contains(command ?? -1) ? (n < 0 ? "-" : "+") + (abs(n) < 10 ? "0" : "") + String(abs(n)) : String(n)
    }
}

extension JS8Messages {
    /// What a message says, in words that follow the sender's call sign, and the locator if it gave one.
    static func spoken(_ m: Message) -> (from: String, says: String, square: String?)? {
        guard let from = m.from else { return nil }
        var rest = m.text
        if rest.hasPrefix("… ") { rest.removeFirst(2) }
        let last = rest.split(separator: " ").last.map(String.init), square = last.flatMap { Locator.isSquare($0) ? $0 : nil }
        if m.to == nil, rest.hasPrefix("@HB HEARTBEAT") { return (from, "is on the air and listening", square) }
        if m.to == nil, rest.hasPrefix("CQ") {
            let says = rest.hasPrefix("CQ DX") ? "calls distant stations" : rest.hasPrefix("CQ QRP") ? "calls stations with little power"
                : ["CQ CONTEST", "CQ FIELD", "CQ FD"].contains(where: rest.hasPrefix) ? "calls for a contest" : "calls anyone"
            return (from, says, square)
        }
        guard let to = m.to, rest.hasPrefix(to) else { return (from, "writes", nil) }
        let whom = to == "@ALLCALL" ? "everyone" : to.hasPrefix("@") ? "the group \(to)" : to
        let after = rest.dropFirst(to.count)
        // The longest command that fits, so that " MSG TO:" isn't taken for " MSG".
        let known = JS8Tables.commands.filter { $0.key != 31 }.sorted { $0.value.count > $1.value.count }
        guard let (id, phrase) = known.first(where: { c in after.hasPrefix(c.value) && (c.value == ">" || after.count == c.value.count || after.dropFirst(c.value.count).first == " ") })
        else { return (from, "writes to \(whom)", nil) }
        let tail = after.dropFirst(phrase.count).trimmingCharacters(in: .whitespaces), number = tail.split(separator: " ").first.map(String.init) ?? ""
        let says: String
        switch id {
        case 0: says = "asks \(whom) how strong it arrives"
        case 1: says = "greets \(whom)"
        case 2: says = "tells \(whom) that it didn’t get that"
        case 3: says = "asks \(whom) which stations it hears"
        case 4: says = "asks \(whom) where it is"
        case 5: says = "asks \(whom) to pass a message on"
        case 6: says = "asks \(whom) how it is doing"
        case 7: says = "tells \(whom) how it is doing"
        case 8: says = "tells \(whom) which stations it hears"
        case 9: says = "leaves a message for \(whom)"
        case 10: says = "asks \(whom) to keep a message for another station"
        case 11: says = "asks \(whom) something"
        case 12: says = "asks \(whom) whether messages are waiting"
        case 13: says = "asks \(whom) whether it can reach a station"
        case 14, 23: says = "confirms to \(whom)"
        case 15: return (from, "tells \(whom) where it is", Locator.isSquare(number) ? number : nil)
        case 16: says = "asks \(whom) about its station"
        case 17: says = "tells \(whom) about its station"
        case 18: says = "tells \(whom) that all is fine"
        case 19: says = "asks \(whom) how well it is received"
        case 20: says = "ends the contact with \(whom)"
        case 21: says = "confirms to \(whom) that all came through"
        case 22: says = "asks \(whom) to confirm"
        case 24: says = "sends \(whom) a command"
        case 25: says = "hears \(whom) at \(number) dB"
        case 26: says = "answers \(whom): no"
        case 27: says = "answers \(whom): yes"
        case 28: says = "says goodbye to \(whom)"
        case 29: says = "answers the heartbeat of \(whom), which arrives at \(number) dB"
        case 30: says = "asks \(whom) to say it again"
        default: says = "writes to \(whom)"
        }
        return (from, says, nil)
    }
}
