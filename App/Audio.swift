import AVFoundation

/// Plays live audio as it arrives, and recordings, either through the voice filter or as they are.
final class Speaker {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var ring: [Float] = []
    private var filling = true
    private var track: Track?
    private var feeder: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "speaker", qos: .userInitiated)
    // Both are used on `queue` only.
    private var filter = VoiceFilter()
    private var doubler = Speaker.newDoubler()

    /// Recordings have half the output's sample rate.
    private static func newDoubler() -> FIR { FIR(lowpass(cutoff: 11_000, rate: Rate.audio, taps: 97)) }
    /// 10 ms of a recording.
    private static let step = 240
    private struct Track { var samples: [Float]; var at = 0; var repeats: Bool; var ended = false }

    /// Chosen on the main thread and asked for on others, so only under `lock`.
    private var filters = false, level = VoiceFilter.Strength.most

    var volume: Float = 0.8 { didSet { engine.mainMixerNode.outputVolume = volume } }
    var filtersVoice: Bool { get { lock.withLock { filters } } set { lock.withLock { filters = newValue } } }
    var strength: VoiceFilter.Strength {
        get { lock.withLock { level } }
        set { lock.withLock { level = newValue }; queue.async { [self] in filter.strength = newValue } }
    }
    /// Of the recording that was started last.
    private(set) var outline: [Float] = [], seconds = 0.0, sound: [Float] = []
    static let rate = Rate.audio / 2
    /// Called on the main thread when a recording that doesn't repeat has ended.
    var finished: () -> Void = {}

    init() {
        let format = AVAudioFormat(standardFormatWithSampleRate: Rate.audio, channels: 1)!
        let node = AVAudioSourceNode(format: format) { [unowned self] _, _, frames, list in
            let out = UnsafeMutableAudioBufferListPointer(list)[0].mData!.assumingMemoryBound(to: Float.self)
            let want = Int(frames)
            lock.lock()
            // Start only with a small reserve, so uneven delivery doesn't crackle.
            if filling, ring.count > 9_600 || track?.ended == true { filling = false }
            let have = filling ? 0 : min(want, ring.count)
            for i in 0..<have { out[i] = ring[i] }
            if have > 0 { ring.removeFirst(have) }
            if have < want { filling = true }
            lock.unlock()
            for i in have..<want { out[i] = 0 }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
        // It stops by itself when the sound goes somewhere else, to headphones for example.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self, isOn else { return }
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
            startEngine()
        }
    }
    /// Whether something should be heard, live or from a recording.
    private var isOn = false

    func live(_ samples: [Float]) {
        let x = filtersVoice ? queue.sync { filter(samples) } : samples
        lock.lock()
        if track == nil {
            ring += x
            if ring.count > 38_400 { ring.removeFirst(ring.count - 14_400) }   // never lag more than 0.8 s
        }
        lock.unlock()
    }

    private func startEngine() { do { try engine.start() } catch { NSLog("Audio: \(error.localizedDescription)") } }

    func startLive() {
        stop()
        isOn = true
        startEngine()
    }

    /// A recording, ready to be played.
    struct Sound { let samples: [Float], outline: [Float] }
    /// Nil if the file can't be played. Half an hour takes about a second, so that shouldn't happen on the main thread.
    static func read(_ url: URL) -> Sound? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0, let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: b)) != nil, let p = b.floatChannelData?[0] else { return nil }
        let n = Int(b.frameLength) / step * step
        guard file.processingFormat.sampleRate * 2 == Rate.audio, n > 0 else { return nil }
        let samples = Array(UnsafeBufferPointer(start: p, count: n))
        return Sound(samples: samples, outline: Outline.of(samples))
    }

    func play(_ s: Sound, repeats: Bool) {
        stop()
        isOn = true
        outline = s.outline; seconds = Double(s.samples.count) / Self.rate; sound = s.samples
        lock.withLock { track = Track(samples: s.samples, repeats: repeats) }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.feed() }
        timer.resume()
        feeder = timer
        startEngine()
    }

    /// Keeps a third of a second ready, so switching the filter is heard almost at once.
    private func feed() {
        while true {
            lock.lock()
            guard var t = track, ring.count < 16_000, !t.ended else {
                let over = track?.ended == true && ring.isEmpty
                lock.unlock()
                if over { feeder?.cancel(); DispatchQueue.main.async { if self.lock.withLock({ self.track?.ended == true }) { self.finished() } } }
                return
            }
            var part = [Float](repeating: 0, count: 2 * Self.step)
            for i in 0..<Self.step { part[2 * i] = t.samples[t.at + i] * 2 }
            t.at += Self.step
            if t.at >= t.samples.count { if t.repeats { t.at = 0 } else { t.ended = true } }
            track = t
            lock.unlock()
            part = doubler(part)
            if filtersVoice { part = filter(part) }
            lock.withLock { if track != nil { ring += part } }
        }
    }

    var repeats: Bool {
        get { lock.withLock { track?.repeats ?? false } }
        set { lock.withLock { track?.repeats = newValue } }
    }
    /// Position within a recording from 0 to 1. Setting it jumps there.
    var progress: Double {
        get { lock.withLock { track.map { max(0, Double($0.at - ring.count / 2)) / Double($0.samples.count) } ?? 0 } }
        set { lock.withLock { if let n = track?.samples.count { track!.at = max(0, min(n / Self.step - 1, Int(newValue * Double(n)) / Self.step)) * Self.step; track!.ended = false; ring = [] } } }
    }

    func stop() {
        isOn = false
        engine.pause()
        feeder?.cancel()
        feeder = nil
        lock.withLock { track = nil; ring = []; filling = true }
        queue.sync { filter = VoiceFilter(); filter.strength = strength; doubler = Self.newDoubler() }
    }
}

