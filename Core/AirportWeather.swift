import Foundation

/// METAR, SPECI and TAF: the weather at an airport, and the forecast for it, in a code of groups that pilots and
/// machines read the same way all over the world. The format is ICAO's Annex 3 and the WMO's FM 15, 16 and 51.
/// Airliners are sent these by ACARS, so they turn up in what the app reads.
struct AirportWeather: Equatable {
    enum Kind: String { case metar = "METAR", speci = "SPECI", taf = "TAF" }
    var kind: Kind
    var airport: String
    var groups: [Group]

    /// One group of letters and figures, or a few that belong together, and what it says.
    struct Group: Equatable {
        var code: String
        /// Empty where the app doesn't know the group.
        var meaning: String
        /// Where a forecast says what changes, and the groups that belong to that change.
        var isChange = false, inChange = false
        var isRead: Bool { !meaning.isEmpty }
    }

    /// What the first groups say, for the line in a list.
    private(set) var temperature: Int?
    private(set) var wind: String?
    private(set) var sky: [String] = []
    private(set) var until: String?

    var country: String? { Self.country(of: airport) }

    /// In a few words, for a list.
    var summary: String {
        let parts = ([temperature.map { "\($0) °C" }, wind].compactMap { $0 } + sky.prefix(2)).joined(separator: ", ")
        let place = airport + (country.map { " (\($0))" } ?? "")
        let head = kind == .taf ? "Forecast for \(place)" + (until.map { " until \($0)" } ?? "") : "Weather at \(place)"
        return parts.isEmpty ? head : "\(head): \(parts)"
    }

    var title: String {
        switch kind {
        case .metar: "METAR, the weather at \(airport)"
        case .speci: "SPECI, the weather at \(airport) after a sudden change"
        case .taf: "TAF, the forecast for \(airport)"
        }
    }

    // MARK: Finding them

    /// Every report in a text. `received` says which month the days of the month belong to.
    static func find(in text: String, received: Date = Date(), zone: TimeZone = .current) -> [AirportWeather] {
        let w = text.replacingOccurrences(of: "=", with: " = ").split(whereSeparator: \.isWhitespace).map(String.init)
        var out: [AirportWeather] = [], i = 0
        while i < w.count {
            if begins(w, at: i), let (report, next) = read(w, from: i, received: received, zone: zone) { out.append(report); i = next } else { i += 1 }
        }
        return out
    }

    /// The four letters of an airport and a day and time, after the name of the report or followed by what comes first.
    private static func begins(_ w: [String], at i: Int) -> Bool {
        func at(_ k: Int) -> String { k < w.count ? w[k] : "" }
        var k = i
        if Kind(rawValue: w[i]) != nil {
            k += 1
            while ["AMD", "COR", "RTD"].contains(at(k)) { k += 1 }
            return isAirport(at(k)) && (isTime(at(k + 1)) || w[i] == "TAF" && isPeriod(at(k + 1)))
        }
        return isAirport(at(k)) && isTime(at(k + 1)) && (wind(at(k + 2)) != nil || isPeriod(at(k + 2)) || ["NIL", "AUTO", "COR"].contains(at(k + 2)))
    }
    private static func isAirport(_ s: String) -> Bool { s.wholeMatch(of: /[A-Z][A-Z0-9]{3}/) != nil && s.contains(where: \.isLetter) && s != "TEMPO" && s != "NOSIG" }
    private static func isTime(_ s: String) -> Bool { s.wholeMatch(of: /(0[1-9]|[12]\d|3[01])([01]\d|2[0-3])[0-5]\dZ/) != nil }
    private static func isPeriod(_ s: String) -> Bool { s.wholeMatch(of: /(0[1-9]|[12]\d|3[01])([01]\d|2[0-4])\/(0[1-9]|[12]\d|3[01])([01]\d|2[0-4])/) != nil }

