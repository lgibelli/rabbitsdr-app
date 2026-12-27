import Accelerate
import Foundation

/// Drives the receiver: sweeps everything it can hear, follows conversations, reads digital modes, goes back
/// to record the rest, and drops all that the moment the user wants to listen to something.
final class Scanner {
    /// What it reads somewhere, in the words that follow “Reading”.
    enum Reading: String {
        case ft8 = "FT8", ft8AndJS8 = "FT8 and JS8", wspr = "WSPR", aprs = "APRS", acars = "ACARS", typing = "what somebody types", navtex = "safety messages for ships", teletype = "the weather service’s teletype"
        case satellite = "a weather satellite", map = "a weather map", dab = "DAB station names"
        case longWaves = "very long waves", project = "international beacons", names = "beacon names"

        var job: Job {
            switch self {
            case .ft8, .ft8AndJS8, .wspr, .aprs, .acars, .typing, .navtex, .teletype: .messages
            case .satellite, .map: .pictures
            case .dab: .stations
            case .longWaves, .project, .names: .beacons
            }
        }
    }
    enum Activity: Equatable {
        case sweeping(Double), recording(Double, Int), listening(Double), sensors, crafts(Craft.Traffic), paused, idle, stopped(String)
        case patrolling(Double), following(Double, Int), decoding(Double, Reading)
        /// A short turn for sensors, planes or ships, before it goes on to something else.
        case turn(Job)
        /// A decoder outside the app gets what is received here.
        case outside(Double)
    }
    struct Callbacks {
        var activity: (Activity, _ firstSweep: Double?) -> Void = { _, _ in }
        var signals: ([Signal]) -> Void = { _ in }
        var strip: (_ centre: Double, _ spectrum: [Float], _ floor: Float) -> Void = { _, _, _ in }
        var waterfall: (_ centre: Double, _ spectrum: [Float], _ floor: Float) -> Void = { _, _, _ in }
        var audio: ([Float]) -> Void = { _ in }
        var level: (_ snr: Float, _ open: Bool) -> Void = { _, _ in }
        var burst: (Burst) -> Void = { _ in }
        var tyre: (TyreCatcher.Heard) -> Void = { _ in }
        var decoded: (Signal, Decoded) -> Void = { _, _ in }
        var channels: ([Channel]) -> Void = { _ in }
        var crafts: ([Craft]) -> Void = { _ in }
        /// What phone masts send, one range after the other as each is measured.
        var masts: (Masts.Sweep) -> Void = { _ in }
        var outside: (OutsideDecoder.Event, _ session: Int) -> Void = { _, _ in }
    }

    static let step = 2 * Detector.usable
    /// The first window reaches below long wave, where receivers of this kind can't be centred.
    static let windows: [Double] = [160_000] + Array(stride(from: 360_000, to: 31_000_000, by: step)).filter { $0 + 300_000 <= 31_000_000 }
        + Array(stride(from: 60_300_000, to: 260_000_000, by: step)).filter { $0 + 300_000 <= 260_000_000 }
    /// What only some receivers reach: the 6 m and 70 cm ham bands, walkie-talkies and small gadgets. Sweeping all the
    /// gigahertz in between would take half an hour.
    static let extraWindows: [Double] = [(50_300_000.0, 51_500_000.0), (430_300_000, 439_900_000), (446_100_000, 446_100_000), (863_300_000, 869_900_000)]
        .flatMap { Array(stride(from: $0.0, through: $0.1, by: step)) }
    static func windows(for source: RadioSource) -> [Double] { windows.filter(source.reaches) + (source is DemoSource ? [] : extraWindows.filter(source.reaches)) }
    let windows: [Double]

    private let source: RadioSource
    private let loops: LoopStore
    private let recordings: RecordingStore?
    private let callbacks: Callbacks
    private let fft = Spectrum()
    private let lock = NSCondition()
    /// What somebody listens to live. `service` is the station, for a DAB block.
    private var target: (hz: Double, mode: Mode, service: UInt32?)?
    private var targetChanged = false
    // A changed schedule also interrupts a long conversation or decode.
    private var scheduleChanged = false
    private var isPaused = false, isStopped = false, wantsSensors = false, converted: Double?, one: Homing?, wantsCrafts: Craft.Traffic?, wantsOutside: (decoder: OutsideDecoder, session: Int)?

    private var signals: [String: Signal] = [:]
    private var floors: [Double: Float] = [:]
    private var next = 0, swept = 0
    private var visits = Visits()
    /// Loops come back from another queue and are merged in by the scanner's own thread.
    private var finished: [(String, Signal.Loop)] = []
    /// Decoders may answer from other queues too.
    private var inbox: [(Signal, Decoded)] = []
    private var plan: ChatterPlan
    private var channels: [Int: Channel] = [:]

    init(source: RadioSource, loops: LoopStore, recordings: RecordingStore? = nil, known: [Signal] = [], channels: [Channel] = [], plan: ChatterPlan = .init(), keepsTalk: Bool = false, skipFirstSweep: Bool = false, callbacks: Callbacks) {
        self.source = source
        self.keepsTalk = keepsTalk
        windows = Self.windows(for: source)
        WeatherMaps.isDemo = source is DemoSource
        // In tests the demo runs faster than any timetable.
        if let demo = source as? DemoSource { findMap = { demo.realtime ? DemoData.mapSlot(at: $0) : nil } }
        self.loops = loops
        self.recordings = recordings
        self.callbacks = callbacks
        self.plan = plan
        if skipFirstSweep { swept = windows.count }
        for s in known { signals[s.id] = s }
        for c in channels { self.channels[c.id] = c }
    }
    private var passes: [ClosedRange<Date>]?
    /// When weather satellites are in the sky. Without that, the receiver interrupts long conversations to look for them.
    func expect(_ p: [ClosedRange<Date>]?) { lock.withLock { passes = p } }
    private var maybeSatellite: Bool { let now = Date(); return lock.withLock { wantsSatellites && passes?.contains { $0.contains(now) } ?? true } }
    private var prefersDigital = false
    func prefer(digital on: Bool) { lock.withLock { if prefersDigital != on { prefersDigital = on; scheduleChanged = true } } }
    private var jobs: Set<Job> = [.sweep, .voices, .messages, .beacons, .stations, .pictures]
    /// What it takes turns between. `hz` is where a converter puts the sensors.
    func share(_ j: Set<Job>, converted hz: Double? = nil) {
        lock.withLock {
            if jobs != j || converted != hz { scheduleChanged = true }
            jobs = j
            converted = hz
        }
    }
    private var canSweep: Bool { wantedJobs.contains(.sweep) }
    private var canPatrol: Bool { wantedJobs.contains(.voices) && mayKeepTalk }
    private var canWatchSatellites: Bool { lock.withLock { wantsSatellites && jobs.contains(.pictures) } }
    private var wantedJobs: Set<Job> { lock.withLock { jobs } }
    func follow(_ new: ChatterPlan) { lock.withLock { plan = new } }
    private var currentPlan: ChatterPlan { lock.withLock { plan } }
    /// Whether the user chose to keep conversations. Until then no sound of a signal where people may talk is kept, whatever
    /// the plan or the jobs say: not by the patrol, not by the visits, not from listening live. It starts as no.
    private var keepsTalk: Bool
    func allowTalk(_ on: Bool) { lock.withLock { if keepsTalk != on { keepsTalk = on; scheduleChanged = true } } }
    private var mayKeepTalk: Bool { lock.withLock { keepsTalk } }

    private let ended = DispatchSemaphore(value: 0)
    func start() {
        let t = Thread { [self] in run(); source.close(); ended.signal() }
        t.qualityOfService = .userInitiated
        t.stackSize = 4 << 20
        t.start()
    }
    /// Whoever wants to hear something doesn't want a pause any more.
    func listen(_ hz: Double, _ mode: Mode, service: UInt32? = nil) { lock.withLock { target = (hz, mode, service); wantsSensors = false; wantsCrafts = nil; wantsOutside = nil; targetChanged = true; isPaused = false; lock.signal() } }
    /// Also called when a recording begins to play. Then nobody was listening live, and whatever goes on isn't interrupted.
    func stopListening() { lock.withLock { if target != nil { target = nil; targetChanged = true } } }
    /// Stay where the sensors are until told otherwise, and perhaps look for one in particular.
    func listenForSensors(_ on: Bool, converted hz: Double? = nil, for one: Homing? = nil) {
        lock.withLock { wantsSensors = on; if on { converted = hz }; self.one = one; if on { target = nil; wantsCrafts = nil; wantsOutside = nil }; targetChanged = true }
    }
    /// Stay with the planes or the ships until told otherwise.
    func watch(_ crafts: Craft.Traffic?) {
        lock.withLock { wantsCrafts = crafts; if crafts != nil { target = nil; wantsSensors = false; wantsOutside = nil }; targetChanged = true }
    }
    /// Stay at that frequency for a decoder outside the app, until told otherwise.
    /// What comes of it is told together with `session`.
    func hand(to d: OutsideDecoder?, session: Int = 0) {
        lock.withLock { wantsOutside = d.map { ($0, session) }; if d != nil { target = nil; wantsSensors = false; wantsCrafts = nil }; targetChanged = true }
    }
    func pause(_ on: Bool) { lock.withLock { isPaused = on; targetChanged = true; lock.signal() } }
    func stop() { lock.withLock { isStopped = true; lock.signal() }; source.interrupt() }
    /// After `stop`, until a conversation that was going on is handed over and the receiver is free for others, but not for ever.
    /// Nothing here waits for the main thread, so that one may wait.
    func wait(atMost seconds: Double) { if ended.wait(timeout: .now() + seconds) == .success { ended.signal() } }

    private var interrupted: Bool { lock.withLock { isStopped || isPaused || scheduleChanged || wantsSensors || wantsCrafts != nil || wantsOutside != nil || target != nil } }

