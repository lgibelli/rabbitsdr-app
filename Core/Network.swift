import Accelerate
import Foundation

/// Runs a small neural network from an ONNX file: just the operations that the voice filter needs, with sizes that
/// never change. Everything is laid out once; after that a run only does arithmetic, without asking for memory.
final class Network {
    /// Numbers in memory that belong to the network, with their dimensions. Several values may share the same memory.
    final class Values {
        let shape: [Int], data: UnsafeMutablePointer<Float>
        private let owner: AnyObject?, owns: Bool
        var count: Int { shape.reduce(1, *) }
        init(_ shape: [Int]) {
            self.shape = shape; owner = nil; owns = true
            let n = max(1, shape.reduce(1, *))
            data = .allocate(capacity: n); data.initialize(repeating: 0, count: n)
        }
        /// The same numbers with other dimensions.
        init(_ other: Values, as shape: [Int]) { self.shape = shape; data = other.data; owner = other; owns = false }
        deinit { if owns { data.deallocate() } }
    }
    struct Problem: Error, CustomStringConvertible { let description: String }

    private var values: [String: Values] = [:], whole: [String: [Int]] = [:]
    private var steps: [() -> Void] = []
    private(set) var inputs: [Values] = [], outputs: [Values] = []
    let notes: [String: String]

    /// `inputs` in the order of the file.
    init(_ file: Data) throws {
        let model = try ONNX(file)
        notes = model.notes
        for (name, t) in model.tensors { if let w = t.whole { whole[name] = w; wholeShape[name] = t.shape } else { let v = Values(t.shape); for (i, x) in t.numbers.enumerated() { v.data[i] = x }; values[name] = v } }
        for (name, shape) in model.inputs where values[name] == nil { let v = Values(shape); values[name] = v; inputs.append(v) }
        for n in model.nodes { try lay(n) }
        outputs = try model.outputs.map { try value($0) }
    }

    func run() { for s in steps { s() } }

    // MARK: Laying out

    private var wholeShape: [String: [Int]] = [:]
    private func value(_ name: String) throws -> Values {
        if let v = values[name] { return v }
        if let w = whole[name] { let v = Values(wholeShape[name] ?? [w.count]); for (i, x) in w.enumerated() { v.data[i] = Float(x) }; values[name] = v; return v }
        throw Problem(description: "no value \(name)")
    }
    private func integers(_ name: String) throws -> [Int] {
        if let w = whole[name] { return w }
        throw Problem(description: "\(name) isn't a constant list of whole numbers")
    }
    private static func strides(_ s: [Int]) -> [Int] { var r = [Int](repeating: 1, count: s.count); for i in stride(from: s.count - 2, through: 0, by: -1) { r[i] = r[i + 1] * s[i + 1] }; return r }
    private static func axis(_ a: Int, _ rank: Int) -> Int { a < 0 ? a + rank : a }

    /// For each number of the result, where it comes from.
    private static func places(_ shape: [Int], _ strides: [Int], start: Int = 0) -> [Int32] {
        var out = [Int32(start)]
        for (n, s) in zip(shape, strides) {
            var next: [Int32] = []; next.reserveCapacity(out.count * n)
            for o in out { for i in 0..<n { next.append(o + Int32(i * s)) } }
            out = next
        }
        return out
    }
    /// A result whose numbers are copied from somewhere else. Runs of neighbours are copied at once.
    private func pick(_ from: Values, _ shape: [Int], _ places: [Int32]) -> Values {
        let to = Values(shape)
        var runs: [(to: Int, from: Int, count: Int)] = []
        for (i, p) in places.enumerated() {
            if let r = runs.last, Int(p) == r.from + r.count { runs[runs.count - 1].count += 1 } else { runs.append((i, Int(p), 1)) }
        }
        let a = from.data, b = to.data
        if runs.count * 4 > places.count { steps.append { places.withUnsafeBufferPointer { p in for i in 0..<p.count { b[i] = a[Int(p[i])] } } } }
        else { steps.append { for r in runs { (b + r.to).update(from: a + r.from, count: r.count) } } }
        return to
    }

