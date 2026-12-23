import Foundation
#if canImport(AVFoundation) && !PORTABLE
import AVFoundation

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
#else
/// Lines for the demo, where the system has no voice that could be used.
final class DemoVoice: @unchecked Sendable {
    static let shared = DemoVoice()
    static let rate = RobotVoice.rate
    private let lock = NSLock()
    private var sounds: [String: [Float]] = [:]

    func sound(_ text: String) -> [Float] {
        lock.withLock {
            if let s = sounds[text] { return s }
            let s = RobotVoice.speak(text)
            sounds[text] = s
            return s
        }
    }
}
#endif

/// A simple robot: it takes a buzz for the vocal cords and a hiss for the breath, sends them through three resonances as a mouth has
/// them, and moves those from letter to letter. It reads English as it is spelt, so nobody understands every word.
enum RobotVoice {
    static let rate = 24_000.0

    /// Where the mouth resonates, in hertz, how loud buzz and hiss are, and for how many milliseconds.
    private typealias Sound = (a: Double, b: Double, c: Double, buzz: Double, hiss: Double, ms: Double)
    private static let letters: [String: [Sound]] = [
        "a": [(730, 1_100, 2_450, 1, 0, 110)], "e": [(530, 1_840, 2_480, 1, 0, 95)], "i": [(390, 1_990, 2_550, 1, 0, 85)], "o": [(570, 880, 2_410, 1, 0, 115)], "u": [(520, 1_190, 2_390, 0.9, 0, 90)], "y": [(300, 2_200, 2_950, 0.9, 0, 85)],
        "ee": [(280, 2_250, 2_900, 1, 0, 140)], "ea": [(290, 2_200, 2_850, 1, 0, 140)], "oo": [(310, 900, 2_250, 1, 0, 140)], "ai": [(600, 1_600, 2_500, 1, 0, 80), (350, 2_100, 2_700, 0.9, 0, 80)], "ay": [(600, 1_600, 2_500, 1, 0, 80), (320, 2_150, 2_800, 0.9, 0, 90)],
        "ow": [(700, 1_150, 2_450, 1, 0, 90), (380, 850, 2_300, 0.9, 0, 90)], "ou": [(700, 1_150, 2_450, 1, 0, 90), (380, 850, 2_300, 0.9, 0, 80)], "er": [(480, 1_350, 1_700, 0.9, 0, 120)],
        "m": [(270, 1_050, 2_200, 0.35, 0, 75)], "n": [(270, 1_550, 2_500, 0.35, 0, 65)], "ng": [(280, 2_000, 2_600, 0.35, 0, 80)], "l": [(360, 1_250, 2_700, 0.5, 0, 65)], "r": [(420, 1_250, 1_650, 0.55, 0, 65)], "w": [(300, 680, 2_200, 0.5, 0, 65)],
        "v": [(280, 1_100, 2_300, 0.3, 0.08, 60)], "z": [(280, 1_700, 2_600, 0.25, 0.25, 75)], "j": [(250, 1_900, 2_600, 0.08, 0, 40), (280, 2_000, 2_700, 0.2, 0.3, 55)],
        "b": [(250, 900, 2_200, 0.08, 0, 50), (400, 1_000, 2_300, 0.5, 0.1, 18)], "d": [(250, 1_700, 2_600, 0.08, 0, 45), (400, 1_700, 2_600, 0.5, 0.15, 18)], "g": [(250, 2_000, 2_500, 0.08, 0, 45), (400, 1_900, 2_300, 0.5, 0.15, 22)],
        "p": [(400, 900, 2_300, 0, 0, 60), (450, 1_000, 2_300, 0, 0.35, 28)], "t": [(400, 1_800, 2_700, 0, 0, 55), (450, 1_900, 2_900, 0, 0.5, 32)], "k": [(400, 1_900, 2_400, 0, 0, 55), (450, 1_800, 2_400, 0, 0.45, 38)],
        "s": [(400, 1_900, 2_900, 0, 0.45, 90)], "f": [(400, 1_300, 2_500, 0, 0.18, 80)], "h": [(550, 1_500, 2_500, 0.05, 0.2, 55)], "th": [(350, 1_400, 2_600, 0.22, 0.1, 60)], "sh": [(400, 2_000, 2_600, 0, 0.5, 100)], "ch": [(400, 2_000, 2_600, 0, 0, 45), (400, 2_000, 2_600, 0, 0.5, 65)],
    ]
    private static let same = ["c": "k", "q": "k", "ck": "k", "ph": "f", "ss": "s", "ll": "l", "pp": "p"]

