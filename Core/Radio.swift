import AVFoundation
import CoreText

/// Delivers samples at `Rate.radio` around a chosen frequency.
protocol RadioSource: AnyObject {
    var title: String { get }
    /// What it can really hear.
    var coverage: [ClosedRange<Double>] { get }
    /// Retunes and throws away samples that belong to the previous frequency.
    func tune(_ hz: Double)
    /// The next `Rate.block` samples, or nil once the radio is gone.
    func read() -> IQ?
    func close()
    /// Tunes so that 433.92 MHz arrives `PulseCatcher.offset` below the centre. False if it can't be reached.
    /// `converted` is where an external converter puts that frequency.
    func tuneToSensors(converted: Double?) -> Bool
    /// The same for another `GadgetBand`, which arrives `PulseCatcher.offset` below the centre. False if it can't be reached.
    func tuneToGadgets(_ band: GadgetBand) -> Bool
    /// Tunes to 1090 MHz, where aircraft send pulses of half a microsecond. From then on `read` delivers as many samples
    /// a second as this says, until `tune` is called again. Nil if it can't be reached.
    func tuneToPlanes() -> Double?
    /// Tunes to the middle of a DAB block. From then on `read` delivers everything, as many samples a second as this
    /// says, until `tune` is called again. Nil if this receiver is too narrow for a block of 1.5 MHz, or can't reach it.
    func tuneWide(_ hz: Double) -> Double?
    /// Stops the receiver from turning itself up and down, until it's tuned again. What `read` delivers stays as large as
    /// it was, so that strengths can be compared. False if this receiver can't do that.
    func turn(to reach: Reach) -> Bool
    /// The frequency of the crystal it runs on. It hears multiples of it as steady tones, whatever the antenna does.
    var crystal: Double? { get }
    /// From another thread: whoever reads gives up waiting for a receiver that went away, so that Stop works at once.
    func interrupt()
    /// Whether it reaches all of a range, to measure what phone masts send there.
    func reaches(whole range: ClosedRange<Double>) -> Bool
}

extension RadioSource {
    func interrupt() {}
    func tuneToGadgets(_ band: GadgetBand) -> Bool { band == .mhz433 && tuneToSensors(converted: nil) }
    func tuneToPlanes() -> Double? { nil }
    func tuneWide(_ hz: Double) -> Double? { nil }
    func turn(to reach: Reach) -> Bool { false }
    var crystal: Double? { nil }
    func covers(_ hz: Double) -> Bool { coverage.contains { $0.contains(hz) } }
    func reaches(whole range: ClosedRange<Double>) -> Bool { coverage.contains { $0.contains(range.lowerBound) && $0.contains(range.upperBound) } }
    /// Whether everything around this centre arrives. The lowest window reaches below what any receiver hears.
    func reaches(_ centre: Double) -> Bool { covers(centre) && covers(centre + Detector.usable) && (centre < 2 * Detector.usable || covers(centre - Detector.usable)) }
}

/// The receivers this app knows.
enum Receiver: String, CaseIterable, Identifiable {
    case airspy = "Airspy HF+", rtlsdr = "RTL-SDR"
    var id: String { rawValue }
    var isConnected: Bool { self == .airspy ? AirspySource.isConnected : RTLSource.isConnected }
    var coverage: [ClosedRange<Double>] { self == .airspy ? AirspySource.coverage : RTLSource.coverage }
    func covers(_ hz: Double) -> Bool { coverage.contains { $0.contains(hz) } }
    func open() throws -> RadioSource { self == .airspy ? try AirspySource() : try RTLSource() }

    static var connected: [Receiver] { allCases.filter(\.isConnected) }
    /// The one asked for if it's there, else whichever is.
    static func choose(_ wanted: Receiver?) -> Receiver? { let all = connected; return wanted.flatMap { all.contains($0) ? $0 : nil } ?? all.first }

    /// Calls `look` on a thread of its own, as long as the program runs: at once when a receiver was plugged in or out, if
    /// the system says so, and otherwise every two seconds.
    static func watch(_ look: @escaping @Sendable () -> Void) {
        Thread.detachNewThread {
            while true {
                #if RABBITSDR_LIBUSB
                _ = receivers_wait(2_000)
                #else
                Thread.sleep(forTimeInterval: 2)
                #endif
                look()
            }
        }
    }
}

enum RadioError: LocalizedError {
    case notFound, busy
    /// Only on Linux and Windows: the system keeps it from this program.
    case refused
    var errorDescription: String? {
        switch self {
        case .notFound: "No receiver found. Plug in an Airspy HF+ or an RTL-SDR, or try the demo."
        case .busy: "Another program is using the receiver. Quit it, and RabbitSDR starts by itself."
        case .refused:
            #if os(Windows)
            "Windows has no suitable driver for the receiver yet. The page about receivers on Windows says how to get it."
            #else
            "You aren't allowed to use the receiver yet. Install RabbitSDR's udev rules, then plug the receiver in again."
            #endif
        }
    }
}

final class AirspySource: RadioSource {
    let title = "Airspy HF+"
    private var device: OpaquePointer?
    private let lock = NSCondition()
    private var re: [Float] = [], im: [Float] = []
    private var alive = true

    #if RABBITSDR_LIBUSB
    /// libairspyhf would open the receiver for this each time, and it's asked every two seconds.
    static var isConnected: Bool { airspy_is_plugged_in() == 1 }
    #else
    static var isConnected: Bool { airspyhf_list_devices(nil, 0) > 0 }
    #endif

    /// What the receiver can really hear. Outside this it reports success but stays where it was.
    static let coverage = [9_000.0...31_000_000.0, 60_000_000.0...260_000_000.0]
    static func covers(_ hz: Double) -> Bool { coverage.contains { $0.contains(hz) } }
    var coverage: [ClosedRange<Double>] { Self.coverage }

    func tuneToSensors(converted: Double?) -> Bool {
        guard let converted, Self.reachesSensors(converted: converted) else { return false }
        tune(converted + PulseCatcher.offset)
        return true
    }
    static func reachesSensors(converted hz: Double) -> Bool { covers(hz - 100_000) && covers(hz + PulseCatcher.offset) }

    init() throws {
        guard Self.isConnected else { throw airspy_is_plugged_in() == 1 ? RadioError.busy : .notFound }
        #if RABBITSDR_LIBUSB
        guard open() else { throw airspy_is_refused() == 1 ? RadioError.refused : .busy }
        #else
        guard open() else { throw RadioError.busy }
        #endif
    }

