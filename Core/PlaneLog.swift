import Foundation

/// Where each plane was, written down as it is heard and kept for a month, so that the sky of an hour, a day or a month
/// ago can be shown again. A straight flight needs a point every half minute, a turn or a climb one every eight seconds:
/// in between, a plane flies on a straight line, and that is how the replay draws it.
enum PlaneLog {
    /// How long the points are kept.
    static let days = 31
    /// Seconds between two points while a plane flies straight on, and while it turns, climbs or descends.
    static let calm = 30.0, busy = 8.0
    /// Two points closer together than this mean that the plane was heard all along in between, so it is drawn moving.
    static let heard = 90.0
    /// Once a plane hasn't been heard for this long, its last messages get a point of their own.
    static let ended = 15.0

    /// One point of one plane: what it had said by then.
    struct Fix: Equatable {
        var time: Date
        var id: UInt32
        var latitude: Double?, longitude: Double?
        /// Metres, kilometres an hour, degrees clockwise from north, and metres a second upwards.
        var height: Double?, speed: Double?, course: Double?, climb: Double?
        var snr: Float = 0
        var isOnGround = false, isLost = false
        var name: String?, type: String?
    }

    // MARK: On disk

    /// Each point takes 36 bytes, so a month of a busy sky is some hundred megabytes and a quiet one almost nothing.
    /// Numbers are little-endian. Seconds since 2001 (4), the plane's number (4), latitude and longitude as 32-bit
    /// floats, NaN if unknown (8), metres (2), km/h (2), tenths of a degree (2), decimetres a second (2), dB (1),
    /// on the ground and lost (1), the kind of aircraft as its ADS-B category (1), a spare byte, and its name in ASCII (8).
    static let size = 36
    private static let none16 = UInt16.max, noneHeight = Int16.min

    static func encode(_ list: [Fix]) -> Data {
        var d = Data(capacity: list.count * size)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        // Nothing that isn't a number gets as far as here, but a NaN would stop the app.
        func whole(_ v: Double?, _ scale: Double = 1) -> Int? { v.map { $0 * scale }.flatMap { $0.isFinite ? Int($0.rounded()) : nil } }
        func height(_ v: Int?) -> Int16 { v.map { max(noneHeight + 1, Int16(clamping: $0)) } ?? noneHeight }
        for f in list {
            put(UInt32(clamping: Int(f.time.timeIntervalSinceReferenceDate.rounded(.down))))
            put(f.id)
            put(Float(f.latitude ?? .nan).bitPattern); put(Float(f.longitude ?? .nan).bitPattern)
            put(height(whole(f.height)))
            put(whole(f.speed).map { min(none16 - 1, UInt16(clamping: $0)) } ?? none16)
            put(whole(f.course, 10).map { UInt16(($0 % 3_600 + 3_600) % 3_600) } ?? none16)
            put(height(whole(f.climb, 10)))
            put(Int8(clamping: Int(f.snr.isFinite ? f.snr.rounded() : 0)))
            put(UInt8((f.isOnGround ? 1 : 0) | (f.isLost ? 2 : 0)))
            put(f.type.flatMap(code) ?? 0)
            put(UInt8(0))                                                    // spare
            let name = Array((f.name ?? "").utf8.filter { $0 > 32 && $0 < 127 }.prefix(8))
            d.append(contentsOf: name + [UInt8](repeating: 0, count: 8 - name.count))
        }
        return d
    }

