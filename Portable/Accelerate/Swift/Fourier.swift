import PortableKernels

public typealias FFTSetup = OpaquePointer
public typealias FFTRadix = Int32
public typealias FFTDirection = Int32
public var kFFTRadix2: Int { 0 }
public var kFFTDirection_Forward: Int { 1 }
public var kFFTDirection_Inverse: Int { -1 }
public var FFT_FORWARD: Int { 1 }
public var FFT_INVERSE: Int { -1 }

// MARK: Lengths that are powers of two

/// Plans for every power of two up to 2^log2n, one after the other, and nil after the last.
private typealias Plans = UnsafeMutablePointer<OpaquePointer?>

/// `radix` changes nothing: only powers of two are transformed here.
public func vDSP_create_fftsetup(_ log2n: vDSP_Length, _ radix: FFTRadix) -> FFTSetup? {
    guard log2n < 31 else { return nil }
    let count = Int(log2n) + 1, plans = Plans.allocate(capacity: count + 1)
    plans.initialize(repeating: nil, count: count + 1)
    for k in 0..<count {
        plans[k] = pk_plan_make(1 << k, 1)
        if plans[k] == nil { vDSP_destroy_fftsetup(OpaquePointer(plans)); return nil }
    }
    return OpaquePointer(plans)
}
public func vDSP_destroy_fftsetup(_ setup: FFTSetup?) {
    guard let setup else { return }
    let plans = Plans(setup)
    var k = 0
    while let plan = plans[k] { pk_plan_free(plan); k += 1 }
    plans.deallocate()
}
/// `log2n` may not be larger than the setup was made for.
@inline(__always) private func plan(_ setup: FFTSetup, _ log2n: vDSP_Length) -> OpaquePointer { Plans(setup)[Int(log2n)]! }

/// Calls `work` with numbers that lie side by side, copied there and back if there are gaps between them.
private func closeUp(_ from: DSPSplitComplex, _ ia: Int, _ to: DSPSplitComplex, _ ic: Int, _ n: Int, _ work: (DSPSplitComplex, DSPSplitComplex) -> Void) {
    if ia == 1 && ic == 1 { work(from, to); return }
    withUnsafeTemporaryAllocation(of: Float.self, capacity: 2 * n) { room in
        let z = DSPSplitComplex(realp: room.baseAddress!, imagp: room.baseAddress! + n)
        for i in 0..<n { z.realp[i] = from.realp[i * ia]; z.imagp[i] = from.imagp[i * ia] }
        work(z, z)
        for i in 0..<n { to.realp[i * ic] = z.realp[i]; to.imagp[i * ic] = z.imagp[i] }
    }
}

/// Complex numbers from `a` to `c`. The way back is the way forward with the real and imaginary parts swapped.
public func vDSP_fft_zop(_ setup: FFTSetup, _ a: UnsafePointer<DSPSplitComplex>, _ ia: vDSP_Stride, _ c: UnsafePointer<DSPSplitComplex>, _ ic: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    let plan = plan(setup, log2n)
    closeUp(a.pointee, ia, c.pointee, ic, 1 << Int(log2n)) { a, c in
        if direction > 0 { pk_transform(plan, a.realp, a.imagp, c.realp, c.imagp) } else { pk_transform(plan, a.imagp, a.realp, c.imagp, c.realp) }
    }
}
/// The same with the result where the numbers were.
public func vDSP_fft_zip(_ setup: FFTSetup, _ c: UnsafePointer<DSPSplitComplex>, _ ic: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    vDSP_fft_zop(setup, c, ic, c, ic, log2n, direction)
}
/// 2^log2n real numbers, in turn in the real and the imaginary part of `a`. Forward the result is twice the transform, and its
/// last, real number is in the imaginary part of the first.
public func vDSP_fft_zrop(_ setup: FFTSetup, _ a: UnsafePointer<DSPSplitComplex>, _ ia: vDSP_Stride, _ c: UnsafePointer<DSPSplitComplex>, _ ic: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    let plan = plan(setup, log2n - 1)
    closeUp(a.pointee, ia, c.pointee, ic, 1 << Int(log2n - 1)) { a, c in
        if direction > 0 { pk_transform_real(plan, a.realp, a.imagp, c.realp, c.imagp) } else { pk_transform_to_real(plan, a.realp, a.imagp, c.realp, c.imagp) }
    }
}
public func vDSP_fft_zrip(_ setup: FFTSetup, _ c: UnsafePointer<DSPSplitComplex>, _ ic: vDSP_Stride, _ log2n: vDSP_Length, _ direction: FFTDirection) {
    vDSP_fft_zrop(setup, c, ic, c, ic, log2n, direction)
}

