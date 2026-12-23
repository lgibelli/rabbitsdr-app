// Every function next to Apple's, with the same random numbers. Only on Apple's systems, because elsewhere there is nothing to compare with.
#if canImport(Darwin)
import Accelerate
import PortableMaths
import XCTest

private typealias Theirs = Accelerate.vDSP
private typealias Ours = PortableMaths.vDSP
private typealias In = UnsafePointer<Float>
private typealias Out = UnsafeMutablePointer<Float>

/// The same numbers in every run.
struct Dice: RandomNumberGenerator {
    var state: UInt64 = 1
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func floats(_ n: Int, _ range: ClosedRange<Float> = -1...1) -> [Float] { (0..<n).map { _ in Float.random(in: range, using: &self) } }
    mutating func doubles(_ n: Int, _ range: ClosedRange<Double> = -1...1) -> [Double] { (0..<n).map { _ in Double.random(in: range, using: &self) } }
}

private let lengths = Array(0...40) + [63, 64, 65, 100, 127, 128, 129, 1_000, 4_099], strides = [1, 2, 3, 5], room = 5 * 4_099 + 8

/// The largest difference, compared with the largest number there is, so that a sum near zero of large numbers may be off as much as they are.
private func difference<T: BinaryFloatingPoint>(_ a: [T], _ b: [T], size: T = 0) -> T {
    guard a.count == b.count else { return .infinity }
    var most: T = 0, all = max(size, .leastNormalMagnitude)
    for (x, y) in zip(a, b) {
        if x.isNaN != y.isNaN || x.isInfinite != y.isInfinite { return .infinity }
        if !x.isFinite { if !x.isNaN && x != y { return .infinity }; continue }
        most = max(most, abs(x - y)); all = max(all, abs(y))
    }
    return most / all
}

private let eps = Float.ulpOfOne

/// Real and imaginary parts in memory of their own, for Apple's library and for ours.
private final class Pair {
    let re: UnsafeMutableBufferPointer<Float>, im: UnsafeMutableBufferPointer<Float>
    init(_ x: [Float], _ y: [Float]) { re = .allocate(capacity: x.count); im = .allocate(capacity: y.count); _ = re.initialize(from: x); _ = im.initialize(from: y) }
    deinit { re.deallocate(); im.deallocate() }
    func theirs(_ from: Int = 0) -> Accelerate.DSPSplitComplex { .init(realp: re.baseAddress! + from, imagp: im.baseAddress! + from) }
    func ours(_ from: Int = 0) -> PortableMaths.DSPSplitComplex { .init(realp: re.baseAddress! + from, imagp: im.baseAddress! + from) }
    var numbers: [Float] { Array(re) + Array(im) }
}

// MARK: One result for each value

final class ComparisonTests: XCTestCase {
    private var dice = Dice()

    /// Runs both with every length and different strides and beginnings. The numbers between the results have to stay as they are.
    private func compare(_ name: String, inputs: Int, within limit: Float = 2 * eps, of range: ClosedRange<Float> = -3...3,
                         _ theirs: ([In], [Int], Out, Int, UInt) -> Void, _ ours: ([In], [Int], Out, Int, UInt) -> Void) {
        let x = (0..<(inputs + 1) / 2).map { _ in Pair(dice.floats(room, range), dice.floats(room, range)) }, before = [Float](repeating: 77, count: room)
        for n in lengths { for turn in 0..<8 {
            let s = (0..<inputs).map { _ in turn < 4 ? 1 : strides.randomElement(using: &dice)! }, to = turn < 4 ? 1 : strides.randomElement(using: &dice)!, from = turn % 4
            let pointers = (0..<inputs).map { i in In((i % 2 == 0 ? x[i / 2].re : x[i / 2].im).baseAddress! + (from + i * turn) % 4) }
            var a = before, b = before
            a.withUnsafeMutableBufferPointer { theirs(pointers, s, $0.baseAddress! + from, to, UInt(n)) }
            b.withUnsafeMutableBufferPointer { ours(pointers, s, $0.baseAddress! + from, to, UInt(n)) }
            let d = difference(a.map { $0 == 77 ? 0 : $0 }, b.map { $0 == 77 ? 0 : $0 })
            XCTAssertLessThanOrEqual(d, limit, "\(name), \(n) numbers, strides \(s) and \(to), beginning at \(from)")
            XCTAssertEqual(a.indices.filter { a[$0] == 77 }, b.indices.filter { b[$0] == 77 }, "\(name) wrote somewhere else")
            if d > limit { return }
        } }
        withExtendedLifetime(x) {}
    }

    func testOneNumberFromOne() {
        compare("vsq", inputs: 1, { Accelerate.vDSP_vsq($0[0], $1[0], $2, $3, $4) }, { PortableMaths.vDSP_vsq($0[0], $1[0], $2, $3, $4) })
        for k: Float in [0.37, -2.5, 0] {
            var k = k
            compare("vsadd", inputs: 1, { Accelerate.vDSP_vsadd($0[0], $1[0], &k, $2, $3, $4) }, { PortableMaths.vDSP_vsadd($0[0], $1[0], &k, $2, $3, $4) })
            compare("vsmul", inputs: 1, { Accelerate.vDSP_vsmul($0[0], $1[0], &k, $2, $3, $4) }, { PortableMaths.vDSP_vsmul($0[0], $1[0], &k, $2, $3, $4) })
            compare("vthr", inputs: 1, within: 0, { Accelerate.vDSP_vthr($0[0], $1[0], &k, $2, $3, $4) }, { PortableMaths.vDSP_vthr($0[0], $1[0], &k, $2, $3, $4) })
            if k != 0 { compare("vsdiv", inputs: 1, { Accelerate.vDSP_vsdiv($0[0], $1[0], &k, $2, $3, $4) }, { PortableMaths.vDSP_vsdiv($0[0], $1[0], &k, $2, $3, $4) }) }
        }
    }