    /// What doesn't fill a whole point, at the end, is a write that was cut short and is left out.
    static func decode(_ d: Data) -> [Fix] {
        let bytes = [UInt8](d)
        func u16(_ i: Int) -> UInt16 { UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 }
        func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i + 2)) << 16 }
        return stride(from: 0, to: bytes.count - size + 1, by: size).map { i in
            let y = Float(bitPattern: u32(i + 8)), x = Float(bitPattern: u32(i + 12))
            let h = Int16(bitPattern: u16(i + 16)), v = u16(i + 18), c = u16(i + 20), u = Int16(bitPattern: u16(i + 22)), flags = bytes[i + 25]
            let name = String(decoding: bytes[(i + 28)..<(i + 36)].prefix { $0 != 0 }, as: UTF8.self)
            return Fix(time: Date(timeIntervalSinceReferenceDate: Double(u32(i))), id: u32(i + 4),
                       latitude: y.isNaN ? nil : Double(y), longitude: x.isNaN ? nil : Double(x),
                       height: h == noneHeight ? nil : Double(h), speed: v == none16 ? nil : Double(v),
                       course: c == none16 ? nil : Double(c) / 10, climb: u == noneHeight ? nil : Double(u) / 10,
                       snr: Float(Int8(bitPattern: bytes[i + 24])), isOnGround: flags & 1 != 0, isLost: flags & 2 != 0,
                       name: name.isEmpty ? nil : name, type: kind(bytes[i + 26]))
        }
    }
    private static func code(_ type: String) -> UInt8? { ModeS.kinds.filter { $0.value == type }.keys.min().map(UInt8.init) }
    private static func kind(_ code: UInt8) -> String? { code == 0 ? nil : ModeS.kinds[Int(code)] }

    /// Days are counted from 1 January 1970, in universal time, so that a file never holds two days or half of one.
    static func day(_ t: Date) -> Int { Int((t.timeIntervalSince1970 / 86_400).rounded(.down)) }
    static func start(ofDay d: Int) -> Date { Date(timeIntervalSince1970: Double(d) * 86_400) }

    // MARK: Which points to keep

    /// Picks from what the planes have said so far the points worth keeping.
    struct Thinner {
        private var kept: [UInt32: Fix] = [:]

        mutating func due(_ crafts: [Craft], at now: Date) -> [Fix] {
            var out: [Fix] = []
            // Only those heard lately: an old one picked out in the diary is already written down.
            for c in crafts where c.kind == .plane && now.timeIntervalSince(c.lastSeen) < 600 {
                guard let f = Fix(c) else { continue }
                if let k = kept[f.id] {
                    let gap = f.time.timeIntervalSince(k.time)
                    guard gap >= 1 else { continue }
                    let placed: Bool = (k.latitude == nil) != (f.latitude == nil)
                    let named: Bool = k.name != f.name || k.type != f.type
                    let news = placed || named || k.isOnGround != f.isOnGround || k.isLost != f.isLost
                    let turns = gap >= busy && (PlaneLog.turn(k.course, f.course) > 3 || abs((k.height ?? 0) - (f.height ?? 0)) > 150)
                    // Its last messages, once it has gone quiet, so that it doesn't vanish up to half a minute early.
                    let last = now.timeIntervalSince(f.time) >= ended
                    guard news || turns || last || gap >= calm else { continue }
                }
                kept[f.id] = f
                out.append(f)
            }
            kept = kept.filter { now.timeIntervalSince($0.value.time) < 3_600 }
            return out
        }
    }
    /// Degrees between two directions, the short way round.
    static func turn(_ a: Double?, _ b: Double?) -> Double {
        guard let a, let b else { return a == nil && b == nil ? 0 : 180 }
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }

    /// A track as pairs of latitude and longitude, for the map. Over the date line the longitude runs on beyond 180°, or the
    /// line would go back across the whole world. Ships cross it too.
    static func unbroken(_ track: [Craft.Spot]) -> [(Double, Double)] {
        var last: Double?
        return track.map { s in
            let x = last.map { $0 + remainder(s.longitude - $0, 360) } ?? s.longitude
            last = x
            return (s.latitude, x)
        }
    }

    // MARK: The sky at a moment

    /// The planes as they were at a moment: each one heard in the hour before, where it was then, or on the straight line
    /// between its points before and after. `fixes` must hold that hour and a minute and a half after, oldest first.
    static func sky(at t: Date, from fixes: [Fix], here: Globe?, kept: Double = 3_600) -> [Craft] {
        var before: [UInt32: Fix] = [:], after: [UInt32: Fix] = [:], names: [UInt32: (String?, String?)] = [:], trails: [UInt32: [Craft.Spot]] = [:]
        let from = t.addingTimeInterval(-kept), to = t.addingTimeInterval(heard)
        for f in fixes[first(from, in: fixes)...] {
            if f.time > to { break }
            if f.time <= t {
                before[f.id] = f
                if f.name != nil || f.type != nil { let n = names[f.id]; names[f.id] = (f.name ?? n?.0, f.type ?? n?.1) }
                if let y = f.latitude, let x = f.longitude { trails[f.id, default: []].append(.init(latitude: y, longitude: x, time: f.time)) }
            } else if after[f.id] == nil { after[f.id] = f }
        }
        return before.values.map { b in
            var c = craft(b, then: after[b.id], at: t)
            if c.name == nil { c.name = names[b.id]?.0 }
            if c.type == nil { c.type = names[b.id]?.1 }
            c.track = trails[b.id] ?? []
            if let y = c.latitude, let x = c.longitude, c.placed == t { c.track.append(.init(latitude: y, longitude: x, time: t)) }
            c.measure(from: here)
            return c
        }
    }
    /// A plane at a moment, from its point before and, if it was heard all along, its next one.
    private static func craft(_ b: Fix, then a: Fix?, at t: Date) -> Craft {
        var c = Craft(id: String(format: "%06X", b.id), kind: .plane)
        c.name = b.name; c.type = b.type
        c.height = b.height; c.speed = b.speed; c.course = b.course; c.climb = b.climb; c.snr = b.snr; c.isOnGround = b.isOnGround
        c.latitude = b.latitude; c.longitude = b.longitude; c.lastSeen = b.time
        if b.latitude != nil { c.placed = b.time }
        if let a, a.time.timeIntervalSince(b.time) <= heard {
            // Heard all along: it is where the line between the two points says.
            let k: Double = t.timeIntervalSince(b.time) / a.time.timeIntervalSince(b.time)
            func mix(_ p: Double?, _ q: Double?) -> Double? {
                guard let p else { return nil }
                guard let q else { return p }
                return p + (q - p) * k
            }
            // The short way round, or halfway over the date line would be Greenwich.
            if let y = mix(b.latitude, a.latitude), let p = b.longitude, let q = a.longitude { c.latitude = y; c.longitude = remainder(p + remainder(q - p, 360) * k, 360); c.placed = t }
            c.height = mix(b.height, a.height); c.speed = mix(b.speed, a.speed)
            if let p = b.course, let q = a.course {
                let d: Double = (q - p + 540).truncatingRemainder(dividingBy: 360) - 180
                c.course = (p + d * k + 360).truncatingRemainder(dividingBy: 360)
            }
            c.lastSeen = t
        }
        if b.isLost {
            c.lost = c.lastSeen
            if let p = c.placed { c.placed = min(p, c.lastSeen.addingTimeInterval(-1)) }
        }
        return c
    }
    /// Where the first point at or after a moment is, by halving.
    static func first(_ t: Date, in fixes: [Fix]) -> Int {
        var lo = 0, hi = fixes.count
        while lo < hi { let m = (lo + hi) / 2; if fixes[m].time < t { lo = m + 1 } else { hi = m } }
        return lo
    }

    /// Adds how many planes were heard in each minute, from a moment on, for the bars under the replay. A minute that
    /// spans two days keeps the larger count.
    static func count(_ fixes: [Fix], from start: Date, into bars: inout [UInt8]) {
        var seen: [Int: Set<UInt32>] = [:]
        for f in fixes {
            let m = Int((f.time.timeIntervalSince(start) / 60).rounded(.down))
            if m >= 0, m < bars.count { seen[m, default: []].insert(f.id) }
        }
        for (m, ids) in seen { bars[m] = max(bars[m], UInt8(clamping: ids.count)) }
    }
}

