// The functions of vDSP and vForce for whole arrays: vDSP.add(a, b), vDSP.mean(x) and so on.
import PortableKernels

// MARK: One result for each value

/// a * b + c, in one step where the processor always has that. Elsewhere it would be a slow function call.
@inlinable @inline(__always) func product<T: vDSP_Real>(_ a: T, _ b: T, plus c: T) -> T {
    #if arch(arm64)
    c.addingProduct(a, b)
    #else
    a * b + c
    #endif
}

@inlinable @inline(__always) func made<T>(_ n: Int, _ fill: (inout UnsafeMutableBufferPointer<T>) -> Void) -> [T] {
    [T](unsafeUninitializedCapacity: n) { fill(&$0); $1 = n }
}
@inlinable @inline(__always) func each<A: AccelerateBuffer, R: AccelerateMutableBuffer>(_ a: A, _ r: inout R, _ f: (A.Element) -> R.Element) {
    let n = r.count
    precondition(a.count == n)
    a.withUnsafeBufferPointer { a in r.withUnsafeMutableBufferPointer { r in for i in 0..<n { r[i] = f(a[i]) } } }
}
@inlinable @inline(__always) func each<A: AccelerateBuffer, B: AccelerateBuffer, R: AccelerateMutableBuffer>(_ a: A, _ b: B, _ r: inout R, _ f: (A.Element, B.Element) -> R.Element) {
    let n = r.count
    precondition(a.count == n && b.count == n)
    a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in r.withUnsafeMutableBufferPointer { r in for i in 0..<n { r[i] = f(a[i], b[i]) } } } }
}
@inlinable @inline(__always) func each<A: AccelerateBuffer, B: AccelerateBuffer, C: AccelerateBuffer, R: AccelerateMutableBuffer>(
    _ a: A, _ b: B, _ c: C, _ r: inout R, _ f: (A.Element, B.Element, C.Element) -> R.Element) {
    let n = r.count
    precondition(a.count == n && b.count == n && c.count == n)
    a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in c.withUnsafeBufferPointer { c in
        r.withUnsafeMutableBufferPointer { r in for i in 0..<n { r[i] = f(a[i], b[i], c[i]) } } } } }
}
@inlinable @inline(__always) func each<A: AccelerateBuffer, B: AccelerateBuffer, C: AccelerateBuffer, D: AccelerateBuffer, R: AccelerateMutableBuffer>(
    _ a: A, _ b: B, _ c: C, _ d: D, _ r: inout R, _ f: (A.Element, B.Element, C.Element, D.Element) -> R.Element) {
    let n = r.count
    precondition(a.count == n && b.count == n && c.count == n && d.count == n)
    a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in c.withUnsafeBufferPointer { c in d.withUnsafeBufferPointer { d in
        r.withUnsafeMutableBufferPointer { r in for i in 0..<n { r[i] = f(a[i], b[i], c[i], d[i]) } } } } } }
}

extension vDSP {
    // Each function comes twice: with a new array as its result, and with a place for the result.

    @inlinable public static func add<U, V>(_ scalar: U.Element, _ vector: U, result: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element: vDSP_Real, V.Element == U.Element {
        each(vector, &result) { scalar + $0 }
    }
    @inlinable public static func add<U>(_ scalar: U.Element, _ vector: U) -> [U.Element] where U: AccelerateBuffer, U.Element: vDSP_Real {
        made(vector.count) { add(scalar, vector, result: &$0) }
    }
    @inlinable public static func add<T, U, V>(_ vectorA: T, _ vectorB: U, result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        each(vectorA, vectorB, &result) { $0 + $1 }
    }
    @inlinable public static func add<T, U>(_ vectorA: T, _ vectorB: U) -> [T.Element] where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        made(vectorA.count) { add(vectorA, vectorB, result: &$0) }
    }