    func testOneNumberFromSeveral() {
        compare("vadd", inputs: 2, { Accelerate.vDSP_vadd($0[0], $1[0], $0[1], $1[1], $2, $3, $4) }, { PortableMaths.vDSP_vadd($0[0], $1[0], $0[1], $1[1], $2, $3, $4) })
        compare("vsub", inputs: 2, { Accelerate.vDSP_vsub($0[0], $1[0], $0[1], $1[1], $2, $3, $4) }, { PortableMaths.vDSP_vsub($0[0], $1[0], $0[1], $1[1], $2, $3, $4) })
        compare("vmul", inputs: 2, { Accelerate.vDSP_vmul($0[0], $1[0], $0[1], $1[1], $2, $3, $4) }, { PortableMaths.vDSP_vmul($0[0], $1[0], $0[1], $1[1], $2, $3, $4) })
        compare("vdiv", inputs: 2, of: 0.1...3, { Accelerate.vDSP_vdiv($0[0], $1[0], $0[1], $1[1], $2, $3, $4) }, { PortableMaths.vDSP_vdiv($0[0], $1[0], $0[1], $1[1], $2, $3, $4) })
        compare("vma", inputs: 3, { Accelerate.vDSP_vma($0[0], $1[0], $0[1], $1[1], $0[2], $1[2], $2, $3, $4) }, { PortableMaths.vDSP_vma($0[0], $1[0], $0[1], $1[1], $0[2], $1[2], $2, $3, $4) })
        compare("vmma", inputs: 4, { Accelerate.vDSP_vmma($0[0], $1[0], $0[1], $1[1], $0[2], $1[2], $0[3], $1[3], $2, $3, $4) }, { PortableMaths.vDSP_vmma($0[0], $1[0], $0[1], $1[1], $0[2], $1[2], $0[3], $1[3], $2, $3, $4) })
        compare("vmmsb", inputs: 4, { Accelerate.vDSP_vmmsb($0[0], $1[0], $0[1], $1[1], $0[2], $1[2], $0[3], $1[3], $2, $3, $4) }, { PortableMaths.vDSP_vmmsb($0[0], $1[0], $0[1], $1[1], $0[2], $1[2], $0[3], $1[3], $2, $3, $4) })
        var k: Float = 0.7, m: Float = -1.9
        compare("vsma", inputs: 2, { Accelerate.vDSP_vsma($0[0], $1[0], &k, $0[1], $1[1], $2, $3, $4) }, { PortableMaths.vDSP_vsma($0[0], $1[0], &k, $0[1], $1[1], $2, $3, $4) })
        compare("vsmsma", inputs: 2, { Accelerate.vDSP_vsmsma($0[0], $1[0], &k, $0[1], $1[1], &m, $2, $3, $4) }, { PortableMaths.vDSP_vsmsma($0[0], $1[0], &k, $0[1], $1[1], &m, $2, $3, $4) })
        compare("zvmags", inputs: 2, { p, s, z, iz, n in var x = Accelerate.DSPSplitComplex(realp: Out(mutating: p[0]), imagp: Out(mutating: p[1])); Accelerate.vDSP_zvmags(&x, s[0], z, iz, n) },
                { p, s, z, iz, n in var x = PortableMaths.DSPSplitComplex(realp: Out(mutating: p[0]), imagp: Out(mutating: p[1])); PortableMaths.vDSP_zvmags(&x, s[0], z, iz, n) })
    }

    func testTheResultWhereTheNumbersWere() {
        for n in lengths {
            let x = dice.floats(n + 3), y = dice.floats(n + 3)
            var a = x, b = x, k: Float = 1.7
            a.withUnsafeMutableBufferPointer { let p = $0.baseAddress! + 3; Accelerate.vDSP_vadd(p, 1, y, 1, p, 1, UInt(n)); Accelerate.vDSP_vsmul(p, 1, &k, p, 1, UInt(n)); Accelerate.vDSP_vma(p, 1, y, 1, p, 1, p, 1, UInt(n)); Accelerate.vDSP_vsma(y, 1, &k, p, 1, p, 1, UInt(n)) }
            b.withUnsafeMutableBufferPointer { let p = $0.baseAddress! + 3; PortableMaths.vDSP_vadd(p, 1, y, 1, p, 1, UInt(n)); PortableMaths.vDSP_vsmul(p, 1, &k, p, 1, UInt(n)); PortableMaths.vDSP_vma(p, 1, y, 1, p, 1, p, 1, UInt(n)); PortableMaths.vDSP_vsma(y, 1, &k, p, 1, p, 1, UInt(n)) }
            XCTAssertLessThan(difference(a, b), 4 * eps, "\(n)")
        }
    }

    func testRamp() {
        for n in lengths { for s in strides {
            var from = dice.floats(1, -3...3)[0], step = dice.floats(1, -3...3)[0]
            var a = [Float](repeating: 77, count: n * s + 1), b = a
            Accelerate.vDSP_vramp(&from, &step, &a, s, UInt(n)); PortableMaths.vDSP_vramp(&from, &step, &b, s, UInt(n))
            // Apple's gets less exact the longer it is, ours doesn't.
            let exact = (0..<n).map { Float(Double(from) + Double($0) * Double(step)) }
            XCTAssertLessThan(difference((0..<n).map { b[$0 * s] }, exact), 2 * eps)
            XCTAssertLessThan(difference(a, b), 2e-4, "\(n)")
        } }
    }

    func testSort() {
        for n in lengths { for order: Int32 in [1, -1] {
            var a = dice.floats(n).map { ($0 * 50).rounded() / 50 }, b = a
            Accelerate.vDSP_vsort(&a, UInt(n), order); PortableMaths.vDSP_vsort(&b, UInt(n), order)
            XCTAssertEqual(a, b)
        } }
    }

