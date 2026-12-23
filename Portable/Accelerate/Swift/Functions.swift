// The functions that take pointers, strides and a count. Each stride belongs to the pointer before it.
import PortableKernels

public typealias vDSP_In = UnsafePointer<Float>
public typealias vDSP_Out = UnsafeMutablePointer<Float>

// MARK: One result for each value

@inlinable public func vDSP_vadd(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ ib: vDSP_Stride, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length) { pk_add(a, ia, b, ib, c, ic, Int(n)) }
/// a - b. The one that is taken away comes first.
@inlinable public func vDSP_vsub(_ b: vDSP_In, _ ib: vDSP_Stride, _ a: vDSP_In, _ ia: vDSP_Stride, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length) { pk_subtract(a, ia, b, ib, c, ic, Int(n)) }
@inlinable public func vDSP_vmul(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ ib: vDSP_Stride, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length) { pk_multiply(a, ia, b, ib, c, ic, Int(n)) }
/// a / b. The one that is divided by comes first.
@inlinable public func vDSP_vdiv(_ b: vDSP_In, _ ib: vDSP_Stride, _ a: vDSP_In, _ ia: vDSP_Stride, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length) { pk_divide(a, ia, b, ib, c, ic, Int(n)) }

@inlinable public func vDSP_vsadd(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length) { pk_add_number(a, ia, b.pointee, c, ic, Int(n)) }
@inlinable public func vDSP_vsmul(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length) { pk_multiply_number(a, ia, b.pointee, c, ic, Int(n)) }
@inlinable public func vDSP_vsdiv(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length) { pk_divide_number(a, ia, b.pointee, c, ic, Int(n)) }
/// At least `b`.
@inlinable public func vDSP_vthr(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length) { pk_at_least(a, ia, b.pointee, c, ic, Int(n)) }
@inlinable public func vDSP_vsq(_ a: vDSP_In, _ ia: vDSP_Stride, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length) { pk_square(a, ia, c, ic, Int(n)) }

/// a * b + c
@inlinable public func vDSP_vma(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ ib: vDSP_Stride, _ c: vDSP_In, _ ic: vDSP_Stride, _ d: vDSP_Out, _ id: vDSP_Stride, _ n: vDSP_Length) { pk_multiply_add(a, ia, b, ib, c, ic, d, id, Int(n)) }
/// a * b + c with one number b.
@inlinable public func vDSP_vsma(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ c: vDSP_In, _ ic: vDSP_Stride, _ d: vDSP_Out, _ id: vDSP_Stride, _ n: vDSP_Length) { pk_number_multiply_add(a, ia, b.pointee, c, ic, d, id, Int(n)) }
/// a * b + c * d with one number each for b and d.
@inlinable public func vDSP_vsmsma(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ c: vDSP_In, _ ic: vDSP_Stride, _ d: vDSP_In, _ e: vDSP_Out, _ ie: vDSP_Stride, _ n: vDSP_Length) { pk_numbers_multiply_add(a, ia, b.pointee, c, ic, d.pointee, e, ie, Int(n)) }
/// a * b + c * d
@inlinable public func vDSP_vmma(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ ib: vDSP_Stride, _ c: vDSP_In, _ ic: vDSP_Stride, _ d: vDSP_In, _ id: vDSP_Stride, _ e: vDSP_Out, _ ie: vDSP_Stride, _ n: vDSP_Length) { pk_products_added(a, ia, b, ib, c, ic, d, id, e, ie, Int(n)) }
/// a * b - c * d
@inlinable public func vDSP_vmmsb(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ ib: vDSP_Stride, _ c: vDSP_In, _ ic: vDSP_Stride, _ d: vDSP_In, _ id: vDSP_Stride, _ e: vDSP_Out, _ ie: vDSP_Stride, _ n: vDSP_Length) { pk_products_subtracted(a, ia, b, ib, c, ic, d, id, e, ie, Int(n)) }

/// a, a + b, a + 2 b and so on.
@inlinable public func vDSP_vramp(_ a: vDSP_In, _ b: vDSP_In, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length) { pk_ramp(a.pointee, b.pointee, c, ic, Int(n)) }
/// The smallest first if `order` is 1, the largest first if it's -1.
public func vDSP_vsort(_ c: vDSP_Out, _ n: vDSP_Length, _ order: Int32) {
    var all = UnsafeMutableBufferPointer(start: c, count: Int(n))
    if order > 0 { all.sort(by: <) } else { all.sort(by: >) }
}

// MARK: One result for all values