extension vDSP {
    public enum FourierTransformDirection: Sendable {
        case forward, inverse
        public var fftDirection: FFTDirection { self == .forward ? 1 : -1 }
    }
    public enum Radix: Sendable {
        case radix2
        public var fftRadix: FFTRadix { 0 }
    }

    /// Transforms 2^log2n real numbers.
    public class FFT<T> where T: vDSP_FourierTransformable {
        private let setup: FFTSetup, log2n: vDSP_Length

        public init?(log2n: vDSP_Length, radix: Radix, ofType: T.Type) {
            guard log2n > 0, let setup = vDSP_create_fftsetup(log2n, radix.fftRadix) else { return nil }
            self.setup = setup; self.log2n = log2n
        }
        deinit { vDSP_destroy_fftsetup(setup) }

        public func transform(input: DSPSplitComplex, output: inout DSPSplitComplex, direction: FourierTransformDirection) {
            withUnsafePointer(to: input) { vDSP_fft_zrop(setup, $0, 1, &output, 1, log2n, direction.fftDirection) }
        }
        public func forward(input: DSPSplitComplex, output: inout DSPSplitComplex) { transform(input: input, output: &output, direction: .forward) }
        public func inverse(input: DSPSplitComplex, output: inout DSPSplitComplex) { transform(input: input, output: &output, direction: .inverse) }
    }
}
public protocol vDSP_FourierTransformable {}
extension DSPSplitComplex: vDSP_FourierTransformable {}

// MARK: Other lengths

/// Float and Double again, for the transform.
public protocol vDSP_DiscreteFourierTransformable {
    static func makePlan(_ n: Int, real: Bool) -> OpaquePointer?
    static func freePlan(_ plan: OpaquePointer)
    /// Lengths that Apple's library transforms besides those it promises.
    static var moreLengths: [Int] { get }
}
extension Float: vDSP_DiscreteFourierTransformable {
    public static func makePlan(_ n: Int, real: Bool) -> OpaquePointer? { pk_plan_make(n, real ? 1 : 0) }
    public static func freePlan(_ plan: OpaquePointer) { pk_plan_free(plan) }
    public static var moreLengths: [Int] { [60, 90, 180] }
}
extension Double: vDSP_DiscreteFourierTransformable {
    public static func makePlan(_ n: Int, real: Bool) -> OpaquePointer? { pk_plan_maked(n, real ? 1 : 0) }
    public static func freePlan(_ plan: OpaquePointer) { pk_plan_freed(plan) }
    public static var moreLengths: [Int] { [] }
}

extension vDSP {
    public enum DFTTransformType: Sendable { case complexComplex, complexReal }
    public enum DFTError: Error {
        case invalidSplitComplexCount(count: Int, transformType: DFTTransformType)
        case invalidInterleavedCount(count: Int)
    }

    public class DiscreteFourierTransform<T> where T: vDSP_DiscreteFourierTransformable {
        fileprivate let plan: OpaquePointer, count: Int, direction: FourierTransformDirection, isReal: Bool

        /// `count` can be a power of two, or 3, 5 or 15 times a power of two that is at least 8. Real numbers are transformed two
        /// by two as if they were complex, so for them it's twice that.
        public init(previousDFT: DiscreteFourierTransform<T>?, count: Int, direction: FourierTransformDirection, transformType: DFTTransformType, ofType: T.Type) throws {
            isReal = transformType == .complexReal
            let n = isReal ? count / 2 : count
            var odd = max(1, n), twos = 1
            while odd % 2 == 0 { odd /= 2; twos *= 2 }
            guard n > 0, !isReal || count % 2 == 0, odd == 1 || [3, 5, 15].contains(odd) && twos >= 8 || T.moreLengths.contains(n), let plan = T.makePlan(n, real: isReal) else {
                throw DFTError.invalidSplitComplexCount(count: count, transformType: transformType)
            }
            self.plan = plan; self.count = n; self.direction = direction
        }
        /// `previous` is there because Apple's library can share memory between transforms. This one doesn't.
        public convenience init(previous: DiscreteFourierTransform<Float>? = nil, count: Int, direction: FourierTransformDirection, transformType: DFTTransformType, ofType: T.Type) throws {
            try self.init(previousDFT: nil, count: count, direction: direction, transformType: transformType, ofType: ofType)
        }
        deinit { T.freePlan(plan) }

