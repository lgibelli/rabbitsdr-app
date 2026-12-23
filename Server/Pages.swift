import Foundation

// What each page of the browser shows, taken from the model. Times go out as numbers, and the browser writes them.

extension JSON {
    static func category(_ c: Category) -> JSON { .text(c.rawValue) }
    static func links(_ all: [(name: String, url: URL)]) -> JSON { JSON(all) { ["name": .text($0.name), "url": .text($0.url.absoluteString)] } }
    static func away(_ a: Craft.Away?) -> JSON { a.map { ["text": .text(kilometres($0.distance)), "km": JSON($0.distance), "to": .text(Compass.name($0.direction))] } ?? .null }
    static func pass(_ p: Pass?) -> JSON {
        p.map { ["satellite": .text($0.satellite), "rises": JSON($0.rises), "sets": JSON($0.sets), "top": JSON($0.top), "height": JSON($0.height.rounded()), "peak": .text($0.peak), "from": .text(Compass.name($0.from)), "to": .text(Compass.name($0.to))] } ?? .null
    }
    static func explanation(_ h: HowItWorks) -> JSON {
        ["name": .text(here(h.name)), "kind": .text(here(h.kind)), "idea": .text(here(h.idea)), "more": h.more.isEmpty ? .null : .text(here(h.more)), "title": .text(h.readingTitle), "reading": .text(here(h.reading)),
         "table": h.table.isEmpty ? .null : JSON(h.table) { ["what": .text($0.what), "value": .text($0.value)] }]
    }
}

/// The app's own texts speak of the Mac. This program runs on any computer. Never used on what came from the air.
func here(_ s: String) -> String {
    guard s.contains("Mac") || s.contains("macOS") else { return s }
    return [("Your Mac", "Your computer"), ("your Mac", "your computer"), ("This Mac", "This computer"), ("this Mac", "this computer"), ("The Mac", "The computer"), ("the Mac", "the computer")].reduce(s) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
}

extension AppModel.Playing {
    var json: JSON { switch self { case .live: ["kind": "live"]; case .loop: ["kind": "loop"]; case .recording(let id): ["kind": "recording", "id": .text(id.uuidString)] } }
}
extension Choice {
    /// The pages of the browser say which signals they mean by a name.
    init?(_ name: String) {
        switch name {
        case "everything": self = .all
        case "aircraft-talking": self = Choice(subject: .aircraft, beacons: false)
        case "aircraft-beacons": self = Choice(subject: .aircraft, beacons: true)
        default: guard let s = Subject(rawValue: name) else { return nil }; self = Choice(subject: s)
        }
    }
}
extension Job {
    /// The names for people have blanks in them.
    var key: String { "\(self)" }
    static func named(_ key: String) -> Job? { allCases.first { $0.key == key } }
}

@MainActor struct Pages {
    let model: AppModel

    // MARK: On every page

    /// What the frame around the pages shows. It goes to every browser whenever something in it changes.
    func state() -> JSON {
        let m = model, now = Date(), focus = m.focus, turns = m.turns.turns(until: now), counts = m.counts, here = m.subjectNow, on = m.turnedOn
        var mode: JSON = "off", tuned: JSON = .null
        switch m.mode { case .off: break; case .paused: mode = "paused"; case .scanning: mode = "scanning"; case .live(let t): mode = "live"; tuned = .text(t) }
        var why: String?
        if case .stopped(let w) = m.activity, !w.isEmpty { why = w }
        var spot: Double?
        switch m.activity { case .patrolling(let h), .following(let h, _): spot = h; default: break }
        // What the rabbit of the icon does, as on the Mac.
        var mood = "stop"
        if let p = m.playing, p != .live { mood = "playback" } else if case .live = m.mode { mood = "live" } else if case .scanning = m.mode {
            switch m.activity { case .recording, .following, .decoding: mood = "caught"; default: mood = "scan" }
        }
        let day = now.addingTimeInterval(-86_400)
        func badge(_ s: Subject) -> JSON {
            func number(_ n: Int) -> JSON { n == 0 ? .null : .number(Double(n)) }
            switch s {
            case .sensors: return number(m.sensors.count + m.cars.count)
            case .aircraft: return number(m.canHear(.planes) && m.isOn(.planes) ? m.inSight(.planes).count : counts[s] ?? 0)
            case .ships: return number(m.crafts(.ships).count)
            case .masts: return number(m.carriers.count)
            case .satellites: return .null
            case .people: return number(m.newConversations)
            case .data: return number(m.messages.count { $0.time >= day })
            case .images: return number(m.images.count)
            default: return number(counts[s] ?? 0)
            }
        }
        func turn(_ t: Turnable?) -> JSON { t.map { switch m.state($0) { case .on: "on"; case .off: "off"; case .cannot: "cannot" } } ?? .null }
        func row(_ s: Subject) -> JSON { ["page": .text(s.rawValue), "title": .text(s.title), "turn": turn(s.turnable), "here": .bool(s == here), "badge": badge(s)] }
        let groups: [JSON] = Distance.allCases.map { d in ["title": .text(d.title), "hint": .text(d.hint), "rows": JSON(Subject.all(d), row)] }
            + [["title": "Near and far", "rows": .list(Subject.all(nil).map(row) + [["page": "everything", "title": "All signals", "turn": turn(.sweep), "here": .bool(m.doing == .sweep)]])]]
        let marks = m.bookmarks.all.filter { ChatterPlan.talks($0.mode) && m.receiver.covers($0.hz) }.sorted { $0.hz < $1.hz }
        return [
            "now": JSON(now), "demo": .bool(m.isDemo), "running": .bool(m.running), "mode": mode, "mood": .text(mood), "tuned": tuned, "detail": .text(m.modeDetail), "why": JSON(why),
            "dial": .text(Dial.text(m.dial)), "meter": JSON(m.meter.map { $0.rounded() }), "firstSweep": .bool(m.firstSweep != nil),
            "receiver": .text(m.isDemo ? "Demo receiver" : m.receiver.rawValue), "kind": .text(m.receiver.rawValue), "preferred": .text(m.preferredReceiver?.rawValue ?? ""), "receivers": JSON(Receiver.allCases) { .text($0.rawValue) },
            "coverage": .text(m.receiver.coverage.map { String(format: "%g to %g", $0.lowerBound / 1e6, $0.upperBound / 1e6) }.joined(separator: " and ")),
            "turns": JSON(turns) { ["job": JSON($0.job?.key), "name": JSON($0.job?.rawValue), "from": JSON($0.from), "seconds": .number($0.seconds.rounded())] },
            "groups": .list(groups), "on": .number(Double(on.on)), "of": .number(Double(on.of)), "libraryNew": .number(Double(m.library.count { !$0.heard })),
            "nextPass": .pass(m.nextPass), "satellites": .bool(m.watchesSatellites),
            "focus": JSON(focus?.key), "stay": JSON(m.stay?.key), "doing": JSON(m.doing?.key), "second": .bool(m.hasSensorReceiver),
            "jobs": .object(Job.allCases.map { ($0.key, ["title": .text($0.rawValue), "noun": .text($0.noun), "on": .bool(m.isOn($0)), "can": .bool(m.canHear($0))]) }),
            "playing": playing(), "level": m.playing == .live ? ["snr": .number(Double(m.level.snr.rounded())), "open": .bool(m.level.open)] : .null,
            "canGoLive": .bool(m.canGoBackLive), "marks": JSON(marks) { ["name": .text($0.name ?? $0.title), "mhz": .text(megahertz($0.hz)), "hz": .number($0.hz)] }, "spot": JSON(spot), "scansMarks": .bool(m.scansMarks), "onlyMarks": .bool(m.plan.onlyMarks), "allMarks": .number(Double(m.bookmarks.all.count)),
            "records": .bool(m.recordsConversations), "asksToRecord": .bool(!m.isDemo && m.recordingChoice == nil),
            "asksLive": m.asksLive.map { ["mhz": .text(megahertz($0.hz))] } ?? .null, "opening": .bool(m.isOpening), "backToScanning": JSON(m.backToScanning), "longLive": .text(m.longLive.rawValue), "staysToday": .bool(m.staysLiveToday),
            "days": .number(Double(m.keepDays)), "error": JSON(m.storageError),
        ]
    }

