import Accelerate
import Foundation

/// Complex samples, real and imaginary parts kept apart because Accelerate prefers it.
struct IQ {
    var re: [Float]
    var im: [Float]
    var count: Int { re.count }
    init(re: [Float] = [], im: [Float] = []) { self.re = re; self.im = im }
}

enum Rate {
    static let radio = 768_000.0
    static let audio = 48_000.0
    /// 10 ms. Divisible by every decimation factor used below.
    static let block = 7_680
}

func dB(_ power: Float) -> Float { 10 * log10(max(power, 1e-20)) }

/// Windowed-sinc low-pass with unity gain at zero frequency.
func lowpass(cutoff: Double, rate: Double, taps n: Int) -> [Float] {
    let m = Double(n - 1) / 2, fc = cutoff / rate
    var h = (0..<n).map { i -> Double in
        let x = Double(i) - m
        let sinc = x == 0 ? 2 * fc : sin(2 * .pi * fc * x) / (.pi * x)
        let t = 2 * Double.pi * Double(i) / Double(n - 1)
        return sinc * (0.42 - 0.5 * cos(t) + 0.08 * cos(2 * t))
    }
    let sum = h.reduce(0, +)
    h = h.map { $0 / sum }
    return h.map(Float.init)
}

/// Streaming FIR filter that can also lower the sample rate.
final class FIR {
    private let taps: [Float]
    private let factor: Int
    private var buffer: [Float]

    init(_ taps: [Float], by factor: Int = 1) {
        self.taps = taps
        self.factor = factor
        buffer = [Float](repeating: 0, count: taps.count - 1)
    }

    func callAsFunction(_ x: [Float]) -> [Float] {
        precondition(x.count % factor == 0)
        buffer.append(contentsOf: x)
        let n = x.count / factor
        var out = [Float](repeating: 0, count: n)
        vDSP_desamp(buffer, factor, taps, &out, vDSP_Length(n), vDSP_Length(taps.count))
        buffer.removeFirst(x.count)
        return out
    }
}

/// Shifts a signal down in frequency by `shift` Hz.
final class Mixer {
    private let step: Double
    private var phase = 0.0

    init(shift: Double, rate: Double) { step = shift / rate * 2 * .pi }

    func callAsFunction(_ x: IQ) -> IQ {
        let n = x.count
        var angle = [Float](repeating: 0, count: n), s = angle, c = angle
        var start = Float(phase), inc = Float(step), length = Int32(n)
        vDSP_vramp(&start, &inc, &angle, 1, vDSP_Length(n))
        vvsincosf(&s, &c, angle, &length)
        phase = (phase + step * Double(n)).truncatingRemainder(dividingBy: 2 * .pi)
        var out = IQ(re: angle, im: angle)
        vDSP_vmma(x.re, 1, c, 1, x.im, 1, s, 1, &out.re, 1, vDSP_Length(n))
        vDSP_vmmsb(x.im, 1, c, 1, x.re, 1, s, 1, &out.im, 1, vDSP_Length(n))
        return out
    }
}

/// Averaged power spectrum, lowest frequency first. A full-scale tone reads about 0 dB.
final class Spectrum {
    let size: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private let window: [Float]
    private let scale: Float
    /// Noise in one bin relative to noise in one bin's width (1.5 for a Hann window).
    static let noiseBandwidth: Float = 1.5

    init(_ size: Int = 4096) {
        self.size = size
        log2n = vDSP_Length(log2(Double(size)).rounded())
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(size))) }
        let sum = window.reduce(0, +)
        scale = 1 / (sum * sum)
    }
    deinit { vDSP_destroy_fftsetup(setup) }

    var binWidth: Double { Rate.radio / Double(size) }

    func power(_ x: IQ) -> [Float] {
        var total = [Float](repeating: 0, count: size), mag = total, re = total, im = total
        var frames = 0
        var start = 0
        while start + size <= x.count {
            x.re.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + start, 1, window, 1, &re, 1, vDSP_Length(size)) }
            x.im.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + start, 1, window, 1, &im, 1, vDSP_Length(size)) }
            re.withUnsafeMutableBufferPointer { r in
                im.withUnsafeMutableBufferPointer { i in
                    var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    vDSP_fft_zip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &mag, 1, vDSP_Length(size))
                }
            }
            vDSP.add(total, mag, result: &total)
            frames += 1
            start += size / 2
        }
        guard frames > 0 else { return total }
        vDSP.multiply(scale / Float(frames), total, result: &total)
        return Array(total[(size / 2)...] + total[..<(size / 2)])
    }
}

