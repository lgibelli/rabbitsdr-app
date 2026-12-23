import Foundation

/// Something the page wants done. Every value comes from outside, so each is checked before the model sees it.
struct Wish: Decodable {
    var act: String
    var id: String?, page: String?, query: String?, distance: String?, text: String?
    var hz: Double?, mode: String?, value: Double?, on: Bool?, all: Bool?

    /// Only frequencies there are.
    var place: Double? { hz.flatMap { $0.isFinite && (1_000...2_000_000_000).contains($0) ? $0 : nil } }
    var way: Mode? { mode.flatMap(Mode.init) }
    var words: String { String((text ?? "").prefix(200)) }
    var share: Double? { value.flatMap { $0.isFinite ? max(0, min(1, $0)) : nil } }
}
extension Distance { init?(_ s: String?) { switch s { case "sight": self = .sight; case "horizon": self = .horizon; default: return nil } } }

@MainActor struct Actions {
    let model: AppModel, visitors: Visitors
    private var pages: Pages { Pages(model: model) }

    enum Failure: Error { case unknown, impossible(String) }

    /// What the page gets back, if there is anything to say.
    func perform(_ w: Wish) throws -> JSON {
        let m = model
        func signal() throws -> Signal { guard let s = pages.find(w.id) else { throw Failure.impossible("This signal isn’t in the list any more.") }; return s }
        func recording() throws -> Recording { guard let id = w.id.flatMap(UUID.init), let r = m.recordings.first(where: { $0.id == id }) else { throw Failure.impossible("This recording isn’t there any more.") }; return r }
        func hz() throws -> Double { guard let v = w.place else { throw Failure.impossible("This is no frequency.") }; return v }
        func on() throws -> Bool { guard let v = w.on else { throw Failure.unknown }; return v }
        func job() throws -> Job { guard let j = w.id.flatMap(Job.named) else { throw Failure.unknown }; return j }
        /// What follows at the end of a recording depends on the page it was started on.
        func context() { m.page = w.page == "library" ? .library : w.page == "recordings" ? .recordings : .now; m.query = String((w.query ?? "").prefix(200)); m.distance = Distance(w.distance) }

        switch w.act {
        // MARK: The receiver
        case "start": m.start()
        case "demo": m.start(demo: true)
        case "power": m.toggleReceiver()
        case "pause": m.togglePause()
        case "receiver": m.preferredReceiver = Receiver(rawValue: w.words)
        case "row":
            guard let t = w.id == "everything" ? .sweep : w.id.flatMap(Subject.init(rawValue:))?.turnable else { throw Failure.unknown }
            // Recording has to be chosen first, which the page asks for. Choosing it may have switched the row on already.
            if w.all == true { m.chooseRecording(true); m.turn(t, on: true) } else if !m.flip(t) { return ["asks": true] }
        case "rows": m.turnAll(on: try on())
        case "job": m.turn(try job(), on: try on())
        case "stay": m.stay(with: try job())
        case "turns": m.takeTurns()
        case "scan": if m.playing == .live { m.stopPlaying() }; if m.scansMarks { m.stopScanningMarks() }
        case "bookmarks":
            if m.playing == .live { m.stopPlaying() }
            if w.all == true { m.chooseRecording(true) }
            guard m.recordsConversations else { return ["asks": true] }
            m.scanMarks()
        case "everywhere": m.plan.onlyMarks = false
        case "records": m.chooseRecording(try on())
        case "visit": visitors.visit(w.page ?? "", w.id.flatMap(Job.named))

        // MARK: Listening live
        case "live": m.goBackLive()
        case "listen":
            let v = try hz()
            guard m.canListen(hz: v) else { throw Failure.impossible(m.running ? "The \(m.receiver.rawValue) hears \(m.receiver.coverage.map { String(format: "%g to %g", $0.lowerBound / 1e6, $0.upperBound / 1e6) }.joined(separator: " and ")) MHz." : "The receiver is off.") }
            m.listen(hz: v, mode: w.way)
        case "tune":
            let s = try signal()
            guard m.running else { throw Failure.impossible("The receiver is off.") }
            m.listen(s)
        case "goLive":
            guard let s = m.asksLive else { return .null }
            m.goLive(s, warnAgain: w.on != true)
        case "stayScanning": m.stayScanning(warnAgain: w.on != true)
        case "longLive":
            switch w.id { case "always": m.answerLongLive(.always); case "thisTime": m.answerLongLive(.thisTime); case "today": m.answerLongLive(.today); case "never": m.answerLongLive(.never); default: throw Failure.unknown }

        // MARK: Playing
        case "open": let s = try signal(); context(); m.open(s)
        case "playLoop": let s = try signal(); context(); m.playLoop(s)
        case "play":
            let r = try recording()
            context()
            m.play(r, all: w.all == true)
        case "next": m.playNext((w.value ?? 1) < 0 ? -1 : 1)
        case "stop": m.stopPlaying()
        case "seek": if let v = w.share { m.progress = v }
        case "repeat": m.chooseRepeat(try on())
        case "volumeHere": if let v = w.share { m.volumeHere = Float(v) }
        case "filterHere": if let f = VoiceFilter.Use(rawValue: w.words) { m.filteringHere = f }
        case "strengthHere": if let s = VoiceFilter.Strength(rawValue: w.words) { m.strengthHere = s }
        case "forgetHere": m.forgetHabit()

        // MARK: Keeping
        case "save": m.save(try recording(), try on(), note: w.text.map { String($0.prefix(500)) })
        case "saveLoop": m.saveLoop(try signal())
        case "delete": m.delete(try recording())
        case "heard": m.mark([try recording()], heard: try on())
        case "allHeard": pages.asking(String((w.query ?? "").prefix(200)), distance: Distance(w.distance)) { m.mark(w.page == "library" ? m.library : w.page == "recordings" ? m.everything : m.conversations, heard: true) }
        case "block": m.block(try hz(), w.words)
        case "unblock": m.unblock(try hz())
        case "want": m.want(try hz())
        case "unwant": m.unwant(try hz())
        case "bookmark": m.bookmark(try signal(), try on())
        case "rename": m.rename(try signal(), w.words)

        // MARK: Lists
        case "sort": guard let s = AppModel.Sort.allCases.first(where: { "\($0)" == w.words }) else { throw Failure.unknown }; m.sort = s
        case "order": guard let o = AppModel.Usage.Order.allCases.first(where: { "\($0)" == w.words }) else { throw Failure.unknown }; m.usageOrder = o
        case "showsAll": m.showsAll = try on()
        case "least":
            guard let c = Choice(w.page ?? ""), let v = w.value, v.isFinite else { throw Failure.unknown }
            m.strengths[c.subject] = Int(max(Double(Strengths.any), min(Double(Strengths.most), v)).rounded())
        case "diary": return try go(w)

        // MARK: Where to listen
        case "onlyMarks": m.plan.onlyMarks = try on()
        case "stays": m.plan.staysUntilOver = try on()
        case "listenAt":
            guard let p = ChatterPlan.Place.allCases.first(where: { "\($0)" == w.id }) else { throw Failure.unknown }
            if try on() { m.plan.places.insert(p) } else { m.plan.places.remove(p) }

        // MARK: Settings
        case "place": m.typedPlace = w.words
        case "keepDays":
            // Fewer days delete recordings, so this is never guessed.
            guard let v = w.value, (1...90).contains(v), v == v.rounded() else { throw Failure.impossible("Recordings can be kept for 1 to 90 days.") }
            m.keepDays = Int(v)
        case "afterLive": guard let l = AppModel.LongLive(rawValue: w.words) else { throw Failure.unknown }; m.longLive = l
        case "maps": m.watchesMaps = try on()
        case "satellites": m.turn(.pictures, on: try on())
        case "lists": m.getsLists = try on()
        case "lookUps": m.looksUpPlanes = try on()
        case "lookUp": if m.looksUpPlanes, !m.isDemo, let c = m.crafts.first(where: { $0.id == w.id }) { m.planeLookup.lookUp(c) }
        case "filter": if let f = VoiceFilter.Use(rawValue: w.words) { m.filtering = f }
        case "strength": if let s = VoiceFilter.Strength(rawValue: w.words) { m.filterStrength = s }
        case "volume": if let v = w.share { m.volume = Float(v) }
        case "forgetHabits": m.forgetHabits()
        case "converted": if let v = w.value, v.isFinite, (0...2_000).contains(v) { m.converted = v }
        case "errorRead": m.storageError = nil
        case "mesh": guard let d = SerialDevice.connected.first(where: { $0.path == w.id }) else { throw Failure.impossible("This radio isn’t plugged in any more.") }; m.mesh.choose(d)
        case "meshOff": m.mesh.disconnect()
        default: throw Failure.unknown
        }
        return .null
    }