    private enum Binary { case add, subtract, multiply, divide }
    private func combine(_ a: Values, _ b: Values, _ kind: Binary) throws -> Values {
        let rank = max(a.shape.count, b.shape.count)
        let sa = [Int](repeating: 1, count: rank - a.shape.count) + a.shape, sb = [Int](repeating: 1, count: rank - b.shape.count) + b.shape
        let shape = try zip(sa, sb).map { x, y in
            guard x == y || x == 1 || y == 1 else { throw Problem(description: "sizes \(a.shape) and \(b.shape) don't fit") }
            return max(x, y)
        }
        let out = Values(shape), o = out.data, n = vDSP_Length(out.count)
        func spread(_ v: Values, _ s: [Int]) -> UnsafeMutablePointer<Float> {
            if s == shape { return v.data }
            let copy = pick(v, shape, Self.places(shape, zip(s, Self.strides(s)).map { $0 == 1 ? 0 : $1 }))
            kept.append(copy)
            return copy.data
        }
        if b.count == 1, sa == shape {
            let x = a.data, y = b.data
            switch kind {
            case .add: steps.append { vDSP_vsadd(x, 1, y, o, 1, n) }
            case .subtract: steps.append { var m = -y[0]; vDSP_vsadd(x, 1, &m, o, 1, n) }
            case .multiply: steps.append { vDSP_vsmul(x, 1, y, o, 1, n) }
            case .divide: steps.append { vDSP_vsdiv(x, 1, y, o, 1, n) }
            }
            return out
        }
        let x = spread(a, sa), y = spread(b, sb)
        switch kind {
        case .add: steps.append { vDSP_vadd(x, 1, y, 1, o, 1, n) }
        case .subtract: steps.append { vDSP_vsub(y, 1, x, 1, o, 1, n) }      // vDSP takes them the other way round
        case .multiply: steps.append { vDSP_vmul(x, 1, y, 1, o, 1, n) }
        case .divide: steps.append { vDSP_vdiv(y, 1, x, 1, o, 1, n) }
        }
        return out
    }
    private var kept: [AnyObject] = []

