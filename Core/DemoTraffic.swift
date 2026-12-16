import Foundation

/// Made-up planes and ships for the demo and the tests. Their numbers belong to no country, and where else would they be
/// but in the Bermuda Triangle.
final class DemoTraffic {
    private struct Plane { let id: Int, name: String, kind: Int, y: Double, x: Double, east: Int, north: Int, feet: Int, climb: Int, level: Float }
    private static let planes: [Plane] = [
        .init(id: 0xF0D001, name: "DEMO1", kind: 3, y: 26.1, x: -79.2, east: 420, north: 60, feet: 36_000, climb: 0, level: -52),
        .init(id: 0xF0D002, name: "DEMO2", kind: 5, y: 27.2, x: -75.3, east: -300, north: -310, feet: 39_000, climb: 0, level: -55),
        .init(id: 0xF0D003, name: "FAKE7", kind: 3, y: 25.1, x: -77.6, east: 190, north: 180, feet: 6_000, climb: 1_920, level: -42),
        .init(id: 0xF0D004, name: "NOWHERE", kind: 1, y: 25.9, x: -76.4, east: 60, north: -70, feet: 2_500, climb: 0, level: -46),
        .init(id: 0xF0D005, name: "UPNDOWN", kind: 7, y: 24.7, x: -77.1, east: -80, north: 30, feet: 1_200, climb: -64, level: -48),
    ]
    private struct Ship { let id: Int, name: String, type: Int, to: String, y: Double, x: Double, knots: Double, course: Double, level: Float }
    private static let ships: [Ship] = [
        .init(id: 200_000_001, name: "DEMO FERRY", type: 60, to: "NOWHERE", y: 26.05, x: -78.10, knots: 18.5, course: 340, level: -62),
        .init(id: 200_000_002, name: "SINE WAVE", type: 70, to: "THE OTHER SIDE", y: 25.75, x: -76.60, knots: 11.2, course: 65, level: -68),
        .init(id: 200_000_003, name: "NOT A SHIP", type: 80, to: "BACK AGAIN", y: 26.40, x: -76.20, knots: 12.8, course: 250, level: -74),
        .init(id: 200_000_004, name: "MADE UP", type: 36, to: "LUNCH", y: 24.60, x: -77.45, knots: 5.1, course: 120, level: -66),
    ]
    /// Everybody turns back after twenty minutes.
    private static let turn = 1_200.0
    private static func place(_ y: Double, _ x: Double, _ east: Double, _ north: Double, at t: Double) -> (Double, Double) {      // knots
        let k = t.truncatingRemainder(dividingBy: 2 * turn), s = (k < turn ? k : 2 * turn - k) / 3_600 / 60
        return (y + north * s, x + east * s / cos(y * .pi / 180))
    }

    private func noise(_ level: Float) -> Float { (.random(in: -1...1) + .random(in: -1...1)) * level }

    // MARK: Planes

    private var due: [(at: Double, plane: Int, what: Int)] = DemoTraffic.planes.indices.flatMap { p in (0..<4).map { (0.11 * Double(p) + 0.13 * Double($0), p, $0) } }
    private var isOdd = false

    func planes(at t: Double, samples n: Int, rate: Double) -> IQ {
        var x = IQ(re: [Float](repeating: 0, count: n), im: [Float](repeating: 0, count: n))
        for i in 0..<n { x.re[i] = noise(1e-4); x.im[i] = noise(1e-4) }
        for k in due.indices where due[k].at <= t {
            let p = Self.planes[due[k].plane], (y, z) = Self.place(p.y, p.x, Double(p.east), Double(p.north), at: t), back = t.truncatingRemainder(dividingBy: 2 * Self.turn) >= Self.turn ? -1 : 1
            let message: [UInt8]
            switch due[k].what {
            case 0: message = ModeS.position(p.id, y, z, feet: p.feet, isOdd: false)
            case 1: message = ModeS.position(p.id, y, z, feet: p.feet, isOdd: true)
            case 2: message = ModeS.motion(p.id, east: p.east * back, north: p.north * back, climb: p.climb)
            default: message = ModeS.name(p.id, p.name, kind: p.kind)
            }
            due[k].at = t + (due[k].what == 3 ? 4 : 1) + .random(in: -0.1...0.1)
            let a = Double(pow(10, p.level / 20)), begin = Double.random(in: 0..<Double(n) - 125 * rate / 1e6), phase = Double.random(in: 0...6.28), spin = Double.random(in: -0.1...0.1)
            for pulse in ModeS.pulses(message) {
                let from = begin + pulse.lowerBound * rate / 1e6, to = begin + pulse.upperBound * rate / 1e6
                for i in Int(from)...Int(to) {
                    let share = min(Double(i + 1), to) - max(Double(i), from)
                    if share > 0 { x.re[i] += Float(a * share * cos(phase + spin * Double(i))); x.im[i] += Float(a * share * sin(phase + spin * Double(i))) }
                }
            }
        }
        return x
    }