enum Mode: String, Codable, CaseIterable {
    /// `dab` is one station of a DAB block, played from the whole block, not by a demodulator of its own.
    case wfm, nfm, am, usb, lsb, cw, lrpt, dab, none

    var title: String {
        switch self {
        case .wfm: "FM"
        case .nfm: "Narrow FM"
        case .am: "AM"
        case .usb: "USB"
        case .lsb: "LSB"
        case .cw: "CW"
        case .lrpt: "Weather picture"
        case .dab: "DAB+"
        case .none: "Not playable"
        }
    }
    /// Width of the part of the spectrum this mode occupies.
    var width: Double {
        switch self {
        case .wfm: 150_000
        case .nfm: 12_500
        case .am: 9_000
        case .usb, .lsb: 2_700
        case .cw: 500
        case .lrpt: 115_000
        case .dab: 1_536_000
        case .none: 0
        }
    }
}

/// Keeps speech at a steady loudness: quick to turn down, slow to turn up.
private struct Leveler {
    private var peak: Float = 0

    mutating func apply(_ x: inout [Float]) {
        let now = vDSP.maximumMagnitude(x)
        peak = now > peak ? now : peak * 0.995 + now * 0.005
        if peak > 1e-9 { vDSP.multiply(0.5 / peak, x, result: &x) }
    }
}

/// Turns one signal inside the received window into 48 kHz audio.
final class Demodulator {
    let mode: Mode
    /// In-channel power of the last block, linear, full scale = 1.
    private(set) var power: Float = 0
    /// FM only: everything the station transmits, at 192 kHz, before it is cut down to the sound.
    private(set) var multiplex: [Float] = []
    /// The sound before its loudness is evened out, which is what decoders want.
    private(set) var plain: [Float] = []
    /// Narrow FM only: what the FM detector gives before the filter for voices. Data sent at 4,800 symbols a second
    /// reaches 2.9 kHz, and that filter would smear one symbol into the next.
    private(set) var wide: [Float] = []
    /// AM only: strength of the signal within 12 kHz either side, wide enough for what navigation beacons send.
    private(set) var envelope: [Float] = []
    /// Weather satellites only: the whole signal at 192 kHz, its frequency at zero.
    private(set) var baseband = IQ()
    /// Whether to measure `swing`, which costs a little.
    var measures = false
    /// How much the strength and how much the phase moved in the last block. In AM a voice moves the strength, in FM the
    /// phase. Noise moves both alike, so comparing the two is fair also when the signal is weak.
    private(set) var swing: (am: Float, fm: Float) = (0, 0)
    private var measuredLast: (re: Float, im: Float) = (1, 0), measured = 0

    private let mixer: Mixer
    private let first: (FIR, FIR)
    private let channel: (FIR, FIR)?
    private let audio: FIR?
    private let restore: Mixer?
    private var lastRe: Float = 1, lastIm: Float = 0
    private var carrier: Float = 0
    private var memory: Float = 0
    private var blocked: (x: Float, y: Float) = (0, 0)
    private var leveler = Leveler()