    private func open() -> Bool {
        guard airspyhf_open(&device) == 0 else { device = nil; return false }
        airspyhf_set_samplerate(device, UInt32(Rate.radio))
        airspyhf_set_hf_agc(device, 1)
        let me = Unmanaged.passUnretained(self).toOpaque()
        let started = airspyhf_start(device, { transfer in
            let t = transfer!.pointee
            Unmanaged<AirspySource>.fromOpaque(t.ctx).takeUnretainedValue().receive(t.samples, Int(t.sample_count))
            return 0
        }, me) == 0
        if !started { airspyhf_close(device); device = nil }
        return started
    }

    /// Where it was tuned last, to go back there after an interruption.
    private var hz: Double?
    private var astray = false

    /// A loose plug or a tired hub can make the receiver vanish for half a second, often several times in a row. That
    /// shouldn't end a satellite's pass, so this goes on until samples arrive again.
    private func reconnect() -> IQ? {
        let limit = Date(timeIntervalSinceNow: 30)
        while Date() < limit, lock.withLock({ alive }) {
            if let device { airspyhf_stop(device); airspyhf_close(device) }
            device = nil
            Thread.sleep(forTimeInterval: 0.25)
            guard Self.isConnected, open() else { continue }
            astray = false
            if let hz { tune(hz) }
            if !astray, let x = take(within: 1) { return x }
        }
        return nil
    }

    private func receive(_ p: UnsafeMutablePointer<airspyhf_complex_float_t>, _ n: Int) {
        lock.lock()
        if re.count > Int(Rate.radio) { re.removeAll(keepingCapacity: true); im.removeAll(keepingCapacity: true) }  // reader stalled
        for i in 0..<n { re.append(p[i].re); im.append(p[i].im) }
        lock.signal()
        lock.unlock()
    }

    func tune(_ hz: Double) {
        guard Self.covers(hz) else { return }
        self.hz = hz
        // If that fails twice, reading would go on at the old frequency, so start afresh.
        astray = airspyhf_set_freq(device, UInt32(hz)) != 0 && airspyhf_set_freq(device, UInt32(hz)) != 0
        // Measured: the level settles 28 ms after the call, including data already on its way.
        drop(seconds: 0.05)
    }

    private func drop(seconds: Double) {
        lock.lock(); re.removeAll(keepingCapacity: true); im.removeAll(keepingCapacity: true); lock.unlock()
        for _ in 0..<Int(seconds * Rate.radio / Double(Rate.block)) { if take(within: 0.5) == nil { return } }
    }

    func read() -> IQ? {
        if !astray, let x = take(within: 1) { return x }
        guard lock.withLock({ alive }) else { return nil }
        if let x = reconnect() { return x }
        lock.withLock { alive = false }
        return nil
    }

    private func take(within seconds: Double) -> IQ? {
        lock.lock()
        defer { lock.unlock() }
        let limit = Date(timeIntervalSinceNow: seconds)
        while re.count < Rate.block {
            if !alive || !lock.wait(until: limit) { return nil }
        }
        let out = IQ(re: Array(re[..<Rate.block]), im: Array(im[..<Rate.block]))
        re.removeFirst(Rate.block); im.removeFirst(Rate.block)
        return out
    }

    func interrupt() { lock.lock(); alive = false; lock.signal(); lock.unlock() }
    func close() {
        interrupt()
        if let device { airspyhf_stop(device); airspyhf_close(device) }
        device = nil
    }
}

/// A made-up but lively radio world, for trying the app without a receiver and for tests.
final class DemoSource: RadioSource {
    struct Station { var hz: Double; var mode: Mode; var level: Float; var tone: Double; var every = 0.0; var lasts = 0.0
        /// RDS name for FM; Morse for CW, and for AM a keyed 1020 Hz tone.
        var name = ""; var text = ""
        /// Spoken instead of the tone.
        var speech = ""
        /// Of a repeater: sent all the time, below the voice. `text` is its call sign, in Morse code near the end.
        var low = 0.0
        /// After three times it's silent for so long, as if the conversation was over.
        var rest = 0.0
        var data: DemoData?
        var about = StationInfo()
    }

    let title = "Demo"
    static let stations: [Station] = [
        .init(hz: 999_000, mode: .am, level: -45, tone: 440), .init(hz: 1_215_000, mode: .am, level: -62, tone: 330),
        .init(hz: 6_070_000, mode: .am, level: -50, tone: 523), .init(hz: 7_074_000, mode: .usb, level: -70, tone: 0, data: .ft8), .init(hz: 7_078_000, mode: .usb, level: -72, tone: 0, data: .js8),
        .init(hz: 7_125_000, mode: .lsb, level: -65, tone: 900, every: 20, lasts: 12), .init(hz: 9_420_000, mode: .am, level: -55, tone: 392),
        .init(hz: 14_250_000, mode: .usb, level: -68, tone: 800, every: 15, lasts: 10), .init(hz: 14_074_000, mode: .usb, level: -72, tone: 0, data: .ft8), .init(hz: 14_095_600, mode: .usb, level: -84, tone: 0, data: .wspr),
        .init(hz: 14_070_000, mode: .usb, level: -74, tone: 0, data: .psk), .init(hz: 14_083_000, mode: .usb, level: -72, tone: 0, data: .rtty), .init(hz: 3_571_500, mode: .usb, level: -76, tone: 0, data: .olivia), .init(hz: 10_142_000, mode: .usb, level: -74, tone: 0, data: .mfsk),
        .init(hz: 14_230_000, mode: .usb, level: -70, tone: 0, data: .picture), .init(hz: 7_878_100, mode: .usb, level: -66, tone: 0, data: .map), .init(hz: 144_800_000, mode: .nfm, level: -68, tone: 0, data: .packet), .init(hz: 77_500, mode: .cw, level: -60, tone: 0, data: .clock), .init(hz: 9_996_000, mode: .cw, level: -66, tone: 0, data: .pulses),
        .init(hz: 88_500_000, mode: .wfm, level: -48, tone: 440, name: "DEMO ONE", text: "This station is made up", about: .init(type: 1, elsewhere: [91.8e6, 95.3e6, 101.7e6])), .init(hz: 91_200_000, mode: .wfm, level: -55, tone: 587, name: "Atlas FM", text: "Still not a real station", about: .init(type: 24)),
        .init(hz: 99_800_000, mode: .wfm, level: -40, tone: 659, name: "Fake Hit", text: "Now playing: a sine wave", about: .init(type: 10, elsewhere: [89.4e6])), .init(hz: 104_400_000, mode: .wfm, level: -52, tone: 494, name: "NoRadio", about: .init(type: 9, traffic: .distantPast)),
        .init(hz: 14_030_000, mode: .cw, level: -70, tone: 0, text: "CQ CQ DE DEMO DEMO K   "),
        .init(hz: 518_000, mode: .cw, level: -68, tone: 0, data: .teletype(.navtex)), .init(hz: 7_646_000, mode: .cw, level: -66, tone: 0, data: .teletype(.weather)),
        .init(hz: 113_400_000, mode: .am, level: -60, tone: 1_020, text: "DMO       ", data: .beacon(bearing: 63)),
        .init(hz: 124_350_000, mode: .am, level: -70, tone: 700, every: 25, lasts: 8, speech: "This is a demonstration. Nobody is flying anywhere, and this tower does not exist."),
        .init(hz: 131_725_000, mode: .am, level: -62, tone: 0, data: .acars),
        .init(hz: 145_650_000, mode: .nfm, level: -66, tone: 600, every: 18, lasts: 12, text: "Q0DEMO", speech: "Hello from the demo repeater. This conversation is made up by your Mac, over.", low: 88.5, rest: 120),
        .init(hz: 156_800_000, mode: .nfm, level: -64, tone: 600, every: 31, lasts: 8, speech: "All ships, all ships. This is only a demonstration. There is no sea behind this message."),
        .init(hz: 145_725_000, mode: .nfm, level: -74, tone: 500),
        // A repeater that never says its name, and is known by how each turn ends. Two digital ones.
        .init(hz: 145_700_000, mode: .nfm, level: -64, tone: 0, every: 13, lasts: 8.5, speech: "This repeater never says its name. Listen to how my turn ends, over.", low: 71.9, rest: 90),
        .init(hz: 145_775_000, mode: .nfm, level: -62, tone: 0, every: 24, lasts: 12, data: .dmr),
        .init(hz: 145_612_500, mode: .nfm, level: -63, tone: 0, every: 20, lasts: 10, data: .dstar),
        .init(hz: 137_900_000, mode: .lrpt, level: -74, tone: 0, every: 420, lasts: 160),
    ]
    private var centre = 100e6
    private let traffic = DemoTraffic()
    private var hearsPlanes = false
    func tuneToPlanes() -> Double? { tune(ModeS.hz); hearsPlanes = true; return RTLSource.rate }
    private var clock = 0.0
    private var phases = [Double](repeating: 0, count: stations.count)
    private static let rds = stations.map { $0.name.isEmpty ? [] : RDS.transmission(programme: 0xF000, name: $0.name, text: $0.text, info: $0.about) }
    private static let keying = stations.map { $0.text.isEmpty || $0.mode == .wfm ? [] : Morse.keying($0.text) }
    private static let noise: [Float] = (0..<400_000).map { _ in .random(in: -6e-5...6e-5) + .random(in: -6e-5...6e-5) }
    let realtime: Bool, epoch: Date?
    private var started = Date()
    private var delivered = 0.0