    private static func read(_ w: [String], from start: Int, received: Date, zone: TimeZone) -> (AirportWeather, Int)? {
        let clock = Clock(received: received, zone: zone)
        var r = AirportWeather(kind: .metar, airport: "", groups: []), i = start, named = false, inChange = false
        func add(_ code: String, _ meaning: String, change: Bool = false) { r.groups.append(Group(code: code, meaning: meaning, isChange: change, inChange: !change && inChange)) }

        if let k = Kind(rawValue: w[i]) {
            r.kind = k; named = true
            add(w[i], ["METAR": "A report of the weather now", "SPECI": "A report made in between, because the weather changed a lot", "TAF": "A forecast"][w[i]]!); i += 1
        }
        while i < w.count, let m = ["AMD": "Amended: it replaces the one before", "COR": "Corrected", "RTD": "Sent late"][w[i]] { add(w[i], m); i += 1 }
        guard i < w.count else { return nil }
        r.airport = w[i]
        add(w[i], airportMeaning(w[i])); i += 1
        if i < w.count, isTime(w[i]) {
            add(w[i], (r.kind == .taf ? "Written " : "Measured ") + clock.when(day: w[i].prefix(2), hour: w[i].dropFirst(2).prefix(2), minute: w[i].dropFirst(4).prefix(2), on: true)); i += 1
        }
        if !named, i < w.count, isPeriod(w[i]) { r.kind = .taf }
        let header = r.groups.count

        var remarks: [String] = []
        while i < w.count, w[i] != "=", !(i > start + 1 && begins(w, at: i)) {
            if !remarks.isEmpty { remarks.append(w[i]); i += 1; continue }
            if w[i] == "RMK" { remarks = ["RMK"]; i += 1; continue }
            let (code, meaning, used, change) = group(w, at: i, in: r.kind, clock: clock, first: r.groups.count == header)
            if change { inChange = true }
            add(code, meaning, change: change)
            if !inChange { r.note(code) }
            if r.kind == .taf, r.until == nil, let m = code.wholeMatch(of: /\d{4}\/(\d{2})(\d{2})/) { r.until = clock.when(day: m.1, hour: m.2, minute: "00", on: false) }
            i += used
        }
        if !remarks.isEmpty { add(remarks.joined(separator: " "), "Remarks, in the shorthand of the country. The app doesn’t read them.") }
        // Whatever follows a report without an end is most likely something else.
        while let last = r.groups.last, !last.isRead { r.groups.removeLast() }
        guard r.groups.count > header else { return nil }
        return (r, i < w.count && w[i] == "=" ? i + 1 : i)
    }

    /// What the list shows: temperature, wind, and the weather or else the clouds.
    private mutating func note(_ code: String) {
        if let m = code.wholeMatch(of: /(M?\d{2})\/(M?\d{2})?/) { temperature = Self.degrees(m.1) }
        else if let w = Self.wind(code) { wind = w.short }
        else if code != "//", let m = Self.weather(code) { sky.append(m.lowercasedFirst) }
        else if let c = Self.cover(code) ?? (code == "CAVOK" ? "clear" : nil) {
            // The thickest layer says most.
            if let k = sky.firstIndex(where: Self.covers.contains) { if Self.covers.firstIndex(of: c)! > Self.covers.firstIndex(of: sky[k])! { sky[k] = c } } else { sky.append(c) }
        }
        else if let v = code.wholeMatch(of: /(\d{4})(?:[NSEW]{1,2}|NDV)?/).flatMap({ Int($0.1) }), v < 5_000 { sky.insert("visibility \(Self.distance(v))", at: 0) }
    }
    private static let covers = ["clear", "a few clouds", "scattered clouds", "broken clouds", "overcast", "sky hidden"]
    private static func cover(_ code: String) -> String? {
        if let m = code.wholeMatch(of: /(FEW|SCT|BKN|OVC)(\d{3}|\/{3})(CB|TCU|\/{3})?/) { return ["FEW": "a few clouds", "SCT": "scattered clouds", "BKN": "broken clouds", "OVC": "overcast"][String(m.1)] }
        if code.hasPrefix("VV") { return "sky hidden" }
        return ["NSC", "SKC", "CLR", "NCD"].contains(code) ? "clear" : nil
    }