    // MARK: One result for all values

    func testSums() {
        let x = dice.floats(room), y = dice.floats(room)
        for n in lengths { for s in strides { for from in 0..<4 {
            x.withUnsafeBufferPointer { x in y.withUnsafeBufferPointer { y in
                let p = x.baseAddress! + from, q = y.baseAddress! + (3 * from) % 4, t = strides.randomElement(using: &dice)!, all = Float(max(n, 1))
                func same(_ name: String, _ theirs: (Out) -> Void, _ ours: (Out) -> Void) {
                    var a: Float = 77, b: Float = 77
                    theirs(&a); ours(&b)
                    XCTAssertLessThanOrEqual(difference([a], [b], size: name.hasPrefix("mean") ? 1 : all.squareRoot()), 16 * eps, "\(name), \(n) numbers, strides \(s) and \(t)")
                }
                same("dotpr", { Accelerate.vDSP_dotpr(p, s, q, t, $0, UInt(n)) }, { PortableMaths.vDSP_dotpr(p, s, q, t, $0, UInt(n)) })
                same("svesq", { Accelerate.vDSP_svesq(p, s, $0, UInt(n)) }, { PortableMaths.vDSP_svesq(p, s, $0, UInt(n)) })
                same("meanv", { Accelerate.vDSP_meanv(p, s, $0, UInt(n)) }, { PortableMaths.vDSP_meanv(p, s, $0, UInt(n)) })
                same("measqv", { Accelerate.vDSP_measqv(p, s, $0, UInt(n)) }, { PortableMaths.vDSP_measqv(p, s, $0, UInt(n)) })
            } }
        } } }
    }

    // MARK: Filters

