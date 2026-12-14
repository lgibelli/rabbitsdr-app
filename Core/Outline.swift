import Accelerate

/// The shape of a recording: how loud it is from beginning to end, for drawing.
enum Outline {
    /// From 0 to 1, where 1 is the loudest moment. Near silence stays flat instead of being blown up.
    static func of(_ x: [Float], points: Int = 800) -> [Float] {
        let n = min(points, x.count)
        guard n > 0 else { return [] }
        let peaks = (0..<n).map { k in vDSP.maximumMagnitude(x[k * x.count / n..<(k + 1) * x.count / n]) }
        return vDSP.multiply(1 / max(0.02, vDSP.maximum(peaks)), peaks)
    }
    /// The same with fewer points. The loudest of each group counts, so short words don't vanish.
    static func fit(_ outline: [Float], _ points: Int) -> [Float] {
        guard points > 0, points < outline.count else { return outline }
        return (0..<points).map { k in outline[k * outline.count / points..<(k + 1) * outline.count / points].max() ?? 0 }
    }
}
