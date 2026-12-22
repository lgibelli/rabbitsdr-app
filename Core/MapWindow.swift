import CoreGraphics
import Foundation

/// The part of the world a map shows. Web maps make the world a square: x and y run from 0 to 1, starting at the date line and at 85° north.
/// Where the window is narrower than the world, x goes on across the date line, and everything is there again one world further.
struct MapWindow: Equatable {
    /// What is in the middle.
    var x = 0.53, y = 0.33
    /// How many points wide the whole world would be.
    var scale = 1_400.0
    var size = CGSize(width: 900, height: 420) { didSet { if size != oldValue { settle() } } }

    static func project(_ latitude: Double, _ longitude: Double) -> CGPoint {
        let s = sin(max(-85.05, min(85.05, latitude)) * .pi / 180)
        return .init(x: (longitude + 180) / 360, y: 0.5 - log((1 + s) / (1 - s)) / (4 * .pi))
    }

    /// A low, wide window shows the inhabited part of the world from north to south, with sea on both sides.
    var least: Double { min(size.width, size.height / 0.6) }
    static let most = 256.0 * 1_024

    /// Whether the world is wider than the window, so that it can go round.
    var goesRound: Bool { size.width < scale }

    /// Keeps the world in the window.
    mutating func settle() {
        scale = max(least, min(Self.most, scale))
        func keep(_ v: Double, _ length: Double) -> Double { let half = length / scale / 2; return half >= 0.5 ? 0.5 : max(half, min(1 - half, v)) }
        x = goesRound ? x - x.rounded(.down) : 0.5; y = keep(y, size.height)
    }

    /// Where a place is in the window, counted from the upper left corner.
    func at(_ p: CGPoint) -> CGPoint { .init(x: (p.x - x) * scale + size.width / 2, y: (p.y - y) * scale + size.height / 2) }
    /// The same for a place that may lie on the other side of the date line: the nearer way round counts.
    func near(_ p: CGPoint) -> CGPoint { at(.init(x: goesRound ? p.x + (x - p.x).rounded() : p.x, y: p.y)) }
    /// How many worlds further a way has to be drawn to be seen, for each time it can be seen.
    func shifts(of way: [CGPoint]) -> [Double] {
        guard let low = way.map(\.x).min(), let high = way.map(\.x).max() else { return [] }
        let first = (world(.zero).x - high).rounded(.up), last = (world(.init(x: size.width, y: 0)).x - low).rounded(.down)
        return first <= last ? Array(stride(from: first, through: last, by: 1)) : []
    }
    /// Without the jump from one edge of the world to the other. Across the date line, x runs on beyond 0 or 1.
    static func unbroken(_ way: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = []
        for var p in way { if let last = out.last { p.x += (last.x - p.x).rounded() }; out.append(p) }
        return out
    }
    func world(_ p: CGPoint) -> CGPoint { .init(x: (p.x - size.width / 2) / scale + x, y: (p.y - size.height / 2) / scale + y) }

    mutating func move(_ dx: Double, _ dy: Double) { x -= dx / scale; y -= dy / scale; settle() }
    /// What is under `point` stays there.
    mutating func zoom(_ factor: Double, at point: CGPoint) {
        let before = world(point)
        scale = max(least, min(Self.most, scale * factor))
        let after = world(point)
        x += before.x - after.x; y += before.y - after.y
        settle()
    }
    /// Shows all of these, with room for their names, but never less than some 1500 km, unless `closest` is larger.
    mutating func fit(_ places: [CGPoint], closest: Double = 24) {
        guard var left = places.map(\.x).min(), var right = places.map(\.x).max(), let top = places.map(\.y).min(), let bottom = places.map(\.y).max() else { return }
        // Neighbours on both sides of the date line belong together. Places all over the world stay on the usual map.
        let sorted = places.map(\.x).sorted()
        if right - left > 0.5, let k = sorted.indices.dropFirst().max(by: { sorted[$0] - sorted[$0 - 1] < sorted[$1] - sorted[$1 - 1] }), sorted[k - 1] + 1 - sorted[k] < 0.5 {
            left = sorted[k]; right = sorted[k - 1] + 1
        }
        scale = min(closest * size.width, max(50, size.width - 180) / max(right - left, 1e-9), max(50, size.height - 90) / max(bottom - top, 1e-9))
        x = (left + right) / 2; y = (top + bottom) / 2
        settle()
    }
    func shows(_ p: CGPoint) -> Bool { CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 12).contains(near(p)) }

    struct Tile: Hashable { var z: Int, x: Int, y: Int }
    /// The map pictures needed, and where they go.
    var tiles: [(tile: Tile, place: CGRect)] {
        let z = max(0, min(19, Int((log2(scale / 256) + 0.2).rounded()))), n = 1 << z, side = scale / Double(n)
        let a = world(.zero), b = world(.init(x: size.width, y: size.height))
        func across(_ from: Double, _ to: Double) -> ClosedRange<Int> { goesRound ? Int((from * Double(n)).rounded(.down))...Int((to * Double(n)).rounded(.down)) : range(from, to) }
        func range(_ from: Double, _ to: Double) -> ClosedRange<Int> { let low = max(0, min(n - 1, Int((from * Double(n)).rounded(.down)))); return low...max(low, min(n - 1, Int((to * Double(n)).rounded(.down)))) }
        return range(a.y, b.y).flatMap { ty in across(a.x, b.x).map { tx in
            let o = at(.init(x: Double(tx) / Double(n), y: Double(ty) / Double(n)))
            return (Tile(z: z, x: (tx % n + n) % n, y: ty), CGRect(x: o.x, y: o.y, width: side, height: side))
        } }
    }

    /// The shortest way around the globe. Across the date line, x runs on beyond 0 or 1.
    static func way(_ a: (latitude: Double, longitude: Double), _ b: (latitude: Double, longitude: Double)) -> [CGPoint] {
        func vector(_ p: (latitude: Double, longitude: Double)) -> SIMD3<Double> { let u = p.latitude * .pi / 180, v = p.longitude * .pi / 180; return .init(cos(u) * cos(v), cos(u) * sin(v), sin(u)) }
        let p = vector(a), q = vector(b), angle = acos(max(-1, min(1, (p * q).sum())))
        guard angle > 1e-6, angle < .pi - 1e-6 else { return [project(a.latitude, a.longitude), project(b.latitude, b.longitude)] }
        let steps = max(2, Int(angle * 180 / .pi / 2))
        var out: [CGPoint] = []
        for k in 0...steps {
            let f = Double(k) / Double(steps), v = (sin((1 - f) * angle) * p + sin(f * angle) * q) / sin(angle)
            var here = project(asin(max(-1, min(1, v.z))) * 180 / .pi, atan2(v.y, v.x) * 180 / .pi)
            if let last = out.last { here.x += (last.x - here.x).rounded() }
            out.append(here)
        }
        return out
    }
}