    private func run() {
        var sincePublish = Date.distantPast
        while true {
            let (stopped, paused, wanted, sensors, crafts, outside) = lock.withLock {
                targetChanged = false
                scheduleChanged = false
                return (isStopped, isPaused, target, wantsSensors, wantsCrafts, wantsOutside)
            }
            if stopped { mergeFinishedLoops(); return }
            if paused {
                callbacks.activity(.paused, nil)
                lock.withLock {
                    while isPaused && !isStopped { lock.wait() }
                }
                continue
            }
            mergeFinishedLoops()
            if Date().timeIntervalSince(sincePublish) > 0.4 { publish(); sincePublish = Date() }
            var ok = true
            if let wanted {
                ok = wanted.mode == .dab ? liveDAB(wanted.hz, wanted.service) : live(wanted.hz, wanted.mode)
            } else if sensors {
                ok = watchSensors()
            } else if let crafts {
                callbacks.activity(.crafts(crafts), nil)
                ok = CraftWatch.run(source, crafts, until: { lock.withLock { targetChanged || isPaused || isStopped } }, tell: callbacks.crafts)
                // Where this receiver can't go, there is nothing to stay for. If only the tuning failed, it's tried again.
                if ok, !source.covers(crafts == .planes ? ModeS.hz : CraftWatch.sea) { lock.withLock { if !targetChanged, !isStopped { wantsCrafts = nil } } }
            } else if let outside {
                ok = handOver(outside.decoder, outside.session)
            } else if swept < windows.count, canSweep {
                ok = sweepNext()          // the first pass over everything comes before any recording
            } else {
                let began = Date()
                ok = oneRound()
                // For example, only satellites are wanted and none is due yet.
                if ok, !interrupted, Date().timeIntervalSince(began) < 0.2 {
                    callbacks.activity(.idle, nil)
                    Thread.sleep(forTimeInterval: 0.25)
                }
            }
            if !ok {
                mergeFinishedLoops()
                publish()
                callbacks.activity(.stopped("The receiver stopped sending data. Unplug it, plug it in again and press Start."), nil)
                return
            }
        }
    }

    /// False once the receiver is gone. A decoder that isn't there, or that ended, is looked for again every two seconds.
    private func handOver(_ d: OutsideDecoder, _ session: Int) -> Bool {
        func over() -> Bool { lock.withLock { targetChanged || isPaused || isStopped } }
        guard d.isReached(source.covers) else { lock.withLock { if !targetChanged { wantsOutside = nil } }; return true }
        callbacks.activity(.outside(d.hz), nil)
        source.tune(d.centre)
        var link: OutsideLink?, tried = Date.distantPast
        let lost = Lost()
        defer { link?.close() }
        while !over() {
            guard let x = source.read() else { return false }
            if lost.take() { link = nil }
            if link == nil, Date().timeIntervalSince(tried) > 2 {
                tried = Date()
                link = OutsideLink(d) { [callbacks] e in if case .lost = e { lost.note() }; callbacks.outside(e, session) }
            }
            link?.push(x)
        }
        return true
    }
    /// Told on the connection's queue and read on the scanner's thread.
    private final class Lost: @unchecked Sendable {
        private let lock = NSLock(); private var isLost = false
        func note() { lock.withLock { isLost = true } }
        func take() -> Bool { lock.withLock { defer { isLost = false }; return isLost } }
    }

    private var digitalOnly: Bool { lock.withLock { prefersDigital } }
    private var roundsDone = 0
    /// A few minutes, most of them spent where people talk, with a turn for each of the other jobs in between.
    private func oneRound() -> Bool {
        tidy()
        guard !interrupted else { return true }
        guard satelliteLook() else { return false }
        // Somebody is looking at the messages. Waiting for the next slot leaves a few seconds each time to sweep.
        if digitalOnly { return (!teletypeDue || teletypeVisit()) && digitalVisit() }
        let jobs = wantedJobs, n = roundsDone
        roundsDone += 1
        func isOn(_ j: Job) -> Bool { !interrupted && !digitalOnly && jobs.contains(j) && (j != .voices || currentPlan.isOn && mayKeepTalk) && Job.comes(j, inRound: n, among: jobs) && wantedJobs == jobs }
        /// False once the receiver is gone. One that can't go there is back at once.
        func turn(_ j: Job, _ seconds: Double) -> Bool {
            let end = Date(timeIntervalSinceNow: seconds)
            func over() -> Bool { Date() > end || interrupted || wantedJobs != jobs }
            if j == .sensors {
                // An RTL-SDR gets there by itself, so its failure was the tuning, which the next read mends.
                guard source.tuneToSensors(converted: lock.withLock { converted }) else { return !source.covers(GadgetBand.mhz433.rawValue) || source.read() != nil }
                callbacks.activity(.turn(j), nil)
                return PulseCatcher.listen(source, for: nil, until: over, burst: callbacks.burst, tyre: callbacks.tyre)
            }
            callbacks.activity(.turn(j), nil)
            return CraftWatch.run(source, j == .planes ? .planes : .ships, until: over, tell: callbacks.crafts)
        }
        /// The time of a turn that waits for the next round goes to people talking.
        func spared(_ j: Job, _ seconds: Double) -> Double { jobs.contains(j) && !Job.comes(j, inRound: n, among: jobs) ? seconds : 0 }
        for half in 0..<2 {
            if isOn(.planes), !turn(.planes, Job.skyTurn) { return false }
            if isOn(.voices), !patrol(seconds: 45 + spared(.planes, Job.skyTurn) + (half == 0 ? spared(.sensors, Job.sensorTurn) : spared(.ships, Job.seaTurn))) { return false }
            guard satelliteLook() else { return false }
            if isOn(.messages) { guard half == 0 || !teletypeDue || teletypeVisit(), digitalVisit() else { return false } }
            // Thermometers send once a minute, so one long turn finds more than two short ones.
            if half == 0, isOn(.sensors), !turn(.sensors, Job.sensorTurn) { return false }
            if half == 1, isOn(.ships), !turn(.ships, Job.seaTurn) { return false }
            if isOn(.sweep) { for k in 0..<12 where !interrupted { guard sweepNext(), k % 6 != 5 || !isOn(.voices) || lookAtRepeaters() else { return false } } }
            guard satelliteLook() else { return false }
        }
        if isOn(.messages), !digitalVisit() { return false }
        if isOn(.voices), !lookAtRepeaters() { return false }
        if isOn(.beacons) { guard satelliteLook(), beaconTurn(), !isOn(.voices) || lookAtRepeaters() else { return false } }
        if isOn(.stations) { guard recordNext(), dabVisit() else { return false } }
        // Masts stay where they are, so once an hour is enough, unless somebody stays with them.
        if isOn(.masts), Date() > mastsDue || jobs == [.masts], !mastsVisit() { return false }
        return true
    }

    // MARK: Phone masts

    private var mastsDue = Date.distantPast
    /// About 40 seconds for the three ranges. False once the receiver is gone.
    private func mastsVisit() -> Bool {
        mastsDue = Date().addingTimeInterval(3_600)
        for r in Masts.ranges where source.reaches(whole: r) {
            callbacks.activity(.turn(.masts), nil)
            switch Masts.measure(r, with: source, until: { interrupted }) {
            case .measured(let s): callbacks.masts(s)
            case .stopped: mastsDue = .distantPast; return true      // the rest next time
            case .gone: return false
            }
        }
        return true
    }

    private var namesNext = false
    /// One visit to beacons or clocks a round at most, because each takes one to three minutes. Names take a minute, so they have every other round.
    private func beaconTurn() -> Bool {
        let now = Date()
        if now > longWaveDue { longWaveDue = now.addingTimeInterval(3_600); if source.reaches(Self.windows[0]) { return longWaveVisit() } }
        if now > projectDue { projectDue = now.addingTimeInterval(2_400); return projectVisit() }
        if now > mediumWaveDue { mediumWaveDue = now.addingTimeInterval(5_400); if source.reaches(MediumWaveBeacons.centre) { return mediumWaveVisit() } }
        namesNext.toggle()
        return !namesNext || beaconVisit()
    }

    // MARK: Sweep

    private func sweepNext() -> Bool {
        guard canSweep, !interrupted else { return true }
        // Places the patrol looks at all the time need no sweeping.
        let seen = swept < windows.count || !currentPlan.isOn || !mayKeepTalk ? [] : Set(currentPlan.windows(among: windows))
        while seen.contains(windows[next]), seen.count < windows.count { next = (next + 1) % windows.count }
        let centre = windows[next]
        next = (next + 1) % windows.count
        callbacks.activity(.sweeping(centre), swept < windows.count ? Double(swept) / Double(windows.count) : nil)
        source.tune(centre)
        guard let x = collect(blocks: 20) else { return false }   // 0.2 s
        examine(fft.power(x), at: centre)
        swept = min(swept + 1, windows.count)
        return true
    }

    private func collect(blocks: Int) -> IQ? {
        var all = IQ()
        for _ in 0..<blocks {
            guard let x = source.read() else { return nil }
            all.re += x.re; all.im += x.im
        }
        return all
    }

    @discardableResult private func examine(_ spectrum: [Float], at centre: Double, quick: Bool = false) -> [Detection] {
        let here = Detector(spectrum: spectrum, centre: centre, knownFloor: floors[centre], crystal: source.crystal)
        // Let the remembered noise floor rise slowly, so one lucky quiet moment doesn't stick.
        floors[centre] = min(here.floor * 1.1, Detector.quietLevel(spectrum))
        let found = here.find()
        for d in found { note(d) }
        if !quick { callbacks.strip(centre, spectrum, here.floor) }
        return found
    }

