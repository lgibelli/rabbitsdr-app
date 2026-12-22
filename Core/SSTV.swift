import Accelerate
import Foundation

/// A picture received line by line. Rows not yet received are black.
struct Picture: Equatable {
    var id = UUID()
    var mode: String
    var width: Int, height: Int
    var rgb: [UInt8]
    var progress: Double
    /// What to say about it instead of how far it has come, where nobody knows how long it gets.
    var note: String?
}

/// Slow-scan television: still pictures sent as a changing tone, 1500 Hz for black and 2300 Hz for white.
/// The header names the format, so nothing has to be chosen.
final class SSTV: Decoder {
    struct Format {
        enum Colours { case martin, scottie, robot36, robot72, pd }
        let name: String, code: Int, width: Int, height: Int, colours: Colours
        /// One colour of one line, seconds.
        let scan: Double
        let sync: Double

        /// Time between sync pulses, and lines of the picture sent in it.
        var period: Double {
            switch colours {
            case .martin: 4.862e-3 + 4 * 0.572e-3 + 3 * scan
            case .scottie: 9e-3 + 3 * 1.5e-3 + 3 * scan
            case .robot36: 12e-3 + 88e-3 + 6e-3 + 44e-3
            case .robot72: 12e-3 + 138e-3 + 2 * (6e-3 + 69e-3)
            case .pd: 22.08e-3 + 4 * scan
            }
        }
        var rows: Int { colours == .pd ? 2 : 1 }
        var count: Int { height / rows }
        /// From the end of the header to the first sync pulse.
        var lead: Double { colours == .scottie ? 9e-3 + 2 * (1.5e-3 + scan) : 0 }
        var duration: Double { Double(count) * period + (colours == .scottie ? 9e-3 : 0) }
    }

    static let formats: [Format] = [
        .init(name: "Martin 1", code: 44, width: 320, height: 256, colours: .martin, scan: 146.432e-3, sync: 4.862e-3),
        .init(name: "Martin 2", code: 40, width: 320, height: 256, colours: .martin, scan: 73.216e-3, sync: 4.862e-3),
        .init(name: "Scottie 1", code: 60, width: 320, height: 256, colours: .scottie, scan: 138.24e-3, sync: 9e-3),
        .init(name: "Scottie 2", code: 56, width: 320, height: 256, colours: .scottie, scan: 88.064e-3, sync: 9e-3),
        .init(name: "Scottie DX", code: 76, width: 320, height: 256, colours: .scottie, scan: 345.6e-3, sync: 9e-3),
        .init(name: "Robot 36", code: 8, width: 320, height: 240, colours: .robot36, scan: 88e-3, sync: 9e-3),
        .init(name: "Robot 72", code: 12, width: 320, height: 240, colours: .robot72, scan: 138e-3, sync: 9e-3),
        .init(name: "PD 50", code: 93, width: 320, height: 256, colours: .pd, scan: 320 * 0.286e-3, sync: 20e-3),
        .init(name: "PD 90", code: 99, width: 320, height: 256, colours: .pd, scan: 320 * 0.532e-3, sync: 20e-3),
        .init(name: "PD 120", code: 95, width: 640, height: 496, colours: .pd, scan: 640 * 0.19e-3, sync: 20e-3),
        .init(name: "PD 160", code: 98, width: 512, height: 400, colours: .pd, scan: 512 * 0.382e-3, sync: 20e-3),
        .init(name: "PD 180", code: 96, width: 640, height: 496, colours: .pd, scan: 640 * 0.286e-3, sync: 20e-3),
        .init(name: "PD 240", code: 97, width: 640, height: 496, colours: .pd, scan: 640 * 0.382e-3, sync: 20e-3),
    ]

    private static let rate = 24_000.0, perMs = 24
    private let emit: (Decoded) -> Void
    private let mixer = Mixer(shift: 1_900, rate: Rate.audio)
    private let filters = (FIR(lowpass(cutoff: 1_300, rate: Rate.audio, taps: 73), by: 2), FIR(lowpass(cutoff: 1_300, rate: Rate.audio, taps: 73), by: 2))
    private var last: (Float, Float) = (1, 0)
    /// Frequency around 1900 Hz, one value for every sample at `rate`.
    private var tone: [Float] = []
    private var slow: [Float] = []          // the same, averaged over each millisecond, while waiting for a header
    private var receiving: (format: Format, shift: Float, id: UUID)?
    private var match: (first: Int, format: Format, shift: Float)?
    private var shownAt = 0