    /// a - b
    @inlinable public static func subtract<T, U, V>(_ vectorA: U, _ vectorB: T, result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        each(vectorA, vectorB, &result) { $0 - $1 }
    }
    @inlinable public static func subtract<T, U>(_ vectorA: U, _ vectorB: T) -> [T.Element] where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        made(vectorA.count) { subtract(vectorA, vectorB, result: &$0) }
    }

    @inlinable public static func multiply<U, V>(_ scalar: U.Element, _ vector: U, result: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element: vDSP_Real, V.Element == U.Element {
        each(vector, &result) { scalar * $0 }
    }
    @inlinable public static func multiply<U>(_ scalar: U.Element, _ vector: U) -> [U.Element] where U: AccelerateBuffer, U.Element: vDSP_Real {
        made(vector.count) { multiply(scalar, vector, result: &$0) }
    }
    @inlinable public static func multiply<T, U, V>(_ vectorA: T, _ vectorB: U, result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        each(vectorA, vectorB, &result) { $0 * $1 }
    }
    @inlinable public static func multiply<T, U>(_ vectorA: T, _ vectorB: U) -> [T.Element] where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        made(vectorA.count) { multiply(vectorA, vectorB, result: &$0) }
    }

    @inlinable public static func divide<U, V>(_ vector: U, _ scalar: U.Element, result: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element: vDSP_Real, V.Element == U.Element {
        each(vector, &result) { $0 / scalar }
    }
    @inlinable public static func divide<U>(_ vector: U, _ scalar: U.Element) -> [U.Element] where U: AccelerateBuffer, U.Element: vDSP_Real {
        made(vector.count) { divide(vector, scalar, result: &$0) }
    }
    @inlinable public static func divide<U, V>(_ scalar: U.Element, _ vector: U, result: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element: vDSP_Real, V.Element == U.Element {
        each(vector, &result) { scalar / $0 }
    }
    @inlinable public static func divide<U>(_ scalar: U.Element, _ vector: U) -> [U.Element] where U: AccelerateBuffer, U.Element: vDSP_Real {
        made(vector.count) { divide(scalar, vector, result: &$0) }
    }
    /// a / b
    @inlinable public static func divide<T, U, V>(_ vectorA: T, _ vectorB: U, result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        each(vectorA, vectorB, &result) { $0 / $1 }
    }
    @inlinable public static func divide<T, U>(_ vectorA: T, _ vectorB: U) -> [T.Element] where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        made(vectorA.count) { divide(vectorA, vectorB, result: &$0) }
    }

    // MARK: Products added

    /// a * b + c * d, with one number each for b and d.
    @inlinable public static func add<T, U, V>(multiplication multiplicationAB: (a: T, b: T.Element), multiplication multiplicationCD: (c: U, d: T.Element), result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        let b = multiplicationAB.b, d = multiplicationCD.d
        each(multiplicationAB.a, multiplicationCD.c, &result) { product($0, b, plus: $1 * d) }
    }
    @inlinable public static func add<T, U>(multiplication multiplicationAB: (a: T, b: T.Element), multiplication multiplicationCD: (c: U, d: T.Element)) -> [T.Element] where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        made(multiplicationAB.a.count) { add(multiplication: multiplicationAB, multiplication: multiplicationCD, result: &$0) }
    }
    /// a * b + c * d
    @inlinable public static func add<R, S, T, U, V>(multiplication multiplicationAB: (a: R, b: S), multiplication multiplicationCD: (c: T, d: U), result: inout V) where R: AccelerateBuffer, S: AccelerateBuffer, T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, R.Element: vDSP_Real, S.Element == R.Element, T.Element == R.Element, U.Element == R.Element, V.Element == R.Element {
        each(multiplicationAB.a, multiplicationAB.b, multiplicationCD.c, multiplicationCD.d, &result) { product($0, $1, plus: $2 * $3) }
    }
    @inlinable public static func add<R, S, T, U>(multiplication multiplicationAB: (a: R, b: S), multiplication multiplicationCD: (c: T, d: U)) -> [R.Element] where R: AccelerateBuffer, S: AccelerateBuffer, T: AccelerateBuffer, U: AccelerateBuffer, R.Element: vDSP_Real, S.Element == R.Element, T.Element == R.Element, U.Element == R.Element {
        made(multiplicationAB.a.count) { add(multiplication: multiplicationAB, multiplication: multiplicationCD, result: &$0) }
    }
    /// a * b - c * d
    @inlinable public static func subtract<R, S, T, U, V>(multiplication multiplicationAB: (a: T, b: U), multiplication multiplicationCD: (c: R, d: S), result: inout V) where R: AccelerateBuffer, S: AccelerateBuffer, T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, R.Element: vDSP_Real, S.Element == R.Element, T.Element == R.Element, U.Element == R.Element, V.Element == R.Element {
        each(multiplicationAB.a, multiplicationAB.b, multiplicationCD.c, multiplicationCD.d, &result) { product($0, $1, plus: -($2 * $3)) }
    }
    @inlinable public static func subtract<R, S, T, U>(multiplication multiplicationAB: (a: T, b: U), multiplication multiplicationCD: (c: R, d: S)) -> [R.Element] where R: AccelerateBuffer, S: AccelerateBuffer, T: AccelerateBuffer, U: AccelerateBuffer, R.Element: vDSP_Real, S.Element == R.Element, T.Element == R.Element, U.Element == R.Element {
        made(multiplicationAB.a.count) { subtract(multiplication: multiplicationAB, multiplication: multiplicationCD, result: &$0) }
    }
    /// a * b + c, with one number for b.
    @inlinable public static func add<T, U, V>(multiplication: (a: T, b: T.Element), _ vector: U, result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        let b = multiplication.b
        each(multiplication.a, vector, &result) { product($0, b, plus: $1) }
    }
    @inlinable public static func add<T, U>(multiplication: (a: T, b: T.Element), _ vector: U) -> [T.Element] where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        made(vector.count) { add(multiplication: multiplication, vector, result: &$0) }
    }
    /// a * b + c
    @inlinable public static func add<S, T, U, V>(multiplication: (a: S, b: T), _ vector: U, result: inout V) where S: AccelerateBuffer, T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, S.Element: vDSP_Real, T.Element == S.Element, U.Element == S.Element, V.Element == S.Element {
        each(multiplication.a, multiplication.b, vector, &result) { product($0, $1, plus: $2) }
    }
    @inlinable public static func add<S, T, U>(multiplication: (a: S, b: T), _ vector: U) -> [S.Element] where S: AccelerateBuffer, T: AccelerateBuffer, U: AccelerateBuffer, S.Element: vDSP_Real, T.Element == S.Element, U.Element == S.Element {
        made(vector.count) { add(multiplication: multiplication, vector, result: &$0) }
    }

    // MARK: Other changes

    @inlinable public static func square<U, V>(_ vector: U, result: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element: vDSP_Real, V.Element == U.Element {
        each(vector, &result) { $0 * $0 }
    }
    @inlinable public static func square<U>(_ vector: U) -> [U.Element] where U: AccelerateBuffer, U.Element: vDSP_Real {
        made(vector.count) { square(vector, result: &$0) }
    }
    @inlinable public static func negative<U, V>(_ vector: U, result: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element: vDSP_Real, V.Element == U.Element {
        each(vector, &result) { -$0 }
    }
    @inlinable public static func negative<U>(_ vector: U) -> [U.Element] where U: AccelerateBuffer, U.Element: vDSP_Real {
        made(vector.count) { negative(vector, result: &$0) }
    }
    @inlinable public static func hypot<T, U, V>(_ x: T, _ y: U, result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        each(x, y, &result) { product($0, $0, plus: $1 * $1).squareRoot() }
    }
    @inlinable public static func hypot<T, U>(_ x: T, _ y: U) -> [T.Element] where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        made(x.count) { hypot(x, y, result: &$0) }
    }
    @inlinable public static func clip<U, V>(_ vector: U, to bounds: ClosedRange<U.Element>, result: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element: vDSP_Real, V.Element == U.Element {
        let low = bounds.lowerBound, high = bounds.upperBound
        each(vector, &result) { let x = $0 < low ? low : $0; return x > high ? high : x }
    }
    @inlinable public static func clip<U>(_ vector: U, to bounds: ClosedRange<U.Element>) -> [U.Element] where U: AccelerateBuffer, U.Element: vDSP_Real {
        made(vector.count) { clip(vector, to: bounds, result: &$0) }
    }
    /// The larger one of each pair, or no number if one of them is none.
    @inlinable public static func maximum<T, U, V>(_ vectorA: T, _ vectorB: U, result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        each(vectorA, vectorB, &result) { $0 > $1 ? $0 : $1 >= $0 ? $1 : $0 + $1 }
    }
    @inlinable public static func maximum<T, U>(_ vectorA: T, _ vectorB: U) -> [T.Element] where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        made(vectorA.count) { maximum(vectorA, vectorB, result: &$0) }
    }
    /// The smaller one of each pair, likewise.
    @inlinable public static func minimum<T, U, V>(_ vectorA: T, _ vectorB: U, result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        each(vectorA, vectorB, &result) { $0 < $1 ? $0 : $1 <= $0 ? $1 : $0 + $1 }
    }
    @inlinable public static func minimum<T, U>(_ vectorA: T, _ vectorB: U) -> [T.Element] where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        made(vectorA.count) { minimum(vectorA, vectorB, result: &$0) }
    }

    @inlinable public static func integerToFloatingPoint<T, U>(_ vector: T, floatingPointType: U.Type) -> [U] where T: AccelerateBuffer, T.Element: FixedWidthInteger, U: vDSP_Real {
        made(vector.count) { each(vector, &$0) { U($0) } }
    }

    // MARK: Complex numbers

    /// As many as fit into `result`.
    @inlinable public static func squareMagnitudes<V>(_ splitComplex: DSPSplitComplex, result: inout V) where V: AccelerateMutableBuffer, V.Element == Float {
        let n = result.count
        result.withUnsafeMutableBufferPointer { r in if n > 0 { pk_squares_added(splitComplex.realp, 1, splitComplex.imagp, 1, r.baseAddress!, 1, n) } }
    }
    @inlinable public static func convert(interleavedComplexVector: [DSPComplex], toSplitComplexVector splitComplexVector: inout DSPSplitComplex) {
        vDSP_ctoz(interleavedComplexVector, 2, &splitComplexVector, 1, vDSP_Length(interleavedComplexVector.count))
    }
    @inlinable public static func convert(splitComplexVector: DSPSplitComplex, toInterleavedComplexVector interleavedComplexVector: inout [DSPComplex]) {
        withUnsafePointer(to: splitComplexVector) { vDSP_ztoc($0, 1, &interleavedComplexVector, 2, vDSP_Length(interleavedComplexVector.count)) }
    }
}

