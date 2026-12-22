import Accelerate
import Foundation

/// Somebody who types, from their first letter to their last. Every family of modes has its own.
protocol TypingStation: AnyObject {
    var kind: Message.Kind { get }
    var hz: Double { get }
    /// When they last sent something, in seconds of sound.
    var heard: Double { get }
    var isOver: Bool { get }
    /// Whether what was read fits the mode well enough. What it says is looked at besides.
    var isText: Bool { get }
    /// Who writes to whom, if the mode itself says so and that is certain.
    var addressed: (from: String, to: String?)? { get }
    /// Everything read since the last time somebody took it away.
    var letters: [Typing.Letter] { get set }
}
/// Finds and reads everybody in one family of modes.
protocol TypingBand: AnyObject {
    var everybody: [TypingStation] { get }
    func process(_ sound: [Float])
    /// Nothing more will come.
    func finish()
    /// Forgets those that have stopped and whose letters were taken.
    func clean(at now: Double)
}
extension TypingBand { func finish() {} }
extension TypingStation {
    var isText: Bool { true }
    var addressed: (from: String, to: String?)? { nil }
}

/// What radio amateurs type to each other.
enum Typing {
    struct Letter { let character: Character, time: Double, quality: Float }

    // MARK: Who writes to whom

    private static func isCall(_ s: String) -> Bool {
        s.range(of: "^([A-Z0-9]{1,4}/)?(?=[A-Z0-9]?[A-Z][A-Z]?[0-9])[A-Z0-9]{1,2}[0-9]{1,3}[A-Z0-9]{0,3}[A-Z](/[A-Z0-9]{1,4})?$", options: .regularExpression) != nil
    }
    /// Whoever sends begins and ends with the other call sign, DE, and the own one. DE is “from”, and also a word in several languages.
    static func calls(_ text: String) -> (from: String?, to: String?) {
        let w = words(text)
        var pairs: [(from: String, to: String?)] = []
        for i in w.indices.dropLast() where w[i] == "DE" && isCall(w[i + 1]) { pairs.append((w[i + 1], i > 0 && isCall(w[i - 1]) && w[i - 1] != w[i + 1] ? w[i - 1] : nil)) }
        let often = Dictionary(grouping: pairs, by: \.from).mapValues(\.count)
        if let from = pairs.last(where: { often[$0.from] == often.values.max() })?.from { return (from, pairs.last { $0.from == from && $0.to != nil }?.to) }
        // In contests every letter costs time.
        return (w.indices.lazy.filter { w[$0] == "CQ" }.compactMap { w[($0 + 1)...].prefix(4).first(where: isCall) }.first, nil)
    }
    /// The locator somebody gives, if it is announced as one. On its own JO62 could be many things.
    static func square(_ text: String) -> String? {
        let w = words(text)
        for i in w.indices where ["LOC", "LOCATOR", "QRA", "GRID", "QTHLOC", "SQUARE", "LOCATOR"].contains(w[i]) {
            if let s = w[(i + 1)...].prefix(3).first(where: { ($0.count == 4 || $0.count == 6) && Locator.area($0) != nil }) { return String(s.prefix(4)) }
        }
        return nil
    }
    private static func words(_ text: String) -> [String] { text.uppercased().split { !$0.isLetter && !$0.isNumber && $0 != "/" }.map(String.init) }

