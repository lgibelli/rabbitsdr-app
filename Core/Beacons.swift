import Accelerate
import Foundation

/// A transmitter that stays where it is, so it can go on the map.
struct Beacon: Identifiable, Equatable {
    enum Kind: String { case time = "Time signal", project = "International beacon", aircraft = "Aircraft beacon", ham = "Ham radio beacon" }
    var id: String
    var kind: Kind
    var place: String
    var latitude: Double, longitude: Double
    /// Nil while it hasn't been received.
    var heard: Date?
    var hz: Double?
    var snr: Float?
}

/// Where aircraft beacons are, from OurAirports. A beacon sends two or three letters only, but together with its
/// frequency they nearly always belong to just one beacon in the world.
final class AircraftBeacons {
    struct Entry: Equatable { var ident: String, type: String, hz: Double, latitude: Double, longitude: Double, country: String, name: String }
    private let entries: [String: [Entry]]

    init(_ text: String) {
        var all: [String: [Entry]] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 7, let khz = Double(f[2]), let lat = Double(f[3]), let lon = Double(f[4]) else { continue }
            all[f[0], default: []].append(Entry(ident: f[0], type: f[1], hz: khz * 1_000, latitude: lat, longitude: lon, country: f[5], name: f[6]))
        }
        entries = all
    }
    static let shared = AircraftBeacons((Bundle.main.url(forResource: "navaids", withExtension: "tsv") ?? Bundle(for: AircraftBeacons.self).url(forResource: "navaids", withExtension: "tsv"))
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
    var count: Int { entries.values.reduce(0) { $0 + $1.count } }

    /// All that fit. Several are possible, though rare.
    func find(_ ident: String, hz: Double) -> [Entry] { (entries[ident] ?? []).filter { abs($0.hz - hz) < (hz > 1e8 ? 13_000 : 1_200) } }
}

enum Beacons {
    static let times: [(beacon: Beacon, hz: [Double])] = [
        (Beacon(id: "DCF77", kind: .time, place: "Mainflingen near Frankfurt, Germany", latitude: 50.016, longitude: 9.011), [77_500]),
        (Beacon(id: "MSF", kind: .time, place: "Anthorn, England", latitude: 54.911, longitude: -3.280), [60_000]),
        (Beacon(id: "RWM", kind: .time, place: "Moscow, Russia", latitude: 55.733, longitude: 38.2), [4_996_000, 9_996_000, 14_996_000]),
    ]

    /// Everything with a known place: what was received, and the well-known ones that weren't.
    /// `project` holds when each of the international beacons was heard.
    static func places(_ signals: [Signal], project: [String: BeaconProject.Heard], list: AircraftBeacons = .shared) -> [Beacon] {
        var out: [Beacon] = []
        for (b, hz) in times {
            var b = b
            // 5 to 15 MHz are far apart enough that being there is proof; on very long waves only what was read counts.
            if let s = signals.filter({ s in hz.contains { abs($0 - s.hz) < 300 } && !s.bare && s.mode == .cw && (s.hz > 100_000 || s.station != nil || s.text != nil) }).max(by: { $0.lastSeen < $1.lastSeen }) {
                b.heard = s.lastSeen; b.hz = s.hz; b.snr = s.snr
            }
            out.append(b)
        }
        for s in BeaconProject.stations {
            let h = project[s.call]
            guard let at = s.place else { continue }
            out.append(Beacon(id: s.call, kind: .project, place: s.country, latitude: at.latitude, longitude: at.longitude, heard: h?.at, hz: h?.hz, snr: h?.snr))
        }
        let named = signals.filter { $0.category == .beacon && $0.mode == .am && $0.station != nil }.map { ($0, list.find($0.station!, hz: $0.hz)) }
        // Of several that fit, the one closest to the others is right: nobody hears aircraft beacons from afar.
        let sure = named.compactMap { $0.1.count == 1 ? $0.1[0] : nil }
        for (s, fits) in named {
            guard let e = fits.count == 1 ? fits[0] : sure.isEmpty ? nil : fits.min(by: { a, b in distance(a, sure) < distance(b, sure) }) else { continue }
            out.append(Beacon(id: e.ident, kind: .aircraft, place: "\(e.name), \(Locale.current.localizedString(forRegionCode: e.country) ?? e.country)", latitude: e.latitude, longitude: e.longitude, heard: s.lastSeen, hz: s.hz, snr: s.snr))
        }
        // Ham beacons send their call and their locator in Morse code.
        for s in signals where s.mode == .cw && BandPlan.band(at: s.hz)?.category != .digital {
            guard let text = s.text, let (call, square) = announced(text), let a = Locator.area(square), !out.contains(where: { $0.id == call }) else { continue }
            out.append(Beacon(id: call, kind: .ham, place: "Locator \(square)", latitude: a.south + a.height / 2, longitude: a.west + a.width / 2, heard: s.lastSeen, hz: s.hz, snr: s.snr))
        }
        var seen: Set<String> = []
        return out.filter { seen.insert($0.id).inserted }
    }
    private static func distance(_ e: AircraftBeacons.Entry, _ all: [AircraftBeacons.Entry]) -> Double {
        let d = all.map { hypot(e.latitude - $0.latitude, (e.longitude - $0.longitude) * cos(e.latitude * .pi / 180)) }.sorted()
        return d[d.count / 2]
    }

