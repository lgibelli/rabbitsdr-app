import Accelerate
import Foundation
#if canImport(SoundAnalysis)
import AVFoundation
import SoundAnalysis
#endif

/// Hears sound at the loops' sample rate in stretches of 1.5 s, one every 0.75 s, and says how sure it is, from 0 to 1, that
/// somebody speaks in each. `tell` gets that and where the stretch begins, as a sample number, on the thread that called `hear`.
protocol SpeechJudge: AnyObject {
    func hear(_ x: [Float], tell: @escaping (_ begin: Int64, _ sure: Float) -> Void)
}

#if canImport(SoundAnalysis)
/// The sound classifier that is part of macOS.
final class AppleJudge: NSObject, SpeechJudge, SNResultsObserving {
    private var analyzer: SNAudioStreamAnalyzer?
    private var position: AVAudioFramePosition = 0
    private var tell: (Int64, Float) -> Void = { _, _ in }
    private static let format = AVAudioFormat(standardFormatWithSampleRate: LoopStore.rate, channels: 1)!

    func hear(_ part: [Float], tell: @escaping (Int64, Float) -> Void) {
        self.tell = tell
        if analyzer == nil {
            let a = SNAudioStreamAnalyzer(format: Self.format)
            guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return }
            request.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 24_000)
            request.overlapFactor = 0.5
            try? a.add(request, withObserver: self)
            analyzer = a
        }
        let b = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(part.count))!
        b.frameLength = AVAudioFrameCount(part.count)
        part.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: part.count) }
        analyzer?.analyze(b, atAudioFramePosition: position)
        position += AVAudioFramePosition(part.count)
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        let c = Float((result as? SNClassificationResult)?.classification(forIdentifier: "speech")?.confidence ?? 0)
        tell(Int64(((result as? SNClassificationResult)?.timeRange.start.seconds ?? 0) * LoopStore.rate), c)
    }
}
#endif

/// What the app measures itself where the system has no classifier.
///
/// A voice has a pitch that glides, never jumps far and never stands still. Its loudness rises and falls with the syllables, three to
/// eight times a second, and with every letter the mouth takes another shape, so the high tones come and go apart from the low ones.
/// Noise has no pitch, tones and data have no shape that changes like that, and machines hold their pitch. Thirteen numbers say how
/// much of each there is, and a small network weighs them.
final class OwnJudge: SpeechJudge {
    private static let rate = 8_000.0, size = 512, step = 80, window = 400
    /// Frames of 10 ms in a stretch of 1.5 s.
    private static let frames = 150
    /// What is looked at of the spectrum: 250 to 3,250 Hz, in points 15.6 Hz apart.
    private static let low = 16, count = 192
    /// From 400 Hz down to 70 Hz, which is where voices are.
    private static let shortest = 20, pitches = 95
    private static func bell(_ n: Int) -> [Float] { (0..<n).map { Float(0.5 - 0.5 * cos(2 * .pi * (Double($0) + 0.5) / Double(n))) } }
    private static let bellInTime = bell(window), bellInPitch = bell(count)
    /// Ten bands, as wide as the ear takes them.
    private static let edges: [Int] = (0...10).map { j in
        let a = log(1 + 250.0 / 700), b = log(1 + 3_250.0 / 700)
        return Int((700 * (exp(a + (b - a) * Double(j) / 10) - 1) / (rate / Double(size))).rounded())
    }

    private struct Frame {
        var power: [Float], level: Float, bands: [Float]
        /// How much of it is in its strongest tone.
        var pure: Float
    }

    private let reduce = FIR(lowpass(cutoff: 3_600, rate: LoopStore.rate, taps: 97), by: 3)
    private let setup = vDSP_create_fftsetup(9, FFTRadix(kFFTRadix2))!
    private var rest: [Float] = [], sound: [Float] = [], heard: [Frame] = [], first = 0
    deinit { vDSP_destroy_fftsetup(setup) }

    func hear(_ x: [Float], tell: @escaping (Int64, Float) -> Void) {
        rest += x
        let whole = rest.count / 3 * 3
        sound += reduce(Array(rest[..<whole])); rest.removeFirst(whole)
        var at = 0
        while sound.count - at >= Self.window { heard.append(frame(sound[at..<at + Self.window])); at += Self.step }
        sound.removeFirst(at)
        while heard.count >= Self.frames {
            tell(Int64(first * 3 * Self.step), Self.sure(measure(Array(heard[..<Self.frames]))))
            heard.removeFirst(Self.frames / 2); first += Self.frames / 2
        }
    }

