import Foundation

/// Where small gadgets send: 433.92 MHz in most of the world, 868.3 MHz in Europe as well, and 315 MHz in America and
/// Japan. Gadgets from there turn up elsewhere too, so all three are listened to everywhere.
enum GadgetBand: Double, CaseIterable {
    case mhz433 = 433_920_000, mhz868 = 868_300_000, mhz315 = 315_000_000
    var name: String { String(format: "%g MHz", rawValue / 1e6) }

    /// Most of the time goes to 433.92 MHz, where the thermometers and tyres are. Seconds at each, in turn.
    static let turns: [(band: GadgetBand, seconds: Double)] = [(.mhz433, 30), (.mhz868, 12), (.mhz433, 30), (.mhz315, 12)]

    /// Where the round got to. A turn of listening lasts a minute, so each goes on from where the last one stopped.
    static let place = Place()
    final class Place: @unchecked Sendable {
        private let lock = NSLock(); private var n = 0
        var turn: Int { get { lock.withLock { n } } set { lock.withLock { n = newValue } } }
    }
}

/// One press of a remote control: for a gate, a garage or an alarm, or the button of a doorbell. While the button is held,
/// the same code goes out again and again, a few hundredths of a second each time.
struct Press: Equatable {
    enum Kind: String { case fixed, rolling }
    let kind: Kind
    /// How many bits the code has, and the kind of chip that sends it.
    let bits: Int, chip: String
    /// Tells one remote from another. It's the code, or of a rolling code the part that stays the same, mixed with a
    /// secret of this run of the app, so that it can't be turned back into the code. It's never stored.
    let print: Int
    /// How many times the code arrived whole in this burst. A slow remote's pause between them ends the burst each time.
    var copies = 1
}

/// A remote control heard in this run of the app. Its code isn't here, only what kind it is.
struct Remote: Identifiable {
    let id: String, name: String, press: Press
    var hz: Double, snr: Float, presses: Int, lastSeen: Date
    /// A, B, … Z, then AA, AB, … ZZ, then AAA, and so on without end.
    static func letter(_ n: Int) -> String {
        var n = max(0, n) + 1, s = ""
        while n > 0 { n -= 1; s = String(Character(UnicodeScalar(UInt8(65 + n % 26)))) + s; n /= 26 }
        return s
    }
}

/// The remotes heard in this run of the app. Nothing of it is kept.
struct RemoteLog {
    private(set) var all: [Remote] = []
    private var lone: (key: String, time: Date)?, named = 0
    /// Somebody sending many different codes mustn't fill the memory: the remote heard longest ago goes first.
    static let most = 50

    /// The remote that was pressed, or nil while a code that came once waits for a second copy. While a button is held,
    /// the code goes out again and again, also in several bursts: those within two seconds are one press.
    mutating func add(_ p: Press, _ b: Burst) -> Remote? {
        let key = "\(p.kind) \(p.bits) \(p.print) \(Int(b.centre))"
        if let i = all.firstIndex(where: { $0.id == key }) {
            if b.time.timeIntervalSince(all[i].lastSeen) > 2 { all[i].presses += 1 }
            all[i].lastSeen = b.time; all[i].snr = b.snr; all[i].hz = b.hz
            return all[i]
        }
        if p.copies < 2 {
            let before = lone
            lone = (key, b.time)
            guard let before, before.key == key, b.time.timeIntervalSince(before.time) < 1 else { return nil }
        }
        if all.count >= Self.most, let i = all.indices.min(by: { all[$0].lastSeen < all[$1].lastSeen }) { all.remove(at: i) }
        all.append(Remote(id: key, name: "Remote " + Remote.letter(named), press: p, hz: b.hz, snr: b.snr, presses: 1, lastSeen: b.time))
        named += 1
        return all.last
    }
}

/// The app never shows or keeps the code of a remote: a fixed code is the key to somebody's gate. It only says what kind
/// of remote it is and tells remotes apart.
enum Remotes {
    private static let secret = Int.random(in: .min ... .max)
    private static func print(_ bits: ArraySlice<UInt8>) -> Int {
        var h = Hasher(); h.combine(secret); h.combine(Array(bits)); return h.finalize()
    }

    static func recognise(_ b: Burst) -> Press? { keeLoq(b.pulses) ?? fixed(b.pulses) }