    /// A call that ends in /B, as beacons use, and the locator sent with it.
    static func announced(_ text: String) -> (call: String, square: String)? {
        let w = text.uppercased().split(separator: " ").map(String.init)
        guard let call = w.first(where: { $0.range(of: "^[A-Z0-9]{1,3}[0-9][A-Z0-9]{0,3}[A-Z]/B$", options: .regularExpression) != nil }),
              let square = w.first(where: { $0.range(of: "^[A-R]{2}[0-9]{2}([A-X]{2})?$", options: .regularExpression) != nil }) else { return nil }
        return (call, square)
    }
}

/// Eighteen beacons around the world that share five frequencies. Each has ten seconds, then it's the next one's turn,
/// and three minutes later the first one's again. So the time alone says who is sending, and one look shows how far short waves reach.
enum BeaconProject {
    struct Station { var call: String, locator: String, country: String
        var place: (latitude: Double, longitude: Double)? { Locator.area(locator).map { ($0.south + $0.height / 2, $0.west + $0.width / 2) } }
    }
    struct Heard: Codable, Equatable { var at: Date, hz: Double, snr: Float }

    /// In the order in which they send.
    static let stations: [Station] = [
        .init(call: "4U1UN", locator: "FN30as", country: "United Nations, New York"), .init(call: "VE8AT", locator: "CP38gh", country: "Northern Canada"),
        .init(call: "W6WX", locator: "CM97bd", country: "California"), .init(call: "KH6RS", locator: "BL10ts", country: "Hawaii"),
        .init(call: "ZL6B", locator: "RE78tw", country: "New Zealand"), .init(call: "VK6RBP", locator: "OF87av", country: "Western Australia"),
        .init(call: "JA2IGY", locator: "PM84jk", country: "Japan"), .init(call: "RR9O", locator: "NO14kx", country: "Siberia"),
        .init(call: "VR2B", locator: "OL72bg", country: "Hong Kong"), .init(call: "4S7B", locator: "MJ96wv", country: "Sri Lanka"),
        .init(call: "ZS6DN", locator: "KG33xi", country: "South Africa"), .init(call: "5Z4B", locator: "KI88kv", country: "Kenya"),
        .init(call: "4X6TU", locator: "KM72jb", country: "Israel"), .init(call: "OH2B", locator: "KP20eh", country: "Finland"),
        .init(call: "CS3B", locator: "IM12jt", country: "Madeira"), .init(call: "LU4AA", locator: "GF05tj", country: "Argentina"),
        .init(call: "OA4B", locator: "FH17mw", country: "Peru"), .init(call: "YV5B", locator: "FK60nd", country: "Venezuela"),
    ]
    static let bands: [Double] = [14.1e6, 18.11e6, 21.15e6, 24.93e6, 28.2e6]
    static let slot = 10.0

    /// Who sends in the ten seconds around this moment.
    static func turn(at time: Date, hz: Double) -> Int? {
        guard let band = bands.firstIndex(where: { abs($0 - hz) < 500 }) else { return nil }
        let n = Int((time.timeIntervalSince1970 / slot).rounded(.down)) % stations.count      // a day holds 480 whole rounds
        return (n - band + stations.count) % stations.count
    }

