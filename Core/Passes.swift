import Foundation

/// Where a satellite was at one moment and how it moves, as CelesTrak publishes it every day from American radar.
struct Orbit: Decodable {
    let title: String, epoch: String
    /// Its number in the American catalogue of everything that flies up there.
    var number: Int?
    /// Turns a day, and half of how that changes from day to day. Angles are in degrees.
    let turns: Double, change: Double, eccentricity: Double, tilt: Double, node: Double, perigee: Double, anomaly: Double
    enum CodingKeys: String, CodingKey {
        case title = "OBJECT_NAME", number = "NORAD_CAT_ID", epoch = "EPOCH", turns = "MEAN_MOTION", change = "MEAN_MOTION_DOT", eccentricity = "ECCENTRICITY"
        case tilt = "INCLINATION", node = "RA_OF_ASC_NODE", perigee = "ARG_OF_PERICENTER", anomaly = "MEAN_ANOMALY"
    }

    var name: String { title.replacingOccurrences(of: "METEOR-M2 ", with: "Meteor-M N2-") }
    /// Always in UTC, with six digits after the second. Looking for passes asks for it many thousand times, so each is read once.
    var measured: Date {
        Self.lock.withLock {
            if let d = Self.dates[epoch] { return d }
            let parts = epoch.split(separator: "."), whole = parts.first.flatMap { try? Date($0 + "Z", strategy: .iso8601) }
            let d = whole?.addingTimeInterval(parts.count > 1 ? Double("0." + parts[1]) ?? 0 : 0) ?? .distantPast
            if Self.dates.count > 2_000 { Self.dates = [:] }
            Self.dates[epoch] = d
            return d
        }
    }
    private static let lock = NSLock()
    private static var dates: [String: Date] = [:]

    /// The ones that send pictures. N2-2 fell silent in 2019. The list also has pieces that came off.
    static func weatherSatellites(_ data: Data) -> [Orbit] { all(data).filter { $0.title.wholeMatch(of: /METEOR-M2 [3-9]/) != nil } }
    static func all(_ data: Data) -> [Orbit] { ((try? JSONDecoder().decode([Orbit].self, from: data)) ?? []).filter(\.isSound) }
    /// Whatever comes over the network may be wrong. These fly 300 to 1,500 km up, nearly in a circle.
    private var isSound: Bool {
        measured > Date(timeIntervalSince1970: 1_700_000_000) && measured < Date().addingTimeInterval(30 * 86_400) && (12.4...16).contains(turns) && (0..<0.05).contains(eccentricity)
            && abs(change) < 0.01 && [tilt, node, perigee, anomaly].allSatisfy { (0...360).contains($0) }
    }
    static let addresses = ["NAME=METEOR-M2", "GROUP=amateur"].map { URL(string: "https://celestrak.org/NORAD/elements/gp.php?\($0)&FORMAT=JSON")! }
    /// From 13 December 2026, for a Mac that has never been online. They get less exact by the month.
    static let builtIn = allBuiltIn.filter { $0.title.hasPrefix("METEOR") }
    static let allBuiltIn = all(Data("""
        [{"OBJECT_NAME":"METEOR-M2 3","NORAD_CAT_ID":57166,"EPOCH":"2026-12-13T23:15:36.886752","MEAN_MOTION":14.24058496,"ECCENTRICITY":0.0004174,"INCLINATION":98.5853,"RA_OF_ASC_NODE":39.0404,"ARG_OF_PERICENTER":23.3788,"MEAN_ANOMALY":336.758,"MEAN_MOTION_DOT":-2.5e-7},
         {"OBJECT_NAME":"METEOR-M2 4","NORAD_CAT_ID":59051,"EPOCH":"2026-12-13T23:26:09.132576","MEAN_MOTION":14.22446115,"ECCENTRICITY":0.00074274,"INCLINATION":98.7288,"RA_OF_ASC_NODE":305.2398,"ARG_OF_PERICENTER":18.231,"MEAN_ANOMALY":341.9133,"MEAN_MOTION_DOT":5.0e-8},
         {"OBJECT_NAME":"ISS (ZARYA)","NORAD_CAT_ID":25544,"EPOCH":"2026-12-14T05:25:08.403744","MEAN_MOTION":15.49870566,"ECCENTRICITY":0.0007114,"INCLINATION":51.6312,"RA_OF_ASC_NODE":129.0423,"ARG_OF_PERICENTER":127.3664,"MEAN_ANOMALY":232.7974,"MEAN_MOTION_DOT":5.703e-5}]
        """.utf8))