    /// `offset` is the signal's frequency relative to the centre of the window.
    init(mode: Mode, offset: Double) {
        self.mode = mode
        func pair(_ taps: [Float], by n: Int = 1) -> (FIR, FIR) { (FIR(taps, by: n), FIR(taps, by: n)) }
        let toAudio = lowpass(cutoff: 12_000, rate: Rate.radio, taps: 193)
        switch mode {
        case .wfm, .none, .dab:
            mixer = Mixer(shift: offset, rate: Rate.radio)
            first = pair(lowpass(cutoff: 95_000, rate: Rate.radio, taps: 65), by: 4)
            channel = nil
            audio = FIR(lowpass(cutoff: 15_000, rate: 192_000, taps: 97), by: 4)
            restore = nil
        case .lrpt:
            mixer = Mixer(shift: offset, rate: Rate.radio)
            first = pair(lowpass(cutoff: 75_000, rate: Rate.radio, taps: 97), by: 4)
            channel = nil
            audio = nil
            restore = nil
        case .nfm:
            mixer = Mixer(shift: offset, rate: Rate.radio)
            first = pair(toAudio, by: 16)
            channel = pair(lowpass(cutoff: 6_500, rate: Rate.audio, taps: 65))
            audio = FIR(lowpass(cutoff: 3_300, rate: Rate.audio, taps: 65))
            restore = nil
        case .am:
            mixer = Mixer(shift: offset, rate: Rate.radio)
            first = pair(toAudio, by: 16)
            channel = pair(lowpass(cutoff: 4_500, rate: Rate.audio, taps: 97))
            audio = nil
            restore = nil
        case .usb, .lsb:
            // Centre the voice sideband on zero, cut away the rest, then put it back.
            let middle = mode == .usb ? 1_500.0 : -1_500.0
            mixer = Mixer(shift: offset + middle, rate: Rate.radio)
            first = pair(toAudio, by: 16)
            channel = pair(lowpass(cutoff: 1_300, rate: Rate.audio, taps: 257))
            audio = nil
            restore = Mixer(shift: -middle, rate: Rate.audio)
        case .cw:
            mixer = Mixer(shift: offset, rate: Rate.radio)
            first = pair(toAudio, by: 16)
            channel = pair(lowpass(cutoff: 250, rate: Rate.audio, taps: 513))
            audio = nil
            restore = Mixer(shift: -700, rate: Rate.audio)   // heard as a 700 Hz tone
        }
    }

    func process(_ x: IQ) -> [Float] {
        let mixed = mixer(x)
        var z = IQ(re: first.0(mixed.re), im: first.1(mixed.im))
        if mode == .am { envelope = vDSP.hypot(z.re, z.im) }
        if let channel { z = IQ(re: channel.0(z.re), im: channel.1(z.im)) }
        power = vDSP.meanSquare(z.re) + vDSP.meanSquare(z.im)
        if measures {
            // While the filters fill, the phase jumps about.
            let s = Self.swing(z, after: &measuredLast)
            measured += 1; swing = measured > 2 ? s : (0, 0)
        }
        switch mode {
        case .lrpt:
            baseband = z
            return [Float](repeating: 0, count: x.count / 16)    // it sounds like noise, so it stays silent
        case .wfm, .none, .dab:
            multiplex = discriminate(z, gain: Float(192_000 / (2 * Double.pi * 75_000)))
            var y = audio!(multiplex)
            smooth(&y, seconds: 50e-6)   // European de-emphasis
            return y
        case .nfm:
            wide = discriminate(z, gain: Float(Rate.audio / (2 * Double.pi * 3_500)))
            var y = audio!(wide)
            plain = y
            blockLow(&y, below: 250)     // removes repeater access tones
            return y
        case .am:
            var env = [Float](repeating: 0, count: z.count), n = Int32(z.count)
            vDSP_vmma(z.re, 1, z.re, 1, z.im, 1, z.im, 1, &env, 1, vDSP_Length(z.count))
            vvsqrtf(&env, env, &n)
            let mean = vDSP.mean(env)
            carrier = carrier == 0 ? mean : carrier * 0.95 + mean * 0.05
            vDSP.multiply(0.6 / max(carrier, 1e-9), env, result: &env)
            blockLow(&env, below: 100)
            plain = env
            return vDSP.clip(env, to: -1...1)
        case .usb, .lsb, .cw:
            var y = restore!(z).re
            plain = y
            leveler.apply(&y)
            return y
        }
    }

