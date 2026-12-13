import Accelerate
import Foundation

/// Listens to a transmitter that ticks once a second, and reads the time if it is DCF77, the one near Frankfurt that
/// sets radio clocks. Its strength drops at every second, for 0.1 s to say zero and 0.2 s to say one, and a minute
/// of that spells out time and date.
///
/// Nothing is decided bit by bit. Every second only makes some times more likely than others, and that adds up over
/// the minutes, so the time can be read long before a single minute has come through without a mistake.
final class TimeSignal: Decoder {
    /// What has been received so far, for the display. Sent once a second.
    struct State: Equatable {
        /// The last minute, oldest second first: strength in steps of 20 ms, 0 to 1. Rows begin with the second once that is known.
        var rows: [[Float]] = []
        /// Which second of the minute the last row is.
        var second: Int?
        /// How clearly something happens once a second, compared with chance. From about 6 on, it's no accident.
        var ticks: Float = 0
        /// Seconds listened to.
        var heard = 0
        /// The time at the last full minute, once it's certain.
        var time: Date?
    }

    private let emit: (Decoded) -> Void
    private let coded: Bool
    static let rate = 100, longest = 600         // samples a second; seconds kept

    /// The carrier, every 10 ms, its frequency at zero.
    private var re: [Float] = [], im: [Float] = []
    private var dropped = 0                      // samples no longer kept
    private var usual: Float = 0                 // strength, for recognising clicks
    private(set) var state = State()
    /// The sample at which a minute begins, and which one. Counted from the first sample ever.
    private var minute: (at: Int, time: Date)?

    /// `coded` is for DCF77. Others are only looked at.
    init(coded: Bool = true, emit: @escaping (Decoded) -> Void) { self.coded = coded; self.emit = emit }

    /// Ten milliseconds hold exactly seven waves of the 700 Hz that a carrier is heard as.
    private static let waves: ([Float], [Float]) = {
        let a = (0..<Rate.block / 16).map { 2 * Double.pi * 700 * Double($0) / Rate.audio }
        return (a.map { Float(cos($0)) }, a.map { Float(-sin($0)) })
    }()

    func process(_ d: Demodulator, at time: Date) { feed(vDSP.dot(d.plain, Self.waves.0), vDSP.dot(d.plain, Self.waves.1)) }

    func feed(_ x: Float, _ y: Float) {
        // Switches and lightning crackle far above any carrier down here. Cut to size, a click spoils no more than its own moment.
        var size: Float = 1
        if coded {
            let strength = (x * x + y * y).squareRoot()
            if usual == 0 { usual = strength }
            if strength > 3 * usual { size = 3 * usual / strength }
            usual += 0.02 * (strength * size - usual)
        }
        re.append(x * size); im.append(y * size)
        let now = dropped + re.count
        if let m = minute, now >= m.at {
            let late = (now - m.at) / (60 * Self.rate)
            state.time = m.time.addingTimeInterval(Double(late) * 60)
            emit(.clock(state.time!))
            minute = (m.at + (late + 1) * 60 * Self.rate, m.time.addingTimeInterval(Double(late + 1) * 60))
        }
        guard now % Self.rate == 0, re.count >= 5 * Self.rate else { return }
        if re.count > Self.longest * Self.rate { let n = 60 * Self.rate; re.removeFirst(n); im.removeFirst(n); dropped += n }
        study()
        emit(.ticking(state))
    }

    // MARK: From samples to seconds

    private func study() {
        let rate = Self.rate
        var (level, noise) = coded ? steady() : strength()
        state.heard = (dropped + re.count) / rate

        // Lay all seconds on top of each other. Whatever comes once a second adds up, and noise doesn't.
        let seconds = level.count / rate
        var fold = [Float](repeating: 0, count: rate)
        for i in 0..<seconds * rate { fold[i % rate] += level[i] / Float(seconds) }
        func mean(_ from: Int) -> Float { (0..<10).reduce(Float(0)) { $0 + fold[(from + $1 + 2 * rate) % rate] } / 10 }
        let steps = (0..<rate).map { mean($0 - 10) - mean($0) }       // how much it drops at each point; the others begin with a beep
        let begin = steps.indices.max { coded ? steps[$0] < steps[$1] : abs(steps[$0]) < abs(steps[$1]) }!
        state.ticks = abs(steps[begin]) / (max(noise, 1e-9) * (2 / Float(10 * seconds)).squareRoot())
        let certain = state.ticks > 6 && steps[begin].magnitude > 0.02, first = certain ? begin : 0

        // Whole seconds only, the last of them complete.
        let count = (level.count - first) / rate
        func row(_ s: Int) -> [Float] { stride(from: 0, to: rate, by: 2).map { k in let i = first + s * rate + k; return max(0, min(1, (level[i] + level[i + 1]) / 2 / 1.25)) } }
        state.rows = (max(0, count - 60)..<count).map(row)
        state.second = nil
        guard coded, certain, steps[begin] > 0.25, count >= 30 else { return }
        level.removeFirst(first)
        read(level, noise: noise, seconds: count, from: dropped + first)
    }

