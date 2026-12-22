import Foundation

/// What free services on the internet know about a plane that the receiver heard: its type, registration and owner,
/// its route and a photo. The receiver itself hears only the plane's number, call sign, position, height and speed.
/// adsbdb.com is asked first, adsb.lol fills what it didn't know, and the photo comes from Planespotters.net.
/// Each of them is named next to what it said.
struct PlaneFacts: Equatable {
    /// Whether a service with this status has said something about the plane, also that it doesn't know it. One that is overloaded,
    /// broken or turns us away hasn't.
    static func isAnswer(_ status: Int) -> Bool { [200, 400, 404].contains(status) }

    var registration: String?, type: String?, owner: String?
    var route: Route?
    var photo: Photo?
    /// Who said something, in the order to name them.
    var sources: [Source] = []

    struct Airport: Equatable { let name: String, city: String?, code: String? }
    struct Route: Equatable { let airline: String?, from: Airport, to: Airport, via: Airport? }
    /// The picture stays on Planespotters' servers: it is shown from there, with its photographer, and leads to its page.
    struct Photo: Equatable { let picture: URL, page: URL, photographer: String }

    enum Source: Equatable {
        /// Type, registration and owner, which adsbdb has from PlaneBase.
        case adsbdb
        /// Routes, which adsbdb has from David Taylor and Jim Mason, and which may only be shown, not copied.
        case routes
        /// Open data under the ODbL, as OpenStreetMap's.
        case adsbLol
    }

    var isEmpty: Bool { registration == nil && type == nil && owner == nil && route == nil && photo == nil }

    /// Takes from another answer what this one doesn't know yet, and names it if it gave anything.
    mutating func fill(from o: PlaneFacts) {
        var gave = false
        if registration == nil, let v = o.registration { registration = v; gave = true }
        if type == nil, let v = o.type { type = v; gave = true }
        if owner == nil, let v = o.owner { owner = v; gave = true }
        if route == nil, let v = o.route { route = v; gave = true; if !sources.contains(.routes) { sources.append(.routes) } }
        if photo == nil, let v = o.photo { photo = v }
        if gave { for s in o.sources where s != .routes && !sources.contains(s) { sources.append(s) } }
    }
}

// MARK: Reading the answers

extension PlaneFacts {
    /// adsbdb's answer about a plane, or about a call sign: what it calls the aircraft and the flight route.
    static func adsbdb(_ data: Data) -> PlaneFacts? {
        guard let r = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["response"] as? [String: Any] else { return nil }
        var f = PlaneFacts()
        if let a = r["aircraft"] as? [String: Any] {
            f.registration = text(a["registration"])
            f.type = typeName(maker: text(a["manufacturer"]), type: text(a["type"]) ?? text(a["icao_type"]))
            f.owner = text(a["registered_owner"])
            if f.registration != nil || f.type != nil || f.owner != nil { f.sources.append(.adsbdb) }
        }
        if let route = (r["flightroute"] as? [String: Any]).flatMap(route) { f.route = route; f.sources.append(.routes) }
        return f
    }

    private static func route(_ r: [String: Any]) -> Route? {
        func airport(_ key: String) -> Airport? {
            guard let a = r[key] as? [String: Any], let name = text(a["name"]) else { return nil }
            return Airport(name: name, city: text(a["municipality"]), code: text(a["iata_code"]) ?? text(a["icao_code"]))
        }
        guard let from = airport("origin"), let to = airport("destination") else { return nil }
        return Route(airline: (r["airline"] as? [String: Any]).flatMap { text($0["name"]) }, from: from, to: to, via: airport("midpoint"))
    }

    /// adsb.lol's answer about planes in the air: the registration and the type, if the plane is among them.
    static func adsbLol(_ data: Data, hex: String) -> PlaneFacts? {
        guard let all = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["ac"] as? [[String: Any]],
              let a = all.first(where: { (text($0["hex"]) ?? "").uppercased() == hex.uppercased() }) else { return nil }
        var f = PlaneFacts(registration: text(a["r"]), type: text(a["desc"]).map(capitalized) ?? text(a["t"]), owner: text(a["ownOp"]).map(capitalized))
        if !f.isEmpty { f.sources = [.adsbLol] }
        return f
    }

    /// Planespotters' newest photo of a plane. Now and then it belongs to another aircraft: a photo whose page names
    /// another registration is left out.
    static func planespotters(_ data: Data, registration: String?) -> Photo? {
        guard let all = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["photos"] as? [[String: Any]] else { return nil }
        let reg = registration.map(letters)
        for p in all {
            guard let picture = ((p["thumbnail_large"] ?? p["thumbnail"]) as? [String: Any]).flatMap({ text($0["src"]) }).flatMap(URL.init(string:)),
                  let page = text(p["link"]).flatMap(URL.init(string:)), let who = text(p["photographer"]),
                  picture.scheme == "https", page.scheme == "https" else { continue }
            if let reg, !reg.isEmpty, !letters(page.path).contains(reg) { continue }
            return Photo(picture: picture, page: page, photographer: who)
        }
        return nil
    }

    /// "Airbus A320-214" from the maker "Airbus Sas" and the type "A320-214".
    static func typeName(maker: String?, type: String?) -> String? {
        guard let type else { return nil }
        let company: Set = ["sas", "sa", "s", "a", "inc", "company", "co", "corporation", "corp", "gmbh", "ltd", "limited", "plc", "ag", "spa", "p", "llc", "industries"]
        var words = (maker ?? "").split(separator: " ").map(String.init)
        while let w = words.last, company.contains(w.lowercased().trimmingCharacters(in: .punctuationCharacters)) { words.removeLast() }
        if words.first?.lowercased() == "the" { words.removeFirst() }
        let m = words.joined(separator: " ")
        return m.isEmpty || type.lowercased().hasPrefix(m.lowercased()) ? type : m + " " + type
    }

    private static func text(_ v: Any?) -> String? {
        guard let s = (v as? String)?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        return s
    }
    private static func letters(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
    /// adsb.lol writes some names in capitals only.
    private static func capitalized(_ s: String) -> String { s == s.uppercased() ? s.capitalized : s }
}

// MARK: In words

extension PlaneFacts.Airport {
    /// "London (LHR)"
    var short: String { (city ?? name) + (code.map { " (\($0))" } ?? "") }
}

extension PlaneFacts.Route {
    /// "easyJet, from Geneva (GVA) to London (LGW)"
    var line: String {
        (airline.map { $0 + ", from " } ?? "From ") + from.short + " to " + to.short + (via.map { ", by way of " + $0.short } ?? "")
    }
    /// The full names of the airports.
    var airports: String { ([from.name] + (via.map { [$0.name] } ?? []) + [to.name]).joined(separator: " – ") }
}
