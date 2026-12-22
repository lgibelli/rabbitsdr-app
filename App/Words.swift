import Foundation

// Words that belong to the model rather than to a window: the Mac app and the page for the browser say them alike.

extension Job {
    /// For the middle of a sentence.
    var noun: String { self == .stations ? "radio stations and other recordings" : self == .pictures ? "satellites" : rawValue.lowercased() }
    /// What it's for, in one sentence.
    var about: String {
        switch self {
        case .sweep: "A look at everything, a fifth of a second at each place"
        case .voices: "Records when somebody talks"
        case .messages: "FT8, JS8, WSPR, PSK31, RTTY, Olivia, MFSK, THOR, DominoEX, FSQ, MT63, Throb, packet radio, teletype. Stations on FT8 and JS8 take turns of 15 seconds."
        case .beacons: "Their names, the clocks, and the 18 world beacons every 40 minutes"
        case .stations: "The names of FM stations, and 12 seconds of the others to play"
        case .pictures: "Weather satellites, when they pass" + (WeatherMaps.timetable == nil ? "" : ", and a weather map four times a day")
        case .sensors: "Thermometers, tyres and remotes at 433.92, 868.3 and 315 MHz, a minute at a time"
        case .planes: "At 1090 MHz, twelve seconds at a time"
        case .ships: "At 162 MHz, twenty seconds at a time"
        case .masts: "What they send between 700 and 1500 MHz, about 40 seconds once an hour"
        }
    }
}

extension Diary.Kind {
    /// What a click does.
    var goal: String {
        switch self {
        case .thermometer, .tyre, .remote: "Show it with the other sensors"
        case .plane, .ship: "Show it on the map"
        case .message: "Show it with the other messages"
        case .voice: "Play the recording"
        case .morse, .station: "Show the signal, and play its recording if there is one"
        case .beacon: "Show it on the map of beacons"
        case .picture: "Show the pictures"
        }
    }
}

extension Craft {
    var title: String { name ?? id }
    var sortType: String { type ?? "" }
    var sortHeight: Double { isOnGround ? -1 : height ?? -2 }
    var sortDestination: String { destination ?? "" }
    var sortSpeed: Double { speed ?? -1 }
    /// Those that haven't said where they are come last.
    var sortDistance: Double { away?.distance ?? .infinity }
    /// Speed, direction and height in one line.
    var way: String? {
        let parts = [speed.map { v in kind == .plane ? "\(Int(v)) km/h" : String(format: "%.1f knots", v / 1.852) }, course.map { "towards the \(Compass.name($0))" }, isOnGround ? "on the ground" : height.map { "\(Int($0).formatted()) m high" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

extension MeshCore.Station {
    var title: String { name.isEmpty ? String(id.prefix(12)) : name }
    var sortHeard: Date { heard ?? .distantPast }
    var sortHops: Int { hops ?? .max }
    var sortStrength: Float { snr ?? -.infinity }
    var way: String? { hops.map { $0 == 0 ? "directly" : "through \($0) \($0 == 1 ? "repeater" : "repeaters")" } }
}
extension MeshCore.Station.Kind {
    var title: String { switch self { case .person: "Somebody’s radio"; case .repeater: "Repeater"; case .room: "Room for messages"; case .sensor: "Sensor"; case .unknown: "Station" } }
}

extension Reading {
    /// What there is besides the temperature, in one line.
    var details: String {
        var parts: [String] = []
        if let humidity { parts.append("\(humidity) % humidity") }
        if let channel { parts.append("channel \(channel)") }
        parts.append("ID \(id)")
        if batteryLow == true { parts.append("battery low") }
        return parts.joined(separator: ", ")
    }
}

extension Pass {
    /// With the day, unless it's today.
    var begins: String { Calendar.current.isDateInToday(rises) ? moment(rises) : rises.formatted(.dateTime.weekday().hour().minute()) }
}
func moment(_ d: Date) -> String { d.formatted(.dateTime.hour().minute()) }

extension AppModel {
    /// For the page open; for a page of everything, a middle for all that is switched on.
    var antennaAdvice: AntennaAdvice {
        if let s = subject, var a = Antenna.advice(for: s) {
            if s == .satellites || s == .images, let p = nextPass {
                a.why += p.rises <= Date() ? " A pass is on now." : " Next pass at \(moment(p.rises)), \(p.satellite)."
            }
            return a
        }
        return Antenna.compromise(for: Subject.allCases.filter { s in s.turnable.map { state($0) == .on } ?? false })
    }
}
