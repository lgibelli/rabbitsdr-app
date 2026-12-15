import Accelerate
import Foundation

/// One flash of an on-off transmitter and the silence after it, in microseconds.
struct Pulse: Equatable { var on: Double, off: Double }

/// One whole transmission.
struct Burst {
    var pulses: [Pulse]
    var time: Date
    /// Strength while transmitting, above the noise, dB.
    var snr: Float
    /// Distance from `centre`, Hz.
    var offset: Double
    /// The frequency the receiver listened around: 433.92 MHz, or another of `GadgetBand`.
    var centre = GadgetBand.mhz433.rawValue
    var hz: Double { centre + offset }
    /// Strength while transmitting, dB below the largest number of a receiver that is turned all the way up.
    var level: Float = 0
    /// How strong it was every 31.25 µs from the first flash on, as power.
    var shape: [Float] = []
}

/// Finds on-off keyed transmissions within 100 kHz of 433.92 MHz, or of another `GadgetBand`, and measures their timing.
final class PulseCatcher {
    /// The receiver's centre is kept this far above 433.92 MHz, away from its small blemish at the centre.
    static let offset = 170_000.0
    private static let rate = 256_000.0, group = 8
    static let tick = 1e6 * Double(group) / rate   // 31.25 µs

    private let down = Mixer(shift: -PulseCatcher.offset, rate: Rate.radio)
    private let filter = (FIR(lowpass(cutoff: 110_000, rate: Rate.radio, taps: 65), by: 3), FIR(lowpass(cutoff: 110_000, rate: Rate.radio, taps: 65), by: 3))
    private var last: (re: Float, im: Float) = (0, 0)
    private(set) var noise: Float = 0
    /// Power in the strongest twentieth of the last block, which one short crack doesn't reach.
    private(set) var loudest: Float = 0
    private var on = false, length = 0
    private var pulses: [Pulse] = [], shape: [Float] = []
    private var top: Float = 0, sum: Float = 0, count = 0, before: Float?
    private var turn: (re: Float, im: Float) = (0, 0)
    private let tyres = TyreCatcher(), tyre: (TyreCatcher.Heard) -> Void
    let centre: Double
    /// Tyre pressure sensors use the same frequency, so they are looked for on the way.
    init(centre: Double = GadgetBand.mhz433.rawValue, tyre: @escaping (TyreCatcher.Heard) -> Void = { _ in }) { self.centre = centre; self.tyre = tyre }

    func process(_ x: IQ) -> [Burst] {
        let m = down(x), z = IQ(re: filter.0(m.re), im: filter.1(m.im))
        tyres.process(z).forEach(tyre)
        let n = z.count / Self.group
        var power = [Float](repeating: 0, count: n), turnRe = power, turnIm = power
        for g in 0..<n {
            var p: Float = 0, a: Float = 0, b: Float = 0
            for i in g * Self.group..<(g + 1) * Self.group {
                let re = z.re[i], im = z.im[i]
                p += re * re + im * im
                a += re * last.re + im * last.im
                b += im * last.re - re * last.im
                last = (re, im)
            }
            power[g] = p / Float(Self.group); turnRe[g] = a; turnIm[g] = b
        }
        // The quieter part of each block shows the noise, even while something transmits.
        let sorted = power.sorted(), quiet = sorted[n * 3 / 10] * 1.2
        loudest = sorted[n * 19 / 20]
        noise = noise == 0 || quiet < noise ? quiet : noise * 0.98 + min(quiet, noise * 2) * 0.02

        var out: [Burst] = []
        for g in 0..<n {
            let limit = max(noise * 5, top * 0.25)
            let now = on ? power[g] > limit * 0.7 : power[g] > limit
            if now {
                top = max(top, power[g]); sum += power[g]; count += 1
                turn.re += turnRe[g]; turn.im += turnIm[g]
            }
            if now != on {
                if now { if !pulses.isEmpty { pulses[pulses.count - 1].off = Double(length) * Self.tick } }
                else { pulses.append(Pulse(on: Double(length) * Self.tick, off: 0)) }
                on = now
                length = 0
            }
            length += 1
            if on || !pulses.isEmpty, shape.count < 100_000 { shape.append(power[g]) }
            if !on, !pulses.isEmpty, Double(length) * Self.tick > 12_000 {
                pulses[pulses.count - 1].off = 12_000
                if pulses.count >= 16 {
                    let mean = count > 0 ? sum / Float(count) : before ?? 0
                    out.append(Burst(pulses: pulses, time: Date(), snr: dB(mean / noise), offset: Double(atan2(turn.im, turn.re)) / (2 * .pi) * Self.rate, centre: centre, level: dB(mean), shape: shape))
                }
                clear()
            }
            if on && Double(length) * Self.tick > 30_000 || pulses.count > 3_000 { clear() }   // a steady carrier, not a sensor
        }
        return out
    }