    /// A line of the diary leads to the page that shows more. Which one that is, the model knows.
    private func go(_ w: Wish) throws -> JSON {
        let m = model
        guard let id = w.id.flatMap(UUID.init), let e = m.diary.first(where: { $0.id == id }) else { throw Failure.impossible("This line isn’t there any more.") }
        m.open(e)
        defer { m.arrive(e.kind); m.page = .now }
        guard case .subject(let s)? = m.page else { return .null }
        var part: JSON = .null, chosen: JSON = .text(e.about)
        switch e.kind {
        case .plane, .ship: part = "map"
        case .message: part = e.about.hasPrefix("ACARS") ? "texts" : e.about.hasPrefix("MeshCore ") ? "mesh" : "messages"
        case .beacon: part = s == .aircraft ? "beacons" : .null
        case .voice: part = "conversations"
        case .morse, .station: part = s == .people ? "signals" : .null; chosen = .null
        case .picture: part = "pictures"
        case .tyre: chosen = JSON(m.cars.first { $0.id == e.about }?.wheels.first?.id)
        case .thermometer, .remote: break
        }
        return ["page": .text(s.rawValue), "part": part, "chosen": chosen, "signal": JSON(m.picked?.id), "recording": e.kind == .voice ? JSON(m.pickedRecording?.id.uuidString) : .null, "plays": .bool(m.playing != nil)]
    }
}

