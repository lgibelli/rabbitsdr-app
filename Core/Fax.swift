import Accelerate
import Foundation

/// Weather maps sent line by line, like a fax: one pitch for white and a lower one for black. A map begins with a tone that changes
/// between the two 300 times a second, then half a minute of black lines with a short white pulse show where each line begins,
/// and the same tone with 450 changes a second ends it.
final class Fax: Decoder {
    struct State: Equatable {
        enum Step { case waiting, beginning, drawing }
        var step = Step.waiting, lines = 0
    }

    /// Two values for each millisecond are enough to find everything but the points of the picture.
    private static let rate = 24_000.0, fine = 12, coarse = 2_000.0
    /// Shorter pieces aren't worth keeping.
    static let least = 120
    private static let most = 3_200

    private struct Sheet {
        /// In samples: where the first line begins, and how long each is.
        var start: Double, each: Double
        var black: Double, white: Double, width: Int
        /// Somebody tuned in halfway, so nobody knows where the edge of the paper is.
        var isLate = false
        var rows: [UInt8] = [], lines = 0, began: Date, id = UUID()
        /// For each line: how much of it was noise, and whether it's part of the tone at the end.
        var noise: [Float] = [], isEnd: [Bool] = []
        /// A pitch further than this from the middle between black and white is noise.
        var limit: Double { max((white - black) * 0.8, (white - black) / 2 + 250) }
        /// Noise alone strays that far for a share of the time that depends on the limit: measured, 14 % at the swing of the German
        /// maps and 16 % at 400 Hz to each side. A map that can still be made out stays below nine tenths of that.
        var noisy: Float { Float(0.92 * (1 - limit / hypot(limit, 325))) }
    }

    /// The white pulses that say where lines begin, followed one by one.
    private struct Pulses {
        let each: Double, pulse: Double, ground: Double
        /// Where they were, and where the next one should be, in samples.
        var found: [Double] = [], next: Double, missed = 0
        var black: Double { min(pulse, ground) }
        var white: Double { max(pulse, ground) }
    }

    static let mode = "Weather fax"
    private let emit: (Decoded) -> Void, title: (Date) -> String?, joins: Bool
    private let mixer = Mixer(shift: 1_900, rate: Rate.audio)
    private let filters = (FIR(lowpass(cutoff: 1_100, rate: Rate.audio, taps: 97), by: 2), FIR(lowpass(cutoff: 1_100, rate: Rate.audio, taps: 97), by: 2))
    private var rest: [Float] = [], last: (Float, Float) = (0, 0)
    /// From each sample to the next: how far the signal turned, weighted by its strength, as two parts of a complex number.
    /// Their sums over any stretch give its pitch, with loud moments counting more than faint ones.
    private var across: [Float] = [], along: [Float] = []
    /// The pitch around 1,900 Hz, `coarse` values a second. Both begin at sample `first`, counted from the beginning of reception.
    private var pitch: [Float] = [], first = 0
    private var looked = 0, tone: (width: Int, until: Int)?, pulses: Pulses?
    private var sheet: Sheet?, shownAt = 0
    private let drawing = DispatchQueue(label: "fax", qos: .utility), lock = NSLock()
    private var isDrawing = false, now = State()

    /// `joins` also takes up a map that is already being sent. `title` says what is sent at a time.
    init(joins: Bool = true, title: @escaping (Date) -> String? = { _ in nil }, emit: @escaping (Decoded) -> Void) { self.joins = joins; self.title = title; self.emit = emit }

    /// How far it has come, also for other threads.
    var state: State { lock.withLock { now } }

    func process(_ d: Demodulator, at time: Date) { feed(d.plain, at: time) }