    private func clear() { pulses = []; shape = []; top = 0; sum = 0; count = 0; before = nil; turn = (0, 0) }
    var isIdle: Bool { !on && pulses.isEmpty }
    /// The receiver was turned up or down. What was measured before doesn't count any more, but the message goes on.
    func restart() {
        if count > 0 { before = sum / Float(count) }
        noise = 0; top = 0; sum = 0; count = 0
    }
}

/// The second receiver starts idle until the model supplies its first assignment.
final class SensorWatch {
    enum Assignment: Equatable {
        case idle, sensors, crafts(Craft.Traffic), rotate

        static func sharing(sensors: Bool, planes: Bool) -> Self {
            switch (sensors, planes) {
            case (true, true): .rotate
            case (true, false): .sensors
            case (false, true): .crafts(.planes)
            case (false, false): .idle
            }
        }
    }

    private let condition = NSCondition()
    private var assignment = Assignment.idle
    private var hunt: Homing?
    private var stopped = false, paused = false
    private let source: RadioSource

    /// `ended` comes once the receiver is gone or stopped, on this receiver's own thread.
    init(_ source: RadioSource, burst: @escaping (Burst) -> Void, tyre: @escaping (TyreCatcher.Heard) -> Void, crafts: @escaping ([Craft]) -> Void, ended: @escaping () -> Void = {}) {
        self.source = source
        let t = Thread { [self] in
            defer { source.close(); ended() }
            var planesNext = false
            while true {
                condition.lock()
                while !stopped && (paused || assignment == .idle) { condition.wait() }
                let done = stopped, job = assignment, one = hunt
                condition.unlock()
                if done { return }

                let end: Date?
                let traffic: Craft.Traffic?
                switch job {
                case .idle: continue
                case .sensors: traffic = nil; end = nil
                case .crafts(let kind): traffic = kind; end = nil
                case .rotate:
                    traffic = planesNext ? .planes : nil
                    end = Date(timeIntervalSinceNow: planesNext ? Job.skyTurn : Job.sensorTurn)
                    planesNext.toggle()
                }
                func over() -> Bool {
                    end.map { Date() >= $0 } == true || condition.withLock {
                        stopped || paused || assignment != job || hunt !== one
                    }
                }
                if let traffic {
                    guard CraftWatch.run(source, traffic, until: over, tell: crafts) else { return }
                    // If tuning failed, keep the assignment but avoid a tight retry loop.
                    if !over() { Thread.sleep(forTimeInterval: 0.25) }
                } else {
                    // A tuning that failed is mended by the next read, which opens the stick again. Only a receiver that is gone ends this.
                    guard source.tuneToSensors(converted: nil) || source.read() != nil else { return }
                    guard PulseCatcher.listen(source, for: one, until: over, burst: burst, tyre: tyre) else { return }
                }
            }
        }
        t.qualityOfService = .utility
        t.start()
    }

    func assign(_ job: Assignment, hunt: Homing? = nil) {
        condition.withLock {
            assignment = job
            self.hunt = hunt
            condition.signal()
        }
    }
    func pause(_ on: Bool) { condition.withLock { paused = on; condition.signal() } }
    func stop() { condition.withLock { stopped = true; condition.signal() }; source.interrupt() }
}

/// What a sensor says.
struct Reading: Equatable {
    var model: String
    var id: Int
    var channel: Int?
    var temperature: Double
    var humidity: Int?
    var batteryLow: Bool?
    /// Tells one sensor from another.
    var key: String { "\(model) \(id) \(channel ?? 0)" }
}

/// Cheap wireless thermometers each have a format of their own. None is encrypted. They send a message several
/// times in a row, and a message counts only if its checksum fits, or, where there is none, if it arrives repeatedly.
enum Sensors {
    static func read(_ b: Burst) -> Reading? { find(b)?.reading }
    /// The message as it was received, bit by bit.
    static func telegram(_ b: Burst) -> Telegram? { find(b).map { telegram($0, b) } }