// MARK: One result for all values

extension vDSP {
    @inlinable static func all<U: AccelerateBuffer>(_ vector: U, _ f: (UnsafePointer<U.Element>, Int) -> U.Element, none: U.Element) -> U.Element {
        vector.withUnsafeBufferPointer { b in b.isEmpty ? none : f(b.baseAddress!, b.count) }
    }
    @inlinable public static func sum<U>(_ vector: U) -> U.Element where U: AccelerateBuffer, U.Element: vDSP_Real { all(vector, U.Element.sum, none: 0) }
    @inlinable public static func sumOfSquares<U>(_ vector: U) -> U.Element where U: AccelerateBuffer, U.Element: vDSP_Real { all(vector, U.Element.sumOfSquares, none: 0) }
    @inlinable public static func maximum<U>(_ vector: U) -> U.Element where U: AccelerateBuffer, U.Element: vDSP_Real { all(vector, U.Element.largest, none: -.infinity) }
    @inlinable public static func minimum<U>(_ vector: U) -> U.Element where U: AccelerateBuffer, U.Element: vDSP_Real { all(vector, U.Element.smallest, none: .infinity) }
    @inlinable public static func maximumMagnitude<U>(_ vector: U) -> U.Element where U: AccelerateBuffer, U.Element: vDSP_Real { all(vector, U.Element.largestSize, none: 0) }
    /// The mean of nothing is no number.
    @inlinable public static func mean<U>(_ vector: U) -> U.Element where U: AccelerateBuffer, U.Element: vDSP_Real { sum(vector) / U.Element(vector.count) }
    @inlinable public static func meanSquare<U>(_ vector: U) -> U.Element where U: AccelerateBuffer, U.Element: vDSP_Real { sumOfSquares(vector) / U.Element(vector.count) }
    @inlinable public static func meanMagnitude<U>(_ vector: U) -> U.Element where U: AccelerateBuffer, U.Element: vDSP_Real { all(vector, U.Element.sumOfSizes, none: 0) / U.Element(vector.count) }
    @inlinable public static func rootMeanSquare<U>(_ vector: U) -> U.Element where U: AccelerateBuffer, U.Element: vDSP_Real { meanSquare(vector).squareRoot() }