    private func each(_ a: Values, _ f: @escaping (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) -> Values {
        let out = Values(a.shape), n = a.count, x = a.data, y = out.data
        steps.append { f(x, y, n) }
        return out
    }
    fileprivate static func sigmoid(_ x: UnsafePointer<Float>, _ y: UnsafeMutablePointer<Float>, _ n: Int) {
        var m: Float = -1, one: Float = 1, c = Int32(n)
        vDSP_vsmul(x, 1, &m, y, 1, vDSP_Length(n)); vvexpf(y, y, &c); vDSP_vsadd(y, 1, &one, y, 1, vDSP_Length(n)); vvrecf(y, y, &c)
    }

    private func lay(_ n: ONNX.Node) throws {
        func arg(_ i: Int) throws -> Values { try value(n.inputs[i]) }
        func number(_ k: String, _ d: Int) -> Int { n.whole[k]?.first ?? d }
        var out: Values
        switch n.kind {
        case "Add": out = try combine(arg(0), arg(1), .add)
        case "Sub": out = try combine(arg(0), arg(1), .subtract)
        case "Mul": out = try combine(arg(0), arg(1), .multiply)
        case "Div": out = try combine(arg(0), arg(1), .divide)
        case "Pow":
            guard try arg(1).count == 1, try arg(1).data[0] == 2 else { throw Problem(description: "only squares") }
            out = each(try arg(0)) { vDSP_vsq($0, 1, $1, 1, vDSP_Length($2)) }
        case "Sqrt": out = each(try arg(0)) { var c = Int32($2); vvsqrtf($1, $0, &c) }
        case "Log": out = each(try arg(0)) { var c = Int32($2); vvlogf($1, $0, &c) }
        case "Tanh": out = each(try arg(0)) { var c = Int32($2); vvtanhf($1, $0, &c) }
        case "Sigmoid": out = each(try arg(0)) { Self.sigmoid($0, $1, $2) }
        case "Relu": out = each(try arg(0)) { var z: Float = 0; vDSP_vthr($0, 1, &z, $1, 1, vDSP_Length($2)) }
        case "Reshape":
            let a = try arg(0); var s = try integers(n.inputs[1])
            for i in s.indices where s[i] == 0 { s[i] = a.shape[i] }
            if let i = s.firstIndex(of: -1) { s[i] = 1; s[i] = a.count / s.reduce(1, *) }
            guard s.reduce(1, *) == a.count else { throw Problem(description: "reshape \(a.shape) to \(s)") }
            out = Values(a, as: s)
        case "Flatten":
            let a = try arg(0), k = number("axis", 1)
            out = Values(a, as: [a.shape[..<k].reduce(1, *), a.shape[k...].reduce(1, *)])
        case "Squeeze":
            let a = try arg(0), gone = Set(try integers(n.inputs[1]).map { Self.axis($0, a.shape.count) })
            out = Values(a, as: a.shape.indices.filter { !gone.contains($0) }.map { a.shape[$0] })
        case "Unsqueeze":
            let a = try arg(0), new = try integers(n.inputs[1]), rank = a.shape.count + new.count
            var s = a.shape
            for k in new.map({ Self.axis($0, rank) }).sorted() { s.insert(1, at: k) }
            out = Values(a, as: s)
        case "Transpose":
            let a = try arg(0), p = n.whole["perm"]!, s = Self.strides(a.shape)
            let shape = p.map { a.shape[$0] }
            // Moving dimensions of size one changes nothing in memory.
            out = p.filter { a.shape[$0] > 1 } == p.filter { a.shape[$0] > 1 }.sorted() ? Values(a, as: shape) : pick(a, shape, Self.places(shape, p.map { s[$0] }))
        case "Slice":
            let a = try arg(0), from = try integers(n.inputs[1]), to = try integers(n.inputs[2])
            let axes = n.inputs.count > 3 ? try integers(n.inputs[3]) : Array(from.indices), by = n.inputs.count > 4 ? try integers(n.inputs[4]) : axes.map { _ in 1 }
            var shape = a.shape, s = Self.strides(a.shape), start = 0
            for (i, x) in axes.enumerated() {
                let k = Self.axis(x, a.shape.count), size = a.shape[k]
                guard by[i] > 0 else { throw Problem(description: "backward slice") }
                let f = min(max(from[i] < 0 ? from[i] + size : from[i], 0), size), t = min(max(to[i] < 0 ? to[i] + size : to[i], 0), size)
                start += f * s[k]; shape[k] = max(0, (t - f + by[i] - 1) / by[i]); s[k] *= by[i]
            }
            out = pick(a, shape, Self.places(shape, s, start: start))
        case "Gather":
            let a = try arg(0), k = Self.axis(number("axis", 0), a.shape.count), at = try integers(n.inputs[1])
            guard at.count == 1 else { throw Problem(description: "gathers one at a time") }
            var shape = a.shape, s = Self.strides(a.shape)
            let start = Self.axis(at[0], a.shape[k]) * s[k]
            shape.remove(at: k); s.remove(at: k)
            out = pick(a, shape, Self.places(shape, s, start: start))
        case "Split":
            let a = try arg(0), k = Self.axis(number("axis", 0), a.shape.count), sizes = try integers(n.inputs[1]), s = Self.strides(a.shape)
            var at = 0
            for (name, size) in zip(n.outputs, sizes) {
                var shape = a.shape; shape[k] = size
                values[name] = pick(a, shape, Self.places(shape, s, start: at * s[k]))
                at += size
            }
            return
        case "Concat":
            let all = try n.inputs.map(value), k = Self.axis(number("axis", 0), all[0].shape.count)
            var shape = all[0].shape; shape[k] = all.reduce(0) { $0 + $1.shape[k] }
            out = Values(shape)
            let rows = shape[..<k].reduce(1, *), inner = shape[(k + 1)...].reduce(1, *), width = shape[k] * inner, o = out.data
            var at = 0
            for v in all {
                let part = v.shape[k] * inner, here = at, x = v.data
                steps.append { for r in 0..<rows { (o + r * width + here).update(from: x + r * part, count: part) } }
                at += part
            }
        case "Pad":
            // Reflection at both ends of the last dimension.
            let a = try arg(0), p = try integers(n.inputs[1]), rank = a.shape.count, size = a.shape[rank - 1], before = p[rank - 1], after = p[2 * rank - 1]
            guard n.text["mode"] == "reflect", p.enumerated().allSatisfy({ $0.offset % rank == rank - 1 || $0.element == 0 }) else { throw Problem(description: "only reflects the last dimension") }
            var shape = a.shape; shape[rank - 1] += before + after
            var places: [Int32] = []
            for row in 0..<a.count / size { for i in -before..<size + after { let j = i < 0 ? -i : i >= size ? 2 * size - 2 - i : i; places.append(Int32(row * size + j)) } }
            out = pick(a, shape, places)
        case "ReduceSum":
            let a = try arg(0), gone = Set(try integers(n.inputs[1]).map { Self.axis($0, a.shape.count) })
            guard gone.count == 1, let k = gone.first, number("keepdims", 1) == 0 else { throw Problem(description: "sums along one dimension") }
            var shape = a.shape; let size = shape.remove(at: k), inner = shape[k...].reduce(1, *), rows = shape[..<k].reduce(1, *)
            out = Values(shape)
            let x = a.data, o = out.data
            steps.append {
                for r in 0..<rows {
                    let to = o + r * inner
                    to.update(from: x + r * size * inner, count: inner)
                    for i in 1..<max(1, size) { vDSP_vadd(to, 1, x + (r * size + i) * inner, 1, to, 1, vDSP_Length(inner)) }
                }
            }
        case "MatMul": out = try multiply(arg(0), arg(1))
        case "Gemm":
            let a = try arg(0), w = try arg(1), b = try arg(2)
            guard number("transB", 0) == 1, number("transA", 0) == 0, b.count == w.shape[0] else { throw Problem(description: "Gemm of another kind") }
            let rows = Int32(a.shape[0]), wide = Int32(w.shape[0]), deep = Int32(w.shape[1])
            out = Values([a.shape[0], w.shape[0]])
            let x = a.data, y = w.data, c = b.data, o = out.data
            steps.append {
                for r in 0..<Int(rows) { (o + r * Int(wide)).update(from: c, count: Int(wide)) }
                cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, rows, wide, deep, 1, x, deep, y, deep, 1, o, wide)
            }
        case "LayerNormalization":
            let a = try arg(0), scale = try arg(1), shift = try arg(2), size = a.shape.last!, rows = a.count / size, e = n.numbers["epsilon"] ?? 1e-5
            guard number("axis", -1) == -1 else { throw Problem(description: "normalises the last dimension only") }
            out = Values(a.shape)
            let x = a.data, o = out.data, g = scale.data, b = shift.data, l = vDSP_Length(size)
            steps.append {
                for r in 0..<rows {
                    let i = x + r * size, t = o + r * size
                    var mean: Float = 0, power: Float = 0
                    vDSP_meanv(i, 1, &mean, l); mean = -mean
                    vDSP_vsadd(i, 1, &mean, t, 1, l); vDSP_measqv(t, 1, &power, l)
                    var k = 1 / (power + e).squareRoot()
                    vDSP_vsmul(t, 1, &k, t, 1, l); vDSP_vma(t, 1, g, 1, b, 1, t, 1, l)
                }
            }
        case "Conv": out = try convolve(n)
        case "GRU": try recur(n); return
        default: throw Problem(description: "unknown operation \(n.kind)")
        }
        values[n.outputs[0]] = out
    }