    private func note(_ d: Detection) {
        let now = Date(), id = Signal.id(d.hz, d.mode)
        // A signal found on a visit may have been given another band's name. It's the same one, with what was read from it.
        if let old = signals[id] ?? signals.values.filter({ $0.band == d.band && abs($0.hz - d.hz) <= d.tolerance }).min(by: { abs($0.hz - d.hz) < abs($1.hz - d.hz) }) {
            var s = old
            s.snr = d.snr; s.lastSeen = now; s.times += 1
            // Once it has been read, it's somebody.
            if d.own, s.station == nil, s.text == nil { s.own = true; s.bare = true } else { s.bare = old.bare && d.bare }   // modulation heard once is enough
            if !s.bare { s.own = nil }
            if s.station == nil, !s.bare || old.bare == d.bare || d.own { s.category = d.category; s.name = d.name; if old.modeHeard != true { s.mode = d.mode } }
            signals[s.id] = s
        } else {
            signals[id] = Signal(id: id, hz: d.hz, mode: d.mode, name: d.name, band: d.band, category: d.category,
                                 snr: d.snr, firstSeen: now, lastSeen: now, bare: d.bare, own: d.own ? true : nil)
        }
    }

    /// What somebody tuned to by hand, if it isn't one of the signals found by the receiver itself.
    private var byHand: Signal?
    private func publish() { callbacks.signals(Array(signals.values) + (byHand.map { [$0] } ?? [])) }

    /// How long a signal stays in the list after it was last there. Interference turns up somewhere else all the
    /// time, and every signal has a minute of sound on disk.
    static func patience(_ s: Signal) -> Double {
        // Satellites come back after days. Interference in their bands doesn't.
        if s.station != nil || s.category == .satellite && (s.text != nil || s.mode == .lrpt) { return 7 * 86_400 }
        return s.times <= 2 && s.text == nil ? 3 * 3_600 : 86_400
    }
    private var tidyDue = Date.distantPast
    private func tidy() {
        let now = Date()
        guard now > tidyDue else { return }
        tidyDue = now.addingTimeInterval(600)
        let before = signals.count
        signals = signals.filter { now.timeIntervalSince($0.value.lastSeen) < Self.patience($0.value) }
        if signals.count < before { loops.removeAll(except: Set(signals.keys)) }
    }

    /// Waits until the recordings are written, and tells about them.
    func settle() { loops.wait(); mergeFinishedLoops(); publish() }
    private func mergeFinishedLoops() {
        let (loops, news) = lock.withLock { defer { finished = []; inbox = [] }; return (finished, inbox) }
        for (id, loop) in loops { signals[id]?.loop = loop }
        for (signal, d) in news {
            take(d, from: signal)
            callbacks.decoded(signal, d)
        }
    }

    private func tap(_ s: Signal, _ centre: Double, live: Bool = false) -> LoopTap {
        LoopTap(s, centre: centre, measures: !live, decoders: Decoders.suitable(for: s, live: live) { [weak self] d in
            guard let self else { return }
            // Nobody sees a clock run unless it's tuned in, and then it shouldn't wait for the rest.
            if case .beat = d { if live { callbacks.decoded(s, d) }; return }
            lock.withLock { self.inbox.append((s, d)) }
        })
    }

    /// Writes what was decoded next to the signal it came from.
    private func take(_ d: Decoded, from source: Signal) {
        var s = signals[source.id] ?? (source.isByHand ? byHand : nil) ?? source
        if case .guidance(let g) = d { s.guidance = g; s.guided = Date() }
        switch d {
        case .slot(let kind, let messages):
            guard !messages.isEmpty else { return }
            let calls = messages.map(\.text).joined(separator: "   ")
            s.text = "\(messages.count) \(messages.count == 1 ? "message" : "messages"): \(calls)"
            if s.isByHand { break }
            s.name = kind.rawValue; s.category = .digital; s.snr = max(s.snr, 10)
        case .message(let m):
            s.text = m.line
            s.snr = max(s.snr, 10)
            if m.isLong { prove(&s) }
        case .satellite(let t): s.text = t.text; s.snr = max(0, t.quality)
        case .picture(let p) where s.mode == .lrpt:
            guard p.progress >= 1 else { return }
            s.text = p.note
        case .picture(let p) where p.mode == Fax.mode:
            s.text = p.progress < 1 ? "Receiving a map, \(p.note ?? "")" : p.note
            prove(&s)
        case .picture(let p) where p.mode == Hell.mode: s.text = p.progress < 1 ? "Somebody is drawing letters in Hellschreiber" : "Somebody drew letters in Hellschreiber"
        case .picture(let p): s.text = p.progress < 1 ? "Receiving a picture, \(p.mode), \(Int(p.progress * 100)) %" : "Sent a picture, \(p.mode)"
        case .guidance(.bearing(let degrees, _, _)): s.text = "You are \(Compass.name(degrees)) of this beacon (\(Int(degrees.rounded()) % 360)°)"; s.name = "VOR beacon"
        case .guidance(.landing(let side, _)): s.text = abs(side) < 0.1 ? "You are on the runway line" : "You are to the \(side < 0 ? "left" : "right") of the runway line"; s.name = "Landing beam (ILS)"
        case .clock(let t): s.text = "Sent the time: " + t.formatted(date: .abbreviated, time: .shortened); prove(&s)
        case .beat: return
        case .navy: s.text = "Recognised by its rhythm, 200 bits a second. The content is encrypted."; prove(&s)
        case .ticking(let t):
            // At this spot, something with a beat once a second and a mark once a minute is the clock.
            guard t.ticks > 8, t.second != nil, s.station == nil else { return }
            prove(&s)
        case .beacon(let call, let h):
            s.text = "\(call), \(BeaconProject.stations.first { $0.call == call }?.country ?? "")"
            s.snr = h.snr
        case .ensemble(let e) where e.name == nil && e.stations.isEmpty:
            // Not heard just now, only looked for.
            if s.ensemble == nil, signals[s.id] != nil { s.text = "Too weak to read the names of its stations"; signals[s.id] = s }
            return
        case .ensemble(let e):
            s.ensemble = e
            if let name = e.name { s.station = name }
            let names = e.stations.compactMap(\.name)
            if !names.isEmpty { s.text = "\(names.count) \(names.count == 1 ? "station" : "stations"): " + names.joined(separator: ", ") }
        }
        guard !s.isByHand else { if byHand?.hz == s.hz { byHand = s }; return }
        s.lastSeen = Date()
        s.bare = false
        signals[s.id] = s
    }

    /// What was received shows that the signal really is the one known at this spot.
    private func prove(_ s: inout Signal) {
        guard let mark = BandPlan.landmark(near: s.hz) else { return }
        let parts = mark.name.split(separator: ", ").map(String.init)
        s.name = mark.name; s.category = mark.category; s.bare = false
        s.station = mark.teletype?.kind == .navtex ? parts.first : parts.last
    }

    private func learn(_ tap: LoopTap, waiting: Bool = true) {
        let (station, text) = tap.decoded(waiting: waiting)
        guard var s = tap.signal.isByHand ? byHand : signals[tap.signal.id] else { return }
        if let rds = tap.rds {
            s.heard(names: rds.takeNames())
            if let new = rds.info { s.about = s.about ?? StationInfo(); s.about!.learn(new) }
        }
        else if let station { s.station = station; s.category = .beacon }
        else if let ear = tap.ear { identify(ear, &s, waiting: waiting) }
        // Polling a decoder returns its previous text even during silence.
        if let text {
            s.learnText(text)
            if tap.teletype != nil { prove(&s) }
        }
        if s.isByHand { byHand = s } else { signals[s.id] = s }
    }

    /// A repeater's name and tone. Noise and voices give a call sign by accident now and then, but not the same one twice.
    private func identify(_ ear: RepeaterEar, _ s: inout Signal, waiting: Bool) {
        let k = key(s.hz, s.mode)
        var c = channels[k] ?? Channel(hz: s.hz, mode: s.mode, since: Date())
        for call in ear.takeCalls(waiting: waiting) {
            calls[k, default: [:]][call, default: 0] += 1
            if calls[k]![call]! >= 2 { c.call = call }
        }
        if let t = ear.tone { c.tone = t }
        let tails = ear.takeTails()
        if !tails.isEmpty { c.tails = Array(((c.tails ?? []) + tails).suffix(9)) }
        if let h = ear.heard { c.digital = h.adding(c.digital) }
        guard let text = c.summary else { if !tails.isEmpty { channels[k] = c }; return }
        channels[k] = c
        if let call = c.call { s.station = call } else if let via = c.digital?.via { s.station = via }
        s.digital = c.digital?.kind
        // A buzz that looked like nothing in particular turned out to be people talking.
        if s.digital != nil, BandPlan.band(at: s.hz)?.category == .ham { s.category = .ham }
        if s.category == .ham { s.learnText(text) }
    }
    private var calls: [Int: [String: Int]] = [:]

    /// `parts` are the ones to keep, as sample numbers.
    @discardableResult private func save(_ tap: LoopTap, waiting: Bool = true, only parts: [Range<Int>]? = nil) -> [Int16] {
        learn(tap, waiting: waiting)
        let id = tap.signal.id, when = Date()
        // CB radio showed whether it is AM or FM. From now on it's recorded, played and tuned in that way.
        if let m = tap.heardAs, var s = signals[id], s.mode != m || s.modeHeard != true { s.mode = m; s.modeHeard = true; signals[id] = s }
        var samples = tap.take()
        if let parts {
            let pieces = parts.map { samples[$0.clamped(to: samples.indices)] }
            samples = Array(pieces.joined(separator: [Int16](repeating: 0, count: Int(0.35 * LoopStore.rate))))
        }
        // Where somebody asked never to record, also the conversation that was going on then isn't kept.
        if tap.signal.isOnlyText || tap.signal.isFMRadio || currentPlan.blocks(tap.signal.hz) { return [] }
        if tap.signal.carriesTalk || signals[id]?.carriesTalk == true, !mayKeepTalk { return [] }
        if !tap.signal.isByHand {
            // What a beacon sends is its name. A visit in which that was lost doesn't replace one where it came through.
            let name = tap.name, old = signals[id]?.loop, length = Double(samples.count) / LoopStore.rate
            if let old, old.name != nil, name == nil || length < min(20, old.seconds), when.timeIntervalSince(old.recorded) < 7 * 86_400 { return samples }
            loops.append(samples, to: id, fresh: name != nil) { [self] seconds in
                lock.withLock { finished.append((id, .init(recorded: when, seconds: seconds, name: name))) }
            }
        }
        return samples
    }