    private struct Found { var reading: Reading, message: Repeated, code: Telegram.Code, parts: [Telegram.Part] }
    private static func find(_ b: Burst) -> Found? {
        let formats: [([Pulse]) -> Found?] = [lacrosse, bresser, rubicsonOrNexus, gtwt02, prologue, infactory]
        for decode in formats {
            if let f = decode(b.pulses), (-45...75).contains(f.reading.temperature), (0...100).contains(f.reading.humidity ?? 0) { return f }
        }
        return nil
    }

    private static func telegram(_ f: Found, _ b: Burst) -> Telegram {
        var begins = [0.0]
        for p in b.pulses { begins.append(begins.last! + (p.on + p.off) / 1e6) }
        let n = f.parts.last!.bits.upperBound, first = f.message.first, last = b.pulses[first + n - 1]
        var end = last.off / 1e6, start = first
        switch f.code {
        case .jumps: break
        case .pauses: if first > 0 { start = first - 1 }
        case .flashes(let zero, let one):
            end = min(end, zero + one - last.on / 1e6)
            while start > 0, first - start < 4, b.pulses[start - 1].on / 1e6 > one * 1.4 { start -= 1 }
        }
        // As bright as a flash usually is.
        let top = b.shape.max() ?? 1, bright = b.shape.filter { $0 > top / 4 }.sorted(), full = bright.isEmpty ? 1 : bright[bright.count / 2].squareRoot()
        return Telegram(code: f.code, bits: Array(f.message.bits[..<n]), parts: f.parts, start: begins[start], edges: begins[first..<first + n] + [begins[first + n - 1] + last.on / 1e6 + max(0, end)],
                        curve: b.shape.map { $0.squareRoot() / full }, rate: 1e6 / PulseCatcher.tick, times: f.message.times)
    }

    // MARK: Timing to bits

    private typealias Bits = [UInt8]
    /// Bits that follow each other, and the pulse that holds the first one. Each has a pulse of its own.
    private struct Row { var bits: Bits = [], first: Int }
    private struct Repeated { var bits: Bits, first: Int, times: Int }
    private static func near(_ a: Double, _ b: Double, _ tolerance: Double) -> Bool { abs(a - b) <= b * tolerance + 35 }

    /// Equal pulses; the silence after each one is the bit. Anything else ends a message.
    private static func bySilence(_ p: [Pulse], zero: Double, one: Double) -> [Row] {
        var rows = [Row(first: 0)]
        for (i, x) in p.enumerated() {
            if x.on < 900, near(x.off, zero, 0.2) { rows[rows.count - 1].bits.append(0) }
            else if x.on < 900, near(x.off, one, 0.2) { rows[rows.count - 1].bits.append(1) }
            else { rows.append(Row(first: i + 1)) }
        }
        return rows
    }

    /// The length of the pulse is the bit. A much longer pulse starts a message.
    private static func byLength(_ p: [Pulse], zero: Double, one: Double) -> [Row] {
        var rows = [Row(first: 0)]
        for (i, x) in p.enumerated() {
            if near(x.on, zero, 0.2) { rows[rows.count - 1].bits.append(0) }
            else if near(x.on, one, 0.2) { rows[rows.count - 1].bits.append(1) }
            else { rows.append(Row(first: i + 1)); continue }
            if x.off > 3 * (zero + one) { rows.append(Row(first: i + 1)) }
        }
        return rows
    }

    /// The message of `length` bits that arrived most often, if it did so at least `times` times.
    private static func repeated(_ rows: [Row], _ length: ClosedRange<Int>, times: Int) -> Repeated? {
        let counts = Dictionary(grouping: rows.filter { length.contains($0.bits.count) && Set($0.bits).count > 1 }, by: \.bits)
        guard let best = counts.max(by: { $0.value.count < $1.value.count }), best.value.count >= times else { return nil }
        // One with something before it shows how a message begins.
        return Repeated(bits: best.key, first: (best.value.first { $0.first > 0 } ?? best.value[0]).first, times: best.value.count)
    }

