import Foundation

/// How far a receiver is turned up while it looks for one transmitter. Left alone, it turns itself down for whatever is
/// strong, and then every place looks the same. In steps of a known size, the strength can be followed right up to the antenna.
struct Reach: Equatable {
    /// `front` sets the first two amplifiers together, `last` the third.
    var front: Int, last: Int
    /// From the most sensitive to one for a transmitter that lies beside the antenna.
    static let all = [(12, 11), (10, 10), (8, 9), (6, 8), (4, 7), (2, 6), (0, 4)].map { Reach(front: $0.0, last: $0.1) }
    /// What the first two amplifiers add at each setting, dB. It's what the usual tools report for this tuner.
    private static let gains: [Float] = [0, 1.4, 3.7, 8.7, 14.4, 16.6, 20.7, 25.4, 29.7, 33.8, 37.2, 40.2, 43.4]
    /// dB below the most sensitive one.
    var down: Float { Self.gains[12] - Self.gains[front] + 3.5 * Float(11 - last) }
    var makeUp: Float { pow(10, down / 20) }
}

/// How often something sends, worked out from when it was heard. Some transmissions are always missed.
struct Rhythm: Equatable {
    private(set) var times: [Date] = []
    mutating func add(_ t: Date) {
        if let l = times.last, t.timeIntervalSince(l) < 3 { return }       // the same one, repeated
        times = (times + [t]).suffix(12)
    }
    var every: TimeInterval? {
        let gaps = zip(times.dropFirst(), times).map { $0.timeIntervalSince($1) }
        guard let least = gaps.min(), least < 400 else { return nil }
        // Where one was missed, the gap is twice as long.
        let whole = gaps.map { ($0, ($0 / least).rounded()) }.filter { abs($0.0 - $0.1 * least) < 0.15 * least }
        return whole.reduce(0) { $0 + $1.0 } / whole.reduce(0) { $0 + $1.1 }
    }
    /// Seconds until the next one. It may come a little late before it counts as missed.
    func next(after now: Date) -> TimeInterval? {
        guard let every, let last = times.last else { return nil }
        return max(0, every * Double(missed(by: now) + 1) - now.timeIntervalSince(last))
    }
    /// How many should have come since the last one.
    func missed(by now: Date) -> Int { every.map { e in times.last.map { max(0, Int((now.timeIntervalSince($0) - Self.late) / e)) } ?? 0 } ?? 0 }
    static let late = 2.0
}

/// Keeps the receiver turned to where one transmitter fits into its numbers, and measures how strongly it arrives.
/// It sends only about once a minute, so a transmission that is too strong is dealt with before it's over: it lasts around a second.
final class Homing {
    enum News: Equatable {
        /// What arrives right now, from whatever source, dB above the noise.
        case level(Float)
        /// A transmission of the one that is looked for. Cut off means that it was at least that strong.
        case heard(Float, isCut: Bool)
        /// dB by which the receiver is turned down.
        case turned(Float)
    }
    let key: String
    private let tell: (News) -> Void
    /// Where the receiver is now, and where it waits for the next transmission, as places in `Reach.all`.
    private(set) var at = 0, home = 0
    /// The noise at the most sensitive place. All strengths are told from there.
    private var floor: Float = 0
    private var blocks = 0, patience = 0, sinceTurn = 0, loud = 0, idle = 0, peak: Float = 0
    private var turns = false, isStepping = false
    private let every: Int

    init(_ key: String, every: TimeInterval? = nil, tell: @escaping (News) -> Void) { self.key = key; self.every = Int(100 * (every ?? 60)); self.tell = tell }

    /// `turns` is false for receivers that can't be set to a place in `Reach.all`.
    func begin(turns: Bool) { self.turns = turns; at = 0; home = 0; blocks = 0; patience = every * 14 / 10; loud = 0; idle = 0; isStepping = false; sinceTurn = 0; tell(.turned(0)) }

    private static let least = -12 as Float, full = pow(10, -0.1) as Float
    private func strength(_ level: Float) -> Float { level - dB(floor) }

    /// Looks at a block of 10 ms and what ended in it. Returns the transmissions with strengths that can be compared, and
    /// a new place for the receiver if it has to be turned.
    func follow(_ c: PulseCatcher, _ bursts: [Burst]) -> (bursts: [Burst], turn: Reach?) {
        blocks += 1; sinceTurn += 1
        if at == 0, sinceTurn > 5 || floor == 0 { floor = floor == 0 ? c.noise : min(floor, c.noise) }
        var out = bursts, wanted = at
        let down = Reach.all[at].down, share = c.loudest / pow(10, down / 10)
        if c.loudest > 4 * c.noise { peak = max(peak, c.loudest) }       // the noise itself is nothing to look at
        if blocks % 8 == 0 { tell(.level(peak > 0 ? max(0, strength(dB(peak))) : 0)); peak = 0 }

        // Too strong: turn down at once, while it still sends.
        loud = share > 0.35 ? loud + 1 : 0
        if turns, loud >= 2, at < Reach.all.count - 1 { wanted = min(Reach.all.count - 1, at + (share > 0.8 ? 2 : 1)); isStepping = true; loud = 0 }

        for i in out.indices {
            let b = bursts[i]
            if turns { out[i].snr = strength(b.level) }
            if Sensors.read(b)?.key == key {
                let raw = b.level - down
                tell(.heard(out[i].snr, isCut: turns && raw > dB(Self.full)))
                if turns { home = Reach.all.firstIndex { b.level - $0.down <= Self.least } ?? Reach.all.count - 1 }
                patience = blocks + every * 14 / 10
            } else if isStepping {
                home = min(Reach.all.count - 1, home + 1)      // maybe it was the right one, spoilt by turning down
            }
            isStepping = false
        }
        // Not heard when it should have been: perhaps the receiver was carried away from it.
        if blocks > patience { patience = blocks + every; home = max(0, home - 1) }
        idle = c.isIdle ? idle + 1 : 0
        if idle >= 3 { isStepping = false; if at != home { wanted = home } }
        guard turns, wanted != at else { return (out, nil) }
        at = wanted; sinceTurn = 0; idle = 0
        tell(.turned(Reach.all[at].down))
        return (out, Reach.all[at])
    }
}