    /// Each as a variance, the strength relative to its mean, and both without the slow drift of a carrier that is a little off.
    private static func swing(_ z: IQ, after last: inout (re: Float, im: Float)) -> (am: Float, fm: Float) {
        let n = z.count
        var strength = vDSP.hypot(z.re, z.im)
        let mean = vDSP.mean(strength)
        guard n > 8, mean > 0 else { return (0, 0) }
        vDSP.multiply(1 / mean, strength, result: &strength)
        // What strays at right angles to the carrier, once its steady turning is taken out. Noise moves that exactly as much
        // as the strength, however weak the signal, so only a voice tips the balance: in FM it turns the carrier, in AM it
        // changes its strength. Following the phase itself would not do: where noise pulls the strength down near nothing,
        // the phase slips by whole turns, which looks like a lot of FM.
        var tr: Float = 0, ti: Float = 0, (pr, pi) = last
        for i in 0..<n {
            let r = z.re[i], m = z.im[i]
            tr += r * pr + m * pi; ti += m * pr - r * pi
            (pr, pi) = (r, m)
        }
        last = (pr, pi)
        // From one sample to the next, noise blurs the turning a lot, and over a whole block that adds up. Over a longer gap the
        // turning is measured more finely, and the coarser estimate before tells which whole turn it belongs to.
        var turn = atan2(ti, tr), gap = 1
        while gap * 4 <= n / 2 {
            gap *= 4
            var gr: Float = 0, gi: Float = 0
            for i in 0..<(n - gap) {
                let (r, m, r0, m0) = (z.re[i + gap], z.im[i + gap], z.re[i], z.im[i])
                gr += r * r0 + m * m0; gi += m * r0 - r * m0
            }
            let measured = atan2(gi, gr), expected = turn * Float(gap)
            turn = (measured + 2 * .pi * ((expected - measured) / (2 * .pi)).rounded()) / Float(gap)
        }
        var re = [Float](repeating: 0, count: n), im = re, sr: Float = 0, si: Float = 0
        for i in 0..<n {
            let c = cos(turn * Float(i)), s = sin(turn * Float(i))
            re[i] = z.re[i] * c + z.im[i] * s; im[i] = z.im[i] * c - z.re[i] * s
            sr += re[i]; si += im[i]
        }
        let middle = atan2(si, sr), c = cos(middle) / mean, s = sin(middle) / mean
        let across = (0..<n).map { im[$0] * c - re[$0] * s }
        return (leftOver(strength), leftOver(across))
    }
    /// The variance of what the straight line that fits best leaves.
    private static func leftOver(_ y: [Float]) -> Float {
        let middle = Float(y.count - 1) / 2, mean = vDSP.mean(y)
        var xy: Float = 0, xx: Float = 0, yy: Float = 0
        for (i, v) in y.enumerated() { let dx = Float(i) - middle, dy = v - mean; xy += dx * dy; xx += dx * dx; yy += dy * dy }
        return max(0, (yy - xy * xy / xx) / Float(y.count))
    }

    private func discriminate(_ z: IQ, gain: Float) -> [Float] {
        let n = z.count
        let pr = [lastRe] + z.re.dropLast(), pi = [lastIm] + z.im.dropLast()
        lastRe = z.re[n - 1]; lastIm = z.im[n - 1]
        var up = [Float](repeating: 0, count: n), across = up, out = up, length = Int32(n)
        vDSP_vmmsb(z.im, 1, pr, 1, z.re, 1, pi, 1, &up, 1, vDSP_Length(n))
        vDSP_vmma(z.re, 1, pr, 1, z.im, 1, pi, 1, &across, 1, vDSP_Length(n))
        vvatan2f(&out, up, across, &length)
        return vDSP.multiply(gain, out)
    }

    private func smooth(_ y: inout [Float], seconds: Double) {
        let a = Float(1 - exp(-1 / (Rate.audio * seconds)))
        for i in y.indices { memory += a * (y[i] - memory); y[i] = memory }
    }

    private func blockLow(_ y: inout [Float], below hz: Double) {
        let a = Float(exp(-2 * Double.pi * hz / Rate.audio))
        for i in y.indices {
            let out = a * (blocked.y + y[i] - blocked.x)
            blocked = (y[i], out)
            y[i] = out
        }
    }
}