    private func playing() -> JSON {
        guard let p = model.playing, let c = model.current else { return .null }
        return p.json.with([("signal", .text(c.id)), ("hz", .number(c.hz)), ("mhz", .text(megahertz(c.hz))), ("title", .text(c.isDABStation ? c.station ?? "A DAB station" : c.isByHand || c.title.isEmpty ? "Tuned by hand" : c.title)), ("about", JSON(c.isDABStation ? c.text ?? c.title : c.band)), ("dab", .bool(c.isDABStation)),
                            ("mode", .text(c.mode.rawValue)), ("way", .text(c.isDABStation ? "DAB+" : c.mode.title)), ("category", .category(c.category)), ("seconds", .number(model.playingSeconds)), ("progress", .number((model.progress * 1e4).rounded() / 1e4)), ("repeats", .bool(model.repeats)), ("all", .bool(model.playsAll)),
                            ("volume", JSON(model.volumeHere)), ("filters", .bool(model.isFiltering)), ("filter", .text(model.filteringHere.rawValue)), ("strength", .text(model.strengthHere.rawValue)), ("habit", .bool(model.habit != nil))])
    }

    // MARK: Signals

    func signal(_ s: Signal) -> JSON {
        let m = model, mark = m.bookmarks.at(s), use = m.usage(of: s)
        return ["id": .text(s.id), "hz": .number(s.hz), "mhz": .text(megahertz(s.hz)), "title": .text(m.title(of: s)), "name": .text(mark?.name ?? s.station ?? s.name), "category": .category(s.category), "mode": .text(s.mode.rawValue),
                "snr": .number(Double(Int(s.snr))), "seen": JSON(s.lastSeen), "bare": .bool(s.bare), "text": JSON(s.text?.onOneLine), "said": JSON(s.said), "morse": .bool(s.mode == .cw),
                "loop": s.loop.map { ["recorded": JSON($0.recorded), "seconds": .number($0.seconds)] } ?? .null, "playable": .bool(s.playable), "canPlay": .bool(m.canPlay(s)), "canOpen": .bool(m.canOpen(s)),
                "fm": .bool(s.isFMRadio), "dab": .bool(s.isDABStation), "away": .bool(s.isAway), "marked": .bool(mark != nil), "given": JSON(mark?.name), "strong": .bool(s.station != nil && s.mode == .wfm),
                "waits": .bool(s.playable && !s.bare && !s.category.isData && s.mode != .lrpt), "lost": .bool(s.isLost), "blocked": .bool(m.plan.blocks(s.hz)),
                "use": use.map { ["times": JSON($0.transmissions), "seconds": JSON($0.airtime), "since": JSON($0.counted ?? $0.since)] } ?? .null]
    }
    func find(_ id: String?) -> Signal? {
        guard let id else { return nil }
        return model.rows.first { $0.id == id } ?? model.signals.first { $0.id == id } ?? [model.current, model.picked].compactMap { $0 }.first { $0.id == id } ?? model.bookmarks.missing(from: model.signals).first { $0.id == id }
    }

    /// The list of a page. The search is that of one browser, so it's put back afterwards.
    func signals(_ c: Choice, query: String) -> JSON {
        asking(query) {
            let m = model, marked = m.bookmarked(c), shown = m.shown(c)
            return ["marked": JSON(marked, signal), "rows": JSON(marked.isEmpty ? shown : shown.filter { m.bookmarks.at($0) == nil }, signal), "unlisted": .number(Double(m.unlisted(c))), "weaker": .number(Double(m.weaker(c))),
                    "least": .number(Double(m.strengths[c.subject])), "any": .number(Double(Strengths.any)), "most": .number(Double(Strengths.most)), "all": .bool(m.showsAll), "sort": .text("\(m.sort)"), "sorts": JSON(AppModel.Sort.allCases) { ["key": .text("\($0)"), "title": .text($0.rawValue)] }]
        }
    }
    func asking<T>(_ query: String, distance: Distance? = nil, _ work: @MainActor () -> T) -> T {
        let before = (model.query, model.distance)
        if model.query != query { model.query = query }
        if model.distance != distance { model.distance = distance }
        defer { if model.query != before.0 { model.query = before.0 }; if model.distance != before.1 { model.distance = before.1 } }
        return work()
    }

    /// The map of the dial: two or three strips with the bands, the levels and the signals of a page.
    func dial(_ c: Choice) -> JSON {
        let m = model, all = [(m.hf, [5.0, 10, 15, 20, 25, 30]), (m.vhf, (m.uhf == nil ? [] : [60]) + [80, 100, 120, 140, 160, 180, 200, 220, 240, 260])] + (m.uhf.map { [($0, [432.0, 434, 436, 438, 440, 442, 444, 446, 448, 450])] } ?? [])
        let listed = m.listed(c), places = listed.map(\.hz)
        var at: Double?
        switch m.activity { case .sweeping(let hz), .recording(let hz, _), .listening(let hz), .patrolling(let hz), .following(let hz, _), .decoding(let hz, _): at = hz; default: break }
        return ["at": JSON(at), "strips": JSON(all.filter { s, _ in BandPlan.bands.contains { c.fits($0) && s.range.contains($0.range.lowerBound) } || places.contains { s.range.contains($0) } }) { s, marks in
            let w = c.window(in: s.range, signals: places), shown = w == s.range ? marks : Choice.marks(w), digits = Choice.decimals(shown), n = Double(Strip.columns)
            let first = max(0, Int(s.fraction(w.lowerBound) * n) - 1), last = min(Strip.columns - 1, Int(s.fraction(w.upperBound) * n) + 1)
            return ["from": .number(w.lowerBound), "to": .number(w.upperBound), "marks": JSON(shown) { ["hz": .number($0 * 1e6), "text": .text($0.formatted(.number.precision(.fractionLength(digits)).grouping(.never)))] },
                    "bands": JSON(BandPlan.bands.filter { s.range.contains($0.range.lowerBound) && $0.range.overlaps(w) }) { ["from": .number($0.range.lowerBound), "to": .number($0.range.upperBound), "category": .category($0.category), "on": .bool(c.fits($0))] },
                    "first": .number(s.range.lowerBound + (Double(first) + 0.5) / n * s.span), "step": .number(s.span / n), "levels": JSON(s.levels[first...last]) { .number(Double(($0 * 10).rounded() / 10)) },
                    "signals": JSON(listed.filter { w.contains($0.hz) }) { ["id": .text($0.id), "hz": .number($0.hz), "mhz": .text(megahertz($0.hz)), "name": .text($0.station ?? $0.title), "snr": .number(Double(Int($0.snr))), "category": .category($0.category), "faint": .bool($0.bare || Date().timeIntervalSince($0.lastSeen) > 1_800), "open": .bool(m.canOpen($0))] }]
        }]
    }