    init(emit: @escaping (Decoded) -> Void) { self.emit = emit }
    var isReceiving: Bool { receiving != nil }

    func process(_ d: Demodulator, at time: Date) { feed(d.plain) }

    func feed(_ x: [Float]) {
        let z = mixer(IQ(re: x, im: [Float](repeating: 0, count: x.count))), re = filters.0(z.re), im = filters.1(z.im)
        var fresh = [Float](repeating: 0, count: re.count)
        for i in re.indices {
            fresh[i] = atan2(im[i] * last.0 - re[i] * last.1, re[i] * last.0 + im[i] * last.1) * Float(Self.rate / (2 * .pi))
            last = (re[i], im[i])
        }
        tone += fresh
        if let r = receiving {
            let need = Int((r.format.duration + 0.02) * Self.rate)
            if tone.count >= need { show(1); receiving = nil; tone = []; slow = [] }
            else if tone.count - shownAt > Int(2 * Self.rate) {
                shownAt = tone.count
                // A header found in noise by chance isn't followed by sync pulses.
                if !show(Double(tone.count) / Double(need)) { receiving = nil; tone = []; slow = [] }
            }
            return
        }
        let already = slow.count
        while (slow.count + 1) * Self.perMs <= tone.count { slow.append(vDSP.mean(tone[(slow.count * Self.perMs)..<((slow.count + 1) * Self.perMs)])) }
        for n in max(600, already)..<max(600, slow.count) {
            // A header fits for a few milliseconds in a row; its true end is in the middle of them.
            let now = Self.header(slow, endingAt: n)
            if let now { match = (match?.first ?? n, now.0, now.1) }
            guard let m = match, now == nil || n - m.first >= 14 else { continue }
            let end = (m.first + n - (now == nil ? 1 : 0)) / 2
            receiving = (m.format, m.shift, UUID())
            match = nil
            tone = Array(tone[(end * Self.perMs)...])
            slow = []
            shownAt = 0
            return
        }
        if slow.count > 3_000, match == nil { slow.removeFirst(2_000); tone.removeFirst(2_000 * Self.perMs) }
    }

    /// The header: 1900 Hz, a start bit, seven bits and a parity bit at 1100 or 1300 Hz, a stop bit, 30 ms each.
    private static func header(_ ms: [Float], endingAt n: Int) -> (Format, Float)? {
        func mean(_ a: Int, _ b: Int) -> Float { vDSP.mean(ms[(n + a)..<(n + b)]) }
        // Tuned a little off, all tones move together; the leader shows by how much.
        let shift = mean(-570, -320)
        guard abs(shift) < 150, abs(mean(-296, -274) - shift + 700) < 80, abs(mean(-26, -4) - shift + 700) < 80 else { return nil }
        guard ms[(n - 570)..<(n - 320)].filter({ abs($0 - shift) < 70 }).count > 190 else { return nil }
        var code = 0, ones = 0
        for k in 0..<8 {
            let v = mean(-266 + k * 30, -244 + k * 30) - shift + 700     // −100 for one, +100 for zero
            guard (40...160).contains(abs(v)) else { return nil }
            if v < 0 { ones += 1; if k < 7 { code |= 1 << k } }
        }
        guard ones % 2 == 0, let f = formats.first(where: { $0.code == code }) else { return nil }
        return (f, shift)
    }

    @discardableResult private func show(_ progress: Double) -> Bool {
        guard let r = receiving, let p = Self.picture(tone, r.format, shift: r.shift) else { return false }
        emit(.picture(Picture(id: r.id, mode: r.format.name, width: r.format.width, height: r.format.height, rgb: p, progress: progress)))
        return true
    }

