// The maths functions the radio's core calls, with the names and arguments they have in Apple's Accelerate, which Linux and
// Windows don't have. There this module is called Accelerate, so the core needs no change. On a Mac it is called
// PortableMaths and is there to be compared with Apple's.
//
// Only what the core uses is here. The loops that do the heavy work are in ../Kernels.
import PortableKernels

public enum vDSP {}
public enum vForce {}

public typealias vDSP_Length = UInt
public typealias vDSP_Stride = Int

public struct DSPComplex {
    public var real: Float, imag: Float
    public init(real: Float, imag: Float) { self.real = real; self.imag = imag }
    public init() { self.init(real: 0, imag: 0) }
}
/// Where the real and the imaginary parts are.
public struct DSPSplitComplex {
    public var realp: UnsafeMutablePointer<Float>, imagp: UnsafeMutablePointer<Float>
    public init(realp: UnsafeMutablePointer<Float>, imagp: UnsafeMutablePointer<Float>) { self.realp = realp; self.imagp = imagp }
}

// MARK: What the functions take

/// Numbers that lie side by side in memory: arrays, pieces of arrays, buffers.
public protocol AccelerateBuffer<Element> {
    associatedtype Element
    var count: Int { get }
    func withUnsafeBufferPointer<R>(_ body: (UnsafeBufferPointer<Element>) throws -> R) rethrows -> R
}
public protocol AccelerateMutableBuffer<Element>: AccelerateBuffer {
    mutating func withUnsafeMutableBufferPointer<R>(_ body: (inout UnsafeMutableBufferPointer<Element>) throws -> R) rethrows -> R
}
extension AccelerateBuffer where Self: Collection {
    @inlinable public func withUnsafeBufferPointer<R>(_ body: (UnsafeBufferPointer<Element>) throws -> R) rethrows -> R {
        try withContiguousStorageIfAvailable(body)!
    }
}
extension AccelerateMutableBuffer where Self: MutableCollection {
    @inlinable public mutating func withUnsafeMutableBufferPointer<R>(_ body: (inout UnsafeMutableBufferPointer<Element>) throws -> R) rethrows -> R {
        try withContiguousMutableStorageIfAvailable(body)!
    }
}
extension Array: AccelerateMutableBuffer {}
extension ContiguousArray: AccelerateMutableBuffer {}
extension ArraySlice: AccelerateMutableBuffer {}
extension UnsafeBufferPointer: AccelerateBuffer {}
extension UnsafeMutableBufferPointer: AccelerateMutableBuffer {}
extension Slice: AccelerateBuffer where Base: AccelerateBuffer {}
extension Slice: AccelerateMutableBuffer where Base: AccelerateMutableBuffer & MutableCollection {}

// MARK: Float and Double

/// The loops that exist once for Float and once for Double.
public protocol vDSP_Real: BinaryFloatingPoint {
    static func dot(_ a: UnsafePointer<Self>, _ b: UnsafePointer<Self>, _ n: Int) -> Self
    static func sum(_ a: UnsafePointer<Self>, _ n: Int) -> Self
    static func sumOfSquares(_ a: UnsafePointer<Self>, _ n: Int) -> Self
    static func sumOfSizes(_ a: UnsafePointer<Self>, _ n: Int) -> Self
    static func largest(_ a: UnsafePointer<Self>, _ n: Int) -> Self
    static func smallest(_ a: UnsafePointer<Self>, _ n: Int) -> Self
    static func largestSize(_ a: UnsafePointer<Self>, _ n: Int) -> Self
    /// c[i] = the sum of a[i + k] * f[k * step] for all k below p.
    static func filter(_ a: UnsafePointer<Self>, _ f: UnsafePointer<Self>, step: Int, _ c: UnsafeMutablePointer<Self>, _ n: Int, _ p: Int)
    static func sineCosine(_ s: UnsafeMutablePointer<Self>?, _ c: UnsafeMutablePointer<Self>?, _ x: UnsafePointer<Self>, _ n: Int)
}
extension Float: vDSP_Real {
    @inlinable public static func dot(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ n: Int) -> Float { pk_dot(a, 1, b, 1, n) }
    @inlinable public static func sum(_ a: UnsafePointer<Float>, _ n: Int) -> Float { pk_sum(a, 1, n) }
    @inlinable public static func sumOfSquares(_ a: UnsafePointer<Float>, _ n: Int) -> Float { pk_sum_squares(a, 1, n) }
    @inlinable public static func sumOfSizes(_ a: UnsafePointer<Float>, _ n: Int) -> Float { pk_sum_sizes(a, 1, n) }
    @inlinable public static func largest(_ a: UnsafePointer<Float>, _ n: Int) -> Float { pk_largest(a, 1, n) }
    @inlinable public static func smallest(_ a: UnsafePointer<Float>, _ n: Int) -> Float { pk_smallest(a, 1, n) }
    @inlinable public static func largestSize(_ a: UnsafePointer<Float>, _ n: Int) -> Float { pk_largest_size(a, 1, n) }
    @inlinable public static func filter(_ a: UnsafePointer<Float>, _ f: UnsafePointer<Float>, step: Int, _ c: UnsafeMutablePointer<Float>, _ n: Int, _ p: Int) { pk_filter(a, 1, 1, f, step, c, 1, n, p) }
    @inlinable public static func sineCosine(_ s: UnsafeMutablePointer<Float>?, _ c: UnsafeMutablePointer<Float>?, _ x: UnsafePointer<Float>, _ n: Int) { pk_sine_cosine(s, c, x, n) }
}
extension Double: vDSP_Real {
    @inlinable public static func dot(_ a: UnsafePointer<Double>, _ b: UnsafePointer<Double>, _ n: Int) -> Double { pk_dotd(a, 1, b, 1, n) }
    @inlinable public static func sum(_ a: UnsafePointer<Double>, _ n: Int) -> Double { pk_sumd(a, 1, n) }
    @inlinable public static func sumOfSquares(_ a: UnsafePointer<Double>, _ n: Int) -> Double { pk_sum_squaresd(a, 1, n) }
    @inlinable public static func sumOfSizes(_ a: UnsafePointer<Double>, _ n: Int) -> Double { pk_sum_sizesd(a, 1, n) }
    @inlinable public static func largest(_ a: UnsafePointer<Double>, _ n: Int) -> Double { pk_largestd(a, 1, n) }
    @inlinable public static func smallest(_ a: UnsafePointer<Double>, _ n: Int) -> Double { pk_smallestd(a, 1, n) }
    @inlinable public static func largestSize(_ a: UnsafePointer<Double>, _ n: Int) -> Double { pk_largest_sized(a, 1, n) }
    @inlinable public static func filter(_ a: UnsafePointer<Double>, _ f: UnsafePointer<Double>, step: Int, _ c: UnsafeMutablePointer<Double>, _ n: Int, _ p: Int) { pk_filterd(a, 1, 1, f, step, c, 1, n, p) }
    @inlinable public static func sineCosine(_ s: UnsafeMutablePointer<Double>?, _ c: UnsafeMutablePointer<Double>?, _ x: UnsafePointer<Double>, _ n: Int) { pk_sine_cosined(s, c, x, n) }
}