extension PlaneLog.Fix {
    /// What a plane has said by its last message. Nil for a ship.
    init?(_ c: Craft) {
        guard c.kind == .plane, let id = UInt32(c.id, radix: 16) else { return nil }
        self.init(time: Date(timeIntervalSinceReferenceDate: c.lastSeen.timeIntervalSinceReferenceDate.rounded(.down)), id: id,
                  latitude: c.latitude, longitude: c.longitude, height: c.isOnGround ? nil : c.height, speed: c.speed, course: c.course, climb: c.climb,
                  snr: c.snr, isOnGround: c.isOnGround, isLost: c.isLost, name: c.name, type: c.type)
    }
}

/// The points of the last month, one file a day in a folder of their own, or only in memory for the demo, which makes
/// up its past. Everything happens on one queue.
final class PlaneArchive: @unchecked Sendable {
    private let folder: URL?
    private let made: ((Int) -> [PlaneLog.Fix])?
    private let queue = DispatchQueue(label: "planes", qos: .utility)
    private var thinner = PlaneLog.Thinner()
    private var written: [Int: [PlaneLog.Fix]] = [:]          // without a folder
    private var file: (day: Int, handle: FileHandle)?
    private let onError: (String) -> Void

    init(folder: URL?, made: ((Int) -> [PlaneLog.Fix])? = nil, onError: @escaping (String) -> Void = { NSLog("%@", $0) }) {
        self.folder = folder; self.made = made; self.onError = onError
    }