    // MARK: The groups

    /// The group at `i`, how many words it takes, and whether it begins a change.
    private static func group(_ w: [String], at i: Int, in kind: Kind, clock: Clock, first: Bool) -> (String, String, Int, Bool) {
        let s = w[i], next = i + 1 < w.count ? w[i + 1] : ""

        // What changes, and when.
        if s == "NOSIG" { return (s, "No big change expected in the next two hours", 1, false) }
        if s == "BECMG" || s == "TEMPO" || s.hasPrefix("PROB") {
            var code = [s], k = i + 1, chance: String?
            if let m = s.wholeMatch(of: /PROB(\d{2})/) { chance = "A \(m.1) % chance"; if k < w.count, w[k] == "TEMPO" { code.append("TEMPO"); k += 1 } }
            guard chance != nil || s == "BECMG" || s == "TEMPO" else { return (s, "", 1, false) }
            let changing = s == "BECMG", now = code.contains("TEMPO")
            var when = kind == .taf ? "" : " in the next two hours"
            if k < w.count, let m = w[k].wholeMatch(of: /(\d{2})(\d{2})\/(\d{2})(\d{2})/) {
                code.append(w[k]); k += 1
                when = " " + clock.span(m.1, m.2, m.3, m.4, changing ? ("between", "and") : ("from", "to"))
            } else if k < w.count, let m = w[k].wholeMatch(of: /(FM|TL|AT)(\d{2})(\d{2})/) {
                code.append(w[k]); k += 1
                when = " " + ["FM": "from", "TL": "until", "AT": "at"][String(m.1)]! + " " + clock.time(hour: m.2, minute: m.3)
            }
            let said = switch (chance, now) {
            case (nil, true): "Now and then" + when + ", for less than an hour each time:"
            case (let c?, true): c + ", now and then" + when + ", for less than an hour each time, of:"
            case (let c?, false): c + "," + when + ", of:"
            case (nil, false): "Changing" + when + ", to:"
            }
            return (code.joined(separator: " "), said, k - i, true)
        }
        if let m = s.wholeMatch(of: /FM(\d{2})(\d{2})(\d{2})/) { return (s, "From " + clock.when(day: m.1, hour: m.2, minute: m.3, on: false) + " on, instead:", 1, true) }
        if let m = s.wholeMatch(of: /(FM|TL|AT)(\d{2})(\d{2})/) { return (s, ["FM": "From", "TL": "Until", "AT": "At"][String(m.1)]! + " " + clock.time(hour: m.2, minute: m.3), 1, false) }
        if first, kind == .taf, let m = s.wholeMatch(of: /(\d{2})(\d{2})\/(\d{2})(\d{2})/) { return (s, "For the time " + clock.span(m.1, m.2, m.3, m.4, ("from", "to")), 1, false) }

        // Who made it.
        if let m = ["AUTO": "Made by a machine, without an observer", "NIL": "No report", "CNL": "Cancelled", "NSW": "No more weather worth mentioning",
                    "CAVOK": "Ceiling and visibility OK: one sees 10 km or more, there are no clouds below 1,500 m (5,000 ft) or storm clouds, and no weather worth mentioning",
                    "NSC": "No clouds that matter", "NCD": "The machine found no clouds", "SKC": "Clear sky", "CLR": "The machine found no clouds below 3,700 m (12,000 ft)"][s] { return (s, m, 1, false) }

        if let v = wind(s) { return (s, v.long, 1, false) }
        if let m = s.wholeMatch(of: /(\d{3})V(\d{3})/) { return (s, "Its direction swings between \(m.1)° and \(m.2)°", 1, false) }

        // How far one can see.
        if let m = s.wholeMatch(of: /(\d{4})(N|NE|E|SE|S|SW|W|NW|NDV)?/), let v = Int(m.1) {
            let far = v == 9_999 ? "10 km or more" : v == 0 ? "less than 50 m" : distance(v)
            let side = m.2.map { $0 == "NDV" ? ", the same in every direction as far as the machine can tell" : ", the least of all directions, towards the \(compassName(String($0)))" } ?? ""
            return (s, "One sees \(far)\(side)", 1, false)
        }
        if s.wholeMatch(of: /\d/) != nil, let m = next.wholeMatch(of: /(\d)\/(\d{1,2})SM/), let whole = Double(s), let a = Double(m.1), let b = Double(m.2), b > 0 {
            return ("\(s) \(next)", "One sees \(s) \(m.1)/\(m.2) miles (\(distance(Int((whole + a / b) * 1_609.344))))", 2, false)
        }
        // A garbled fraction with nothing under the line is no distance.
        if let m = s.wholeMatch(of: /([MP])?(\d{1,2})(?:\/(\d{1,2}))?SM/), let a = Double(m.2), m.3.flatMap({ Double($0) }) != 0 {
            let miles = m.3.flatMap { Double($0) }.map { a / $0 } ?? a
            let how = m.1 == "M" ? "less than " : m.1 == "P" ? "more than " : ""
            return (s, "One sees \(how)\(s.dropLast(2).drop { $0 == "M" || $0 == "P" }) \(miles <= 1 ? "mile" : "miles") (\(how)\(distance(Int(miles * 1_609.344))))", 1, false)
        }

        // Along the runways.
        if let m = s.wholeMatch(of: /R(\d{2}[LCR]?)\/([PM])?(\d{4})(?:V([PM])?(\d{4}))?(FT)?\/?([UDN])?/), let a = Int(m.3) {
            func far(_ v: Int, _ bound: Substring?) -> String { (bound == "P" ? "more than " : bound == "M" ? "less than " : "") + (m.6 == nil ? distance(v) : "\(v.formatted(.number.locale(.english))) ft (\(distance(Int(Double(v) * 0.3048))))") }
            let range = m.5.flatMap { Int($0) }.map { "between \(far(a, m.2)) and \(far($0, m.4))" } ?? far(a, m.2)
            let trend = ["U": ", getting better", "D": ", getting worse", "N": ", not changing"][String(m.7 ?? "")] ?? ""
            return (s, "Along \(runway(m.1)), the lights can be seen for \(range)\(trend)", 1, false)
        }
        if let m = s.wholeMatch(of: /R(\d{2}[LCR]?)\/(\d|\/)(\d|\/)(\d\d|\/\/)(\d\d|\/\/)/) {
            let cover = ["0": "clear and dry", "1": "damp", "2": "wet", "3": "frost", "4": "dry snow", "5": "wet snow", "6": "slush", "7": "ice", "8": "packed snow", "9": "frozen ruts"][String(m.2)]
            return (s, "The surface of \(runway(m.1))" + (cover.map { ": \($0)" } ?? "") + ". The other figures say how much of it is covered, how deep and how well the brakes grip.", 1, false)
        }
        if let m = s.wholeMatch(of: /R(\d{2}[LCR]?)\/CLRD\d\d/) { return (s, "\(runway(m.1).capitalizedFirst) has been cleared", 1, false) }
        if s == "SNOCLO" { return (s, "The airport is closed because of snow", 1, false) }
        if s == "WS" {
            if next == "ALL", i + 2 < w.count, w[i + 2] == "RWY" { return ("WS ALL RWY", "Wind shear on all runways: near the ground the wind changes suddenly", 3, false) }
            if let m = next.wholeMatch(of: /(?:R|RWY)(\d{2}[LCR]?)/) { return ("WS \(next)", "Wind shear on \(runway(m.1)): near the ground the wind changes suddenly", 2, false) }
        }

        if let m = weather(s) { return (s, m, 1, false) }

        // Clouds.
        if let m = s.wholeMatch(of: /(FEW|SCT|BKN|OVC)(\d{3}|\/{3})(CB|TCU|\/{3})?/) {
            let amount = ["FEW": "A few clouds, 1 or 2 eighths of the sky", "SCT": "Scattered clouds, 3 or 4 eighths of the sky", "BKN": "Broken clouds, 5 to 7 eighths of the sky", "OVC": "Overcast, the whole sky"][String(m.1)]!
            let kind = m.3 == "CB" ? ", storm clouds (cumulonimbus)" : m.3 == "TCU" ? ", clouds that grow into showers (towering cumulus)" : ""
            return (s, amount + ", " + height(m.2) + kind, 1, false)
        }
        if let m = s.wholeMatch(of: /VV(\d{3}|\/{3})/) { return (s, "The sky is hidden. Upwards one sees " + (Int(m.1).map { "\(feet($0 * 100))" } ?? "an unknown distance"), 1, false) }

        if let m = s.wholeMatch(of: /(M?\d{2})\/(M?\d{2})?/), let t = degrees(m.1) {
            var said = "Temperature \(t) °C"
            if let d = m.2.flatMap(degrees) { said += ", dew point \(d) °C. Air this cool would make dew or fog" + (t >= d ? ", so the humidity is \(humidity(t, d)) %" : "") }
            return (s, said, 1, false)
        }
        if let m = s.wholeMatch(of: /(TX|TN)(M?\d{2})\/(\d{2})(\d{2})Z/), let t = degrees(m.2) {
            return (s, (m.1 == "TX" ? "Highest" : "Lowest") + " temperature \(t) °C, " + clock.when(day: m.3, hour: m.4, minute: "00", on: true), 1, false)
        }
        if let m = s.wholeMatch(of: /Q(\d{4})/) { return (s, "Air pressure \(m.1) hPa, worked out for sea level, so that altimeters show the height above the sea", 1, false) }
        if let m = s.wholeMatch(of: /A(\d{4})/), let v = Double(m.1) { return (s, String(format: "Air pressure %.2f inches of mercury (%.0f hPa), worked out for sea level", v / 100, v / 100 * 33.8639), 1, false) }
        if let m = s.wholeMatch(of: /W(M?\d{2})\/(?:S(\d)|H(\d{1,3}))/), let t = degrees(m.1) {
            let sea = m.2.flatMap { Int($0) }.map { ["glassy", "rippled", "with small waves", "with slight waves", "with moderate waves", "rough", "very rough", "with high waves", "with very high waves", "with enormous waves"][$0] } ?? m.3.flatMap { Double($0) }.map { String(format: "with waves %.1f m high", $0 / 10) } ?? ""
            return (s, "The sea is \(t) °C, \(sea)", 1, false)
        }
        if let colour = colours[s.replacingOccurrences(of: "BLACK", with: "")] {
            return (s, "Colour state, as air forces use it: \(colour). From best to worst they are blue, white, green, yellow, amber and red." + (s.hasPrefix("BLACK") ? " Black means the runway can’t be used." : ""), 1, false)
        }
        if s.wholeMatch(of: /[QA]?\/+(KT|MPS|CB|TCU)?/) != nil { return (s, "Not measured", 1, false) }
        return (s, "", 1, false)
    }