@inlinable public func vDSP_dotpr(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ ib: vDSP_Stride, _ c: vDSP_Out, _ n: vDSP_Length) { c.pointee = pk_dot(a, ia, b, ib, Int(n)) }
@inlinable public func vDSP_svesq(_ a: vDSP_In, _ ia: vDSP_Stride, _ c: vDSP_Out, _ n: vDSP_Length) { c.pointee = pk_sum_squares(a, ia, Int(n)) }
@inlinable public func vDSP_meanv(_ a: vDSP_In, _ ia: vDSP_Stride, _ c: vDSP_Out, _ n: vDSP_Length) { c.pointee = pk_sum(a, ia, Int(n)) / Float(n) }
@inlinable public func vDSP_measqv(_ a: vDSP_In, _ ia: vDSP_Stride, _ c: vDSP_Out, _ n: vDSP_Length) { c.pointee = pk_sum_squares(a, ia, Int(n)) / Float(n) }

// MARK: Filters

/// c[i] = the sum of a[i * df + k] * f[k] for all k below p.
@inlinable public func vDSP_desamp(_ a: vDSP_In, _ df: vDSP_Stride, _ f: vDSP_In, _ c: vDSP_Out, _ n: vDSP_Length, _ p: vDSP_Length) { pk_filter(a, df, 1, f, 1, c, 1, Int(n), Int(p)) }
/// c[i] = the sum of a[i + k] * f[k]. To convolve, let `f` point to the last value of the filter and `jf` be -1.
@inlinable public func vDSP_conv(_ a: vDSP_In, _ ia: vDSP_Stride, _ f: vDSP_In, _ jf: vDSP_Stride, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length, _ p: vDSP_Length) { pk_filter(a, ia, ia, f, jf, c, ic, Int(n), Int(p)) }

// MARK: Complex numbers

@inlinable public func vDSP_zvmags(_ a: UnsafePointer<DSPSplitComplex>, _ ia: vDSP_Stride, _ c: vDSP_Out, _ ic: vDSP_Stride, _ n: vDSP_Length) { pk_squares_added(a.pointee.realp, ia, a.pointee.imagp, ia, c, ic, Int(n)) }
/// a * b, or with `conjugate` -1 the conjugate of a times b.
@inlinable public func vDSP_zvmul(_ a: UnsafePointer<DSPSplitComplex>, _ ia: vDSP_Stride, _ b: UnsafePointer<DSPSplitComplex>, _ ib: vDSP_Stride, _ c: UnsafePointer<DSPSplitComplex>, _ ic: vDSP_Stride, _ n: vDSP_Length, _ conjugate: Int32) {
    let a = a.pointee, b = b.pointee, c = c.pointee
    pk_complex_multiply(a.realp, a.imagp, ia, b.realp, b.imagp, ib, c.realp, c.imagp, ic, Int(n), conjugate < 0 ? 1 : 0)
}
/// From one after the other to apart. The stride `ic` counts single numbers, so it's 2 if there are no gaps.
public func vDSP_ctoz(_ c: UnsafePointer<DSPComplex>, _ ic: vDSP_Stride, _ z: UnsafePointer<DSPSplitComplex>, _ iz: vDSP_Stride, _ n: vDSP_Length) {
    let step = ic / 2, re = z.pointee.realp, im = z.pointee.imagp
    for i in 0..<Int(n) { re[i * iz] = c[i * step].real; im[i * iz] = c[i * step].imag }
}
public func vDSP_ztoc(_ z: UnsafePointer<DSPSplitComplex>, _ iz: vDSP_Stride, _ c: UnsafeMutablePointer<DSPComplex>, _ ic: vDSP_Stride, _ n: vDSP_Length) {
    let step = ic / 2, re = z.pointee.realp, im = z.pointee.imagp
    for i in 0..<Int(n) { c[i * step] = DSPComplex(real: re[i * iz], imag: im[i * iz]) }
}

// MARK: Matrices

/// c = a * b, with m rows and n columns in c, and p numbers to add up for each.
public func vDSP_mmul(_ a: vDSP_In, _ ia: vDSP_Stride, _ b: vDSP_In, _ ib: vDSP_Stride, _ c: vDSP_Out, _ ic: vDSP_Stride, _ m: vDSP_Length, _ n: vDSP_Length, _ p: vDSP_Length) {
    let (m, n, p) = (Int(m), Int(n), Int(p))
    if ia == 1 && ib == 1 && ic == 1 { pk_matrix_multiply(m, n, p, 1, a, p, 0, b, n, 0, 0, c, n); return }
    for r in 0..<m { for k in 0..<n { c[(r * n + k) * ic] = pk_dot(a + r * p * ia, ia, b + k * ib, n * ib, p) } }
}
/// Turns a matrix over: m rows and n columns in c.
public func vDSP_mtrans(_ a: vDSP_In, _ ia: vDSP_Stride, _ c: vDSP_Out, _ ic: vDSP_Stride, _ m: vDSP_Length, _ n: vDSP_Length) {
    let (m, n) = (Int(m), Int(n))
    for r in 0..<m { for k in 0..<n { c[(r * n + k) * ic] = a[(k * m + r) * ia] } }
}

