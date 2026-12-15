import AVFoundation
import Foundation

/// The last minute heard of each signal, kept as a small raw file and as an M4A for playback.
/// When a signal is only visited now and then, the minute is stitched from the latest visits. Of a beacon, the last visit
/// in which its name came through is kept in one piece.
final class LoopStore {
    static let length = 60.0
    static let rate = 24_000.0
    let folder: URL
    private let queue = DispatchQueue(label: "loops")

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func raw(_ id: String) -> URL { folder.appending(path: "\(id).pcm") }
    func audio(_ id: String) -> URL { folder.appending(path: "\(id).m4a") }

    /// Adds newly heard audio and calls back with the loop's length once the M4A is ready.
    func append(_ samples: [Int16], to id: String, fresh: Bool = false, done: @escaping (Double) -> Void) {
        guard samples.count > Int(Self.rate / 2) else { return }   // under half a second is just a click
        queue.async { [self] in
            var all = fresh ? Data() : (try? Data(contentsOf: raw(id))) ?? Data()
            samples.withUnsafeBytes { all.append(contentsOf: $0) }
            let limit = Int(Self.length * Self.rate) * 2
            if all.count > limit { all = Data(all.suffix(limit)) }
            do {
                try all.write(to: raw(id))
                try encode(all, to: audio(id))
                done(Double(all.count / 2) / Self.rate)
            } catch { NSLog("Could not save loop \(id): \(error.localizedDescription)") }
        }
    }

    private func encode(_ pcm: Data, to url: URL) throws {
        let fresh = folder.appending(path: "\(UUID().uuidString).m4a")
        let n = pcm.count / 2
        let format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        buffer.frameLength = AVAudioFrameCount(n)
        pcm.withUnsafeBytes { p in
            let s = p.bindMemory(to: Int16.self), out = buffer.floatChannelData![0]
            for i in 0..<n { out[i] = Float(s[i]) / 32_768 }
        }
        do {   // the file is complete only once AVAudioFile is released
            let file = try AVAudioFile(forWriting: fresh, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000])
            try file.write(from: buffer)
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: fresh)
    }

    /// Until everything is written.
    func wait() { queue.sync {} }

    func removeAll(except keep: Set<String>) {
        queue.async { [folder] in
            for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where !keep.contains(f.deletingPathExtension().lastPathComponent) { try? FileManager.default.removeItem(at: f) }
        }
    }
}

/// Collects one signal's audio during a visit, at the loop's lower sample rate and only while there is something to hear.
final class LoopTap {
    let signal: Signal
    let demodulator: Demodulator
    private let reduce = FIR(lowpass(cutoff: 10_500, rate: Rate.audio, taps: 65), by: 2)
    private var samples: [Int16] = []
    private var hang = 0
    private(set) var open = false
    /// Whoever collects the sound fetches it after this many seconds at the latest. An hour would take 170 MB.
    static let longest = 1_800.0
    let rds: RDS?
    let decoders: [Decoder]
    /// Told about everything that is kept, before it is turned into whole numbers.
    var hears: ([Float]) -> Void = { _ in }
    /// For the names of beacons. Longer than a loop's visit, so that slow identifiers fit in.
    private var listened: [Float] = []
    private let morse: (text: MorseText, reduce: FIR)?
    let teletype: TeletypeReader?
    let typing: TypingReader?
    /// On the ham bands only.
    let ear: RepeaterEar?
    /// What a beacon calls itself, and how much had been heard when it was last looked for.
    private(set) var name: String?
    private var named = 0

    init(_ signal: Signal, centre: Double, decoders: [Decoder] = []) {
        self.signal = signal
        self.decoders = decoders
        demodulator = Demodulator(mode: signal.mode, offset: signal.hz - centre)
        rds = signal.mode == .wfm ? RDS() : nil
        ear = signal.mode == .nfm && BandPlan.band(at: signal.hz)?.category == .ham ? RepeaterEar() : nil
        teletype = decoders.lazy.compactMap { $0 as? TeletypeReader }.first
        typing = decoders.lazy.compactMap { $0 as? TypingReader }.first
        morse = signal.mode == .cw && teletype == nil ? (MorseText(), FIR(lowpass(cutoff: 10_500, rate: Rate.audio, taps: 65), by: 2)) : nil
    }

    /// `noise` is the power one hertz of empty spectrum carries.
    func process(_ x: IQ, noise: Float, at time: Date = Date()) -> [Float] {
        let y = demodulator.process(x)
        rds?.process(demodulator.multiplex, at: time)
        for d in decoders { d.process(demodulator, at: time) }
        let quiet = noise * Float(signal.mode == .wfm ? 190_000 : signal.mode.width)
        guard signal.mode != .lrpt else { open = true; return y }       // nothing to hear
        let always = signal.mode == .wfm || signal.mode == .usb && signal.category.isData || signal.mode == .cw
        hang = demodulator.power > quiet * 3 ? 50 : max(0, hang - 1)   // stays open half a second after speech
        ear?.block(power: demodulator.power, quiet: quiet, plain: demodulator.plain)
        open = always || hang > 0
        // Evening out the loudness would lift the noise in every pause, so Morse code is read from the sound before that.
        if let morse { morse.text.hear(morse.reduce(demodulator.plain)) }
        let mayBeBeacon = signal.mode == .am && BandPlan.band(at: signal.hz)?.category == .beacon
        if open || mayBeBeacon {
            let small = reduce(y)
            if mayBeBeacon {
                listened += small
                // A beacon's name is read from several rounds.
                if listened.count > Int(LoopStore.rate * 75) { listened.removeFirst(listened.count - Int(LoopStore.rate * 65)) }
            }
            guard open else { return y }
            hears(small)
            ear?.hear(demodulator.plain)
            samples.append(contentsOf: small.map { Int16(max(-1, min(1, $0)) * 32_000) })
            if samples.count > Int((Self.longest + 120) * LoopStore.rate) { samples.removeFirst(Int(60 * LoopStore.rate)) }
        }
        return y
    }

    /// The receiver was elsewhere for so many seconds. Only teletype goes on afterwards.
    func missed(_ seconds: Double) { teletype?.missed(seconds) }

    /// What the transmission says about itself, as far as it has been understood.
    /// Reading Morse code takes a moment, which mustn't hold up the sound. Without `waiting`, this is what had been read before.
    func decoded(waiting: Bool = true) -> (station: String?, text: String?) {
        if let rds { return (rds.name, rds.text) }
        if let teletype { return (nil, teletype.text) }
        if let typing { return (nil, typing.text) }
        if let morse { morse.text.read(waiting: waiting); return (nil, morse.text.text) }
        guard !listened.isEmpty else { return (nil, nil) }
        // Beacons repeat two or three letters, keyed at 1020 Hz, or 400 Hz on some older ones.
        if listened.count > named + Int(LoopStore.rate * 3) || listened.count < named {
            named = listened.count
            name = Morse.name(listened, tones: 980...1_060) ?? Morse.name(listened, tones: 380...420) ?? name
        }
        return (name, nil)
    }

    /// Reads all Morse code up to now.
    func readMorse() { morse?.text.read(waiting: true) }

    /// A short silence, where a longer one was left out.
    func pause(_ seconds: Double) { samples += [Int16](repeating: 0, count: Int(seconds * LoopStore.rate)) }

    func take() -> [Int16] { defer { samples = [] }; return samples }
    var seconds: Double { Double(samples.count) / LoopStore.rate }
}
