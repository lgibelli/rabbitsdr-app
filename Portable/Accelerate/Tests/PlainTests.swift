// The functions next to the simplest possible way of doing the same. For the systems where there is no library of Apple's to compare with.
#if canImport(PortableMaths)
import PortableMaths
#else
import Accelerate
#endif
import Foundation
import XCTest

final class PlainTests: XCTestCase {
    private var state: UInt64 = 7
    private func some(_ n: Int, _ range: ClosedRange<Float> = -1...1) -> [Float] {
        (0..<n).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + (range.upperBound - range.lowerBound) * Float(state >> 40) / Float(1 << 24)
        }
    }
    private func same(_ a: [Float], _ b: [Double], _ limit: Double, _ what: @autoclosure () -> String, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, what(), line: line)
        let size = max(b.map(abs).max() ?? 0, 1e-30), off = zip(a, b).map { abs(Double($0) - $1) }.max() ?? 0
        XCTAssertLessThanOrEqual(off / size, limit, what(), line: line)
    }

    func testTransforms() throws {
        for n in Array(1...260) + [1_920, 2_048, 4_096] {
            let m = n.trailingZeroBitCount, odd = n >> m, isPossible = odd == 1 || [3, 5, 15].contains(odd) && m >= 3
            for back in [false, true] {
                guard let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: n, direction: back ? .inverse : .forward, transformType: .complexComplex, ofType: Float.self) else { XCTAssertFalse(isPossible, "\(n)"); continue }
                XCTAssertTrue(isPossible || [60, 90, 180].contains(n), "\(n)")
                let x = some(n), y = some(n), turn = (0..<n).map { (cos(2 * .pi * Double($0) / Double(n)), (back ? 1 : -1) * sin(2 * .pi * Double($0) / Double(n))) }
                var re = [Double](repeating: 0, count: n), im = re
                for k in 0..<n { for i in 0..<n { let t = turn[i * k % n]; re[k] += Double(x[i]) * t.0 - Double(y[i]) * t.1; im[k] += Double(x[i]) * t.1 + Double(y[i]) * t.0 } }
                let z = dft.transform(real: x, imaginary: y)
                same(z.real + z.imaginary, re + im, 1e-6, "length \(n), back: \(back)")
                guard odd == 1 else { continue }
                let setup = vDSP_create_fftsetup(vDSP_Length(m + 1), FFTRadix(kFFTRadix2))!
                defer { vDSP_destroy_fftsetup(setup) }
                var a = x, b = y
                a.withUnsafeMutableBufferPointer { a in b.withUnsafeMutableBufferPointer { b in
                    var z = DSPSplitComplex(realp: a.baseAddress!, imagp: b.baseAddress!)
                    vDSP_fft_zip(setup, &z, 1, vDSP_Length(m), FFTDirection(back ? FFT_INVERSE : FFT_FORWARD))
                } }
                same(a + b, re + im, 1e-6, "length \(n) on the spot, back: \(back)")
            }
        }
    }

    func testRealNumbersThereAndBack() throws {
        for n in [2, 4, 8, 16, 48, 80, 240, 1_024, 3_840] {
            let x = some(n), even = (0..<n / 2).map { x[2 * $0] }, odd = (0..<n / 2).map { x[2 * $0 + 1] }
            let there = try vDSP.DiscreteFourierTransform(previous: nil, count: n, direction: .forward, transformType: .complexReal, ofType: Float.self).transform(real: even, imaginary: odd)
            func part(_ k: Int, _ wave: (Double) -> Double) -> Double { 2 * x.enumerated().reduce(0) { $0 + Double($1.1) * wave(2 * .pi * Double($1.0 * k % n) / Double(n)) } }
            same(there.real, (0..<n / 2).map { part($0, cos) }, 1e-6, "\(n)")
            same(there.imaginary, [part(n / 2, cos)] + (1..<max(1, n / 2)).map { -part($0, sin) }, 1e-6, "\(n)")
            let back = try vDSP.DiscreteFourierTransform(previous: nil, count: n, direction: .inverse, transformType: .complexReal, ofType: Float.self).transform(real: there.real, imaginary: there.imaginary)
            same(back.real + back.imaginary, (even + odd).map { Double($0) * Double(2 * n) }, 1e-6, "\(n)")
        }
    }

    func testFilters() {
        let x = some(3_000), f = some(400)
        for p in [1, 3, 4, 7, 8, 12, 65, 97, 193, 400] { for by in [1, 2, 4, 16] { for n in [0, 1, 3, 4, 6, 41] {
            var a = [Float](repeating: 0, count: n)
            vDSP_desamp(x, by, f, &a, vDSP_Length(n), vDSP_Length(p))
            same(a, (0..<n).map { i in (0..<p).reduce(0) { $0 + Double(x[i * by + $1]) * Double(f[$1]) } }, 1e-5, "by \(by), \(p) filter values, \(n) results")
        } }
            same(vDSP.convolve(x, withKernel: f[..<p]), (0..<3_000 - p).map { i in (0..<p).reduce(0) { $0 + Double(x[i + $1]) * Double(f[p - 1 - $1]) } }, 1e-5, "\(p)")
            same(vDSP.correlate(x, withKernel: f[..<p]), (0..<3_000 - p).map { i in (0..<p).reduce(0) { $0 + Double(x[i + $1]) * Double(f[$1]) } }, 1e-5, "\(p)")
        }
    }

    func testMatrices() {
        let a = some(40_000), b = some(40_000)
        for (m, n, k) in [(1, 1, 1), (1, 40, 30), (3, 17, 9), (6, 16, 5), (7, 33, 20), (13, 1, 50), (40, 50, 60), (20, 20, 400)] { for turned in [false, true] {
            var c = [Float](repeating: 0.5, count: m * n)
            cblas_sgemm(CblasRowMajor, CblasNoTrans, turned ? CblasTrans : CblasNoTrans, Int32(m), Int32(n), Int32(k), 2, a, Int32(k), b, Int32(turned ? k : n), 1, &c, Int32(n))
            same(c, (0..<m * n).map { i in (0..<k).reduce(0.5) { $0 + 2 * Double(a[i / n * k + $1]) * Double(turned ? b[i % n * k + $1] : b[$1 * n + i % n]) } }, 3e-6, "\(m) x \(n) x \(k), turned: \(turned)")
        } }
    }

    func testCurves() {
        let x = some(5_000, -20...20) + some(5_000, -20_000...20_000) + [0, 1e9], y = some(10_002), small = some(10_002, -20...20)
        var n = Int32(x.count), s = x, c = x
        vvsincosf(&s, &c, x, &n)
        same(s, x.map { sin(Double($0)) }, 2e-7, "sin"); same(c, x.map { cos(Double($0)) }, 2e-7, "cos")
        vvatan2f(&s, y, x, &n); same(s, zip(y, x).map { atan2(Double($0), Double($1)) }, 2e-7, "atan2")
        vvtanhf(&s, small, &n); same(s, small.map { tanh(Double($0)) }, 2e-7, "tanh")
        for (x, name) in [(small, "small"), (some(10_002, 0...1e-3), "tiny")] {
            vvexpf(&s, x, &n); XCTAssertLessThan(zip(s, x).map { abs(Double($0) / exp(Double($1)) - 1) }.max()!, 2e-7, name)
            let p = x.map { abs($0) + 1e-6 }
            vvlogf(&s, p, &n); same(s, p.map { log(Double($0)) }, 2e-7, name)
            vvsqrtf(&s, p, &n); same(s, p.map { Double($0).squareRoot() }, 1e-7, name)
            vvrecf(&s, p, &n); same(s, p.map { 1 / Double($0) }, 1e-7, name)
        }
        var out: [Float] = [.infinity, -.infinity, 100, -200, .nan], five = Int32(5)
        vvexpf(&out, out, &five)
        XCTAssertEqual(out[..<4], [.infinity, 0, .infinity, 0]); XCTAssertTrue(out[4].isNaN)
    }

    func testOneByOne() {
        let a = some(300, 0.5...2), b = some(300, 0.5...2), c = some(300), d = some(300)
        for n in [0, 1, 5, 16, 100] { for s in [1, 3] {
            func check(_ name: String, _ work: (inout [Float], vDSP_Length) -> Void, _ right: (Double, Double, Double, Double) -> Double) {
                var z = [Float](repeating: 9, count: 300)
                work(&z, vDSP_Length(n))
                same((0..<n).map { z[$0 * s] }, (0..<n).map { right(Double(a[$0 * s]), Double(b[$0 * s]), Double(c[$0 * s]), Double(d[$0 * s])) }, 2.4e-7, "\(name), \(n), stride \(s)")
                XCTAssertEqual(z.count { $0 == 9 }, 300 - n, name)
            }
            var k: Float = 0.75, m: Float = -0.3
            check("add", { vDSP_vadd(a, s, b, s, &$0, s, $1) }) { a, b, _, _ in a + b }
            check("subtract", { vDSP_vsub(a, s, b, s, &$0, s, $1) }) { a, b, _, _ in b - a }
            check("multiply", { vDSP_vmul(a, s, b, s, &$0, s, $1) }) { a, b, _, _ in a * b }
            check("divide", { vDSP_vdiv(a, s, b, s, &$0, s, $1) }) { a, b, _, _ in b / a }
            check("a + k", { vDSP_vsadd(a, s, &k, &$0, s, $1) }) { a, _, _, _ in a + 0.75 }
            check("a k", { vDSP_vsmul(a, s, &k, &$0, s, $1) }) { a, _, _, _ in a * 0.75 }
            check("a / k", { vDSP_vsdiv(a, s, &k, &$0, s, $1) }) { a, _, _, _ in a / 0.75 }
            check("at least k", { vDSP_vthr(a, s, &k, &$0, s, $1) }) { a, _, _, _ in max(a, 0.75) }
            check("square", { vDSP_vsq(a, s, &$0, s, $1) }) { a, _, _, _ in a * a }
            check("a b + c", { vDSP_vma(a, s, b, s, c, s, &$0, s, $1) }) { a, b, c, _ in a * b + c }
            check("a k + c", { vDSP_vsma(a, s, &k, c, s, &$0, s, $1) }) { a, _, c, _ in a * 0.75 + c }
            check("a k + c m", { vDSP_vsmsma(a, s, &k, c, s, &m, &$0, s, $1) }) { a, _, c, _ in a * 0.75 + c * Double(m) }
            check("a b + c d", { vDSP_vmma(a, s, b, s, c, s, d, s, &$0, s, $1) }) { $0 * $1 + $2 * $3 }
            check("a b - c d", { vDSP_vmmsb(a, s, b, s, c, s, d, s, &$0, s, $1) }) { $0 * $1 - $2 * $3 }
            func sum(_ name: String, _ work: (inout Float) -> Void, _ right: Double) { var z: Float = 9; work(&z); XCTAssertEqual(Double(z), right, accuracy: 2e-6 * Double(max(n, 1)), name) }
            let p = (0..<n).map { Double(a[$0 * s]) }, q = (0..<n).map { Double(c[$0 * s]) }
            sum("dot", { vDSP_dotpr(a, s, c, s, &$0, vDSP_Length(n)) }, zip(p, q).reduce(0) { $0 + $1.0 * $1.1 })
            sum("squares", { vDSP_svesq(a, s, &$0, vDSP_Length(n)) }, p.reduce(0) { $0 + $1 * $1 })
            if n > 0 { sum("mean", { vDSP_meanv(a, s, &$0, vDSP_Length(n)) }, p.reduce(0, +) / Double(n)); sum("mean square", { vDSP_measqv(a, s, &$0, vDSP_Length(n)) }, p.reduce(0) { $0 + $1 * $1 } / Double(n)) }
        } }
        XCTAssertEqual(vDSP.mean([1, 2, 6] as [Float]), 3); XCTAssertEqual(vDSP.sum([1, 2, 6] as [Double]), 9); XCTAssertEqual(vDSP.maximumMagnitude([1, -2.5, 2] as [Float]), 2.5)
        XCTAssertEqual(vDSP.add(1, [1, 2] as [Float]), [2, 3]); XCTAssertEqual(vDSP.divide([1, 2] as [Float], 2), [0.5, 1]); XCTAssertEqual(vDSP.clip([-3, 0.5, 3] as [Float], to: -1...1), [-1, 0.5, 1])
        XCTAssertEqual(vDSP.hypot([3, 0] as [Float], [4, -2] as [Float]), [5, 2]); XCTAssertEqual(vDSP.integerToFloatingPoint([0, 7, 255] as [UInt8], floatingPointType: Float.self), [0, 7, 255])
        XCTAssertEqual(vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: 4, isHalfWindow: false), [0, 0.5, 1, 0.5])
    }
}