    /// Takes what is worth keeping of the planes heard so far.
    func note(_ crafts: [Craft], at now: Date = Date()) {
        queue.async { [self] in write(thinner.due(crafts, at: now)) }
    }
    func add(_ fixes: [PlaneLog.Fix]) { queue.async { [self] in write(fixes) } }

    /// The points of a day, oldest first.
    func fixes(day: Int) -> [PlaneLog.Fix] {
        queue.sync {
            var all = made?(day) ?? []
            if let folder {
                all += (try? Data(contentsOf: url(day, in: folder))).map(PlaneLog.decode) ?? []
            } else { all += written[day] ?? [] }
            // A plane's last point is written once it has gone quiet, after others.
            return all.sorted { $0.time < $1.time }
        }
    }

    /// Since when there are points.
    func firstDay() -> Int? {
        queue.sync {
            guard let folder else { return nil }
            return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap(Self.day).min()
        }
    }

    /// Removes the days older than a month.
    func tidy(now: Date = Date()) {
        queue.async { [self] in
            guard let folder, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
            let oldest = PlaneLog.day(now) - PlaneLog.days
            for n in names { if let d = Self.day(n), d < oldest { try? FileManager.default.removeItem(at: folder.appending(path: n)) } }
        }
    }

    func flush() { queue.sync { try? file?.handle.synchronize() } }

    private static let names: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"; return f }()
    private func url(_ day: Int, in folder: URL) -> URL { folder.appending(path: Self.names.string(from: PlaneLog.start(ofDay: day)) + ".planes") }
    private static func day(_ name: String) -> Int? {
        guard name.hasSuffix(".planes"), let d = names.date(from: String(name.dropLast(7))) else { return nil }
        return PlaneLog.day(d.addingTimeInterval(3_600))
    }

    private func write(_ fixes: [PlaneLog.Fix]) {
        guard !fixes.isEmpty else { return }
        guard let folder else { for f in fixes { written[PlaneLog.day(f.time), default: []].append(f) }; return }
        for (day, list) in Dictionary(grouping: fixes, by: { PlaneLog.day($0.time) }) {
            do {
                let handle = try open(day, in: folder)
                try handle.write(contentsOf: PlaneLog.encode(list))
            } catch {
                file = nil
                onError("Could not keep where the planes were. \(error.localizedDescription)")
            }
        }
    }
    /// A file whose last write was cut short is cut back to whole points first, so that the next ones line up.
    private func open(_ day: Int, in folder: URL) throws -> FileHandle {
        if let f = file, f.day == day { return f.handle }
        try? file?.handle.close()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let u = url(day, in: folder)
        if !FileManager.default.fileExists(atPath: u.path) { FileManager.default.createFile(atPath: u.path, contents: nil) }
        let h = try FileHandle(forWritingTo: u)
        let end = try h.seekToEnd()
        if end % UInt64(PlaneLog.size) != 0 { try h.truncate(atOffset: end - end % UInt64(PlaneLog.size)); try h.seekToEnd() }
        file = (day, h)
        return h
    }
}