    /// Keeps a stretch of sound as a recording of its own.
    private func archive(_ samples: [Int16], _ kind: Recording.Kind, of signal: Signal, from start: Date, parts: Int = 1, speech: Float? = nil, ear: RepeaterEar? = nil) {
        let s = signals[signal.id] ?? (signal.isByHand ? byHand : nil) ?? signal, seconds = Double(samples.count) / LoopStore.rate
        guard seconds >= 1, !s.isFMRadio, !currentPlan.blocks(s.hz), mayKeepTalk || !s.carriesTalk && !signal.carriesTalk else { return }
        // What was listened to live counts as heard.
        recordings?.add(Recording(kind: kind, hz: s.hz, mode: s.mode, name: s.name.isEmpty ? BandPlan.band(at: s.hz)?.name ?? "Between bands" : s.name, station: s.station, band: s.band,
                                  category: s.category, start: start, seconds: seconds, snr: signal.snr, parts: parts, speech: speech, text: s.text, heard: kind == .live, tone: ear?.tone, keys: ear?.takeKeys()), samples: samples)
    }

    // MARK: Recording visits

    private func worthRecording(_ s: Signal) -> Bool { s.playable && !s.bare && s.mode != .lrpt && source.covers(s.hz) && Date().timeIntervalSince(s.lastSeen) < 1_800 }

    /// What there is to hear, by the place to hear it from.
    private func audible() -> [Double: [Signal]] {
        // Without the user's choice to record, voices are visited too: what a visit learns, such as a repeater's name,
        // stays, and its sound doesn't.
        let plan = currentPlan, talk = mayKeepTalk
        func elsewhere(_ s: Signal) -> Bool { plan.isOn && talk && BandPlan.band(at: s.hz).flatMap(ChatterPlan.place).map(plan.places.contains) == true }
        return Dictionary(grouping: signals.values.filter { worthRecording($0) && !elsewhere($0) && !$0.category.isData && !$0.isOnlyText && visits.wants($0) && !plan.blocks($0.hz) }) { s in
            windows.min { abs($0 - s.hz) < abs($1 - s.hz) }!
        }
    }

    private func recordNext() -> Bool {
        for _ in 0..<3 where !interrupted && !digitalOnly {
            let busy = audible()
            guard let centre = visits.urgent(busy) else { break }
            guard record(centre, busy[centre]!), lookAtRepeaters() else { return false }
            mergeFinishedLoops()
        }
        let busy = audible()
        guard !interrupted, !digitalOnly, let centre = visits.patient(busy) else { return true }
        return record(centre, busy[centre]!)
    }

    func record(_ centre: Double, _ here: [Signal]) -> Bool {
        let chosen = visits.go(centre, here)
        let taps = chosen.map { tap($0, centre) }, start = Date()
        callbacks.activity(.recording(centre, taps.count), nil)
        source.tune(centre)
        guard let x = collect(blocks: 10) else { return false }
        let spectrum = fft.power(x)
        examine(spectrum, at: centre)
        let noise = noisePerHertz(Detector.quietLevel(spectrum), centre)
        for _ in 0..<1_200 {   // 12 s
            if interrupted { break }
            guard let x = source.read() else { return false }
            DispatchQueue.concurrentPerform(iterations: taps.count) { _ = taps[$0].process(x, noise: noise) }
        }
        DispatchQueue.concurrentPerform(iterations: taps.count) { taps[$0].readMorse() }
        for t in taps {
            t.decoders.forEach { $0.finish() }
            let sound = save(t, waiting: false), s = signals[t.signal.id] ?? t.signal
            // Unidentified hum is worth a look by the decoders, but not a recording of its own.
            if ![.other, .cb].contains(s.category) || s.station != nil { archive(sound, .visit, of: s, from: start) }
        }
        return true
    }

    // MARK: Digital radio

    private var ensembleRead: [Double: Date] = [:]
    /// Reads the names in one DAB block a round, and what its stations say is playing; each block again after a quarter
    /// of an hour. Only a receiver wide enough for a whole block can. It stays until all of it is in, 25 s at most.
    private func dabVisit() -> Bool {
        let now = Date()
        let due = signals.values.filter { $0.band == Detector.dabBand && now.timeIntervalSince(ensembleRead[$0.hz] ?? .distantPast) > 900 }
        guard !interrupted, !digitalOnly, let block = due.max(by: { $0.snr < $1.snr }), let rate = source.tuneWide(block.hz) else { return true }
        ensembleRead[block.hz] = now
        callbacks.activity(.decoding(block.hz, .dab), nil)
        let demodulator = DABDemodulator(rate: rate), decoder = EnsembleDecoder()
        while !interrupted {
            guard let x = source.read() else { return false }
            for f in demodulator.feed(x) { decoder.take(f) }
            let t = Date().timeIntervalSince(now), e = decoder.ensemble
            if t > 5, decoder.goodBlocks == 0 { break }
            let complete = !e.stations.isEmpty && e.stations.allSatisfy { $0.name != nil && ($0.plus != true || $0.nowPlaying != nil) }
            if t > 25 || (t > 6 && complete) { break }
        }
        // Nothing read says so, unless something was read before.
        take(.ensemble(decoder.goodBlocks > 0 ? decoder.ensemble : Ensemble()), from: block)
        callbacks.decoded(signals[block.id] ?? block, .ensemble(decoder.ensemble))
        publish()
        return true
    }

    // MARK: A DAB station, live

    /// One station of a DAB block: the whole block comes in, only that station's subchannel is decoded, and its sound goes
    /// out. What the station says is playing, and anything else read meanwhile, goes to the block.
    private func liveDAB(_ hz: Double, _ service: UInt32?) -> Bool {
        func wanted() -> Bool { lock.withLock { !(targetChanged || isPaused || isStopped) } }
        callbacks.activity(.listening(hz), nil)
        guard let service, let rate = source.tuneWide(hz) else {
            // This receiver can't take in a whole block, so there is nothing to do until something else is wanted. Or its plug
            // came loose, which the next read mends.
            while wanted() {
                guard source.read() != nil else { return false }
                if service != nil, source.tuneWide(hz) != nil { return true }
            }
            return true
        }
        let demodulator = DABDemodulator(rate: rate), decoder = EnsembleDecoder(playing: service), sound = DABSound()
        var told = Date(), heard = Date.distantPast, last: Ensemble?
        while wanted() {
            guard let x = source.read() else { return false }
            for f in demodulator.feed(x) { decoder.take(f) }
            // Broadcasts come at full loudness. Turned down, they match voices, which are evened out to half.
            let pcm = sound.take(decoder.units()).map { $0 * 0.7 }
            if !pcm.isEmpty { callbacks.audio(pcm); heard = Date() }
            guard Date().timeIntervalSince(told) > 1 else { continue }
            told = Date()
            let block = signals.values.first { $0.band == Detector.dabBand && abs($0.hz - hz) < 1_000 }
            callbacks.level(block?.snr ?? 0, Date().timeIntervalSince(heard) < 1)
            if let block, decoder.goodBlocks > 0, decoder.ensemble != last {
                last = decoder.ensemble
                take(.ensemble(decoder.ensemble.keeping(block.ensemble)), from: block)
                publish()
            }
        }
        return true
    }

    // MARK: Weather satellites

    private var satelliteDue = Date.distantPast, satelliteRests: [Double: Date] = [:], wantsSatellites = true
    private let wide = Spectrum(16_384)
    private let busyCore = BusyCore()
    func watchSatellites(_ on: Bool) { lock.withLock { if wantsSatellites != on { wantsSatellites = on; scheduleChanged = true } } }

    /// Half a second every 40 s: is one of them above the horizon? They pass a few times a day, for ten minutes or so.
    private func satelliteLook() -> Bool {
        guard mapLook() else { return false }
        let now = Date()
        guard now > satelliteDue, !interrupted, canWatchSatellites else { return true }
        satelliteDue = now.addingTimeInterval(40)
        busyCore.on = source is AirspySource
        defer { busyCore.on = false }
        for hz in BandPlan.weatherSatellites where now > satelliteRests[hz] ?? .distantPast {
            source.tune(hz + 150_000)
            guard collect(blocks: 20) != nil else { return false }     // until the Mac's own noise is gone
            let d = Demodulator(mode: .lrpt, offset: -150_000)
            var before: Double?
            while true {
                guard let x = collect(blocks: 22) else { return false }
                _ = d.process(x)
                let f = LRPTReceiver.find(d.baseband, wide)
                guard f.strength > LRPTReceiver.present else { break }
                // Seen twice at the same spot, it's no accident.
                if let before, abs(before - f.offset) < 150 { return satelliteVisit(hz) }
                if before != nil { break }
                before = f.offset
            }
        }
        return true
    }

    /// A pass can't be had later. Looking at another page in the meantime doesn't end it, only somebody who needs the receiver
    /// does, or who doesn't want pictures.
    private var wantsPassNow: Bool { lock.withLock { wantsSatellites && !isStopped && !isPaused && !wantsSensors && wantsCrafts == nil && wantsOutside == nil && target == nil && jobs.contains(.pictures) } }

    /// Stays until the satellite has set, and leaves with a picture.
    private func satelliteVisit(_ hz: Double) -> Bool {
        let began = Date(), centre = hz + 150_000, id = Signal.id(hz, .lrpt)
        callbacks.activity(.decoding(hz, .satellite), nil)
        source.tune(centre)
        let s = signals[id] ?? Signal(id: id, hz: hz, mode: .lrpt, name: "Meteor weather satellite", band: "Weather satellites", category: .satellite, snr: 0, firstSeen: began, lastSeen: began)
        let t = tap(s, centre), satellite = t.decoders.first as! WeatherSatellite
        var tick = 0
        while wantsPassNow, Date().timeIntervalSince(began) < 1_200 {
            guard let x = source.read() else { satellite.finish(); return false }       // what came before the plug was pulled is a picture too
            _ = t.process(x, noise: 0)
            tick += 1
            if tick % 100 == 0 { mergeFinishedLoops(); publish() }
            if satellite.quiet > 40 { break }
        }
        satellite.finish()
        mergeFinishedLoops()
        // Something that looks like a satellite but never gives a picture doesn't get every second look.
        if satellite.lines == 0 { satelliteRests[hz] = Date().addingTimeInterval(120) }
        return true
    }

