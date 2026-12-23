import Foundation

/// The strength of a time signal in the last seconds, for a display that runs along.
@MainActor final class ClockStrip {
    private(set) var points: [(time: Double, strength: Float)] = []
    private(set) var top: Float = 0
    private var signal = ""

    func add(_ b: ClockCheck.Beat, of s: String) {
        let t = b.time.timeIntervalSince1970
        if s != signal || points.last.map({ abs(t - $0.time) > 0.5 }) == true { points = []; top = 0; signal = s }
        points += b.strength.enumerated().map { (t + (Double($0.offset) + 0.5) * ClockCheck.Beat.step, $0.element) }
        if let old = points.firstIndex(where: { $0.time > t - 8 }), old > 400 { points.removeFirst(old) }
        // The scale follows slowly, so that fading can be seen.
        top = max(b.strength.sorted().dropLast().last ?? 0, top * 0.997)
    }
}
