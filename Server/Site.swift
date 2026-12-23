import Foundation
import Observation

/// The page in the browser and what it asks for. Connections come in on threads of their own; whatever needs the model goes
/// to the main thread, where the model lives.
final class Site: @unchecked Sendable {
    let door: Guard
    private let model: AppModel, visitors: Visitors, news = News()
    private var server: WebServer?
    private var clock: Timer?, checked = 0
    /// Nobody has listened since then, though something plays.
    private var alone: Date?

    /// `listensEverywhere` is for the tests, which try the password without opening anything.
    @MainActor init(model: AppModel, port: Int, isOpen: Bool, folder: URL, listensEverywhere: Bool = true) throws {
        self.model = model
        visitors = Visitors(model)
        // The port may have been left to the system, and the guard has to know it.
        var ask: (Request) -> Response = { _ in .text("One moment", 503) }
        let lock = NSLock()
        let server = try WebServer(port: port, everywhere: isOpen && listensEverywhere) { r in lock.withLock { ask }(r) }
        door = Guard(port: server.port, isOpen: isOpen, folder: folder)
        self.server = server
        lock.withLock { ask = { [weak self] in self?.answer($0) ?? .text("Closed", 503) } }
    }
    var port: Int { server?.port ?? 0 }
    var connections: Int { server?.connections ?? 0 }

    @MainActor func start() {
        watch()
        clock = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        server?.start()
    }
    @MainActor func stop() { clock?.invalidate(); news.endAll(); Air.shared.endAll(); server?.stop() }

    // MARK: News

    /// What the lists on the pages are made of. When something in a list changes its number goes up, and the pages that show it ask again.
    private enum Topic: String, CaseIterable { case signals, recordings, messages, diary, crafts, sky, sensors, masts, beacons, dial, mesh, detail, settings }
    @MainActor private func look(at t: Topic) {
        let m = model
        switch t {
        case .signals: _ = (m.rows, m.bookmarks, m.said, m.strengths, m.showsAll, m.sort, m.channels, m.firstSweep, m.running)
        case .recordings: _ = (m.recordings, m.plan, m.channels, m.keepDays, m.usageOrder, m.recordingChoice)
        case .messages: _ = m.messages
        case .diary: _ = (m.diary, m.isOn(.voices), m.isOn(.sensors), m.isOn(.planes), m.isOn(.ships), m.isOn(.messages), m.isOn(.beacons), m.isOn(.stations))
        case .crafts: _ = (m.crafts, m.planeLookup.states, m.looksUpPlanes, m.typedPlace)
        case .sky: _ = (m.sky.count, m.nextPass, m.watchesSatellites, m.typedPlace, m.recordings)
        case .sensors: _ = (m.sensors.count, m.sensors.map(\.lastSeen), m.cars.map(\.lastSeen), m.strangers.map(\.lastSeen), m.remotes.map(\.lastSeen), m.converted)
        case .masts: _ = m.masts
        case .beacons: _ = (m.project, m.guidance, m.signals)
        case .dial: _ = (m.hf.levels, m.vhf.levels, m.uhf?.levels, m.rows)
        case .mesh: _ = (m.mesh.state, m.mesh.stations, m.mesh.packets.count)
        case .detail: _ = (m.picture?.at, m.guidance, m.clock?.time, m.satellite?.at, m.ticking.mapValues(\.at), m.outline.count, m.plan)
        case .settings: _ = (m.typedPlace, m.keepDays, m.filtering, m.filterStrength, m.volume, m.habits, m.looksUpPlanes, m.getsLists, m.watchesMaps, m.longLive)
        }
    }
    @MainActor private func watch() { for t in Topic.allCases { watch(t) } }
    @MainActor private func watch(_ t: Topic) {
        withObservationTracking { look(at: t) } onChange: { [weak self] in
            // Asked again only a moment later: some of it changes many times a second.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { MainActor.assumeIsolated { guard let self else { return }; self.news.changed(t.rawValue); self.watch(t) } }
        }
    }
    @MainActor private func tick() {
        checked += 1
        if news.audience > 0 { news.tell(Pages(model: model).state()) }
        if checked % 2 == 0 { visitors.tidy() }
        // Whoever listened has closed the page. The receiver goes back to its work, and a recording stops.
        if model.playing != nil, Air.shared.audience.count == 0 {
            if let a = alone { if Date().timeIntervalSince(a) > 10 { alone = nil; model.stopPlaying() } } else { alone = Date() }
        } else { alone = nil }
    }

    // MARK: Answers

    private func onMain<T>(_ work: @MainActor () -> T) -> T { Thread.isMainThread ? MainActor.assumeIsolated(work) : DispatchQueue.main.sync { MainActor.assumeIsolated(work) } }

