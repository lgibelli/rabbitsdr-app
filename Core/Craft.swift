import Foundation

/// Something that says by radio where it is: an aircraft or a ship.
struct Craft: Identifiable, Equatable {
    enum Kind: String { case plane, ship, mark }
    /// What to listen for. It takes the receiver as long as it goes on.
    enum Traffic: String, CaseIterable, Identifiable { case planes = "Planes", ships = "Ships"; var id: String { rawValue } }
    /// Planes have a number of six hexadecimal digits, ships one of nine decimal ones. Both stay the same.
    let id: String
    var kind: Kind
    var name: String?, type: String?
    var latitude: Double?, longitude: Double?
    /// Metres above the sea, kilometres an hour, degrees clockwise from north, and metres a second upwards.
    var height: Double?, speed: Double?, course: Double?, climb: Double?
    var isOnGround = false
    /// What only ships say: their call sign, where they are going, and whether they are at anchor, for example.
    var call: String?, destination: String?, doing: String?
    var snr: Float = 0, lastSeen = Date(), placed: Date?, messages = 0
    /// When it last said that it doesn't know where it is.
    var lost: Date?
    /// Positions of a plane that couldn't be read, because the second message they need didn't come through in time.
    var unread = 0
    var isLost: Bool { lost.map { l in placed.map { l > $0 } ?? true } ?? false }
    /// Where it has been, oldest first.
    var track: [Spot] = []
    struct Spot: Equatable { let latitude: Double, longitude: Double, time: Date }
    /// How far it is from here over the ground, in kilometres, and in which direction to look, clockwise from north.
    private(set) var away: Away?
    struct Away: Equatable { let distance: Double, direction: Double }

    mutating func measure(from here: Globe?) {
        guard let here, let y = latitude, let x = longitude else { away = nil; return }
        away = here.away(y, x)
    }

    mutating func move(to y: Double, _ x: Double, at time: Date) {
        latitude = y; longitude = x; placed = time
        if let l = track.last, time.timeIntervalSince(l.time) < 4 || l.latitude == y && l.longitude == x { return }
        track.append(Spot(latitude: y, longitude: x, time: time))
        if track.count > 400 { track.removeFirst(100) }
    }
    /// Each turn of the receiver begins without knowing anybody, so what was learned before is kept until it's said again.
    static func merging(_ new: [Craft], into old: [Craft]) -> [Craft] {
        var out = old
        for n in new {
            guard let i = out.firstIndex(where: { $0.id == n.id }) else { out.append(n); continue }
            let o = out[i]
            var c = n
            c.name = n.name ?? o.name; c.type = n.type ?? o.type; c.call = n.call ?? o.call; c.destination = n.destination ?? o.destination; c.doing = n.doing ?? o.doing
            c.height = n.height ?? o.height; c.speed = n.speed ?? o.speed; c.course = n.course ?? o.course; c.climb = n.climb ?? o.climb
            if n.latitude == nil { c.latitude = o.latitude; c.longitude = o.longitude; c.placed = o.placed; c.away = o.away; c.isOnGround = n.isOnGround || o.isOnGround && n.height == nil }
            let first = n.track.first?.time ?? .distantFuture
            c.messages = max(n.messages, o.messages)
            c.track = (o.track.filter { $0.time < first } + n.track).suffix(400).map { $0 }
            out[i] = c
        }
        return out
    }
    /// Where to read more about it. These sites open in the browser, and only when somebody asks for them.
    var links: [(name: String, url: URL)] {
        func link(_ n: String, _ u: String) -> (name: String, url: URL)? { URL(string: u).map { (n, $0) } }
        let flight = name?.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        switch kind {
        case .plane: return [flight.flatMap { link("Flightradar24", "https://www.flightradar24.com/\($0)") }, link("ADS-B Exchange", "https://globe.adsbexchange.com/?icao=\(id.lowercased())")].compactMap { $0 }
        case .ship: return [link("MarineTraffic", "https://www.marinetraffic.com/en/ais/details/ships/mmsi:\(id)")].compactMap { $0 }
        case .mark: return []
        }
    }
    /// Kilometres between two places.
    static func distance(_ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let r = Double.pi / 180, h = pow(sin((b.0 - a.0) * r / 2), 2) + cos(a.0 * r) * cos(b.0 * r) * pow(sin((b.1 - a.1) * r / 2), 2)
        return 12_742 * asin(min(1, h.squareRoot()))
    }
}