/// A short sound as a file in memory, at 24 kHz.
private func wave(_ sound: [Int16]) -> Data {
    let rate = 24_000, n = sound.count
    func bytes<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    var d = Data("RIFF".utf8) + bytes(UInt32(36 + 2 * n)) + Data("WAVEfmt ".utf8) + bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1))
    d += bytes(UInt32(rate)) + bytes(UInt32(2 * rate)) + bytes(UInt16(2)) + bytes(UInt16(16)) + Data("data".utf8) + bytes(UInt32(2 * n))
    return d + sound.withUnsafeBytes { Data($0) }
}

/// Plays the message of a sensor, slowly or as it was. The receiver goes on listening meanwhile.
@MainActor @Observable
final class Replay: NSObject, AVAudioPlayerDelegate {
    /// The one that plays now. Newer ones may arrive before it's over.
    private(set) var telegram: Telegram?
    private(set) var isSlow = true
    @ObservationIgnored private var player: AVAudioPlayer?

    func play(_ t: Telegram, slowly: Bool, volume: Float) {
        stop()
        let sound = (slowly ? t.slowly() : t.really()).map { Int16(max(-1, min(1, $0)) * 32_000) }
        guard let p = try? AVAudioPlayer(data: wave(sound)) else { return }
        p.volume = volume; p.delegate = self
        guard p.play() else { return }
        player = p; telegram = t; isSlow = slowly
    }
    func stop() { player?.stop(); player = nil; telegram = nil }
    /// Which moment of the transmission is heard right now, in seconds.
    var moment: Double? { player.flatMap { p in telegram.map { isSlow ? $0.start + p.currentTime / $0.slowness : p.currentTime } } }

    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully: Bool) {
        let ended = ObjectIdentifier(p)
        DispatchQueue.main.async { MainActor.assumeIsolated { if let now = self.player, ObjectIdentifier(now) == ended { self.stop() } } }
    }
}

/// Short tones, apart from everything else that plays.
final class Beeper {
    private var player: AVAudioPlayer?
    /// Three and a half octaves from nothing to the end of the scale.
    static func pitch(_ strength: Float) -> Double { 220 * pow(2, 3.5 * Double(max(0, min(1, strength / FinderView.most)))) }
    func beep(_ strength: Float) {
        let rate = 24_000, n = rate * 35 / 100, hz = Self.pitch(strength)
        let sound = (0..<n).map { i -> Int16 in
            let t = Double(i) / Double(rate), edge = min(1, t / 0.01, (0.35 - t) / 0.06)
            return Int16(12_000 * edge * sin(2 * .pi * hz * t))
        }
        player = try? AVAudioPlayer(data: wave(sound))
        player?.play()
    }
}