    func answer(_ r: Request) -> Response {
        if let no = door.refusal(r) { return no }
        if r.path == "/login" { return door.login(r) }
        if r.method == "POST" { return r.path == "/do" ? act(r) : .text("Nothing here", 404) }
        switch r.path {
        case "/events": return events(r)
        case "/listen": return listen()
        case "/sound", "/picture": return file(r)
        case "/last-minute": return lastMinute(r)
        case "/arriving.bmp": return arriving()
        case "/message.wav": return telegram(r)
        case _ where r.path.hasPrefix("/data/"): return data(String(r.path.dropFirst(6)), r.query).map(Response.json) ?? .text("Nothing here", 404)
        default: return Files.answer(r, token: door.token)
        }
    }

    private func act(_ r: Request) -> Response {
        guard let w = try? JSONDecoder().decode(Wish.self, from: r.body) else { return .text("This isn’t anything the page would send", 400) }
        return onMain {
            do {
                let out = try Actions(model: model, visitors: visitors).perform(w)
                news.tell(Pages(model: model).state())       // so that what was pressed looks pressed at once
                return .json(["ok": true, "answer": out])
            } catch Actions.Failure.impossible(let why) { return .json(["ok": false, "why": .text(why)]) } catch { return .text("This isn’t anything the page would send", 400) }
        }
    }

    private func data(_ name: String, _ q: [String: String]) -> JSON? {
        let query = String((q["q"] ?? "").prefix(200)), most = Int(q["most"] ?? "") ?? 300, from = q["from"].flatMap(UUID.init), distance = Distance(q["distance"]), page = q["page"] ?? ""
        // What takes longer is only collected on the main thread, and worked out here.
        let work: (() -> JSON)? = onMain {
            let p = Pages(model: model)
            func now(_ j: JSON) -> () -> JSON { { j } }
            switch name {
            case "state": return now(p.state())
            case "signals": return Choice(page).map { now(p.signals($0, query: query)) }
            case "dial": return Choice(page).map { now(p.dial($0)) }
            case "signal":
                let r = q["recording"].flatMap(UUID.init).flatMap { id in model.recordings.first { $0.id == id } }
                guard let s = p.find(q["id"]) else { return now(["gone": true]) }
                return now(p.detail(s, r))
            case "recordings": return now(p.recordings(page, query: query, distance: distance, from: from, most: most))
            case "frequencies": return now(p.frequencies(query: query, distance: distance))
            case "images": return now(p.images())
            case "messages": return p.messages(q)
            case "mesh": return now(p.mesh())
            case "diary": return now(p.diary(query: query, from: from, most: most))
            case "planes": return now(p.crafts(.planes))
            case "ships": return now(p.crafts(.ships))
            case "sky": return p.sky()
            case "sensors": return now(p.sensors())
            case "telegram": return now(p.message(of: q["id"] ?? ""))
            case "masts": return now(p.masts())
            case "beacons": return now(p.beacons(aircraft: q["aircraft"] != nil))
            case "today": return p.today()
            case "famous": return now(p.famous())
            case "antenna": return now(p.antenna(page))
            case "settings": return now(p.settings())
            case "explanations": return { Pages.explanations }
            default: return nil
            }
        }
        return work?()
    }