    private static let colours = ["BLU": "blue", "WHT": "white", "GRN": "green", "YLO": "yellow", "YLO1": "yellow", "YLO2": "yellow", "AMB": "amber", "RED": "red"]

    /// Wind, as the whole sentence and as a few words.
    static func wind(_ s: String) -> (long: String, short: String)? {
        guard let m = s.wholeMatch(of: /(\d{3}|VRB)(P?)(\d{2,3})(?:G(P?)(\d{2,3}))?(KT|MPS|KMH)/), let v = Double(m.3) else { return nil }
        let factor = ["KT": 1.852, "MPS": 3.6, "KMH": 1][String(m.6)]!
        func speed(_ v: Double, _ above: Substring) -> String {
            let more = above.isEmpty ? "" : "more than "
            let kmh = "\(Int((v * factor).rounded())) km/h"
            return more + (m.6 == "KMH" ? kmh : "\(Int(v)) \(m.6 == "KT" ? (v == 1 ? "knot" : "knots") : "m/s") (\(kmh))")
        }
        if m.1 == "000", v == 0 { return ("No wind", "no wind") }
        let gust = m.5.flatMap { Double($0) }.map { ", in gusts \(speed($0, m.4 ?? ""))" } ?? ""
        let kmh = "\(Int((v * factor).rounded())) km/h"
        guard let deg = Int(m.1) else { return ("Wind from changing directions, at \(speed(v, m.2))\(gust)", "wind \(kmh)") }
        return ("Wind from \(deg)°, \(compass(deg)), at \(speed(v, m.2))\(gust)", "wind \(kmh) from the \(compass(deg))")
    }