    private static func number(_ b: Bits, _ from: Int, _ count: Int) -> Int { b[from..<from + count].reduce(0) { $0 << 1 | Int($1) } }
    private static func signed(_ v: Int, _ bits: Int) -> Int { v >= 1 << (bits - 1) ? v - (1 << bits) : v }
    private static func bytes(_ b: Bits, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(number(b, $0 * 8, 8)) } }
    private static func bits(_ v: Int, _ count: Int) -> Bits { (0..<count).map { UInt8(v >> (count - 1 - $0) & 1) } }

    // MARK: Checksums

    static func crc8(_ data: [UInt8], polynomial: UInt8, start: UInt8) -> UInt8 {
        var r = start
        for d in data {
            r ^= d
            for _ in 0..<8 { r = r & 0x80 != 0 ? (r << 1) ^ polynomial : r << 1 }
        }
        return r
    }

    /// Used by LaCrosse: a key that shifts with every bit, starting at the end of the message.
    static func digest(_ data: [UInt8], generator: UInt8, key start: UInt8) -> UInt8 {
        var key = start, sum: UInt8 = 0
        for d in data.reversed() {
            for i in 0..<8 {
                if (d >> UInt8(i)) & 1 == 1 { sum ^= key }
                key = key & 0x80 != 0 ? (key << 1) ^ generator : key << 1
            }
        }
        return sum
    }

    // MARK: Explaining the bits

    private typealias Field = (name: String, count: Int, value: String, how: String)
    private static func text(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(1))) }
    private static func idField(_ b: Bits, _ from: Int = 0) -> Field { ("Number", 8, "\(number(b, from, 8))", "The sensor’s own. Most types choose a new one when the battery is changed.") }
    private static func battery(_ b: Bits, _ at: Int, _ low: Bool?) -> Field { ("Battery", 1, low == true ? "low" : "fine", "\(b[at]) means that it’s \(low == true ? "low and should be changed" : "fine")") }
    private static let button: Field = ("Button", 1, "", "1 if somebody pressed the button in the battery compartment")
    /// A switch in the battery compartment sets it. Most types count from 0 on.
    private static func channel(_ b: Bits, _ from: Int, plus one: Int = 1) -> Field {
        let n = number(b, from, 2)
        return ("Channel", 2, "\(n + one)", one == 0 ? "Channel \(n)" : "Counted from 0 on, so it’s channel \(n + 1)")
    }
    /// Tenths of a degree. Numbers from the upper half stand for those below zero.
    private static func tenths(_ b: Bits, _ from: Int) -> Field {
        let n = number(b, from, 12), v = signed(n, 12), t = text(Double(v) / 10) + " °C"
        return ("Temperature", 12, t, v < 0 ? "More than 2,047 means below zero: \(n) − 4,096 = \(v) tenths of a degree, so \(t)" : "Tenths of a degree, so \(t)")
    }
    private static func fahrenheit(_ b: Bits, _ from: Int) -> Field {
        let n = number(b, from, 12), t = text(celsius(n)) + " °C"
        return ("Temperature", 12, t, "\(n) − 900 = \(n - 900) tenths of a degree Fahrenheit, so \(t)")
    }
    private static func humidity(_ h: Int?, _ count: Int = 8) -> Field { ("Humidity", count, h.map { "\($0) %" } ?? "", h.map { "\($0) %" } ?? "This sensor doesn’t measure it") }
    private static func check(_ name: String = "Checksum", _ count: Int = 8, _ how: String = "Calculated from all the other bits") -> Field { (name, count, "", how + ". It fits, so every bit was received correctly.") }

    // MARK: Formats

    /// Sold under dozens of names: id 8, battery 1, unused 1, channel 2, temperature 12, always 1111, humidity 8.
    /// Rubicson and its relatives put a checksum where the humidity would be.
    private static func rubicsonOrNexus(_ p: [Pulse]) -> Found? {
        guard let m = repeated(bySilence(p, zero: 1_000, one: 2_000), 36...36, times: 3), case let b = m.bits, number(b, 24, 4) == 15 else { return nil }
        var r = Reading(model: "Nexus type", id: number(b, 0, 8), channel: number(b, 10, 2) + 1,
                        temperature: Double(signed(number(b, 12, 12), 12)) / 10, humidity: number(b, 28, 8), batteryLow: b[8] == 0)
        let isRubicson = crc8(bytes(b, 3) + [0xF0, UInt8(number(b, 28, 8))], polynomial: 0x31, start: 0x6C) == 0
        if isRubicson {
            r.model = "Rubicson type"
            r.humidity = nil
        } else if r.humidity == 0 { r.humidity = nil }
        return Found(reading: r, message: m, code: .pauses(zero: 0.001, one: 0.002), parts: Telegram.parts([
            idField(b), battery(b, 8, r.batteryLow), ("Not used", 1, "", ""), channel(b, 10), tenths(b, 12), ("Always 1111", 4, "", "The same in every message, which helps to recognise the type"), isRubicson ? check() : humidity(r.humidity)]))
    }

    /// type 4, id 8, battery 1, button 1, channel 2, temperature 12, humidity 8
    private static func prologue(_ p: [Pulse]) -> Found? {
        guard let m = repeated(bySilence(p, zero: 2_000, one: 4_000), 36...37, times: 3), case let b = m.bits, [5, 9].contains(number(b, 0, 4)) else { return nil }
        let h = number(b, 28, 8)
        let r = Reading(model: "Prologue type", id: number(b, 4, 8), channel: number(b, 14, 2) + 1,
                        temperature: Double(signed(number(b, 16, 12), 12)) / 10, humidity: h == 0xCC || h == 0 ? nil : h, batteryLow: b[12] == 0)
        return Found(reading: r, message: m, code: .pauses(zero: 0.002, one: 0.004), parts: Telegram.parts([
            ("Type", 4, "", "5 or 9 in all sensors of this type"), idField(b, 4), battery(b, 12, r.batteryLow), button, channel(b, 14), tenths(b, 16), humidity(r.humidity)]))
    }

    /// Sum of the half-bytes, leaving out the checksum itself.
    private static func halfByteSum(_ b: Bits) -> Int {
        stride(from: 0, to: 28, by: 4).reduce(0) { $0 + number(b, $1, 4) } + number(b, 28, 3) * 2
    }

    /// id 8, battery 1, button 1, channel 2, temperature 12, humidity 7, sum of the half-bytes 6
    private static func gtwt02(_ p: [Pulse]) -> Found? {
        guard let m = repeated(bySilence(p, zero: 2_000, one: 4_000), 37...37, times: 2), case let b = m.bits, halfByteSum(b) & 63 == number(b, 31, 6) else { return nil }
        let h = number(b, 24, 7)
        let r = Reading(model: "GT-WT-02", id: number(b, 0, 8), channel: number(b, 10, 2) + 1,
                        temperature: Double(signed(number(b, 12, 12), 12)) / 10, humidity: h == 10 || h == 110 ? nil : h, batteryLow: b[8] == 1)
        return Found(reading: r, message: m, code: .pauses(zero: 0.002, one: 0.004), parts: Telegram.parts([
            idField(b), battery(b, 8, r.batteryLow), button, channel(b, 10), tenths(b, 12), h == 10 ? ("Humidity", 7, "low", "Too low to be measured") : h == 110 ? ("Humidity", 7, "high", "Too high to be measured") : humidity(h, 7),
            check("Sum", 6, "All the bits before it, added up in groups of four")]))
    }

    /// The checksum covers the message with the checksum's own place taken by the channel.
    private static func infactoryCheck(_ message: [UInt8]) -> UInt8 {
        var m = message
        m[1] = (m[1] & 15) | (m[4] & 15) << 4
        return crc4(Array(m[..<4])) ^ (m[4] >> 4)
    }

    private static func crc4(_ data: [UInt8]) -> UInt8 {
        var r: UInt8 = 0
        for d in data {
            r ^= d
            for _ in 0..<8 { r = r & 0x80 != 0 ? (r << 1) ^ 0x30 : r << 1 }
        }
        return r >> 4
    }

    /// id 8, checksum 4, flags 4, temperature 12 (tenths of °F + 900), humidity 8 (decimal digits), unused 2, channel 2
    private static func infactory(_ p: [Pulse]) -> Found? {
        guard let found = repeated(bySilence(p, zero: 2_000, one: 4_000), 40...40, times: 2), case let b = found.bits else { return nil }
        let m = bytes(b, 5)
        guard infactoryCheck(m) == m[1] >> 4 else { return nil }
        let r = Reading(model: "inFactory", id: number(b, 0, 8), channel: number(b, 38, 2),
                        temperature: celsius(number(b, 16, 12)), humidity: number(b, 28, 4) * 10 + number(b, 32, 4), batteryLow: b[13] == 1)
        return Found(reading: r, message: found, code: .pauses(zero: 0.002, one: 0.004), parts: Telegram.parts([
            idField(b), check("Checksum", 4), ("Flag", 1, "", "The app doesn’t know what it means"), battery(b, 13, r.batteryLow), ("Flags", 2, "", "The app doesn’t know what they mean"), fahrenheit(b, 16),
            ("Humidity", 8, "\(r.humidity!) %", "Four bits for each decimal digit, \(number(b, 28, 4)) and \(number(b, 32, 4)), so \(r.humidity!) %"), ("Not used", 2, "", ""), channel(b, 38, plus: 0)]))
    }

    /// id 8, battery 1, test 1, channel 2, temperature 12 (tenths of °C + 500), humidity 8, checksum 8. Also sold by TFA.
    private static func lacrosse(_ p: [Pulse]) -> Found? {
        guard let found = repeated(byLength(p, zero: 208, one: 417), 40...41, times: 2), case let b = found.bits else { return nil }
        let m = bytes(b, 5)
        guard digest(Array(m[..<4]), generator: 0x31, key: 0xF4) == m[4] else { return nil }
        let n = number(b, 12, 12), t = Double(n - 500) / 10
        let r = Reading(model: "LaCrosse or TFA", id: number(b, 0, 8), channel: number(b, 10, 2) + 1, temperature: t, humidity: number(b, 24, 8), batteryLow: b[8] == 1)
        return Found(reading: r, message: found, code: .flashes(zero: 0.000_208, one: 0.000_417), parts: Telegram.parts([
            idField(b), battery(b, 8, r.batteryLow), button, channel(b, 10), ("Temperature", 12, text(t) + " °C", "\(n) − 500 = \(n - 500) tenths of a degree, so \(text(t)) °C"), humidity(r.humidity), check()]))
    }

    /// id 8, battery 1, test 1, channel 2, temperature 12 (tenths of °F + 900), humidity 8, sum of the bytes 8
    private static func bresser(_ p: [Pulse]) -> Found? {
        guard let found = repeated(byLength(p, zero: 250, one: 500), 40...41, times: 2), case let b = found.bits else { return nil }
        let m = bytes(b, 5)
        guard m[0] &+ m[1] &+ m[2] &+ m[3] == m[4] else { return nil }
        let r = Reading(model: "Bresser", id: number(b, 0, 8), channel: number(b, 10, 2),
                        temperature: celsius(number(b, 12, 12)), humidity: number(b, 24, 8), batteryLow: b[8] == 1)
        return Found(reading: r, message: found, code: .flashes(zero: 0.000_25, one: 0.000_5), parts: Telegram.parts([
            idField(b), battery(b, 8, r.batteryLow), button, channel(b, 10, plus: 0), fahrenheit(b, 12), humidity(r.humidity), check("Sum", 8, "All the bits before it, added up in groups of eight")]))
    }

    private static func celsius(_ raw: Int) -> Double { ((Double(raw - 900) / 10 - 32) / 1.8 * 10).rounded() / 10 }

    // MARK: Unknown formats

    /// A description of a transmission nobody here understands: enough to recognise it again, or to work out its format.
    static func describe(_ b: Burst) -> (timing: String, bits: String)? {
        typealias Length = (typical: Double, share: Double)
        func lengths(_ v: [Double]) -> [Length] {
            var groups: [[Double]] = []
            for x in v.sorted() {
                if let l = groups.last?.last, x < l * 1.3 + 35 { groups[groups.count - 1].append(x) } else { groups.append([x]) }
            }
            return groups.map { ($0[$0.count / 2], Double($0.count) / Double(v.count)) }.filter { $0.share > 0.15 }
        }
        let on = lengths(b.pulses.map(\.on)), off = lengths(b.pulses.dropLast().map(\.off))
        // Interference gets through as pulses as short as can be measured. No sensor of this kind sends those.
        guard (1...2).contains(on.count), (1...3).contains(off.count), on[0].typical > 90 else { return nil }
        func text(_ v: [Length]) -> String { v.map { String(Int(($0.typical / 50).rounded() * 50)) }.joined(separator: "/") }
        var rows: [Row] = []
        if on.count == 2 { rows = byLength(b.pulses, zero: on[0].typical, one: on[1].typical) }
        else if off.count >= 2 { rows = bySilence(b.pulses, zero: off[0].typical, one: off[1].typical) }
        let row = repeated(rows, 12...200, times: 2)
        return ("pulses \(text(on)) µs, silences \(text(off)) µs", row.map { "\($0.bits.count) bits: " + $0.bits.map(String.init).joined() } ?? "")
    }

    // MARK: Sending, for the demo and the tests

    private static func sendBySilence(_ b: Bits, zero: Double, one: Double, sync: Double, times: Int) -> [Pulse] {
        let message = [Pulse(on: 500, off: sync)] + b.map { Pulse(on: 500, off: $0 == 0 ? zero : one) }
        return Array(repeating: message, count: times).flatMap { $0 } + [Pulse(on: 500, off: sync)]
    }
    private static func sendByLength(_ b: Bits, zero: Double, one: Double, sync: Double, times: Int) -> [Pulse] {
        let message = [Pulse](repeating: Pulse(on: sync, off: sync), count: 4) + b.map { $0 == 0 ? Pulse(on: zero, off: one) : Pulse(on: one, off: zero) }
        return Array(repeating: message, count: times).flatMap { $0 } + [Pulse(on: sync, off: 12_000)]
    }
    private static func tenths(_ t: Double) -> Int { Int((t * 10).rounded()) & 0xFFF }
    private static func fahrenheit(_ t: Double) -> Int { Int(((t * 1.8 + 32) * 10).rounded()) + 900 }

    static func nexus(id: Int, channel: Int, temperature: Double, humidity: Int) -> [Pulse] {
        let b = bits(id, 8) + [1, 0] + bits(channel - 1, 2) + bits(tenths(temperature), 12) + [1, 1, 1, 1] + bits(humidity, 8)
        return sendBySilence(b, zero: 1_000, one: 2_000, sync: 4_000, times: 12)
    }
    static func rubicson(id: Int, channel: Int, temperature: Double) -> [Pulse] {
        let b = bits(id, 8) + [1, 0] + bits(channel - 1, 2) + bits(tenths(temperature), 12) + [1, 1, 1, 1]
        let check = crc8(bytes(b, 3) + [0xF0], polynomial: 0x31, start: 0x6C)
        return sendBySilence(b + bits(Int(check), 8), zero: 1_000, one: 2_000, sync: 4_000, times: 12)
    }
    static func prologue(id: Int, channel: Int, temperature: Double, humidity: Int) -> [Pulse] {
        let b = bits(9, 4) + bits(id, 8) + [1, 0] + bits(channel - 1, 2) + bits(tenths(temperature), 12) + bits(humidity, 8)
        return sendBySilence(b, zero: 2_000, one: 4_000, sync: 9_000, times: 7)
    }
    static func gtwt02(id: Int, channel: Int, temperature: Double, humidity: Int) -> [Pulse] {
        let b = bits(id, 8) + [0, 0] + bits(channel - 1, 2) + bits(tenths(temperature), 12) + bits(humidity, 7)
        return sendBySilence(b + bits(halfByteSum(b) & 63, 6), zero: 2_000, one: 4_000, sync: 9_000, times: 6)
    }
    static func infactory(id: Int, channel: Int, temperature: Double, humidity: Int) -> [Pulse] {
        let rest = bits(fahrenheit(temperature), 12) + bits(humidity / 10, 4) + bits(humidity % 10, 4) + bits(channel & 3, 4)
        let check = infactoryCheck([UInt8(id), 0] + bytes(rest, 3))
        return sendBySilence(bits(id, 8) + bits(Int(check), 4) + [0, 0, 0, 0] + rest, zero: 2_000, one: 4_000, sync: 8_000, times: 6)
    }
    static func lacrosse(id: Int, channel: Int, temperature: Double, humidity: Int) -> [Pulse] {
        let b = bits(id, 8) + [0, 0] + bits(channel - 1, 2) + bits(Int((temperature * 10).rounded()) + 500, 12) + bits(humidity, 8)
        return sendByLength(b + bits(Int(digest(bytes(b, 4), generator: 0x31, key: 0xF4)), 8), zero: 208, one: 417, sync: 833, times: 4)
    }
    static func bresser(id: Int, channel: Int, temperature: Double, humidity: Int) -> [Pulse] {
        let b = bits(id, 8) + [0, 0] + bits(channel, 2) + bits(fahrenheit(temperature), 12) + bits(humidity, 8)
        return sendByLength(b + bits(Int(bytes(b, 4).reduce(0, &+)), 8), zero: 250, one: 500, sync: 750, times: 4)
    }
}