    func feed(_ new: [Float], at time: Date) {
        rest += new
        let n = rest.count / (2 * Self.fine) * 2 * Self.fine
        guard n > 0 else { return }
        let x = Array(rest[..<n]); rest.removeFirst(n)
        let z = mixer(IQ(re: x, im: [Float](repeating: 0, count: n))), re = filters.0(z.re), im = filters.1(z.im), m = re.count
        let lateRe = [last.0] + re.dropLast(), lateIm = [last.1] + im.dropLast()
        last = (re[m - 1], im[m - 1])
        let c = vDSP.subtract(multiplication: (a: im, b: lateRe), multiplication: (c: re, d: lateIm)), a = vDSP.add(multiplication: (a: re, b: lateRe), multiplication: (c: im, d: lateIm))
        across += c; along += a
        for k in stride(from: 0, to: m, by: Self.fine) { pitch.append(atan2(vDSP.sum(c[k..<k + Self.fine]), vDSP.sum(a[k..<k + Self.fine])) * Float(Self.rate / (2 * .pi))) }

        let end = first + across.count
        if end - looked >= Int(Self.rate / 2) { looked = end; look(end, time) }
        draw(end)
        // Ten seconds are enough to find the beginning, and while drawing only the current line is needed.
        let spare = across.count - Int(Self.rate * 11)
        if spare > Int(Self.rate) { let k = spare / Self.fine; across.removeFirst(k * Self.fine); along.removeFirst(k * Self.fine); pitch.removeFirst(k); first += k * Self.fine }
    }

    func finish() { close() }

    // MARK: Finding the beginning and the end

    /// How much of the changes in pitch is a steady alternation at `hz`, from 0 to 1, and how far it goes to each side.
    /// Half a second at a time, because the clock of the sender or of a recording may be a little off.
    static func alternation(_ p: ArraySlice<Float>, _ hz: Double) -> (share: Double, mean: Double, swing: Double) {
        let part = min(900, p.count)
        guard part > 100 else { return (0, 0, 0) }
        let count = p.count / part
        var share = 0.0, mean = 0.0, swing = 0.0
        for k in 0..<count {
            let x = p[(p.startIndex + k * part)..<(p.startIndex + (k + 1) * part)], middle = vDSP.mean(x), flat = vDSP.add(-middle, x), power = Double(vDSP.meanSquare(flat))
            guard power > 1 else { continue }
            var re = 0.0, im = 0.0
            for (i, v) in flat.enumerated() { let w = 2 * .pi * hz * Double(i) / coarse; re += Double(v) * cos(w); im += Double(v) * sin(w) }
            let size = 2 * (re * re + im * im).squareRoot() / Double(part)
            share += size * size / 2 / power; mean += Double(middle); swing += size
        }
        // Averaging over half a millisecond takes a little away.
        let lost = sin(.pi * hz / coarse) / (.pi * hz / coarse), n = Double(count)
        return (share / n, mean / n, swing / n * .pi / 4 / lost)
    }

    private func look(_ end: Int, _ time: Date) {
        guard pitch.count >= 4_000 else { return }
        let recent = pitch.suffix(3_000)
        // A new map also ends the one before, should its end have been lost.
        for (hz, width) in [(300.0, 1_809), (675, 904)] {
            let a = Self.alternation(recent, hz)
            guard a.share > 0.2, a.swing > 70, a.swing < 700, abs(a.mean) < 500 else { continue }
            close()
            tone = (width, end + Int(Self.rate * 50)); pulses = nil
            lock.withLock { now.step = .beginning }
            return
        }
        if sheet != nil {
            if Self.alternation(recent, 450).share > 0.3 { close() }
            return
        }
        if let t = tone, end > t.until { tone = nil; lock.withLock { now.step = .waiting } }
        if pulses == nil, let p = Self.pulses(pitch) {
            let each = p.each * Double(Self.fine)
            pulses = Pulses(each: each, pulse: p.pulse, ground: p.ground, next: Double(first) + p.start * Double(Self.fine))
            lock.withLock { now.step = .beginning }
        }
        if var p = pulses {
            while p.missed < 8, p.next + p.each * 1.1 < Double(end) {
                if let at = follow(p) { p.found.append(at); p.next = at + p.each; p.missed = 0 } else { p.next += p.each; p.missed += 1 }
            }
            pulses = p
            guard p.missed == 8 else { return }
            // They have ended, and not just in a fade, so the map has begun.
            pulses = nil
            // Too few to be the beginning of a map. Without its tone before them, nothing says that one comes.
            guard p.found.count >= 8 else { if tone == nil { lock.withLock { now.step = .waiting } }; return }
            let (start, each) = Self.line(through: p.found, each: p.each), count = ((p.found.last! - start) / each).rounded() + 1
            sheet = Sheet(start: start + count * each, each: each, black: p.black, white: p.white, width: tone?.width ?? 1_809, began: time)
            tone = nil; shownAt = end
            lock.withLock { now = State(step: .drawing) }
        } else if joins, tone == nil, let l = Self.lines(pitch) {
            sheet = Sheet(start: Double(end) - Self.rate * 10, each: Self.rate / 2, black: l.black, white: l.white, width: 1_809, isLate: true, began: time)
            shownAt = end
            lock.withLock { now = State(step: .drawing) }
        }
    }