    /// Matrix product of the last two dimensions, the others side by side.
    private func multiply(_ a: Values, _ b: Values) throws -> Values {
        let ra = a.shape.count, rb = b.shape.count, rows = a.shape[ra - 2], deep = a.shape[ra - 1], wide = b.shape[rb - 1]
        guard b.shape[rb - 2] == deep else { throw Problem(description: "product of \(a.shape) and \(b.shape)") }
        let rank = max(ra, rb) - 2
        let sa = [Int](repeating: 1, count: rank - ra + 2) + a.shape[..<(ra - 2)], sb = [Int](repeating: 1, count: rank - rb + 2) + b.shape[..<(rb - 2)]
        let side = zip(sa, sb).map { max($0, $1) }
        let pa = Self.places(side, zip(sa, Self.strides(sa)).map { $0 == 1 ? 0 : $1 }), pb = Self.places(side, zip(sb, Self.strides(sb)).map { $0 == 1 ? 0 : $1 })
        let out = Values(side + [rows, wide]), x = a.data, y = b.data, o = out.data
        steps.append {
            for i in 0..<pa.count {
                cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, Int32(rows), Int32(wide), Int32(deep), 1, x + Int(pa[i]) * rows * deep, Int32(deep), y + Int(pb[i]) * deep * wide, Int32(wide), 0, o + i * rows * wide, Int32(wide))
            }
        }
        return out
    }

    private func convolve(_ n: ONNX.Node) throws -> Values {
        let a = try value(n.inputs[0]), w = try value(n.inputs[1]), bias = n.inputs.count > 2 ? try value(n.inputs[2]) : nil
        let groups = n.whole["group"]?.first ?? 1, pads = n.whole["pads"] ?? [0, 0, 0, 0], step = n.whole["strides"] ?? [1, 1]
        guard a.shape.count == 4, a.shape[0] == 1, n.whole["dilations"].map({ $0 == [1, 1] }) ?? true else { throw Problem(description: "convolution of \(a.shape)") }
        let (ci, hi, wi) = (a.shape[1], a.shape[2], a.shape[3]), (co, cg, kh, kw) = (w.shape[0], w.shape[1], w.shape[2], w.shape[3])
        let ho = (hi + pads[0] + pads[2] - kh) / step[0] + 1, wo = (wi + pads[1] + pads[3] - kw) / step[1] + 1
        guard cg * groups == ci, co % groups == 0 else { throw Problem(description: "groups don't fit") }
        let out = Values([1, co, ho, wo]), x = a.data, y = w.data, o = out.data, b = bias?.data
        if kh == 1, kw == 1, groups == 1, step == [1, 1], pads == [0, 0, 0, 0] {
            steps.append {
                cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, Int32(co), Int32(hi * wi), Int32(ci), 1, y, Int32(ci), x, Int32(hi * wi), 0, o, Int32(hi * wi))
                if let b { for c in 0..<co { var v = b[c]; vDSP_vsadd(o + c * hi * wi, 1, &v, o + c * hi * wi, 1, vDSP_Length(hi * wi)) } }
            }
            return out
        }
        // One number of the kernel at a time, along a whole row.
        struct Run { let to: Int, from: Int, weight: Int, count: Int }
        var runs: [Run] = []
        for c in 0..<co { let g = c / (co / groups); for i in 0..<cg { for h in 0..<ho { for p in 0..<kh {
            let row = h * step[0] + p - pads[0]
            guard row >= 0, row < hi else { continue }
            for q in 0..<kw {
                let first = max(0, (pads[1] - q + step[1] - 1) / step[1]), last = min(wo - 1, (wi - 1 + pads[1] - q) / step[1])
                guard last >= first, wi - 1 + pads[1] - q >= 0 else { continue }
                runs.append(Run(to: (c * ho + h) * wo + first, from: ((g * cg + i) * hi + row) * wi + first * step[1] + q - pads[1], weight: ((c * cg + i) * kh + p) * kw + q, count: last - first + 1))
            }
        } } } }
        let total = out.count, s = step[1]
        steps.append {
            if let b { for c in 0..<co { (o + c * ho * wo).update(repeating: b[c], count: ho * wo) } } else { o.update(repeating: 0, count: total) }
            for r in runs { vDSP_vsma(x + r.from, s, y + r.weight, o + r.to, 1, o + r.to, 1, vDSP_Length(r.count)) }
        }
        return out
    }

    /// Reads a sequence forwards and backwards.
    private func recur(_ n: ONNX.Node) throws {
        let a = try value(n.inputs[0]), w = try value(n.inputs[1]), r = try value(n.inputs[2]), b = try value(n.inputs[3])
        let h = n.whole["hidden_size"]![0], (length, side, size) = (a.shape[0], a.shape[1], a.shape[2])
        guard n.text["direction"] == "bidirectional", n.whole["linear_before_reset"] == [1], w.shape == [2, 3 * h, size] else { throw Problem(description: "GRU of another kind") }
        let first = n.inputs.count > 5 && !n.inputs[5].isEmpty ? try value(n.inputs[5]) : Values([2, side, h])
        let all = Values([length, 2, side, h]), last = Values([2, side, h]), gx = Values([side, 3 * h]), gh = Values([side, 3 * h])
        kept += [gx, gh, first]
        let x = a.data, o = all.data, l = last.data, ux = gx.data, uh = gh.data, start = first.data, H = Int32(h), S = Int32(side), both = vDSP_Length(h)
        steps.append {
            for d in 0..<2 {
                let W = w.data + d * 3 * h * size, R = r.data + d * 3 * h * h, B = b.data + d * 6 * h
                var past = UnsafePointer(start + d * side * h)
                for k in 0..<length {
                    let t = d == 0 ? k : length - 1 - k, now = o + (t * 2 + d) * side * h
                    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, S, 3 * H, Int32(size), 1, x + t * side * size, Int32(size), W, Int32(size), 0, ux, 3 * H)
                    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, S, 3 * H, H, 1, past, H, R, H, 0, uh, 3 * H)
                    for i in 0..<side {
                        let px = ux + i * 3 * h, ph = uh + i * 3 * h, old = past + i * h, new = now + i * h
                        vDSP_vadd(px, 1, B, 1, px, 1, 3 * both); vDSP_vadd(ph, 1, B + 3 * h, 1, ph, 1, 3 * both)
                        // How much to keep and how much of the past to use.
                        vDSP_vadd(px, 1, ph, 1, px, 1, 2 * both)
                        Network.sigmoid(px, px, 2 * h)
                        vDSP_vma(px + h, 1, ph + 2 * h, 1, px + 2 * h, 1, px + 2 * h, 1, both)
                        var c = H
                        vvtanhf(px + 2 * h, px + 2 * h, &c)
                        for j in 0..<h { new[j] = px[2 * h + j] + px[j] * (old[j] - px[2 * h + j]) }
                    }
                    past = UnsafePointer(now)
                }
                (l + d * side * h).update(from: past, count: side * h)
            }
        }
        if !n.outputs[0].isEmpty { values[n.outputs[0]] = all }
        if n.outputs.count > 1, !n.outputs[1].isEmpty { values[n.outputs[1]] = last }
        kept += [all, last]
    }
}