    // MARK: Weather maps

    /// Which map is due at a moment.
    var findMap: (Date) -> WeatherMaps.Slot? = WeatherMaps.due
    private var wantsMaps = true, mapsDone: [String: Date] = [:], mapDue = Date.distantPast
    func watchMaps(_ on: Bool) { lock.withLock { wantsMaps = on } }
    /// A map takes up to twenty minutes. Looking at another page in the meantime doesn't end it, only somebody who needs the
    /// receiver does, or who doesn't want pictures.
    private var wantsMapNow: Bool { lock.withLock { wantsMaps && !isStopped && !isPaused && !wantsSensors && wantsCrafts == nil && wantsOutside == nil && target == nil && jobs.contains(.pictures) } }

    /// Four times a day the German weather service sends a map of the weather as it is, at fixed times. If one is due, it's received.
    private func mapLook() -> Bool {
        let now = Date()
        guard now > mapDue else { return true }
        mapDue = now.addingTimeInterval(5)
        guard wantsMapNow, !interrupted, let slot = findMap(now) else { return true }
        if let done = mapsDone[slot.title], now.timeIntervalSince(done) < 8 * 3_600 { return true }
        // The pictures of a satellite can't be had later. Most maps are repeated.
        if lock.withLock({ wantsSatellites && passes?.contains { $0.contains(now) } == true }) { return true }
        while slot.begins.timeIntervalSinceNow > 3 {
            guard !interrupted else { return true }
            if canSweep { guard sweepNext() else { return false } } else { Thread.sleep(forTimeInterval: 0.05) }
        }
        // Whoever was in the middle of something has to tune again afterwards.
        defer { satelliteDue = Date() }
        var places = WeatherMaps.places.filter { source.reaches($0 + 100_000) }
        let limit = Date(timeIntervalSinceNow: 60)
        while Date() < limit, !places.isEmpty, wantsMapNow {
            // The same map is sent on all of them, so the strongest is enough.
            callbacks.activity(.decoding(places[0], .map), nil)
            var best: (hz: Double, snr: Float, noise: Float)?
            for hz in places {
                source.tune(hz + 100_000)
                guard let x = collect(blocks: 20) else { return false }
                let spectrum = fft.power(x), bin = Rate.radio / Double(spectrum.count), from = spectrum.count / 2 + Int((1_300 - 100_000) / bin), quiet = Detector.quietLevel(spectrum)
                let snr = dB(spectrum[from...(from + Int(1_200 / bin))].max()! / quiet)
                if snr > max(12, best?.snr ?? 0) { best = (hz, snr, noisePerHertz(quiet, hz + 100_000)) }
            }
            guard let best else { continue }
            guard let lines = mapVisit(best.hz, best.noise, until: slot.ends) else { return false }
            // Two lines a second.
            if Double(lines) > slot.ends.timeIntervalSince(slot.begins) * 1.2 { mapsDone[slot.title] = Date(); return true }
            if lines > 60 { return true }       // it got lost on the way, so it's worth another try
            places.removeAll { $0 == best.hz }
        }
        // Nothing to be heard today.
        if wantsMapNow { mapDue = slot.ends }
        return true
    }
    /// How many lines it received. Nil if the receiver is gone.
    private func mapVisit(_ hz: Double, _ noise: Float, until end: Date) -> Int? {
        let began = Date(), mark = BandPlan.landmark(near: hz)!, id = Signal.id(hz, mark.mode)
        callbacks.activity(.decoding(hz, .map), nil)
        source.tune(hz + 100_000)
        let t = tap(signals[id] ?? Signal(id: id, hz: hz, mode: mark.mode, name: mark.name, band: BandPlan.band(at: hz)?.name ?? "", category: mark.category, snr: 10, firstSeen: began, lastSeen: began), hz + 100_000)
        let fax = t.decoders.first as! Fax
        var tick = 0, lines = 0
        while wantsMapNow, Date() < end.addingTimeInterval(60) {
            guard let x = source.read() else { fax.finish(); return nil }
            _ = t.process(x, noise: noise)
            tick += 1
            if tick % 100 == 0 { _ = t.take(); mergeFinishedLoops(); publish() }     // the sound isn't kept
            let state = fax.state
            lines = max(lines, state.lines)
            if state.step == .waiting, lines > 0 || Date().timeIntervalSince(began) > 45 { break }
        }
        fax.finish()
        mergeFinishedLoops()
        return lines
    }

    // MARK: Very long waves

    /// Not at once, because it takes a while.
    private var longWaveDue = Date().addingTimeInterval(400)

    /// Once an hour: is the clock on the air, and which navies? Proving it takes more than a minute.
    private func longWaveVisit() -> Bool {
        let now = Date(), centre = Self.windows[0]
        guard source.reaches(centre) else { return true }
        callbacks.activity(.decoding(centre, .longWaves), nil)
        source.tune(centre)
        guard let x = collect(blocks: 20) else { return false }
        let spectrum = fft.power(x), noise = noisePerHertz(Detector.quietLevel(spectrum), centre)
        let taps = BandPlan.landmarks.filter { $0.isNavy || $0.hz == 77_500 }.map { m -> LoopTap in
            let id = Signal.id(m.hz, m.mode)
            return tap(signals[id] ?? Signal(id: id, hz: m.hz, mode: m.mode, name: m.name, band: BandPlan.band(at: m.hz)?.name ?? "Time signals", category: m.category, snr: 10, firstSeen: now, lastSeen: now), centre)
        }
        while Date().timeIntervalSince(now) < 100, !interrupted {
            guard let x = source.read() else { return false }
            let time = Date()
            DispatchQueue.concurrentPerform(iterations: taps.count) { _ = taps[$0].process(x, noise: noise, at: time) }
        }
        mergeFinishedLoops()
        return true
    }

    // MARK: Teletype

    /// The same is sent on all frequencies in a group, so the strongest is enough. NAVTEX has an international
    /// frequency and one for local languages, which fit into one window.
    private static let teletypes: [[(hz: Double, centre: Double)]] = [
        [(518_000, 604_000), (490_000, 604_000)], [4_583_000, 7_646_000, 10_100_800].map { ($0, $0 + 100_000) }, [11_039_000, 14_467_300, 147_300].map { ($0, $0 + 100_000) }
    ]
    private var teletypeLast = Date().addingTimeInterval(-780), teletypeNext = 0
    private var teletypeDue: Bool { Date().timeIntervalSince(teletypeLast) > (digitalOnly ? 900 : 1_800) }

    /// Every half hour a few minutes where something is being sent, more often while somebody looks at the messages.
    private func teletypeVisit() -> Bool {
        defer { teletypeLast = Date() }
        for _ in Self.teletypes {
            let group = Self.teletypes[teletypeNext % Self.teletypes.count].filter { source.reaches($0.centre) }
            teletypeNext += 1
            var best: (hz: Double, centre: Double, snr: Float, noise: Float)?
            for p in group where !interrupted {
                source.tune(p.centre)
                guard let x = collect(blocks: 20) else { return false }
                let spectrum = fft.power(x), bin = Rate.radio / Double(spectrum.count), at = spectrum.count / 2 + Int(((p.hz - p.centre) / bin).rounded()), reach = Int(300 / bin)
                let quiet = Detector.quietLevel(spectrum), snr = dB(spectrum[(at - reach)...(at + reach)].max()! / quiet)
                if snr > max(9, best?.snr ?? 0) { best = (p.hz, p.centre, snr, noisePerHertz(quiet, p.centre)) }
            }
            guard !interrupted else { return true }
            guard let best else { continue }
            guard let gaveText = teletypeStay(best.hz, best.centre, best.noise) else { return false }
            if gaveText { break }       // the others have their turn next time
        }
        return true
    }
    /// Twenty seconds show whether there are letters. If so, it stays until they end, though not for more than five
    /// minutes or so. Nil if the receiver is gone.
    private func teletypeStay(_ hz: Double, _ centre: Double, _ noise: Float) -> Bool? {
        let marks = BandPlan.landmarks.filter { $0.teletype != nil && abs($0.hz - centre) < Detector.usable }, now = Date()
        // Others may fit beside the one it came for.
        callbacks.activity(.decoding(hz, marks.first { $0.hz == hz }?.teletype?.kind == .navtex ? .navtex : .teletype), nil)
        let taps = marks.map { m -> LoopTap in
            let id = Signal.id(m.hz, m.mode)
            return tap(signals[id] ?? Signal(id: id, hz: m.hz, mode: m.mode, name: m.name, band: BandPlan.band(at: m.hz)?.name ?? "", category: m.category, snr: 10, firstSeen: now, lastSeen: now), centre)
        }
        let readers = taps.compactMap(\.teletype)
        source.tune(centre)
        var told = now, before = now
        while Date().timeIntervalSince(now) < 330, !interrupted {
            // A satellite would be gone by the end. Looking for one takes a second, which costs about ten letters.
            let due = satelliteDue
            if before.timeIntervalSince(due) > 60 {
                guard satelliteLook() else { return nil }
                if satelliteDue != due {
                    source.tune(centre)
                    guard source.read() != nil else { return nil }
                    let away = Date().timeIntervalSince(before)
                    if away > 8 { break }       // there was one
                    taps.forEach { $0.missed(away) }
                }
            }
            guard let x = source.read() else { return nil }
            let time = Date()
            before = time
            DispatchQueue.concurrentPerform(iterations: taps.count) { _ = taps[$0].process(x, noise: noise, at: time) }
            guard time.timeIntervalSince(told) > 2 else { continue }
            told = time
            mergeFinishedLoops()
            let waited = time.timeIntervalSince(now)
            if waited > 20, !readers.contains(where: { $0.quiet.map { $0 < 25 } ?? false }) { break }
        }
        for t in taps {
            t.decoders.forEach { $0.finish() }
            guard t.teletype?.text != nil else { continue }
            // Otherwise it isn't worth a place in the list.
            if signals[t.signal.id] == nil { signals[t.signal.id] = t.signal }
            learn(t)
        }
        mergeFinishedLoops()
        publish()
        return readers.contains { $0.text != nil }
    }