    private let satellite = LRPTSender(quality: 45, scene: DemoWeather().point)

    /// Some stations follow the time of day. With `epoch` it's always the same when a frequency is tuned in.
    init(realtime: Bool = true, epoch: Date? = nil) { self.realtime = realtime; self.epoch = epoch; started = epoch ?? Date() }

    func tune(_ hz: Double) { centre = hz; started = epoch ?? Date(); delivered = 0; hearsPlanes = false }
    func tuneToSensors(converted: Double?) -> Bool { tune(433.92e6 + PulseCatcher.offset); return true }
    func tuneToGadgets(_ band: GadgetBand) -> Bool { tune(band.rawValue + PulseCatcher.offset); return true }
    var coverage: [ClosedRange<Double>] { AirspySource.coverage }
    /// Its phone masts are as made up as everything else, wherever they are.
    func reaches(whole range: ClosedRange<Double>) -> Bool { true }

    private struct DemoSensor { var every: Double, level: Float, offset: Double, band = GadgetBand.mhz433; var pulses: (Double) -> [Pulse] }
    private static let sensors: [DemoSensor] = [
        .init(every: 9, level: -52, offset: 12_000) { Sensors.nexus(id: 142, channel: 1, temperature: 21.3 + 0.2 * sin($0 / 60), humidity: 46) },
        .init(every: 13, level: -66, offset: -31_000) { Sensors.prologue(id: 57, channel: 2, temperature: 0.4 + 0.3 * sin($0 / 80), humidity: 88) },
        .init(every: 17, level: -60, offset: 5_000) { Sensors.lacrosse(id: 201, channel: 1, temperature: 6.8 + 0.2 * sin($0 / 50), humidity: 71) },
        // Remotes that don't exist: a gate with a fixed code, a garage with a rolling one, and an American doorbell.
        .init(every: 23, level: -63, offset: -8_000) { _ in Remotes.sendFixed([1, 0, 1, 1, 0, 0, 1, 0, 1, 0, 0, 1, 1, 1, 0, 1, 0, 0, 1, 0, 0, 0, 0, 1], times: 10) },
        .init(every: 10, level: -67, offset: 21_000, band: .mhz868) { t in Remotes.sendKeeLoq(hopping: UInt32(truncatingIfNeeded: Int(t) &* 2_654_435_761), serial: 0x0A1B2C3, button: 2) },
        .init(every: 9, level: -61, offset: -14_000, band: .mhz315) { _ in Remotes.sendFixed([0, 1, 1, 0, 1, 0, 0, 1, 1, 0, 1, 0, 1, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0], t: 420, times: 6) },
    ]
    /// A car that doesn't exist.
    private static let wheels: [(every: Double, level: Float, signal: IQ)] = [(11, -58, 2.31), (16, -61, 2.28), (19, -60, 1.84), (23, -63, 2.33)].enumerated().map { k, w in
        (w.0, w.1, TyreCatcher.send(id: 0xDE30_0000 + UInt32(k) * 0x1357, pressure: w.2, temperature: 14, shift: -PulseCatcher.offset, at: Rate.radio))
    }
    private static let lengths = sensors.map { $0.pulses(0).reduce(0) { $0 + $1.on + $1.off } * 1.2 / 1e6 }

    private func addSatellite(_ x: inout IQ, _ level: Float, _ step: Double, _ phase: inout Double) {
        let z = satellite.samples(x.count)
        for i in 0..<x.count {
            phase += step
            let c = level * Float(cos(phase)), s = level * Float(sin(phase))
            x.re[i] += z.re[i] * c - z.im[i] * s; x.im[i] += z.re[i] * s + z.im[i] * c
        }
        phase.formTruncatingRemainder(dividingBy: 2 * .pi)
    }

