import Foundation

/// What the receiver heard, told in plain words, newest first. It tells only news: what goes on all the time is
/// mentioned once, and then not again for a while.
struct Diary {
    enum Kind: String, Codable { case thermometer, tyre, remote, plane, ship, message, morse, voice, beacon, station, picture }

    struct Link: Codable, Equatable { var name: String, url: URL }
    struct Spot: Codable, Equatable {
        var latitude, longitude: Double
        init?(_ latitude: Double?, _ longitude: Double?) {
            guard let latitude, let longitude else { return nil }
            self.latitude = latitude; self.longitude = longitude
        }
    }
    struct Entry: Codable, Identifiable, Equatable {
        var id = UUID()
        var time: Date
        var kind: Kind
        var text: String
        var details: String?
        var hz: Double
        var snr: Float?
        /// Whose news this is: the key of a thermometer, the number of a plane, a call sign, the id of a signal or a recording.
        var about: String
        var links: [Link] = []
        /// Where it was when heard. How far that is gets worked out each time the entry is shown, from wherever the user
        /// is then, so a place changed in Settings changes the old entries too.
        var spot: Spot? = nil

        /// The words, with the distance from where the user is now.
        func text(from here: Globe?) -> String { Diary.fill(text, spot, here) }
        func details(from here: Globe?) -> String? { details.map { Diary.fill($0, spot, here) }.flatMap { $0.isEmpty ? nil : $0 } }

        /// Which of the receiver's jobs brought it.
        var job: Job {
            switch kind {
            case .thermometer, .tyre, .remote: .sensors
            case .plane: .planes
            case .ship: .ships
            case .message, .morse: .messages
            case .voice: .voices
            case .beacon: .beacons
            case .station: .stations
            case .picture: .pictures
            }
        }
        /// Planes and ships tell the whole world where they are. The sensors in a tyre don't mean to, and their numbers would show
        /// which neighbour drove by and when. So that is never written to disk.
        var isKept: Bool { kind != .tyre }
    }

    /// Newest first.
    private(set) var entries: [Entry] = []
    /// What is written to disk.
    var kept: [Entry] { entries.filter(\.isKept) }
    /// Goes up with every change, so that whoever shows the entries knows when to look.
    private(set) var version = 0
    static let most = 3_000

    /// What was measured, or how much is known, isn't saved.
    private struct Told { var time: Date, entry: UUID, value: Double? = nil }
    private var told: [String: Told] = [:]
    private static func key(_ k: Kind, _ about: String) -> String { "\(k.rawValue) \(about)" }

    init(_ saved: [Entry] = []) {
        entries = saved.map(Self.counted).sorted { $0.time > $1.time }
        for e in entries where told[Self.key(e.kind, e.about)] == nil { told[Self.key(e.kind, e.about)] = Told(time: e.time, entry: e.id) }
    }

    private func isNews(_ k: Kind, _ about: String, after seconds: Double, at now: Date) -> Bool { told[Self.key(k, about)].map { now.timeIntervalSince($0.time) >= seconds } ?? true }