    func testFilters() {
        let x = dice.floats(20_000), f = dice.floats(1_100)
        for p in [1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 65, 97, 193, 321, 961] { for n in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 40, 41] { for by in [1, 2, 3, 4, 8, 16, 120] {
            x.withUnsafeBufferPointer { x in
                let from = x.baseAddress! + (n + p) % 4
                var a = [Float](repeating: 77, count: n + 1), b = a
                Accelerate.vDSP_desamp(from, by, f, &a, UInt(n), UInt(p)); PortableMaths.vDSP_desamp(from, by, f, &b, UInt(n), UInt(p))
                XCTAssertLessThan(difference(a, b), 4 * eps * Float(p).squareRoot(), "desamp by \(by), \(p) filter values, \(n) results")
            }
        } } }
        for p in [1, 2, 3, 4, 5, 8, 13, 64, 129] { for n in [1, 2, 3, 4, 5, 11, 64, 300] { for (ia, jf, ic) in [(1, 1, 1), (1, -1, 1), (2, 1, 1), (3, -2, 2), (1, 1, 3), (1, -1, 2), (2, -1, 1), (1, 2, 1)] {
            var a = [Float](repeating: 77, count: n * ic + 1), b = a
            f.withUnsafeBufferPointer { f in
                let first = f.baseAddress! + (jf < 0 ? (p - 1) * -jf : 0)
                Accelerate.vDSP_conv(x, ia, first, jf, &a, ic, UInt(n), UInt(p)); PortableMaths.vDSP_conv(x, ia, first, jf, &b, ic, UInt(n), UInt(p))
            }
            XCTAssertLessThan(difference(a, b), 1e-6, "conv strides \(ia), \(jf), \(ic), \(p) filter values, \(n) results")
        } } }
    }

    // MARK: Complex numbers

    func testComplexProducts() {
        for n in lengths { for (ia, ib, ic) in [(1, 1, 1), (2, 1, 1), (1, 3, 2)] { for conjugate: Int32 in [1, -1] {
            let x = Pair(dice.floats(3 * n + 1), dice.floats(3 * n + 1)), y = Pair(dice.floats(3 * n + 1), dice.floats(3 * n + 1))
            let none = [Float](repeating: 77, count: 2 * n + 1), a = Pair(none, none), b = Pair(none, none)
            var p = x.theirs(), q = y.theirs(), r = a.theirs(), u = x.ours(), v = y.ours(), w = b.ours()
            Accelerate.vDSP_zvmul(&p, ia, &q, ib, &r, ic, UInt(n), conjugate); PortableMaths.vDSP_zvmul(&u, ia, &v, ib, &w, ic, UInt(n), conjugate)
            XCTAssertLessThan(difference(a.numbers.map { $0 == 77 ? 0 : $0 }, b.numbers.map { $0 == 77 ? 0 : $0 }), 4 * eps, "\(n), strides \(ia), \(ib), \(ic), \(conjugate)")
        } } }
    }

    func testApartAndTogether() {
        let n = 100, x = dice.floats(2 * n)
        let theirs = (0..<n).map { Accelerate.DSPComplex(real: x[2 * $0], imag: x[2 * $0 + 1]) }, ours = (0..<n).map { PortableMaths.DSPComplex(real: x[2 * $0], imag: x[2 * $0 + 1]) }
        let none = [Float](repeating: 0, count: n), a = Pair(none, none), b = Pair(none, none)
        var p = a.theirs(), q = b.ours(), back = ours.map { _ in PortableMaths.DSPComplex() }, c = none, d = none
        Theirs.convert(interleavedComplexVector: theirs, toSplitComplexVector: &p); Ours.convert(interleavedComplexVector: ours, toSplitComplexVector: &q)
        XCTAssertEqual(a.numbers, b.numbers)
        Ours.convert(splitComplexVector: q, toInterleavedComplexVector: &back)
        XCTAssertEqual(back.flatMap { [$0.real, $0.imag] }, x)
        Theirs.squareMagnitudes(p, result: &c); Ours.squareMagnitudes(q, result: &d)
        XCTAssertLessThan(difference(c, d), 2 * eps)
    }

    // MARK: Matrices

    func testMatrices() {
        let a = dice.floats(100_000), b = dice.floats(100_000), start = dice.floats(100_000)
        let sizes = [1, 2, 3, 4, 5, 6, 7, 8, 9, 13, 16, 17, 33, 50]
        for turn in 0..<1_500 {
            let m = sizes.randomElement(using: &dice)!, n = sizes.randomElement(using: &dice)!, k = turn % 50 == 0 ? 600 : sizes.randomElement(using: &dice)!
            let columnMajor = turn % 5 == 0, (turnA, turnB) = [(false, false), (false, true), (true, false), (true, true)][turn / 5 % 4], more = turn % 3
            let la = Int32((turnA != columnMajor ? m : k) + more), lb = Int32((turnB != columnMajor ? k : n) + more), lc = Int32((columnMajor ? m : n) + more)
            let alpha: Float = [1, 1, 0.3, 0][turn % 4], beta: Float = [0, 1, -0.7][turn % 3]
            var c = start, d = start
            if beta == 0 { c[0] = .nan; d[0] = .nan }      // must not matter
            Accelerate.cblas_sgemm(columnMajor ? Accelerate.CblasColMajor : Accelerate.CblasRowMajor, turnA ? Accelerate.CblasTrans : Accelerate.CblasNoTrans, turnB ? Accelerate.CblasTrans : Accelerate.CblasNoTrans, .init(m), .init(n), .init(k), alpha, a, .init(la), b, .init(lb), beta, &c, .init(lc))
            PortableMaths.cblas_sgemm(columnMajor ? PortableMaths.CblasColMajor : PortableMaths.CblasRowMajor, turnA ? PortableMaths.CblasTrans : PortableMaths.CblasNoTrans, turnB ? PortableMaths.CblasTrans : PortableMaths.CblasNoTrans, Int32(m), Int32(n), Int32(k), alpha, a, la, b, lb, beta, &d, lc)
            let end = Int(lc) * (columnMajor ? n : m)
            XCTAssertLessThan(difference(Array(c[..<end]), Array(d[..<end])), 3e-6, "\(m) x \(n) x \(k), column by column: \(columnMajor), turned: \(turnA) \(turnB)")
            XCTAssertEqual(c[end...], d[end...])
        }
        for (m, n, p) in [(8, 8, 8), (162, 1, 160), (160, 1, 162), (1, 9, 5), (3, 7, 20)] { for (ia, ib, ic) in [(1, 1, 1), (2, 1, 1), (1, 2, 3)] {
            var c = [Float](repeating: 77, count: m * n * ic + 1), d = c
            Accelerate.vDSP_mmul(a, ia, b, ib, &c, ic, UInt(m), UInt(n), UInt(p)); PortableMaths.vDSP_mmul(a, ia, b, ib, &d, ic, UInt(m), UInt(n), UInt(p))
            XCTAssertLessThan(difference(c.map { $0 == 77 ? 0 : $0 }, d.map { $0 == 77 ? 0 : $0 }), 2e-6, "\(m) x \(n) x \(p)")
            Accelerate.vDSP_mtrans(a, ia, &c, ic, UInt(m), UInt(n)); PortableMaths.vDSP_mtrans(a, ia, &d, ic, UInt(m), UInt(n))
            XCTAssertEqual(c, d)
        } }
    }

    // MARK: Curves

    /// Compared with the exact value, in units of the last digit of a Float: ours may be at most `most` off.
    private func curve(_ name: String, _ x: [Float], most: Double, _ exact: (Double) -> Double, _ theirs: (Out, In, UnsafePointer<Int32>) -> Void, _ ours: (Out, In, UnsafePointer<Int32>) -> Void) {
        var a = x, b = x, n = Int32(x.count)
        theirs(&a, x, &n); ours(&b, x, &n)
        func off(_ y: Float, _ e: Double) -> Double { y.isNaN && e.isNaN || Double(y) == e || Float(e) == y ? 0 : abs(Double(y) - e) / Double(max(Float(abs(e)).ulp, .leastNormalMagnitude)) }
        var worst = (0.0, Float(0)), apple = 0.0
        for i in x.indices {
            let e = exact(Double(x[i])); apple = max(apple, off(a[i], e))
            let d = off(b[i], e); if !(d <= worst.0) { worst = (d, x[i]) }
        }
        print(String(format: "%@: at most %.2f of the last digit off, at %g. Apple's %.2f", name, worst.0, worst.1, apple))
        XCTAssertLessThanOrEqual(worst.0, most, "\(name) at \(worst.1)")
        for n in 0...9 {
            var m = Int32(n), c = [Float](repeating: 77, count: 12)
            c.withUnsafeMutableBufferPointer { ours($0.baseAddress! + 1, x, &m) }
            XCTAssertEqual(c.count { $0 == 77 }, 12 - n); XCTAssertTrue(zip(c[1...], b).prefix(n).allSatisfy { $0 == $1 || $0.isNaN && $1.isNaN })
        }
    }

    func testCurves() {
        let special: [Float] = [0, -0.0, 1, -1, .infinity, -.infinity, .nan, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, .leastNonzeroMagnitude, .leastNormalMagnitude, 1e-20, 1e9, -3e10, 88, 89, 100, -100, -88, -104, 87, -87]
        let small = dice.floats(100_000, -4...4), large = dice.floats(100_000, -30_000...30_000), huge = dice.floats(20_000, -1e8...1e8), all = special + small + large + huge
        curve("sin", all, most: 1.5, sin, { Accelerate.vvsinf($0, $1, $2) }, { PortableMaths.vvsinf($0, $1, $2) })
        curve("cos", all, most: 1.5, cos, { Accelerate.vvcosf($0, $1, $2) }, { PortableMaths.vvcosf($0, $1, $2) })
        curve("sin of sincos", all, most: 1.5, sin, { y, x, n in var c = all; Accelerate.vvsincosf(y, &c, x, n) }, { y, x, n in var c = all; PortableMaths.vvsincosf(y, &c, x, n) })
        curve("cos of sincos", all, most: 1.5, cos, { y, x, n in var s = all; Accelerate.vvsincosf(&s, y, x, n) }, { y, x, n in var s = all; PortableMaths.vvsincosf(&s, y, x, n) })
        curve("exp", special + dice.floats(200_000, -86...86) + small, most: 1.5, exp, { Accelerate.vvexpf($0, $1, $2) }, { PortableMaths.vvexpf($0, $1, $2) })
        curve("log", special + dice.floats(100_000, 0...3) + dice.floats(100_000, 0...1e20) + dice.floats(1_000, 0...1e-38), most: 1.5, log, { Accelerate.vvlogf($0, $1, $2) }, { PortableMaths.vvlogf($0, $1, $2) })
        curve("tanh", special + small + dice.floats(50_000, -12...12) + dice.floats(50_000, -0.1...0.1), most: 2, tanh, { Accelerate.vvtanhf($0, $1, $2) }, { PortableMaths.vvtanhf($0, $1, $2) })
        curve("sqrt", special + dice.floats(50_000, 0...1e10), most: 0.5, sqrt, { Accelerate.vvsqrtf($0, $1, $2) }, { PortableMaths.vvsqrtf($0, $1, $2) })
        curve("1 / x", special + small, most: 0.5, { 1 / $0 }, { Accelerate.vvrecf($0, $1, $2) }, { PortableMaths.vvrecf($0, $1, $2) })
    }

    /// Angles all the way round, and every pair of special numbers.
    func testAngles() {
        let special: [Float] = [0, -0.0, 1, -1, .infinity, -.infinity, .nan, .greatestFiniteMagnitude, .leastNormalMagnitude, 1e-20, 3e30]
        var y = dice.floats(200_000), x = dice.floats(200_000).map { $0 * $0 * $0 }
        for a in special { for b in special { y.append(a); x.append(b) } }
        var a = y, b = y, n = Int32(y.count), worst = 0.0
        Accelerate.vvatan2f(&a, y, x, &n); PortableMaths.vvatan2f(&b, y, x, &n)
        for i in y.indices where a[i].isFinite || b[i].isFinite {
            let exact = atan2(Double(y[i]), Double(x[i])), off = b[i] == Float(exact) ? 0 : abs(Double(b[i]) - exact) / Double(Float(exact).ulp)
            if !(off <= worst) { worst = off }
            XCTAssertLessThan(off, 2.5, "atan2(\(y[i]), \(x[i])): \(b[i])"); XCTAssertEqual(a[i].sign, b[i].sign)
        }
        XCTAssertTrue(zip(a, b).allSatisfy { $0.isNaN == $1.isNaN })
        print(String(format: "atan2: at most %.2f of the last digit off", worst))
    }

    // MARK: Fourier transforms

    func testPowersOfTwo() {
        let theirs = Accelerate.vDSP_create_fftsetup(14, 0)!, ours = PortableMaths.vDSP_create_fftsetup(14, 0)!
        defer { Accelerate.vDSP_destroy_fftsetup(theirs); PortableMaths.vDSP_destroy_fftsetup(ours) }
        for k in 0...14 { for (ia, ic) in [(1, 1), (2, 1), (3, 2)] { for way: Int32 in [1, -1] { for isReal in [false, true] where !isReal || k > 0 {
            let n = isReal ? 1 << (k - 1) : 1 << k, from = k % 4, none = [Float](repeating: 0, count: n * ic + 4)
            let x = Pair(dice.floats(n * ia + 4), dice.floats(n * ia + 4)), y = Pair(Array(x.re), Array(x.im)), a = Pair(none, none), b = Pair(none, none)
            var p = x.theirs(from), q = a.theirs(from), u = y.ours(from), v = b.ours(from)
            // To another place first, then on the spot.
            if isReal {
                Accelerate.vDSP_fft_zrop(theirs, &p, ia, &q, ic, UInt(k), way); PortableMaths.vDSP_fft_zrop(ours, &u, ia, &v, ic, UInt(k), way)
                Accelerate.vDSP_fft_zrip(theirs, &p, ia, UInt(k), way); PortableMaths.vDSP_fft_zrip(ours, &u, ia, UInt(k), way)
            } else {
                Accelerate.vDSP_fft_zop(theirs, &p, ia, &q, ic, UInt(k), way); PortableMaths.vDSP_fft_zop(ours, &u, ia, &v, ic, UInt(k), way)
                Accelerate.vDSP_fft_zip(theirs, &p, ia, UInt(k), way); PortableMaths.vDSP_fft_zip(ours, &u, ia, UInt(k), way)
            }
            XCTAssertLessThan(difference(a.numbers, b.numbers), 1e-6, "2^\(k), strides \(ia) and \(ic), direction \(way), real: \(isReal)")
            XCTAssertLessThan(difference(x.numbers, y.numbers), 1e-6, "2^\(k) on the spot, stride \(ia), direction \(way), real: \(isReal)")
        } } } }
    }

    func testFFTOfRealNumbers() {
        for k: UInt in 1...12 {
            let n = 1 << Int(k), x = dice.floats(n / 2), y = dice.floats(n / 2)
            let a = Pair(x, y), b = Pair(x, y)
            let theirs = Theirs.FFT(log2n: k, radix: .radix2, ofType: Accelerate.DSPSplitComplex.self)!, ours = Ours.FFT(log2n: k, radix: .radix2, ofType: PortableMaths.DSPSplitComplex.self)!
            var p = a.theirs(), q = b.ours()
            theirs.forward(input: p, output: &p); ours.forward(input: q, output: &q)
            XCTAssertLessThan(difference(a.numbers, b.numbers), 1e-6, "2^\(k)")
            theirs.inverse(input: p, output: &p); ours.inverse(input: q, output: &q)
            XCTAssertLessThan(difference(a.numbers, b.numbers), 1e-6, "2^\(k) back")
        }
    }

    /// Which lengths can be transformed at all, and with what result.
    func testOtherLengths() throws {
        var done = 0
        for n in Array(1...4_200) + [4_320, 5_120, 6_144, 7_680, 8_192, 10_240, 12_288, 15_360, 16_384, 20_480, 30_720, 32_768, 61_440, 65_536] {
            for isReal in [false, true] { for back in [false, true] {
                let theirs = try? Theirs.DiscreteFourierTransform(previous: nil, count: n, direction: back ? .inverse : .forward, transformType: isReal ? .complexReal : .complexComplex, ofType: Float.self)
                let ours = try? Ours.DiscreteFourierTransform(previous: nil, count: n, direction: back ? .inverse : .forward, transformType: isReal ? .complexReal : .complexComplex, ofType: Float.self)
                XCTAssertEqual(theirs == nil, ours == nil, "length \(n), real: \(isReal)")
                if let theirs, let ours {
                    let m = isReal ? n / 2 : n, x = dice.floats(m), y = dice.floats(m), a = theirs.transform(real: x, imaginary: y), b = ours.transform(real: x, imaginary: y)
                    XCTAssertLessThan(difference(a.real + a.imaginary, b.real + b.imaginary), 1.5e-6, "length \(n), real: \(isReal), back: \(back)")
                    done += 1
                }
                let theirs2 = try? Theirs.DiscreteFourierTransform(previousDFT: nil, count: n, direction: back ? .inverse : .forward, transformType: isReal ? .complexReal : .complexComplex, ofType: Double.self)
                let ours2 = try? Ours.DiscreteFourierTransform(previousDFT: nil, count: n, direction: back ? .inverse : .forward, transformType: isReal ? .complexReal : .complexComplex, ofType: Double.self)
                XCTAssertEqual(theirs2 == nil, ours2 == nil, "length \(n), real: \(isReal), Double")
                if let theirs2, let ours2 {
                    let m = isReal ? n / 2 : n, x = dice.doubles(m), y = dice.doubles(m), a = theirs2.transform(real: x, imaginary: y), b = ours2.transform(real: x, imaginary: y)
                    XCTAssertLessThan(difference(a.real + a.imaginary, b.real + b.imaginary), 3e-15, "length \(n), real: \(isReal), back: \(back), Double")
                }
            } }
        }
        XCTAssertGreaterThan(done, 150)
    }

    /// Several threads with the same transform at the same time.
    func testOneTransformForManyThreads() throws {
        let dft = try Ours.DiscreteFourierTransform(previous: nil, count: 1_920, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        let x = dice.floats(1_920), y = dice.floats(1_920), right = dft.transform(real: x, imaginary: y)
        nonisolated(unsafe) var wrong = 0
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: 400) { _ in
            let z = dft.transform(real: x, imaginary: y)
            if z.real != right.real || z.imaginary != right.imaginary { lock.withLock { wrong += 1 } }
        }
        XCTAssertEqual(wrong, 0)
    }

    // MARK: Whole arrays

    func testArrays() {
        for n in lengths where n > 0 {
            let a = dice.floats(n), b = dice.floats(n), c = dice.floats(n), d = dice.floats(n), p = dice.floats(n, 0.1...2), k: Float = 0.83
            func same(_ name: String, _ x: [Float], _ y: [Float]) { XCTAssertLessThanOrEqual(difference(x, y), 2 * eps, "\(name), \(n)") }
            same("add", Theirs.add(k, a), Ours.add(k, a)); same("add", Theirs.add(a, b), Ours.add(a, b))
            same("subtract", Theirs.subtract(a, b), Ours.subtract(a, b))
            same("multiply", Theirs.multiply(k, a), Ours.multiply(k, a)); same("multiply", Theirs.multiply(a, b), Ours.multiply(a, b))
            same("divide", Theirs.divide(a, k), Ours.divide(a, k)); same("divide", Theirs.divide(k, p), Ours.divide(k, p)); same("divide", Theirs.divide(a, p), Ours.divide(a, p))
            same("ab + cd", Theirs.add(multiplication: (a, b), multiplication: (c, d)), Ours.add(multiplication: (a, b), multiplication: (c, d)))
            same("ab - cd", Theirs.subtract(multiplication: (a, b), multiplication: (c, d)), Ours.subtract(multiplication: (a, b), multiplication: (c, d)))
            same("ak + ck", Theirs.add(multiplication: (a, k), multiplication: (c, 0.1)), Ours.add(multiplication: (a, k), multiplication: (c, 0.1)))
            same("ab + c", Theirs.add(multiplication: (a, b), c), Ours.add(multiplication: (a, b), c)); same("ak + c", Theirs.add(multiplication: (a, k), c), Ours.add(multiplication: (a, k), c))
            same("square", Theirs.square(a), Ours.square(a)); same("negative", Theirs.negative(a), Ours.negative(a)); same("hypot", Theirs.hypot(a, b), Ours.hypot(a, b))
            same("clip", Theirs.clip(a, to: -0.3...0.5), Ours.clip(a, to: -0.3...0.5))
            same("maximum", Theirs.maximum(a, b), Ours.maximum(a, b)); same("minimum", Theirs.minimum(a, b), Ours.minimum(a, b))
            same("sin", Accelerate.vForce.sin(a), PortableMaths.vForce.sin(a)); same("cos", Accelerate.vForce.cos(a), PortableMaths.vForce.cos(a)); same("sqrt", Accelerate.vForce.sqrt(p), PortableMaths.vForce.sqrt(p))
            let size = Float(n)
            func same(_ name: String, _ x: Float, _ y: Float) { XCTAssertLessThanOrEqual(difference([x], [y], size: name == "sum" ? size.squareRoot() : 0.1), 8 * eps, "\(name), \(n)") }
            same("sum", Theirs.sum(a), Ours.sum(a)); same("sum", Theirs.sumOfSquares(a), Ours.sumOfSquares(a)); same("sum", Theirs.dot(a, b), Ours.dot(a, b))
            same("mean", Theirs.mean(a), Ours.mean(a)); same("meanSquare", Theirs.meanSquare(a), Ours.meanSquare(a)); same("rootMeanSquare", Theirs.rootMeanSquare(a), Ours.rootMeanSquare(a)); same("meanMagnitude", Theirs.meanMagnitude(a), Ours.meanMagnitude(a))
            XCTAssertEqual(Theirs.maximum(a), Ours.maximum(a)); XCTAssertEqual(Theirs.minimum(a), Ours.minimum(a)); XCTAssertEqual(Theirs.maximumMagnitude(a), Ours.maximumMagnitude(a))
        }
    }

    func testArraysOfDoubles() {
        for n in lengths where n > 0 {
            let a = dice.doubles(n), b = dice.doubles(n), c = dice.doubles(n), d = dice.doubles(n), p = dice.doubles(n, 0.1...2), k = 0.83
            func same(_ name: String, _ x: [Double], _ y: [Double]) { XCTAssertLessThanOrEqual(difference(x, y), 2 * .ulpOfOne, "\(name), \(n)") }
            same("add", Theirs.add(k, a), Ours.add(k, a)); same("add", Theirs.add(a, b), Ours.add(a, b)); same("subtract", Theirs.subtract(a, b), Ours.subtract(a, b))
            same("multiply", Theirs.multiply(k, a), Ours.multiply(k, a)); same("multiply", Theirs.multiply(a, b), Ours.multiply(a, b))
            same("divide", Theirs.divide(a, k), Ours.divide(a, k)); same("divide", Theirs.divide(k, p), Ours.divide(k, p)); same("divide", Theirs.divide(a, p), Ours.divide(a, p))
            same("ab + cd", Theirs.add(multiplication: (a, b), multiplication: (c, d)), Ours.add(multiplication: (a, b), multiplication: (c, d)))
            same("ab - cd", Theirs.subtract(multiplication: (a, b), multiplication: (c, d)), Ours.subtract(multiplication: (a, b), multiplication: (c, d)))
            same("square", Theirs.square(a), Ours.square(a)); same("negative", Theirs.negative(a), Ours.negative(a)); same("hypot", Theirs.hypot(a, b), Ours.hypot(a, b)); same("clip", Theirs.clip(a, to: -0.3...0.5), Ours.clip(a, to: -0.3...0.5))
            same("maximum", Theirs.maximum(a, b), Ours.maximum(a, b)); same("minimum", Theirs.minimum(a, b), Ours.minimum(a, b))
            same("sin", Accelerate.vForce.sin(a), PortableMaths.vForce.sin(a)); same("cos", Accelerate.vForce.cos(a), PortableMaths.vForce.cos(a)); same("sqrt", Accelerate.vForce.sqrt(p), PortableMaths.vForce.sqrt(p))
            if n > 4 {
                XCTAssertLessThan(difference(Theirs.convolve(a, withKernel: b[..<5]), Ours.convolve(a, withKernel: b[..<5]), size: 1), 1e-15)
                XCTAssertLessThan(difference(Theirs.correlate(a, withKernel: b[..<5]), Ours.correlate(a, withKernel: b[..<5]), size: 1), 1e-15)
            }
            func same(_ x: Double, _ y: Double) { XCTAssertLessThanOrEqual(difference([x], [y], size: 1 + Double(n).squareRoot()), 8 * .ulpOfOne, "\(n)") }
            same(Theirs.sum(a), Ours.sum(a)); same(Theirs.sumOfSquares(a), Ours.sumOfSquares(a)); same(Theirs.dot(a, b), Ours.dot(a, b)); same(Theirs.mean(a), Ours.mean(a)); same(Theirs.meanSquare(a), Ours.meanSquare(a))
            same(Theirs.rootMeanSquare(a), Ours.rootMeanSquare(a)); same(Theirs.meanMagnitude(a), Ours.meanMagnitude(a)); same(Theirs.maximum(a), Ours.maximum(a)); same(Theirs.minimum(a), Ours.minimum(a)); same(Theirs.maximumMagnitude(a), Ours.maximumMagnitude(a))
        }
    }

    /// Pieces of arrays, buffers and pieces of buffers, and a place for the result that is itself a piece.
    func testPieces() {
        let x = dice.floats(100), y = dice.floats(100)
        func same(_ a: [Float], _ b: [Float], line: UInt = #line) { XCTAssertLessThan(difference(a, b), 1e-6, line: line) }
        XCTAssertEqual(Theirs.add(x[3..<50], y[13..<60]), Ours.add(x[3..<50], y[13..<60]))
        XCTAssertEqual(Theirs.mean(x[1..<2]), Ours.mean(x[1..<2]))
        x.withUnsafeBufferPointer { x in y.withUnsafeBufferPointer { y in
            XCTAssertEqual(Theirs.multiply(x[3..<50], y[13..<60]), Ours.multiply(x[3..<50], y[13..<60]))
            XCTAssertEqual(Theirs.multiply(x, ContiguousArray(y)), Ours.multiply(x, ContiguousArray(y)))
        } }
        var a = x, b = x
        Theirs.divide(y[..<20], 3, result: &a[40..<60]); Ours.divide(y[..<20], 3, result: &b[40..<60]); same(a, b)
        Theirs.add(a, y, result: &a); Ours.add(b, y, result: &b); same(a, b)
        a.withUnsafeMutableBufferPointer { a in b.withUnsafeMutableBufferPointer { b in Theirs.negative(a, result: &a[..<100]); Ours.negative(b, result: &b[..<100]) } }; same(a, b)
        XCTAssertEqual([x, y].map(Theirs.maximum), [x, y].map(Ours.maximum))
        for p in [1, 2, 5, 8, 33, 100] {
            same(Theirs.convolve(x, withKernel: y[..<p]), Ours.convolve(x, withKernel: y[..<p])); same(Theirs.correlate(x, withKernel: y[..<p]), Ours.correlate(x, withKernel: y[..<p]))
            var a = [Float](repeating: 0, count: 101 - p), b = a
            Theirs.convolve(x, withKernel: y[..<p], result: &a); Ours.convolve(x, withKernel: y[..<p], result: &b); same(a, b)
            Theirs.correlate(x, withKernel: y[..<p], result: &a); Ours.correlate(x, withKernel: y[..<p], result: &b); same(a, b)
        }
    }

    func testWholeNumbers() {
        func check<T: FixedWidthInteger>(_ x: [T], _ a: [Float], _ b: [Double]) { XCTAssertEqual(a, Ours.integerToFloatingPoint(x, floatingPointType: Float.self)); XCTAssertEqual(b, Ours.integerToFloatingPoint(x[...], floatingPointType: Double.self)) }
        for n in [0, 1, 7, 256] {
            func some<T: FixedWidthInteger>(_: T.Type) -> [T] { (0..<n).map { _ in T.random(in: .min ... .max, using: &dice) } }
            let a = some(UInt8.self), b = some(Int8.self), c = some(UInt16.self), d = some(Int16.self), e = some(UInt32.self), f = some(Int32.self)
            check(a, Theirs.integerToFloatingPoint(a, floatingPointType: Float.self), Theirs.integerToFloatingPoint(a, floatingPointType: Double.self))
            check(b, Theirs.integerToFloatingPoint(b, floatingPointType: Float.self), Theirs.integerToFloatingPoint(b, floatingPointType: Double.self))
            check(c, Theirs.integerToFloatingPoint(c, floatingPointType: Float.self), Theirs.integerToFloatingPoint(c, floatingPointType: Double.self))
            check(d, Theirs.integerToFloatingPoint(d, floatingPointType: Float.self), Theirs.integerToFloatingPoint(d, floatingPointType: Double.self))
            check(e, Theirs.integerToFloatingPoint(e, floatingPointType: Float.self), Theirs.integerToFloatingPoint(e, floatingPointType: Double.self))
            check(f, Theirs.integerToFloatingPoint(f, floatingPointType: Float.self), Theirs.integerToFloatingPoint(f, floatingPointType: Double.self))
        }
    }

    func testWindows() {
        for n in [1, 2, 7, 8, 1_000, 1_024] { for half in [false, true] {
            for (a, b) in [(Theirs.WindowSequence.hanningNormalized, Ours.WindowSequence.hanningNormalized), (.hanningDenormalized, .hanningDenormalized), (.hamming, .hamming), (.blackman, .blackman)] {
                let end = half ? (n + 1) / 2 : n         // what comes after half a window is left to chance by Apple's
                XCTAssertLessThan(difference(Array(Theirs.window(ofType: Float.self, usingSequence: a, count: n, isHalfWindow: half)[..<end]), Array(Ours.window(ofType: Float.self, usingSequence: b, count: n, isHalfWindow: half)[..<end]), size: 1), 4 * eps, "\(b), \(n)")
                XCTAssertLessThan(difference(Array(Theirs.window(ofType: Double.self, usingSequence: a, count: n, isHalfWindow: half)[..<end]), Array(Ours.window(ofType: Double.self, usingSequence: b, count: n, isHalfWindow: half)[..<end]), size: 1), 1e-14, "\(b), \(n)")
            }
        } }
    }

    /// Nothing at all, and numbers that are none.
    func testNothing() {
        let none: [Float] = [], x: [Float] = [1, .nan, 2], y: [Float] = [.nan, 5, 1]
        for (a, b) in [(Theirs.sum(none), Ours.sum(none)), (Theirs.mean(none), Ours.mean(none)), (Theirs.meanSquare(none), Ours.meanSquare(none)), (Theirs.rootMeanSquare(none), Ours.rootMeanSquare(none)), (Theirs.meanMagnitude(none), Ours.meanMagnitude(none)),
                       (Theirs.maximum(none), Ours.maximum(none)), (Theirs.minimum(none), Ours.minimum(none)), (Theirs.maximumMagnitude(none), Ours.maximumMagnitude(none)), (Theirs.dot(none, none), Ours.dot(none, none)),
                       (Theirs.sum(x), Ours.sum(x)), (Theirs.maximum(x), Ours.maximum(x)), (Theirs.minimum(x), Ours.minimum(x)), (Theirs.maximumMagnitude(x), Ours.maximumMagnitude(x))] {
            XCTAssertEqual(difference([a], [b]), 0, "\(a) \(b)")
        }
        XCTAssertEqual(Ours.add(1, none), []); XCTAssertEqual(Ours.multiply(none, none), []); XCTAssertEqual(PortableMaths.vForce.sin(none), [])
        for (a, b) in [(Theirs.maximum(x, y), Ours.maximum(x, y)), (Theirs.minimum(x, y), Ours.minimum(x, y)), (Theirs.clip(x, to: 0...1), Ours.clip(x, to: 0...1)), (Theirs.hypot(x, y), Ours.hypot(x, y))] { XCTAssertEqual(difference(a, b), 0) }
        var k: Float = 0, a = x, b = x
        Accelerate.vDSP_vthr(x, 1, &k, &a, 1, 3); PortableMaths.vDSP_vthr(x, 1, &k, &b, 1, 3); XCTAssertEqual(difference(a, b), 0)
        XCTAssertThrowsError(try Ours.DiscreteFourierTransform(previous: nil, count: 7, direction: .forward, transformType: .complexComplex, ofType: Float.self))
    }
}
#endif
