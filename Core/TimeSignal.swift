import Accelerate
import Foundation

/// Listens to a transmitter that ticks once a second, and reads the time if it is DCF77, the one near Frankfurt that
/// sets radio clocks. Its strength drops at every second, for 0.1 s to say zero and 0.2 s to say one, and a minute
/// of that spells out time and date.
///
/// Nothing is decided bit by bit. Every second only makes some times more likely than others, and that adds up over
/// the minutes, so the time can be read long before a single minute has come through without a mistake.
///
/// RWM in Moscow sends no time of day, but a long pulse at every minute, and it doubles some pulses to say how far the
/// turning of the Earth has drifted from the atomic clocks.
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
        /// DCF77: how much speaks for a one in each of the seconds shown. Below zero it speaks for a zero.
        var odds: [Float] = []
        /// DCF77: the last whole minute, or the first one while it comes in.
        var minute: Minute?
        /// RWM: how far the Earth is ahead of the atomic clocks, in seconds.
        var earth: Double?
        /// How its seconds lie next to those of this Mac.
        var check: ClockCheck.Result?
        /// Which second of the minute the last row is by this Mac.
        var macSecond: Int?
        /// Read from a recording, which doesn't know the moment of each sample. So there is nothing to compare with this Mac's clock.
        var isRecorded = false
    }
    /// What one minute said, as odds for a one, and which time that was once it's certain.
    struct Minute: Equatable {
        var odds: [Float?]
        var announces: Date?
        /// Whether it said that this is summer time.
        var isSummer = false
        /// What each second should have said, and what it did say. Nil is too weak to tell.
        func bit(_ second: Int) -> (heard: Int?, right: Int?) {
            (odds[second].flatMap { abs($0) < 1 ? nil : $0 > 0 ? 1 : 0 }, announces.flatMap { second < 59 ? TimeSignal.bits(for: Int($0.timeIntervalSince1970 / 60), isSummer: isSummer)[second] : nil })
        }
        /// How many of the bits that carry time and date were misheard.
        var mistakes: Int { announces == nil ? 0 : (21...58).count { s in let b = bit(s); return odds[s] != nil && b.heard != b.right } }
    }
    /// A number in the code: each second that says one adds its weight. Most are followed by a check that makes the count of ones even.
    struct Part { let name: String, from: Int, weights: [Int]; var check: Int? }
    static let parts = [Part(name: "Minute", from: 21, weights: [1, 2, 4, 8, 10, 20, 40], check: 28), Part(name: "Hour", from: 29, weights: [1, 2, 4, 8, 10, 20], check: 35),
                        Part(name: "Day", from: 36, weights: [1, 2, 4, 8, 10, 20]), Part(name: "Weekday", from: 42, weights: [1, 2, 4]),
                        Part(name: "Month", from: 45, weights: [1, 2, 4, 8, 10]), Part(name: "Year", from: 50, weights: [1, 2, 4, 8, 10, 20, 40, 80], check: 58)]

    enum Station {
        case dcf77, rwm, other
        init(hz: Double) { self = abs(hz - 77_500) < 200 ? .dcf77 : BandPlan.landmark(near: hz)?.name.hasPrefix("RWM") == true ? .rwm : .other }
    }
    /// What RWM sends in each half hour, by the minute.
    static let programme: [(from: Int, to: Int, name: String)] = [(0, 8, "Steady carrier"), (8, 9, "Nothing"), (9, 10, "Its name in Morse code"), (10, 20, "A pulse every second"), (20, 30, "Ten pulses a second")]

    private let emit: (Decoded) -> Void
    private let station: Station
    private var coded: Bool { station == .dcf77 }
    static let rate = 100                        // samples a second
    /// Seconds kept. What RWM sends changes every ten minutes.
    private var longest: Int { coded ? 600 : 180 }

    /// The carrier, every 10 ms, its frequency at zero.
    private var re: [Float] = [], im: [Float] = []
    private var dropped = 0                      // samples no longer kept
    private var usual: Float = 0                 // strength, for recognising clicks
    private(set) var state = State()
    /// The sample at which a minute begins, and which one. Counted from the first sample ever.
    private var minute: (at: Int, time: Date)?
    /// Up to which sample the station was heard, and for how many seconds more the time is told. Tests shorten that.
    private var sure = 0
    var patience = 120
    private var check = ClockCheck()

    init(_ station: Station = .dcf77, emit: @escaping (Decoded) -> Void) { self.station = station; self.emit = emit }

    /// Ten milliseconds hold exactly seven waves of the 700 Hz that a carrier is heard as.
    private static let waves: ([Float], [Float]) = {
        let a = (0..<Rate.block / 16).map { 2 * Double.pi * 700 * Double($0) / Rate.audio }
        return (a.map { Float(cos($0)) }, a.map { Float(-sin($0)) })
    }()

    func process(_ d: Demodulator, at time: Date) {
        let x = d.plain, n = x.count / 4
        let parts = (0..<4).map { k in let r = k * n..<(k + 1) * n; return (re: vDSP.dot(x[r], Self.waves.0[r]), im: vDSP.dot(x[r], Self.waves.1[r])) }
        if let b = check.hear(parts, at: time) { emit(.beat(b)) }
        feed(parts.reduce(0) { $0 + $1.re }, parts.reduce(0) { $0 + $1.im })
    }

    /// The same from the sound of a recording, where the carrier is heard at 700 Hz as well.
    static func read(_ sound: [Float], rate: Double, station: Station) -> State {
        let t = TimeSignal(station) { _ in }, n = Int(rate) / Self.rate
        let a = (0..<n).map { 2 * Double.pi * 700 * Double($0) / rate }, c = a.map { Float(cos($0)) }, s = a.map { Float(-sin($0)) }
        for i in stride(from: 0, through: sound.count - n, by: n) { let x = sound[i..<i + n]; t.feed(vDSP.dot(x, c), vDSP.dot(x, s)) }
        var state = t.state
        state.isRecorded = true
        return state
    }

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
        let now = dropped + re.count, isHeard = now - sure <= patience * Self.rate
        // The samples go on counting the minutes, but without the station nobody sends them any more.
        if !isHeard, state.time != nil { state.time = nil; state.minute = nil }
        if let m = minute, now >= m.at {
            let late = (now - m.at) / (60 * Self.rate)
            if isHeard { state.time = m.time.addingTimeInterval(Double(late) * 60); emit(.clock(state.time!)) }
            minute = (m.at + (late + 1) * 60 * Self.rate, m.time.addingTimeInterval(Double(late + 1) * 60))
        }
        guard now % Self.rate == 0, re.count >= 5 * Self.rate else { return }
        if re.count > longest * Self.rate { let n = 60 * Self.rate; re.removeFirst(n); im.removeFirst(n); dropped += n }
        study()
        state.check = check.result(falls: station == .dcf77 ? true : station == .rwm ? false : nil)
        emit(.ticking(state))
    }

    // MARK: From samples to seconds

    private func study() {
        let rate = Self.rate
        var (level, noise) = coded ? steady() : strength()
        state.heard = (dropped + re.count) / rate
        // Once the time is known, so is where each second drops. In the last minute all but one should; in noise half of them seem to.
        // The rest of the second has to be stronger, because with nothing at all everything is low.
        if let m = minute, stride(from: m.at - dropped - rate, through: 0, by: -rate).lazy.filter({ $0 + 95 <= level.count }).prefix(60).filter({
            let low = vDSP.mean(level[$0..<$0 + 10])
            return low < 0.64 && vDSP.mean(level[$0 + 25..<$0 + 95]) > low + 0.2
        }).count > 45 { sure = dropped + re.count }

        // Lay all seconds on top of each other. Whatever comes once a second adds up, and noise doesn't.
        let seconds = level.count / rate
        var fold = [Float](repeating: 0, count: rate)
        for i in 0..<seconds * rate { fold[i % rate] += level[i] / Float(seconds) }
        func mean(_ from: Int) -> Float { (0..<10).reduce(Float(0)) { $0 + fold[(from + $1 + 2 * rate) % rate] } / 10 }
        let steps = (0..<rate).map { mean($0 - 10) - mean($0) }       // how much it drops at each point; the others begin with a beep
        let begin = steps.indices.max { a, b in
            switch station { case .dcf77: steps[a] < steps[b]; case .rwm: steps[a] > steps[b]; case .other: abs(steps[a]) < abs(steps[b]) }
        }!
        state.ticks = abs(steps[begin]) / (max(noise, 1e-9) * (2 / Float(10 * seconds)).squareRoot())
        let certain = state.ticks > 6 && steps[begin].magnitude > 0.02, first = certain ? begin : 0

        // Whole seconds only, the last of them complete.
        let count = (level.count - first) / rate
        func row(_ s: Int) -> [Float] { stride(from: 0, to: rate, by: 2).map { k in let i = first + s * rate + k; return max(0, min(1, (level[i] + level[i + 1]) / 2 / 1.25)) } }
        state.rows = (max(0, count - 60)..<count).map(row)
        state.second = nil; state.odds = []
        state.macSecond = check.start.map { Int(($0 + Double(dropped + first + (count - 1) * rate) / Double(rate)).rounded()) % 60 }
        if station == .rwm, certain { level.removeFirst(first); pulses(level, seconds: count) }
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

    // MARK: Long and double pulses

    /// Finds the pulse of half a second that begins each minute, and in the minute after it the pulses that come twice.
    private func pulses(_ level: [Float], seconds: Int) {
        func mean(_ s: Int, _ from: Int, _ to: Int) -> Float { vDSP.mean(level[(s * 100 + from)..<(s * 100 + to)]) }
        guard seconds >= 10 else { return }
        // Away from the edges, because the second may be found some hundredths late.
        let long = (0..<seconds).map { mean($0, 13, 45) - mean($0, 60, 95) }
        var marks = [Float](repeating: -1, count: 60)
        for k in 0..<60 { let all = stride(from: k, to: seconds, by: 60).map { long[$0] }; if !all.isEmpty { marks[k] = all.reduce(0, +) / Float(all.count) } }
        let best = marks.indices.max { marks[$0] < marks[$1] }!
        guard marks[best] > 0.35, marks[best] > 2 * marks.indices.filter({ $0 != best }).map({ marks[$0] }).max()! else { return }
        state.second = (seconds - 1 - best + 60) % 60

        // For ten minutes there are ten short pulses a second. Those say nothing.
        guard seconds >= 60, (0..<seconds).reduce(Float(0), { $0 + mean($1, 1, 9) }) / Float(seconds) > 0.5 else { return }
        func isDouble(_ second: Int) -> Bool? {
            let all = stride(from: (best + second) % 60, to: seconds, by: 60).map { mean($0, 21, 29) - (mean($0, 12, 19) + mean($0, 32, 50)) / 2 }
            return all.isEmpty ? nil : all.reduce(0, +) / Float(all.count) > 0.35
        }
        /// They are counted from the first one on. Gaps mean that something was misheard.
        func count(_ r: ClosedRange<Int>) -> Int? {
            let all = r.compactMap(isDouble), n = all.prefix { $0 }.count
            return all.count == r.count && !all.dropFirst(n).contains(true) ? n : nil
        }
        guard let a = count(1...8), let b = count(9...16), let c = count(21...24), let d = count(31...34), a == 0 || b == 0, c == 0 || d == 0 else { return }
        state.earth = Double((a - b) * 5 + c - d) / 50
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
        state.odds = Array(long.suffix(60))
        // The last whole minute. Without one, as much as there is of the first.
        let whole = max(0, (seconds + o) / 60 - 1)
        state.minute = Minute(odds: (0..<60).map { k in let s = whole * 60 + k - o; return s >= 0 && s < seconds ? long[s] : nil })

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
        // The minutes before would do for this also when nothing drops any more.
        guard any.suffix(60).reduce(0, +) > 0 else { return }

        // Minute k of those heard ends at this sample, and the time it announced begins there.
        let begins = Self.century + Double(day) * 86_400 + Double(t) * 60 - (zone > 0 ? 7_200 : 3_600), now = dropped + re.count
        sure = now
        state.minute!.announces = Date(timeIntervalSince1970: begins + Double(whole) * 60); state.minute!.isSummer = zone > 0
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

    /// The 59 bits sent before a minute counted since 1970. What the station says about summer time counts more than what the Mac knows.
    /// All zero outside this century, because anybody can send anything.
    static func bits(for minute: Int, isSummer: Bool? = nil) -> [Int] {
        let summer = isSummer ?? TimeZone(identifier: "Europe/Berlin")!.isDaylightSavingTime(for: Date(timeIntervalSince1970: Double(minute) * 60))
        let local = minute * 60 - Int(century) + (summer ? 7_200 : 3_600)
        guard local >= 0, local / 86_400 < dates.count else { return [Int](repeating: 0, count: 59) }
        let t = local / 60 % 1_440
        var b = [Int](repeating: 0, count: 21)
        b[17] = summer ? 1 : 0; b[18] = 1 - b[17]; b[20] = 1
        return b + (minutes[t % 60] + hours[t / 60] + dates[local / 86_400]).map(Int.init)
    }
}
