import Accelerate
import Foundation

/// Puts the seconds of a time signal next to those of this Mac.
///
/// What a receiver delivers comes over USB in portions, so a single one says little about when it was received. But none
/// comes early. Counting samples and keeping the earliest arrival of the last seconds gives a ruler that is right to
/// about a millisecond.
struct ClockCheck {
    /// What the two clocks say. Times are in seconds, and zero is where a second of this Mac begins.
    struct Result: Equatable {
        /// When the station's second begins here, −0.5 to 0.5. What the app's filters hold back is taken off already.
        var late: Double
        /// How far single marks are from that, typically.
        var scatter: Double
        /// The latest seconds, one on top of the other, and the usual one: strength in steps of `step`, beginning at `from`.
        var from: Double, pulses: [[Float]], usual: [Float]
        /// Ten marks a second, all alike: only the tenth of a second can be compared.
        var isTenth = false
        /// Whether the carrier gets weaker at the second, instead of stronger.
        var falls: Bool
    }
    /// A short piece of what is received, for a display that runs along. The strength is given every 5 ms.
    struct Beat: Equatable { var time: Date, strength: [Float]; static let step = 0.005 }

    static let step = 0.0025, rate = 400
    /// The filters that cut out the carrier hold everything back by this much. They treat all frequencies alike, so it's exact.
    static let held = 96 / Rate.radio + 256 / Rate.audio
    private static let longest = 30

    /// Strength around every moment, 10 ms taken together, which holds whole waves of the 700 Hz that a carrier is heard as.
    private var level: [Float] = []
    private var dropped = 0, blocks = 0, told = 0
    private var last: [(re: Float, im: Float)] = []
    /// The earliest arrival in each of the last seconds, compared with the count of samples.
    private var earliest: [Double] = [], now = Double.infinity

    /// The time by this Mac at which the first sample ever was received.
    var start: Double? { let e = earliest.min() ?? now; return e.isFinite ? e - Self.held : nil }

    /// One block of 10 ms in four parts, received completely at `time`. Returns a piece for the display ten times a second.
    mutating func hear(_ parts: [(re: Float, im: Float)], at time: Date) -> Beat? {
        blocks += 1
        now = min(now, time.timeIntervalSince1970 - Double(blocks) / 100)
        for p in parts {
            last.append(p)
            if last.count > 4 { last.removeFirst() }
            level.append(hypot(last.reduce(0) { $0 + $1.re }, last.reduce(0) { $0 + $1.im }))
        }
        if blocks % 100 == 0 {
            // Samples were lost, or somebody set the clock.
            if let e = earliest.min(), abs(now - e) > 0.012 { earliest = []; dropped += level.count; level = []; told = dropped }
            earliest.append(now); now = .infinity
            if earliest.count > 10 { earliest.removeFirst() }
            let much = level.count - (Self.longest + 2) * Self.rate
            if much > 0 { level.removeFirst(much); dropped += much }
        }
        guard blocks % 10 == 0, let start else { return nil }
        defer { told = dropped + level.count }
        let new = Array(level.suffix(dropped + level.count - told))
        return Beat(time: Date(timeIntervalSince1970: start + moment(told)), strength: stride(from: 0, to: new.count - 1, by: 2).map { (new[$0] + new[$0 + 1]) / 2 })
    }
    /// The middle of what went into this strength, in seconds since the first sample.
    private func moment(_ i: Int) -> Double { Double(i + 1) * Self.step - 0.005 }