    /// The exact place of the next pulse, if it's there.
    private func follow(_ p: Pulses) -> Double? {
        let each = Int(p.each) / Self.fine, wide = each / 20, reach = each / 12, at = Int((p.next - Double(first)) / Double(Self.fine)), from = at - reach, size = p.pulse - p.ground
        guard from >= 0, at + each <= pitch.count else { return nil }
        var run = vDSP.sum(pitch[from..<from + wide]), best = (value: -Float.infinity, at: from)
        for k in from..<at + reach { let v = size > 0 ? run : -run; if v > best.value { best = (v, k) }; run += pitch[k + wide] - pitch[k] }
        let pulse = Double(vDSP.mean(pitch[best.at..<best.at + wide])), ground = Double(vDSP.mean(pitch[(best.at + wide + 10)..<min(pitch.count, best.at + each - 10)]))
        guard abs(pulse - p.pulse) < abs(size) * 0.45, abs(ground - p.ground) < abs(size) * 0.25 else { return nil }
        // The middle of what lies beyond the halfway mark is more exact than the best place for a whole pulse.
        let middle = Float(p.pulse + p.ground) / 2, on = (max(0, best.at - 12)..<best.at + wide + 12).filter { (pitch[$0] > middle) == (size > 0) }
        let exact = abs(on.count - wide) < wide / 4 ? Double(on.reduce(0, +)) / Double(on.count) + 0.5 - Double(wide) / 2 : Double(best.at)
        return Double(first) + exact * Double(Self.fine)
    }

    /// Black lines with a short white pulse, or the other way round. Positions are in values of `p`.
    static func pulses(_ p: [Float]) -> (start: Double, each: Double, pulse: Double, ground: Double)? {
        let window = 12_000
        guard p.count >= window else { return nil }
        let x = Array(p.suffix(window)), offset = p.count - window
        var best: (score: Double, at: Int, each: Int, pulse: Double, ground: Double)?
        for each in [1_000, 500, 2_000] {      // 120, 240 and 60 lines a minute
            let rounds = window / each, wide = each / 20
            var mean = [Float](repeating: 0, count: each)
            for k in 0..<rounds { mean = vDSP.add(mean, x[k * each..<(k + 1) * each]) }
            mean = vDSP.divide(mean, Float(rounds))
            let total = Double(vDSP.sum(mean)), twice = mean + mean
            var run = Double(vDSP.sum(twice[0..<wide])), top = (value: 0.0, at: 0)
            for i in 0..<each {
                let d = run / Double(wide) - (total - run) / Double(each - wide)
                if abs(d) > abs(top.value) { top = (d, i) }
                run += Double(twice[i + wide] - twice[i])
            }
            // Every single value should be near the one that belongs there, in the pulses too, although they are short.
            let inside = twice[top.at..<top.at + wide], pulse = Double(vDSP.mean(inside)), ground = (total - pulse * Double(wide)) / Double(each - wide), size = abs(pulse - ground)
            guard size > 140, size < 1_400 else { continue }
            var off = (0.0, 0.0)
            for k in 0..<window {
                let i = (k - top.at + window) % each
                if i < wide { let e = (Double(x[k]) - pulse) / size; off.0 += min(1, e * e) } else { let e = (Double(x[k]) - ground) / size; off.1 += min(1, e * e) }
            }
            let score = 1 - max((off.0 / Double(wide * rounds)).squareRoot(), (off.1 / Double((each - wide) * rounds)).squareRoot())
            if score > 0.5, score > best?.score ?? 0 { best = (score, top.at, each, pulse, ground) }
        }
        return best.map { (Double(offset + $0.at), Double($0.each), $0.pulse, $0.ground) }
    }