    /// Adds the sensors' on-off bursts to what is received around 433.92 MHz.
    private func addSensors(_ x: inout IQ) {
        for (k, s) in Self.sensors.enumerated() where abs(centre - s.band.rawValue) < 300_000 {
            // From the end of the block: a transmission that begins exactly at its start would otherwise lose its first
            // block whenever the clock's rounding falls short.
            let round = ((clock + Double(x.count) / Rate.radio - 1.5 - Double(k) * 2) / s.every).rounded(.down), begin = 1.5 + Double(k) * 2 + round * s.every
            guard round >= 0, clock - begin < Self.lengths[k] else { continue }
            // As if somebody walked around with the antenna.
            let a = pow(10, (s.level + Float(9 * sin(round * s.every / 14))) / 20), step = 2 * Double.pi * (s.band.rawValue + s.offset - centre) / Rate.radio
            var edge = begin
            for p in s.pulses(round * s.every) {
                let from = max(0, Int((edge - clock) * Rate.radio)), to = min(x.count, Int((edge + p.on / 1e6 - clock) * Rate.radio))
                for i in stride(from: from, to: to, by: 1) {
                    let phase = step * ((clock - begin) * Rate.radio + Double(i))
                    x.re[i] += a * Float(cos(phase)); x.im[i] += a * Float(sin(phase))
                }
                edge += (p.on + p.off) / 1e6
                if edge > clock + 0.01 { break }
            }
        }
        guard centre == 433.92e6 + PulseCatcher.offset else { return }
        for (k, w) in Self.wheels.enumerated() {
            let into = Int(((clock - 3 - 0.7 * Double(k)).truncatingRemainder(dividingBy: w.every)) * Rate.radio), a = pow(10, w.level / 20)
            for i in 0..<x.count where w.signal.re.indices.contains(into + i) { x.re[i] += a * w.signal.re[into + i]; x.im[i] += a * w.signal.im[into + i] }
        }
    }

    func read() -> IQ? {
        if hearsPlanes {
            defer { wait(0.01) }
            return traffic.planes(at: clock, samples: 3 * Rate.block, rate: RTLSource.rate)
        }
        let n = Rate.block
        var x = IQ(re: [Float](repeating: 0, count: n), im: [Float](repeating: 0, count: n))
        let from = Int.random(in: 0..<(Self.noise.count - 2 * n))
        for i in 0..<n { x.re[i] = Self.noise[from + i]; x.im[i] = Self.noise[from + n + i] }
        for (k, s) in Self.stations.enumerated() where abs(s.hz - centre) < Rate.radio / 2 - 80_000 {
            let round = s.every > 0 ? clock.truncatingRemainder(dividingBy: 3 * s.every + s.rest) : 0, into = s.every > 0 ? round.truncatingRemainder(dividingBy: s.every) : 0
            if into > s.lasts || s.rest > 0 && round >= 3 * s.every { continue }
            if s.mode == .lrpt { addSatellite(&x, pow(10, s.level / 20), 2 * .pi * (s.hz - centre + 1_800) / Rate.radio, &phases[k]); continue }
            let data = s.data?.block(at: started.timeIntervalSince1970 + delivered)
            let speech = s.speech.isEmpty ? [] : DemoVoice.shared.sound(s.speech)
            let rds = Self.rds[k], keying = Self.keying[k]
            let a = pow(10, s.level / 20), offset = 2 * Double.pi * (s.hz - centre) / Rate.radio
            for i in 0..<n {
                let t = clock + Double(i) / Rate.radio
                let audio: Double
                if speech.isEmpty { audio = sin(2 * .pi * s.tone * t) * (0.6 + 0.4 * sin(2 * .pi * 3 * t)) } else {
                    let at = (into - 0.3 + Double(i) / Rate.radio) * DemoVoice.rate, j = Int(at)
                    audio = at > 0 && j + 1 < speech.count ? Double(speech[j]) + (at - Double(j)) * Double(speech[j + 1] - speech[j]) : 0
                }
                var amp = a, step = offset
                if let data { amp *= data[i].level; step += data[i].turn / Rate.radio }
                switch s.mode {
                case .usb where s.data != nil, .nfm where s.data != nil, .cw where s.data != nil: break
                case .wfm:
                    step += 2 * .pi * 50_000 * audio / Rate.radio
                    if !rds.isEmpty {
                        let bit = t * RDS.bitRate, sign = rds[Int(bit) % rds.count] == 1 ? 1.0 : -1
                        step += 2 * .pi * 4_000 * sign * sin(2 * .pi * (bit - bit.rounded(.down))) * sin(2 * .pi * 57_000 * t) / Rate.radio
                    }
                case .nfm:
                    step += 2 * .pi * 2_500 * audio / Rate.radio
                    if s.low > 0 { step += 2 * .pi * 400 * sin(2 * .pi * s.low * t) / Rate.radio }
                    let k = Int((into - 7.5 + Double(i) / Rate.radio) / 0.06)
                    if into >= 7.5, k < keying.count, keying[k] { step += 2 * .pi * 1_500 * sin(2 * .pi * 900 * t) / Rate.radio }
                case .am where !keying.isEmpty: amp *= Float(1 + (keying[Int(t / 0.15) % keying.count] ? 0.1 * sin(2 * .pi * s.tone * t) : 0))
                case .am: amp *= Float(1 + 0.6 * audio)
                case .cw: if !keying.isEmpty, !keying[Int(t / 0.06) % keying.count] { amp = 0 }
                case .usb: step += 2 * .pi * s.tone / Rate.radio
                case .lsb: step -= 2 * .pi * s.tone / Rate.radio
                default: break
                }
                phases[k] += step
                x.re[i] += amp * Float(cos(phases[k])); x.im[i] += amp * Float(sin(phases[k]))
            }
            phases[k].formTruncatingRemainder(dividingBy: 2 * .pi)
        }
        if GadgetBand.allCases.contains(where: { abs(centre - $0.rawValue) < 300_000 }) { addSensors(&x) }
        if centre > 700e6, centre < 1_600e6 { DemoPhones.add(&x, centre: centre) }
        if abs(centre - 162e6) < 250_000 { traffic.addShips(&x, at: clock, centre: centre) }
        wait(Double(n) / Rate.radio)
        return x
    }
    private func wait(_ seconds: Double) {
        clock += seconds
        delivered += seconds
        if realtime { Thread.sleep(forTimeInterval: max(0, delivered - Date().timeIntervalSince(started))) }
    }

    func close() {}
}

/// Digital transmissions for the demo. Callsigns starting with Q belong to no country, and the positions are in the empty ocean at 0° north, 0° east.
enum DemoData: Equatable {
    case ft8, js8, wspr, psk, rtty, olivia, mfsk, picture, map, packet, clock, pulses, dmr, dstar
    case beacon(bearing: Double)
    case teletype(Teletype.Kind)
    /// An airliner is sent the weather at an airport that doesn't exist.
    case acars