    /// Each bit is a flash and a silence that together always last the same: a short flash for one value, a long one for
    /// the other. Before each code comes a short flash and a long silence. This is how the chips of most fixed codes
    /// send, such as the EV1527, the PT2262 and those in many gate remotes.
    private static func fixed(_ p: [Pulse]) -> Press? {
        guard p.count >= 13 else { return nil }
        let periods = p.map { $0.on + $0.off }.sorted(), period = periods[periods.count / 2]
        guard (500...4_000).contains(period) else { return nil }
        // The bits between two long silences.
        var rows: [[UInt8]] = [], row: [UInt8] = [], whole = true
        for x in p {
            if x.off > 3 * period { if whole { rows.append(row) }; row = []; whole = true; continue }
            guard whole, abs(x.on + x.off - period) < period * 0.25, (0.12...0.88).contains(x.on / period) else { whole = false; continue }
            row.append(x.on > period / 2 ? 1 : 0)
        }
        if whole { rows.append(row) }
        let complete = rows.filter { (12...32).contains($0.count) && Set($0).count == 2 }
        // A code that arrives once in a burst must be all there is, and has to be confirmed by the next burst.
        guard let most = Dictionary(grouping: complete, by: { $0 }).max(by: { $0.value.count < $1.value.count }), most.value.count >= 2 || complete.count == 1 else { return nil }
        let code = most.key
        // Both widths of flash have to be there, clearly apart: otherwise it's a thermometer that sends by silences.
        let ons = p.filter { abs($0.on + $0.off - period) < period * 0.25 }.map(\.on), short = ons.filter { $0 < period / 2 }, long = ons.filter { $0 >= period / 2 }
        guard let s = short.sorted().dropFirst(short.count / 2).first, let l = long.sorted().dropFirst(long.count / 2).first, (1.6...4.5).contains(l / s) else { return nil }
        // An EV1527 sends 20 bits that are the remote's own and 4 for the button. Its buttons are one remote.
        let own = code.count == 24 ? code[0..<20] : code[...]
        return Press(kind: .fixed, bits: code.count, chip: code.count == 24 ? "an EV1527, PT2262 or similar chip" : "a chip for fixed codes", print: print(own), copies: most.value.count)
    }

    /// KeeLoq, in many gate and garage remotes and car keys: a dozen even flashes, a silence of ten, then 66 bits of three
    /// units each. The first 32 change at every press; the next 28 are the remote's number.
    private static func keeLoq(_ p: [Pulse]) -> Press? {
        var i = 0
        while i < p.count {
            // The preamble: even flashes and silences of one unit.
            let te = p[i].on
            guard (200...700).contains(te) else { i += 1; continue }
            var n = 0
            while i + n < p.count, abs(p[i + n].on - te) < te * 0.35, abs(p[i + n].off - te) < te * 0.35 { n += 1 }
            let header = i + n
            guard n >= 8, header < p.count, abs(p[header].on - te) < te * 0.35, abs(p[header].off - 10 * te) < 3 * te else { i += max(1, n); continue }
            var bits: [UInt8] = []
            for x in p[(header + 1)...] {
                let short = abs(x.on - te) < te * 0.35, long = abs(x.on - 2 * te) < te * 0.5
                guard short || long else { break }
                bits.append(short ? 1 : 0)
                if x.off > 5 * te || bits.count == 66 { break }     // the pause after the last bit
                guard abs(x.on + x.off - 3 * te) < te * 0.8 else { bits = []; break }
            }
            guard (64...66).contains(bits.count) else { i = header + 1; continue }
            return Press(kind: .rolling, bits: 66, chip: "KeeLoq", print: print(bits[32..<60]), copies: 2)   // the preamble and header make it sure
        }
        return nil
    }

    // MARK: Sending, for the demo and the tests

    /// A fixed code as an EV1527 sends it, `times` times, with the unit `t` in microseconds.
    static func sendFixed(_ code: [UInt8], t: Double = 350, times: Int = 8) -> [Pulse] {
        let frame = [Pulse(on: t, off: 31 * t)] + code.map { $0 == 1 ? Pulse(on: 3 * t, off: t) : Pulse(on: t, off: 3 * t) }
        return Array(repeating: frame, count: times).flatMap { $0 } + [Pulse(on: t, off: 31 * t)]
    }
    /// A KeeLoq transmission: 32 bits that change, 28 of the remote's number, 4 for the button and 2 more.
    static func sendKeeLoq(hopping: UInt32, serial: UInt32, button: UInt8, te: Double = 400) -> [Pulse] {
        var bits: [UInt8] = (0..<32).map { UInt8(hopping >> $0 & 1) } + (0..<28).map { UInt8(serial >> $0 & 1) }
        bits += (0..<4).map { UInt8(button >> $0 & 1) } + [0, 0]
        var out = [Pulse](repeating: Pulse(on: te, off: te), count: 11) + [Pulse(on: te, off: 10 * te)]
        out += bits.map { $0 == 1 ? Pulse(on: te, off: 2 * te) : Pulse(on: 2 * te, off: te) }
        out[out.count - 1].off = 39 * te
        return out
    }
}