    /// Rain, fog, thunderstorms and the rest, in words.
    static func weather(_ s: String) -> String? {
        if s == "//" { return "Weather not observed" }
        guard let m = s.wholeMatch(of: /(RE)?([-+]|VC)?(MI|BC|PR|DR|BL|SH|TS|FZ)?((?:DZ|RA|SN|SG|IC|PL|GR|GS|UP|BR|FG|FU|VA|DU|SA|HZ|PY|PO|SQ|FC|SS|DS)*)/),
              m.3 != nil || !m.4.isEmpty else { return nil }
        if m.2 == "+", m.4 == "FC" { return "A tornado or waterspout" }
        let names = stride(from: 0, to: m.4.count, by: 2).map { k -> String in
            let code = String(m.4.dropFirst(k).prefix(2))
            return ["DZ": "drizzle", "RA": "rain", "SN": "snow", "SG": "snow grains", "IC": "ice crystals", "PL": "ice pellets", "GR": "hail", "GS": "small hail",
                    "UP": "something falling that the machine can’t name", "BR": "mist", "FG": "fog", "FU": "smoke", "VA": "volcanic ash", "DU": "dust", "SA": "sand", "HZ": "haze",
                    "PY": "spray", "PO": "dust whirls", "SQ": "squalls", "FC": "a funnel cloud", "SS": "a sandstorm", "DS": "a dust storm"][code]!
        }
        let what = names.isEmpty ? "" : names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names.last!
        var said = switch m.3 {
        case "SH": what.isEmpty ? "showers" : "showers of \(what)"
        case "TS": what.isEmpty ? "a thunderstorm" : "a thunderstorm with \(what)"
        case "FZ": "freezing \(what)"
        case "BL": "blowing \(what)"
        case "DR": "\(what) drifting low over the ground"
        case "MI": "shallow \(what)"
        case "BC": "patches of \(what)"
        case "PR": "\(what) over part of the airport"
        default: what
        }
        switch m.2 {
        case "-": said = "light " + said.replacingOccurrences(of: "a thunderstorm", with: "thunderstorm")
        case "+": said = "heavy " + said.replacingOccurrences(of: "a thunderstorm", with: "thunderstorm")
        case "VC": said += " nearby, 8 to 16 km away, but not at the airport"
        default: break
        }
        if m.1 != nil { said += ", until shortly before" }
        return said.capitalizedFirst
    }