    /// Strength, and change of phase in radians per second, for a block that begins at a moment of UTC.
    func block(at utc: Double) -> [(level: Float, turn: Double)] {
        // The clocks come a little late, as if from far away and compared with a clock that isn't quite right.
        let utc = self == .clock || self == .pulses ? utc - Self.late : utc
        // Looked up once here, because the loop below runs 768,000 times a second.
        let bits = self == .clock ? TimeSignal.bits(for: Int((utc + 0.005) / 60) + 1) : []
        return (0..<Rate.block).map { wave(at: utc + Double($0) / Rate.radio, bits) }
    }
    private func wave(at utc: Double, _ bits: [Int]) -> (level: Float, turn: Double) {
        switch self {
        case .wspr:
            let t = utc.truncatingRemainder(dividingBy: 120) - 1, k = Int(t * WSPR.spacing)
            guard t >= 0, k < WSPR.count else { return (0, 0) }
            let (tones, hz) = Self.whispers[Int(utc / 120) % Self.whispers.count]
            return (1, 2 * .pi * (1_500 + hz + (Double(tones[k]) - 1.5) * WSPR.spacing))
        case .ft8:
            let slots = Self.slots, t = utc.truncatingRemainder(dividingBy: 15) - 0.5
            return Self.pick(slots[Int(utc / 15) % slots.count], t * Self.rate)
        case .js8:
            let turns = Self.js8Turns
            return Self.pick(turns[Int(utc / 15) % turns.count], utc.truncatingRemainder(dividingBy: 15) * Self.rate)
        case .psk:
            var t = utc.truncatingRemainder(dividingBy: Self.chat.reduce(20) { $0 + $1.seconds + 2 })
            for c in Self.chat {
                if t < c.seconds { return (Float(c.level(t)), 2 * .pi * 1_000) }
                t -= c.seconds + 2
            }
            return (0, 0)
        case .rtty:
            let k = Int(utc * 2_000 / 22) % Self.contest.count
            return Self.contest[k].map { (1, 2 * .pi * (1_200 + ($0 ? 85 : -85))) } ?? (0, 0)
        case .olivia:
            var t = utc.truncatingRemainder(dividingBy: Self.night.reduce(12) { $0 + $1.seconds + 6 })
            for n in Self.night {
                guard t >= 0 else { break }        // the pause before this one
                if t < n.seconds { return (1, 2 * .pi * (1_400 + n.tone(t))) }
                t -= n.seconds + 6
            }
            return (0, 0)
        case .mfsk:
            let f = MFSK.usual[0]; var t = utc.truncatingRemainder(dividingBy: Self.organ.reduce(4) { $0 + Double($1.count) / f.baud + 9 })
            for tones in Self.organ {
                guard t >= 0 else { break }
                if Int(t * f.baud) < tones.count { return (1, 2 * .pi * (1_500 - f.width / 2 + Double(tones[Int(t * f.baud)]) * f.baud)) }
                t -= Double(tones.count) / f.baud + 9
            }
            return (0, 0)
        case .picture:
            let p = Self.card
            return Self.pick(p, utc.truncatingRemainder(dividingBy: 50) * Self.rate)
        case .map:
            return Self.paper.level(at: utc.truncatingRemainder(dividingBy: Self.mapEvery)).map { (1, 2 * .pi * (1_900 + 425 * (2 * $0 - 1))) } ?? (0, 0)
        case .dmr where !DigitalVoice.dmrOn:
            return (0, 0)
        case .dmr, .dstar:
            let w = self == .dmr ? Self.dmrWave : Self.dstarWave
            return (1, 2 * .pi * Double(w[Int(utc * Rate.audio) % w.count]))
        case .packet:
            let t = utc.truncatingRemainder(dividingBy: 7) * Rate.audio, x = Self.packets[Int(utc / 7) % Self.packets.count]
            return Int(t) < x.count ? (1, 2 * .pi * 3_000 * Double(x[Int(t)])) : (0, 0)
        case .clock:
            let second = Int(utc) % 60, part = utc - utc.rounded(.down)
            let one = second < 59 && bits[second] == 1
            return (second < 59 && part < (one ? 0.2 : 0.1) ? 0.15 : 1, 0)
        case .pulses:
            let minute = utc.truncatingRemainder(dividingBy: 1_800) / 60, second = Int(utc) % 60, part = utc - utc.rounded(.down)
            let on = switch minute {
            case ..<8: true
            case ..<9: false
            case ..<10: Self.moscow[Int(utc * 12) % Self.moscow.count]
            case ..<20: part < (second == 0 ? 0.5 : 0.1) || (1...3).contains(second) && (0.2..<0.3).contains(part)
            default: part < (second == 0 ? 0.5 : 0.04) || part.truncatingRemainder(dividingBy: 0.1) < 0.02
            }
            return (on ? 1 : 0, 0)
        case .acars:
            let t = utc.truncatingRemainder(dividingBy: Self.acarsEvery), k = Int(t * Rate.audio), x = Self.airliner[Int(utc / Self.acarsEvery) % Self.airliner.count]
            return k < x.count ? (1 + 0.5 * x[k], 0) : (0, 0)
        case .teletype(let kind):
            let steps = kind == .navtex ? Self.warning : Self.forecast
            return (1, (steps[Int(utc * 100) % steps.count] ? 1 : -1) * .pi * (kind == .navtex ? 170 : 450))
        case .beacon(let bearing):
            let t = utc.truncatingRemainder(dividingBy: 1), a = 2 * .pi * 30 * t
            return (Float(1 + 0.3 * cos(a - bearing * .pi / 180) + 0.3 * cos(2 * .pi * 9_960 * t + 16 * sin(a))), 0)
        }
    }