    /// Pairs of letters that are common in English, German, French, Italian or Spanish.
    private static let pairs = Set("""
        ab ac ad ag ah ai al am an ap ar as at au ay ba be bi bo br bu by ca ce ch ci ck co cr ct cu da de di do dr ds du ea ec ed ef eg eh ei el em en ep er es et eu ev ew ex fa fe fi fo fr fu ga ge gh gi gl go gr gu ha he hi ho hr ht hu ia ib ic id ie if ig ih il im in io ir is it iv ja je ju ka ke ki kl kn ko
        la ld le li lo lt lu ly ma me mi mm mo mp mu my na nc nd ne ng ni nk nn no ns nt nu ob oc od of og oh ok ol om on oo op or os ot ou ov ow pa pe ph pi pl po pp pr pu qu ra rc rd re rg ri rk rm rn ro rs rt ru ry sa sc se sh si sk sm sn so sp ss st su ta te th ti to tr ts tt tu ty tz
        ub ue uf ug ui ul um un up ur us ut va ve vi vo wa we wh wi wo ya yo ze zi zo zu
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// Whether it looks like words. Noise makes letters too, but mixes capitals and signs into them, and makes far too many spaces.
    static func isLanguage(_ raw: String) -> Bool {
        let text = raw.filter { $0.isWhitespace || $0.asciiValue.map { $0 > 32 && $0 < 127 } == true }
        guard text.count(where: \.isWhitespace) * 20 < text.count * 7 else { return false }
        // Pictures sound a little like it, but give the same letter over and over.
        let solid = text.filter(\.isLetter)
        guard zip(solid, solid.dropFirst()).count(where: ==) * 4 < max(solid.count, 4) else { return false }
        var good = 0.0, all = 0
        for w in text.split(whereSeparator: \.isWhitespace) {
            all += w.count
            let word = w.trimmingCharacters(in: .punctuationCharacters), letters = word.filter(\.isLetter), rest = word.dropFirst()
            if word.count < 2 { continue }
            if word == word.uppercased() || word == word.lowercased(), isCall(word.uppercased()) || word.allSatisfy({ $0.isNumber || ".,:/-".contains($0) }) { good += Double(w.count); continue }
            guard letters.count == word.count, word == word.uppercased() || rest == rest.lowercased() else { continue }
            let small = Array(word.lowercased()), usual = zip(small, small.dropFirst()).count { pairs.contains(String([$0, $1])) }
            if usual * 5 >= (small.count - 1) * 3 { good += Double(w.count) * (word.count > 2 ? 1 : 0.5) }
        }
        return good > 0.25 * Double(all)
    }

    /// Stands above what each station is typing right now.
    static func heading(_ hz: Double, _ kind: Message.Kind) -> String { megahertz(hz) + ", " + kind.rawValue + "\n" }
    private static let announced = ", announced by RSID"
    /// What to say about a tune whose mode the app can't read.
    static func announcement(_ name: String, _ hz: Double) -> String { megahertz(hz) + ", " + name + announced + "\nSomebody is about to send in this mode. The app knows its tune, but can’t read it." }

    /// Whether this is such a text. FT8 and others only give the last message, which has its own list.
    static func isLive(_ text: String) -> Bool {
        let line = text.prefix { $0 != "\n" }
        return line.count < text.count && (Message.Kind.typed.contains { line.hasSuffix(" MHz, " + $0.rawValue) } || line.contains(" MHz, ") && line.hasSuffix(announced))
    }

    /// Nil if it's too little to be worth a message, or no text at all.
    static func message(_ raw: String, _ kind: Message.Kind, at time: Date, hz: Double) -> Message? {
        // A letter alone on the first or last line was noise before or after the station.
        var lines = tidy(raw).components(separatedBy: "\n")
        if lines.count > 1, lines[0].count < 3 { lines.removeFirst() }
        if lines.count > 1, lines.last!.count < 2 { lines.removeLast() }
        let text = tidy(lines.joined(separator: "\n")), letters = text.filter { !$0.isWhitespace }
        guard letters.count >= 8 else { return nil }
        let (from, to) = calls(text)
        return Message(time: time, hz: hz, kind: kind, from: from, to: to, text: text)
    }
    /// Corrections are sent as they are typed. Lines end in several ways, and some programs send a whole page of empty ones.
    static func tidy(_ raw: String) -> String {
        var out = "", empty = 0
        for c in raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") {
            if c == "\u{8}" { if out.last?.isNewline == false { out.removeLast() }; continue }
            if c == "\n" { empty += 1; if empty < 3 { out.append(c) }; continue }
            guard let v = c.asciiValue, v >= 32, v < 127 else { continue }
            empty = 0; out.append(c)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Finding teletype

    /// Looks for two tones 170 Hz apart that take turns. Returns the middle between them, the best ones first, and how well any other place fits.
    static func pairs(_ x: [Float], rate: Double, in range: ClosedRange<Double>) -> (best: [Double], fit: (Double) -> Float) {
        let size = Int(rate * 0.022), step = size / 2, full = 1_280, bin = rate / Double(full), apart = Int((170 / bin).rounded()), count = (x.count - size) / step
        guard count > 200, let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: full, direction: .forward, transformType: .complexComplex, ofType: Float.self) else { return ([], { _ in 0 }) }
        let low = Int(((range.lowerBound - 85) / bin).rounded(.up)), wide = Int((range.upperBound + 85) / bin) - low + 1
        let none = [Float](repeating: 0, count: full), pad = [Float](repeating: 0, count: full - size)
        var power = [Float](repeating: 0, count: wide * count)       // one row for each frequency
        for t in 0..<count {
            let (r, i) = dft.transform(real: Array(x[(t * step)..<(t * step + size)]) + pad, imaginary: none)
            for k in 0..<wide { power[k * count + t] = r[low + k] * r[low + k] + i[low + k] * i[low + k] }
        }
        var fits = [Float](repeating: 0, count: wide)
        for k in 0..<max(0, wide - apart) {
            let a = power[(k * count)..<((k + 1) * count)], b = power[((k + apart) * count)..<((k + apart + 1) * count)]
            let more = vDSP.sum(vDSP.maximum(a, b)), less = vDSP.sum(vDSP.minimum(a, b))
            // In noise the stronger of two tones has three times as much as the weaker one.
            guard more > 4 * less else { continue }
            var upper: Float = 0, ups: Float = 0
            for (p, q) in zip(a, b) where q > p { upper += q; ups += 1 }
            let n = Float(count), h = upper / max(ups, 1), l = (more - upper) / max(n - ups, 1)
            // Both have to be there, and for a good part of the time.
            guard ups > 0.15 * n, ups < 0.85 * n, min(h, l) > 0.1 * max(h, l), min(h, l) > 5 * less / n else { continue }
            fits[k] = min(h, l)
        }
        // One tone of a station and an edge of the other look a little like a station too, some 70 Hz beside.
        let reach = Int(130 / bin), middle = { (k: Int) in Double(low + k) * bin + Double(apart) * bin / 2 }
        let best = fits.indices.filter { k in fits[k] > 0 && (max(0, k - reach)...min(wide - 1, k + reach)).allSatisfy { $0 == k || fits[$0] < fits[k] } }
            .sorted { fits[$0] > fits[$1] }.map(middle)
        return (best, { hz in fits.indices.lazy.filter { abs(middle($0) - hz) < 2 * bin }.map { fits[$0] }.max() ?? 0 })
    }
}

/// Finds everybody who types in the 3 kHz of one sideband channel, in PSK31 and its relatives, RTTY, Olivia, MFSK, THOR, DominoEX, FSQ, MT63 or Throb, and reads all of them at once.
/// Hellschreiber is drawn instead, so that comes as a picture.
final class TypingReader: Decoder {
    private static let rate = 12_000.0, chunk = 13_200      // can be divided by what both kinds need
    private let range: ClosedRange<Double>
    private final class Station {
        let kind: Message.Kind
        var psk: PSK31.Channel?, rtty: TeletypeReader?
        let tone: Double, start: Double
        /// When it was found.
        var found = 0.0
        var over: [PSK31.Letter] = []
        init(_ tone: Double, _ start: Double, psk: PSK31.Channel) { kind = psk.format.kind; self.tone = tone; self.start = start; self.psk = psk }
        init(_ tone: Double, _ start: Double, rtty: TeletypeReader) { kind = .rtty; self.tone = tone; self.start = start; self.rtty = rtty }
        var hz: Double { psk?.hz ?? tone }
        /// When it last sent something that could be read.
        func heard(_ now: Double) -> Double { psk.map { max($0.turned, over.last?.time ?? -1) } ?? rtty?.quiet.map { now - $0 * Teletype.Kind.amateur.second } ?? -1 }
    }

    private let dial: Double, side: Double, emit: (Decoded) -> Void
    private let reduce = FIR(lowpass(cutoff: 4_000, rate: Rate.audio, taps: 65), by: 4)
    private let lock = NSLock(), queue = DispatchQueue(label: "typing", qos: .utility)
    private var fresh: [Float] = [], last = Date(), busy = false, shown: String?, active = false
    // Only used on the queue.
    private var sound: [Float] = [], end = 0.0, searched = 0.0, stations: [Station] = [], vain: [(tone: Double, until: Double)] = []
    private let olivia: Olivia.Band, tones: Tones.Band, qpsk: QPSK.Band, fsq: FSQ.Band, mt63: MT63.Band, throb: Throb.Band
    private var bands: [TypingBand] { [olivia, tones, qpsk, fsq, mt63, throb] }
    private let hell: Hell.Band
    private var drawn = 0.0
    private var said: [ObjectIdentifier: [Typing.Letter]] = [:]
    private let tunes: RSID.Listener
    private var announced: [(name: String, tone: Double, time: Double)] = []

    /// `above` is the dial of another reader, if one listens a little lower and hears the lowest part of this channel already.
    init(dial: Double, isLower: Bool = false, above: Double? = nil, emit: @escaping (Decoded) -> Void) {
        self.dial = dial; side = isLower ? -1 : 1; self.emit = emit
        let shift = above.map { dial - $0 } ?? 3_000
        func rest(_ low: Double, _ high: Double) -> ClosedRange<Double> { max(low, high - shift)...high }
        range = rest(165, 2_835); olivia = Olivia.Band(rate: Self.rate, in: rest(300, 2_700)); tones = Tones.Band(rate: Self.rate, in: rest(300, 2_700)); qpsk = QPSK.Band(rate: Self.rate, in: rest(200, 2_800)); fsq = FSQ.Band(rate: Self.rate, in: rest(350, 2_650)); mt63 = MT63.Band(rate: Self.rate, in: rest(300, 2_700)); throb = Throb.Band(rate: Self.rate, in: rest(350, 2_650)); hell = Hell.Band(rate: Self.rate, in: rest(300, 2_700)); tunes = RSID.Listener(rate: Self.rate, in: rest(200, 2_800))
    }

    /// What is being typed right now, for somebody who is listening. Each station has a heading with its frequency.
    var text: String? { lock.withLock { shown } }
    /// Whether somebody is in the middle of something.
    var isBusy: Bool { lock.withLock { active } }

    func process(_ d: Demodulator, at time: Date) { hear(reduce(d.plain), at: time) }
    func hear(_ new: [Float], at time: Date) {
        let due = lock.withLock {
            fresh += new; last = time
            if busy || fresh.count < Self.chunk { return false }
            busy = true
            return true
        }
        if due { queue.async { [weak self] in self?.read(isOver: false) } }
    }
    func finish() { queue.sync { read(isOver: true) } }
    /// Until everything up to now has been read, for the tests, where time goes faster.
    func wait() { queue.sync { stations.forEach { $0.rtty?.wait() } } }

    private func read(isOver: Bool) {
        let (new, now) = lock.withLock { () -> ([Float], Date) in
            let n = fresh.count / 1_320 * 1_320
            defer { fresh.removeFirst(n) }
            return (Array(fresh[..<n]), last)
        }
        defer { lock.withLock { busy = false } }
        sound += new; end += Double(new.count) / Self.rate
        for s in stations { feed(s, new, now) }
        hearOthers(new, now, isOver: isOver)
        draw(new, isOver: isOver)
        if end - searched > 4 || isOver, end > 5, Double(sound.count) / Self.rate > 2 { searched = end; search(now) }
        sound.removeFirst(max(0, sound.count / 1_320 - 91) * 1_320)         // ten seconds
        for s in stations { tell(s, now, isOver: isOver) }
        stations.removeAll { s in
            let quiet = end - max(s.heard(end), s.start)
            guard let rtty = s.rtty else { return quiet > (s.psk!.good < 0 ? 12 : 45) }
            let isVain = rtty.quiet == nil
            guard quiet > (isVain ? 34 : 60) else { return false }
            // If somebody has just begun there, all of it is read in the next search. The end of it now would make it appear twice.
            if isVain { vain.append((s.tone, end + 6)) } else { rtty.finish() }
            return true
        }
        vain.removeAll { $0.until < end }
        let lines = stations.filter { end - $0.heard(end) < 20 }.sorted { $0.hz < $1.hz }.compactMap { s -> String? in
            // Between two turns there are empty lines, and letters that weren't any.
            let teletype = s.rtty?.text?.components(separatedBy: "\n").filter { $0.contains { $0 != "_" && $0 != " " } }.joined(separator: "\n")
            guard let text = teletype ?? (isText(s.over) ? Typing.tidy(String(s.over.map(\.character))) : nil) else { return nil }
            return Typing.heading(dial + side * s.hz, s.kind) + text.suffix(1_200)
        } + others.filter { end - $0.heard < 20 }.map { s in
            Typing.heading(dial + side * s.hz, s.kind) + Typing.tidy(String(said[ObjectIdentifier(s)]!.map(\.character))).suffix(1_200)
        } + announced.map { Typing.announcement($0.name, dial + side * $0.tone) }
        let writes = others.contains { !$0.isOver } || hell.stations.contains(where: \.isText)
        lock.withLock { shown = lines.isEmpty ? nil : lines.joined(separator: "\n\n"); active = writes || stations.contains { end - $0.heard(end) < ($0.rtty == nil ? 5 : 9) && ($0.rtty != nil || isText($0.over)) } }
    }

    /// Those who say something. Voices and other modes can look like MFSK for a moment, but what is read then makes no words.
    private var others: [TypingStation] {
        bands.flatMap(\.everybody).filter { s in
            guard let all = said[ObjectIdentifier(s)], !all.isEmpty else { return false }
            return s.kind == .olivia || s.addressed != nil || all.count >= 8 && s.isText && Typing.isLanguage(String(all.map(\.character)))
        }
    }
    private func hearOthers(_ new: [Float], _ now: Date, isOver: Bool) {
        for b in bands { b.process(new); if isOver { b.finish() } }
        // Whoever is announced is read from the end of the tune on, which is in the sound already. When that was is only known roughly.
        for t in tunes.process(new) {
            tones.skip(t.hz, until: t.end - 0.3)
            announced.removeAll { abs($0.tone - t.hz) < 100 }
            guard let name = RSID.names[t.number] else { continue }
            if let f = RSID.olivia[t.number].map({ Olivia.Format(tones: $0.tones, width: $0.width) }) {
                let old = since(max(t.end - 0.3, end - Double(sound.count) / Self.rate))
                olivia.expect(f, at: t.hz, old, from: end - Double(old.count) / Self.rate)
            } else if let f = Tones.others.first(where: { $0.name == name }) { tones.expect(f, at: t.hz)
            } else if !Self.readable.contains(name) { announced.append((name, t.hz, t.end)) }
        }
        announced.removeAll { end - $0.time > 60 }
        for s in bands.flatMap(\.everybody) {
            let id = ObjectIdentifier(s)
            said[id, default: []] += s.letters; s.letters = []
            guard let letters = said[id], s.isOver || isOver || letters.count > 4_000 else { continue }
            said[id] = nil
            guard s.isText, let first = letters.first else { continue }
            let text = String(letters.map(\.character)), time = now.addingTimeInterval(first.time - end), hz = dial + side * s.hz
            if let (from, to) = s.addressed { emit(.message(Message(time: time, hz: hz, kind: s.kind, from: from, to: to, text: Typing.tidy(text)))); continue }
            guard let m = Typing.message(text, s.kind, at: time, hz: hz), Typing.isLanguage(m.text) else { continue }
            emit(.message(m))
        }
        bands.forEach { $0.clean(at: end) }
        let known = Set(bands.flatMap(\.everybody).map { ObjectIdentifier($0) }); said = said.filter { known.contains($0.key) }
    }
    /// Modes whose tune needs no explanation, because what follows gets read anyway.
    private static let readable = Set(["BPSK31", "BPSK63", "BPSK125", "QPSK31", "QPSK63", "QPSK125", "RTTY 45", "Feld Hell", "Morse code", "SSTV"]).union(Tones.usual.joined().map(\.name)).union(Throb.formats.map(\.name)).union(MT63.widths.flatMap { w in ["S", "L"].map { "MT63-\(Int(w))\($0)" } })

    /// Everybody's strip of paper is kept once they stop. Until then the longest is shown as it grows.
    private func draw(_ new: [Float], isOver: Bool) {
        hell.process(new); if isOver { hell.finish() }
        func show(_ s: Hell.Station) { emit(.picture(Hell.picture(s, isOver: s.isOver, note: "Drawn on \(megahertz(dial + side * s.hz)) for \(Int(s.seconds)) seconds"))) }
        for s in hell.stations where s.isOver && s.isText { show(s) }
        hell.clean()
        if end - drawn >= 2, let s = hell.stations.filter(\.isText).max(by: { $0.columns.count < $1.columns.count }) { drawn = end; show(s) }
    }

    private func feed(_ s: Station, _ x: [Float], _ now: Date) {
        if let c = s.psk {
            c.process(x)
            if c.isElsewhere {
                // Listens to the beginning once more, now where it was sent.
                tell(s, now, isOver: false, until: c.turn)
                s.over.removeAll { $0.turn == c.turn }
                let again = PSK31.Channel(c.format, hz: c.hz, rate: Self.rate, time: max(c.paused, end - Double(sound.count) / Self.rate), turn: c.turn)
                s.psk = again; again.process(since(again.time))
            }
        }
        guard let rtty = s.rtty else { return }
        for i in stride(from: 0, to: x.count, by: 1_320) { rtty.hear(Array(x[i..<(i + 1_320)]), at: now.addingTimeInterval(-Double(x.count - i - 1_320) / Self.rate)) }
    }

    /// What was received from a moment on, beginning with a whole piece.
    private func since(_ start: Double) -> [Float] { sound.suffix(max(0, Int(((end - start) * Self.rate / 1_320).rounded())) * 1_320) }

    private func search(_ now: Date) {
        let recent = Array(sound.suffix(Int(8.8 * Self.rate))), from = end - Double(sound.count) / Self.rate
        /// Where to begin, so that nothing is read twice. Nil if the station is known already.
        func begin(_ tone: Double, _ f: PSK31.Format) -> Double? {
            guard let i = stations.firstIndex(where: { $0.psk?.format == f && abs($0.hz - tone) < 20 * f.wide }) else { return from }
            let s = stations[i], heard = s.heard(end)
            guard end - max(heard, s.start) > 6, abs(s.hz - tone) > 5 * f.wide else { return nil }
            // Somebody else answers, a little beside the first one.
            tell(s, now, isOver: true); stations.remove(at: i)
            return max(from, heard)
        }
        for f in PSK31.usual { for tone in PSK31.find(recent, rate: Self.rate, in: range, f) where stations.count < 40 {
            // Next to a strong station there are faint echoes of it.
            guard !stations.contains(where: { s in s.psk.map { end - $0.turned < 2 && (20..<45).contains(abs(s.hz - tone) / f.wide) } ?? false }), let start = begin(tone, f) else { continue }
            let s = Station(tone, start, psk: PSK31.Channel(f, hz: tone, rate: Self.rate, time: start))
            feed(s, since(start), now); stations.append(s)
        } }
        let pairs = Typing.pairs(recent, rate: Self.rate, in: max(250, range.lowerBound)...2_750)
        for tone in pairs.best where stations.count(where: { $0.rtty != nil }) < 8 && !vain.contains(where: { abs($0.tone - tone) < 40 }) {
            let start: Double
            if let i = stations.firstIndex(where: { $0.rtty != nil && abs($0.tone - tone) < 130 }) {
                // The first letters don't tell exactly where somebody is, so a station stays unless there is clearly nothing at its place.
                let s = stations[i], isNew = end - s.found < 10
                guard abs(s.tone - tone) > 25, pairs.fit(tone) > 3 * pairs.fit(s.tone), isNew || end - s.heard(end) > 14 else { continue }
                start = max(from, isNew ? s.start : s.heard(end))
                if !isNew { s.rtty!.finish() }
                stations.remove(at: i)
            } else { start = from }
            // Its frequency is that of the upper tone, which is on when nothing is sent.
            let s = Station(tone, start, rtty: TeletypeReader(.amateur, shift: 170, hz: dial + side * tone + 85, tone: tone, rate: Self.rate, emit: emit))
            s.found = end
            feed(s, since(start), now); stations.append(s)
        }
    }

    /// PSK31 has no checks, and many other signals turn their phase somehow. So the signal has to look right, and what it says too.
    private func isText(_ all: [PSK31.Letter]) -> Bool {
        guard all.count >= 10 else { return false }
        let odd = all.count { ($0.character.asciiValue ?? 0) < 32 && !"\r\n\u{8}".contains($0.character) }
        return odd * 20 < all.count && all.count(where: \.isRight) * 10 > all.count * 7 && all.reduce(Float(0)) { $0 + $1.quality } > 0.5 * Float(all.count) && Typing.isLanguage(String(all.map(\.character)))
    }

    /// Takes over what has been read, and reports it once the station has stopped.
    private func tell(_ s: Station, _ now: Date, isOver: Bool, until turn: Int = .max) {
        guard let c = s.psk else { if isOver { s.rtty?.finish() }; return }
        if isOver { c.finish() }
        for l in c.letters where l.turn < turn {
            // The answer comes after a second or two, seldom on exactly the same frequency. A station that only fades stays where it was.
            if let before = s.over.last, l.turn != before.turn, l.time - before.time > 2.5 || abs(l.hz - before.hz) > 2 * c.format.wide { report(s, now) }
            s.over.append(l)
        }
        c.letters = []
        if !s.over.isEmpty, isOver || end - s.heard(end) > 4 || s.over.count > 4_000 { report(s, now) }
    }
    private func report(_ s: Station, _ now: Date) {
        defer { s.over = [] }
        guard let first = s.over.first, isText(s.over), let m = Typing.message(String(s.over.map(\.character)), s.kind, at: now.addingTimeInterval(first.time - end), hz: dial + side * s.over[s.over.count / 2].hz) else { return }
        emit(.message(m))
    }
}