    @inlinable public static func dot<T, U>(_ vectorA: T, _ vectorB: U) -> T.Element where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        precondition(vectorA.count == vectorB.count)
        return vectorA.withUnsafeBufferPointer { a in vectorB.withUnsafeBufferPointer { b in a.isEmpty ? 0 : T.Element.dot(a.baseAddress!, b.baseAddress!, a.count) } }
    }
}

// MARK: Filters

extension vDSP {
    @inlinable static func filter<T, U, V>(_ vector: T, _ kernel: U, backwards: Bool, _ result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        let n = result.count, p = kernel.count
        precondition(p > 0 && vector.count >= n + p - 1)
        if n == 0 { return }
        vector.withUnsafeBufferPointer { x in kernel.withUnsafeBufferPointer { f in result.withUnsafeMutableBufferPointer { r in
            T.Element.filter(x.baseAddress!, f.baseAddress! + (backwards ? p - 1 : 0), step: backwards ? -1 : 1, r.baseAddress!, n, p)
        } } }
    }
    // The filter is laid only where it doesn't stick out. There would be room for one more result than in the new arrays, but
    // Apple's have as many as this too.

    /// With the filter backwards.
    @inlinable public static func convolve<T, U, V>(_ vector: T, withKernel kernel: U, result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        filter(vector, kernel, backwards: true, &result)
    }
    @inlinable public static func convolve<T, U>(_ vector: T, withKernel kernel: U) -> [T.Element] where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        made(vector.count - kernel.count) { convolve(vector, withKernel: kernel, result: &$0) }
    }
    /// With the filter the right way round.
    @inlinable public static func correlate<T, U, V>(_ vector: T, withKernel kernel: U, result: inout V) where T: AccelerateBuffer, U: AccelerateBuffer, V: AccelerateMutableBuffer, T.Element: vDSP_Real, U.Element == T.Element, V.Element == T.Element {
        filter(vector, kernel, backwards: false, &result)
    }
    @inlinable public static func correlate<T, U>(_ vector: T, withKernel kernel: U) -> [T.Element] where T: AccelerateBuffer, U: AccelerateBuffer, T.Element: vDSP_Real, U.Element == T.Element {
        made(vector.count - kernel.count) { correlate(vector, withKernel: kernel, result: &$0) }
    }
}