    private static func picture(_ tone: [Float], _ f: Format, shift: Float) -> [UInt8]? {
        var sum = [Double](repeating: 0, count: tone.count + 1)
        for i in tone.indices { sum[i + 1] = sum[i] + Double(max(-900, min(600, tone[i] - shift))) }
        func mean(_ a: Double, _ b: Double) -> Double {      // between two moments, in samples
            let a = max(0, min(Double(tone.count - 1), a)), b = max(a + 1, min(Double(tone.count), b))
            func at(_ x: Double) -> Double { let i = min(tone.count - 1, Int(x)); return sum[i] + (x - Double(i)) * (sum[i + 1] - sum[i]) }
            return (at(b) - at(a)) / (b - a)
        }
        let period = f.period * rate, lead = f.lead * rate, width = f.sync * rate
        // Two colours of a Scottie line come before its pulse, so the last one is complete that much earlier than the next pulse would be.
        let there = min(f.count, Int((Double(tone.count) - min(lead, 9e-3 * rate)) / period))
        guard there > 0 else { return [UInt8](repeating: 0, count: f.width * f.height * 3) }

        // Find the sync pulses, and keep one straight line through them: it corrects start and speed together.
        var found: [(k: Double, at: Double)] = [], start = lead, step = period
        func middle(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        for k in 0..<there {
            let expected = start + Double(k) * step, reach = (step == period ? 0.010 : 0.004) * rate
            var best = (level: 0.0, at: expected)
            for at in stride(from: expected - reach, through: expected + reach, by: 2) { let v = mean(at, at + width); if v < best.level { best = (v, at) } }
            guard best.level < -480 else { continue }       // clearly nearer to 1200 Hz than to black
            found.append((Double(k), best.at))
            // The speed can be told only from pulses some seconds apart.
            let half = found.count / 2
            if Double(half) * period > 3 * rate, found.count % 4 == 0 || k == there - 1 {
                let slope = middle((0..<half).map { (found[$0 + half].at - found[$0].at) / (found[$0 + half].k - found[$0].k) })
                if abs(slope / period - 1) < 0.003 { step = slope }
            }
            if found.count < 12 || found.count % 4 == 0 || k == there - 1 { start = middle(found.map { $0.at - $0.k * step }) }
        }
        if there >= 12, found.count * 4 < there { return nil }
        let pace = step / period * rate
        var out = [UInt8](repeating: 0, count: f.width * f.height * 3)
        func line(_ from: Double, _ length: Double) -> [Double] {
            let each = length / Double(f.width) * pace
            return (0..<f.width).map { x in let a = from + Double(x) * each; return max(0, min(255, (mean(a, a + each) + 400) / 800 * 255)) }
        }
        func put(_ y: Int, _ r: (Int) -> Double, _ g: (Int) -> Double, _ b: (Int) -> Double) {
            guard y < f.height else { return }
            for x in 0..<f.width { let i = (y * f.width + x) * 3; out[i] = UInt8(max(0, min(255, r(x)))); out[i + 1] = UInt8(max(0, min(255, g(x)))); out[i + 2] = UInt8(max(0, min(255, b(x)))) }
        }
        func colour(_ y: Int, _ l: [Double], _ red: [Double], _ blue: [Double]) {
            put(y, { l[$0] + 1.402 * (red[$0] - 128) }, { l[$0] - 0.714 * (red[$0] - 128) - 0.344 * (blue[$0] - 128) }, { l[$0] + 1.772 * (blue[$0] - 128) })
        }
        var keptRed = [Double](repeating: 128, count: f.width), keptBlue = keptRed, keptLight = [Double]()
        for k in 0..<there {
            let t = start + Double(k) * step
            switch f.colours {
            case .martin:
                let a = t + 5.434e-3 * pace, gap = (f.scan + 0.572e-3) * pace
                let g = line(a, f.scan), b = line(a + gap, f.scan), r = line(a + 2 * gap, f.scan)
                put(k, { r[$0] }, { g[$0] }, { b[$0] })
            case .scottie:
                let g = line(t - (2 * f.scan + 1.5e-3) * pace, f.scan), b = line(t - f.scan * pace, f.scan), r = line(t + 10.5e-3 * pace, f.scan)
                put(k, { r[$0] }, { g[$0] }, { b[$0] })
            case .robot36:
                let l = line(t + 12e-3 * pace, 88e-3), c = line(t + 106e-3 * pace, 44e-3)
                // Even lines carry red, odd ones blue.
                if k % 2 == 0 { keptRed = c; keptLight = l } else { keptBlue = c; colour(k - 1, keptLight, keptRed, keptBlue); colour(k, l, keptRed, keptBlue) }
            case .robot72:
                colour(k, line(t + 12e-3 * pace, 138e-3), line(t + 156e-3 * pace, 69e-3), line(t + 231e-3 * pace, 69e-3))
            case .pd:
                let a = t + 22.08e-3 * pace, s = f.scan * pace, red = line(a + s, f.scan), blue = line(a + 2 * s, f.scan)
                colour(2 * k, line(a, f.scan), red, blue)
                colour(2 * k + 1, line(a + 3 * s, f.scan), red, blue)
            }
        }
        return out
    }

    /// 48 kHz sound of a picture, for the demo and the tests. `pixel` gives red, green and blue from 0 to 255.
    static func sound(_ f: Format, pixel: (Int, Int) -> (Double, Double, Double)) -> [Float] {
        var out: [Float] = [], phase = 0.0, due = 0.0
        func send(_ hz: Double, _ seconds: Double) {
            due += seconds * Rate.audio
            while Double(out.count) < due { phase += 2 * .pi * hz / Rate.audio; out.append(Float(sin(phase))) }
        }
        func scan(_ seconds: Double, _ v: (Int) -> Double) { for x in 0..<f.width { send(1_500 + max(0, min(255, v(x))) / 255 * 800, seconds / Double(f.width)) } }
        func light(_ p: (Double, Double, Double)) -> Double { 0.299 * p.0 + 0.587 * p.1 + 0.114 * p.2 }
        func red(_ p: (Double, Double, Double)) -> Double { 128 + (p.0 - light(p)) / 1.402 }
        func blue(_ p: (Double, Double, Double)) -> Double { 128 + (p.2 - light(p)) / 1.772 }
        send(1_900, 0.3); send(1_200, 0.01); send(1_900, 0.3); send(1_200, 0.03)
        var ones = 0
        for k in 0..<7 { let one = f.code >> k & 1 == 1; ones += one ? 1 : 0; send(one ? 1_100 : 1_300, 0.03) }
        send(ones % 2 == 1 ? 1_100 : 1_300, 0.03); send(1_200, 0.03)
        if f.colours == .scottie { send(1_200, 9e-3) }
        for k in 0..<f.count {
            let y = k * f.rows
            switch f.colours {
            case .martin:
                send(1_200, 4.862e-3); send(1_500, 0.572e-3)
                scan(f.scan) { pixel($0, y).1 }; send(1_500, 0.572e-3); scan(f.scan) { pixel($0, y).2 }; send(1_500, 0.572e-3); scan(f.scan) { pixel($0, y).0 }; send(1_500, 0.572e-3)
            case .scottie:
                send(1_500, 1.5e-3); scan(f.scan) { pixel($0, y).1 }; send(1_500, 1.5e-3); scan(f.scan) { pixel($0, y).2 }
                send(1_200, 9e-3); send(1_500, 1.5e-3); scan(f.scan) { pixel($0, y).0 }
            case .robot36:
                send(1_200, 9e-3); send(1_500, 3e-3); scan(88e-3) { light(pixel($0, y)) }
                send(y % 2 == 0 ? 1_500 : 2_300, 4.5e-3); send(1_900, 1.5e-3); scan(44e-3) { y % 2 == 0 ? red(pixel($0, y)) : blue(pixel($0, y)) }
            case .robot72:
                send(1_200, 9e-3); send(1_500, 3e-3); scan(138e-3) { light(pixel($0, y)) }
                send(1_500, 4.5e-3); send(1_900, 1.5e-3); scan(69e-3) { red(pixel($0, y)) }; send(2_300, 4.5e-3); send(1_900, 1.5e-3); scan(69e-3) { blue(pixel($0, y)) }
            case .pd:
                send(1_200, 20e-3); send(1_500, 2.08e-3)
                scan(f.scan) { light(pixel($0, y)) }; scan(f.scan) { red(pixel($0, y)) }; scan(f.scan) { blue(pixel($0, y)) }; scan(f.scan) { light(pixel($0, y + 1)) }
            }
        }
        return out
    }
}