    /// The column about one signal, or about one of its recordings.
    func detail(_ s: Signal, _ r: Recording?) -> JSON {
        let m = model
        // The explanation goes by what was read here last, but only for the one picked.
        if m.picked?.id != s.id { m.pick(s) }
        let c = m.channel(of: s), use = m.usage(of: s), said = r == nil ? m.words(s) : r?.words?.text, decoded = decoded(s)
        let isRepeater = BandPlan.band(at: s.hz)?.isRepeaters == true || r?.tone != nil || r?.keys != nil || c.map { $0.isRepeater || $0.digital != nil } == true
        var out: [(String, JSON)] = [("signal", signal(s)), ("called", .text(m.name(of: s, in: r))), ("way", .text(s.way)), ("recording", r.map(recording) ?? .null), ("explains", .explanation(m.explanation(s))), ("savedLoop", .bool(m.savedLoop(s) != nil))]
        if let said, !said.isEmpty { out.append(("words", .text(said))) }
        else if let t = s.text, !t.isEmpty, s.ensemble == nil, decoded == nil, !isRepeater { out.append(("read", ["title": .text(s.mode == .wfm ? "What it sends as text" : "What was read"), "text": .text(s.mode == .cw ? t : t.onOneLine), "morse": .bool(s.mode == .cw)])) }
        if s.mode == .wfm, let a = s.about, let line = a.line(at: Date()) { out.append(("station", ["text": .text(here(line)), "urgent": .bool([.alarm, .traffic].contains(a.current(at: Date())))])) }
        if let decoded { out.append(("decoded", decoded)) }
        if isRepeater, let rows = repeater(c, r) { out.append(("repeater", rows)) }
        if s.isDABStation || s.band == Detector.dabBand { out.append(("block", block(s))) }
        // A piece of the dial with the signal in the middle of its neighbours.
        let most = s.hz > 30e6 ? 1.5e6 : 0.25e6, band = BandPlan.band(at: s.hz)?.range
        var range = s.hz - most / 2...s.hz + most / 2
        if let band { if band.upperBound - band.lowerBound > 2 * most { let low = min(max(band.lowerBound, s.hz - most), band.upperBound - 2 * most); range = low...low + 2 * most } else { range = band } }
        out.append(("dial", ["from": .number(range.lowerBound), "to": .number(range.upperBound), "band": .text(s.band), "near": JSON(m.listed(.all).filter { range.contains($0.hz) && $0.id != s.id }) { ["id": .text($0.id), "hz": .number($0.hz), "mhz": .text(megahertz($0.hz)), "snr": .number(Double(Int($0.snr))), "category": .category($0.category)] }]))
        let earlier = m.recordings(of: s).filter { $0.kind != .picture && $0.id != r?.id }
        out.append(("earlier", JSON(earlier.prefix(20), recording)))
        if let u = use, let n = u.transmissions, let t = u.airtime { out.append(("use", ["times": .number(Double(n)), "seconds": .number(t), "since": JSON(u.counted ?? u.since)])) }
        out.append(("mayBlock", .bool(use != nil || earlier.contains { $0.kind == .chatter })))
        if m.playing != nil, m.playing != .live, m.current?.id == s.id {
            out.append(("outline", JSON(Outline.fit(m.outline, 400)) { .number(Double(($0 * 100).rounded() / 100)) }))
        }
        return .object(out)
    }
    private func repeater(_ c: Channel?, _ r: Recording?) -> JSON? {
        let d = c?.digital
        var rows: [(String, String, Bool)] = []
        if let call = c?.call { rows.append(("Its call sign, in Morse code", "\(call)  \(Morse.written(call))", true)) }
        if let tone = r?.tone ?? c?.tone { rows.append(("Its low tone (CTCSS)", String(format: "%.1f Hz all the time, too low to notice", tone), false)) }
        if let d {
            rows.append(("Digital voice", d.kind.full + (d.repeater == true ? ", sent by a repeater" : d.repeater == false ? ", sent from radio to radio" : ""), false))
            if let v = d.colour { rows.append(("Colour code", "\(v), so radios set to another colour ignore it", false)) }
            if let v = d.via { rows.append(("Repeater", v, true)) }
            if let v = d.speaker { rows.append((d.kind == .dmr ? "Last speaker, as their radio calls them" : "Last speaker", v, true)) }
            if let v = d.radio { rows.append(("Number of their radio", "\(v)", false)) }
            if let v = d.talkgroup { rows.append(("Speaking to", "Talkgroup \(v): every radio set to it hears this, here and on repeaters linked to it", false)) }
            else if let v = d.callee { rows.append(("Speaking to", "The radio \(v) alone: a private call", false)) }
            if let v = d.slot { rows.append(("Turn (time slot)", "\(v) of 2: two conversations share the frequency, taking turns 30 thousandths of a second long", false)) }
            if let y = d.latitude, let x = d.longitude { rows.append(("Where their radio said it was", String(format: "%.4f° ", abs(y)) + (y >= 0 ? "N" : "S") + String(format: ", %.4f° ", abs(x)) + (x >= 0 ? "E" : "W"), false)) }
            if let v = d.note { rows.append(("Their text", v, false)) }
        }
        switch c?.ending {
        case .lingers(let s)?: rows.append(("How each turn ends", "The carrier stays on \(Channel.seconds(s)) after the voice stops, waiting for the next one to answer. A radio would stop at once.", false))
        case .stops?: rows.append(("How each turn ends", "The carrier stops as soon as the voice does, so people here talk radio to radio, without a repeater.", false))
        case nil: break
        }
        if let k = r?.keys { rows.append(("Keys pressed on a radio", k, false)) }
        guard !rows.isEmpty else { return nil }
        return ["title": .text(d.map { $0.repeater == false ? "What the radios sent besides the voice" : "What the repeater sent besides the voice" } ?? "What the repeater itself sent"),
                "rows": JSON(rows) { ["what": .text($0.0), "value": .text($0.1), "strong": .bool($0.2)] }]
    }
    private func block(_ s: Signal) -> JSON {
        let e = s.ensemble, own = s.dabStation
        return ["own": .bool(s.isDABStation), "title": .text(s.title), "name": JSON(e?.name), "count": .number(Double(e?.stations.count ?? (s.isDABStation ? 1 : 0))), "playing": JSON(s.isDABStation ? s.text : nil), "plus": JSON(own?.plus), "kbps": JSON(own?.kbps), "read": JSON(s.said),
                "stations": JSON(s.isDABStation ? [] : e?.stations ?? []) { ["name": JSON($0.name), "plus": JSON($0.plus), "kbps": JSON($0.kbps), "playing": JSON($0.nowPlaying)] }]
    }