    /// Nil as long as there are no clear marks. `falls` says whether the carrier gets weaker at each second, if that's known.
    func result(falls: Bool?) -> Result? {
        let rate = Self.rate, half = rate / 2
        guard let start, !level.isEmpty else { return nil }
        // The seconds of this Mac, each with half a second before and after it.
        let end = start + moment(dropped + level.count - 1) - 0.51, begin = start + moment(dropped) + 0.51
        guard end > begin else { return nil }
        let whole = stride(from: end.rounded(.down), through: max(begin, end - Double(Self.longest)), by: -1).map { $0 }.reversed()
        func index(_ second: Double) -> Int { Int(((second - start - moment(0)) / Self.step).rounded()) }
        let seconds = whole.compactMap { s -> ArraySlice<Float>? in let i = index(s) - dropped; return i >= half && i + half <= level.count ? level[(i - half)..<(i + half)] : nil }.map(Array.init)
        guard seconds.count >= 5, let some = whole.last else { return nil }
        let rest = start + moment(index(some)) - some       // the samples don't lie exactly on the seconds

        // A click in one of them doesn't change the one in the middle.
        func median(_ x: [Float]) -> Float { x.sorted()[x.count / 2] }
        let usual = (0..<rate).map { k in median(seconds.map { $0[k] }) }
        func mean(_ x: [Float], _ r: ClosedRange<Int>) -> Float { r.reduce(Float(0)) { $0 + x[($1 + 2 * rate) % rate] } / Float(r.count) }
        func rise(_ x: [Float], _ k: Int) -> Float { mean(x, k + 3...k + 5) - mean(x, k - 8...k - 3) }
        let rises = (0..<rate).map { rise(usual, $0) }, top = usual.max()!
        var best = rises.indices.max { a, b in falls.map { $0 ? rises[a] > rises[b] : rises[a] < rises[b] } ?? (abs(rises[a]) < abs(rises[b])) }!
        let down = rises[best] < 0, sign: Float = down ? -1 : 1, much = sign * rises[best]
        guard much > 0.2 * top else { return nil }
        // Is it there in each of them, or did a few make it up?
        let each = seconds.map { sign * rise($0, best) }, middle = median(each), spread = median(each.map { abs($0 - middle) })
        guard middle > 8 * 1.9 * spread / Float(each.count).squareRoot() else { return nil }

        // RWM sends ten pulses a second for ten minutes. The one that begins the second is twice as long.
        let tenths = (0..<10).map { (best + $0 * rate / 10) % rate }
        let isMany = tenths.count { sign * rises[$0] > 0.5 * much } >= 8
        var isTenth = false
        if isMany {
            let tails = tenths.map { sign * mean(usual, $0 + 11...$0 + 13) }.enumerated().sorted { $0.element > $1.element }
            if tails[0].element - tails[1].element > 0.4 * much { best = tenths[tails[0].offset] } else { isTenth = true; best = tenths.min { abs($0 - half) < abs($1 - half) }! }
        }
        /// Where it's halfway between before and after.
        func edge(_ x: [Float]) -> Double? {
            let before = sign * mean(x, best - 12...best - 5), after = sign * mean(x, best + 3...best + (isMany ? 5 : 20)), middle = (before + after) / 2
            func v(_ k: Int) -> Float { sign * x[(k + rate) % rate] - middle }
            guard after > before, let k = (best - 6...best + 6).filter({ v($0) <= 0 && v($0 + 1) > 0 }).min(by: { abs($0 - best) < abs($1 - best) }) else { return nil }
            return (Double(k - half) + Double(v(k) / (v(k) - v(k + 1)))) * Self.step + rest
        }
        guard let late = edge(usual) else { return nil }
        let single = seconds.compactMap(edge).map { Float(abs($0 - late)) }
        let from = max(0, Int((min(-0.06, late - 0.04) - rest) / Self.step) + half), to = min(rate - 1, Int((max(0.16, late + 0.12) - rest) / Self.step) + half)
        let full = max(mean(usual, best + 3...best + 5), mean(usual, best - 8...best - 5))
        func cut(_ x: [Float]) -> [Float] { x[from...to].map { min(1.6, $0 / full) } }
        // Those without a mark are from before it began.
        let marked = zip(seconds, each).filter { $0.1 > middle / 3 }.map(\.0)
        return Result(late: late, scatter: single.isEmpty ? 0 : Double(median(single)) * 1.5, from: Double(from - half) * Self.step + rest, pulses: marked.map(cut), usual: cut(usual), isTenth: isTenth, falls: down)
    }

    /// How long a signal travels, in seconds. Long waves follow the ground. Short waves go up to the ionosphere, about
    /// 300 km high, and come down again after 3,500 km at most.
    static func way(_ kilometres: Double, hz: Double) -> Double {
        guard hz > 3e6 else { return kilometres / 299_792 }
        let hops = max(1, (kilometres / 3_500).rounded(.up)), side = kilometres / hops / 2
        return 2 * hops * (side * side + 90_000).squareRoot() / 299_792
    }
}