    /// Strength along the carrier's own phase, 1 on average, and how much it scatters. Noise across the phase falls away.
    /// That needs a carrier that holds still, which it does on long waves.
    private func steady() -> ([Float], Float) {
        // The receiver may be off by a fraction of a hertz, so look for the line first.
        let n = re.count, part = min(n, 4_096)
        var best = (power: -Float.infinity, hz: 0.0)
        func line(_ hz: Double) -> Float {
            let z = turned(hz, (n - part)..<n)
            let x = vDSP.sum(z.re), y = vDSP.sum(z.im)
            return x * x + y * y
        }
        let width = Double(Self.rate) / Double(part)
        for k in stride(from: -2.0, through: 2.0, by: width / 2) { let p = line(k); if p > best.power { best = (p, k) } }
        for k in stride(from: best.hz - width / 2, through: best.hz + width / 2, by: width / 12) { let p = line(k); if p > best.power { best = (p, k) } }

        let z = turned(best.hz, 0..<n)
        var level = [Float](repeating: 0, count: n), across = level
        let span = 4 * Self.rate
        for from in stride(from: 0, to: n, by: Self.rate) {
            let to = min(n, from + Self.rate), a = max(0, from - span), b = min(n, to + span)
            let x = vDSP.mean(z.re[a..<b]), y = vDSP.mean(z.im[a..<b]), size = max((x * x + y * y).squareRoot(), 1e-12)
            for i in from..<to { level[i] = (z.re[i] * x + z.im[i] * y) / size / size; across[i] = (z.im[i] * x - z.re[i] * y) / size / size }
        }
        return (level, vDSP.rootMeanSquare(across))
    }
    private func turned(_ hz: Double, _ r: Range<Int>) -> IQ {
        let step = -2 * Double.pi * hz / Double(Self.rate), n = r.count
        let angle = r.map { Float(remainder(step * Double($0), 2 * .pi)) }
        let c = vForce.cos(angle), s = vForce.sin(angle), x = Array(re[r]), y = Array(im[r])
        var out = IQ(re: c, im: c)
        vDSP_vmmsb(x, 1, c, 1, y, 1, s, 1, &out.re, 1, vDSP_Length(n))
        vDSP_vmma(x, 1, s, 1, y, 1, c, 1, &out.im, 1, vDSP_Length(n))
        return out
    }

    /// Plain strength, for short waves, where a carrier trembles on its way. 0.8 is what it reaches now and then.
    private func strength() -> ([Float], Float) {
        var level = vDSP.hypot(re, im)
        for from in stride(from: 0, to: level.count, by: 10 * Self.rate) {
            let r = from..<min(level.count, from + 10 * Self.rate), top = level[r].sorted()[r.count * 95 / 100]
            for i in r { level[i] *= 0.8 / max(top, 1e-12) }
        }
        let mean = vDSP.mean(level)
        return (level, (vDSP.meanSquare(level) - mean * mean).squareRoot())
    }

    // MARK: From seconds to the time