    /// What a signal says, live or in its recording, for the drawing that suits it. Nil where there is nothing to decode.
    private func decoded(_ s: Signal) -> JSON? {
        let m = model, live = m.playing == .live && m.current?.id == s.id, mark = BandPlan.landmark(near: s.hz)
        let isTyped = mark?.isTyping == true || s.text.map(Typing.isLive) == true, isNavigation = s.mode == .am && s.category == .beacon && (108e6...118e6).contains(s.hz), around = m.messages(around: s)
        if live, let p = m.drawing(s) ?? m.picture.flatMap({ $0.signal == s.key ? $0.picture : nil }) { return ["kind": "picture", "picture": picture(p)] }
        if let g = m.guidance(s) {
            let sure = live || s.loop.map { s.isGuided(in: $0) } != false
            switch g {
            case .bearing(let d, let spread, let turn): return ["kind": "bearing", "degrees": .number(d), "spread": .number(spread), "side": .text(Compass.name(d)), "station": JSON(s.station), "north": JSON(turn.north) { JSON($0) }, "direction": JSON(turn.direction) { JSON($0) }, "measured": sure ? .null : JSON(s.guided), "older": .bool(!sure), "morse": JSON(s.station.map(Morse.written))]
            case .landing(let side, let tones): return ["kind": "landing", "side": .number(side), "left": .number(tones.x), "right": .number(tones.y), "station": JSON(s.station)]
            }
        }
        if isNavigation { return ["kind": "note", "title": .text(live ? "Measuring your direction" : "Your direction isn’t known yet"), "text": .text(live ? "It takes a few seconds if this is a beacon and strong enough. Electronics nearby can look like one in the list, but send nothing to measure." : "The app measures it while it receives the beacon, not from the recording. Press Tune In to try now. If nothing appears, it’s too weak, or not a beacon at all.")] }
        if mark?.isClock == true {
            guard let t = m.ticking[s.key], !t.state.rows.isEmpty else { return live ? ["kind": "note", "title": "Listening for the seconds", "text": "The first ones appear after five seconds."] : nil }
            return clock(t.state, at: t.at, TimeSignal.Station(hz: s.hz))
        }
        if mark?.teletype != nil || isTyped {
            guard live || !around.isEmpty else { return nil }
            let habit = switch mark?.teletype?.kind {
            case .navtex: "The stations take turns of ten minutes, so it may stay quiet until the next one in reach has its turn."
            case .weather: "The weather service sends nearly all the time."
            default: "Everybody within 3 kHz is read at once, each under their own frequency. Often nobody types for hours."
            }
            return ["kind": "typed", "live": .bool(live), "now": live ? JSON(s.text) : .null, "habit": .text(habit), "messages": JSON(around.prefix(40), message)]
        }
        if s.mode == .cw {
            if mark?.isNavy == true {
                return ["kind": "note", "title": .text(s.station != nil ? "This really is a navy’s transmitter" : "Checking what this is"),
                        "text": .text(s.station != nil ? "It has the rhythm they use to reach submarines, 200 bits a second. The messages are encrypted, so only the fleet can read them." : "Power supplies hum down here too. A navy’s transmitter gives itself away by its exact rhythm, which takes about half a minute to recognise.")]
            }
            if let t = s.text { return ["kind": "morse", "text": .text(t)] }
            return live ? ["kind": "note", "title": "Listening for Morse code", "text": "Letters appear here once the sender’s speed is clear, usually after ten seconds. A new line means a pause, often because the other one begins."] : nil
        }
        if s.mode == .lrpt, live {
            if let t = m.satellite, t.signal == s.key, Date().timeIntervalSince(t.at) < 30 {
                return t.state.frames == 0 ? ["kind": "note", "title": "A satellite is there, but too weak", "text": .text("The signal is at \(Int(t.state.quality.rounded())) dB; a picture needs about 5. It gets stronger as the satellite climbs. An antenna outdoors with a free view of the sky helps most.")]
                    : ["kind": "note", "title": "Receiving a picture", "text": "The first lines appear in a few seconds."]
            }
            return ["kind": "nosatellite", "next": .pass(m.passes(after: Date()).first { $0.rises > Date() })]
        }
        guard !around.isEmpty || live && (s.category.isData || mark?.isData == true || mark?.name.contains("packet") == true) else { return nil }
        let name = mark?.name ?? s.name
        let waiting = name == "WSPR" ? "Stations begin with every even minute and need almost two minutes. The first result comes after one full turn."
            : name.contains("FT8") || name.contains("FT4") ? "Stations take turns of \(name.contains("FT4") ? "7.5" : "15") seconds. The first result comes after one full turn."
            : name == "JS8" ? "Stations take turns of 15 seconds, or 10 or 30 at other speeds. A message appears when its last frame has come, one frame a turn."
            : name.hasPrefix("Weather maps") ? "A map appears here line by line, two lines a second." : name.contains("SSTV") ? "A picture appears here as soon as somebody sends one." : "Messages are short bursts. They appear here as they arrive."
        return ["kind": "messages", "waiting": .text(waiting), "count": .number(Double(around.count)), "messages": JSON(around.prefix(30), message), "under": .text(around.first?.kind == .acars ? Subject.aircraft.title : Subject.data.title)]
    }
    private func clock(_ t: TimeSignal.State, at: Date, _ station: TimeSignal.Station) -> JSON {
        let title = t.time.map { _ in "" } ?? (t.ticks > 6 ? "It ticks once a second" : "No ticking yet"), coded = station == .dcf77
        let detail: String
        if t.time != nil, let c = model.clock { detail = abs(c.ahead) < 2 ? "This computer agrees." : "This computer is \(Int(abs(c.ahead))) s \(c.ahead > 0 ? "ahead" : "behind")." }
        else if t.ticks <= 6 { detail = t.heard < 60 ? "Listening for \(t.heard) s." : "Nothing regular in \(t.heard / 60) min. It may be too weak here." }
        else if station == .rwm { detail = t.second == nil ? "Each column is one second. Waiting for the long pulse that begins a minute." : "The long pulse on the left begins the minute." }
        else if !coded { detail = "Each column is one second." }
        else { detail = t.second == nil ? "Looking for the start of a minute." : "The minute is found. The time follows when enough bits are certain." }
        return ["kind": "clock", "title": .text(title), "time": JSON(t.time), "detail": .text(detail), "at": JSON(at), "recorded": .bool(t.isRecorded), "second": JSON(t.second), "rows": JSON(t.rows.suffix(60)) { JSON($0) { .number(Double(($0 * 100).rounded() / 100)) } },
                "odds": coded || station == .rwm ? JSON(t.odds.suffix(60)) { .number(Double($0.rounded())) } : .null, "coded": .bool(coded),
                "parts": coded ? JSON(TimeSignal.parts) { ["name": .text($0.name), "from": .number(Double($0.from)), "to": .number(Double($0.check ?? $0.from + $0.weights.count - 1))] } : .null]
    }
    private func picture(_ p: Picture) -> JSON {
        let kind = p.mode == Fax.mode ? "map" : p.mode == Hell.mode ? "drawn" : "picture"
        return ["id": .text(p.id.uuidString), "mode": .text(p.mode), "width": .number(Double(p.width)), "height": .number(Double(p.height)), "progress": .number(p.progress), "note": JSON(p.note), "what": .text(kind)]
    }

    // MARK: Recordings

    func recording(_ r: Recording) -> JSON {
        ["id": .text(r.id.uuidString), "kind": .text(r.kind.rawValue), "hz": .number(r.hz), "mhz": .text(megahertz(r.hz)), "mode": .text(r.mode.rawValue), "title": .text(r.title), "note": JSON(r.note), "extras": JSON(r.extras), "category": .category(r.category),
         "start": JSON(r.start), "seconds": .number(r.seconds), "snr": .number(Double(Int(r.snr))), "saved": .bool(r.saved), "heard": .bool(r.heard), "words": JSON(r.words.flatMap { $0.text.isEmpty ? nil : $0.text }), "text": r.kind == .chatter ? .null : JSON(r.text?.onOneLine), "blocked": .bool(model.plan.blocks(r.hz)),
         "map": .bool(r.isMap)]
    }
    /// So many lines of a list go out at once at most.
    nonisolated static let longest = 2_000
    /// A long list comes in pieces, each beginning with the line that the page names, or with the newest. `before` are left out ahead of it.
    nonisolated static func piece<T: Identifiable>(_ all: [T], from: UUID?, most: Int) -> (rows: ArraySlice<T>, before: JSON) where T.ID == UUID {
        let at = from.flatMap { id in all.firstIndex { $0.id == id } } ?? 0
        return (all[at...].prefix(max(1, min(longest, most))), .number(Double(at)))
    }
    func recordings(_ page: String, query: String, distance: Distance?, from: UUID?, most: Int) -> JSON {
        asking(query, distance: distance) {
            let m = model, all = page == "library" ? m.library : page == "recordings" ? m.everything : m.conversations, marked = page == "library" ? m.bookmarked(.all) : [], unheard = all.filter { !$0.heard }, part = Self.piece(all, from: from, most: most)
            // Like new mail: the oldest not heard yet comes first.
            let sounds = all.filter { $0.kind != .picture }, first = sounds.last { !$0.heard } ?? sounds.last
            return ["count": .number(Double(all.count)), "new": .number(Double(unheard.count)), "first": JSON(first?.id.uuidString), "firstIsNew": .bool(first?.heard == false), "marked": JSON(marked, signal), "before": part.before, "rows": JSON(part.rows, recording),
                    "any": .bool(!m.chatter.isEmpty), "days": .number(Double(m.keepDays)), "plan": plan(), "counts": peopleCounts()]
        }
    }
    private func peopleCounts() -> JSON {
        ["conversations": .number(Double(model.conversations.count)), "signals": .number(Double(model.listed(Choice(subject: .people)).count)), "frequencies": .number(Double(model.usage.count)), "skipped": .number(Double(model.skipped.count { $0.why != .wanted }))]
    }
    private func plan() -> JSON {
        ["on": .bool(model.isOn(.voices)), "onlyMarks": .bool(model.plan.onlyMarks), "marks": .bool(!model.marks.isEmpty), "stays": .bool(model.plan.staysUntilOver), "places": JSON(ChatterPlan.Place.allCases) { ["key": .text("\($0)"), "name": .text($0.rawValue), "on": .bool(model.plan.places.contains($0))] }]
    }
    func frequencies(query: String, distance: Distance?) -> JSON {
        asking(query, distance: distance) {
            @MainActor func latest(_ hz: Double) -> JSON { model.latest(on: hz).map(recording) ?? .null }
            return ["order": .text("\(model.usageOrder)"), "orders": JSON(AppModel.Usage.Order.allCases) { ["key": .text("\($0)"), "title": .text($0.rawValue)] }, "counts": peopleCounts(), "days": .number(Double(model.keepDays)), "plan": plan(),
                    "rows": JSON(model.usage.prefix(300)) { ["hz": .number($0.hz), "mhz": .text(megahertz($0.hz)), "mode": .text($0.mode.rawValue), "name": .text($0.name), "times": .number(Double($0.times)), "seconds": .number($0.seconds), "last": JSON($0.last), "since": JSON($0.since), "category": .category(BandPlan.band(at: $0.hz)?.category ?? .other), "recording": latest($0.hz), "blocked": .bool(model.plan.blocks($0.hz))] },
                    "skipped": JSON(model.skipped) { ["hz": .number($0.hz), "mhz": .text(megahertz($0.hz)), "name": .text($0.name), "why": .text("\($0.why)"), "category": .category(BandPlan.band(at: $0.hz)?.category ?? .other), "recording": latest($0.hz)] }]
        }
    }
    func images() -> JSON {
        let m = model, now = m.incoming
        return ["now": now.map(picture) ?? .null, "nowIsSatellite": .bool(now != nil && m.picture?.signal == m.satellite?.signal), "signals": .number(Double(m.listed(Choice(subject: .images)).count)), "satelliteSignals": .number(Double(m.listed(Choice(subject: .satellites)).count)), "rows": JSON(m.images.prefix(200), recording),
                "next": .pass(m.passes(after: Date()).first { $0.rises > Date() }), "watches": .bool(m.watchesSatellites), "maps": .bool(m.watchesMaps && WeatherMaps.timetable != nil)]
    }