public struct CBLAS_ORDER: RawRepresentable, Equatable, Sendable { public var rawValue: UInt32; public init(rawValue: UInt32) { self.rawValue = rawValue } }
public struct CBLAS_TRANSPOSE: RawRepresentable, Equatable, Sendable { public var rawValue: UInt32; public init(rawValue: UInt32) { self.rawValue = rawValue } }
public var CblasRowMajor: CBLAS_ORDER { CBLAS_ORDER(rawValue: 101) }
public var CblasColMajor: CBLAS_ORDER { CBLAS_ORDER(rawValue: 102) }
public var CblasNoTrans: CBLAS_TRANSPOSE { CBLAS_TRANSPOSE(rawValue: 111) }
public var CblasTrans: CBLAS_TRANSPOSE { CBLAS_TRANSPOSE(rawValue: 112) }
public var CblasConjTrans: CBLAS_TRANSPOSE { CBLAS_TRANSPOSE(rawValue: 113) }

/// c = alpha * a * b + beta * c, with m rows and n columns in c.
public func cblas_sgemm(_ order: CBLAS_ORDER, _ transA: CBLAS_TRANSPOSE, _ transB: CBLAS_TRANSPOSE, _ m: Int32, _ n: Int32, _ k: Int32, _ alpha: Float, _ a: vDSP_In?, _ lda: Int32, _ b: vDSP_In?, _ ldb: Int32, _ beta: Float, _ c: vDSP_Out?, _ ldc: Int32) {
    guard m > 0, n > 0, let c else { return }
    let turnA: Int32 = transA == CblasNoTrans ? 0 : 1, turnB: Int32 = transB == CblasNoTrans ? 0 : 1, (m, n, k) = (Int(m), Int(n), Int(k))
    // Without anything to add up nobody looks at a and b.
    let a = a ?? vDSP_In(c), b = b ?? vDSP_In(c)
    // Column by column is the same as row by row with everything turned over, and so with a and b in the other order.
    if order == CblasColMajor { pk_matrix_multiply(n, m, k, alpha, b, Int(ldb), turnB, a, Int(lda), turnA, beta, c, Int(ldc)) }
    else { pk_matrix_multiply(m, n, k, alpha, a, Int(lda), turnA, b, Int(ldb), turnB, beta, c, Int(ldc)) }
}

// MARK: Curves

@inlinable public func vvsincosf(_ s: vDSP_Out, _ c: vDSP_Out, _ x: vDSP_In, _ n: UnsafePointer<Int32>) { pk_sine_cosine(s, c, x, Int(n.pointee)) }
@inlinable public func vvsinf(_ y: vDSP_Out, _ x: vDSP_In, _ n: UnsafePointer<Int32>) { pk_sine_cosine(y, nil, x, Int(n.pointee)) }
@inlinable public func vvcosf(_ y: vDSP_Out, _ x: vDSP_In, _ n: UnsafePointer<Int32>) { pk_sine_cosine(nil, y, x, Int(n.pointee)) }
@inlinable public func vvexpf(_ y: vDSP_Out, _ x: vDSP_In, _ n: UnsafePointer<Int32>) { pk_exp(y, x, Int(n.pointee)) }
@inlinable public func vvlogf(_ y: vDSP_Out, _ x: vDSP_In, _ n: UnsafePointer<Int32>) { pk_log(y, x, Int(n.pointee)) }
@inlinable public func vvtanhf(_ y: vDSP_Out, _ x: vDSP_In, _ n: UnsafePointer<Int32>) { pk_tanh(y, x, Int(n.pointee)) }
/// The angle of the point (x, y).
@inlinable public func vvatan2f(_ z: vDSP_Out, _ y: vDSP_In, _ x: vDSP_In, _ n: UnsafePointer<Int32>) { pk_arctan(z, y, x, Int(n.pointee)) }
@inlinable public func vvsqrtf(_ y: vDSP_Out, _ x: vDSP_In, _ n: UnsafePointer<Int32>) { pk_root(y, x, Int(n.pointee)) }
@inlinable public func vvrecf(_ y: vDSP_Out, _ x: vDSP_In, _ n: UnsafePointer<Int32>) { pk_one_over(y, x, Int(n.pointee)) }
