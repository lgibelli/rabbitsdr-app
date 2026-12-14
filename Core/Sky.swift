import CoreGraphics
import Foundation

/// A satellite that can be received with a small antenna, what it is, and what it sends.
struct Satellite: Decodable, Identifiable, Equatable {
    struct Sends: Decodable, Equatable {
        var khz: Double, mode: Mode, what: String
        var hz: Double { khz * 1e3 }
    }
    /// Its number in the American catalogue.
    var number: Int
    var name: String, about: String, sends: [Sends]
    var id: Int { number }
    var isWeather: Bool { sends.contains { $0.mode == .lrpt } }

    private struct List: Decodable { var satellites: [Satellite] }
    static func list(_ d: Data) -> [Satellite]? {
        guard let all = try? JSONDecoder().decode(List.self, from: d).satellites, !all.isEmpty, Set(all.map(\.number)).count == all.count,
              all.allSatisfy({ s in (1...60).contains(s.name.count) && s.about.count < 600 && !s.sends.isEmpty && s.sends.allSatisfy { $0.mode != .none && (1_000...2_000_000).contains($0.khz) && $0.what.count < 120 } }) else { return nil }
        return all
    }
}

/// One of them on its way around the Earth.
struct Flying: Identifiable {
    var satellite: Satellite, orbit: Orbit
    var id: Int { satellite.number }

    static func all(_ satellites: [Satellite], _ orbits: [Orbit]) -> [Flying] {
        satellites.compactMap { s in orbits.filter { $0.number == s.number }.max { $0.measured < $1.measured }.map { Flying(satellite: s, orbit: $0) } }
    }

    /// Above which place it is, as seen from a globe that stands still: Z points to the north pole, X to 0° east on the equator.
    /// The Earth's radius is 1.
    func over(_ time: Date) -> SIMD3<Double> {
        let p = orbit.place(at: time) / Globe.radius, a = -Globe.turned(time)
        return SIMD3(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a), p.z)
    }

    /// How it looks from a place right now.
    struct View: Equatable {
        /// Degrees above the horizon and from north, and kilometres.
        var height: Double, direction: Double, distance: Double
        /// How many kilometres a second it comes closer. Negative when it flies away.
        var approach: Double
        var isUp: Bool { height >= Pass.horizon }
        /// Waves from something that comes closer arrive faster one after the other.
        func heard(_ hz: Double) -> Double { hz * (1 + approach / 299_792.458) }
    }
    func view(from place: Globe, _ time: Date) -> View {
        let l = place.look(at: orbit.place(at: time), time), after = time.addingTimeInterval(1)
        return View(height: l.height, direction: l.direction, distance: l.distance, approach: l.distance - place.look(at: orbit.place(at: after), after).distance)
    }
    func passes(over place: Globe, after now: Date, hours: Double = 24) -> [Pass] {
        Pass.next([orbit], over: place, after: now, hours: hours, atLeast: 10).map { var p = $0; p.satellite = satellite.name; return p }
    }
}

/// A globe as seen from far away, with a place in the middle.
struct GlobeCamera: Equatable {
    var latitude = 45.0, longitude = 10.0
    /// At 1, satellites 1,500 km up still fit in beside it.
    var zoom = 1.0
    var size = CGSize(width: 400, height: 400)

    var radius: Double { 0.4 * min(size.width, size.height) * zoom }
    var middle: CGPoint { .init(x: size.width / 2, y: size.height / 2) }

    static func vector(_ latitude: Double, _ longitude: Double) -> SIMD3<Double> {
        let y = latitude * .pi / 180, x = longitude * .pi / 180
        return SIMD3(cos(y) * cos(x), cos(y) * sin(x), sin(y))
    }
    static func place(_ v: SIMD3<Double>) -> (latitude: Double, longitude: Double) {
        (asin(max(-1, min(1, v.z / (v * v).sum().squareRoot()))) * 180 / .pi, atan2(v.y, v.x) * 180 / .pi)
    }
    /// To the right, up, and towards whoever looks.
    var axes: (right: SIMD3<Double>, up: SIMD3<Double>, near: SIMD3<Double>) {
        let x = longitude * .pi / 180, y = latitude * .pi / 180
        return (SIMD3(-sin(x), cos(x), 0), SIMD3(-sin(y) * cos(x), -sin(y) * sin(x), cos(y)), Self.vector(latitude, longitude))
    }
    /// Where something is in the picture, counted from the upper left corner, and whether the Earth hides it.
    func at(_ p: SIMD3<Double>) -> (point: CGPoint, hidden: Bool) {
        let a = axes, x = (p * a.right).sum(), y = (p * a.up).sum(), z = (p * a.near).sum()
        return (.init(x: middle.x + x * radius, y: middle.y - y * radius), z < 0 && x * x + y * y < 1)
    }
    /// What is under a point of the picture, or nothing beside the globe.
    func ground(_ p: CGPoint) -> SIMD3<Double>? {
        let x = (p.x - middle.x) / radius, y = (middle.y - p.y) / radius, s = x * x + y * y
        guard s < 1 else { return nil }
        let a = axes
        return x * a.right + y * a.up + (1 - s).squareRoot() * a.near
    }
    mutating func turn(_ dx: Double, _ dy: Double) {
        longitude = (longitude - dx / radius * 180 / .pi / max(0.3, cos(latitude * .pi / 180)) + 540).truncatingRemainder(dividingBy: 360) - 180
        latitude = max(-85, min(85, latitude + dy / radius * 180 / .pi))
    }
    mutating func magnify(_ f: Double) { zoom = max(0.8, min(3, zoom * f)) }
    /// Part of the way to another view, the short way round.
    func towards(_ to: GlobeCamera, _ f: Double) -> GlobeCamera {
        var c = to
        c.latitude = latitude + (to.latitude - latitude) * f
        c.longitude = longitude + ((to.longitude - longitude + 540).truncatingRemainder(dividingBy: 360) - 180) * f
        c.zoom = zoom * pow(to.zoom / zoom, f)
        return c
    }