    static let late = 0.023
    private static let acarsEvery = 6.0
    /// The weather now and the forecast, with the times of the moment the demo first sends them.
    private static let airliner: [[Float]] = {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let now = Date()
        func hour(_ h: Double) -> String { let c = utc.dateComponents([.day, .hour], from: now.addingTimeInterval(h * 3_600)); return String(format: "%02d%02d", c.day!, c.hour!) }
        // Reports are made at 20 and 50 past.
        let observed = now.addingTimeInterval(-Double((utc.component(.minute, from: now) + 10) % 30) * 60)
        let o = utc.dateComponents([.day, .hour, .minute], from: observed)
        let metar = String(format: "METAR QDEM %02d%02d%02dZ 24012G25KT 200V280 8000 -SHRA FEW012 BKN025CB 06/04 Q1009 TEMPO TSRA RMK THIS AIRPORT DOES NOT EXIST=", o.day!, o.hour!, o.minute!)
        let taf = "TAF QDEM \(hour(0))00Z \(hour(1))/\(hour(25)) 24010KT 9999 SCT030 TEMPO \(hour(2))/\(hour(6)) 4000 SHRA BKN020CB BECMG \(hour(8))/\(hour(10)) VRB03KT PROB30 \(hour(14))/\(hour(18)) 0800 FG="
        return [metar, taf].map { ACARS.sound(plane: "Q-DEMO", label: "RA", block: "A", text: $0) }
    }()
    private static let moscow = Morse.keying("RWM   ")
    private static let warning = Teletype.sending("ZCZC XA42\nTHIS IS ONLY A DEMONSTRATION.\nONE RUBBER DUCK REPORTED ADRIFT IN POSITION 00-00N 000-00E.\nSHIPS IN THE AREA ARE REQUESTED TO KEEP A STRAIGHT FACE.\nNNNN\n", as: .navtex)
    private static let forecast = Teletype.sending("ZCZC 042\nFQXX42 DEMO 010000\nTHIS IS ONLY A DEMONSTRATION.\nWIND FROM NOWHERE, FORCE 0. SEA 0 M, FLAT AS A PANCAKE.\nOUTLOOK FOR TOMORROW: MORE OF THE SAME, 1013 HPA.\nNNNN\n", as: .weather)
        + [Bool](repeating: true, count: 400)
    /// Upper sideband as strength and turning speed, so that it can be mixed to any frequency.
    private static func pick(_ w: [(level: Float, turn: Double)], _ at: Double) -> (level: Float, turn: Double) { at >= 0 && Int(at) < w.count ? w[Int(at)] : (0, 0) }
    private static let rate = 8_000.0
    private static func sideband(_ audio: [Float], rate from: Double) -> [(level: Float, turn: Double)] {
        // Turned down by 1.6 kHz and filtered, only one side of the spectrum is left.
        let by = Int(from / rate), block = 480, mixer = Mixer(shift: 1_600, rate: from), taps = lowpass(cutoff: 1_450, rate: from, taps: 40 * by + 1)
        let filters = (FIR(taps, by: by), FIR(taps, by: by))
        var re: [Float] = [], im: [Float] = [], last = 0.0
        for at in stride(from: 0, through: audio.count - block, by: block) {
            let z = mixer(IQ(re: Array(audio[at..<(at + block)]), im: [Float](repeating: 0, count: block)))
            re += filters.0(z.re); im += filters.1(z.im)
        }
        return re.indices.map { i in
            let angle = Double(atan2(im[i], re[i])), step = remainder(angle - last, 2 * .pi)
            last = angle
            return (2 * (re[i] * re[i] + im[i] * im[i]).squareRoot(), step * rate + 2 * .pi * 1_600)
        }
    }

    private static let chat: [(seconds: Double, level: (Double) -> Double)] = [
        "CQ CQ CQ de Q1DEM Q1DEM Q1DEM loc JJ00 pse k\n",
        "Q1DEM de Q8VOX Q8VOX  Hello and thanks for the call! Your signal is 599. My name is Vera and I live on a raft, locator JJ22. The neighbours are very quiet. How copy? Q1DEM de Q8VOX k\n",
        "Q8VOX de Q1DEM  All copied, Vera, 599 as well. I type with two fingers, and the cat helps. Weather here: wet below, dry above. 73 and good luck with the raft! Q8VOX de Q1DEM sk\n",
    ].map { (PSK31.seconds($0), PSK31.levels($0)) }
    /// Both begin with the tune that says what comes.
    private static let night: [(seconds: Double, tone: (Double) -> Double)] = [
        "CQ CQ de Q6YET Q6YET pse k", "Q6YET de Q2TOY  The noise here is louder than I am. Can you still read me? Q6YET de Q2TOY k",
    ].map { text in
        let f = Olivia.Format(tones: 8, width: 250), tune = RSID.tones(69), tones = Olivia.tones(text, f), begin = Double(tune.count) / RSID.baud
        return (begin + Double(tones.count) / f.baud, { t in
            t < begin ? (Double(tune[min(tune.count - 1, Int(t * RSID.baud))]) - 7.5) * RSID.baud : (Double(tones[min(tones.count - 1, Int((t - begin) * f.baud))]) - 3.5) * f.baud
        })
    }
    private static let organ = [
        "CQ CQ CQ de Q5TRY Q5TRY Q5TRY pse k", "Q5TRY de Q9NIL  Good evening! You sound like an organ that has lost its tune, but every letter is here. Q5TRY de Q9NIL k",
    ].map { MFSK.tones($0, MFSK.usual[0]) }
    /// Nothing is sent in between.
    private static let contest: [Bool?] = ["\nCQ TEST DE Q4FUN Q4FUN CQ\n", "\nQ4FUN DE Q3NOT Q3NOT\n", "\nQ3NOT DE Q4FUN 599 042 042\n", "\nQ4FUN DE Q3NOT TU 599 001 001\n"].flatMap { text -> [Bool?] in
        let idle = [Bool?](repeating: true, count: 60)
        return idle + Teletype.sending(text, as: .amateur).map(Optional.some) + idle + [Bool?](repeating: nil, count: 180)
    } + [Bool?](repeating: nil, count: 2_400)