    /// Where the planes were on a day before the demo began, `start`, for the replay: as if the receiver had taken planes
    /// from 7:00 to 8:30, 12:00 to 12:45 and 18:00 to 21:00 in universal time, and in the 50 minutes before the demo. The
    /// live demo goes on from where they are then.
    static func history(day: Int, before start: Date) -> [PlaneLog.Fix] {
        let begin = PlaneLog.start(ofDay: day), end = min(begin.addingTimeInterval(86_400), start)
        let times = [(7.0, 8.5), (12, 12.75), (18, 21)].map { (begin.addingTimeInterval($0.0 * 3_600), begin.addingTimeInterval($0.1 * 3_600)) } + [(start.addingTimeInterval(-3_000), start)]
        var out: [PlaneLog.Fix] = []
        for (from, to) in times {
            var t = max(from, begin)
            while t < min(to, end) {
                let since = t.timeIntervalSince(start), k = (since.truncatingRemainder(dividingBy: 2 * turn) + 2 * turn).truncatingRemainder(dividingBy: 2 * turn), back = k >= turn ? -1.0 : 1
                for p in planes {
                    let (y, x) = place(p.y, p.x, Double(p.east), Double(p.north), at: k)
                    let course = atan2(Double(p.east) * back, Double(p.north) * back) * 180 / .pi
                    out.append(.init(time: t, id: UInt32(p.id), latitude: y, longitude: x, height: Double(p.feet) * 0.3048, speed: hypot(Double(p.east), Double(p.north)) * 1.852,
                                     course: (course + 360).truncatingRemainder(dividingBy: 360), climb: Double(p.climb) * 0.3048 / 60, snr: 80 + p.level, name: p.name, type: ModeS.kinds[p.kind]))
                }
                t.addTimeInterval(PlaneLog.calm)
            }
        }
        return out
    }

    // MARK: Ships

    private var calls: [(at: Double, ship: Int, details: Bool)] = DemoTraffic.ships.indices.flatMap { [(0.5 + 0.9 * Double($0), $0, false), (0.9 + 0.9 * Double($0), $0, true)] } + [(2.2, -1, false)]
    private var sending: [(wave: [Double], done: Int, hz: Double, level: Double, phase: Double)] = []

    func addShips(_ x: inout IQ, at t: Double, centre: Double) {
        for k in calls.indices where calls[k].at <= t {
            // Whoever wants to send waits for a free channel, as real ships do.
            guard let channel = AIS.channels.shuffled().first(where: { c in !sending.contains { $0.hz == c } }) else { break }
            let c = calls[k]
            calls[k].at = t + (c.details ? 20 : c.ship < 0 ? 30 : 5)
            let message: [UInt8], level: Float
            if c.ship < 0 { message = AIS.mark(992_000_001, name: "DEMO BUOY", 25.35, -77.20); level = -70 } else {
                let s = Self.ships[c.ship], way = s.course * .pi / 180, (y, z) = Self.place(s.y, s.x, s.knots * sin(way), s.knots * cos(way), at: t)
                let back = t.truncatingRemainder(dividingBy: 2 * Self.turn) >= Self.turn
                message = c.details ? AIS.details(s.id, name: s.name, type: s.type, destination: s.to) : AIS.position(s.id, y, z, knots: s.knots, course: (s.course + (back ? 180 : 0)).truncatingRemainder(dividingBy: 360))
                level = s.level
            }
            sending.append((AIS.sound(message, rate: Rate.radio), 0, channel, Double(pow(10, level / 20)), 0))
        }
        for k in sending.indices {
            let s = sending[k], n = min(x.count, s.wave.count - s.done)
            var phase = s.phase
            for i in 0..<n {
                phase += (s.wave[s.done + i] + s.hz - centre) / Rate.radio * 2 * .pi
                x.re[i] += Float(s.level * cos(phase)); x.im[i] += Float(s.level * sin(phase))
            }
            sending[k].phase = phase.truncatingRemainder(dividingBy: 2 * .pi); sending[k].done += n
        }
        sending.removeAll { $0.done >= $0.wave.count }
    }
}