    // MARK: Messages

    func message(_ m: Message) -> JSON {
        ["id": .text(m.id.uuidString), "time": JSON(m.time), "kind": .text(m.kind.rawValue), "mhz": .text(String(format: "%.3f", m.hz / 1e6)), "line": .text(m.line), "text": .text(m.text), "meaning": .text(m.meaning), "snr": JSON(m.snr.map { $0.rounded() }), "long": .bool(m.isLong), "from": JSON(m.from),
         "calls": m.calls.isEmpty ? .null : JSON(m.calls.prefix(4)) { c in ["call": .text(c), "links": .links(CallSign.lookups(c).map { ($0.name, $0.url) })] },
         "weather": m.weather.isEmpty ? .null : JSON(m.weather) { w in ["title": .text(w.title), "groups": JSON(w.groups) { ["code": .text($0.code), "meaning": .text($0.meaning), "change": .bool($0.isChange), "inside": .bool($0.inChange)] }] }]
    }
    /// With thousands of messages the map takes a while to work out, so that happens away from the main thread.
    func messages(_ q: [String: String]) -> () -> JSON {
        let m = model, all = m.messages, counts = ["mesh": m.messages.count { $0.kind == .mesh }, "signals": m.listed(Choice(subject: .data)).count, "acars": m.messages.count { $0.kind == .acars }, "navtex": m.messages.count { $0.kind == .navtex }]
        // A kind that doesn't exist has no messages, rather than those of all kinds.
        let named = q["kind"], kind = named.flatMap(Message.Kind.init), band = q["band"] ?? "", only = q["only"] ?? "", most = Int(q["most"] ?? "") ?? 200, from = q["from"].flatMap(UUID.init)
        let start = ["quarter": 900.0, "hour": 3_600, "day": 86_400, "week": 7 * 86_400][q["span"] ?? ""].map { Date(timeIntervalSinceNow: -$0) } ?? .distantPast
        return { [self] in
            func name(_ m: Message) -> String { m.isBulletin || m.kind == .mesh ? m.kind.rawValue : BandPlan.band(at: m.hz)?.name ?? "" }
            func takesPart(_ c: String, _ m: Message) -> Bool { m.from == c || m.thing == c || m.exchange?.from == c || m.exchange?.to == c }
            let recent = all.filter { $0.time >= start && (named == nil || $0.kind == kind) }, names = recent.map(name)
            var list = band.isEmpty ? recent : zip(recent, names).filter { $0.1 == band }.map(\.0)
            var out: [(String, JSON)] = [("whole", .number(Double(all.count))), ("latest", JSON(all.first?.time)), ("counts", .object(counts.map { ($0.key, .number(Double($0.value))) }.sorted { $0.0 < $1.0 }))]
            if q["map"] != nil {
                let t = Traffic(all, since: start) { band.isEmpty || name($0) == band }
                out += [("bands", JSON(Set(names).sorted { $0.localizedStandardCompare($1) == .orderedAscending })), ("unplaced", .number(Double(t.unplaced))),
                        ("stations", JSON(t.stations.values.sorted { $0.call < $1.call }.prefix(3_000)) { s in
                            ["call": .text(s.call), "y": .number(s.latitude), "x": .number(s.longitude), "square": JSON(s.square), "country": s.country == nil ? .null : .text(CallSign.country(s.call) ?? "its country"), "heard": JSON(s.heard), "snr": JSON(s.snr.map { $0.rounded() }), "mhz": JSON(s.hz.map { String(format: "%.3f", $0 / 1e6) }),
                             "contacts": t.contacts[s.call].map { JSON($0.sorted().prefix(30).map { $0 }) } ?? .null, "links": .links(CallSign.lookups(s.call).map { ($0.name, $0.url) })]
                        }),
                        ("lines", JSON(t.links.prefix(400)) { ["a": .text($0.a), "b": .text($0.b), "last": JSON($0.last)] }), ("lineCount", .number(Double(t.links.count))),
                        ("flights", JSON(t.flights(list.prefix(60))) { ["id": .text($0.id.uuidString), "from": .text($0.from), "to": JSON($0.to), "text": .text($0.text)] })]
            }
            if !only.isEmpty { list = list.filter { takesPart(only, $0) } }
            let part = Self.piece(list, from: from, most: most)
            out += [("count", .number(Double(list.count))), ("before", part.before), ("rows", JSON(part.rows, message))]
            return .object(out)
        }
    }
    func mesh() -> JSON {
        let r = model.mesh, name = r.device?.name ?? "The radio"
        var state = "none", why: String?
        switch r.state { case .none: break; case .away: state = "away"; case .connecting: state = "connecting"; case .silent: state = "silent"; case .listening: state = "listening"; case .failed(let w): state = "failed"; why = w }
        return ["state": .text(state), "why": JSON(why), "name": .text(name), "chosen": .bool(r.device != nil), "devices": r.device == nil && !model.isDemo ? JSON(SerialDevice.connected) { ["path": .text($0.path), "name": .text($0.name)] } : .null,
                "radio": r.radio.map { ["name": .text($0.name), "mhz": .text(megahertz($0.hz)), "khz": .text(String(format: "%g", $0.width / 1_000)), "spreading": .number(Double($0.spreading))] } ?? .null, "packets": .number(Double(r.packets.count)), "last": JSON(r.packets.last),
                "stations": JSON(r.stations.prefix(1_000)) { s in
                    let away = s.latitude.flatMap { y in model.harbour.map { $0.away(y, s.longitude!) } }
                    return ["id": .text(s.id), "title": .text(s.title), "name": .text(s.name), "kind": .text(s.kind.title), "y": JSON(s.latitude), "x": JSON(s.longitude), "heard": JSON(s.heard), "snr": JSON(s.snr.map { $0.rounded() }), "rssi": JSON(s.rssi), "hops": JSON(s.hops), "way": JSON(s.way), "away": .away(away)]
                }, "from": JSON(model.harbour?.name)]
    }