    // MARK: Words for figures

    private static func degrees(_ s: Substring) -> Int? { Int(s.hasPrefix("M") ? "-" + s.dropFirst() : s) }
    /// Relative humidity from temperature and dew point, after Magnus.
    static func humidity(_ t: Int, _ d: Int) -> Int {
        func vapour(_ c: Double) -> Double { exp(17.625 * c / (243.04 + c)) }
        return Int((100 * vapour(Double(d)) / vapour(Double(t))).rounded())
    }
    static func distance(_ metres: Int) -> String {
        metres >= 5_000 ? "\(metres / 1_000) km" : metres >= 1_000 ? String(format: "%g km", (Double(metres) / 100).rounded() / 10) : "\(metres) m"
    }
    private static func feet(_ ft: Int) -> String {
        let m = Int((Double(ft) * 0.3048 / 10).rounded()) * 10
        return "\(m.formatted(.number.locale(.english))) m (\(ft.formatted(.number.locale(.english))) ft)"
    }
    private static func height(_ s: Substring) -> String { Int(s).map { "\(feet($0 * 100)) above the airport" } ?? "height not measured" }
    private static func runway(_ s: Substring) -> String {
        "runway \(s.prefix(2))" + (["L": " left", "C": " centre", "R": " right"][String(s.dropFirst(2))] ?? "")
    }
    static func compass(_ degrees: Int) -> String { ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"][Int((Double(degrees) + 22.5) / 45) % 8] }
    private static func compassName(_ s: String) -> String { ["N": "north", "NE": "north-east", "E": "east", "SE": "south-east", "S": "south", "SW": "south-west", "W": "west", "NW": "north-west"][s] ?? s }

    // MARK: Where the airport is

    private static func airportMeaning(_ code: String) -> String {
        if let c = country(of: code) { return "The airport, by its ICAO code. The first letters say where it is: \(c)" }
        if code.hasPrefix("Q") { return "The airport, by its ICAO code. No country has codes that begin with Q, so this airport doesn’t exist" }
        return "The airport, by its ICAO code"
    }
    /// ICAO hands out the first letters of airport codes by region and country.
    static func country(of code: String) -> String? {
        guard code.count == 4 else { return nil }
        if code == "UMKK" { return Locale.english.localizedString(forRegionCode: "RU") }       // Kaliningrad shares its letters with Belarus
        let region = prefixes[String(code.prefix(2))] ?? prefixes[String(code.prefix(1))]
        return region.flatMap { Locale.english.localizedString(forRegionCode: $0) }
    }
    private static let prefixes: [String: String] = [
        "EB": "BE", "ED": "DE", "ET": "DE", "EE": "EE", "EF": "FI", "EG": "GB", "EH": "NL", "EI": "IE", "EK": "DK", "EL": "LU", "EN": "NO", "EP": "PL", "ES": "SE", "EV": "LV", "EY": "LT",
        "LA": "AL", "LB": "BG", "LC": "CY", "LD": "HR", "LE": "ES", "LF": "FR", "LG": "GR", "LH": "HU", "LI": "IT", "LJ": "SI", "LK": "CZ", "LL": "IL", "LM": "MT", "LN": "MC",
        "LO": "AT", "LP": "PT", "LQ": "BA", "LR": "RO", "LS": "CH", "LT": "TR", "LU": "MD", "LW": "MK", "LX": "GI", "LZ": "SK", "BI": "IS", "BG": "GL",
        "UK": "UA", "UM": "BY", "UB": "AZ", "UG": "GE", "UD": "AM", "UA": "KZ", "UC": "KG", "U": "RU",
        "OE": "SA", "OM": "AE", "OT": "QA", "OB": "BH", "OK": "KW", "OO": "OM", "OI": "IR", "OJ": "JO", "OL": "LB", "OS": "SY", "OR": "IQ", "OP": "PK", "OA": "AF", "OY": "YE",
        "HE": "EG", "HA": "ET", "HK": "KE", "HL": "LY", "HT": "TZ", "HU": "UG", "HS": "SD", "DA": "DZ", "DT": "TN", "DN": "NG", "DG": "GH", "GM": "MA", "GC": "ES", "GO": "SN",
        "FA": "ZA", "FI": "MU", "VH": "HK", "VM": "MO", "VT": "TH", "VV": "VN", "VI": "IN", "VA": "IN", "VE": "IN", "VO": "IN", "VC": "LK", "VN": "NP", "VG": "BD", "VR": "MV",
        "VY": "MM", "VD": "KH", "VL": "LA", "WS": "SG", "WM": "MY", "WI": "ID", "WA": "ID", "RP": "PH", "RJ": "JP", "RO": "JP", "RK": "KR", "RC": "TW", "NZ": "NZ",
        "SB": "BR", "SD": "BR", "SN": "BR", "SS": "BR", "SW": "BR", "SA": "AR", "SC": "CL", "SK": "CO", "SP": "PE", "SE": "EC", "SV": "VE", "SU": "UY", "SG": "PY", "SL": "BO",
        "MM": "MX", "MU": "CU", "MK": "JM", "MD": "DO", "MP": "PA", "MR": "CR", "MY": "BS", "MG": "GT", "MH": "HN", "TJ": "PR", "PA": "US", "PH": "US", "PG": "GU",
        "ZK": "KP", "ZM": "MN", "K": "US", "C": "CA", "Y": "AU", "Z": "CN",
    ]
}

/// Reports give only the day of the month and the time in UTC. The month is the one that puts them closest to when they arrived.
private struct Clock {
    let received: Date, zone: TimeZone
    private static var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    func moment(day: Int, hour: Int, minute: Int) -> Date? {
        let c = Self.utc, here = c.dateComponents([.year, .month], from: received)
        return (-1...1).compactMap { k -> Date? in
            guard let month = c.date(from: DateComponents(year: here.year, month: here.month! + k, day: 1)),
                  let days = c.range(of: .day, in: .month, for: month), days.contains(day) else { return nil }
            return month.addingTimeInterval(Double(((day - 1) * 24 + hour) * 3_600 + minute * 60))
        }.min { abs($0.timeIntervalSince(received)) < abs($1.timeIntervalSince(received)) }
    }