    /// A straight line through all pulses gives the beginning of a line and the time between two. Sender and receiver keep time
    /// to a millionth, so the usual time is right unless the pulses clearly say otherwise, as they do in some recordings.
    static func line(through beats: [Double], each: Double) -> (start: Double, each: Double) {
        guard beats.count >= 8 else { return (beats.first ?? 0, each) }
        let k = beats.map { (($0 - beats[0]) / each).rounded() }, n = Double(beats.count), mk = k.reduce(0, +) / n, mb = beats.reduce(0, +) / n
        let wide = k.reduce(0) { $0 + ($1 - mk) * ($1 - mk) }, slope = zip(k, beats).reduce(0) { $0 + ($1.0 - mk) * ($1.1 - mb) } / wide
        let off = (zip(k, beats).reduce(0) { let e = $1.1 - mb - slope * ($1.0 - mk); return $0 + e * e } / n).squareRoot() / wide.squareRoot()
        let isOff = abs(slope - each) > max(5 * off, each * 2e-6)
        let middle = zip(k, beats).map { $1 - $0 * (isOff ? slope : each) }.sorted()[beats.count / 2]
        return (middle, isOff ? slope : each)
    }

    /// A map that is already being sent: two pitches, and each line is almost the same as the one before.
    static func lines(_ p: [Float]) -> (black: Double, white: Double)? {
        let window = 20_000, each = 1_000
        guard p.count >= window + 1_200 else { return nil }
        let x = Array(p.suffix(window)), sorted = x.sorted(), low = Double(sorted[window * 2 / 100]), high = Double(sorted[window * 98 / 100]), size = high - low
        guard size > 200, size < 1_100 else { return nil }
        let flat = vDSP.add(-vDSP.mean(x), x)
        func alike(_ lag: Int) -> Double {
            let a = flat[lag...], b = flat[..<(window - lag)]
            return Double(vDSP.dot(a, b) / max(1, (vDSP.sumOfSquares(a) * vDSP.sumOfSquares(b)).squareRoot()))
        }
        let same = alike(each)
        guard same > 0.35, [870, 930, 1_070, 1_130].allSatisfy({ alike($0) < same / 2 }) else { return nil }
        return (low, high)
    }

    // MARK: Drawing

    private func draw(_ end: Int) {
        guard var s = sheet else { return }
        sheet = nil         // so that the rows aren't copied
        var isOver = false
        while !isOver {
            let from = s.start + Double(s.lines) * s.each, to = from + s.each
            guard to < Double(end) else { break }
            if from >= Double(first) {
                let a = max(0, Int(from) - first), b = min(across.count, Int(to) - first), points = Double(s.width) / s.each, shift = Double(first) - from
                var up = [Float](repeating: 0, count: s.width), on = up
                for i in a..<b { let x = min(s.width - 1, max(0, Int((Double(i) + shift) * points))); up[x] += across[i]; on[x] += along[i] }
                let scale = 255 / (s.white - s.black), toHz = Self.rate / (2 * .pi)
                for x in 0..<s.width { s.rows.append(UInt8(max(0, min(255, (Double(atan2(up[x], on[x])) * toHz - s.black) * scale)))) }
                let part = pitch[min(pitch.count, a / Self.fine)..<min(pitch.count, b / Self.fine)], middle = Float(s.black + s.white) / 2, limit = Float(s.limit)
                s.noise.append(Float(part.count { abs($0 - middle) > limit }) / Float(max(1, part.count)))
                s.isEnd.append(Self.alternation(part, 450).share > 0.2)
            } else { s.rows += [UInt8](repeating: 0, count: s.width); s.noise.append(1); s.isEnd.append(false) }
            s.lines += 1
            // Half a minute of nothing but noise: the sender has gone, or the waves have.
            isOver = s.lines >= Self.most || s.lines > 60 && vDSP.mean(s.noise.suffix(60)) > s.noisy
        }
        sheet = s
        lock.withLock { now.lines = s.lines }
        if isOver { return close() }
        guard end - shownAt > Int(Self.rate * 6), s.lines >= 20, lock.withLock({ !isDrawing }) else { return }
        shownAt = end
        lock.withLock { isDrawing = true }
        let title = title(s.began)
        drawing.async { [self] in
            var p = Self.picture(s, half: true)
            p.progress = min(0.95, Double(s.lines) / 1_400); p.note = (title.map { "\($0), " } ?? "") + "\(s.lines) lines so far"
            emit(.picture(p))
            lock.withLock { isDrawing = false }
        }
    }

