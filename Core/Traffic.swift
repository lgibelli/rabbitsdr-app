import Foundation

/// Grid locators, with which radio amateurs say where they are: JO62 is a square of two degrees by one around Berlin.
enum Locator {
    static func isSquare(_ s: String) -> Bool { s != "RR73" && s.range(of: "^[A-R]{2}[0-9]{2}$", options: .regularExpression) != nil }

    /// The south-western corner and the size, in degrees. Two more letters, as in JO62QN, make it 24 times smaller.
    static func area(_ s: String) -> (south: Double, west: Double, height: Double, width: Double)? {
        let c = s.uppercased().unicodeScalars.map { Double($0.value) }
        guard isSquare(String(s.uppercased().prefix(4))), c.count == 4 || c.count == 6 else { return nil }
        let west = (c[0] - 65) * 20 + (c[2] - 48) * 2 - 180, south = (c[1] - 65) * 10 + (c[3] - 48) - 90
        guard c.count == 6 else { return (south, west, 1, 2) }
        guard (65...88).contains(c[4]), (65...88).contains(c[5]) else { return nil }
        return (south + (c[5] - 65) / 24, west + (c[4] - 65) / 12, 1 / 24.0, 1 / 12.0)
    }
}

extension Message {
    /// The radio amateurs in a message, as QRZ.com knows them. Aircraft, ships and weather services aren't among them.
    var calls: [String] {
        guard ![.acars, .navtex, .teletype, .mesh, .outside].contains(kind) else { return [] }
        let all = [exchange?.from, exchange?.to, from, to].compactMap { $0 }.compactMap(CallSign.base)
        return all.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    /// Who speaks to whom in FT8, FT4 and the modes for typing, and the sender's locator if the message holds it. Nil for free text. In WSPR nobody speaks to anybody.
    var exchange: (from: String, to: String?, square: String?)? {
        if kind == .wspr { return spoken.map { ($0.from, nil, $0.square) } }
        if kind == .js8 { return from.map { ($0, to.flatMap { CallSign.base($0) == nil ? nil : $0 }, spoken?.square) } }
        if kind.isTyped { return from.map { ($0, to, Typing.square(text)) } }
        // A position is for everybody. Only a message has somebody it's for.
        if kind == .aprs { return from.flatMap { f in to.map { (f, $0, nil) } } }
        guard kind == .ft8 || kind == .ft4 else { return nil }
        var w = text.split(separator: " ").map { $0.trimmingCharacters(in: .init(charactersIn: "<>")) }
        func isCall(_ s: String) -> Bool { s.range(of: "^([A-Z0-9]{1,4}/)?[A-Z0-9]{1,2}[0-9]{1,3}[A-Z0-9]{0,3}[A-Z](/[A-Z0-9]{1,4})?$", options: .regularExpression) != nil }
        let square = w.last.flatMap { Locator.isSquare($0) ? $0 : nil }
        if square != nil { w.removeLast() }
        if w.first == "CQ" { return w.count <= 3 && w.count > 1 && isCall(w.last!) ? (w.last!, nil, square) : nil }
        guard w.count >= 2, w.count <= 4, isCall(w[1]) else { return nil }
        return (w[1], isCall(w[0]) ? w[0] : nil, square)
    }
}

/// Who was heard where, and who talked to whom, as far as their places are known.
struct Traffic {
    struct Station: Identifiable, Equatable {
        var call: String
        var latitude: Double, longitude: Double
        /// The locator it gave. Packet radio sends exact positions instead.
        var square: String?
        /// The two letters of its country, when it gave no place and the map has it somewhere in the country its call sign comes from.
        var country: String?
        /// Nil if it was only called by others.
        var heard: Date?
        var snr: Float?, hz: Double?
        var id: String { call }
    }
    struct Link: Identifiable, Equatable {
        var a: String, b: String
        var last: Date
        var messages = 1
        var id: String { a + " " + b }
    }
    private(set) var stations: [String: Station] = [:]
    /// Newest first.
    private(set) var links: [Link] = []
    /// Stations that took part but never said where they are, nor have a call sign that tells the country.
    private(set) var unplaced = 0
    /// Everybody a station exchanged messages with, also those without a known place.
    private(set) var contacts: [String: Set<String>] = [:]