    /// Every second gets two numbers: how much speaks for a drop at all, and for a long one. They are logarithms of odds, so they can be added.
    private func read(_ level: [Float], noise: Float, seconds: Int, from start: Int) {
        let deep: Float = 0.85, full: Float = 1.12       // how far it drops, and the strength in between, with 1 as the average
        let spread = max(noise, 0.05) * max(noise, 0.05) / 10 / (full * deep * full * deep)
        func odds(_ a: Int) -> Float { let m = (full - (a..<a + 10).reduce(Float(0)) { $0 + level[$1] } / 10) / (full * deep); return max(-12, min(12, (m - 0.5) / spread)) }
        let any = (0..<seconds).map { odds($0 * Self.rate) }, long = (0..<seconds).map { odds($0 * Self.rate + 10) }

        // The last second of a minute has no drop, and some bits are always the same.
        let starts = (0..<60).map { o -> Float in       // o is the second of the minute the first row is
            var sum: Float = 0
            for s in 0..<seconds {
                let k = (s + o) % 60
                sum += k == 59 ? -any[s] - max(0, long[s]) : any[s]
                if k == 0 { sum -= long[s] } else if k == 20 { sum += long[s] }
            }
            return sum
        }
        let o = starts.indices.max { starts[$0] < starts[$1] }!
        guard starts[o] - (starts.indices.filter { $0 != o }.map { starts[$0] }.max()!) > 12 else { return }
        state.second = (seconds - 1 + o) % 60

        // What was heard in each minute, as odds for each of its bits. Each minute announces the next one.
        let minutes = (seconds + o + 59) / 60
        var bits = [[Float]](repeating: [Float](repeating: 0, count: 60), count: minutes)
        for s in 0..<seconds { bits[(s + o) / 60][(s + o) % 60] = long[s] }
        func fit(_ v: [Int8], _ at: Int, _ b: [Float]) -> Float { v.indices.reduce(Float(0)) { $0 + (v[$1] == 1 ? b[at + $1] : -b[at + $1]) / 2 } }

        // Try all 1440 times of day. The minutes have to count up correctly.
        let m = bits.map { b in Self.minutes.map { fit($0, 21, b) } }, h = bits.map { b in Self.hours.map { fit($0, 29, b) } }
        var scores = (0..<1_440).map { t in (0..<minutes).reduce(Float(0)) { $0 + m[$1][(t + $1) % 60] + h[$1][(t + $1) / 60 % 24] } }
        let t = scores.indices.max { scores[$0] < scores[$1] }!, top = scores[t]
        scores[t] = -.infinity
        guard top - scores.max()! > 9 else { return }

        // Then every day of the century. If midnight passes meanwhile, the later minutes belong to the next day.
        var days = [[Float]](repeating: [Float](repeating: 0, count: 60), count: 2), zone: Float = 0
        for k in 0..<minutes { days[(t + k) / 1_440] = vDSP.add(days[(t + k) / 1_440], bits[k]); zone += bits[k][17] - bits[k][18] }
        var day = 0, first = -Float.infinity, second = first
        let crosses = t + minutes > 1_440
        for d in 0..<Self.dates.count - 1 {
            let f = fit(Self.dates[d], 36, days[0]) + (crosses ? fit(Self.dates[d + 1], 36, days[1]) : 0)
            if f > first { (day, first, second) = (d, f, first) } else if f > second { second = f }
        }
        guard first - second > 9, abs(zone) > 9 else { return }

        // Minute k of those heard ends at this sample, and the time it announced begins there.
        let begins = Self.century + Double(day) * 86_400 + Double(t) * 60 - (zone > 0 ? 7_200 : 3_600), now = dropped + re.count
        for k in 0... {
            let at = start + ((k + 1) * 60 - o) * Self.rate
            guard at > now else { continue }
            minute = (at, Date(timeIntervalSince1970: begins + Double(k) * 60))
            if at - now > 59 * Self.rate || state.time != nil || k == 0 { break }
            state.time = minute!.time.addingTimeInterval(-60)
            break
        }
    }

    // MARK: The code

    private static let century = 946_684_800.0      // 2000 began, counted from 1970
    private static func digits(_ v: Int, _ n: Int) -> [Int8] { let d = v % 10 | (v / 10) << 4; return (0..<n).map { Int8(d >> $0 & 1) } }
    private static func even(_ b: [Int8]) -> [Int8] { b + [b.reduce(0, +) % 2] }
    // Not in one line: Swift 6.4 then uses the first closure for both.
    private static let minutes = (0..<60).map { even(digits($0, 7)) }
    private static let hours = (0..<24).map { even(digits($0, 6)) }
    /// Day, weekday, month and year for every day from 2000 on.
    private static let dates: [[Int8]] = {
        var out: [[Int8]] = []
        var weekday = 6      // a Saturday
        for year in 0..<100 { for (m, length) in [31, year % 4 == 0 ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31].enumerated() { for day in 1...length {
            out.append(even(digits(day, 6) + digits(weekday, 3) + digits(m + 1, 5) + digits(year, 8)))
            weekday = weekday % 7 + 1
        } } }
        return out
    }()

    /// The 59 bits sent before a minute counted since 1970, for the demo and the tests.
    static func bits(for minute: Int) -> [Int] {
        let date = Date(timeIntervalSince1970: Double(minute) * 60), summer = TimeZone(identifier: "Europe/Berlin")!.isDaylightSavingTime(for: date)
        let local = minute * 60 - Int(century) + (summer ? 7_200 : 3_600), t = local / 60 % 1_440
        var b = [Int](repeating: 0, count: 21)
        b[17] = summer ? 1 : 0; b[18] = 1 - b[17]; b[20] = 1
        return b + (minutes[t % 60] + hours[t / 60] + dates[local / 86_400]).map(Int.init)
    }
}