    private func close() {
        tone = nil; pulses = nil
        lock.withLock { now = State() }
        guard var s = sheet else { return }
        sheet = nil
        // What has been heard up to here belongs to this map and mustn't be taken for the next.
        first += across.count; across = []; along = []; pitch = []
        let all = s.lines
        // Cut where the noise after it begins. Going back from the end, each line of noise speaks for it, and each line of the map against it.
        var sum: Float = 0, most: Float = 0
        for k in s.noise.indices.reversed() { sum += s.noise[k] - s.noisy; if sum > most { most = sum; s.lines = k } }
        // Where exactly: halfway between how noisy the map is and what follows it, or chance would leave a strip of noise.
        if s.lines > 0, s.lines < all {
            let halfway = (vDSP.mean(s.noise[..<s.lines]) + vDSP.mean(s.noise[s.lines...])) / 2
            sum = 0; most = 0
            for k in s.noise.indices.reversed() { sum += s.noise[k] - halfway; if sum > most { most = sum; s.lines = k } }
        }
        while s.lines > 0, s.isEnd[s.lines - 1] { s.lines -= 1 }
        if s.lines < all, s.lines > 0 { s.lines -= 1 }       // the tone began somewhere in this one
        s.rows.removeLast(s.rows.count - s.lines * s.width)
        // Pulses that were drawn because some before them got lost.
        while s.lines > 0, vDSP.mean(vDSP.integerToFloatingPoint(s.rows[0..<s.width], floatingPointType: Float.self)) < 30 { s.rows.removeFirst(s.width); s.lines -= 1 }
        guard s.lines >= Self.least, Self.holdsTogether(s.rows, s.width) else { return }
        let title = title(s.began)
        drawing.sync {
            var p = Self.picture(s, half: false)
            p.progress = 1; p.note = (title ?? "Weather map") + (s.isLate ? ", without its beginning" : "")
            emit(.picture(p))
        }
    }

    /// In a map, neighbouring lines look alike. In noise they don't.
    static func holdsTogether(_ rows: [UInt8], _ width: Int) -> Bool {
        let lines = rows.count / width
        var same = 0.0, count = 0.0
        for k in stride(from: 0, to: lines - 1, by: 4) {
            let a = vDSP.integerToFloatingPoint(rows[k * width..<(k + 1) * width], floatingPointType: Float.self), b = vDSP.integerToFloatingPoint(rows[(k + 1) * width..<(k + 2) * width], floatingPointType: Float.self)
            let x = vDSP.add(-vDSP.mean(a), a), y = vDSP.add(-vDSP.mean(b), b), size = (vDSP.sumOfSquares(x) * vDSP.sumOfSquares(y)).squareRoot()
            guard size > Float(width) * 20 else { continue }      // an empty line says nothing
            same += Double(vDSP.dot(x, y) / size); count += 1
        }
        return count > 10 && same / count > 0.12
    }

    private static func picture(_ s: Sheet, half: Bool) -> Picture {
        let turn = edge(s.rows, s.width, near: s.isLate ? nil : s.width / 50), step = half ? 2 : 1, width = s.width / step, height = s.lines / step
        var rgb = [UInt8](repeating: 255, count: width * height * 3)
        rgb.withUnsafeMutableBufferPointer { out in s.rows.withUnsafeBufferPointer { rows in
            for y in 0..<height { for x in 0..<width {
                var sum = 0
                // What comes before the edge is the end of the line above.
                for dy in 0..<step { for dx in 0..<step { let i = (y * step + dy) * s.width + x * step + dx + turn; sum += i < rows.count ? Int(rows[i]) : 255 } }
                let v = UInt8(sum / (step * step)), i = (y * width + x) * 3
                out[i] = v; out[i + 1] = v; out[i + 2] = v
            } }
        } }
        return Picture(id: s.id, mode: mode, width: width, height: height, rgb: rgb, progress: 0)
    }