    // MARK: International beacons

    private var projectDue = Date().addingTimeInterval(600), projectNext = 0

    /// Three minutes on one of the five frequencies, so that each of the eighteen beacons has its turn once.
    private func projectVisit() -> Bool {
        let order = [0, 2, 1, 0, 4, 3].map { BeaconProject.bands[$0] }.filter { source.reaches($0 + 100_000) }
        guard !order.isEmpty else { return true }
        let hz = order[projectNext % order.count], centre = hz + 100_000, now = Date()
        projectNext += 1
        callbacks.activity(.decoding(hz, .project), nil)
        source.tune(centre)
        guard let x = collect(blocks: 20) else { return false }
        let noise = noisePerHertz(Detector.quietLevel(fft.power(x)), centre), id = Signal.id(hz, .cw)
        let t = tap(signals[id] ?? Signal(id: id, hz: hz, mode: .cw, name: BandPlan.landmark(near: hz)?.name ?? "", band: BandPlan.band(at: hz)?.name ?? "", category: .beacon, snr: 0, firstSeen: now, lastSeen: now), centre)
        var told = now
        while Date().timeIntervalSince(now) < 191, !interrupted, !digitalOnly {
            guard let x = source.read() else { return false }
            _ = t.process(x, noise: noise, at: Date())
            if Date().timeIntervalSince(told) > 5 { told = Date(); mergeFinishedLoops(); publish() }
        }
        mergeFinishedLoops()
        return true
    }

    // MARK: Beacon names

    private var beaconsAsked: [String: Date] = [:]

    /// A beacon says its name every few seconds, but often through clicks, so it takes a minute to be sure of it.
    func beaconVisit() -> Bool {
        let now = Date()
        func nameless(_ s: Signal) -> Bool {
            s.category == .beacon && s.mode == .am && source.reaches(s.hz + 100_000) && s.station == nil && s.snr > 12 && now.timeIntervalSince(s.lastSeen) < 3_600 && now.timeIntervalSince(beaconsAsked[s.id] ?? .distantPast) > 6 * 3_600
        }
        guard !interrupted, let first = signals.values.filter(nameless).max(by: { $0.snr < $1.snr }) else { return true }
        let centre = first.hz + 100_000
        callbacks.activity(.decoding(centre, .names), nil)
        source.tune(centre)
        guard let x = collect(blocks: 20) else { return false }
        let noise = noisePerHertz(Detector.quietLevel(fft.power(x)), centre)
        let here = signals.values.filter { nameless($0) && abs($0.hz - centre) < Detector.usable - 10_000 }.sorted { $0.snr > $1.snr }.prefix(8)
        for s in here { beaconsAsked[s.id] = now }
        let taps = here.map { tap($0, centre) }
        guard let seconds = listen(taps, noise) else { return false }
        // Interrupted too early, it gets another chance.
        if seconds < 45 { for s in here { beaconsAsked[s.id] = nil } }
        taps.forEach { save($0) }
        publish()
        return true
    }
    /// A little more than a minute, unless something interrupts it. Nil once the receiver is gone.
    private func listen(_ taps: [LoopTap], _ noise: Float) -> Double? {
        var blocks = 0
        while blocks < 6_500, !interrupted {
            guard let x = source.read() else { return nil }
            let time = Date()
            DispatchQueue.concurrentPerform(iterations: taps.count) { _ = taps[$0].process(x, noise: noise, at: time) }
            blocks += 1
        }
        mergeFinishedLoops()
        return Double(blocks) / 100
    }

    private var mediumWaveDue = Date().addingTimeInterval(700)

    /// The beacons on medium wave are weak and stand among a lot of interference, so the sweep can't tell them apart.
    func mediumWaveVisit() -> Bool {
        let centre = MediumWaveBeacons.centre
        guard !interrupted, source.reaches(centre), !(source is DemoSource) else { return true }
        callbacks.activity(.decoding(MediumWaveBeacons.band.lowerBound, .names), nil)
        source.tune(centre)
        let fine = Spectrum(MediumWaveBeacons.bins), looks = 12
        var sum = [Float](repeating: 0, count: fine.size), rough = sum
        for k in 0..<looks {
            guard !interrupted else { return true }
            guard let x = collect(blocks: 86) else { return false }         // five pictures that overlap by half
            if k == 0 { rough = fft.power(x) }
            vDSP.add(sum, fine.power(x), result: &sum)
        }
        let now = Date(), noise = noisePerHertz(Detector.quietLevel(rough), centre)
        var taps: [LoopTap] = []
        for c in MediumWaveBeacons.candidates(sum) where taps.count < 12 {
            if var s = signals.values.first(where: { $0.mode == .am && abs($0.hz - c.hz) < 600 }) {
                // Its tone is there, so the beacon is, and its name doesn't change.
                if s.station != nil { s.lastSeen = now; signals[s.id] = s } else { taps.append(tap(s, centre)) }
            } else {
                taps.append(tap(Signal(id: Signal.id(c.hz, .am), hz: c.hz, mode: .am, name: "", band: BandPlan.band(at: c.hz)?.name ?? "", category: .beacon, snr: c.snr, firstSeen: now, lastSeen: now), centre))
            }
        }
        guard !taps.isEmpty else { publish(); return true }
        guard listen(taps, noise) != nil else { return false }
        for t in taps where t.decoded().station != nil {
            if signals[t.signal.id] == nil { signals[t.signal.id] = t.signal }
            signals[t.signal.id]!.lastSeen = now
            save(t)
        }
        publish()
        return true
    }

    // MARK: Digital modes

    /// Where messages are worth waiting for, busiest first, with a centre that leaves the frequency itself clear. The one for
    /// APRS has the frequencies of Europe and of North America on its two sides.
    private static let digitalPlaces: [(centre: Double, slot: Bool)] = [7.074, 14.074].map(ft8) + [(144_600_000, false)] + [10.136, 3.573].map(ft8) + [(131_660_000, false)]
        + [21.074, 28.074, 18.100, 5.357, 24.915, 1.840, 144.174].map(ft8)
    private static func ft8(_ mhz: Double) -> (centre: Double, slot: Bool) { (mhz * 1e6 + 110_000, true) }
    private let began = Date(timeIntervalSinceNow: -3_600)
    private var wsprDue = Date.distantPast
    private var digitalVisits: [Double: Date] = [:], digitalLuck: [Double: Int] = [:]

    private func digitalVisit() -> Bool {
        guard !interrupted else { return true }
        // Places where something was read or at least heard lately come round more often.
        let now = Date()
        func heard(_ p: Double) -> Bool { signals.values.contains { $0.category.isData && abs($0.hz - p) < Detector.usable && now.timeIntervalSince($0.lastSeen) < 1_800 } }
        let weights = Dictionary(uniqueKeysWithValues: Self.digitalPlaces.map { ($0.centre, digitalLuck[$0.centre, default: 0] > 0 ? 5.0 : heard($0.centre) ? 3 : 1) })
        let place = Self.digitalPlaces.filter { source.reaches($0.centre) }.max { a, b in
            func due(_ p: Double) -> Double { now.timeIntervalSince(digitalVisits[p] ?? began) * weights[p]! }
            return due(a.centre) < due(b.centre)
        }!
        digitalVisits[place.centre] = now
        var end = now.addingTimeInterval(20), slow = false, staying = false
        if place.slot {
            // Messages start every 15 seconds. Use the wait to sweep a little more.
            let begin = (now.timeIntervalSince1970 / 15).rounded(.up) * 15
            while begin - Date().timeIntervalSince1970 > 0.45, !interrupted {
                if canSweep {
                    guard sweepNext() else { return false }
                } else {
                    Thread.sleep(forTimeInterval: 0.05)
                }
            }
            // The two sides of a contact take turns, so where something was read lately it takes two slots to hear both.
            let both = digitalLuck[place.centre, default: 0] > 0 || heard(place.centre)
            end = Date(timeIntervalSince1970: begin + (both ? 30.15 : 15.15))
            // WSPR is beside FT8 on every band, but takes two minutes, beginning with an even one. So it comes round less often.
            slow = begin.truncatingRemainder(dividingBy: 120) == 0 && now > wsprDue
            if slow { wsprDue = now.addingTimeInterval(digitalOnly ? 480 : 1_200); end = Date(timeIntervalSince1970: begin + WSPRReader.enough + 0.2) }
        }
        guard !interrupted else { return true }
        let marks = BandPlan.landmarks.filter { $0.isData && $0.teletype == nil && (place.slot || $0.mode != .usb) && !$0.name.contains("AIS") && !$0.name.contains("VDL2") && $0.category != .image && abs($0.hz - place.centre) < Detector.usable }
        let slot: Reading = marks.contains { $0.name == "JS8" } ? .ft8AndJS8 : .ft8
        callbacks.activity(.decoding(place.centre, slow ? .wspr : place.slot ? slot : place.centre > 140e6 ? .aprs : .acars), nil)
        source.tune(place.centre)
        guard let x = collect(blocks: 5) else { return false }
        let noise = noisePerHertz(Detector.quietLevel(fft.power(x)), place.centre)
        let taps = marks.map { m -> LoopTap in
            let id = Signal.id(m.hz, m.mode)
            return tap(signals[id] ?? Signal(id: id, hz: m.hz, mode: m.mode, name: m.name, band: BandPlan.band(at: m.hz)?.name ?? "", category: m.category, snr: 0, firstSeen: now, lastSeen: now), place.centre)
        }
        let before = digitalLuck[place.centre, default: 0]
        digitalLuck[place.centre] = max(0, before - 1)
        // Somebody who types takes a minute or more to say something. That's worth staying for, but not for a whole contest.
        let typists = taps.compactMap(\.typing), limit = end.addingTimeInterval(digitalOnly ? 150 : 90)
        while Date() < end || Date() < limit && typists.contains(where: \.isBusy), !interrupted {
            guard let x = source.read() else { return false }
            let time = Date()
            DispatchQueue.concurrentPerform(iterations: taps.count) { _ = taps[$0].process(x, noise: noise, at: time) }
            if time > end, !staying { staying = true; callbacks.activity(.decoding(place.centre, .typing), nil) }
        }
        for t in taps { t.decoders.forEach { $0.finish() } }
        Thread.sleep(forTimeInterval: 0.05)
        if lock.withLock({ inbox.contains { if case .slot(_, let m) = $0.1 { !m.isEmpty } else { true } } }) { digitalLuck[place.centre] = 4 }
        mergeFinishedLoops()
        return true
    }