/// Reads as much of the ONNX format (Protocol Buffers) as is needed.
struct ONNX {
    struct Tensor { var shape: [Int] = [], numbers: [Float] = [], whole: [Int]? }
    struct Node { var kind = "", inputs: [String] = [], outputs: [String] = [], whole: [String: [Int]] = [:], numbers: [String: Float] = [:], text: [String: String] = [:], tensor: Tensor? }
    private(set) var nodes: [Node] = [], tensors: [String: Tensor] = [:], inputs: [(String, [Int])] = [], outputs: [String] = [], notes: [String: String] = [:]

    init(_ file: Data) throws {
        for f in try Fields([UInt8](file)[...]) {
            if f.number == 14 { var k = "", v = ""; for g in try Fields(f.bytes) { if g.number == 1 { k = g.text } else if g.number == 2 { v = g.text } }; notes[k] = v }
            guard f.number == 7 else { continue }
            for g in try Fields(f.bytes) {
                switch g.number {
                case 1:
                    let n = try Self.node(g.bytes)
                    if n.kind == "Constant", let t = n.tensor { tensors[n.outputs[0]] = t } else { nodes.append(n) }
                case 5: let (name, t) = try Self.tensor(g.bytes); tensors[name] = t
                case 11: inputs.append(try Self.described(g.bytes))
                case 12: outputs.append(try Self.described(g.bytes).0)
                default: break
                }
            }
        }
    }