    /// The column where the paper begins: the middle of its margin, a strip that stays white in every line. The pulses are sent about
    /// there, so `near` them it only has to be found exactly. Otherwise it's the strip with the most black right beside it, because
    /// maps have a frame, and of about the usual width.
    static func edge(_ rows: [UInt8], _ width: Int, near: Int? = nil) -> Int {
        let lines = rows.count / width
        guard lines > 0 else { return near ?? 0 }
        var dark = [Double](repeating: 0, count: width)
        let step = max(1, lines / 300), count = Double((lines + step - 1) / step)
        for k in stride(from: 0, to: lines, by: step) { for x in 0..<width where rows[k * width + x] < 128 { dark[x] += 1 / count } }
        let places = near.map { Array(($0 - width / 30)...($0 + width / 30)) } ?? Array(0..<width + width / 4), limit = places.map { dark[($0 + width) % width] }.min()! + 0.012
        var strips: [ClosedRange<Int>] = [], from: Int?
        for x in places {
            if dark[(x + width) % width] <= limit { from = from ?? x; if x == places.last { strips.append(from!...x) } }
            else if let f = from { strips.append(f...(x - 1)); from = nil }
        }
        strips.removeAll { $0.count <= width / 150 }
        let best = strips.max { a, b in
            func worth(_ r: ClosedRange<Int>) -> Double {
                if near != nil { return Double(r.count) }
                let usual = Double(width) * 0.04, left = (1...12).map { dark[(r.lowerBound - $0 + width) % width] }.max()!, right = (1...12).map { dark[(r.upperBound + $0) % width] }.max()!
                return left + right - 0.3 * abs(log(Double(r.count) / usual))
            }
            return worth(a) < worth(b)
        }
        // Without a margin, anything is as good as the next.
        return best.map { ($0.lowerBound + $0.upperBound + 1) / 2 }.map { ($0 + width) % width } ?? near ?? 0
    }

    // MARK: Sending, for the demo and the tests

    /// The brightness sent at a moment, from 0 to 1, for a map that takes `each` seconds for a line. Nil when it's over.
    static func level(at t: Double, lines: Int, width: Int, each: Double, phasing: Double = 28, pixel: (Int, Int) -> Double) -> Double? {
        func alternate(_ hz: Double) -> Double { (t * hz).truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : 0 }
        let drawn = t - 5 - phasing, end = Double(lines) * each, part = (drawn / each) - (drawn / each).rounded(.down)
        if t < 0 { return nil }
        if t < 5 { return alternate(300) }
        if drawn < 0 { return part < 0.05 ? 1 : 0 }
        if drawn < end { return pixel(min(width - 1, Int(part * Double(width))), min(lines - 1, Int(drawn / each))) }
        return drawn < end + 5 ? alternate(450) : drawn < end + 9 ? 0 : nil
    }
    /// The same as 48 kHz sound.
    static func sound(lines: Int, width: Int = 1_809, each: Double = 0.5, swing: Double = 400, pixel: (Int, Int) -> Double) -> [Float] {
        var out: [Float] = [], phase = 0.0
        while let v = level(at: Double(out.count) / Rate.audio, lines: lines, width: width, each: each, pixel: pixel) {
            phase += 2 * .pi * (1_900 + swing * (2 * v - 1)) / Rate.audio
            out.append(Float(sin(phase)))
        }
        return out
    }
}

/// What the German weather service sends to ships, and when. The timetable is one of the famous stations.
enum WeatherMaps {
    static let name = "Weather maps by short-wave fax"
    static var places: [Double] { BandPlan.landmarks.filter(\.isMap).map(\.hz) }
    /// Newer lists count from the next start on. One that has lost the timetable can't take it away.
    static let timetable: Famous? = (Famous.newest + (FreshList.famous.builtIn.flatMap(Famous.list) ?? [])).first { $0.name == name }
    static var isDemo = false
    struct Slot: Equatable { let title: String, begins: Date, ends: Date }

    /// Everything sent on the day of `date`.
    private static func all(_ date: Date) -> [Slot] {
        let midnight = (date.timeIntervalSince1970 / 86_400).rounded(.down) * 86_400
        return (timetable?.slots ?? []).map { s in Slot(title: s.what, begins: Date(timeIntervalSince1970: midnight + Double(s.from * 60)), ends: Date(timeIntervalSince1970: midnight + Double(s.to * 60))) }
    }
    /// What is being sent. Clocks and programmes may be a minute off.
    static func title(_ date: Date) -> String? { isDemo ? DemoMap.title : all(date).first { $0.begins.addingTimeInterval(-60) <= date && date < $0.ends.addingTimeInterval(-60) }?.title }
    /// The map of the weather as it is, sent soon or already on its way with enough of it left.
    static func due(_ date: Date) -> Slot? { all(date).first { $0.title.hasPrefix("Weather at") && $0.begins.timeIntervalSince(date) < 75 && $0.ends.timeIntervalSince(date) > 480 } }
    /// When the app receives a map, for people who want to know why nothing else comes in. Repeats are left out.
    static var mainTimes: [Date] {
        var seen = Set<String>()
        return all(Date()).filter { $0.title.hasPrefix("Weather at") && seen.insert($0.title).inserted }.map(\.begins)
    }
}