    // MARK: Diary

    func diary(query: String, from: UUID?, most: Int) -> JSON {
        asking(query) {
            let list = model.diaryShown, part = Self.piece(list, from: from, most: most)
            return ["count": .number(Double(list.count)), "before": part.before, "rows": JSON(part.rows) { e in
                let from = model.origin(of: e)
                return ["id": .text(e.id.uuidString), "time": JSON(e.time), "kind": .text(e.kind.rawValue), "text": .text(e.text(from: from)), "details": JSON(e.details(from: from)), "mhz": .text(megahertz(e.hz)), "snr": e.snr.map { $0 == 0 ? .null : .number(Double(Int($0))) } ?? .null, "goal": .text(e.kind.goal), "job": .text(e.job.key), "jobTitle": .text(e.job.rawValue),
                        "links": model.isDemo ? .null : JSON(e.links) { ["name": .text($0.name), "url": .text($0.url.absoluteString)] }]
            }]
        }
    }

    // MARK: Planes and ships

    func craft(_ c: Craft) -> JSON {
        let quiet = AppModel.isQuiet(c), since = Date().timeIntervalSince(c.lastSeen)
        return ["id": .text(c.id), "title": .text(c.title), "kind": .text(c.kind.rawValue), "named": .bool(c.name != nil), "type": JSON(c.type), "y": JSON(c.latitude), "x": JSON(c.longitude), "height": JSON(c.height.map { $0.rounded() }), "ground": .bool(c.isOnGround), "speed": JSON(c.speed.map { $0.rounded() }), "course": JSON(c.course), "towards": JSON(c.course.map(Compass.name)), "climb": JSON(c.climb.map { ($0 * 10).rounded() / 10 }),
                "call": JSON(c.call), "destination": JSON(c.destination), "doing": JSON(c.doing), "way": JSON(c.way), "away": .away(c.away), "snr": .number(Double(Int(c.snr))), "seen": JSON(c.lastSeen), "messages": .number(Double(c.messages)), "quiet": .bool(quiet), "fresh": .bool(since < (c.kind == .plane ? 90 : 600)),
                "lost": c.isLost ? JSON(c.placed ?? Date(timeIntervalSince1970: 0)) : .null, "unread": c.kind == .plane && c.latitude == nil && c.unread > 0 ? .text("\(Craft.halves(true)) \(c.unread) \(c.unread == 1 ? "has" : "have") come through so far.") : .null,
                "track": c.track.count > 1 ? JSON(PlaneLog.unbroken(c.track)) { [.number(($0.0 * 1e5).rounded() / 1e5), .number(($0.1 * 1e5).rounded() / 1e5)] } : .null, "links": model.isDemo ? .null : .links(c.links), "facts": facts(c)]
    }
    private func facts(_ c: Craft) -> JSON {
        guard c.kind == .plane, !model.isDemo, let s = model.planeLookup.state(of: c) else { return .null }
        switch s {
        case .looking: return ["state": "looking"]
        case .unknown: return ["state": "unknown"]
        case .failed: return ["state": "failed"]
        case .found(let f): return ["state": "found", "type": JSON(f.type), "registration": JSON(f.registration), "owner": JSON(f.owner), "route": JSON(f.route?.line), "airports": JSON(f.route?.airports), "photo": f.photo.map { ["by": .text($0.photographer), "page": .text($0.page.absoluteString)] } ?? .null, "sources": JSON(f.sources.map { "\($0)" })]
        }
    }
    func crafts(_ t: Craft.Traffic) -> JSON {
        let all = model.crafts(t), last = model.lastHeard(t)
        return ["rows": JSON(all, craft), "why": .text(all.whyNowhere), "last": last.map { ["title": .text($0.title), "seen": JSON($0.lastSeen)] } ?? .null, "from": JSON(model.harbour?.name), "guessed": .bool(model.place?.name != nil && !model.isDemo && model.foundPlace == nil), "looksUp": .bool(model.looksUpPlanes),
                "counts": t == .planes ? ["map": .number(Double(model.inSight(.planes).count)), "talking": .number(Double(model.listed(Choice(subject: .aircraft, beacons: false)).count)), "texts": .number(Double(model.messages.count { $0.kind == .acars })), "beacons": .number(Double(model.listed(Choice(subject: .aircraft, beacons: true)).count))]
                    : ["map": .number(Double(all.count)), "talking": .number(Double(model.listed(Choice(subject: .ships)).count)), "warnings": .number(Double(model.messages.count { $0.kind == .navtex }))]]
    }

    // MARK: The sky

    func sky() -> () -> JSON {
        let sky = model.sky, place = model.place, now = Date(), passes = model.passes(after: now), covers = { [receiver = model.receiver] (hz: Double) in receiver.covers(hz) }
        let old = model.orbits.map(\.measured).min().flatMap { now.timeIntervalSince($0) > 30 * 86_400 ? $0 : nil }
        let more: [(String, JSON)] = [("place", JSON(place?.name)), ("known", .bool(place != nil)), ("demo", .bool(model.isDemo)), ("watches", .bool(model.watchesSatellites)), ("old", JSON(old)), ("weather", JSON(passes) { .pass($0) }),
                                      ("pictures", .number(Double(model.images.count { $0.category == .satellite }))), ("signals", .number(Double(model.listed(Choice(subject: .satellites)).count)))]
        return {
            guard let place else { return .object(more) }
            let rows = sky.map { f -> (Bool, Double, Date, JSON) in
                let v = f.view(from: place, now), next = f.passes(over: place, after: now).first { $0.sets > now }, s = f.satellite
                // Where it is over the next minutes, so that the browser can move it without asking.
                let way = stride(from: 0.0, through: 120, by: 10).map { f.view(from: place, now.addingTimeInterval($0)) }
                var arc: JSON = .null
                if let next { arc = JSON(stride(from: 0.0, through: 1, by: 1 / 24)) { k in let p = f.view(from: place, next.rises.addingTimeInterval(next.sets.timeIntervalSince(next.rises) * k)); return [.number(p.height.rounded()), .number(p.direction.rounded())] } }
                return (v.isUp, v.height, next?.rises ?? .distantFuture, ["id": .number(Double(f.id)), "name": .text(s.name), "about": .text(s.about), "weather": .bool(s.isWeather), "up": .bool(v.isUp), "way": JSON(way) { [.number(($0.height * 10).rounded() / 10), .number(($0.direction * 10).rounded() / 10), .number($0.distance.rounded())] }, "next": .pass(next), "arc": arc,
                    "sends": JSON(s.sends) { d in ["hz": .number(d.hz), "mhz": .text(String(format: "%.3f", d.hz / 1e6)), "what": .text(d.what), "mode": .text(d.mode.rawValue), "picture": .bool(d.mode == .lrpt), "covered": .bool(covers(d.hz)), "heard": v.isUp && abs(v.heard(d.hz) - d.hz) >= 100 ? .text(String(format: "%.3f", v.heard(d.hz) / 1e6)) : .null, "tune": .number(((v.isUp ? v.heard(d.hz) : d.hz) / 100).rounded() * 100), "comes": .bool(v.approach > 0)] }])
            }.sorted { a, b in a.0 != b.0 ? a.0 : a.0 ? a.1 > b.1 : a.2 < b.2 }
            return .object(more + [("at", JSON(now)), ("rows", .list(rows.map(\.3)))])
        }
    }

