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
    /// What was read, where that is more than the name.
    var text: String?
    /// How many of an international beacon's four dashes got through.
    var dashes: Int?

    /// How long ago it was received. The app comes back to the rarest ones about once an hour, so two hours mean that it gets through now.
    enum Age: Equatable { case now, today, before }
    func age(at time: Date = Date()) -> Age? { heard.map { let s = time.timeIntervalSince($0); return s < 2 * 3_600 ? .now : s < 86_400 ? .today : .before } }

    /// Where to read more about it. These sites open in the browser, and only when somebody asks for them.
    var links: [(name: String, url: URL)] {
        guard kind == .aircraft, let ident = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return [] }
        return [("OurAirports", "https://ourairports.com/navaids/\(ident)/"), ("Aeronautical chart", String(format: "https://skyvector.com/?ll=%.4f,%.4f&chart=301&zoom=2", latitude, longitude)),
                ("Planes there now", String(format: "https://www.flightradar24.com/%.2f,%.2f/9", latitude, longitude))].compactMap { n, u in URL(string: u).map { (n, $0) } }
    }

    var mode: Mode { kind == .aircraft ? .am : .cw }
    /// Where to look for it: where it was received, or where it is known to be.
    func place(covered: (Double) -> Bool) -> Double? {
        hz ?? (kind == .time ? Beacons.times.first { $0.beacon.id == id }?.hz : kind == .project ? BandPlan.landmarks.filter(\.isProject).map(\.hz) : nil)?.first(where: covered)
    }

    var message: String {
        switch kind {
        case .aircraft: (hz ?? 0) > 1e8 ? "It sends its name, \(id), in Morse code, and two waves that show in which direction from it you are." : "It sends only its name, \(id), in Morse code, again and again."
        case .project: "It sends its call in Morse code, then four dashes, each with a tenth of the power of the one before."
        case .ham: "It sends in Morse code: \(text ?? id)"
        case .time: id == "DCF77" ? "It sends the date and time, one bit a second." : id == "MSF" ? "It sends the date and time in short gaps, which the app doesn’t read." : "It sends no time of day. It ticks once a second, and sends its call in Morse code twice an hour."
        }
    }
}

/// What a VOR says about where you are, as a line on the map. A VOR tells only in which direction from it you are, so you are
/// somewhere on a line that begins at the beacon. Where its place is known, the line starts there and goes through you. Where
/// it isn't, the line starts at you and points the way to the beacon, which is somewhere along it.
struct BeaconLine: Equatable {
    var name: String
    var points: [Globe]
    /// The beacon's place is known, so the line starts there.
    var isAnchored: Bool
    /// The direction the line takes, from true north.
    var heading: Double
    /// How many degrees magnetic north lies east of true north, where the line begins.
    var declination: Double

    /// On the ground, hills and the curve of the Earth hide a beacon after some tens of kilometres. The line ends here.
    static let reach = 100.0

    /// `radial` is what the beacon says: the direction from it to the receiver, from magnetic north.
    static func of(_ name: String, radial: Double, beacon: Globe?, you: Globe?, at date: Date = Date()) -> BeaconLine? {
        func line(from start: Globe, _ degrees: Double, _ km: Double, anchored: Bool, _ d: Double) -> BeaconLine {
            let heading = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
            return BeaconLine(name: name, points: (0...40).map { start.going(heading, km: km * Double($0) / 40) }, isAnchored: anchored, heading: heading, declination: d)
        }
        if let beacon {
            let d = Magnetic.declination(latitude: beacon.latitude, longitude: beacon.longitude, at: date)
            let far = you.map { Craft.distance((beacon.latitude, beacon.longitude), ($0.latitude, $0.longitude)) * 1.3 + 20 } ?? reach
            return line(from: beacon, radial + d, far, anchored: true, d)
        }
        guard let you else { return nil }
        let d = Magnetic.declination(latitude: you.latitude, longitude: you.longitude, at: date)
        return line(from: you, radial + 180 + d, reach, anchored: false, d)
    }
}

/// Where aircraft beacons are, from OurAirports. A beacon sends two or three letters only, but together with its
/// frequency they nearly always belong to just one beacon in the world.
final class AircraftBeacons {
    struct Entry: Equatable { var ident: String, type: String, hz: Double, latitude: Double, longitude: Double, country: String, name: String }
    private let entries: [String: [Entry]]