    // MARK: Chatter

    private var patrolNext = 0, busyNext = 0, stayed: [Double: Date] = [:], averages: [Double: [Float]] = [:], stirred: [Double: Date] = [:], lastShown = Date.distantPast, lastTold = Date()

    /// Looks at the voice bands in turn, twelve times a second, and stays where somebody talks.
    private func patrol(seconds: Double) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        var turn = 0
        while Date() < end, !interrupted, !digitalOnly {
            guard satelliteLook() else { return false }
            let plan = currentPlan, windows = plan.windows(among: self.windows), repeaters = plan.repeaters(among: windows)
            guard plan.isOn, !windows.isEmpty else { return true }
            // Every third look goes to a repeater, and another third to places where people talked within the last day.
            let lately = channels.values.filter { $0.lastVoice.map { Date().timeIntervalSince($0) < 86_400 } == true && !plan.blocks($0.hz) }.sorted { $0.lastVoice! > $1.lastVoice! }
            var favourites: [Double] = []
            for c in lately { let w = windows.min { abs($0 - c.hz) < abs($1 - c.hz) }!; if !favourites.contains(w), Date().timeIntervalSince(stayed[w] ?? .distantPast) > 8 { favourites.append(w) }; if favourites.count == 10 { break } }
            turn += 1
            let centre: Double
            if turn % 3 == 0, !repeaters.isEmpty { centre = repeaters[turn / 3 % repeaters.count] }
            else if turn % 3 == 1, !favourites.isEmpty { busyNext += 1; centre = favourites[busyNext % favourites.count] } else {
                // Where nothing has stirred lately, every third time round is enough.
                repeat { patrolNext += 1 } while patrolNext / windows.count % 3 != patrolNext % 3 && Date().timeIntervalSince(stirred[windows[patrolNext % windows.count]] ?? .distantPast) > 1_800
                centre = windows[patrolNext % windows.count]
            }

            guard look(at: centre, plan) else { return false }
        }
        return true
    }

    /// Takes a moment, and stays if somebody is talking.
    private func look(at centre: Double, _ plan: ChatterPlan) -> Bool {
        let show = Date().timeIntervalSince(lastShown) > 0.3
        if show { lastShown = Date(); callbacks.activity(.patrolling(centre), nil) }
        source.tune(centre)
        var first: [IQ] = []
        for _ in 0..<(centre < 40e6 ? 12 : 4) { guard let x = source.read() else { return false }; first.append(x) }
        var all = IQ()
        for x in first { all.re += x.re; all.im += x.im }
        let spectrum = fft.power(all), found = examine(spectrum, at: centre, quick: true)
        // Such short looks are rough; the map gets their average.
        let smooth = averages[centre].map { old in vDSP.add(vDSP.multiply(0.8, old), vDSP.multiply(0.2, spectrum)) } ?? spectrum
        averages[centre] = smooth
        if show { callbacks.strip(centre, smooth, Detector.quietLevel(smooth)) }
        let wanted = worthFollowing(found, plan)
        look(found, at: centre)
        if !wanted.isEmpty { stirred[centre] = Date() }
        if !wanted.isEmpty, !stay(at: centre, wanted, first, spectrum) { return false }
        mergeFinishedLoops()
        if Date().timeIntervalSince(lastTold) > 5 { lastTold = Date(); callbacks.channels(Array(channels.values)); publish() }
        return true
    }

    /// Between other things, so that a conversation there isn't noticed only minutes later.
    private func lookAtRepeaters() -> Bool {
        let plan = currentPlan
        guard canPatrol, plan.isOn else { return true }
        for w in plan.repeaters(among: windows) where !interrupted && !digitalOnly { guard look(at: w, plan) else { return false } }
        return true
    }

    private func key(_ hz: Double, _ mode: Mode) -> Int {
        let exact = Int((hz / 100).rounded())
        if channels[exact] != nil || mode == .am || mode == .nfm { return exact }
        return channels.values.filter { $0.mode == mode && abs($0.hz - hz) < 1_500 }.min { abs($0.hz - hz) < abs($1.hz - hz) }?.id ?? exact
    }

    private func worthFollowing(_ found: [Detection], _ plan: ChatterPlan) -> [Detection] {
        let now = Date()
        return found.filter { d in
            guard plan.covers(d), !d.own else { return false }
            guard let c = channels[key(d.hz, d.mode)] else { return true }
            return c.restsUntil < now && (!c.isConstant(now: now) || plan.wants(d.hz))
        }
    }

    /// Remembers which known frequencies were in use at this look.
    /// A long conversation followed all the while says nothing about how often there is one, so those are left out.
    private func look(_ found: [Detection], at centre: Double, except followed: Set<Int> = []) {
        let there = Set(found.map { key($0.hz, $0.mode) })
        for (k, c) in channels where abs(c.hz - centre) < Detector.usable && !followed.contains(k) { channels[k]!.look(there.contains(k)) }
    }

    /// Follows everything in this window until it has been quiet for a while.
    private func stay(at centre: Double, _ wanted: [Detection], _ first: [IQ], _ spectrum: [Float]) -> Bool {
        let watch = Watch(self, centre: centre, spectrum: spectrum), began = Date(), plan = currentPlan
        watch.follow(wanted, first)
        var told = -1, looked = began
        // It can take hours, so a new choice in the settings counts right away.
        while !interrupted, !digitalOnly, currentPlan == plan {
            let now = Date()
            if now.timeIntervalSince(began) > (watch.getsPicture ? 420 : 180), !watch.isConversation { break }
            guard let x = source.read() else { watch.finish(); return false }
            watch.process(x)
            if watch.isIdle { break }
            // A satellite is there for minutes only, and its pictures can't be had later.
            if now.timeIntervalSince(looked) > 100, maybeSatellite {
                guard satelliteLook() else { watch.finish(); return false }
                looked = Date()
                if looked.timeIntervalSince(now) > 15 { break }
                source.tune(centre)
            }
            if watch.speaking != told { told = watch.speaking; callbacks.activity(told == 0 ? .patrolling(centre) : .following(centre, told), nil) }
        }
        watch.finish()
        stayed[centre] = Date()      // others get a turn before this place is preferred again
        return true
    }

    /// All conversations inside one receiver window.
    private final class Watch {
        private unowned let scanner: Scanner
        private let centre: Double
        private var noise: Float
        private let avoiding: Double?
        private var followers: [Follower] = []
        private var recent: [IQ] = [], blocks = 0

        init(_ scanner: Scanner, centre: Double, spectrum: [Float], avoiding: Double? = nil) {
            self.scanner = scanner; self.centre = centre; self.avoiding = avoiding
            noise = scanner.noisePerHertz(Detector.quietLevel(spectrum), centre)
        }
        var speaking: Int { followers.count { $0.speaks } }
        var getsPicture: Bool { followers.contains { $0.getsPicture } }
        /// Something that may take as long as it takes.
        var isConversation: Bool { followers.contains { $0.patience.isOpenEnded && $0.speaks } }
        var isIdle: Bool { followers.isEmpty && blocks > 150 }

        func follow(_ wanted: [Detection], _ first: [IQ] = []) {
            recent += first
            // Speech without a carrier needs a longer look before its exact frequency is known.
            add(wanted.filter { $0.mode == .am || $0.mode == .nfm })
        }

        private func add(_ found: [Detection]) {
            for d in found where followers.count < 12 {
                guard !followers.contains(where: { abs($0.tap.signal.hz - d.hz) < max(d.tolerance, 3_000) }), avoiding.map({ abs($0 - d.hz) > 5_000 }) != false else { continue }
                let known = scanner.signals.values.first { ($0.mode == d.mode || $0.modeHeard == true) && abs($0.hz - d.hz) <= d.tolerance && $0.mode != .usb && $0.mode != .lsb }
                var s = known ?? Signal(id: Signal.id(d.hz, d.mode), hz: d.hz, mode: d.mode, name: d.name, band: d.band, category: d.category, snr: d.snr, firstSeen: Date(), lastSeen: Date())
                s.snr = d.snr
                if s.station == nil { s.station = scanner.channels[scanner.key(s.hz, s.mode)]?.call }
                let f = Follower(scanner.tap(s, centre), at: Date().addingTimeInterval(-Double(recent.count) / 100), .on(s.hz, scanner.currentPlan))
                for x in recent { f.process(x, noise: noise, at: Date()) }     // what was said before anyone noticed
                followers.append(f)
            }
        }

        func process(_ x: IQ) {
            recent.append(x)
            if recent.count > 100 { recent.removeFirst() }
            blocks += 1
            let now = Date(), f = followers, noise = noise
            DispatchQueue.concurrentPerform(iterations: f.count) { f[$0].process(x, noise: noise, at: now) }
            if blocks % 10 == 0 { search(10, [.am, .nfm]) }
            if blocks % 50 == 0, recent.count == 100 { search(100, [.usb, .lsb], looked: blocks % 100 == 0) }
            if blocks % 10 == 0 { for f in followers where f.verdict != .stay { close(f) } }
            if blocks % 100 == 0 { findTwins() }
            // The sound of a very long one is put away in between.
            if blocks % 100 == 0 { for f in followers where f.speaks && f.tap.seconds > LoopTap.longest { keep(f); f.restart(at: Date()) } }
        }

        /// One noise or one strong transmitter on several frequencies isn't several conversations.
        private func findTwins() {
            guard followers.count > 1 else { return }
            let all = followers, kinds = Twins.judge(all.map { .init(hz: $0.tap.signal.hz, snr: $0.tap.signal.snr, levels: $0.levels, copies: $0.copies) })
            for (f, kind) in zip(all, kinds) {
                // A picture counts for itself.
                guard kind != .alone, !f.getsPicture, !f.hadPicture else { continue }
                if case .copy(let k) = kind { all[k].copies += [f.tap.signal.hz] + f.copies }
                followers.removeAll { $0 === f }
                let s = f.tap.signal, k = scanner.key(s.hz, s.mode)
                var c = scanner.channels[k] ?? Channel(hz: s.hz, mode: s.mode, since: Date())
                c.ignore(now: Date(), longest: kind == .noise ? Self.longestRest(c, f.patience) : 900)
                scanner.channels[k] = c
            }
        }

        private func search(_ n: Int, _ modes: Set<Mode>, looked: Bool = false) {
            var all = IQ()
            for x in recent.suffix(n) { all.re += x.re; all.im += x.im }
            let spectrum = scanner.fft.power(all), found = Detector(spectrum: spectrum, centre: centre, knownFloor: scanner.floors[centre], crystal: scanner.source.crystal).find()
            self.noise = self.noise * 0.9 + scanner.noisePerHertz(Detector.quietLevel(spectrum), centre) * 0.1
            add(scanner.worthFollowing(found.filter { modes.contains($0.mode) }, scanner.currentPlan))
            if looked {
                scanner.look(found, at: centre, except: Set(followers.filter(\.speaks).map { scanner.key($0.tap.signal.hz, $0.tap.signal.mode) }))
                found.forEach(scanner.note)
                scanner.callbacks.strip(centre, spectrum, Detector.quietLevel(spectrum))
            }
        }

        private func keep(_ f: Follower) {
            let s = f.tap.signal
            if scanner.signals[s.id] == nil { scanner.signals[s.id] = s }
            let parts = f.hadPicture ? nil : f.worthKeeping, sound = scanner.save(f.tap, only: parts)
            scanner.archive(sound, .chatter, of: s, from: f.began.addingTimeInterval(Double(parts?.first?.lowerBound ?? 0) / LoopStore.rate), parts: f.course.parts, speech: f.detector.result.best, ear: f.tap.ear)
        }

        private func close(_ f: Follower) {
            followers.removeAll { $0 === f }
            if f.speaks { keep(f) } else if f.tap.ear != nil { scanner.learn(f.tap) }
            let s = f.tap.signal, now = Date(), k = scanner.key(s.hz, s.mode), heard = f.detector.result
            var c = scanner.channels[k] ?? Channel(hz: s.hz, mode: s.mode, since: now)
            if f.speaks {
                c.lastVoice = now
                let n = f.takeCount(); c.count(n.times, n.seconds, at: now)
                if f.isEndless { c.goesOn(now: now) } else { c.rest = 0; c.endless = 0 }
            } else if f.hadPicture { let n = f.takeCount(); c.count(n.times, n.seconds, at: now); c.rest = 0 } else if heard.judged > 0 || f.course.openFor > 4 {
                c.ignore(now: now, longest: Self.longestRest(c, f.patience))
            }
            scanner.channels[k] = c
        }
        func finish() { followers.forEach(close) }
        /// A repeater that only gave its name may have a conversation the next minute, and a tower may speak up after a while of noise.
        private static func longestRest(_ c: Channel, _ p: Patience) -> Double { c.lastVoice != nil || c.call != nil ? (p.isHam ? 120 : 600) : p.isHam ? 900 : 7_200 }
    }

    private func noisePerHertz(_ bin: Float, _ centre: Double) -> Float {
        min(bin, floors[centre] ?? bin) / Spectrum.noiseBandwidth / Float(fft.binWidth)
    }

    // MARK: Sensors

    private func watchSensors() -> Bool {
        let (hz, one) = lock.withLock { (converted, one) }
        guard source.tuneToSensors(converted: hz) else {
            // An RTL-SDR hears 433.92 MHz by itself, so its failure was the tuning, which the next read mends. An Airspy needs a converter.
            if source.covers(433.92e6) { return source.read() != nil }
            lock.withLock { wantsSensors = false }; return true
        }
        callbacks.activity(.sensors, nil)
        return PulseCatcher.listen(source, for: one, until: { lock.withLock { targetChanged || isPaused || isStopped } }, burst: callbacks.burst, tyre: callbacks.tyre)
    }

    // MARK: Live listening

    private func live(_ hz: Double, _ mode: Mode) -> Bool {
        // Keep the signal away from the centre, where receivers of this kind have a small blemish.
        var centre = hz + 100_000
        if mode == .lrpt { centre = hz + 150_000 }
        if !source.covers(centre + 300_000) { centre = hz - 100_000 }
        callbacks.activity(.listening(hz), nil)
        source.tune(centre)
        busyCore.on = mode == .lrpt && source is AirspySource && BusyCore.pluggedIn
        defer { busyCore.on = false }
        guard let first = collect(blocks: 10) else { return false }
        var spectrum = fft.power(first)
        examine(spectrum, at: centre)
        publish()
        var noise = noisePerHertz(Detector.quietLevel(spectrum), centre)

        let plan = currentPlan
        let near = signals.values.filter { worthRecording($0) && abs($0.hz - centre) < 290_000 }
        let known = signals.values.nearest(to: hz, mode)
        let band = BandPlan.band(at: hz)
        let mine = known ?? Signal(id: Signal.byHand, hz: hz, mode: mode, name: BandPlan.landmark(near: hz)?.name ?? "", band: band?.name ?? "", category: BandPlan.landmark(near: hz)?.category ?? band?.category ?? .other, snr: 0, firstSeen: Date(), lastSeen: Date())
        byHand = known == nil ? mine : nil
        defer { byHand = nil }
        let me = tap(mine, centre, live: true)
        let others = near.filter { $0.id != known?.id && (!plan.isOn || BandPlan.band(at: $0.hz).flatMap(ChatterPlan.place) == nil) }.prefix(7).map { tap($0, centre) }
        let taps = [me] + others
        // Conversations next to the one being listened to are recorded as well.
        let watch = plan.isOn ? Watch(self, centre: centre, spectrum: spectrum, avoiding: hz) : nil
        var recent = IQ(), sinceSave = 0, tick = 0, session: [Int16] = [], began = Date()
        func keep() { archive(session, .live, of: me.signal, from: began); session = []; began = Date() }
        // What is received while somebody listens counts as well, where people talk.
        let ear = band.flatMap(ChatterPlan.place) != nil && [.am, .nfm, .usb, .lsb].contains(mode) && BandPlan.landmark(near: hz)?.isData != true ? SpeechDetector() : nil
        var course = Course()
        if mode == .usb || mode == .lsb { course.gap = 1.5 }
        if let ear { me.hears = { ear.add($0) } }
        func count() {
            guard let ear, ear.talks else { return }
            let n = course.take(), k = key(hz, mode), now = Date()
            guard n.times > 0 || n.seconds > 0 else { return }
            var c = channels[k] ?? Channel(hz: hz, mode: mode, since: now)
            c.count(n.times, n.seconds, at: now); c.lastVoice = now
            channels[k] = c
            callbacks.channels(Array(channels.values))
        }
        defer {
            watch?.finish()
            count()
            for t in taps { t.decoders.forEach { $0.finish() } }
            DispatchQueue.concurrentPerform(iterations: taps.count) { taps[$0].readMorse() }
            session += save(me, waiting: false)
            keep()
            others.forEach { save($0, waiting: false) }
        }

        while true {
            if lock.withLock({ targetChanged || isPaused || isStopped }) { return true }
            guard let x = source.read() else { return false }
            var heard: [Float] = []
            let time = Date()
            DispatchQueue.concurrentPerform(iterations: taps.count) { i in
                let y = taps[i].process(x, noise: noise, at: time)
                if i == 0 { heard = y }
            }
            if let ear { _ = course.add(open: me.open); if course.openFor > 0, abs(course.closedFor - 0.2) < 0.005 { ear.settle() } }
            watch?.process(x)
            if mode == .nfm || mode == .am, !me.open { heard = [Float](repeating: 0, count: heard.count) }
            callbacks.audio(heard)

            recent.re += x.re; recent.im += x.im
            tick += 1
            if tick % 7 == 0 {   // about 14 waterfall lines a second
                spectrum = fft.power(recent)
                recent = IQ()
                let quiet = Detector.quietLevel(spectrum)
                noise = noise * 0.9 + noisePerHertz(quiet, centre) * 0.1
                callbacks.waterfall(centre, spectrum, quiet)
                let expected = noise * Float(mode == .wfm ? 190_000 : mode.width)
                callbacks.level(dB(me.demodulator.power / max(expected, 1e-20)), me.open)
            }
            sinceSave += 1
            if sinceSave % 25 == 0, lock.withLock({ !inbox.isEmpty }) { mergeFinishedLoops() }
            if sinceSave % 200 == 0 { learn(me, waiting: false); publish() }
            if sinceSave >= 1_000 {   // every 10 s, so "the last minute" really is
                sinceSave = 0
                count()
                if me.seconds > 1 { session += save(me, waiting: false) }
                for t in others where t.seconds > 1 { save(t, waiting: false) }
                if session.count > Int(600 * LoopStore.rate) { keep() }
                mergeFinishedLoops()
                publish()
            }
        }
    }
}