        fileprivate typealias Work<N> = (_ plan: OpaquePointer, _ re: UnsafePointer<N>, _ im: UnsafePointer<N>, _ toRe: UnsafeMutablePointer<N>, _ toIm: UnsafeMutablePointer<N>) -> Void
        fileprivate func run<U: AccelerateBuffer, V: AccelerateMutableBuffer>(_ re: U, _ im: U, _ toRe: inout V, _ toIm: inout V, complex: Work<U.Element>, real: Work<U.Element>, back: Work<U.Element>) where V.Element == U.Element {
            precondition(re.count == count && im.count == count && toRe.count == count && toIm.count == count)
            re.withUnsafeBufferPointer { re in im.withUnsafeBufferPointer { im in toRe.withUnsafeMutableBufferPointer { toRe in toIm.withUnsafeMutableBufferPointer { toIm in
                let a = re.baseAddress!, b = im.baseAddress!, c = toRe.baseAddress!, d = toIm.baseAddress!
                switch (isReal, direction) {
                case (false, .forward): complex(plan, a, b, c, d)
                case (false, .inverse): complex(plan, b, a, d, c)
                case (true, .forward): real(plan, a, b, c, d)
                case (true, .inverse): back(plan, a, b, c, d)
                }
            } } } }
        }
        fileprivate func made<N>(_ fill: (inout UnsafeMutableBufferPointer<N>, inout UnsafeMutableBufferPointer<N>) -> Void) -> (real: [N], imaginary: [N]) {
            var re: [N] = []
            let im = [N](unsafeUninitializedCapacity: count) { im, m in
                re = [N](unsafeUninitializedCapacity: count) { re, n in fill(&re, &im); n = count }
                m = count
            }
            return (re, im)
        }
    }
}
extension vDSP.DiscreteFourierTransform where T == Float {
    public func transform<U, V>(inputReal: U, inputImaginary: U, outputReal: inout V, outputImaginary: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element == Float, V.Element == Float {
        run(inputReal, inputImaginary, &outputReal, &outputImaginary, complex: pk_transform, real: pk_transform_real, back: pk_transform_to_real)
    }
    public func transform<U>(real: U, imaginary: U) -> (real: [Float], imaginary: [Float]) where U: AccelerateBuffer, U.Element == Float {
        made { transform(inputReal: real, inputImaginary: imaginary, outputReal: &$0, outputImaginary: &$1) }
    }
}
extension vDSP.DiscreteFourierTransform where T == Double {
    public func transform<U, V>(inputReal: U, inputImaginary: U, outputReal: inout V, outputImaginary: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element == Double, V.Element == Double {
        run(inputReal, inputImaginary, &outputReal, &outputImaginary, complex: pk_transformd, real: pk_transform_reald, back: pk_transform_to_reald)
    }
    public func transform<U>(real: U, imaginary: U) -> (real: [Double], imaginary: [Double]) where U: AccelerateBuffer, U.Element == Double {
        made { transform(inputReal: real, inputImaginary: imaginary, outputReal: &$0, outputImaginary: &$1) }
    }
}

// MARK: Windows

extension vDSP {
    public enum WindowSequence: Sendable { case hanningNormalized, hanningDenormalized, hamming, blackman }

    /// With `isHalfWindow` only the rising half, and zeros after it.
    public static func formWindow<V>(usingSequence sequence: WindowSequence, result: inout V, isHalfWindow: Bool) where V: AccelerateMutableBuffer, V.Element: vDSP_Real {
        let n = result.count, end = isHalfWindow ? (n + 1) / 2 : n
        let turns = (0..<n).map { 2 * Double.pi * Double($0) / Double(n) }, wave = vForce.cos(turns)
        result.withUnsafeMutableBufferPointer { r in
            for i in 0..<n {
                let c = wave[i], value = switch sequence {
                case .hanningNormalized: (2.0 / 3).squareRoot() * (1 - c)      // as loud as without a window
                case .hanningDenormalized: 0.5 * (1 - c)
                case .hamming: 0.54 - 0.46 * c
                case .blackman: 0.42 - 0.5 * c + 0.08 * (2 * c * c - 1)
                }
                r[i] = i < end ? V.Element(value) : 0
            }
        }
    }
    public static func window<T>(ofType: T.Type, usingSequence sequence: WindowSequence, count: Int, isHalfWindow: Bool) -> [T] where T: vDSP_Real {
        precondition(count > 0)
        var result = [T](repeating: 0, count: count)
        formWindow(usingSequence: sequence, result: &result, isHalfWindow: isHalfWindow)
        return result
    }
}
