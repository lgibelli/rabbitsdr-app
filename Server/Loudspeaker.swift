#if canImport(AVFoundation) && !PORTABLE
import AVFoundation
#endif
import Foundation
import Observation

/// Plays live audio as it arrives, and recordings, either through the voice filter or as they are. The Mac app has a real
/// loudspeaker under the same name; this one hands the sound to `Air`, and the browsers play it.
final class Speaker: @unchecked Sendable {
    private let lock = NSLock()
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
    /// `sent` counts samples since `began`, so that they leave as fast as they are heard. `isOver` once all of it was.
    private struct Track { var samples: [Float]; var at = 0; var repeats: Bool; var ended = false, isOver = false; var began: Date?, sent = 0; let asked = Date() }
    /// Chosen on the main thread and asked for on others, so only under `lock`.
    private var filters = false, level = VoiceFilter.Strength.most

    /// The browsers turn it up and down themselves.
    var volume: Float = 0.8
    var filtersVoice: Bool { get { lock.withLock { filters } } set { lock.withLock { filters = newValue } } }
    var strength: VoiceFilter.Strength {
        get { lock.withLock { level } }
        set { lock.withLock { level = newValue }; queue.async { [self] in filter.strength = newValue } }
    }
    /// Of the recording that was started last.
    private(set) var outline: [Float] = [], seconds = 0.0, sound: [Float] = []
    static let rate = Rate.audio / 2
    /// How far ahead of what is heard the sound is sent, in seconds.
    static let ahead = 0.4
    /// Called on the main thread when a recording that doesn't repeat has ended.
    var finished: () -> Void = {}

    func live(_ samples: [Float]) {
        let x = filtersVoice ? queue.sync { filter(samples) } : samples
        if lock.withLock({ track == nil }), !x.isEmpty { Air.shared.sound(x) }
    }
    func startLive() { stop() }

    /// A recording, ready to be played.
    struct Sound { let samples: [Float], outline: [Float] }
    /// Nil if the file can't be played. Half an hour takes about a second, so that shouldn't happen on the main thread.
    static func read(_ url: URL) -> Sound? {
        guard let all = SoundReader.read(url) else { return nil }
        let n = all.count / step * step
        guard n > 0 else { return nil }
        let samples = Array(all[..<n])
        return Sound(samples: samples, outline: Outline.of(samples))
    }

    func play(_ s: Sound, repeats: Bool) {
        stop()
        outline = s.outline; seconds = Double(s.samples.count) / Self.rate; sound = s.samples
        lock.withLock { track = Track(samples: s.samples, repeats: repeats) }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.feed() }
        timer.resume()
        feeder = timer
    }

    private func feed() {
        var out: [Float] = []
        while true {
            lock.lock()
            guard var t = track, !t.isOver else { return lock.unlock() }
            // It waits a moment for the browser that asked for it.
            if t.began == nil, Air.shared.audience.count > 0 || Date().timeIntervalSince(t.asked) > 3 { t.began = Date(); track = t }
            guard let began = t.began else { return lock.unlock() }
            let heard = Date().timeIntervalSince(began), over = t.ended && heard * Self.rate >= Double(t.sent)
            guard !t.ended, Double(t.sent) / Self.rate < heard + Self.ahead else {
                if over { track?.isOver = true }
                lock.unlock()
                if !out.isEmpty { Air.shared.sound(out) }
                if over { DispatchQueue.main.async { if self.lock.withLock({ self.track?.isOver == true }) { self.finished() } } }
                return
            }
            var part = [Float](repeating: 0, count: 2 * Self.step)
            for i in 0..<Self.step { part[2 * i] = t.samples[t.at + i] * 2 }
            t.at += Self.step; t.sent += Self.step
            if t.at >= t.samples.count { if t.repeats { t.at = 0 } else { t.ended = true } }
            track = t
            lock.unlock()
            part = doubler(part)
            out += filtersVoice ? filter(part) : part
        }
    }

    var repeats: Bool {
        get { lock.withLock { track?.repeats ?? false } }
        set { lock.withLock { track?.repeats = newValue } }
    }
    /// Position within a recording from 0 to 1. Setting it jumps there.
    var progress: Double {
        get {
            lock.withLock {
                track.map { t in
                    let waiting = t.began.map { max(0, Double(t.sent) - Date().timeIntervalSince($0) * Self.rate) } ?? 0
                    return max(0, min(1, (Double(t.at) - waiting) / Double(t.samples.count)))
                } ?? 0
            }
        }
        set {
            guard newValue.isFinite else { return }
            lock.withLock {
                guard var t = track else { return }
                t.at = max(0, min(t.samples.count / Self.step - 1, Int(max(0, min(1, newValue)) * Double(t.samples.count)) / Self.step)) * Self.step
                t.ended = false; t.isOver = false; t.began = Date(); t.sent = 0
                track = t
            }
            Air.shared.cut()
        }
    }

    func stop() {
        feeder?.cancel()
        feeder = nil
        let wasOver = lock.withLock { defer { track = nil }; return track?.isOver == true }
        queue.sync { filter = VoiceFilter(); filter.strength = strength; doubler = Self.newDoubler() }
        // The browsers are a moment behind. What came to its end by itself is heard to the end there too.
        if !wasOver { Air.shared.cut() }
    }
}

/// Reads what the app recorded, at 24,000 samples a second.
enum SoundReader {
    static func read(_ url: URL) -> [Float]? {
        #if canImport(AVFoundation) && !PORTABLE
        guard let file = try? AVAudioFile(forReading: url), file.length > 0, let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: b)) != nil, let p = b.floatChannelData?[0], file.processingFormat.sampleRate == Speaker.rate else { return nil }
        return Array(UnsafeBufferPointer(start: p, count: Int(b.frameLength)))
        #else
        guard let s = try? Flac.read(url), Double(s.rate) == Speaker.rate else { return nil }
        return s.samples.map { Float($0) / 32_768 }
        #endif
    }
}

/// The message of a sensor, which the browser asks for as a sound file and plays by itself.
@MainActor @Observable final class Replay {
    private(set) var telegram: Telegram?
    func play(_ t: Telegram, slowly: Bool, volume: Float) { telegram = t }
    func stop() { telegram = nil }

    /// A short sound as a file in memory, at 24 kHz.
    nonisolated static func file(_ t: Telegram, slowly: Bool) -> Data {
        let sound = (slowly ? t.slowly() : t.really()).map { Int16(max(-1, min(1, $0)) * 32_000) }, rate = 24_000, n = sound.count
        func bytes<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        var d = Data("RIFF".utf8) + bytes(UInt32(36 + 2 * n)) + Data("WAVEfmt ".utf8) + bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1))
        d += bytes(UInt32(rate)) + bytes(UInt32(2 * rate)) + bytes(UInt16(2)) + bytes(UInt16(16)) + Data("data".utf8) + bytes(UInt32(2 * n))
        for v in sound { d += bytes(v) }
        return d
    }
}

/// The browser makes the tones of the search for a thermometer.
final class Beeper { func beep(_ strength: Float) {} }