    static func speak(_ text: String) -> [Float] {
        /// The pitch of each sound, as a part of the usual one.
        var said: [(sound: Sound, pitch: Double)] = []
        for phrase in text.lowercased().split(whereSeparator: { ".,!?".contains($0) }) {
            let words = phrase.split(separator: " ").map(String.init), first = said.count
            for word in words {
                var w = Substring(word), isFirst = true
                if w.count > 3, w.hasSuffix("e"), !w.hasSuffix("ee") { w = w.dropLast() }
                while !w.isEmpty {
                    var part = String(w.prefix(2))
                    if letters[part] == nil, same[part] == nil { part = String(w.prefix(1)) }
                    w = w.dropFirst(part.count)
                    for s in letters[same[part] ?? part] ?? [] {
                        // The voice rises where a word begins to sound.
                        let isStressed = isFirst && s.buzz >= 0.9 && word.count > 3
                        if isStressed { isFirst = false }
                        said.append((s, isStressed ? 1.18 : 1))
                    }
                }
            }
            // And sinks until the end of the sentence.
            let n = Double(max(1, said.count - first))
            for i in first..<said.count { said[i].pitch *= 1.12 - 0.27 * Double(i - first) / n }
            said.append(((500, 1_500, 2_500, 0, 0, 330), 0.9))
        }

        var out: [Float] = [], now: Sound = (500, 1_500, 2_500, 0, 0, 0), pitch = 1.0, turn = 0.0, seed: UInt32 = 1, glide = 0.0
        var state = [(Double, Double)](repeating: (0, 0), count: 3), soft = (0.0, 0.0)
        for (s, p) in said {
            for _ in 0..<Int(s.ms / 1_000 * rate) {
                // Nothing in a mouth jumps: within some 15 ms it is where it should be, and the pitch takes longer.
                func follow(_ v: inout Double, _ to: Double, _ ms: Double) { v += (to - v) / (ms / 1_000 * rate) }
                follow(&now.a, s.a, 14); follow(&now.b, s.b, 14); follow(&now.c, s.c, 14); follow(&now.buzz, s.buzz, 7); follow(&now.hiss, s.hiss, 5); follow(&pitch, p, 45)
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Double(Int32(bitPattern: seed)) / 2_147_483_648
                follow(&glide, noise, 8)
                turn += 118 * pitch * (1 + 0.25 * glide) / rate
                var pulse = 0.0
                if turn >= 1 { turn -= 1; pulse = 1 }
                // The cords open and close softly, so high tones are weaker.
                soft.0 += (pulse - soft.0) * 0.22; soft.1 += (soft.0 - soft.1) * 0.22
                var x = 9 * now.buzz * soft.1 + 0.1 * now.hiss * noise
                for (k, f) in [(now.a, 70.0), (now.b, 95), (now.c, 140)].enumerated() {
                    let r = exp(-.pi * f.1 / rate), c = 2 * r * cos(2 * .pi * f.0 / rate), y = x * (1 - c + r * r) + c * state[k].0 - r * r * state[k].1
                    state[k] = (y, state[k].0)
                    x = y
                }
                out.append(Float(x))
            }
        }
        let top = out.reduce(Float(0.01)) { max($0, abs($1)) }
        return out.map { $0 / top * 0.9 }
    }
}