    /// "on the 17th at 10:20 UTC (11:20 here)", or only "at 10:20 UTC (11:20 here)" on the day it arrived. Without `on`, "the 17th at …".
    func when(day: Substring, hour: Substring, minute: Substring, on: Bool) -> String {
        guard let d = Int(day), let h = Int(hour), let m = Int(minute), let t = moment(day: d, hour: h, minute: m) else { return "" }
        return (isToday(t) ? (on ? "at " : "") : (on ? "on " : "") + "the \(ordinal(d)) at ") + hhmm(h, m) + " UTC" + local(t)
    }
    /// A time on the day it arrived.
    func time(hour: Substring, minute: Substring) -> String {
        guard let h = Int(hour), let m = Int(minute) else { return "" }
        return hhmm(h, m) + " UTC" + (moment(day: Self.utc.component(.day, from: received), hour: h, minute: m).map(local) ?? "")
    }
    /// From one day and hour to another: "between 18:00 and 20:00 UTC (19:00 and 21:00 here)".
    func span(_ d1: Substring, _ h1: Substring, _ d2: Substring, _ h2: Substring, _ words: (String, String)) -> String {
        guard let a = Int(d1), let b = Int(d2), let x = Int(h1), let y = Int(h2), let from = moment(day: a, hour: x, minute: 0), let to = moment(day: b, hour: y, minute: 0) else { return "" }
        let first = isToday(from) ? "" : "the \(ordinal(a)) at ", second = a == b ? "" : "the \(ordinal(b)) at "
        let here = zone.secondsFromGMT(for: from) == 0 ? "" : " (\(clock(from)) \(words.1) \(clock(to)) here)"
        return "\(words.0) \(first)\(hhmm(x, 0)) \(words.1) \(second)\(hhmm(y, 0)) UTC" + here
    }
    private func isToday(_ t: Date) -> Bool { Self.utc.isDate(t, inSameDayAs: received) }
    private func hhmm(_ h: Int, _ m: Int) -> String { String(format: "%02d:%02d", h, m) }
    private func clock(_ t: Date) -> String { var f = Date.FormatStyle(date: .omitted, time: .shortened); f.timeZone = zone; return t.formatted(f) }
    private func local(_ t: Date) -> String { zone.secondsFromGMT(for: t) == 0 ? "" : " (\(clock(t)) here)" }
    private func ordinal(_ n: Int) -> String { "\(n)" + ((11...13).contains(n % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th") }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

extension Message {
    /// METAR, SPECI and TAF reports in what an airliner was sent, or in a bulletin.
    var weather: [AirportWeather] { kind == .acars || isBulletin ? AirportWeather.find(in: text, received: time) : [] }
}