    /// In kilometres from the middle of the Earth. Z points north, and X to where the sun stands at the beginning of spring.
    /// An ellipse that turns slowly because the Earth is thicker at the equator. What that leaves out is up to 10 km or so,
    /// which a satellite covers in one and a half seconds.
    func place(at time: Date) -> SIMD3<Double> {
        let rad = Double.pi / 180, mu = 398_600.4418, t = time.timeIntervalSince(measured), days = t / 86_400
        let n = turns * 2 * .pi / 86_400, a = cbrt(mu / n / n), e = eccentricity, i = tilt * rad
        let bulge = 1.5 * 1.08262668e-3 * pow(Globe.radius / (a * (1 - e * e)), 2) * n
        let m = anomaly * rad + n * t + change * days * days * 2 * .pi
        var u = m
        for _ in 0..<6 { u = m + e * sin(u) }
        let angle = 2 * atan2((1 + e).squareRoot() * sin(u / 2), (1 - e).squareRoot() * cos(u / 2)) + perigee * rad + bulge * (2 - 2.5 * sin(i) * sin(i)) * t
        let o = node * rad - bulge * cos(i) * t, r = a * (1 - e * cos(u))
        return r * SIMD3(cos(o) * cos(angle) - sin(o) * sin(angle) * cos(i), sin(o) * cos(angle) + cos(o) * sin(angle) * cos(i), sin(angle) * sin(i))
    }
}

/// A place on the ground.
struct Globe: Equatable {
    static let radius = 6_378.137
    var latitude: Double, longitude: Double
    /// What to call it, if it wasn't typed in.
    var name: String?

    init(latitude: Double, longitude: Double, name: String? = nil) { self.latitude = latitude; self.longitude = longitude; self.name = name }
    /// A locator such as JO62 or JO62QN, or degrees such as 52.5, 13.4.
    init?(_ typed: String) {
        let s = typed.trimmingCharacters(in: .whitespaces)
        if let a = Locator.area(s) { latitude = a.south + a.height / 2; longitude = a.west + a.width / 2; return }
        guard let m = s.wholeMatch(of: /(-?\d{1,2}(?:\.\d+)?)°?\s*[,;\s]\s*(-?\d{1,3}(?:\.\d+)?)°?/), let y = Double(m.1), let x = Double(m.2), abs(y) <= 90, abs(x) <= 180 else { return nil }
        latitude = y; longitude = x
    }
    /// Where the cities are that time zones are named after. macOS and most Linux systems have the list, for others it comes with the program.
    private static var zones: String? {
        [URL(fileURLWithPath: "/usr/share/zoneinfo/zone.tab"), BuiltIn.url("zone", "tab")].lazy.compactMap { $0.flatMap { try? String(contentsOf: $0, encoding: .utf8) } }.first
    }
    /// The city a time zone is named after.
    init?(zone: String, list: String? = Globe.zones) {
        guard let line = list?.split(whereSeparator: \.isNewline).map({ $0.split(separator: "\t") }).first(where: { $0.count > 2 && $0[2] == zone }),
              let m = line[1].wholeMatch(of: /([+-])(\d\d)(\d\d)(\d\d)?([+-])(\d{3})(\d\d)(\d\d)?/) else { return nil }
        func degrees(_ sign: Substring, _ d: Substring, _ m: Substring, _ s: Substring?) -> Double { (sign == "-" ? -1 : 1) * (Double(d)! + Double(m)! / 60 + (s.flatMap { Double($0) } ?? 0) / 3_600) }
        latitude = degrees(m.1, m.2, m.3, m.4); longitude = degrees(m.5, m.6, m.7, m.8)
        name = zone.split(separator: "/").last?.replacingOccurrences(of: "_", with: " ")
    }