    private mutating func add(_ e: Entry, value: Double? = nil) {
        entries.insert(e, at: entries.firstIndex { $0.time <= e.time } ?? entries.endIndex)
        if entries.count > Self.most { entries.removeLast() }
        told[Self.key(e.kind, e.about)] = Told(time: e.time, entry: e.id, value: value)
        version += 1
    }
    private mutating func change(_ id: UUID, _ how: (inout Entry) -> Void) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        let before = entries[i]
        how(&entries[i])
        if entries[i] != before { version += 1 }
    }

    /// Old entries go, and cars after an hour, as on the page with the sensors.
    mutating func tidy(days: Int, now: Date = Date()) {
        let before = entries.count
        entries.removeAll { now.timeIntervalSince($0.time) > ($0.kind == .tyre ? 3_600 : Double(days) * 86_400) }
        told = told.filter { now.timeIntervalSince($0.value.time) < 2 * 86_400 }
        if entries.count != before { version += 1 }
    }

    // MARK: Words

    /// Where the distance goes in the words, if it is known where the thing was. It goes with the entry's spot.
    private static let mark = "\u{E000}"
    private static func away(_ y: Double?, _ x: Double?) -> String? { y != nil && x != nil ? mark : nil }
    /// Puts the distance in, or, with nowhere to count from, leaves it out along with what led to it.
    fileprivate static func fill(_ s: String, _ spot: Spot?, _ here: Globe?) -> String {
        guard s.contains(mark) else { return s }
        if let spot, let here {
            let a = here.away(spot.latitude, spot.longitude)
            return s.replacingOccurrences(of: mark, with: "\(kilometres(a.distance)) from \(here.name ?? "you"), to the \(Compass.name(a.direction))")
        }
        for tail in [", ", ". "] where s.contains(mark + tail) { return s.replacingOccurrences(of: mark + tail, with: "") }
        for lead in [", about ", ", ", ": ", " "] where s.contains(lead + mark) { return s.replacingOccurrences(of: lead + mark, with: "") }
        return s.replacingOccurrences(of: mark, with: "")
    }
    /// Entries saved by earlier versions have the distance written in, from where the user was then. A locator gives the place
    /// back; otherwise that distance goes.
    private static let written = try! Regex("\\d[\\d.,'’\u{A0}\u{202F}]* km from .+?, to the (?:north-east|north-west|south-east|south-west|north|south|east|west)")
    private static func counted(_ e: Entry) -> Entry {
        guard e.spot == nil, e.text.contains(" km from ") || e.details?.contains(" km from ") == true else { return e }
        var e = e
        e.text = e.text.replacing(written, with: mark)
        e.details = e.details?.replacing(written, with: mark)
        if e.kind == .message, let d = e.details, d.hasPrefix("Locator "), let p = Traffic.point(e.about, in: String(d.dropFirst(8).prefix { $0.isLetter || $0.isNumber })) {
            e.spot = Spot(p.latitude, p.longitude)
        }
        return e
    }
    private static func number(_ v: Double, _ digits: Int) -> String { v.formatted(.number.precision(.fractionLength(digits))) }
    private static func short(_ s: String, _ n: Int = 160) -> String { s.count > n ? s.prefix(n) + "…" : s }
    static func duration(_ seconds: Double) -> String {
        let s = max(1, Int(seconds.rounded())), m = Int((seconds / 60).rounded())
        return s < 90 ? "\(s) \(s == 1 ? "second" : "seconds")" : "\(m) minutes"
    }

    // MARK: Sensors

    /// A thermometer says the same every minute, so only a change counts, or an hour without one.
    mutating func heard(_ r: Reading, snr: Float, hz: Double, at now: Date) {
        let shown = Self.number(r.temperature, 1) + " °C", text: String
        // Compared with what was told last, so that a slow change counts too.
        if let b = told[Self.key(.thermometer, r.key)], let was = b.value, case let age = now.timeIntervalSince(b.time), age < 3 * 3_600 {
            let change = r.temperature - was
            guard abs(change) >= 0.25 || age >= 3_600 else { return }
            text = "The thermometer (\(r.model)) " + (abs(change) < 0.25 ? "still measures \(shown)" : "measures \(shown), \(change > 0 ? "up" : "down") from \(Self.number(was, 1)) °C")
        } else { text = "A thermometer (\(r.model)) measured \(shown)" }
        var details = [r.humidity.map { "\($0) % humidity" }, r.channel.map { "channel \($0)" }, "ID \(r.id)"].compactMap { $0 }
        if r.batteryLow == true { details.append("battery low") }
        add(Entry(time: now, kind: .thermometer, text: text, details: details.joined(separator: ", "), hz: hz, snr: snr, about: r.key), value: r.temperature)
    }

    /// One line for each car, without the number it sends.
    mutating func heard(_ t: Tyre, snr: Float, at now: Date) {
        let car = t.make + t.id.prefix(4)
        guard isNews(.tyre, car, after: 1_800, at: now) else { return }
        add(Entry(time: now, kind: .tyre, text: "A car is near. One of its tyres has \(Self.number(t.pressure, 1)) bar" + (t.temperature.map { " and \(Self.number($0, 0)) °C" } ?? ""), details: "Sensor of the \(t.make)", hz: 433.92e6, snr: snr, about: car))
    }

    /// One line for each remote, at most every ten minutes, without its code. Which remote it was is told by its name in
    /// this run of the app, which isn't kept.
    mutating func pressed(_ name: String, _ p: Press, hz: Double, snr: Float, at now: Date) {
        guard isNews(.remote, name, after: 600, at: now) else { return }
        let how = p.kind == .fixed ? "Its code never changes, so whoever receives it could copy it" : "It sends a new code at every press, so a copy would open nothing"
        add(Entry(time: now, kind: .remote, text: "Somebody pressed a remote control or a button at \(String(format: "%.2f", hz / 1e6)) MHz", details: "\(how). \(p.bits) bits, from \(p.chip).", hz: hz, snr: snr, about: name))
    }

    // MARK: Planes and ships

    /// They say who they are, where they are and how fast they go in different messages. The line appears as soon as
    /// the place is known, or after some seconds, and is completed when more arrives.
    mutating func heard(_ list: [Craft], at now: Date) {
        for c in list where now.timeIntervalSince(c.lastSeen) < 30 && c.messages > 1 {
            let kind: Kind = c.kind == .plane ? .plane : .ship
            let known = Double([c.name != nil, c.latitude != nil, c.speed != nil, c.type != nil, c.destination != nil, c.height != nil || c.isOnGround].count { $0 })
            let entry = Entry(time: now, kind: kind, text: c.kind == .plane ? Self.plane(c) : Self.ship(c), details: Self.details(c), hz: c.kind == .plane ? ModeS.hz : AIS.channels[0], snr: c.snr, about: c.id, links: c.links.map { Link(name: $0.name, url: $0.url) }, spot: Spot(c.latitude, c.longitude))
            if let before = told[Self.key(kind, c.id)], now.timeIntervalSince(before.time) < 3_600 {
                guard known > before.value ?? 0, now.timeIntervalSince(before.time) < 120 else { continue }
                told[Self.key(kind, c.id)]!.value = known
                change(before.entry) { $0.text = entry.text; $0.details = entry.details; $0.spot = entry.spot; $0.links = entry.links; $0.snr = entry.snr }
            } else if c.latitude != nil && c.name != nil || now.timeIntervalSince(waiting[c.id, default: now]) > 4 {
                waiting[c.id] = nil
                add(entry, value: known)
            } else if waiting[c.id] == nil { waiting[c.id] = now }
        }
        waiting = waiting.filter { now.timeIntervalSince($0.value) < 60 }
    }
    private var waiting: [String: Date] = [:]

    private static func plane(_ c: Craft) -> String {
        let way = c.climb ?? 0, does = c.isOnGround ? "is on the ground" : way > 2.5 ? "is climbing" : way < -2.5 ? "is descending" : "is flying"
        let parts = [away(c.latitude, c.longitude), c.isOnGround ? nil : c.height.map { "\(Int($0).formatted()) m high" },
                     c.isOnGround ? nil : c.speed.map { "at \(Int($0)) km/h" + (c.course.map { " towards the \(Compass.name($0))" } ?? "") }].compactMap { $0 }
        return (c.name.map { "The plane \($0) " } ?? "A plane ") + does + (parts.isEmpty ? "" : " ") + parts.joined(separator: ", ")
    }
    private static func ship(_ c: Craft) -> String {
        let place = away(c.latitude, c.longitude)
        if c.kind == .mark { return "A buoy or a station on land" + (c.name.map { ", \($0)," } ?? "") + " says where it is" + (place.map { ": \($0)" } ?? "") }
        let moves = (c.speed ?? 0) >= 0.9, does: String
        switch c.doing {
        case "At anchor": does = "lies at anchor"
        case "Moored": does = "is moored"
        case "Aground": does = "is aground"
        case "Fishing": does = "is fishing"
        case "Distress signal": does = "sends a distress signal"
        default: does = moves || c.speed == nil ? "is under way" : "lies still"
        }
        let parts = [place, moves ? c.speed.map { "at \(number($0 / 1.852, 1)) knots" + (c.course.map { " towards the \(Compass.name($0))" } ?? "") } : nil, moves ? c.destination.map { "going to \($0)" } : nil].compactMap { $0 }
        return (c.name.map { "The ship \($0) " } ?? "A ship ") + does + (parts.isEmpty ? "" : " ") + parts.joined(separator: ", ")
    }
    private static func details(_ c: Craft) -> String { [c.type, "number \(c.id)", c.call.map { "call sign \($0)" }].compactMap { $0 }.joined(separator: ", ").onlyFirstUpper }

    // MARK: Messages

    /// The locators that stations gave, because most of their messages don't repeat them.
    private var squares: [String: String] = [:]
    /// A slot of FT8 can hold thirty messages. The farthest new stations are news; the rest is on the page with the messages.
    private static let perSlot = 3

    mutating func heard(_ messages: [Message], from here: Globe?, at now: Date) {
        for m in messages { if let e = m.exchange, let s = e.square { squares[e.from] = s } }
        if squares.count > 5_000 { squares = [:] }
        var slot: [(entry: Entry, distance: Double)] = []
        for m in messages {
            switch m.kind {
            case .ft8, .ft4, .js8, .wspr:
                guard let e = m.exchange, let s = m.spoken, isNews(.message, e.from, after: 6 * 3_600, at: now), !slot.contains(where: { $0.entry.about == e.from }) else { continue }
                let square = squares[e.from], at = square.flatMap { Traffic.point(e.from, in: $0) }
                var details = square.map { q in "Locator \(q)" + (Self.away(at?.latitude, at?.longitude).map { ", about \($0)" } ?? "") }
                // What somebody wrote in JS8 is quoted.
                if m.kind == .js8, ["writes", "leaves a message"].contains(where: s.says.hasPrefix) {
                    details = Self.listed([details, "“\(Self.short(m.text.onOneLine))”"])
                }
                slot.append((Entry(time: m.time, kind: .message, text: "On \(m.kind.rawValue), \(Self.whose(e.from)) \(s.says)", details: details, hz: m.hz, snr: m.snr, about: e.from, spot: Spot(at?.latitude, at?.longitude)),
                             at.flatMap { p in here?.away(p.latitude, p.longitude).distance } ?? 0))
            case .aprs, .packet:
                let from = m.from ?? "a station"
                guard isNews(.message, from, after: 6 * 3_600, at: now) else { continue }
                let says = m.latitude != nil ? "says where \(m.thing ?? "it") is" : m.to.map { "sends a message to \($0)" } ?? "sends a message"
                add(Entry(time: m.time, kind: .message, text: "On packet radio, \(Self.whose(from)) \(says)", details: Self.listed([Self.away(m.latitude, m.longitude), Self.short(m.text.onOneLine)]), hz: m.hz, snr: m.snr, about: from, spot: Spot(m.latitude, m.longitude)))
            case .acars:
                let from = m.from ?? ""
                guard isNews(.message, "ACARS \(from)", after: 3_600, at: now) else { continue }
                add(Entry(time: m.time, kind: .message, text: "\(from.isEmpty ? "An airliner" : "The airliner \(from)") and its company exchange text messages", details: Self.listed([Self.short(m.text.onOneLine)]), hz: m.hz, snr: m.snr, about: "ACARS \(from)"))
            case .psk, .psk63, .psk125, .qpsk, .rtty, .olivia, .mfsk, .thor, .domino, .fsq, .mt63, .throb:
                // A conversation goes back and forth, so each of them is news only now and then.
                let about = m.from ?? "typing \(Int(m.hz / 100))"
                guard isNews(.message, about, after: 900, at: now) else { continue }
                add(Entry(time: m.time, kind: .message, text: "On \(m.kind.rawValue), " + (m.spoken.map { "\(Self.whose($0.from)) \($0.says)" } ?? "somebody writes"), details: "“\(Self.short(m.text.onOneLine))”", hz: m.hz, snr: m.snr, about: about))
            case .mesh:
                // What waited in the radio may be days old.
                let from = m.from ?? "somebody", about = "MeshCore \(from)"
                guard now.timeIntervalSince(m.time) < 600, isNews(.message, about, after: 900, at: now) else { continue }
                add(Entry(time: m.time, kind: .message, text: "On MeshCore, \(from) writes " + (m.to.map { "on \($0)" } ?? "to your radio"), details: "“\(Self.short(m.text.onOneLine))”", hz: m.hz, snr: m.snr, about: about))
            case .outside:
                let about = "decoder \(m.from ?? "")"
                guard isNews(.message, about, after: 900, at: now) else { continue }
                add(Entry(time: m.time, kind: .message, text: "Your own decoder read " + (m.from.map { "a message from \($0)" } ?? "something"), details: "“\(Self.short(m.text.onOneLine))”", hz: m.hz, snr: m.snr, about: about))
            case .navtex, .teletype:
                add(Entry(time: m.time, kind: .message, text: "\(m.kind == .navtex ? "Ships were told" : "The German weather service sent"): \(m.meaning)", details: Self.short(m.text.onOneLine), hz: m.hz, snr: m.snr, about: m.id.uuidString))
            }
        }
        for s in slot.sorted(by: { $0.distance > $1.distance }).prefix(Self.perSlot).reversed() { add(s.entry) }
    }
    private static func whose(_ call: String) -> String { call + (CallSign.country(call).map { " from \($0)" } ?? "") }
    private static func listed(_ parts: [String?]) -> String? { let p = parts.compactMap { $0 }.filter { !$0.isEmpty }; return p.isEmpty ? nil : p.joined(separator: ". ") }

    // MARK: Voices and pictures

    /// Conversations when they are over, and their words as soon as the Mac has written them down.
    mutating func heard(_ recordings: [Recording], at now: Date) {
        for r in recordings where r.kind == .chatter || r.kind == .picture {
            let about = r.id.uuidString, kind: Kind = r.kind == .picture ? .picture : .voice, end = r.start.addingTimeInterval(r.seconds), words = r.words.map(\.text).flatMap { $0.isEmpty ? nil : "“\(Self.short($0.onOneLine, 240))”" }
            if let before = told[Self.key(kind, about)] {
                if let words, kind == .voice { change(before.entry) { $0.details = words } }
                continue
            }
            // Those from before this session were told at the time, or were too long ago.
            guard now.timeIntervalSince(end) < 600 else { continue }
            let text: String
            if kind == .picture { text = r.name.contains("satellite") ? "A weather satellite sent a picture of the Earth" : r.isMap ? "\(r.name.contains("German") ? "The German" : "A") weather service sent a map to ships" : r.isDrawn ? "Somebody drew letters in Hellschreiber" : "Somebody sent a picture" } else {
                let who = [r.station, r.band].compactMap { $0 }.joined(separator: ", ")
                text = "\(who.isEmpty ? megahertz(r.hz) : who): somebody talked for \(Self.duration(r.seconds))"
            }
            add(Entry(time: end, kind: kind, text: text, details: kind == .picture ? r.text : words ?? r.extras, hz: r.hz, snr: r.snr, about: about))
        }
    }
    /// Whoever deletes a recording doesn't want its words to stay here. It's still known as told, so it doesn't come back.
    mutating func forget(_ recording: UUID) {
        let before = entries.count
        entries.removeAll { [.voice, .picture].contains($0.kind) && $0.about == recording.uuidString }
        if entries.count != before { version += 1 }
    }
    /// The picture itself comes when the satellite has set. This is told when it rises.
    mutating func heardSatellite(_ s: Signal, at now: Date) {
        guard isNews(.picture, s.id, after: 1_800, at: now) else { return }
        add(Entry(time: now, kind: .picture, text: "A weather satellite is passing over and sends a picture of the Earth", details: "It takes some minutes until it has set", hz: s.hz, snr: s.snr, about: s.id))
    }

    // MARK: Beacons, clocks and stations

    mutating func heard(_ call: String, _ h: BeaconProject.Heard, at now: Date) {
        guard isNews(.beacon, call, after: 3 * 3_600, at: now), let s = BeaconProject.stations.first(where: { $0.call == call }) else { return }
        let dashes = h.dashes.flatMap { n in n > 0 ? "\(n) of its 4 dashes got through, so \(["100 watts are", "10 watts are", "1 watt is", "a tenth of a watt is"][min(n, 4) - 1]) enough" : nil }
        add(Entry(time: now, kind: .beacon, text: "The international beacon \(call) got through: \(Self.listing(s.country, Self.away(s.place?.latitude, s.place?.longitude)))", details: dashes, hz: h.hz, snr: h.snr, about: call, spot: Spot(s.place?.latitude, s.place?.longitude)))
    }
    private static func listing(_ parts: String?...) -> String { parts.compactMap { $0 }.joined(separator: ", ") }

    mutating func heardClock(_ time: Date, _ s: Signal, at now: Date) {
        guard let b = Beacons.times.first(where: { $0.hz.contains { abs($0 - s.hz) < 300 } })?.beacon, isNews(.beacon, b.id, after: 3_600, at: now) else { return }
        add(Entry(time: now, kind: .beacon, text: "The clock \(b.id) sent the time, \(time.formatted(.dateTime.hour().minute())): \(Self.listing(b.place, Self.away(b.latitude, b.longitude)))", hz: s.hz, snr: s.snr, about: b.id, spot: Spot(b.latitude, b.longitude)))
    }

    /// Looks through all signals for those that said who they are within the last minute.
    mutating func heard(_ signals: [Signal], at now: Date, list: AircraftBeacons = .shared) {
        var places: [Beacon]?
        func place(_ id: String) -> Beacon? { if places == nil { places = Beacons.places(signals, project: [:], list: list) }; return places!.first { $0.id == id && $0.kind != .project } }
        for s in signals where now.timeIntervalSince(s.lastSeen) < 60 && !s.bare {
            let mark = s.mode == .cw ? BandPlan.landmark(near: s.hz) : nil
            if s.mode == .wfm, let name = s.station {
                if let t = s.about?.alarm, now.timeIntervalSince(t) < 300, isNews(.station, "alarm \(s.id)", after: 1_800, at: now) {
                    add(Entry(time: now, kind: .station, text: "The radio station \(name) sends the alarm for disasters", details: s.text, hz: s.hz, snr: s.snr, about: "alarm \(s.id)"))
                } else if let t = s.about?.traffic, now.timeIntervalSince(t) < 300, isNews(.station, "traffic \(s.id)", after: 1_800, at: now) {
                    add(Entry(time: now, kind: .station, text: "The radio station \(name) is reading traffic news", details: s.text, hz: s.hz, snr: s.snr, about: "traffic \(s.id)"))
                }
                guard isNews(.station, s.id, after: 86_400, at: now) else { continue }
                add(Entry(time: now, kind: .station, text: "The radio station \(name) came in", details: Self.listed([s.about?.kind, s.text]), hz: s.hz, snr: s.snr, about: s.id))
            } else if s.mode == .am, s.category == .beacon, let name = s.station {
                guard isNews(.beacon, name, after: 6 * 3_600, at: now) else { continue }
                let b = place(name)
                add(Entry(time: now, kind: .beacon, text: "The aircraft beacon \(name) was received" + (b.map { ": \(Self.listing($0.place, Self.away($0.latitude, $0.longitude)))" } ?? ""),
                          details: s.direction != nil ? s.text : b == nil ? "Its place isn’t in the app’s list" : nil, hz: s.hz, snr: s.snr, about: name, links: b?.links.map { Link(name: $0.name, url: $0.url) } ?? [], spot: b.flatMap { Spot($0.latitude, $0.longitude) }))
            } else if let mark, mark.isNavy {
                guard s.text != nil, isNews(.beacon, s.id, after: 12 * 3_600, at: now) else { continue }
                add(Entry(time: now, kind: .beacon, text: "A navy transmitter was received: \(mark.name)", details: "It sends to submarines. The messages are encrypted", hz: s.hz, snr: s.snr, about: s.id))
            } else if let mark, mark.isClock, s.hz > 100_000 {
                guard let t = Beacons.times.first(where: { $0.hz.contains { abs($0 - s.hz) < 300 } })?.beacon, isNews(.beacon, t.id, after: 6 * 3_600, at: now) else { continue }
                add(Entry(time: now, kind: .beacon, text: "The time signal \(t.id) was received: \(Self.listing(t.place, Self.away(t.latitude, t.longitude)))", hz: s.hz, snr: s.snr, about: t.id, spot: Spot(t.latitude, t.longitude)))
            } else if s.mode == .cw, s.category == .ham, mark?.isData != true, mark?.isProject != true, let text = s.text, !text.isEmpty {
                guard isNews(.morse, s.id, after: 3_600, at: now) else { continue }
                add(Entry(time: now, kind: .morse, text: "Somebody sends Morse code: \(String(text.onOneLine.suffix(80)))", details: s.band, hz: s.hz, snr: s.snr, about: s.id))
            }
        }
    }
}

private extension String {
    var onlyFirstUpper: String { prefix(1).uppercased() + dropFirst() }
}