    /// Everything that changes, as it changes. While nobody has a page open, nothing is worked out.
    private func events(_ r: Request) -> Response {
        let who = String((r.query["who"] ?? "").prefix(40))
        return Response(type: "text/event-stream", headers: [("Cache-Control", "no-store"), ("X-Accel-Buffering", "no")], body: .stream { [self] send in
            let l = news.join()
            onMain { visitors.arrived(who); l.give(news.piece(Pages(model: model).state())) }
            while let d = l.next(within: 15) { guard send(d.isEmpty ? Data(": still here\n\n".utf8) : d) else { break } }
            news.leave(l)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.visitors.left(who) } }
        })
    }
    /// The sound and the waterfall of whatever plays.
    private func listen() -> Response {
        Response(type: "application/octet-stream", headers: [("Cache-Control", "no-store")], body: .stream { send in
            let l = Air.shared.join()
            defer { Air.shared.leave(l) }
            // An empty piece now and then shows whether anybody is still there.
            while let d = l.next(within: 5) { guard send(d.isEmpty ? Data([UInt8(ascii: "n"), 0, 0, 0]) : d) else { return } }
        })
    }

    // MARK: Files

    static let types = ["m4a": "audio/mp4", "flac": "audio/flac", "wav": "audio/wav", "png": "image/png"]
    /// A recording or a picture, by its number. What the browser sends never becomes part of a path.
    private func file(_ r: Request) -> Response {
        let found: (Recording, URL)? = onMain { r.query["id"].flatMap(UUID.init).flatMap { id in model.recordings.first { $0.id == id } }.map { ($0, model.file($0)) } }
        guard let (rec, url) = found else { return .text("This recording isn’t there any more", 404) }
        return serve(url, "RabbitSDR \(megahertz(rec.hz)) \(Self.stamp(rec.start))", r)
    }
    private func lastMinute(_ r: Request) -> Response {
        let found: (URL, String)? = onMain { Pages(model: model).find(r.query["id"]).flatMap { s in s.loop.map { (model.loopFile(s), "RabbitSDR \(megahertz(s.hz)) \(Self.stamp($0.recorded))") } } }
        guard let (url, name) = found else { return .text("This recording isn’t there any more", 404) }
        return serve(url, name, r)
    }
    private static func stamp(_ d: Date) -> String { let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d); return String(format: "%04d-%02d-%02d %02d-%02d-%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!) }
    private func serve(_ url: URL, _ name: String, _ r: Request) -> Response {
        let kind = url.pathExtension.lowercased()
        guard let type = Self.types[kind] else { return .text("Nothing here", 404) }
        return Response(type: type, headers: [("Cache-Control", "private, max-age=3600")] + (r.query["save"] != nil ? [("Content-Disposition", "attachment; filename=\"\(name).\(kind)\"")] : []), body: .file(url))
    }
    /// The picture that is just coming in, in the simplest format browsers know. Large ones are thinned out.
    private func arriving() -> Response {
        guard let p = onMain({ model.picture?.picture }), p.width > 0, p.height > 0, p.rgb.count >= p.width * p.height * 3 else { return .text("No picture", 404) }
        return Response(type: "image/bmp", headers: [("Cache-Control", "no-store")], body: .data(Self.bitmap(p)))
    }
    static func bitmap(_ p: Picture) -> Data {
        let by = max(1, (max(p.width, p.height) + 999) / 1_000), w = p.width / by, h = p.height / by, row = (3 * w + 3) / 4 * 4, size = 54 + row * h
        var d = Data("BM".utf8)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        put(UInt32(size)); put(UInt32(0)); put(UInt32(54)); put(UInt32(40)); put(Int32(w)); put(Int32(-h)); put(UInt16(1)); put(UInt16(24)); put(UInt32(0)); put(UInt32(row * h)); put(Int32(2_835)); put(Int32(2_835)); put(UInt32(0)); put(UInt32(0))
        var line = [UInt8](repeating: 0, count: row)
        for y in 0..<h {
            for x in 0..<w { let i = (y * by * p.width + x * by) * 3; line[3 * x] = p.rgb[i + 2]; line[3 * x + 1] = p.rgb[i + 1]; line[3 * x + 2] = p.rgb[i] }
            d.append(contentsOf: line)
        }
        return d
    }
    private func telegram(_ r: Request) -> Response {
        guard let t = onMain({ Pages(model: model).telegram(r.query["id"] ?? "") }) else { return .text("This message isn’t there any more", 404) }
        return Response(type: "audio/wav", headers: [("Cache-Control", "no-store")], body: .data(Replay.file(t, slowly: r.query["really"] == nil)))
    }
}

/// Tells the open pages what is new.
final class News: @unchecked Sendable {
    final class Listener {
        private let lock = NSCondition()
        private var waiting: Data?, isOver = false
        /// Only the newest counts: a page that is slow doesn't want to know what was.
        func give(_ d: Data) { lock.lock(); waiting = d; lock.signal(); lock.unlock() }
        func next(within seconds: Double) -> Data? {
            lock.lock(); defer { lock.unlock() }
            let limit = Date(timeIntervalSinceNow: seconds)
            while waiting == nil, !isOver { if !lock.wait(until: limit) { break } }
            if isOver { return nil }
            defer { waiting = nil }
            return waiting ?? Data()
        }
        func end() { lock.lock(); isOver = true; lock.signal(); lock.unlock() }
    }
    private let lock = NSLock()
    private var listeners: [ObjectIdentifier: Listener] = [:], counts: [String: Int] = [:], last = Data()
    /// Tells a page that loaded from an earlier run of the program that everything is different now.
    private let run = Guard.secret(8)

    var audience: Int { lock.withLock { listeners.count } }
    func join() -> Listener { let l = Listener(); lock.withLock { listeners[ObjectIdentifier(l)] = l }; return l }
    func leave(_ l: Listener) { lock.withLock { listeners[ObjectIdentifier(l)] = nil } }
    func endAll() { for l in lock.withLock({ Array(listeners.values) }) { l.end() } }
    func changed(_ topic: String) { lock.withLock { counts[topic, default: 0] += 1 } }

    func piece(_ state: JSON) -> Data {
        let all = lock.withLock { counts.sorted { $0.key < $1.key } }
        return Data("data: ".utf8) + state.with([("changed", .object(all.map { ($0.key, .number(Double($0.value))) })), ("run", .text(run))]).data + Data("\n\n".utf8)
    }
    func tell(_ state: JSON) {
        let d = piece(state)
        for l in lock.withLock({ () -> [Listener] in if d == last { return [] }; last = d; return Array(listeners.values) }) { l.give(d) }
    }
}