    private static let whispers: [(tones: [Int], hz: Double)] = [("Q4FUN", "JJ11", 23, -40.0), ("Q8VOX", "JJ22", 10, 25), ("Q2TOY", "JJ10", 37, 61)].map { (WSPR.tones(WSPR.pack(.plain(call: $0.0, square: $0.1, power: $0.2))!), $0.3) }
    private static let slots: [[(level: Float, turn: Double)]] = [
        [("CQ Q1DEM JJ00", 740, 1), ("CQ DX Q4FUN JJ11", 1_310, 0.5), ("Q2TOY Q5TRY -14", 1_890, 0.3), ("CQ Q9NIL IJ99", 2_360, 0.2)],
        [("Q1DEM Q3NOT JJ01", 1_020, 0.7), ("Q4FUN Q6YET IJ90", 1_560, 0.35), ("Q5TRY Q2TOY R-09", 2_130, 0.3)],
        [("Q3NOT Q1DEM -07", 740, 1), ("Q6YET Q4FUN -11", 1_310, 0.5), ("Q2TOY Q5TRY RR73", 1_890, 0.3), ("CQ Q9NIL IJ99", 2_360, 0.2)],
        [("Q1DEM Q3NOT R-12", 1_020, 0.7), ("Q4FUN Q6YET R-16", 1_560, 0.35), ("CQ Q8VOX JJ22", 2_600, 0.25)],
        [("Q3NOT Q1DEM RR73", 740, 1), ("Q6YET Q4FUN RR73", 1_310, 0.5), ("CQ Q9NIL IJ99", 2_360, 0.2)],
        [("Q1DEM Q3NOT 73", 1_020, 0.7), ("CQ Q8VOX JJ22", 2_600, 0.25), ("CQ Q2TOY JJ10", 1_700, 0.4)],
    ].map { (slot: [(String, Double, Float)]) in
        var mix = [Float](repeating: 0, count: Int(rate * 13))
        for (text, hz, level) in slot { for (i, v) in FT8.sound(text, hz: hz).enumerated() where i < mix.count { mix[i] += v * level * 0.5 } }
        return sideband(mix, rate: FT8.rate)
    }
    /// JS8 at normal speed, frame by frame: a heartbeat and a CQ, a report, and a text over four turns.
    private static let js8Turns: [[(level: Float, turn: Double)]] = [
        [("3DvrN-UiOVTm", 3, 900, 1), ("3EYaM+EzPV7O", 3, 1_700, 0.4)],
        [("VmQNl+1Q2by0", 1, 1_300, 0.6), ("VmMWfV1tozaK", 3, 900, 1)],
        [("tYuNk34u0l++", 0, 1_300, 0.6)],
        [("+xKttjGtjM++", 0, 1_300, 0.6)],
        [("zuZ+++++++++", 2, 1_300, 0.6), ("3EYaM+EzPV7O", 3, 1_700, 0.4)],
    ].map { (turn: [(String, Int, Double, Float)]) in
        var mix = [Float](repeating: 0, count: Int(rate * 15))
        for (text, flags, hz, level) in turn { for (i, v) in JS8.sound([(text, flags)], hz: hz, speed: .normal, rate: rate).enumerated() where i < mix.count { mix[i] += v * level * 0.5 } }
        return sideband(mix, rate: rate)
    }
    /// Digital voice, in hertz away from the middle. The DMR repeater's turns repeat after 2.4 s, the D-STAR transmission after 2.7 s.
    private static let dmrWave = DigitalVoice.deviation(DigitalVoice.dmrRepeater(colour: 1, bursts: 80, call: .init(from: 1_234_567, to: 9, alias: "Q1DMR Demo")), kind: .dmr)
    private static let dstarWave = DigitalVoice.deviation(DStar.bits(header: .init(flags: [0x40, 0, 0], second: "Q0DEMO G", first: "Q0DEMO B", me: "Q1NOT", note: "DEMO"), note: "Made up, not on air", superframes: 6), kind: .dstar)
    private static let mapEvery = 480.0
    private static let paper = DemoMap()
    /// Real maps take up to twenty minutes. This one is sent twice as fast and has fewer lines.
    static func mapSlot(at date: Date) -> WeatherMaps.Slot? {
        let t = date.timeIntervalSince1970, begins = ((t + 60) / mapEvery).rounded(.down) * mapEvery
        return t > begins + 20 ? nil : .init(title: DemoMap.title, begins: Date(timeIntervalSince1970: begins), ends: Date(timeIntervalSince1970: begins + paper.seconds))
    }
    private static let packets: [[Float]] = [
        Packet.frame(from: "Q1DEM-9", to: "APRS", via: ["WIDE1-1"], info: "!0000.20N/00000.40E>090/036Made-up car, driving on water"),
        Packet.frame(from: "Q3NOT-13", to: "APRS", info: "!0001.00S/00002.00W_220/004g005t071r000p000P000h64b10132"),
        Packet.frame(from: "Q1DEM-9", to: "APRS", info: ":Q3NOT    :Is there anybody out there?{7"),
    ].map { Packet.sound($0) }
    /// A test card: evening sky over the sea, with an antenna.
    private static let card = sideband(SSTV.sound(SSTV.formats.first { $0.name == "Robot 36" }!) { x, y in
        let u = Double(x), v = Double(y), sun = hypot(u - 218, v - 128)
        if abs(u - 90) < 2 && v > 40 && v < 196 || abs(v - 58) < 1.5 && abs(u - 90) < 44 || abs(v - 82) < 1.5 && abs(u - 90) < 32 || abs(v - 106) < 1.5 && abs(u - 90) < 22 { return (24, 22, 40) }
        if v > 190 - 14 * exp(-pow((u - 90) / 60, 2)) { return (30, 44, 48) }
        if v > 156 { let glint = exp(-pow((u - 218) / (10 + (v - 156)), 2)) * (sin(v * 1.9) > 0 ? 1 : 0.35); return (28 + 220 * glint, 70 + 110 * glint, 120 + 10 * glint) }
        if sun < 30 { return (255, 226, 130) }
        let k = v / 156
        return (60 + 190 * k, 70 + 85 * k, 140 - 45 * k)
    }, rate: Rate.audio)
}

/// The demo's weather map: invented highs and lows over invented coasts.
final class DemoMap {
    static let title = "The weather of nowhere", width = 1_809, height = 780
    private let ink: [UInt8]
    var seconds: Double { 5 + 28 + Double(Self.height) * 0.25 + 9 }
    func level(at t: Double) -> Double? { Fax.level(at: t, lines: Self.height, width: Self.width, each: 0.25) { x, y in Double(ink[y * Self.width + x]) / 255 } }

    init() {
        let w = Self.width, h = Self.height, centres: [(x: Double, y: Double, p: Double, size: Double)] = [(430, 250, 34, 260), (1_020, 430, -46, 210), (1_530, 210, 26, 240), (700, 700, 18, 200), (1_500, 640, -22, 170)]
        func pressure(_ x: Double, _ y: Double) -> Double { centres.reduce(1_011 + 0.004 * (x - 900)) { $0 + $1.p * exp(-((x - $1.x) * (x - $1.x) * 0.7 + (y - $1.y) * (y - $1.y)) / (2 * $1.size * $1.size)) } }
        func land(_ x: Double, _ y: Double) -> Double { sin(x / 170 + 1.3 * sin(y / 140)) + sin(y / 120 + 0.9 * sin(x / 210)) + 0.35 * sin(x / 31 + y / 47) + 0.25 * sin(y / 23 - x / 39) - 0.95 }
        var dots = [UInt8](repeating: 255, count: w * h)
        // Lines of equal pressure every 4 hPa, and coasts in a finer line.
        var above = [(Int, Bool)](repeating: (0, false), count: w)
        for y in 0..<h {
            var left = (0, false)
            for x in 0..<w {
                let here = (Int((pressure(Double(x), Double(y)) / 4).rounded(.down)), land(Double(x), Double(y)) > 0)
                if x > 0, y > 0 {
                    if here.0 != left.0 || here.0 != above[x].0 { for k in 0..<3 where x >= k { dots[y * w + x - k] = 0; dots[(y - 1) * w + x - k] = 0 } }
                    if here.1 != left.1 || here.1 != above[x].1, (x + y) % 5 < 3 { dots[y * w + x] = 0; dots[y * w + x - 1] = 0 }
                }
                left = here; above[x] = here
            }
        }
        dots.withUnsafeMutableBytes { raw in
            guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            func write(_ text: String, _ size: Double, _ x: Double, _ y: Double) {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil), .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]))
                let box = CTLineGetBoundsWithOptions(line, [])
                c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: x - 8, y: Double(h) - y - 8, width: box.width + 16, height: size + 8))
                c.textPosition = CGPoint(x: x, y: Double(h) - y); CTLineDraw(line, c)
            }
            for p in centres { write(p.p > 0 ? "H" : "L", 70, p.x - 24, p.y + 10); write("\(Int(pressure(p.x, p.y).rounded()))", 30, p.x - 32, p.y + 52) }
            write("DEMO WEATHER SERVICE", 34, 100, 84)
            write("THE WEATHER OF NOWHERE, AND HOW IT WILL PROBABLY STAY", 26, 100, 124)
            write("PLEASE DO NOT SAIL BY THIS MAP", 26, 1_240, 750)
            // The margin is white, as on real maps, where the pulses at the beginning are.
            c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 68, height: h)); c.fill(CGRect(x: 0, y: h - 16, width: w, height: 16)); c.fill(CGRect(x: 0, y: 0, width: w, height: 8))
            c.setStrokeColor(gray: 0, alpha: 1); c.setLineWidth(5); c.stroke(CGRect(x: 70, y: 10, width: w - 74, height: h - 26))
        }
        ink = dots
    }
}