    // MARK: Sensors, masts and beacons

    func sensors() -> JSON {
        let m = model
        return ["listening": .bool(m.listeningForSensors), "airspy": .bool(!m.hasSensorReceiver && !m.isDemo && m.receiver == .airspy), "converted": .number(m.converted), "reaches": .bool(m.canReachSensors),
                "sensors": JSON(m.sensors.sorted { ($0.strengths.last ?? 0) > ($1.strengths.last ?? 0) }) { ["id": .text($0.id), "model": .text($0.reading.model), "temperature": .number($0.reading.temperature), "details": .text($0.reading.details), "strengths": JSON($0.strengths) { .number(Double(Int($0))) }, "seen": JSON($0.lastSeen), "message": .bool($0.telegram != nil)] },
                "cars": JSON(m.cars.sorted { $0.snr > $1.snr }) { c in ["id": .text(c.id), "make": .text(c.wheels.first?.tyre.make ?? ""), "gap": JSON(c.gap), "snr": .number(Double(Int(c.snr))), "seen": JSON(c.lastSeen), "wheels": JSON(c.wheels) { ["id": .text($0.id), "pressure": .number($0.tyre.pressure), "temperature": JSON($0.tyre.temperature), "snr": .number(Double(Int($0.snr))), "seen": JSON($0.lastSeen), "message": .bool($0.telegram != nil)] }] },
                "remotes": JSON(m.remotes.sorted { $0.lastSeen > $1.lastSeen }) { ["id": .text($0.id), "name": .text($0.name), "fixed": .bool($0.press.kind == .fixed), "bits": .number(Double($0.press.bits)), "chip": .text($0.press.chip), "mhz": .text(String(format: "%.2f", $0.hz / 1e6)), "snr": .number(Double(Int($0.snr))), "presses": .number(Double($0.presses)), "seen": JSON($0.lastSeen)] },
                "strangers": JSON(m.strangers.sorted { $0.lastSeen > $1.lastSeen }) { ["id": .text($0.id), "bits": $0.showsBits ? .text($0.bits) : .null, "same": .bool(!$0.showsBits && !$0.seen.isEmpty), "snr": .number(Double(Int($0.snr))), "times": .number(Double($0.times)), "seen": JSON($0.lastSeen)] }]
    }
    func telegram(_ id: String) -> Telegram? { model.sensors.first { $0.id == id }?.telegram ?? model.cars.flatMap(\.wheels).first { $0.id == id }?.telegram }
    func message(of id: String) -> JSON {
        guard let t = telegram(id) else { return .null }
        return ["explanation": .text(t.explanation), "opening": JSON(t.opening), "slowness": .number(t.slowness.rounded()), "bits": .text(t.bits.map(String.init).joined()), "start": .number(t.start), "edges": JSON(t.edges) { .number($0) }, "curve": JSON(t.curve) { .number(Double(($0 * 100).rounded() / 100)) }, "rate": .number(t.rate),
                "parts": JSON(t.parts) { p in ["name": .text(p.name), "from": .number(Double(p.bits.lowerBound)), "to": .number(Double(p.bits.upperBound)), "value": .text(p.value), "how": .text(p.how), "raw": .text(p.isHex ? t.digits(p).map(\.digit).joined() : "\(t.number(p))")] }]
    }
    func masts() -> JSON {
        ["measuring": .bool(model.doing == .masts), "sweeps": JSON(model.masts) { s in
            ["start": .number(s.start), "end": .number(s.end), "time": JSON(s.time), "title": .text(s.bands.map { String($0.name.prefix { $0 != "," }) }.joined(separator: " and ")), "levels": JSON(s.levels) { .number(Double(($0 * 10).rounded() / 10)) }, "bands": JSON(s.bands) { ["number": .number(Double($0.number)), "from": .number($0.range.lowerBound), "to": .number($0.range.upperBound)] },
             "carriers": JSON(s.carriers) { ["low": .number($0.low), "high": .number($0.high), "level": .number(Double($0.level)), "kind": .text("\($0.kind)"), "name": .text($0.name), "about": .text($0.about), "mhz": .text(String(format: "%.1f", $0.centre / 1e6)), "channel": JSON($0.channel.map(Masts.megahertz))] }]
        }]
    }
    func beacons(aircraft: Bool) -> JSON {
        let m = model, all = Beacons.places(m.signals, project: m.project).filter { ($0.kind == .aircraft) == aircraft }, listed = m.listed(aircraft ? Choice(subject: .aircraft, beacons: true) : Choice(subject: .beacons))
        let lines = listed.compactMap { s -> JSON? in
            guard case .bearing(let radial, _, _) = m.guidance(s) else { return nil }
            let b = all.first { b in b.hz.map { abs($0 - s.hz) < 500 } == true && b.id == s.station }
            guard let l = BeaconLine.of(s.station ?? megahertz(s.hz), radial: radial, beacon: b.map { Globe(latitude: $0.latitude, longitude: $0.longitude) }, you: m.place) else { return nil }
            return ["signal": .text(s.id), "name": .text(l.name), "anchored": .bool(l.isAnchored), "radial": .number(radial.rounded()), "heading": .number(l.heading.rounded()), "declination": .number((l.declination * 10).rounded() / 10), "points": JSON(l.points) { [.number($0.latitude), .number($0.longitude)] }]
        }
        let lost = !aircraft ? [] : listed.filter { $0.category == .beacon && $0.mode == .am && ($0.hz > 108e6 || $0.hz < 1.8e6) && $0.station.map { s in !all.contains { $0.id == s } } == true }.compactMap(\.station)
        return ["you": m.place.map { [.number($0.latitude), .number($0.longitude)] } ?? .null, "reach": .number(BeaconLine.reach), "lines": .list(lines), "lost": JSON(lost), "deaf": .bool(m.running && !m.receiver.covers(300_000) && !m.isDemo),
                "rows": JSON(all) { b in
                    let hz = b.place(covered: m.receiver.covers), s = hz.flatMap { m.signals.nearest(to: $0, b.mode) }
                    return ["id": .text(b.id), "kind": .text(b.kind.rawValue), "place": .text(b.place), "y": .number(b.latitude), "x": .number(b.longitude), "heard": JSON(b.heard), "age": JSON(b.age().map { "\($0)" }), "at": JSON(b.hz.map { megahertz($0) }), "snr": JSON(b.snr.map { $0.rounded() }), "message": .text(b.message), "dashes": JSON(b.dashes), "hz": JSON(hz), "mode": .text(b.mode.rawValue), "signal": JSON(s?.id), "loop": .bool(s?.loop != nil), "project": .bool(b.kind == .project), "about": .text(HowItWorks.of(b).name), "links": m.isDemo ? .null : .links(b.links)]
                }]
    }

    // MARK: Today