    init(_ text: String) {
        var all: [String: [Entry]] = [:]
        for line in text.split(whereSeparator: \.isNewline) {      // Windows ends its lines in another way
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            // "nan" is a number to Swift, but nowhere on the map.
            guard f.count == 7, let khz = Double(f[2]), let lat = Double(f[3]), let lon = Double(f[4]), (1...1_000_000).contains(khz), abs(lat) <= 90, abs(lon) <= 180 else { continue }
            all[f[0], default: []].append(Entry(ident: f[0], type: f[1], hz: khz * 1_000, latitude: lat, longitude: lon, country: f[5], name: f[6]))
        }
        entries = all
    }
    /// A newer list counts from the next start of the app on.
    static let shared = AircraftBeacons(FreshList.beacons.data.map { String(decoding: $0, as: UTF8.self) } ?? "")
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
            out.append(Beacon(id: s.call, kind: .project, place: s.country, latitude: at.latitude, longitude: at.longitude, heard: h?.at, hz: h?.hz, snr: h?.snr, dashes: h?.dashes))
        }
        let named = signals.filter { $0.category == .beacon && $0.mode == .am && $0.station != nil }.map { ($0, list.find($0.station!, hz: $0.hz)) }
        // Of several that fit, the one closest to the others is right: nobody hears aircraft beacons from afar.
        let sure = named.compactMap { $0.1.count == 1 ? $0.1[0] : nil }
        for (s, fits) in named {
            guard let e = fits.count == 1 ? fits[0] : sure.isEmpty ? nil : fits.min(by: { a, b in distance(a, sure) < distance(b, sure) }) else { continue }
            out.append(Beacon(id: e.ident, kind: .aircraft, place: "\(e.name), \(Locale.english.localizedString(forRegionCode: e.country) ?? e.country)", latitude: e.latitude, longitude: e.longitude, heard: s.lastSeen, hz: s.hz, snr: s.snr))
        }
        // Ham beacons send their call and their locator in Morse code.
        for s in signals where s.mode == .cw && BandPlan.band(at: s.hz)?.category != .digital {
            guard let text = s.text, let (call, square) = announced(text), let a = Locator.area(square), !out.contains(where: { $0.id == call }) else { continue }
            out.append(Beacon(id: call, kind: .ham, place: "Locator \(square)", latitude: a.south + a.height / 2, longitude: a.west + a.width / 2, heard: s.lastSeen, hz: s.hz, snr: s.snr, text: text))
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

/// The simple beacons for aircraft on medium wave, all of which fit into one look.
enum MediumWaveBeacons {
    static let band = 283_500.0...526_500.0
    /// So that the band lies to one side of the middle, where receivers have a blemish.
    static let centre = 560_000.0
    static let bins = 131_072

    /// Carriers with the same tone above and below them: that is how these beacons send their names. Medium wave is full
    /// of carriers from power supplies, but those don't have it.
    static func candidates(_ power: [Float], centre: Double = centre) -> [(hz: Double, snr: Float)] {
        let width = Rate.radio / Double(power.count)
        func bin(_ hz: Double) -> Int { Int(((hz - centre) / width).rounded()) + power.count / 2 }
        func peak(_ hz: Double, _ near: Double) -> (bin: Int, value: Float)? {
            let r = bin(hz - near)...bin(hz + near)
            guard r.lowerBound >= 0, r.upperBound < power.count, let b = r.max(by: { power[$0] < power[$1] }) else { return nil }
            return (b, power[b])
        }
        func quiet(_ hz: Double) -> Float {
            let v = ((bin(hz - 250)...bin(hz - 60)).map { power[$0] } + (bin(hz + 60)...bin(hz + 250)).map { power[$0] }).sorted()
            return max(v[v.count / 2], 1e-30)
        }
        var out: [(hz: Double, snr: Float)] = []
        for f in stride(from: band.lowerBound, through: band.upperBound, by: 500) {
            guard let c = peak(f, 90) else { continue }
            let carrier = (Double(c.bin - power.count / 2)) * width + centre
            for tone in [1_020.0, 400] {
                guard let low = peak(carrier - tone, 30), let high = peak(carrier + tone, 30) else { continue }
                let a = low.value / quiet(carrier - tone), b = high.value / quiet(carrier + tone)
                // The carrier is stronger than its tones, and these are alike.
                guard min(a, b) > 3, c.value > max(low.value, high.value), max(low.value, high.value) < 6 * min(low.value, high.value), abs((c.bin - low.bin) - (high.bin - c.bin)) <= 2 else { continue }
                out.append((f, dB(min(a, b)))); break
            }
        }
        // One carrier between two steps counts once.
        return out.filter { x in !out.contains { $0.hz != x.hz && abs($0.hz - x.hz) < 600 && ($0.snr, $0.hz) > (x.snr, x.hz) } }.sorted { $0.snr > $1.snr }
    }
}

/// Eighteen beacons around the world that share five frequencies. Each has ten seconds, then it's the next one's turn,
/// and three minutes later the first one's again. So the time alone says who is sending, and one look shows how far short waves reach.
enum BeaconProject {
    struct Station { var call: String, locator: String, country: String
        var place: (latitude: Double, longitude: Double)? { Locator.area(locator).map { ($0.south + $0.height / 2, $0.west + $0.width / 2) } }
    }
    /// `dashes` says how many of the four got through: 100, 10, 1 and 0.1 watts.
    struct Heard: Codable, Equatable { var at: Date, hz: Double, snr: Float, dashes: Int? = nil }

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
    static func find(_ who: Int, in z: IQ, lead: Double = 0.3) -> (likeness: Float, snr: Float, dashes: Int)? {
        let rate = 400.0, hop = 4, wide = 20, count = (z.count - wide) / hop
        guard count > 700 else { return nil }
        var best = [(r: Float, snr: Float)](repeating: (0, 0), count: stations.count), place = (shift: 0.0, end: 0.0)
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
                    if r > best[k].r { best[k].r = r; if k == who { best[k].snr = strength(part, shape); place = (shift, Double(lag) * 0.01) } }
                }
            }
        }
        let others = best.indices.filter { $0 != who }.map { best[$0].r }.max()!
        guard best[who].r > 0.55, best[who].r > others + 0.08 else { return nil }
        return (best[who].r, best[who].snr, dashes(after: place.end, of: who, near: -place.shift, in: z))
    }

    /// How many of the four dashes after the call are there. The call says how the tone lies; a dash of a second is
    /// long enough to find it again deep in the noise.
    private static func dashes(after begin: Double, of who: Int, near shift: Double, in z: IQ) -> Int {
        let rate = 400.0, keys = keying(stations[who].call), last = (keys.lastIndex { $0 > 0 } ?? 0) + 1, end = begin + Double(last) * 0.01
        /// Power of the tone at `hz` from `t` on, as if it had been there all the time.
        func power(_ hz: Double, _ t: Double, _ length: Double, _ key: (Int) -> Bool = { _ in true }) -> Float {
            let first = Int(t * rate), n = Int(length * rate)
            guard first >= 0, first + n <= z.count else { return 0 }
            var re = 0.0, im = 0.0, used = 0.0
            for i in 0..<n where key(i) {
                let a = -2 * .pi * hz * Double(first + i) / rate, c = cos(a), s = sin(a), x = Double(z.re[first + i]), y = Double(z.im[first + i])
                re += x * c - y * s; im += x * s + y * c; used += 1
            }
            return used == 0 ? 0 : Float((re * re + im * im) / (used * used))
        }
        // The call was looked for in steps of 10 Hz. All of its dots and dashes together show the tone to a fraction of a hertz.
        let tone = stride(from: shift - 8, through: shift + 8, by: 0.2).max { a, b in
            power(a, begin, Double(last) * 0.01) { keys[min(last - 1, $0 / 4)] > 0 } < power(b, begin, Double(last) * 0.01) { keys[min(last - 1, $0 / 4)] > 0 }
        }!
        // Each dash lasts a second. How long the pauses are isn't written down anywhere, so the best fit counts.
        var fit = (value: Float(-1), from: 0.0, every: 1.0)
        for from in stride(from: end + 0.05, through: end + 0.8, by: 0.05) {
            for every in stride(from: 1.0, through: 1.4, by: 0.05) {
                let v = sqrt(power(tone, from, 1)) + sqrt(power(tone, from + every, 1) / 10)
                if v > fit.value { fit = (v, from, every) }
            }
        }
        var heard = 0, before = Float.infinity
        for k in 0..<4 {
            let t = fit.from + Double(k) * fit.every + 0.1
            let here = power(tone, t, 0.8)
            let beside = [-31, -24, -17, 17, 24, 31].map { power(tone + $0, t, 0.8) }.reduce(0, +) / 6
            // Ten decibels less each time. What stays as strong is something else.
            guard here > beside * 16, here < before / 2 else { break }
            heard = k + 1; before = here
        }
        return heard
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
            emit(.beacon(BeaconProject.stations[who].call, BeaconProject.Heard(at: start, hz: hz, snr: f.snr, dashes: f.dashes)))
        }
        z = IQ(); began = nil
    }
}