/// Who has which page open. Some pages keep the receiver for what they show, as long as somebody looks at them.
@MainActor final class Visitors {
    private let model: AppModel
    private var here: [String: (job: Job?, at: Int)] = [:], gone: [String: Date] = [:], count = 0, now: Job?
    /// How many connections for news a page has open. After a break the new one may come before the old one is given up.
    private var streams: [String: Int] = [:]
    init(_ model: AppModel) { self.model = model }

    func visit(_ who: String, _ job: Job?) {
        guard (1...40).contains(who.utf8.count), here[who] != nil || here.count < 200 else { return }
        count += 1
        here[who] = (job, count); gone[who] = nil
        settle()
    }
    func arrived(_ who: String) { streams[who, default: 0] += 1; gone[who] = nil }
    /// A page that loads again comes back in a moment.
    func left(_ who: String) {
        let still = (streams[who] ?? 1) - 1
        streams[who] = still > 0 ? still : nil
        if still <= 0, here[who] != nil { gone[who] = Date() }
    }
    func tidy(at time: Date = Date()) {
        for (who, t) in gone where time.timeIntervalSince(t) > 5 { gone[who] = nil; here[who] = nil }
        settle()
    }
    /// The page opened last decides.
    private func settle() {
        let next = here.values.filter { $0.job != nil }.max { $0.at < $1.at }?.job
        guard next != now else { return }
        if let next { model.visit(next) } else if let now { model.leave(now) }
        now = next
    }
}