    /// The edge of the part of the Earth from which something is at least `height` degrees above the horizon.
    static func reach(of p: SIMD3<Double>, height: Double = Pass.horizon) -> [SIMD3<Double>] {
        let r = (p * p).sum().squareRoot(), h = height * .pi / 180, wide = acos(cos(h) / r) - h, n = p / r
        let side = abs(n.z) < 0.9 ? SIMD3(-n.y, n.x, 0) : SIMD3(0, -n.z, n.y), a = side / (side * side).sum().squareRoot()
        let b = SIMD3(n.y * a.z - n.z * a.y, n.z * a.x - n.x * a.z, n.x * a.y - n.y * a.x)
        return (0...90).map { k in let t = Double(k) * 4 * .pi / 180; return cos(wide) * n + sin(wide) * (cos(t) * a + sin(t) * b) }
    }
    /// Where the sun is straight overhead, good to a hundredth of a degree or so.
    static func sun(_ time: Date) -> SIMD3<Double> {
        let rad = Double.pi / 180, d = (time.timeIntervalSince1970 - 946_728_000) / 86_400
        let g = (357.529 + 0.98560028 * d) * rad, l = (280.459 + 0.98564736 * d + 1.915 * sin(g) + 0.020 * sin(2 * g)) * rad, e = 23.439 * rad
        let p = SIMD3(cos(l), cos(e) * sin(l), sin(e) * sin(l)), a = -Globe.turned(time)
        return SIMD3(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a), p.z)
    }

    /// Where the rows of a square web map are, by the sine of the latitude.
    private static let rows: [Float] = (0...4_096).map { i in
        let s = max(-0.99627, min(0.99627, Double(i) / 2_048 - 1))        // it ends at 85° north and south
        return Float(0.5 - log((1 + s) / (1 - s)) / (4 * .pi))
    }
    /// Bends a web map around the globe, with day and night. `map` is a square of `side` points in the order alpha, red, green, blue.
    func picture(of map: [UInt32], side: Int, scale: Double, sun: SIMD3<Double>) -> CGImage? {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard w > 1, h > 1, map.count == side * side else { return nil }
        let r = Float(radius * scale), cx = Float(middle.x * scale), cy = Float(middle.y * scale), a = axes
        let right = SIMD3<Float>(a.right), up = SIMD3<Float>(a.up), near = SIMD3<Float>(a.near), light = SIMD3<Float>(sun)
        var out = [UInt32](repeating: 0, count: w * h)
        out.withUnsafeMutableBufferPointer { o in map.withUnsafeBufferPointer { m in Self.rows.withUnsafeBufferPointer { rows in
            let o = o.baseAddress!, m = m.baseAddress!, rows = rows.baseAddress!, n = Float(side)
            DispatchQueue.concurrentPerform(iterations: h) { j in
                let y = (cy - Float(j) - 0.5) / r
                guard abs(y) < 1 else { return }
                for i in 0..<w {
                    let x = (Float(i) + 0.5 - cx) / r, s = x * x + y * y
                    guard s < 1 else { continue }
                    let z = (1 - s).squareRoot(), p = x * right + y * up + z * near
                    // Between four points of the map, so that nothing jumps while it turns.
                    let u = (atan2(p.y, p.x) / (2 * .pi) + 0.5) * n - 0.5, k = min(4_095.9, max(0, (p.z + 1) * 2_048)), k0 = Int(k)
                    let v = max(0, min(n - 1.001, (rows[k0] + (rows[k0 + 1] - rows[k0]) * (k - Float(k0))) * n - 0.5))
                    let u0 = u.rounded(.down), fu = u - u0, v0 = Int(v), fv = v - Float(v0), left = (Int(u0) + side) % side, next = (left + 1) % side
                    func color(_ c: UInt32) -> SIMD3<Float> { SIMD3(Float(c >> 16 & 255), Float(c >> 8 & 255), Float(c & 255)) }
                    let top = color(m[v0 * side + left]) * (1 - fu) + color(m[v0 * side + next]) * fu
                    let low = color(m[(v0 + 1) * side + left]) * (1 - fu) + color(m[(v0 + 1) * side + next]) * fu
                    var c = top * (1 - fv) + low * fv
                    let day = max(0, min(1, (p * light).sum() * 5 + 0.5)), soft = day * day * (3 - 2 * day)
                    c *= SIMD3<Float>(0.33, 0.36, 0.48) + SIMD3<Float>(0.65, 0.62, 0.50) * soft
                    c *= 0.72 + 0.28 * z
                    let edge = min(1, max(0, (1 - s.squareRoot()) * r))        // a smooth rim
                    c *= edge
                    o[j * w + i] = UInt32(edge * 255) << 24 | UInt32(c.x) << 16 | UInt32(c.y) << 8 | UInt32(c.z)
                }
            }
        } } }
        return out.withUnsafeMutableBytes { b in
            CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
        }
    }
}