    private static func described(_ b: ArraySlice<UInt8>) throws -> (String, [Int]) {
        var name = "", shape: [Int] = []
        for f in try Fields(b) {
            if f.number == 1 { name = f.text }
            if f.number == 2 { for t in try Fields(f.bytes) where t.number == 1 { for s in try Fields(t.bytes) where s.number == 2 { for d in try Fields(s.bytes) where d.number == 1 { for v in try Fields(d.bytes) where v.number == 1 { shape.append(v.value) } } } } }
        }
        return (name, shape)
    }
    private static func node(_ b: ArraySlice<UInt8>) throws -> Node {
        var n = Node()
        for f in try Fields(b) {
            switch f.number {
            case 1: n.inputs.append(f.text)
            case 2: n.outputs.append(f.text)
            case 4: n.kind = f.text
            case 5:
                var name = "", whole: [Int] = []
                let all = try Fields(f.bytes)
                for a in all where a.number == 1 { name = a.text }
                for a in all {
                    switch a.number {
                    case 2: n.numbers[name] = a.float
                    case 3: n.whole[name] = [a.value]
                    case 4: n.text[name] = a.text
                    case 5: n.tensor = try tensor(a.bytes).1
                    case 8: whole += try a.list()
                    default: break
                    }
                }
                if !whole.isEmpty { n.whole[name] = whole }
            default: break
            }
        }
        return n
    }
    private static func tensor(_ b: ArraySlice<UInt8>) throws -> (String, Tensor) {
        var t = Tensor(), name = "", type = 1, raw: ArraySlice<UInt8> = [], whole: [Int] = []
        for f in try Fields(b) {
            switch f.number {
            case 1: t.shape += try f.list()
            case 2: type = f.value
            case 4: t.numbers += f.isBytes ? floats(f.bytes) : [f.float]
            case 7: whole += try f.list()
            case 8: name = f.text
            case 9: raw = f.bytes
            default: break
            }
        }
        switch type {
        case 1: if !raw.isEmpty { t.numbers = floats(raw) }
        case 7: t.whole = raw.isEmpty ? whole : raw.withUnsafeBytes { p in (0..<p.count / 8).map { Int(p.loadUnaligned(fromByteOffset: $0 * 8, as: Int64.self)) } }
        default: throw Network.Problem(description: "numbers of type \(type)")
        }
        guard (t.whole?.count ?? t.numbers.count) == t.shape.reduce(1, *) else { throw Network.Problem(description: "\(name) is incomplete") }
        return (name, t)
    }
    private static func floats(_ b: ArraySlice<UInt8>) -> [Float] { b.withUnsafeBytes { p in (0..<p.count / 4).map { p.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) } } }

    private struct Field {
        let number: Int, value: Int, bytes: ArraySlice<UInt8>, isBytes: Bool
        var text: String { String(decoding: bytes, as: UTF8.self) }
        var float: Float { Float(bitPattern: UInt32(truncatingIfNeeded: value)) }
        /// Whole numbers come one by one or packed together.
        func list() throws -> [Int] {
            guard isBytes else { return [value] }
            var out: [Int] = [], at = bytes.startIndex
            while at < bytes.endIndex { out.append(try ONNX.number(bytes, &at)) }
            return out
        }
    }
    private static func number(_ b: ArraySlice<UInt8>, _ at: inout Int) throws -> Int {
        var r: UInt64 = 0, shift: UInt64 = 0
        while at < b.endIndex, shift < 64 {
            let c = b[at]; at += 1
            r |= UInt64(c & 127) << shift; shift += 7
            if c < 128 { return Int(truncatingIfNeeded: r) }
        }
        throw Network.Problem(description: "the file is damaged")
    }
    private static func Fields(_ b: ArraySlice<UInt8>) throws -> [Field] {
        var out: [Field] = [], at = b.startIndex
        while at < b.endIndex {
            let key = try number(b, &at)
            switch key & 7 {
            case 0: out.append(Field(number: key >> 3, value: try number(b, &at), bytes: [], isBytes: false))
            case 2:
                let n = try number(b, &at)
                guard n >= 0, n <= b.endIndex - at else { throw Network.Problem(description: "the file is damaged") }
                out.append(Field(number: key >> 3, value: 0, bytes: b[at..<at + n], isBytes: true)); at += n
            case 1, 5:
                let n = key & 7 == 1 ? 8 : 4
                guard n <= b.endIndex - at else { throw Network.Problem(description: "the file is damaged") }
                out.append(Field(number: key >> 3, value: (0..<n).reduce(0) { $0 | Int(b[at + $1]) << (8 * $1) }, bytes: [], isBytes: false)); at += n
            default: throw Network.Problem(description: "the file is damaged")
            }
        }
        return out
    }
    private func Fields(_ b: ArraySlice<UInt8>) throws -> [Field] { try Self.Fields(b) }
}