    /// One message on its way across the map. Without `to` it's for everybody, or nobody knows where the other one is.
    struct Flight: Identifiable, Equatable {
        var id: UUID
        var from: String
        var to: String?
        var text: String
    }

    /// Takes messages newest first. Places are learned from all of them, also from those before `start`.
    init(_ messages: [Message], since start: Date = .distantPast, where wanted: (Message) -> Bool = { _ in true }) {
        var places: [String: (Double, Double, String?, String?)] = [:], found: [String: Link] = [:], known: Set<String> = [], lost: Set<String> = [], gone: Set<String> = []
        let all = messages.map { ($0, $0.exchange) }
        for (m, e) in all {
            if let e, places[e.from] == nil, let s = e.square, let p = Self.point(e.from, in: s) { places[e.from] = (p.latitude, p.longitude, s, nil) }
            // The newest report of an object says whether it's still there.
            if m.kind == .aprs, let who = m.thing ?? m.from, places[who] == nil, !gone.contains(who) {
                if let y = m.latitude, let x = m.longitude { places[who] = (y, x, nil, nil) } else if m.thing != nil { gone.insert(who) }
            }
        }
        func add(_ call: String, _ m: Message?) {
            // Without a place of its own, a station goes somewhere in the country of its call.
            if places[call] == nil, let r = CallSign.roughly(call) { places[call] = (r.latitude, r.longitude, nil, r.region) }
            guard let p = places[call] else { lost.insert(call); return }
            if known.insert(call).inserted { stations[call] = Station(call: call, latitude: p.0, longitude: p.1, square: p.2, country: p.3) }
            if let m, stations[call]!.heard == nil { stations[call]!.heard = m.time; stations[call]!.snr = m.snr; stations[call]!.hz = m.hz }
        }
        for (m, e) in all where m.time >= start && wanted(m) {
            if m.kind == .aprs, let who = m.thing ?? m.from { if places[who] != nil { add(who, m) } }
            guard let e else { continue }
            add(e.from, m)
            guard let to = e.to else { continue }
            add(to, nil)
            if e.from != to { contacts[e.from, default: []].insert(to); contacts[to, default: []].insert(e.from) }
            guard places[e.from] != nil, places[to] != nil, e.from != to else { continue }
            let pair = [e.from, to].sorted(), key = pair.joined(separator: " ")
            if found[key] == nil { found[key] = Link(a: pair[0], b: pair[1], last: m.time) } else { found[key]!.messages += 1 }
        }
        links = found.values.sorted { $0.last > $1.last }
        unplaced = lost.count
    }

    /// The messages that can be shown flying, oldest first. `messages` come newest first.
    func flights(_ messages: some Sequence<Message>) -> [Flight] {
        messages.compactMap { m in
            if m.kind == .aprs, m.to == nil, let who = m.thing ?? m.from { return stations[who] == nil ? nil : Flight(id: m.id, from: who, text: who) }
            guard let e = m.exchange, stations[e.from] != nil else { return nil }
            // What is left of the message without the two call signs.
            let words = m.text.split(separator: " ").map(String.init), said = m.kind == .aprs ? words.dropFirst(2).joined(separator: " ") : words.first == "CQ" ? "CQ" : words.dropFirst(2).joined(separator: " ")
            return Flight(id: m.id, from: e.from, to: e.to.flatMap { stations[$0] == nil ? nil : $0 }, text: said.isEmpty ? "Call" : said)
        }.reversed()
    }

    func partners(of call: String) -> [String] { links.compactMap { $0.a == call ? $0.b : $0.b == call ? $0.a : nil } }

    /// A locator names an area of about 100 km. Stations in the same one get different spots inside it, always the same for each.
    static func point(_ call: String, in square: String) -> (latitude: Double, longitude: Double)? {
        guard let a = Locator.area(square) else { return nil }
        let h = call.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return (a.south + a.height * (0.2 + 0.6 * Double(h >> 8 & 0xFFFF) / 65_535), a.west + a.width * (0.2 + 0.6 * Double(h >> 32 & 0xFFFF) / 65_535))
    }
}