// MARK: Curves

extension vForce {
    @inlinable static func curve<U: AccelerateBuffer, V: AccelerateMutableBuffer>(_ vector: U, _ result: inout V, _ f: (UnsafePointer<U.Element>, UnsafeMutablePointer<V.Element>, Int) -> Void) {
        let n = result.count
        precondition(vector.count == n)
        vector.withUnsafeBufferPointer { x in result.withUnsafeMutableBufferPointer { r in if n > 0 { f(x.baseAddress!, r.baseAddress!, n) } } }
    }
    @inlinable public static func sin<U, V>(_ vector: U, result: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element: vDSP_Real, V.Element == U.Element {
        curve(vector, &result) { U.Element.sineCosine($1, nil, $0, $2) }
    }
    @inlinable public static func sin<U>(_ vector: U) -> [U.Element] where U: AccelerateBuffer, U.Element: vDSP_Real { made(vector.count) { sin(vector, result: &$0) } }
    @inlinable public static func cos<U, V>(_ vector: U, result: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element: vDSP_Real, V.Element == U.Element {
        curve(vector, &result) { U.Element.sineCosine(nil, $1, $0, $2) }
    }
    @inlinable public static func cos<U>(_ vector: U) -> [U.Element] where U: AccelerateBuffer, U.Element: vDSP_Real { made(vector.count) { cos(vector, result: &$0) } }
    @inlinable public static func sqrt<U, V>(_ vector: U, result: inout V) where U: AccelerateBuffer, V: AccelerateMutableBuffer, U.Element: vDSP_Real, V.Element == U.Element {
        each(vector, &result) { $0.squareRoot() }
    }
    @inlinable public static func sqrt<U>(_ vector: U) -> [U.Element] where U: AccelerateBuffer, U.Element: vDSP_Real { made(vector.count) { sqrt(vector, result: &$0) } }
}