/// Weather for the demo's satellite: invented coasts under invented clouds.
final class DemoWeather {
    private var rows: [Int: [(land: Double, cloud: Double, relief: Double)]] = [:]

    private func random(_ x: Int, _ y: Int) -> Double {
        var h = UInt64(bitPattern: Int64(x &* 73_856_093 ^ y &* 19_349_663)) &* 0x9E37_79B9_7F4A_7C15
        h = (h ^ h >> 31) &* 0xBF58_476D_1CE4_E5B9
        return Double(h >> 40) / Double(1 << 24)
    }
    /// Smooth, random hills between 0 and 1.
    private func hills(_ x: Double, _ y: Double, _ octaves: Int) -> Double {
        var sum = 0.0, size = 0.5, x = x, y = y
        for _ in 0..<octaves {
            let i = x.rounded(.down), j = y.rounded(.down), u = x - i, v = y - j, a = u * u * (3 - 2 * u), b = v * v * (3 - 2 * v), m = Int(i), n = Int(j)
            sum += size * ((random(m, n) * (1 - a) + random(m + 1, n) * a) * (1 - b) + (random(m, n + 1) * (1 - a) + random(m + 1, n + 1) * a) * b)
            size /= 2; x = x * 2 + 17; y = y * 2 + 31
        }
        return sum
    }
    private func row(_ y: Int) -> [(land: Double, cloud: Double, relief: Double)] {
        if let r = rows[y] { return r }
        if rows.count > 64 { rows = [:] }
        let v = Double(y)
        let r = (0..<WeatherPicture.width).map { x -> (land: Double, cloud: Double, relief: Double) in
            // Points at the edge of a line cover more ground.
            let e = (Double(x) - 784) / 784, u = 1_400 * (0.55 * e + 0.45 * e * e * e)
            let land = max(0, min(1, (hills(u / 520 + 40, v / 520 + 9, 6) - 0.5) * 40))
            // A storm every 1,400 km, its arms wound up like a snail.
            let cx = u - 330 * cos((v / 1_400).rounded() * 2.4), cy = v - (v / 1_400).rounded() * 1_400, d = hypot(cx, cy)
            let arms = exp(-d / 420) * (0.55 + 0.45 * sin(2 * atan2(cy, cx) + 5 * log(d + 30))) * (d < 22 ? 0.2 : 1)
            let fields = hills(u / 300 + 5, v / 190 + 70, 6)
            return (land, max(0, min(1, (fields - 0.52) * 5 + arms * 1.5)), hills(u / 90 + 3, v / 90 + 55, 5))
        }
        rows[y] = r
        return r
    }
    /// Brightness as the satellite would send it.
    func point(_ channel: Int, _ x: Int, _ y: Int) -> UInt8 {
        let p = row(y)[x]
        func mix(_ sea: Double, _ flat: Double, _ cloud: Double) -> UInt8 { let land = flat + (p.relief - 0.48) * 70, g = sea + (land - sea) * p.land; return UInt8(max(0, min(255, g + (cloud - g) * p.cloud))) }
        switch channel {
        case 64: return mix(34, 62, 225)
        case 65: return mix(16, 104, 220)
        default: return mix(168, 196, 52)        // heat: clouds are cold
        }
    }
}

/// Lines for the demo, spoken by the Mac itself.
final class DemoVoice: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    static let shared = DemoVoice()
    static let rate = 24_000.0
    private let synthesizer = AVSpeechSynthesizer(), lock = NSLock()
    private var sounds: [String: [Float]] = [:], asked = Set<String>()
    /// These belong to the main thread. macOS 27.3 speaks only one of several sentences asked for at once, and gives a single
    /// sample for each of the others. So they are spoken one after the other, and one that failed gets another try.
    private var waiting: [String] = [], now: (text: String, sound: [Float])?, tries: [String: Int] = [:]

    /// Empty until the voice is ready, which takes a moment the first time.
    func sound(_ text: String) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        if let s = sounds[text] { return s }
        if asked.insert(text).inserted { DispatchQueue.main.async { self.waiting.append(text); self.speakNext() } }
        return []
    }

    private func speakNext() {
        guard now == nil, !waiting.isEmpty else { return }
        let text = waiting.removeFirst(), words = AVSpeechUtterance(string: text)
        now = (text, [])
        words.voice = AVSpeechSynthesisVoice(language: "en-GB") ?? AVSpeechSynthesisVoice(language: "en-US")
        synthesizer.delegate = self
        synthesizer.write(words) { [weak self] buffer in
            guard let self, let b = buffer as? AVAudioPCMBuffer else { return }
            let n = Int(b.frameLength), step = b.format.sampleRate / Self.rate, m = Int(Double(n) / step)
            func at(_ i: Int) -> Float { b.floatChannelData.map { $0[0][min(i, n - 1)] } ?? b.int16ChannelData.map { Float($0[0][min(i, n - 1)]) / 32_768 } ?? 0 }
            let part = (0..<m).map { let x = Double($0) * step, i = Int(x); return at(i) + Float(x - Double(i)) * (at(i + 1) - at(i)) }
            DispatchQueue.main.async { if n == 0 { self.ended(text) } else if self.now?.text == text { self.now!.sound += part } }
        }
    }
    /// An empty piece used to mark the end. macOS 27.3 doesn't send it any more, and only says that it has finished.
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish words: AVSpeechUtterance) {
        let text = words.speechString
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.ended(text) }
    }
    private func ended(_ text: String) {
        guard let done = now, done.text == text else { return }
        now = nil
        if Double(done.sound.count) > Self.rate / 2 {
            let top = done.sound.reduce(Float(0.01)) { max($0, abs($1)) }
            lock.withLock { sounds[text] = done.sound.map { $0 / top * 0.9 } }
        } else {
            tries[text, default: 0] += 1
            if tries[text]! < 3 { waiting.append(text) }
        }
        speakNext()
    }
}