    private func spectrum(_ x: [Float]) -> [Float] {
        var re = x + [Float](repeating: 0, count: Self.size - x.count), im = [Float](repeating: 0, count: Self.size), out = im
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
            var z = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
            vDSP_fft_zip(setup, &z, 1, 9, FFTDirection(FFT_FORWARD))
            vDSP_zvmags(&z, 1, &out, 1, vDSP_Length(Self.size))
        } }
        return out
    }

    private func frame(_ x: ArraySlice<Float>) -> Frame {
        let p = spectrum(vDSP.multiply(x, Self.bellInTime)), band = Array(p[Self.low..<Self.low + Self.count]), sum = vDSP.sum(band) + 1e-12
        let top = band.indices.max { band[$0] < band[$1] }!, tone = band[max(0, top - 2)...min(band.count - 1, top + 2)].reduce(0, +)
        let bands = zip(Self.edges, Self.edges.dropFirst()).map { a, b in 10 * log10(p[a..<b].reduce(0, +) / Float(b - a) + 1e-9) }
        return Frame(power: band, level: 10 * log10(sum / Float(Self.count) + 1e-9), bands: bands, pure: tone / sum)
    }

    /// How clearly the spectrum repeats itself at each distance, as the overtones of a voice do. That stays the same when single
    /// sideband is tuned a little beside it and everything is shifted.
    private func comb(_ power: [Float]) -> [Float] {
        let mean = vDSP.sum(power) / Float(Self.count)
        guard mean > 1e-9 else { return [Float](repeating: 0, count: Self.pitches) }
        var l = power.map { log($0 / mean + 1e-3) }
        let middle = vDSP.mean(l)
        l = l.enumerated().map { ($1 - middle) * Self.bellInPitch[$0] }
        let c = spectrum(l), usual = vDSP.sum(c[20..<200]) / 180 + 1e-9
        return (0..<Self.pitches).map { min(4, log(c[$0 + Self.shortest] / usual + 0.05)) }
    }

    /// The pitch as it most likely went: moving a little from step to step, and jumping only for a good reason.
    private static func follow(_ combs: [[Float]]) -> (way: [Int], clear: Float) {
        var score = combs[0], from: [[Int]] = []
        for c in combs.dropFirst() {
            var next = score, back = [Int](repeating: 0, count: pitches)
            let top = score.indices.max { score[$0] < score[$1] }!
            for m in 0..<pitches {
                let r = 1 + (m + shortest) / 20
                var best = m, most = score[m]
                for k in max(0, m - r)...min(pitches - 1, m + r) { let s = score[k] - 0.15 * Float(abs(k - m)); if s > most { best = k; most = s } }
                if score[top] - 4 > most { best = top; most = score[top] - 4 }
                next[m] = most + c[m]; back[m] = best
            }
            score = next; from.append(back)
        }
        var m = score.indices.max { score[$0] < score[$1] }!, way = [m]
        let clear = score[m] / Float(combs.count)
        for b in from.reversed() { m = b[m]; way.append(m) }
        return (way.reversed(), clear)
    }

    private func measure(_ f: [Frame]) -> [Float] {
        let n = f.count
        /// The mean of so many neighbours on both sides.
        func smooth(_ x: [Float], _ r: Int) -> [Float] {
            var sums: [Float] = [0]
            for v in x { sums.append(sums.last! + v) }
            return x.indices.map { i in let a = max(0, i - r), b = min(n, i + r + 1); return (sums[b] - sums[a]) / Float(b - a) }
        }
        func mean(_ x: [Float]) -> Float { x.reduce(0, +) / Float(max(1, x.count)) }
        func deviation(_ x: [Float]) -> Float { let m = mean(x); return (x.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Float(max(1, x.count))).squareRoot() }
        func part(_ x: [Float], _ p: Float) -> Float { let s = x.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(p * Float(s.count)))] }

        // The pitch, every 20 ms, from five frames each.
        let at = Array(stride(from: 0, to: n, by: 2))
        let combs = at.map { i in comb((max(0, i - 2)...min(n - 1, i + 2)).reduce([Float](repeating: 0, count: Self.count)) { vDSP.add($0, f[$1].power) }) }
        let (way, clearness) = Self.follow(combs), clear = way.indices.map { combs[$0][way[$0]] }, pitch = way.map { log(Float(Self.rate) / Float($0 + Self.shortest)) }
        let strong = way.indices.filter { clear[$0] > 1.6 }, found = strong.map { pitch[$0] }
        let glides = strong.filter { $0 >= 4 && clear[$0 - 2] > 1.2 && clear[$0 - 4] > 1.2 }.map { min(0.2, abs(pitch[$0] - pitch[$0 - 4])) }

        // The loudness: how far it goes, how much of that in the time of a syllable, and how much faster.
        let raw = f.map(\.level), level = smooth(raw, 2), calm = smooth(raw, 4)
        let beat = zip(calm, smooth(raw, 25)).map { $0 - $1 }, flutter = zip(raw, calm).map { $0 - $1 }
        // The shape: each band compared with the others, and what it does slowly and fast.
        let shapes = (0..<10).map { j in f.map { $0.bands[j] - mean($0.bands) } }, slow = shapes.map { smooth($0, 4) }
        let restless = mean(zip(shapes, slow).map { a, b in deviation(zip(a, b).map { $0 - $1 }) })
        let deep = smooth(f.map { mean(Array($0.bands[1...3])) }, 4), high = smooth(f.map { mean(Array($0.bands[7...9])) }, 4)
        // The louder part is where somebody would speak.
        let edge = part(level, 0.6), loud = f.indices.filter { level[$0] >= edge }
        let spoken = at.indices.filter { level[at[$0]] >= edge }.map { clear[$0] }, between = at.indices.filter { level[at[$0]] < edge }.map { clear[$0] }

        return [clearness, Float(strong.count) / Float(at.count), max(0, min(0.8, part(found, 0.85) - part(found, 0.15))), mean(glides),
                min(30, part(level, 0.9) - part(level, 0.1)), min(12, deviation(beat)), min(8, deviation(flutter)),
                mean(slow.map { min(12, deviation($0)) }), min(6, restless), mean(loud.map { f[$0].pure }),
                min(20, deviation(slow.map { x in mean(loud.map { x[$0] }) })), mean(spoken) - mean(between), min(15, deviation(zip(deep, high).map { $0 - $1 }))]
    }

    // MARK: The network

    static func sure(_ m: [Float]) -> Float {
<<<<<<< HEAD
        // A single tone is no voice, and neither is a pitch that stands still. Of 13,860 stretches of speech, two had the first and none the second.
=======
        // A single tone is no voice, and neither is a pitch that stands still. Of 1,270 stretches of the Mac's voices none was like that.
>>>>>>> refs/heads/portable
        if m[9] > 0.95 || m[2] < 0.03 && m[3] < 0.02 { return 0 }
        let x = m.indices.map { max(-4, min(4, (m[$0] - usual[$0]) / spread[$0])) } + [1]
        let y = nodes.map { tanh(vDSP.dot($0, x)) } + [1]
        return 1 / (1 + exp(-vDSP.dot(y, answer)))
    }