extension PulseCatcher {
    /// Listens until told otherwise, for everything or for one transmitter in particular. False once the receiver is gone.
    /// For everything, it goes round the `GadgetBand`s if the receiver can, but never in the middle of a transmission.
    static func listen(_ source: RadioSource, for one: Homing?, until over: () -> Bool, burst: (Burst) -> Void, tyre: @escaping (TyreCatcher.Heard) -> Void) -> Bool {
        var catchers: [GadgetBand: PulseCatcher] = [:]
        func catching(_ b: GadgetBand) -> PulseCatcher { catchers[b] ?? { let c = PulseCatcher(centre: b.rawValue, tyre: tyre); catchers[b] = c; return c }() }
        // The caller tuned to 433.92 MHz. One transmitter is followed there.
        var turn = one == nil ? GadgetBand.place.turn : 0, band = GadgetBand.mhz433
        if GadgetBand.turns[turn].band != band, source.tuneToGadgets(GadgetBand.turns[turn].band) { band = GadgetBand.turns[turn].band }
        var next = Date(timeIntervalSinceNow: GadgetBand.turns[turn].seconds), catcher = catching(band)
        defer { if one == nil { GadgetBand.place.turn = turn } }
        if let one { one.begin(turns: source.turn(to: Reach.all[0])) }
        while !over() {
            if one == nil, Date() >= next, catcher.isIdle || Date() >= next + 3 {
                // A band this receiver can't reach is left out.
                for _ in GadgetBand.turns.indices {
                    turn = (turn + 1) % GadgetBand.turns.count
                    let t = GadgetBand.turns[turn]
                    if t.band == band || source.tuneToGadgets(t.band) { band = t.band; break }
                }
                catcher = catching(band); next = Date(timeIntervalSinceNow: GadgetBand.turns[turn].seconds)
            }
            guard let x = source.read() else { return false }
            let found = catcher.process(x)
            guard let one else { found.forEach(burst); continue }
            let (bursts, reach) = one.follow(catcher, found)
            bursts.forEach(burst)
            if let reach { _ = source.turn(to: reach); catcher.restart() }
        }
        return true
    }
}

/// The search for one transmitter, place by place.
struct Hunt: Equatable {
    struct Heard: Equatable { var strength: Float, isCut = false }
    struct Place: Equatable, Identifiable {
        let id: Int
        var name: String
        fileprivate(set) var heard: [Heard] = []
        /// The middle one, because single transmissions stray.
        var strength: Float? {
            let s = heard.map(\.strength).sorted()
            return s.isEmpty ? nil : (s[s.count / 2] + s[(s.count - 1) / 2]) / 2
        }
    }
    /// What the places say so far.
    enum Verdict: Equatable { case waiting, onePlace, clear(Place, by: Float), open(Place, Place, by: Float), tooStrong }

    let key: String
    private(set) var rhythm: Rhythm
    private(set) var places = [Place(id: 1, name: "Place 1")], here = 1
    private(set) var last: Heard?, before: Heard?
    /// What arrives right now, and how far the receiver is turned down, dB.
    var level: Float = 0, down: Float = 0

    init(key: String, rhythm: Rhythm = Rhythm()) { self.key = key; self.rhythm = rhythm }

    mutating func heard(_ h: Heard, at t: Date) {
        rhythm.add(t)
        (before, last) = (last, h)
        if let i = places.firstIndex(where: { $0.id == here }) { places[i].heard.append(h) }
    }
    /// The receiver is somewhere new. Where nothing was heard yet, that place is used.
    mutating func move() {
        if let i = places.firstIndex(where: { $0.id == here }), places[i].heard.isEmpty { return }
        if let empty = places.first(where: { $0.heard.isEmpty }) { here = empty.id; return }
        let id = (places.map(\.id).max() ?? 0) + 1
        places.append(Place(id: id, name: "Place \(id)")); here = id
    }
    mutating func goBack(to id: Int) { if places.contains(where: { $0.id == id }) { here = id } }
    mutating func rename(_ id: Int, _ name: String) { if let i = places.firstIndex(where: { $0.id == id }) { places[i].name = name } }
    mutating func startAgain() { self = Hunt(key: key, rhythm: rhythm) }

    /// Less than this can come from a hand that moved or a door that opened.
    static let enough: Float = 6
    var verdict: Verdict {
        guard let last else { return .waiting }
        if last.isCut { return .tooStrong }
        let known = places.filter { $0.strength != nil }.sorted { $0.strength! > $1.strength! }
        guard known.count > 1 else { return .onePlace }
        let by = known[0].strength! - known[1].strength!
        return by >= Self.enough ? .clear(known[0], by: by) : .open(known[0], known[1], by: by)
    }
}
