import Accelerate
import Foundation

/// Made-up phone masts for the demo and the tests: flat blocks of noise, as wide as real carriers are. Nothing in them
/// can be read, which is true of real ones for this app too.
enum DemoPhones {
    /// Where each sends, and how many dB above the noise it arrives.
    static let carriers: [(low: Double, high: Double, level: Float)] = [
        (768.5e6, 777.5e6, 18),                                                     // 10 MHz at 700 MHz
        (791.5e6, 800.5e6, 31), (801.5e6, 810.5e6, 24), (811.5e6, 820.5e6, 15),    // three of 10 MHz at 800 MHz
        (935.11e6, 935.29e6, 20), (937.31e6, 937.49e6, 16), (940.91e6, 941.09e6, 12), // GSM
        (942.85e6, 947.35e6, 22),                                                   // 5 MHz of LTE
        (952.88e6, 956.72e6, 19),                                                   // 3G
        (1_463e6, 1_481e6, 14),                                                     // 20 MHz, only towards phones
    ]
    private static let size = 8_192
    private static let setup = vDSP_create_fftsetup(13, FFTRadix(kFFTRadix2))!
    /// The noise of the demo, per hertz: it sums to about 4.8 × 10⁻⁹ over the 768 kHz received.
    private static let noise = 4.8e-9 / Rate.radio

    /// Adds what arrives around `centre`.
    static func add(_ x: inout IQ, centre: Double) {
        let half = Rate.radio / 2, step = Rate.radio / Double(size)
        let near = carriers.filter { $0.low < centre + half && $0.high > centre - half }
        guard !near.isEmpty else { return }
        var re = [Float](repeating: 0, count: size), im = re
        for c in near {
            // Each bin a random phase, so that it is noise, at the strength wanted.
            let a = Float((noise * step * pow(10, Double(c.level) / 10)).squareRoot())
            let from = Int(((max(c.low, centre - half) - centre) / step).rounded()), to = Int(((min(c.high, centre + half) - centre) / step).rounded())
            for k in from..<to {
                let p = Float.random(in: 0..<(2 * .pi)), i = (k + size) % size
                re[i] += a * cos(p); im[i] += a * sin(p)
            }
        }
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { m in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
                vDSP_fft_zip(setup, &split, 1, 13, FFTDirection(FFT_INVERSE))
            }
        }
        for i in 0..<min(x.count, size) { x.re[i] += re[i]; x.im[i] += im[i] }
    }
}
