// How long ours take compared with Apple's, at the sizes the receiver uses. Prints a table: RABBITSDR_SPEED=1 swift test -c release ... --filter SpeedTests
#if canImport(Darwin)
import Accelerate
import PortableMaths
import XCTest

final class SpeedTests: XCTestCase {
    /// The shortest of many tries, because everything else that runs on the computer only makes it longer.
    private func compare(_ name: String, _ theirs: () -> Void, _ ours: () -> Void) {
        func time(_ work: () -> Void) -> Double {
            var once = 1.0
            for _ in 0..<5 { once = min(once, ContinuousClock().measure(work) / .seconds(1)) }
            let times = max(1, Int(2e-4 / max(once, 1e-9)))
            return (0..<200).reduce(1.0) { best, _ in min(best, ContinuousClock().measure { for _ in 0..<times { work() } } / .seconds(1) / Double(times)) }
        }
        let a = time(theirs), b = time(ours)
        print(name.padding(toLength: 44, withPad: " ", startingAt: 0) + String(format: "Apple %8.2f µs, ours %8.2f µs, %.2f times as long", a * 1e6, b * 1e6, b / a))
    }

    func testSpeed() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RABBITSDR_SPEED"] == "1", "only when asked for")
        var dice = Dice()
        let x = dice.floats(300_000), y = dice.floats(300_000)
        var z = [Float](repeating: 0, count: 300_000), w = z
        for (by, taps, n) in [(4, 65, 1_920), (16, 193, 480), (3, 65, 2_560), (1, 257, 480), (120, 961, 40)] as [(Int, UInt, UInt)] {
            compare("vDSP_desamp by \(by), \(taps) values, \(n) results", { Accelerate.vDSP_desamp(x, by, y, &z, n, taps) }, { PortableMaths.vDSP_desamp(x, by, y, &z, n, taps) })
        }
        let long = Array(x[..<4_800]), kernel = Array(y[..<129])
        compare("vDSP.convolve 4,800 with 129", { z = Accelerate.vDSP.convolve(long, withKernel: kernel) }, { z = PortableMaths.vDSP.convolve(long, withKernel: kernel) })
        z = w
        for n: UInt in [65, 1_024] { compare("vDSP_dotpr \(n)", { Accelerate.vDSP_dotpr(x, 1, y, 1, &z, n) }, { PortableMaths.vDSP_dotpr(x, 1, y, 1, &z, n) }) }
        for k: UInt in [10, 11, 12, 14] {
            let theirs = Accelerate.vDSP_create_fftsetup(k, 0)!, ours = PortableMaths.vDSP_create_fftsetup(k, 0)!
            defer { Accelerate.vDSP_destroy_fftsetup(theirs); PortableMaths.vDSP_destroy_fftsetup(ours) }
            z.withUnsafeMutableBufferPointer { re in w.withUnsafeMutableBufferPointer { im in
                // There and back again would grow without end, so the numbers are fetched anew each time.
                func fetch() { re.baseAddress!.update(from: x, count: 1 << Int(k)); im.baseAddress!.update(from: y, count: 1 << Int(k)) }
                var a = Accelerate.DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!), b = PortableMaths.DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                compare("vDSP_fft_zip \(1 << k)", { fetch(); Accelerate.vDSP_fft_zip(theirs, &a, 1, k, 1) }, { fetch(); PortableMaths.vDSP_fft_zip(ours, &b, 1, k, 1) })
            } }
        }
        for n in [768, 1_920, 3_840, 4_096, 7_680] {
            let theirs = try Accelerate.vDSP.DiscreteFourierTransform(previous: nil, count: n, direction: .forward, transformType: .complexComplex, ofType: Float.self)
            let ours = try PortableMaths.vDSP.DiscreteFourierTransform(previous: nil, count: n, direction: .forward, transformType: .complexComplex, ofType: Float.self)
            let re = Array(x[..<n]), im = Array(y[..<n])
            compare("DiscreteFourierTransform \(n)", { (z, w) = theirs.transform(real: re, imaginary: im) }, { (z, w) = ours.transform(real: re, imaginary: im) })
        }
        z = [Float](repeating: 0, count: 300_000); w = z
        for (m, n, k, turned) in [(64, 64, 64, false), (32, 192, 64, true), (1, 768, 256, true), (64, 800, 64, false)] as [(Int, Int, Int, Bool)] {
            compare("cblas_sgemm \(m) x \(n) x \(k)\(turned ? ", b turned" : "")",
                    { Accelerate.cblas_sgemm(Accelerate.CblasRowMajor, Accelerate.CblasNoTrans, turned ? Accelerate.CblasTrans : Accelerate.CblasNoTrans, .init(m), .init(n), .init(k), 1, x, .init(k), y, .init(turned ? k : n), 0, &z, .init(n)) },
                    { PortableMaths.cblas_sgemm(PortableMaths.CblasRowMajor, PortableMaths.CblasNoTrans, turned ? PortableMaths.CblasTrans : PortableMaths.CblasNoTrans, Int32(m), Int32(n), Int32(k), 1, x, Int32(k), y, Int32(turned ? k : n), 0, &z, Int32(n)) })
        }
        compare("vDSP_mmul 162 x 1 x 160", { Accelerate.vDSP_mmul(x, 1, y, 1, &z, 1, 162, 1, 160) }, { PortableMaths.vDSP_mmul(x, 1, y, 1, &z, 1, 162, 1, 160) })
        var n = Int32(7_680)
        let angles = (0..<7_680).map { Float($0) * 2.1 }
        compare("vvsincosf 7,680", { Accelerate.vvsincosf(&z, &w, angles, &n) }, { PortableMaths.vvsincosf(&z, &w, angles, &n) })
        compare("vvatan2f 7,680", { Accelerate.vvatan2f(&z, x, y, &n) }, { PortableMaths.vvatan2f(&z, x, y, &n) })
        compare("vvtanhf 7,680", { Accelerate.vvtanhf(&z, x, &n) }, { PortableMaths.vvtanhf(&z, x, &n) })
        compare("vDSP_vmma 7,680", { Accelerate.vDSP_vmma(x, 1, y, 1, y, 1, x, 1, &z, 1, 7_680) }, { PortableMaths.vDSP_vmma(x, 1, y, 1, y, 1, x, 1, &z, 1, 7_680) })
        let a = Array(x[..<4_096]), b = Array(y[..<4_096]), few = Array(x[..<10])
        compare("vDSP.add 4,096", { z = Accelerate.vDSP.add(a, b) }, { z = PortableMaths.vDSP.add(a, b) })
        compare("vDSP.hypot 4,096", { z = Accelerate.vDSP.hypot(a, b) }, { z = PortableMaths.vDSP.hypot(a, b) })
        compare("vDSP.sumOfSquares 4,096", { z[0] = Accelerate.vDSP.sumOfSquares(a) }, { z[0] = PortableMaths.vDSP.sumOfSquares(a) })
        compare("vDSP.mean 10", { z[0] += Accelerate.vDSP.mean(few) }, { z[0] += PortableMaths.vDSP.mean(few) })
    }
}
#endif