<<<<<<< HEAD
    // Fitted to 56 of the Mac's voices in some 30 languages and to made-up noise, tones, Morse code, data and music, all sent through FM,
    // AM and single sideband with noise and fading. It learned who speaks and who doesn't from how the sound was made, and
    // nothing from what the classifier of macOS says.
    private static let usual: [Float] = [1.55, 0.585, 0.489, 0.0818, 5.33, 1.52, 0.953, 1.85, 1.49, 0.3, 4.48, 0.132, 2.16]
    private static let spread: [Float] = [0.454, 0.185, 0.254, 0.0358, 6.94, 2.24, 1.16, 1.57, 0.486, 0.271, 3.84, 0.304, 2.32]
    private static let nodes: [[Float]] = [
        [-0.16, 0.0192, 0.0548, -0.135, 0.0378, -0.538, -1.01, 1.9, 2.04, -0.472, 0.609, -0.0304, -1.12, 1.04],
        [-1.32, -0.244, -0.074, -0.0301, 2.39, -0.724, -0.71, -1.52, 0.664, -0.126, 0.266, -0.228, 1.77, 0.167],
        [1.08, 0.0808, 0.169, 0.314, 0.513, 0.159, -0.344, -0.387, -0.0114, 0.0791, -0.00937, 0.00991, 0.199, 0.4],
        [-0.416, -0.0231, -0.252, -0.5, 0.561, -0.303, -0.328, 0.00966, 0.137, 0.337, 0.0744, -0.508, 0.0245, -0.129],
        [-0.163, 0.299, 0.0309, -0.115, 0.358, 0.379, -0.289, 2.77, -0.0644, 2.52, -0.922, 0.108, -1.99, 2.22],
        [0.857, -0.223, 0.0991, -0.164, -0.833, -1.11, -1.38, 0.795, -0.236, -0.598, 1.89, -0.0879, -0.155, -0.212],
        [-0.599, -0.207, 0.0123, -0.0495, -0.0935, 0.513, 1.14, -1.96, 1.29, -1.41, 1.69, 0.0992, -1.44, -0.798],
        [0.842, -0.375, 0.0888, 0.17, -2.05, -0.7, -0.524, -1.93, 2.04, 1.52, 0.167, 0.258, -1.2, -1.32],
        [1.22, -0.418, -0.357, 0.119, 0.00848, 0.0665, -0.23, -0.347, -0.0855, -0.0506, -0.14, 0.405, 0.135, -1.25],
        [1.57, -0.374, -0.0173, 0.055, 1.28, -0.494, -0.105, 0.264, 0.282, 0.297, -0.102, 0.294, 1.25, 1.05],
        [0.868, -0.165, 0.651, 0.531, -0.0435, 0.208, 0.0513, -0.0396, 0.0174, -0.0906, -0.00658, 0.233, -0.0835, -2.36],
        [0.48, -0.616, 0.0916, 0.227, -0.507, 0.0394, -0.216, -2.31, 0.657, 0.865, 0.0824, -0.0884, 2.11, 0.728]
    ]
    private static let answer: [Float] = [3.15, 2.04, -2.74, -1.77, 3.5, -1.89, -2.15, -2.42, 3.51, -1.76, 4.03, 2.98, -3.54]