    private static let code = Dictionary(Morse.alphabet.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
    /// Key down or up, every 10 ms, for a call at 22 words per minute.
    static func keying(_ call: String) -> [Float] {
        let dot = 1.2 / 22
        var edges: [(Double, Float)] = [], t = 0.0
        for c in call {
            for s in code[c] ?? "" { let l = s == "-" ? 3 * dot : dot; edges.append((t + l, 1)); edges.append((t + l + dot, 0)); t += l + dot }
            t += 2 * dot; edges[edges.count - 1].0 = t
        }
        var out: [Float] = [], k = 0
        for i in 0..<Int(t / 0.01) { let now = (Double(i) + 0.5) * 0.01; while k < edges.count - 1, edges[k].0 <= now { k += 1 }; out.append(edges[k].1) }
        return out
    }
    /// What a filter 50 ms long makes of them.
    private static let shapes: [[Float]] = stations.map { s in
        let k = keying(s.call)
        return k.indices.map { i in let r = max(0, i - 2)...min(k.count - 1, i + 2); return k[r].reduce(0, +) / 5 }
    }

    /// How surely the sound holds the call of station `who`, and not another. `z` is the signal at 400 samples a second,
    /// beginning `lead` seconds before the turn. Nil if it isn't there.
    static func find(_ who: Int, in z: IQ, lead: Double = 0.3) -> (likeness: Float, snr: Float)? {
        let rate = 400.0, hop = 4, wide = 20, count = (z.count - wide) / hop
        guard count > 700 else { return nil }
        var best = [(r: Float, snr: Float)](repeating: (0, 0), count: stations.count)
        for shift in stride(from: -100.0, through: 100, by: 10) {
            let m = Mixer(shift: -shift, rate: rate)(z)
            var a = [Float](repeating: 0, count: count)
            for i in 0..<count { let r = i * hop..<(i * hop + wide); a[i] = hypot(vDSP.sum(m.re[r]), vDSP.sum(m.im[r])) / Float(wide) }
            // Lightning must not outweigh everything else.
            let top = a.sorted()[count * 97 / 100]
            vDSP.clip(a, to: 0...max(top, 1e-12), result: &a)
            for (k, shape) in shapes.enumerated() {
                let n = shape.count, mean = vDSP.mean(shape), s = vDSP.add(-mean, shape), size = sqrt(vDSP.sumOfSquares(s))
                for lag in 0..<min(count - n, Int((lead + 1.2) / 0.01)) {
                    let part = a[lag..<(lag + n)], level = vDSP.mean(part), spread = sqrt(max(vDSP.sumOfSquares(part) - Float(n) * level * level, 1e-24))
                    let r = vDSP.dot(part, s) / (spread * size)
                    if r > best[k].r { best[k].r = r; if k == who { best[k].snr = strength(part, shape) } }
                }
            }
        }
        let others = best.indices.filter { $0 != who }.map { best[$0].r }.max()!
        guard best[who].r > 0.55, best[who].r > others + 0.08 else { return nil }
        return (best[who].r, best[who].snr)
    }
    /// Power with the key down against power with the key up, in dB.
    private static func strength(_ a: ArraySlice<Float>, _ shape: [Float]) -> Float {
        var on: Float = 0, off: Float = 0, n: Float = 0, m: Float = 0
        for (x, s) in zip(a, shape) { if s > 0.9 { on += x * x; n += 1 } else if s < 0.1 { off += x * x; m += 1 } }
        return dB(on / max(n, 1)) - dB(off / max(m, 1) + 1e-20)
    }
}

/// Listens on one of the five frequencies and reports whose call it recognises.
final class BeaconTurns: Decoder {
    private let hz: Double, emit: (Decoded) -> Void
    private let mix: Mixer, re = FIR(lowpass(cutoff: 170, rate: Rate.audio, taps: 961), by: 120), im = FIR(lowpass(cutoff: 170, rate: Rate.audio, taps: 961), by: 120)
    private var z = IQ(), began: Date?

    init(hz: Double, emit: @escaping (Decoded) -> Void) { self.hz = hz; self.emit = emit; mix = Mixer(shift: -700, rate: Rate.audio) }

    private static let lead = 0.3
    func process(_ d: Demodulator, at time: Date) {
        let m = mix(IQ(re: d.plain, im: [Float](repeating: 0, count: d.plain.count)))
        z.re += re(m.re); z.im += im(m.im)
        if began == nil { began = time; z = IQ(); return }
        // A turn and a little more is complete.
        let first = began!.timeIntervalSince1970, turn = ((first + Self.lead) / BeaconProject.slot).rounded(.up) * BeaconProject.slot
        guard first + Double(z.count) / 400 > turn + 9.5 else { return }
        let from = Int((turn - Self.lead - first) * 400), part = IQ(re: Array(z.re[from...]), im: Array(z.im[from...]))
        let start = Date(timeIntervalSince1970: turn)
        if let who = BeaconProject.turn(at: start.addingTimeInterval(1), hz: hz), let f = BeaconProject.find(who, in: part, lead: Self.lead) {
            emit(.beacon(BeaconProject.stations[who].call, BeaconProject.Heard(at: start, hz: hz, snr: f.snr)))
        }
        z = IQ(); began = nil
    }
}