    /// How far the Earth has turned below the stars, in radians.
    static func turned(_ time: Date) -> Double {
        (280.46061837 + 360.98564736629 * (time.timeIntervalSince1970 - 946_728_000) / 86_400).truncatingRemainder(dividingBy: 360) * .pi / 180
    }

    /// How many degrees above the horizon something is, in which direction, clockwise from north, and how many kilometres away.
    func look(at p: SIMD3<Double>, _ time: Date) -> (height: Double, direction: Double, distance: Double) {
        let rad = Double.pi / 180, y = latitude * rad, x = Self.turned(time) + longitude * rad
        // The Earth is a little flat.
        let flat = 6.69437999e-3, r = Self.radius / (1 - flat * sin(y) * sin(y)).squareRoot()
        let d = p - SIMD3(r * cos(y) * cos(x), r * cos(y) * sin(x), r * (1 - flat) * sin(y))
        let up = d.x * cos(y) * cos(x) + d.y * cos(y) * sin(x) + d.z * sin(y), east = d.y * cos(x) - d.x * sin(x), north = d.z * cos(y) - sin(y) * (d.x * cos(x) + d.y * sin(x))
        let way = atan2(east, north) / rad, distance = (d * d).sum().squareRoot()
        return (asin(up / distance) / rad, way < 0 ? way + 360 : way, distance)
    }
}

/// A town found by its name in Apple's maps, for what was typed.
struct FoundPlace: Codable, Equatable {
    /// What was typed, for which this was found.
    var typed: String
    var latitude: Double, longitude: Double
    /// What to call it, such as Genova, and where that is, such as Genova, Liguria, Italy.
    var name: String, about: String
    var globe: Globe { Globe(latitude: latitude, longitude: longitude, name: name) }
    func fits(_ typed: String) -> Bool { self.typed.caseInsensitiveCompare(typed.trimmingCharacters(in: .whitespaces)) == .orderedSame }

    /// Where distances count from: a locator or degrees as typed, else the town found for what was typed, else the
    /// city of the time zone.
    static func place(typed: String, found: FoundPlace?, zone: Globe?) -> Globe? {
        if let g = Globe(typed) { return g }
        if let found, found.fits(typed) { return found.globe }
        return zone
    }
}

/// One satellite's way across the sky.
struct Pass: Identifiable, Equatable {
    var satellite: String, rises: Date, sets: Date, top: Date
    /// Degrees above the horizon at the highest point.
    var height: Double
    var from: Double, over: Double, to: Double
    var id: String { "\(satellite) \(Int(top.timeIntervalSince1970 / 600))" }

    /// Lower down, houses, trees and hills are in the way.
    static let horizon = 5.0

    static func next(_ orbits: [Orbit], over place: Globe, after now: Date, hours: Double = 24, atLeast: Double = 15) -> [Pass] {
        orbits.flatMap { o -> [Pass] in
            var out: [Pass] = [], p: Pass?
            // One may have begun already. One that begins before the end is followed until it's over.
            var t = now.addingTimeInterval(-1_200)
            let end = now.addingTimeInterval(hours * 3_600)
            while t < end || p != nil && t < end.addingTimeInterval(3_600) {
                let l = place.look(at: o.place(at: t), t)
                if l.height >= horizon {
                    if p == nil { p = Pass(satellite: o.name, rises: t, sets: t, top: t, height: l.height, from: l.direction, over: l.direction, to: l.direction) }
                    if l.height > p!.height { p!.height = l.height; p!.top = t; p!.over = l.direction }
                    p!.sets = t; p!.to = l.direction
                } else if let done = p {
                    if done.sets > now, done.height >= atLeast { out.append(done) }
                    p = nil
                }
                t += 10
            }
            return out
        }.sorted { $0.rises < $1.rises }
    }

    /// Near the top of the sky the direction changes within seconds and means nothing.
    var peak: String { "\(Int(height.rounded()))° high" + (height >= 80 ? ", almost overhead" : " in the \(Compass.name(over))") }
}
