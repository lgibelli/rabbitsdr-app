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

    var volume: Float = 0.8 { didSet { engine.mainMixerNode.outputVolume = volume } }
    var filtersVoice = false
    var strength = VoiceFilter.Strength.most { didSet { queue.async { [self] in filter.strength = strength } } }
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
    }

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
        startEngine()
    }

    func play(_ url: URL, repeats: Bool) -> Bool {
        stop()
        guard let file = try? AVAudioFile(forReading: url), file.length > 0, let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: b)) != nil, let p = b.floatChannelData?[0] else { return false }
        let n = Int(b.frameLength) / Self.step * Self.step
        guard file.processingFormat.sampleRate * 2 == Rate.audio, n > 0 else { return false }
        let samples = Array(UnsafeBufferPointer(start: p, count: n))
        outline = Outline.of(samples); seconds = Double(n) / Self.rate; sound = samples
        lock.withLock { track = Track(samples: samples, repeats: repeats) }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.feed() }
        timer.resume()
        feeder = timer
        startEngine()
        return true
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
        engine.pause()
        feeder?.cancel()
        feeder = nil
        lock.withLock { track = nil; ring = []; filling = true }
        queue.sync { filter = VoiceFilter(); filter.strength = strength; doubler = Self.newDoubler() }
    }
}