extension Globe {
    /// How far somewhere else is, and in which direction.
    func away(_ y: Double, _ x: Double) -> Craft.Away {
        let r = Double.pi / 180, a = latitude * r, b = y * r, turn = (x - longitude) * r
        let way = atan2(sin(turn) * cos(b), cos(a) * sin(b) - sin(a) * cos(b) * cos(turn)) / r
        return .init(distance: Craft.distance((latitude, longitude), (y, x)), direction: way < 0 ? way + 360 : way)
    }
}

func kilometres(_ d: Double) -> String { d < 10 ? "\(d.formatted(.number.precision(.fractionLength(1)))) km" : "\(Int(d.rounded()).formatted()) km" }

extension Sequence<Craft> {
    /// Why none of them is on the map.
    var whyNowhere: String {
        let all = filter { $0.kind != .mark }, lost = all.count(where: \.isLost), planes = all.contains { $0.kind == .plane }
        if lost > 0 {
            return (all.count == 1 ? "This plane says it doesn’t know where it is." : lost == all.count ? "All \(lost) planes say they don’t know where they are." : "\(lost) of \(all.count) planes \(lost == 1 ? "says it doesn’t" : "say they don’t") know where \(lost == 1 ? "it is" : "they are"), the others haven’t said.")
                + " Their satellite navigation isn’t working. Often that’s because somebody jams GPS."
        }
        // What only answers radar has a height at most.
        if planes, all.allSatisfy({ $0.name == nil && $0.speed == nil }) { return "So far these planes have only answered a radar. Such answers don’t say where they are." }
        if planes, all.contains(where: { $0.unread > 0 }) { return Craft.halves(all.count == 1) }
        return all.count == 1 ? "It hasn’t said where it is yet." : "Nobody has said where they are yet."
    }
}

extension Craft {
    /// Why a plane that sent its position isn't on the map.
    static func halves(_ one: Bool) -> String {
        (one ? "It sent its position, but" : "They sent their position, but") + " a plane gives it in a short form that takes two messages to read, one on each of two grids, sent by turns. The two haven’t come through close enough together yet. That happens with planes far away or weak."
    }
}

/// Listens for planes or ships, and for nothing else, until told to stop.
enum CraftWatch {
    /// A little above both channels of ships, because the middle of what is received has a small blemish.
    static let sea = 162_100_000.0
    /// Planes say something twice a second, so after a minute they are gone. Ships at anchor may be silent for three minutes.
    static func patience(_ t: Craft.Traffic) -> Double { t == .planes ? 60 : 600 }

    /// False once the receiver is gone.
    static func run(_ source: RadioSource, _ what: Craft.Traffic, until over: () -> Bool, tell: ([Craft]) -> Void) -> Bool {
        var told = Date.distantPast
        func due() -> Bool { let now = Date(); guard now.timeIntervalSince(told) > 1 else { return false }; told = now; return true }
        switch what {
        case .planes:
            // Where the receiver could go but didn't, its plug may have come loose. The next read mends that, or finds it gone.
            guard let rate = source.tuneToPlanes() else { return !source.covers(ModeS.hz) || source.read() != nil }
            let ear = PlaneReceiver(rate: rate)
            var planes = Planes()
            while !over() {
                guard let x = source.read() else { return false }
                for h in ear.process(x, at: Date()) { planes.add(h) }
                if due() { planes.forget(before: Date().addingTimeInterval(-patience(what))); tell(Array(planes.all.values)) }
            }
        case .ships:
            source.tune(sea)
            let ears = AIS.channels.map { ShipReceiver(offset: $0 - sea) }
            var ships = Ships()
            while !over() {
                guard let x = source.read() else { return false }
                for h in ears.flatMap({ $0.process(x, at: Date()) }) { ships.add(h) }
                if due() { ships.forget(before: Date().addingTimeInterval(-patience(what))); tell(Array(ships.all.values)) }
            }
        }
        return true
    }
}