=======
    // Fitted to the voice of the app's own robot, `RobotVoice`, high and low, fast and slow, clear and mumbling, with words of several
    // languages and with words that don't exist, and to made-up noise, tones, Morse code, data and music. All of it went through FM, AM
    // and single sideband with noise and fading. Nobody's recordings are in it, and nothing that macOS said.
    private static let usual: [Float] = [1.61, 0.605, 0.456, 0.0785, 6.49, 1.89, 1.08, 2.11, 1.53, 0.327, 4.84, 0.198, 2.86]
    private static let spread: [Float] = [0.478, 0.185, 0.261, 0.0351, 7.49, 2.42, 1.19, 1.67, 0.486, 0.266, 4, 0.344, 2.93]
    private static let nodes: [[Float]] = [
        [0.425, -0.123, 0.0701, 0.102, -0.197, -0.472, -2.07, -0.548, 2.26, -0.145, 1.2, -0.00215, 0.625, 1.4],
        [-0.183, 0.0191, 0.0128, -0.129, 0.927, 1.66, 0.291, -0.141, -1.04, -1.1, -0.0181, 0.177, 3, 2.25],
        [0.648, -0.121, -0.0384, 0.127, 1.04, -0.00871, 0.641, 0.624, 0.505, 0.203, 0.87, -0.104, 1.02, 2.61],
        [-1, 0.203, 0.714, -0.0492, -0.0128, -0.0323, 0.282, 0.696, -0.098, 0.104, 0.164, -0.544, -0.324, 0.971],
        [-0.416, 0.168, 0.047, -0.0657, -0.0451, 0.16, -0.189, 3.94, -0.157, 2.81, -0.536, -0.14, -2.88, 3.03],
        [0.225, -0.00702, 0.0508, -0.0336, -2.06, 0.229, -0.822, 1.8, 0.553, -1.75, 1.56, 0.243, -0.854, 0.0268],
        [-0.134, -0.193, 0.0432, 0.0673, 0.294, 0.871, 0.0291, -2.22, 0.997, 0.397, 0.835, 0.244, -2.24, -0.998],
        [0.809, -0.0524, 0.0224, -0.0591, 0.54, -0.392, -3.4, 0.139, -1.08, 0.499, 0.812, -0.211, -0.0267, -1.28],
        [-0.913, 0.337, 0.301, 0.00372, -0.272, -0.0656, -0.089, 0.215, 0.0854, 0.00614, -0.221, 0.407, 0.259, -1.85],
        [-0.142, -0.38, -0.0338, 0.21, 0.414, -0.187, -1.49, -2.59, 1.12, 1.07, 0.146, -0.178, 2.67, 0.392],
        [0.948, 0.0504, -0.217, 0.859, -0.16, 0.321, -0.0614, 0.0448, -0.133, -0.088, 0.362, 0.381, -0.173, -2.54],
        [0.575, -0.0318, 0.0503, -0.0832, -0.988, 0.206, 1.11, 0.0621, -0.976, -0.464, -0.335, 0.29, -0.0473, 1.3]
    ]
    private static let answer: [Float] = [2.87, 3.29, -2.89, -2.51, 4.52, -2.09, -2.81, -2.92, 4.4, 2.91, 4.61, 3.64, -4.2]
>>>>>>> refs/heads/portable
}