    /// The numbers behind the tiles. The browser makes the sentences.
    func today() -> () -> JSON {
        let m = model, now = Date(), hour = now.addingTimeInterval(-3_600), counts = m.counts
        func strongest(_ s: Subject) -> JSON { m.listed(Choice(subject: s)).filter { $0.playable && !$0.bare }.max { $0.snr < $1.snr }.map { ["id": .text($0.id), "station": JSON($0.station), "mhz": .text(megahertz($0.hz)), "text": JSON($0.text.map { String($0.onOneLine.prefix(60)) })] } ?? .null }
        func nearest(_ all: [Craft]) -> JSON { all.filter { $0.away != nil }.min { $0.sortDistance < $1.sortDistance }.map { ["title": .text($0.title), "away": .away($0.away)] } ?? .null }
        let s = m.sensors.max { $0.lastSeen < $1.lastSeen }, car = m.cars.max { $0.lastSeen < $1.lastSeen }, planes = m.inSight(.planes), ships = m.crafts(.ships), carriers = m.carriers, phones = carriers.filter { $0.kind == .lte }, best = phones.max { $0.level < $1.level }
        let picture = m.recordings.first { $0.kind == .picture && $0.category == .satellite }, images = m.images, people = m.recordings.filter { $0.kind == .chatter && !m.isHidden($0.hz) }, last = people.first
        let beacons = Beacons.places(m.signals, project: m.project).filter { $0.kind != .aircraft && $0.heard != nil }
        let on = m.famous.lazy.compactMap { f in f.onAir(now).first.flatMap { s in s.khz.map { $0 * 1e3 }.first(where: m.receiver.covers).map { (f, s, $0) } } }.first
        let next = on == nil ? m.famous.compactMap { f in f.next(after: now).map { (f, $0) } }.min { $0.1.starts < $1.1.starts } : nil
        let out: [(String, JSON)] = [
            ("counts", .object(Subject.allCases.map { ($0.rawValue, .number(Double(counts[$0] ?? 0))) })),
            ("sensor", s.map { ["id": .text($0.id), "temperature": .number($0.reading.temperature), "model": .text($0.reading.model), "seen": JSON($0.lastSeen)] } ?? .null), ("sensors", .number(Double(m.sensors.count))),
            ("car", car.map { ["softest": JSON($0.wheels.map(\.tyre.pressure).min()), "wheels": .number(Double($0.wheels.count)), "seen": JSON($0.lastSeen)] } ?? .null), ("cars", .number(Double(m.cars.count))),
            ("localRadio", strongest(.localRadio)), ("worldRadio", strongest(.worldRadio)), ("planes", .number(Double(planes.count))), ("plane", nearest(planes)), ("ships", .number(Double(ships.count))), ("ship", nearest(ships)),
            ("texts", .number(Double(m.messages.count { $0.kind == .acars && $0.time > hour }))),
            ("measured", .bool(!m.masts.isEmpty)), ("phones", .number(Double(phones.count))), ("carriers", .number(Double(carriers.count))), ("mast", best.map { ["mhz": .text(Masts.megahertz(($0.centre / 1e5).rounded() / 10)), "level": .number(Double(Int($0.level)))] } ?? .null),
            ("satellitePicture", picture.map(recording) ?? .null), ("beacons", .number(Double(beacons.count))), ("world", .number(Double(m.project.values.count { now.timeIntervalSince($0.at) < 2 * 3_600 }))), ("clock", m.clock.map { ["time": JSON($0.time), "ahead": .number($0.ahead)] } ?? .null),
            ("famousOn", on.map { ["name": .text($0.0.name), "what": .text($0.1.what), "mhz": .text(megahertz($0.2)), "hz": .number($0.2), "mode": .text($0.1.mode.rawValue)] } ?? .null), ("famousNext", next.map { ["name": .text($0.0.name), "what": .text($0.1.slot.what), "starts": JSON($0.1.starts)] } ?? .null),
            ("people", .number(Double(people.count))), ("peopleNew", .number(Double(people.count { !$0.heard }))), ("peopleFirst", JSON(people.last { !$0.heard }?.id.uuidString)), ("peopleLast", last.map(recording) ?? .null),
            ("images", .number(Double(images.count))), ("image", images.first.map(recording) ?? .null),
        ]
        let recent = m.messages.filter { $0.time >= hour }, place = m.place
        return {
            let far = place.flatMap { h in Traffic(recent, since: hour).stations.values.filter { $0.heard != nil }.map { h.away($0.latitude, $0.longitude).distance }.max() }
            return .object(out + [("messages", .number(Double(recent.count))), ("farthest", JSON(far.map(kilometres)))])
        }
    }

    // MARK: Reading

    /// The pages ask for some of them by a short name.
    private static let known: [(String, HowItWorks)] = [("reach", .reach), ("plan", .plan), ("planes", .planes), ("airband", .airband), ("acars", .acars), ("vor", .vor), ("ships", .ships), ("narrow", .narrow), ("navtex", .navtex), ("meshCore", .meshCore), ("ft8", .ft8), ("sstv", .sstv),
        ("orbits", .orbits), ("weatherSatellite", .weatherSatellite), ("thermometer", .thermometer), ("tyre", .tyre), ("remote", .remote), ("masts", .masts), ("beaconProject", .beaconProject), ("citizens", .citizens), ("radio", .radio), ("broadcast", .broadcast), ("unknown", .unknown), ("airportWeather", .airportWeather)]
    static let explanations: JSON = ["groups": JSON(HowItWorks.groups) { g in ["name": .text(g.name), "all": JSON(g.all) { .explanation($0) }] }, "names": .object(known.map { ($0.0, .text(here($0.1.name))) }),
                                     "modes": JSON(Mode.allCases.filter { $0 != .none }) { ["key": .text($0.rawValue), "title": .text($0.title)] },
                                     "filters": JSON(VoiceFilter.Use.allCases) { .text($0.rawValue) }, "strengths": JSON(VoiceFilter.Strength.allCases) { .text($0.rawValue) }]

    func famous() -> JSON {
        let now = Date(), m = model
        func heard(_ hz: Double) -> JSON { m.signals.filter { abs($0.hz - hz) < 300 && !$0.bare && (hz > 100_000 || $0.station != nil) }.max { $0.lastSeen < $1.lastSeen }.map { ["snr": .number(Double(Int($0.snr))), "seen": JSON($0.lastSeen)] } ?? .null }
        func place(_ hz: Double, _ mode: Mode, _ label: String) -> JSON { ["hz": .number(hz), "mhz": .text(megahertz(hz)), "mode": .text(mode.rawValue), "label": .text(label), "heard": heard(hz)] }
        return JSON(m.famous) { f in
            ["name": .text(f.name), "group": .text(f.group), "story": .text(here(f.story)), "advice": .text(here(f.advice(now))), "places": JSON(f.places) { place($0.hz, $0.mode, $0.label) },
             "now": JSON(f.onAir(now)) { s in ["what": .text(s.what), "places": JSON(s.khz) { place($0 * 1e3, s.mode, "") }] },
             "next": f.slots.isEmpty ? .null : f.next(after: now).map { ["what": .text($0.slot.what), "starts": JSON($0.starts), "where": .text($0.slot.khz.map { megahertz($0 * 1e3) }.joined(separator: " and "))] } ?? .null]
        }
    }
    func antenna(_ page: String) -> JSON {
        let a = model.antennaAdvice(for: Subject(rawValue: page))
        return ["stance": .text("\(a.stance)"), "title": .text(a.title), "why": .text(a.why), "short": .text(a.short)]
    }

    func settings() -> JSON {
        let m = model, sizes = m.sizes(), typed = m.typedPlace.trimmingCharacters(in: .whitespaces)
        return ["version": .text(appVersion), "place": .text(m.typedPlace), "city": JSON(m.place?.name), "placeIs": .text(typed.isEmpty ? "empty" : Globe(typed) != nil ? "known" : "unknown"), "preferred": .text(m.preferredReceiver?.rawValue ?? ""), "receivers": JSON(Receiver.allCases) { .text($0.rawValue) },
                "longLive": .text(m.longLive.rawValue), "staysToday": .bool(m.staysLiveToday), "maps": .bool(m.watchesMaps), "mapTimes": JSON(WeatherMaps.mainTimes) { JSON($0) }, "records": .bool(m.recordingChoice == true), "keepDays": .number(Double(m.keepDays)), "messageDays": .number(Double(AppModel.messageDays)),
                "library": .number(Double(sizes.saved)), "other": .number(Double(sizes.other)), "folder": .text(m.libraryFolder.path), "filter": .text(m.filtering.rawValue), "filters": JSON(VoiceFilter.Use.allCases) { .text($0.rawValue) }, "strength": .text(m.filterStrength.rawValue), "strengths": JSON(VoiceFilter.Strength.allCases) { .text($0.rawValue) },
                "volume": JSON(m.volume), "habits": .number(Double(m.habits.all.count)), "looksUp": .bool(m.looksUpPlanes), "lists": .bool(m.getsLists)]
    }
}
