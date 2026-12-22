import SwiftUI

@MainActor @Observable
final class AppModel {
    enum Playing: Hashable { case live, loop, recording(Recording.ID) }
    enum Page: Hashable { case today, now, subject(Subject), everything, bookmarks, library, recordings, famous, howItWorks }
    enum Sort: String, CaseIterable { case strength = "Strength", frequency = "Frequency", recent = "Last heard", busy = "Transmissions" }

    private(set) var signals: [Signal] = []
    /// What the lists show: the signals, but each DAB block whose stations have been read as a row for each station.
    private(set) var rows: [Signal] = []
    private(set) var activity: Scanner.Activity = .stopped("") { didSet { if Job.of(activity) != turns.job || turns.isEmpty { turns.note(Job.of(activity), at: Date()) } } }
    /// Which job had the receiver when, in the last minutes.
    private(set) var turns = TurnLog()
    private(set) var firstSweep: Double?
    private(set) var isDemo = false
    private(set) var running = false { didSet { if running != oldValue { stayAwake(running) } } }
    /// macOS slows down apps whose windows can't be seen, and then the receiver would lose samples. The Mac itself may still go to sleep.
    private func stayAwake(_ on: Bool) {
        if let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
        if on { awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Receiving radio signals") }
    }
    @ObservationIgnored private var awake: NSObjectProtocol?
    private(set) var hf = Strip(range: 0...31e6)
    private(set) var vhf = Strip(range: 60e6...260e6)
    /// The 70 cm ham band and its neighbours, only for receivers that reach that far.
    private(set) var uhf: Strip?
    private(set) var waterfall = Waterfall()
    private(set) var level: (snr: Float, open: Bool) = (0, false)
    /// The strongest the receiver heard in its last look while scanning, dB above the noise, and when.
    private(set) var peak: (snr: Float, at: Date) = (0, .distantPast)

    private(set) var current: Signal?
    private(set) var playing: Playing? { didSet { if playing != nil { replay.stop() } else if oldValue != nil { still?.since = Date() }; if oldValue == .live, playing != .live { settle(); endedLive() } } }
    /// What the column on the right is about. It stays there when the sound has stopped.
    private(set) var picked: Signal?
    /// Nil if it's about the signal itself and not about one of its recordings.
    private var pickedID: Recording.ID?
    var pickedRecording: Recording? { pickedID.flatMap { id in recordings.first { $0.id == id } } }
    func pick(_ s: Signal?) { if s == nil, playing != nil { stopPlaying() }; picked = s; pickedID = nil }
    /// The signals whose drawing a page shows above its list, by page, so that the column beside the page doesn't show it again.
    var staging: [UUID: String] = [:]
    func isStaged(_ s: Signal) -> Bool { staging.values.contains(s.id) }

    /// The app opens on what is happening now.
    /// The card with the rabbit, the version and who made it: for a moment at launch, or from About until it is closed.
    enum Splash { case launch, about }
    var splash: Splash? = .launch
    var page: Page? = .now { didSet { if page != oldValue { sought = nil; goal = nil; if playing == nil { pick(nil) }; arrangeAgain() } } }
    var subject: Subject? { if case .subject(let s) = page { s } else { nil } }

    /// What the receiver is doing, in one line.
    /// Whether the receiver scans by itself or somebody listens live. "Listening" is only ever said of the second.
    var mode: ReceiverMode {
        if !running { return .off }
        if playing == .live, let c = current { return .live(c.isDABStation ? "\(c.station ?? c.title), DAB+" : "\(megahertz(c.hz)) \(c.mode.title)") }
        return paused ? .paused : .scanning
    }
    /// What goes beside `mode`.
    var modeDetail: String {
        switch mode {
        case .live: "\(current.map { $0.isByHand || $0.title.isEmpty ? "Tuned by hand" : $0.title } ?? "Tuned by hand"). Scanning goes on when you stop."
        case .paused: "Resume lets the receiver go on"
        default: status
        }
    }

    var status: String {
        func mhz(_ hz: Double) -> String { hz < 1e6 ? megahertz((hz / 100).rounded() * 100) : "\(String(format: "%.1f", hz / 1e6)) MHz" }
        switch activity {
        case .sweeping(let hz):
            if let p = firstSweep { return "First look around: \(Int(p * 100)) %, at \(mhz(hz))" }
            return "Looking for new signals at \(mhz(hz))"
        case .recording(let hz, let n): return "Recording \(n) \(n == 1 ? "signal" : "signals") near \(mhz(hz))"
        case .patrolling(let hz): return plan.onlyMarks ? "Going round your bookmarks, at \(mhz(hz))" : "Scanning for voices at \(mhz(hz))"
        case .following(let hz, let n): return "Recording \(n == 1 ? "a conversation" : "\(n) conversations") near \(mhz(hz))"
        case .decoding(let hz, let what): return "Reading \(what.rawValue) at \(mhz(hz))"
        case .listening(let hz): return "You’re listening live at \(mhz(hz))"
        case .sensors, .turn(.sensors): return "Waiting for thermometers, tyres and remote controls"
        case .crafts(.planes), .turn(.planes): return "Receiving planes at 1090 MHz"
        case .turn(.masts): return "Measuring phone masts, 700 to 1500 MHz"
        case .crafts(.ships), .turn: return "Receiving ships at 162 MHz"
        case .idle: return turnedOn.on == 0 ? "Every row in the sidebar is switched off" : "Waiting for the next turn"
        case .paused: return "Paused"
        case .stopped: return "The receiver is off"
        }
    }

    /// Where the receiver is, for the digits of the status. Nil while it is nowhere in particular.
    var dial: Double? {
        guard running else { return nil }
        if playing == .live, let c = current { return c.hz }
        switch activity {
        case .sweeping(let hz), .recording(let hz, _), .listening(let hz), .patrolling(let hz), .following(let hz, _), .decoding(let hz, _): return hz
        case .crafts(.planes), .turn(.planes): return ModeS.hz
        case .crafts(.ships), .turn(.ships): return 162e6       // between the two channels of ships, 161.975 and 162.025 MHz
        case .sensors, .turn(.sensors): return 433.92e6
        default: return nil
        }
    }
    /// How strong what it hears is, dB above the noise: what is listened to live, or the strongest in its last look.
    var meter: Float? {
        guard running, !paused else { return nil }
        if playing == .live { return level.snr }
        return Date().timeIntervalSince(peak.at) < 3 ? peak.snr : nil
    }
    /// The lights of a radio's display: SCAN, BUSY or STOP, and how it's heard.
    var lights: Set<String> {
        func way(_ m: Mode) -> String? {
            switch m {
            case .wfm, .nfm: "FM"
            case .am: "AM"
            case .usb, .lsb, .cw: "SSB"
            case .dab, .lrpt: "DATA"
            case .none: nil
            }
        }
        func band(_ hz: Double) -> String? { BandPlan.band(at: hz).flatMap { way($0.mode) } }
        var on: Set<String> = []
        switch mode {
        case .off, .paused: on.insert("STOP")
        case .scanning: on.insert("SCAN")
        case .live: if level.open { on.insert("BUSY") }
        }
        if playing == .live { if let c = current, let w = way(c.mode) { on.insert(w) }; return on }
        switch activity {
        case .recording(let hz, _), .following(let hz, _): on.insert("BUSY"); if let b = band(hz) { on.insert(b) }
        case .patrolling(let hz): if let b = band(hz) { on.insert(b) }
        case .decoding: on.formUnion(["BUSY", "DATA"])
        case .crafts, .sensors, .turn: on.insert("DATA")
        default: break
        }
        return on
    }
    /// The status in a few capitals, for the line of dots of a radio's display.
    var displayText: String {
        switch mode {
        case .off: return "RECEIVER OFF"
        case .paused: return "PAUSED"
        case .live: return current.map { $0.isDABStation ? $0.station ?? "DAB+" : $0.isByHand || $0.title.isEmpty ? "TUNED BY HAND" : $0.title } ?? "LIVE"
        case .scanning: break
        }
        switch activity {
        case .sweeping: return firstSweep.map { "FIRST LOOK \(Int($0 * 100))%" } ?? "LOOKING AROUND"
        case .recording(_, let n): return n == 1 ? "RECORDING" : "RECORDING \(n)"
        case .patrolling: return plan.onlyMarks ? "BOOKMARKS" : "VOICES"
        case .following(_, let n): return n == 1 ? "A CONVERSATION" : "\(n) CONVERSATIONS"
        case .decoding(_, let what): return what.rawValue
        case .listening: return "LIVE"
        case .sensors, .turn(.sensors): return "SENSORS"
        case .crafts(.planes), .turn(.planes): return "PLANES"
        case .turn(.masts): return "PHONE MASTS"
        case .crafts(.ships), .turn: return "SHIPS"
        case .idle: return turnedOn.on == 0 ? "ALL ROWS OFF" : "WAITING"
        case .paused: return "PAUSED"
        case .stopped: return "RECEIVER OFF"
        }
    }

    // MARK: Decoded

    /// Newest first.
    private(set) var messages: [Message] = []
    private(set) var picture: (signal: String, hz: Double, picture: Picture, at: Date)?
    private(set) var guidance: [String: Guidance] = [:]
    /// The time a time signal sent, and how far this Mac's clock was ahead of it.
    private(set) var clock: (time: Date, ahead: Double)?
    /// When each of the international beacons was last recognised.
    private(set) var project: [String: BeaconProject.Heard] = [:]
    private var savedProject: URL { home.appending(path: "beacons.json") }
    /// What each time signal looked like when it was last received.
    private(set) var ticking: [String: (state: TimeSignal.State, at: Date)] = [:]
    @ObservationIgnored let strip = ClockStrip()

    // MARK: Recordings

    private(set) var recordings: [Recording] = [] { didSet { recorded = Set(recordings.map(Self.id)) } }
    private(set) var channels: [Channel] = []
    /// Whether the user chose to record conversations and have them written down. Nil until they chose, which counts as
    /// no. The receiver and the transcriber are told, and keep no sound of a conversation without it.
    private(set) var recordingChoice = UserDefaults.standard.object(forKey: "recordsConversations") as? Bool {
        didSet { UserDefaults.standard.set(recordingChoice, forKey: "recordsConversations"); obeyRecordingChoice() }
    }
    /// The demo's conversations are made up.
    var recordsConversations: Bool { isDemo || recordingChoice == true }
    func chooseRecording(_ on: Bool) {
        recordingChoice = on
        if on, !plan.isOn { plan.isOn = true }
        // There is nothing left to stay with.
        if !on, stay == .voices { stopScanningMarks() }
    }
    /// Whether voices have their turn depends on it as well.
    private func obeyRecordingChoice() { scanner?.allowTalk(recordsConversations); scribe.isAllowed = recordsConversations; settle() }
    /// In the demo it changes only for the demo: its frequencies are made up.
    var plan = ChatterPlan() { didSet { if plan != oldValue { if !isDemo { UserDefaults.standard.set(try? JSONEncoder().encode(plan), forKey: "plan") }; scanner?.follow(plan); settle() } } }
    private static var savedPlan: ChatterPlan { UserDefaults.standard.data(forKey: "plan").flatMap { try? JSONDecoder().decode(ChatterPlan.self, from: $0) } ?? ChatterPlan() }
    /// Days until recordings outside the library are deleted.
    /// Nil means never asked, and that means yes.
    var watchesSatellites = AppModel.savedSatellites { didSet { if !isDemo { UserDefaults.standard.set(watchesSatellites, forKey: "satellites") }; scanner?.watchSatellites(watchesSatellites); settle(); planPasses() } }
    private static var savedSatellites: Bool { UserDefaults.standard.object(forKey: "satellites") as? Bool ?? true }
    /// Weather maps by short-wave fax. They come only while satellites and pictures have their turn as well.
    var watchesMaps = UserDefaults.standard.object(forKey: "maps") as? Bool ?? true { didSet { UserDefaults.standard.set(watchesMaps, forKey: "maps"); settle() } }
    private(set) var satellite: (signal: String, state: WeatherSatellite.State, at: Date)?
    var keepDays = max(1, UserDefaults.standard.integer(forKey: "keepDays")) { didSet { if keepDays < daysKept { keepSoon() } else { keepNow() } } }
    /// Whoever clicks from 30 days down to 14 may go one too far. So nothing is deleted until the number has stayed for a while, and
    /// until then it isn't remembered either, or the next start would delete at once.
    private func keepSoon() {
        keepTimer?.invalidate()
        keepTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.keepNow() } }
    }
    private func keepNow() { keepTimer?.invalidate(); keepTimer = nil; daysKept = keepDays; UserDefaults.standard.set(keepDays, forKey: "keepDays"); store.days = daysKept; store.tidy(); saveDiary() }
    @ObservationIgnored private var keepTimer: Timer?
    /// The number of days that counts right now.
    @ObservationIgnored private lazy var daysKept = keepDays
    /// The general settings for the sound. A frequency can have its own, see `habits`.
    var filtering = VoiceFilter.Use(rawValue: UserDefaults.standard.string(forKey: "filtering") ?? "") ?? .automatic { didSet { UserDefaults.standard.set(filtering.rawValue, forKey: "filtering"); applySound() } }
    var filterStrength = VoiceFilter.Strength(rawValue: UserDefaults.standard.string(forKey: "filterStrength") ?? "") ?? .most { didSet { UserDefaults.standard.set(filterStrength.rawValue, forKey: "filterStrength"); applySound() } }
    /// Plays the recording again at its end. Off at first; each group of the sidebar remembers what was chosen last for its
    /// recordings, see `chooseRepeat`. Play All starts with it off, or it would never get past the first.
    var repeats = false { didSet { speaker.repeats = repeats } }
    private static let repeatsKey = "repeatsByGroup"
    private func repeatsIn(_ g: Subject) -> Bool { (UserDefaults.standard.dictionary(forKey: Self.repeatsKey)?[g.rawValue] as? Bool) ?? false }
    /// Switching Repeat is remembered for the group of what plays. Not in the demo, which shares the settings of the app.
    func chooseRepeat(_ on: Bool) {
        repeats = on
        guard !isDemo, let c = current else { return }
        var all = UserDefaults.standard.dictionary(forKey: Self.repeatsKey) ?? [:]
        all[Subject.of(c).rawValue] = on
        UserDefaults.standard.set(all, forKey: Self.repeatsKey)
    }
    /// Started with Play All or Play New: at the end of a recording, the next one follows.
    private(set) var playsAll = false

    private(set) var sensors: [Sensor] = []
    /// Cars whose tyres were heard within the last hour. Never saved.
    private(set) var cars: [Car] = []
    private(set) var strangers: [Stranger] = []
    /// Where a converter between antenna and receiver puts 433.92 MHz, in MHz.
    var converted = UserDefaults.standard.double(forKey: "converted") { didSet { UserDefaults.standard.set(converted, forKey: "converted"); if applied == .sensors { applied = nil }; settle() } }
    var query = "" { didSet { if query != oldValue { arrangeAgain() } } }
    /// Last heard until somebody picks another, which is then kept.
    var sort = remembered("sort", Sort.recent) { didSet { UserDefaults.standard.set("\(sort)", forKey: "sort"); arrangeAgain() } }
    /// The choice stored under `key`, by the name of its case, so that renaming what a menu shows doesn't lose it.
    private static func remembered<T: CaseIterable>(_ key: String, _ usual: T) -> T {
        UserDefaults.standard.string(forKey: key).flatMap { saved in T.allCases.first { "\($0)" == saved } } ?? usual
    }
    var volume = UserDefaults.standard.object(forKey: "volume") == nil ? 0.8 : UserDefaults.standard.float(forKey: "volume") {
        didSet { UserDefaults.standard.set(volume, forKey: "volume"); applySound() }
    }

    private let speaker = Speaker()
    private var scanner: Scanner?
    private var session = 0
    private var lastSave = Date()
    private let home = URL.applicationSupportDirectory.appending(path: "RabbitSDR")
    private var loops: LoopStore
    private var store: RecordingStore
    private var mail: MessageStore
    /// Beside the receiver, if there is one.
    let mesh = MeshRadio()
    private static let messagesShown = 20_000
    /// Messages are text and take almost no room, so they stay longer than recordings: a busy day is some hundred kilobytes.
    static let messageDays = 90
    private var savedChannels: URL { home.appending(path: "channels.json") }
    private var savedSignals: URL { home.appending(path: "signals.json") }
    private var savedWords: URL { home.appending(path: "words.json") }

    init() {
        loops = LoopStore(folder: home.appending(path: "Loops"))
        store = RecordingStore(folder: home)
        mail = MessageStore(folder: home)
        plan = Self.savedPlan
        scribe.pieces = [{ [unowned self] in playing == .loop ? current.flatMap(sample).map { [$0] } ?? [] : playingRecording.map { [piece($0)] } ?? [] },
                         { [unowned self] in recordings.map(piece) },
                         { [unowned self] in signals.filter { $0.loop != nil }.sorted { $0.loop!.recorded > $1.loop!.recorded }.compactMap(sample) }]
        scribe.finished = { [unowned self] p, words in
            if let id = UUID(uuidString: p.key) { store.write(words, for: id) } else { said[String(p.key.prefix { $0 != " " })] = Said(words: words, recorded: p.recording.start) }
        }
        scribe.isAllowed = recordsConversations
        scribe.start()
        loadHabits()
        speaker.volume = volume
        // Only what was clicked plays, unless it was Play All or Play New.
        speaker.finished = { [unowned self] in MainActor.assumeIsolated { if self.isOpening { self.endedMeanwhile = true } else if self.playsAll { self.playNext() } else { self.stopPlaying() } } }
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in MainActor.assumeIsolated { if !self.cars.isEmpty { Car.forget(&self.cars) }; self.planeArchive.note(self.crafts(.planes)); self.forgetCrafts(); self.planPasses() } }
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in MainActor.assumeIsolated { self.store.tidy(); self.mail.tidy(); self.planeArchive.tidy(); self.updateLists(); self.expectSatellites() } }
        mesh.received = { [unowned self] in add([$0]); if $1 { messages.sort { $0.time > $1.time } } }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in MainActor.assumeIsolated { self.mesh.look() } }
        loadBookmarks()
        FreshList.folder = home.appending(path: "Lists"); FreshList.forget(unlessFrom: Self.version)
        if CommandLine.arguments.contains("--demo") { start(demo: true) } else { start() }
        readOrbits(); famous = Famous.newest
        updateLists()
        watchForReceiver()
        _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // The conversation or the picture that is just coming in is worth a moment.
                self.scanner?.stop(); self.scanner?.wait(atMost: 3)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
                self.save()
                self.diaryStore.flush()
                self.mesh.save()
                self.planeArchive.note(self.crafts(.planes), at: Date().addingTimeInterval(PlaneLog.ended))      // the last messages of each
                self.planeArchive.flush()
                self.writeHabits()
                self.store.wait()
            }
        }
        #if DEBUG
        DebugSnapshot.startIfAsked()
        #endif
    }

    // MARK: Passes of the weather satellites

    private(set) var orbits = Orbit.builtIn
    /// These and other satellites, for the globe.
    private(set) var sky: [Flying] = []
    private(set) var famous: [Famous] = []
    /// Where the user is, as typed in: a locator or degrees. Never leaves this Mac.
    var typedPlace = UserDefaults.standard.string(forKey: "place") ?? "" { didSet { UserDefaults.standard.set(typedPlace, forKey: "place"); placeSearch = .idle; planPasses() } }
    /// The town found in Apple's maps for what was typed, when that isn't a locator or degrees. Kept on this Mac.
    private(set) var foundPlace = UserDefaults.standard.data(forKey: "foundPlace").flatMap { try? JSONDecoder().decode(FoundPlace.self, from: $0) } {
        didSet { UserDefaults.standard.set(foundPlace.flatMap { try? JSONEncoder().encode($0) }, forKey: "foundPlace"); planPasses() }
    }
    enum PlaceSearch: Equatable { case idle, searching, notFound, failed }
    private(set) var placeSearch = PlaceSearch.idle
    /// Asks Apple's maps where the town typed is. Only when asked: what was typed goes to Apple.
    func findPlace() async {
        let typed = typedPlace.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty, Globe(typed) == nil, placeSearch != .searching else { return }
        placeSearch = .searching
        do {
            let found = try await PlaceFinder.find(typed)
            guard typedPlace.trimmingCharacters(in: .whitespaces) == typed else { return }     // typed on meanwhile
            if let found { foundPlace = found; placeSearch = .idle } else { placeSearch = .notFound }
        } catch {
            if typedPlace.trimmingCharacters(in: .whitespaces) == typed { placeSearch = .failed }
        }
    }
    private static let zone = Globe(zone: TimeZone.current.identifier)
    var place: Globe? { isDemo ? Globe(zone: "Europe/Berlin") : FoundPlace.place(typed: typedPlace, found: foundPlace, zone: Self.zone) }

    /// The pass going on, or the next one that climbs high enough for a picture. Worked out once a minute, because many places show it.
    private(set) var nextPass: Pass?
    private func planPasses() { let next = passes(after: Date()).first { $0.sets > Date() }; if next?.rises != nextPass?.rises || next?.satellite != nextPass?.satellite { nextPass = next } }
    func passes(after now: Date) -> [Pass] { watchesSatellites ? place.map { Pass.next(orbits, over: $0, after: now) } ?? [] : [] }

    /// Between passes, long conversations needn't be interrupted to look for a satellite. The place may be a few hundred
    /// kilometres off, and low passes count too.
    private func expectSatellites() {
        scanner?.expect(place.map { p in Pass.next(orbits, over: p, after: Date(), hours: 2, atLeast: 0).map { $0.rises.addingTimeInterval(-120)...$0.sets.addingTimeInterval(120) } })
    }

    private func readOrbits() {
        let all = FreshList.orbits.data.map(Orbit.all) ?? Orbit.allBuiltIn, weather = all.filter { o in Orbit.builtIn.contains { $0.number == o.number } }
        orbits = weather.isEmpty ? Orbit.builtIn : weather
        sky = Flying.all(FreshList.satellites.data.flatMap(Satellite.list) ?? [], all)
        planPasses()
        if !isDemo { expectSatellites() }
    }

    // MARK: Lists that change between versions of the app

    /// Whether the app asks for them. Nothing about the user is sent.
    /// Asks services on the internet about the planes somebody opens. Off until asked for, because they learn which planes are near.
    var looksUpPlanes = UserDefaults.standard.bool(forKey: "looksUpPlanes") { didSet { UserDefaults.standard.set(looksUpPlanes, forKey: "looksUpPlanes") } }
    let planeLookup = PlaneLookup()
    var getsLists = UserDefaults.standard.object(forKey: "lists") as? Bool ?? true { didSet { UserDefaults.standard.set(getsLists, forKey: "lists"); updateLists() } }
    private var askedForLists = Date.distantPast
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    /// When each list was asked for, also if nothing usable came.
    @ObservationIgnored private var askedFor: [FreshList: Date] = [:]
    /// Once a day is enough.
    private func updateLists() {
        guard getsLists, !isDemo, Date().timeIntervalSince(askedForLists) > 3_600 else { return }
        askedForLists = Date()
        for list in FreshList.allCases {
            guard let saved = list.saved else { continue }
            let last = (try? FileManager.default.attributesOfItem(atPath: saved.path))?[.modificationDate] as? Date ?? .distantPast
            guard Date().timeIntervalSince(max(last, askedFor[list] ?? .distantPast)) > 86_400 else { continue }
            askedFor[list] = Date()
            load(list.address) { data in
                if let data, list.isSound(data) { self.keep(data, as: list) }
                // Straight from the source, if our own site doesn't have them.
                else if list == .orbits { for a in Orbit.addresses { self.load(a) { $0.map { self.keep($0, addingTo: list) } } } }
            }
        }
    }
    private static let lists = URLSession(configuration: .default.discreet())
    private func load(_ address: URL, then: @escaping (Data?) -> Void) {
        // What hasn't changed since the last time isn't sent again.
        Self.lists.dataTask(with: URLRequest(url: address, cachePolicy: .reloadRevalidatingCacheData)) { data, answer, _ in
            DispatchQueue.main.async { then((answer as? HTTPURLResponse)?.statusCode == 200 ? data : nil) }
        }.resume()
    }
    private func keep(_ data: Data, as list: FreshList) {
        list.saved.map { try? data.write(to: $0, options: .atomic) }
        switch list {
        case .satellites, .orbits: readOrbits()
        case .famous: famous = Famous.newest
        case .beacons: break        // from the next start on
        }
    }
    /// The source has the orbits in two parts. Together with what was there, they have to pass the same check as a whole list.
    private func keep(_ part: Data, addingTo list: FreshList) {
        guard let new = try? JSONSerialization.jsonObject(with: part) as? [[String: Any]], !new.isEmpty else { return }
        let number = { (o: [String: Any]) in o["NORAD_CAT_ID"] as? Int }, known = Set(new.compactMap(number))
        let old = list.saved.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        if let all = try? JSONSerialization.data(withJSONObject: new + old.filter { number($0).map { !known.contains($0) } ?? false }), list.isSound(all) { keep(all, as: list) }
    }

    // MARK: Receiver

    func start(demo: Bool = false) {
        stop()
        stoppedByUser = false
        let chosen = demo ? nil : Receiver.choose(preferredReceiver), switches = demo != isDemo
        store.wait()
        isDemo = demo
        // The demo begins with the real plan and habits, and what it changes goes away with it.
        if switches {
            plan = Self.savedPlan; leftOut = Self.savedLeftOut; keeps = Self.savedKeeps; watchesSatellites = Self.savedSatellites; loadHabits(); stay = nil; pick(nil); lastTuned = demo ? nil : Self.savedTuned
            let began = Date()
            planeArchive.flush()
            planeArchive = demo ? PlaneArchive(folder: nil, made: { DemoTraffic.history(day: $0, before: began) }) : PlaneArchive(folder: home.appending(path: "Planes"))
        }
        receiver = chosen ?? .airspy
        let place = demo ? URL.temporaryDirectory.appending(path: "Demo") : home
        // Two stores for one folder would write over each other's list, so only the demo gets new ones, and whoever comes back from it.
        if demo || switches {
            opening += 1        // a recording that is still being opened belongs to the store before
            if demo { try? FileManager.default.removeItem(at: place) }
            loops = LoopStore(folder: demo ? URL.temporaryDirectory.appending(path: "DemoLoops") : home.appending(path: "Loops"))
            store = RecordingStore(folder: place, days: daysKept)
            mail = MessageStore(folder: place, days: Self.messageDays)
        } else { store.days = daysKept; mail.days = Self.messageDays }
        mail.tidy()
        loadDiary()
        mesh.begin(demo: demo, folder: place)
        let before = demo ? (all: [Signal](), isWhole: true) : SavedList.read(savedSignals)
        signals = before.all
            .filter { Date().timeIntervalSince($0.lastSeen) < Scanner.patience($0) }
        for i in signals.indices { signals[i].category = .current(signals[i]) }
        // Versions before 0.2 didn't note when a message came. Each of them is in the list of messages, with its time.
        for i in signals.indices where signals[i].category == .digital && signals[i].said == nil { signals[i].text = nil }
        for i in signals.indices where signals[i].category == .beacon && signals[i].station?.count == 1 { signals[i].station = nil }   // misread by an earlier version
        channels = demo ? [] : SavedList.read(savedChannels).all
        loadBookmarks()
        recordings = store.recordings
        channels = Channel.counting(recordings, in: channels)
        messages = Message.adding(mail.newest(Self.messagesShown), to: []).list; picture = nil; satellite = nil; guidance = [:]; clock = nil; ticking = [:]
        project = demo ? ["OH2B": .init(at: Date().addingTimeInterval(-700), hz: 14.1e6, snr: 14, dashes: 3), "CS3B": .init(at: Date().addingTimeInterval(-690), hz: 14.1e6, snr: 9, dashes: 2), "4X6TU": .init(at: Date().addingTimeInterval(-3_100), hz: 21.15e6, snr: 6, dashes: 1), "ZS6DN": .init(at: Date().addingTimeInterval(-19_000), hz: 18.11e6, snr: 7, dashes: 2), "JA2IGY": .init(at: Date().addingTimeInterval(-260_000), hz: 14.1e6, snr: 4)] : ((try? JSONDecoder().decode([String: BeaconProject.Heard].self, from: Data(contentsOf: savedProject))) ?? [:])
        for i in signals.indices where signals[i].isOnlyText { signals[i].loop = nil }      // kept by an earlier version
        rows = signals.flatMap(\.rows)
        said = demo ? [:] : ((try? JSONDecoder().decode([String: Said].self, from: Data(contentsOf: savedWords))) ?? [:])
        // If the list couldn't be read, it can't say which sounds aren't needed any more.
        if before.isWhole { loops.removeAll(except: Set(signals.filter { !$0.isOnlyText }.map(\.id))) }
        hf.clear()
        vhf = Strip(range: (chosen == .rtlsdr ? 48e6 : 60e6)...260e6)
        uhf = chosen == .rtlsdr ? Strip(range: 430e6...450e6) : nil
        sensors = []; strangers = []; remoteLog = RemoteLog(); cars = []; crafts = []; masts = []; watched = nil; hunt = nil; applied = nil; turns = TurnLog()
        session += 1
        let id = session, speaker = speaker
        // Everything from the scanner's thread is handed to the main thread, and ignored once a newer session began.
        func main(_ work: @escaping @MainActor () -> Void) { DispatchQueue.main.async { if id == self.session { work() } } }
        // What was recorded still counts when the receiver is off, until the demo begins or ends.
        weak let mine = store
        let own = store
        func kept(_ work: @escaping @MainActor () -> Void) { DispatchQueue.main.async { if mine === self.store { work() } } }
        store.changed = { all in kept { self.recordings = all; self.scribe.wake(); self.tell { $0.heard(all.filter { !self.isHidden($0.hz) }, at: Date()) } } }
        store.onError = { message in kept { self.storageError = message } }
        store.tidy()
        // The library and retention settings also apply when no hardware is available.
        let source: RadioSource
        do { source = demo ? DemoSource() : try chosen?.open() ?? { throw RadioError.notFound }() } catch {
            activity = .stopped(error.localizedDescription)
            let connected = Receiver.connected
            failed = (connected, Date(), failed.map { $0.connected == connected ? $0.times + 1 : 1 } ?? 1)
            return
        }
        failed = nil
        scribe.isAllowed = recordsConversations
        scanner = Scanner(source: source, loops: loops, recordings: store, known: signals, channels: channels, plan: plan, keepsTalk: recordsConversations, callbacks: .init(
            activity: { a, p in main { self.activity = a; self.firstSweep = p; if case .stopped = a { self.ended() } } },
            signals: { s in main { self.received(s) } },
            strip: { c, s, f in
                let levels = s.map { dB($0 / f) }, top = levels.max() ?? 0
                main { self.hf.add(levels, centre: c); self.vhf.add(levels, centre: c); self.uhf?.add(levels, centre: c); self.peak = (top, Date()) }
            },
            waterfall: { c, s, f in main { self.waterfall.add(s, floor: f, centre: c) } },
            audio: { speaker.live($0) },
            level: { v, o in main { self.level = (v, o) } },
            burst: { b in main { self.received(b) } },
            tyre: { t in main { self.received(t) } },
            decoded: { s, d in
                // A picture is ready only when its signal is over. It goes straight to its own store, which may just be making way for the demo's.
                if case .picture(let p) = d, p.progress >= 1 { own.add(Self.recording(of: p, from: s), picture: p) }
                kept { self.received(d, from: s) }
            },
            channels: { c in main { self.channels = c } },
            crafts: { c in main { self.received(c) } },
            masts: { m in main { self.masts.removeAll { $0.start == m.start }; self.masts.append(m); self.masts.sort { $0.start < $1.start } } }))
        running = true
        scanner?.watchSatellites(watchesSatellites)
        readOrbits()
        // Configure both receivers before the first sweep. A pause ended with the scanner before.
        if paused { activity = .idle }
        openSecond()
        settle()
        scanner?.start()
    }
    private(set) var receiver = Receiver.airspy
    /// Nil for whichever is plugged in.
    var preferredReceiver = Receiver(rawValue: UserDefaults.standard.string(forKey: "receiver") ?? "") {
        didSet { UserDefaults.standard.set(preferredReceiver?.rawValue, forKey: "receiver"); if preferredReceiver != oldValue, !isDemo, !stoppedByUser { start() } }
    }
    private var sensorWatch: SensorWatch?
    var hasSensorReceiver: Bool { sensorWatch != nil }

    func stop() {
        // A recording needs no receiver, so it plays on.
        if playing == .live { stopPlaying() }
        scanner?.stop()
        // It may be putting a conversation away, and until it lets go of the receiver nobody else can have it.
        scanner?.wait(atMost: 3)
        scanner = nil
        sensorWatch?.stop(); sensorWatch = nil
        running = false
        session += 1        // nothing the old scanner still says counts any more, except what it recorded
        save()
    }

    private func ended() { if playing == .live { speaker.stop(); playing = nil; current = nil }; scanner = nil; sensorWatch?.stop(); sensorWatch = nil; running = false; save() }

    /// The receivers plugged in when opening failed last, when, and how often in a row. Right after a restart the old thread
    /// may still hold it for a moment. After that another program may, so it's tried again only when something was plugged
    /// in or out, or after a while.
    @ObservationIgnored private var failed: (connected: [Receiver], at: Date, times: Int)?
    @ObservationIgnored private var secondTried = Date.distantPast
    /// Starts by itself when a receiver is plugged in while nothing is running, and takes a second one back when it returns.
    private func watchForReceiver() {
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                let connected = Receiver.connected
                if !self.running, !self.stoppedByUser, !connected.isEmpty, self.failed.map({ $0.connected != connected || Date().timeIntervalSince($0.at) > ($0.times < 3 ? 1 : 30) }) ?? true { self.start() }
                if self.wantsSecond, Date().timeIntervalSince(self.secondTried) > 10, self.openSecond() { self.settle() }
            }
        }
    }
    /// An RTL-SDR beside an Airspy takes what only it can hear. When it's unplugged, the Airspy does without it until it's back.
    private var wantsSecond: Bool { running && !isDemo && receiver == .airspy && sensorWatch == nil }
    /// True if it has one now.
    @discardableResult private func openSecond() -> Bool {
        guard wantsSecond else { return false }
        secondTried = Date()
        guard RTLSource.isConnected, let second = try? RTLSource() else { return false }
        let id = session
        func main(_ work: @escaping @MainActor () -> Void) { DispatchQueue.main.async { if id == self.session { work() } } }
        var watch: SensorWatch?
        watch = SensorWatch(second, burst: { b in main { self.received(b) } }, tyre: { t in main { self.received(t) } }, crafts: { c in main { self.received(c) } },
                            ended: { main { if let w = watch, self.sensorWatch === w { self.sensorWatch = nil; self.watched = nil; self.settle() } } })
        watch?.pause(paused)
        sensorWatch = watch
        return true
    }
    /// Set by the Stop button, so the receiver isn't started again behind the user's back.
    private var stoppedByUser = false

    func toggleReceiver() {
        if running {
            stoppedByUser = true
            stop()
            activity = .stopped("")
            firstSweep = nil
        } else { start() }
    }

    var paused: Bool { activity == .paused }
    func togglePause() {
        let pause = !paused
        scanner?.pause(pause)
        sensorWatch?.pause(pause)
    }

    private func received(_ s: [Signal]) {
        signals = s.filter { !$0.isByHand }
        rows = signals.flatMap(\.rows)
        tell { [signals] in $0.heard(signals, at: Date()) }
        if playing == nil, let still, Date().timeIntervalSince(still.since) > 120 { self.still = nil }
        let newest = signals.compactMap(\.loop?.recorded).max()
        if newest != lastSample { lastSample = newest; scribe.wake() }
        // What was tuned to by hand may turn out to be a signal that is in the list.
        if let c = current, let fresh = (s + rows.filter(\.isDABStation)).first(where: { $0.id == c.id && (!c.isByHand || $0.hz == c.hz && $0.mode == c.mode) }) ?? (c.isByHand && playing == .live ? signals.nearest(to: c.hz, c.mode) : nil) {
            if picked?.id == c.id { picked = fresh }
            current = fresh
        }
        if let p = picked, let fresh = rows.first(where: { $0.id == p.id }) ?? signals.first(where: { $0.id == p.id }) { picked = fresh }
        if Date().timeIntervalSince(lastSave) > 30 { save() }
    }

    private func save() {
        lastSave = Date()
        saveDiary()
        guard !isDemo, !signals.isEmpty, let data = try? JSONEncoder().encode(signals) else { return }
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try? data.write(to: savedSignals, options: .atomic)
        if let data = try? JSONEncoder().encode(channels) { try? data.write(to: savedChannels, options: .atomic) }
        let known = Set(signals.map(\.id))
        if let data = try? JSONEncoder().encode(said.filter { known.contains($0.key) }) { try? data.write(to: savedWords, options: .atomic) }
    }

    // MARK: Listening

    /// Where Live goes: the last frequency listened to live.
    struct Tuned: Codable, Equatable { var hz: Double, mode: Mode, service: UInt32? = nil }
    /// The demo's frequencies are made up, so it keeps its own and forgets them.
    private(set) var lastTuned: Tuned? = AppModel.savedTuned {
        didSet { if !isDemo { UserDefaults.standard.set(lastTuned.flatMap { try? JSONEncoder().encode($0) }, forKey: "lastTuned") } }
    }
    private static var savedTuned: Tuned? { UserDefaults.standard.data(forKey: "lastTuned").flatMap { try? JSONDecoder().decode(Tuned.self, from: $0) } }
    /// Somebody about to listen live is first told that everything else stops, once each time the app starts, until they say
    /// not to.
    private(set) var asksLive: Signal?
    @ObservationIgnored private var toldLive = false
    private var warnsLive: Bool { !toldLive && !UserDefaults.standard.bool(forKey: "livesWithoutWarning") }
    func goLive(_ s: Signal, warnAgain: Bool) {
        toldLive = true
        if !warnAgain { UserDefaults.standard.set(true, forKey: "livesWithoutWarning") }
        asksLive = nil
        listen(s)
    }
    func stayScanning(warnAgain: Bool) {
        if !warnAgain { UserDefaults.standard.set(true, forKey: "livesWithoutWarning") }
        asksLive = nil
    }
    // MARK: Long live

    /// After five minutes live the receiver goes back to scanning, a minute after saying so, unless told to stay.
    enum LongLive: String, CaseIterable { case ask, stay, goBack }
    static let liveLimit = 300.0, liveWarning = 60.0
    var longLive = LongLive(rawValue: UserDefaults.standard.string(forKey: "longLive") ?? "") ?? .ask {
        didSet { UserDefaults.standard.set(longLive.rawValue, forKey: "longLive") }
    }
    /// The answer For Today, kept as the day it was given.
    var staysLiveToday: Bool {
        get { _ = longLiveChanged; return (UserDefaults.standard.object(forKey: "liveStaysOn") as? Date).map(Calendar.current.isDateInToday) ?? false }
        set { UserDefaults.standard.set(newValue ? Date() : nil, forKey: "liveStaysOn"); longLiveChanged.toggle() }
    }
    /// So that Settings sees `staysLiveToday` change.
    private var longLiveChanged = false
    /// When the receiver goes back to scanning, while it says so.
    private(set) var backToScanning: Date?
    @ObservationIgnored private var liveSince: Date?
    @ObservationIgnored private var staysThisTime = false
    @ObservationIgnored private var liveClock: Timer?
    enum LiveAnswer { case always, thisTime, today, never }
    func answerLongLive(_ a: LiveAnswer) {
        backToScanning = nil
        switch a {
        case .always: longLive = .stay
        case .thisTime: staysThisTime = true
        case .today: staysLiveToday = true
        case .never: longLive = .goBack; stopPlaying()
        }
    }
    private func startedLive() {
        liveSince = Date(); staysThisTime = false; backToScanning = nil
        liveClock?.invalidate()
        liveClock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkLongLive() } }
    }
    private func endedLive() { liveClock?.invalidate(); liveClock = nil; liveSince = nil; backToScanning = nil }
    private func checkLongLive() {
        guard playing == .live, let since = liveSince else { return endedLive() }
        if let b = backToScanning { if Date() >= b { backToScanning = nil; stopPlaying() }; return }
        guard Date().timeIntervalSince(since) >= Self.liveLimit, !staysThisTime, !staysLiveToday else { return }
        switch longLive {
        case .stay: staysThisTime = true
        case .goBack: stopPlaying()
        case .ask: backToScanning = Date().addingTimeInterval(Self.liveWarning)
        }
    }

    /// Back to the last frequency listened to live.
    func goBackLive() {
        guard let t = lastTuned else { return }
        if t.mode == .dab { if let s = station(t) { listen(s) } } else { listen(hz: t.hz, mode: t.mode) }
    }
    var canGoBackLive: Bool { lastTuned.map { $0.mode == .dab ? station($0).map(canPlay) ?? false : canListen(hz: $0.hz) } ?? false }
    private func station(_ t: Tuned) -> Signal? { rows.first { $0.service == t.service && abs($0.hz - t.hz) < 1_000 } }
    /// DAB needs the whole block of 1.5 MHz at once, which only the RTL-SDR takes in.
    /// The list may still have signals that only another receiver could hear.
    func canPlay(_ s: Signal) -> Bool { s.playable && receiver.covers(s.hz) && (s.mode != .dab || receiver == .rtlsdr) }

    func listen(_ s: Signal) {
        // A bookmark only stands in for a signal. What is received there belongs to a real one.
        if s.isAway { return listen(hz: s.hz, mode: s.mode) }
        guard canPlay(s), running else { return }
        if playing != .live, warnsLive { asksLive = s; return }
        lastTuned = Tuned(hz: s.hz, mode: s.mode, service: s.service)
        if playing != .live { startedLive() }      // tuning elsewhere while live doesn't start the five minutes again
        pickedID = nil
        current = s
        picked = s
        playing = .live
        applied = nil       // the scanner drops everything for this
        waterfall.clear()
        applySound()
        opening += 1
        speaker.startLive()
        scanner?.listen(s.hz, s.mode, service: s.service)       // which also ends a pause
        sensorWatch?.pause(false)
        keepStill { $0.signals.contains(s.id) || $0.bookmarks.contains(s.id) }
    }

    /// Whether typing this frequency goes anywhere.
    func canListen(hz: Double) -> Bool { running && receiver.covers(hz) && BandPlan.usualMode(at: hz) != .none }
    func listen(hz: Double, mode: Mode? = nil) {
        guard receiver.covers(hz) else { return }
        let band = BandPlan.band(at: hz), mode = mode ?? BandPlan.usualMode(at: hz)
        guard mode != .none else { return }
        if let known = signals.nearest(to: hz, mode) { return listen(known) }
        listen(Signal(id: Signal.byHand, hz: hz, mode: mode, name: BandPlan.landmark(near: hz)?.name ?? band?.name ?? "Between bands", band: band?.name ?? "",
                      category: band?.category ?? .other, snr: 0, firstSeen: Date(), lastSeen: Date()))
    }

    /// What a click on a signal in the list does. Its recording is what there surely is to hear; without one, the receiver goes there.
    func open(_ s: Signal) {
        picked = s; pickedID = nil
        if s.loop == nil { listen(s) } else if playing == .loop, current?.id == s.id { stopPlaying() } else { playLoop(s) }
    }
    /// A DAB block, or a station of it that can't be played, opens to show what was read.
    func canOpen(_ s: Signal) -> Bool { s.loop != nil || canPlay(s) && running || s.band == Detector.dabBand }

    func playLoop(_ s: Signal) {
        let again = repeatsIn(Subject.of(s))
        guard s.loop != nil, let sound = Speaker.read(loops.audio(s.id)) else { return }
        opening += 1
        speaker.play(sound, repeats: again)
        repeats = again
        playsAll = false
        keepStill { $0.signals.contains(s.id) || $0.bookmarks.contains(s.id) }
        scanner?.stopListening()     // the receiver goes on exploring while a recording plays
        pickedID = nil
        current = s
        picked = s
        playing = .loop
        applySound()
        readKeys(s)
        readClock(s, recorded: s.loop!.recorded)
        scribe.wake()
    }

    /// What was said in the last minute heard of each signal.
    private(set) var said: [String: Said] = [:]
    @ObservationIgnored private var lastSample: Date?
    /// Voices only. The words stay until those of a newer minute are there.
    func words(_ s: Signal) -> String? { s.loop == nil ? nil : said[s.id]?.text }
    func isAirport(_ s: Signal) -> Bool { s.category == .aircraft && words(s).map(Transcriber.isAirportInformation) == true }
    private func piece(_ r: Recording) -> Scribe.Piece { .init(key: r.id.uuidString, recording: r, file: store.url(r)) }
    /// That minute, as a recording for the transcriber.
    private func sample(_ s: Signal) -> Scribe.Piece? {
        guard !isDemo, let l = s.loop else { return nil }
        let before = said[s.id].flatMap { $0.recorded == l.recorded ? $0.words : nil }
        return .init(key: "\(s.id) \(l.recorded.timeIntervalSinceReferenceDate)",
                     recording: Recording(kind: .visit, hz: s.hz, mode: s.mode, name: s.name, station: s.station, band: s.band, category: s.category, start: l.recorded, seconds: l.seconds, snr: s.snr, words: before), file: loops.audio(s.id))
    }

    // MARK: Recordings

    var playingRecording: Recording? { if case .recording(let id) = playing { recordings.first { $0.id == id } } else { nil } }
    func file(_ r: Recording) -> URL { store.url(r) }

    /// Counts what was asked for, because a long recording takes a moment to open and somebody may want something else by then.
    @ObservationIgnored private var opening = 0 { didSet { isOpening = false } }
    /// While it opens, what played before goes on, and its end mustn't get in the way of what was asked for.
    @ObservationIgnored private var isOpening = false
    @ObservationIgnored private var endedMeanwhile = false
    func play(_ r: Recording, all: Bool = false) {
        guard r.kind != .picture else { return }
        opening += 1
        let file = store.url(r), mine = opening
        guard r.seconds > 120 else { if let s = Speaker.read(file) { play(r, s, all: all) }; return }
        isOpening = true; endedMeanwhile = false
        Task {
            let s = await Task.detached(priority: .userInitiated) { Speaker.read(file) }.value
            guard opening == mine else { return }
            isOpening = false
            if let s { play(r, s, all: all) } else if endedMeanwhile { stopPlaying() }
        }
    }
    private func play(_ r: Recording, _ sound: Speaker.Sound, all: Bool) {
        let again = !all && repeatsIn(Subject.of(r.category, r.hz))
        speaker.play(sound, repeats: again)
        playsAll = all
        // Earlier recordings of a signal can be played from the list of signals, which then stays too.
        keepStill { $0.recordings.contains(r.id) || recordings(on: page).isEmpty }
        scanner?.stopListening()
        repeats = again
        playing = .recording(r.id)
        pickedID = r.id
        mark([r], heard: true)
        current = signals.first { $0.mode == r.mode && abs($0.hz - r.hz) < 50 }
            ?? Signal(id: Signal.byHand, hz: r.hz, mode: r.mode, name: r.name, band: r.band, category: r.category, snr: r.snr, firstSeen: r.start, lastSeen: r.start)
        applySound()
        picked = current
        readKeys(current!)
        readClock(current!, recorded: r.start)
    }
    /// The recording received after this one, or before it with -1, for the buttons beside the player.
    func playNext(_ step: Int = 1) {
        guard let r = playingRecording else { return stopPlaying() }
        let list = (page == .library ? library : page == .recordings ? everything : conversations).filter { $0.kind != .picture }
        guard let i = list.firstIndex(where: { $0.id == r.id }), list.indices.contains(i - step) else { return stopPlaying() }
        play(list[i - step], all: playsAll)
    }
    /// The last minute changes all the time; this keeps it as it is now.
    func saveLoop(_ s: Signal) {
        guard let loop = s.loop, savedLoop(s) == nil else { return }
        store.keep(loops.audio(s.id), as: Recording(kind: .visit, hz: s.hz, mode: s.mode, name: s.name, station: s.station, band: s.band, category: s.category,
                                                    start: loop.recorded.addingTimeInterval(-loop.seconds), seconds: loop.seconds, snr: s.snr, text: s.text, heard: true,
                                                    words: said[s.id].flatMap { $0.recorded == loop.recorded ? $0.words : nil }))
    }
    func savedLoop(_ s: Signal) -> Recording? { s.loop.flatMap { l in recordings.first { $0.saved && $0.hz == s.hz && abs($0.start.addingTimeInterval($0.seconds).timeIntervalSince(l.recorded)) < 1 } } }
    func mark(_ list: [Recording], heard: Bool) { store.mark(list, heard: heard) }
    func save(_ r: Recording, _ on: Bool, note: String? = nil) { store.save(r, on, note: note) }
    func delete(_ r: Recording) { if playing == .recording(r.id) { stopPlaying() }; if pickedID == r.id { pick(nil) }; store.delete([r]); tell { $0.forget(r.id) }; saveDiary() }

    func isHidden(_ hz: Double) -> Bool { plan.blocks(hz) || !plan.wants(hz) && constant.contains { abs($0.hz - hz) < ChatterPlan.width } }
    /// Frequencies left out because they never stop.
    var constant: [Channel] { channels.filter { $0.lastVoice != nil && $0.isConstant() }.sorted { $0.hz < $1.hz } }
    var chatter: [Recording] {
        let hidden = plan.blocked.map(\.hz) + constant.map(\.hz).filter { !plan.wants($0) }
        return matching(recordings.filter { r in r.kind == .chatter && !hidden.contains { abs($0 - r.hz) < ChatterPlan.width } })
    }
    /// Not yet heard, whatever is being searched for.
    var newConversations: Int { let hidden = plan.blocked.map(\.hz) + constant.map(\.hz).filter { !plan.wants($0) }; return recordings.count { r in r.kind == .chatter && !r.heard && !hidden.contains { abs($0 - r.hz) < ChatterPlan.width } } }
    /// Where the conversations on the page come from: nil for near and far.
    var distance: Distance? { didSet { arrangeAgain() } }
    var conversations: [Recording] { distance.map { d in chatter.filter { Distance.of($0.hz) == d } } ?? chatter }
    /// A frequency whose conversations aren't recorded, or wouldn't be if nobody had asked for them.
    struct Skipped: Identifiable { enum Why { case blocked, constant, wanted }; var hz: Double, name: String, why: Why; var id: Double { hz } }
    var skipped: [Skipped] {
        let all = plan.blocked.map { Skipped(hz: $0.hz, name: $0.name, why: .blocked) }
            + constant.filter { !plan.blocks($0.hz) }.map { Skipped(hz: $0.hz, name: BandPlan.band(at: $0.hz)?.name ?? "", why: plan.wants($0.hz) ? .wanted : .constant) }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return all.filter { s in (distance == nil || Distance.of(s.hz) == distance) && (q.isEmpty || [s.name, megahertz(s.hz)].contains { $0.lowercased().contains(q) }) }.sorted { $0.hz < $1.hz }
    }
    /// The newest conversation recorded there before it was skipped.
    func latest(on hz: Double) -> Recording? { recordings.filter { $0.kind == .chatter && abs($0.hz - hz) < ChatterPlan.width }.max { $0.start < $1.start } }
    /// How much a frequency is used, as far as the receiver was there to notice. Whatever never stops is left out.
    struct Usage: Identifiable {
        enum Order: String, CaseIterable { case times = "Transmissions", seconds = "Time on the air", recent = "Last heard", frequency = "Frequency" }
        let hz: Double, mode: Mode, name: String, times: Int, seconds: Double, last: Date, since: Date
        var id: String { Signal.id(hz, mode) }
    }
    private func counts(_ c: Channel) -> Bool { (c.transmissions ?? 0) > 0 && !plan.blocks(c.hz) && !c.isConstant() }
    /// What is known about a place where people talk, such as the call sign of the repeater there.
    func channel(of s: Signal) -> Channel? { channels.filter { abs($0.hz - s.hz) < ChatterPlan.width }.min { abs($0.hz - s.hz) < abs($1.hz - s.hz) } }
    func usage(of s: Signal) -> Channel? {
        guard [.am, .nfm, .usb, .lsb].contains(s.mode), ![.radio, .beacon, .digital, .image].contains(s.category) else { return nil }
        return channels.filter { $0.mode == s.mode && abs($0.hz - s.hz) < (s.mode == .usb || s.mode == .lsb ? 1_500 : 60) && counts($0) }.min { abs($0.hz - s.hz) < abs($1.hz - s.hz) }
    }
    var usage: [Usage] {
        // The newest name of each place. Recordings come newest first.
        var names: [Int: String] = [:]
        for r in recordings where r.kind == .chatter { let k = Int((r.hz / 100).rounded()); if names[k] == nil { names[k] = r.title } }
        let all = channels.filter(counts).map { c in
            Usage(hz: c.hz, mode: c.mode, name: bookmarks.name(c.hz, c.mode) ?? c.call ?? names[c.id] ?? BandPlan.band(at: c.hz)?.name ?? "", times: c.transmissions!, seconds: c.airtime ?? 0, last: c.lastUse ?? c.since, since: c.counted ?? c.since)
        }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased(), list = all.filter { u in (distance == nil || Distance.of(u.hz) == distance) && (q.isEmpty || [u.name, megahertz(u.hz)].contains { $0.lowercased().contains(q) }) }
        switch usageOrder {
        case .times: return list.sorted { ($0.times, $0.seconds, $0.hz) > ($1.times, $1.seconds, $1.hz) }
        case .seconds: return list.sorted { ($0.seconds, $0.hz) > ($1.seconds, $1.hz) }
        case .recent: return list.sorted { $0.last > $1.last }
        case .frequency: return list.sorted { $0.hz < $1.hz }
        }
    }
    var usageOrder = remembered("usageOrder", Usage.Order.recent) { didSet { UserDefaults.standard.set("\(usageOrder)", forKey: "usageOrder") } }
    var everything: [Recording] { matching(recordings) }
    var library: [Recording] { matching(recordings.filter(\.saved)) }
    func all(_ p: Page) -> [Recording] { recordings(on: p) }
    private func recordings(on p: Page?) -> [Recording] { switch p { case .subject(.people): conversations; case .recordings: everything; case .library: library; default: [] } }
    /// What the page lists, and how many newer ones wait because somebody is busy with a line.
    func listed(_ p: Page) -> (list: [Recording], waiting: Int) {
        let now = recordings(on: p)
        guard let still, page == p else { return (now, 0) }
        return (still.recordings.arrange(now), still.recordings.rest(now).count)
    }

    // MARK: Lists that stay put

    /// The lists as they were when somebody clicked a line.
    private struct Still { let signals: Held<String>, bookmarks: Held<String>, recordings: Held<UUID>; var since = Date() }
    private var still: Still?
    /// All signals that a list of this page can have. Nil where there is no such list.
    private var everyLine: Choice? { switch page { case .subject(let s): Choice(subject: s); case .everything, .bookmarks: .all; default: nil } }
    private func held(_ c: Choice) -> Still? { everyLine?.subject == c.subject && everyLine != nil ? still : nil }
    /// A click on another line of the same list doesn't change it either. `knows` says whether the line is there.
    private func keepStill(_ knows: (Still) -> Bool) {
        if let still, knows(still) { self.still!.since = Date(); return }
        still = nil
        still = Still(signals: Held(everyLine.map { worthShowing($0).map(\.id) } ?? []), bookmarks: Held((page == .library ? .all : everyLine).map { bookmarked($0).map(\.id) } ?? []), recordings: Held(recordings(on: page).map(\.id)))
    }
    /// Puts everything where it belongs now, with what has arrived since. Then it stays like that if something is still playing.
    func arrangeAgain() {
        still = nil
        if playing != nil { keepStill { _ in false } }
    }
    /// Counts how often somebody asked for that, because the list then begins at the top again.
    private(set) var asked = 0
    func showNew() { asked += 1; arrangeAgain() }
    /// How many signals the list doesn't show yet, or nil if it is as it should be.
    func waiting(_ c: Choice) -> Int? {
        guard let still = held(c) else { return nil }
        let now = worthShowing(c), new = still.signals.rest(now).count
        return new > 0 || now.map(\.id) != shown(c).map(\.id) ? new : nil
    }
    func recordings(of s: Signal) -> [Recording] { recordings.filter { $0.mode == s.mode && abs($0.hz - s.hz) < (s.mode == .usb || s.mode == .lsb ? 600 : 50) } }

    private func matching(_ list: [Recording]) -> [Recording] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? list : list.filter { r in [r.name, r.station, r.band, r.note, r.text, r.words?.text, megahertz(r.hz)].contains { $0?.lowercased().contains(q) == true } }
    }

    func block(_ hz: Double, _ name: String) { if !plan.blocks(hz) { plan.blocked.append(.init(hz: hz, name: name, since: Date())) }; plan.wanted.removeAll { abs($0 - hz) < ChatterPlan.width } }
    func unblock(_ hz: Double) { plan.blocked.removeAll { abs($0.hz - hz) < ChatterPlan.width } }
    func want(_ hz: Double) { if !plan.wants(hz) { plan.wanted.append(hz) } }
    func unwant(_ hz: Double) { plan.wanted.removeAll { abs($0 - hz) < ChatterPlan.width } }
    func sizes() -> (saved: Int, other: Int) { store.size() }
    func showLibrary() { NSWorkspace.shared.activateFileViewerSelecting([store.libraryFolder]) }

    // MARK: Voice filter

    /// Broadcasters send music, which the filter would take for noise. Digital modes and Morse aren't speech at all.
    var isFiltering: Bool {
        guard let s = current else { return false }
        switch filteringHere {
        case .off: return false
        case .on: return true
        case .automatic: return [.am, .nfm, .usb, .lsb].contains(s.mode) && ![.radio, .digital, .image, .beacon].contains(s.category)
        }
    }
    private func applySound() { speaker.filtersVoice = isFiltering; speaker.strength = strengthHere; speaker.volume = volumeHere }

    // MARK: What was set by hand for one frequency

    /// Turns recorded voices into text.
    let scribe = Scribe()

    private(set) var habits = Habits() { didSet { if habits != oldValue { applySound(); saveHabits() } } }
    var habit: Habit? { current.flatMap { habits.at($0.hz, $0.mode) } }
    private func change(_ how: (inout Habit) -> Void) { if let s = current { habits.change(s.hz, s.mode, how) } }
    var filteringHere: VoiceFilter.Use { get { habit?.filter ?? filtering } set { change { $0.filter = newValue } } }
    var strengthHere: VoiceFilter.Strength { get { habit?.strength ?? filterStrength } set { change { $0.strength = newValue } } }
    var volumeHere: Float { get { habit?.volume ?? volume } set { change { $0.volume = newValue } } }
    func forgetHabit() { if let s = current { habits.forget(s.hz, s.mode) } }
    func forgetHabits() { habits = Habits() }
    private var savedHabits: URL { home.appending(path: "habits.json") }
    private var habitsAreDue = false
    /// A moment later, because the volume changes many times while its slider moves.
    private func saveHabits() {
        guard !isDemo, !habitsAreDue else { return }
        habitsAreDue = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in writeHabits() }
    }
    private func writeHabits() {
        guard habitsAreDue, !isDemo else { return }
        habitsAreDue = false
        try? JSONEncoder().encode(habits).write(to: savedHabits, options: .atomic)
    }
    /// The demo has habits of its own, which go with it.
    private func loadHabits() {
        habitsAreDue = false
        habits = isDemo ? Habits() : (try? Data(contentsOf: savedHabits)).flatMap { try? JSONDecoder().decode(Habits.self, from: $0) } ?? Habits()
    }

    // MARK: Decoded

    private nonisolated static func recording(of p: Picture, from s: Signal) -> Recording {
        Recording(id: p.id, kind: .picture, hz: s.hz, mode: s.mode, name: p.mode == Fax.mode && !s.name.hasPrefix("Weather maps") ? "Weather maps" : p.mode == Hell.mode ? Hell.mode : s.name.isEmpty ? "Picture" : s.name, band: s.band, category: s.category, start: Date(), seconds: 0, snr: s.snr, text: p.note ?? "Picture in \(p.mode) format")
    }
    private func received(_ d: Decoded, from s: Signal) {
        switch d {
        case .slot(_, let m): add(m.sorted { ($0.snr ?? 0) > ($1.snr ?? 0) })
        case .message(let m): add([m])
        case .picture(let p):
            picture = (s.key, s.hz, p, Date())
        case .guidance(let g): guidance[s.key] = g
        case .clock(let t): clock = (t, Date().timeIntervalSince(t)); tell { $0.heardClock(t, s, at: Date()) }
        case .navy, .ensemble: break        // what a DAB block carries comes with the signal
        case .ticking(let t): ticking[s.key] = (t, Date())
        case .beat(let b): strip.add(b, of: s.key)
        case .beacon(let call, let h): project[call] = h; tell { $0.heard(call, h, at: Date()) }; if !isDemo { try? JSONEncoder().encode(project).write(to: savedProject, options: .atomic) }
        case .satellite(let t): satellite = (s.key, t, Date()); if t.frames > 0 { tell { $0.heardSatellite(s, at: Date()) } }
        }
    }
    private func add(_ new: [Message]) {
        let (all, added) = Message.adding(new, to: messages)
        messages = Array(all.prefix(Self.messagesShown))
        mail.add(added)
        tell { [place] in $0.heard(added, from: place, at: Date()) }
    }
    /// Messages from around the frequency being listened to.
    func explanation(_ s: Signal) -> HowItWorks {
        if isAirport(s) { return .airport }
        return .of(s, read: s.id == picked?.id ? messages(around: s).first?.kind : nil, guidance: guidance(s), picture: drawing(s) ?? picture.flatMap { $0.signal == s.key && $0.picture.mode != Hell.mode ? $0.picture : nil })
    }
    /// Letters drawn in Hellschreiber. Others type at the same place, so they make room again two minutes after the end.
    func drawing(_ s: Signal) -> Picture? { picture.flatMap { $0.signal == s.key && $0.picture.mode == Hell.mode && Date().timeIntervalSince($0.at) < 120 ? $0.picture : nil } }
    /// What was measured just now, or else the last time.
    func guidance(_ s: Signal) -> Guidance? { guidance[s.key] ?? s.direction }
    func messages(around s: Signal) -> [Message] {
        messages.filter { $0.hz >= s.hz - (s.mode == .lsb ? 3_100 : 100) && $0.hz <= s.hz + (s.mode == .usb ? 3_100 : 100) }
    }

    func stopPlaying() {
        opening += 1
        scanner?.stopListening()
        speaker.stop()
        playsAll = false
        playing = nil
        current = nil
    }

    var progress: Double { get { speaker.progress } set { speaker.progress = newValue } }
    /// How loud the recording being played is from beginning to end, and its length.
    var outline: [Float] { speaker.outline }
    var playingSeconds: Double { speaker.seconds }

    /// The Morse code in the recording being played, with the time of every dot and dash, as far as it has been read.
    private(set) var keyed = KeyStrip([])
    /// A beacon's recording was searched, and its name isn't in there.
    private(set) var lacksName = false
    private var keysWanted = 0
    /// The last minute of a time signal, read from the recording that plays, unless the station was received live after it.
    private func readClock(_ s: Signal, recorded: Date) {
        guard BandPlan.landmark(near: s.hz)?.isClock == true else { return }
        if let t = ticking[s.key], !t.state.isRecorded, t.at > recorded { return }
        let x = speaker.sound, station = TimeSignal.Station(hz: s.hz)
        DispatchQueue.global(qos: .userInitiated).async {
            let state = TimeSignal.read(x, rate: LoopStore.rate, station: station)
            DispatchQueue.main.async { MainActor.assumeIsolated { if self.current?.id == s.id, self.playing != .live { self.ticking[s.key] = (state, recorded) } } }
        }
    }
    private func readKeys(_ s: Signal) {
        keysWanted += 1; keyed = KeyStrip([]); lacksName = false
        let wanted = keysWanted, x = speaker.sound, mark = BandPlan.landmark(near: s.hz)
        let isText = s.mode == .cw && mark?.isNavy != true && mark?.teletype == nil && mark?.isClock != true, isBeacon = s.mode == .am && s.category == .beacon
        guard isText || isBeacon else { return }
        @Sendable func show(_ w: [Morse.Word]) -> Bool {
            let strip = KeyStrip(w)
            return DispatchQueue.main.sync { MainActor.assumeIsolated { if self.keysWanted == wanted { self.keyed = strip; return true }; return false } }
        }
        let station = s.station
        DispatchQueue.global(qos: .userInitiated).async {
            if isBeacon {
                for tones in [980.0...1_060, 380.0...420] {
                    if let name = station ?? Morse.name(x, tones: tones), case let w = Morse.find(name, in: x, tones: tones), !w.isEmpty { _ = show(w); return }
                }
                DispatchQueue.main.async { MainActor.assumeIsolated { if self.keysWanted == wanted { self.lacksName = true } } }
                return
            }
            // A long conversation takes a while, so it appears piece by piece.
            let text = MorseText(), step = Int(14 * Speaker.rate)
            for k in stride(from: 0, to: x.count, by: step) {
                text.hear(Array(x[k..<min(x.count, k + step)])); text.read(waiting: true)
                guard show(text.words) else { return }
            }
        }
    }
    func loopFile(_ s: Signal) -> URL { loops.audio(s.id) }

    // MARK: Sensors

    var listeningForSensors: Bool { !paused && (activity == .sensors || activity == .turn(.sensors) || hasSensorReceiver && (focus == .sensors || watched == nil && isOn(.sensors))) }
    var canReachSensors: Bool { isDemo || receiver == .rtlsdr || AirspySource.reachesSensors(converted: converted * 1e6) }

    /// Plays the last message of a sensor.
    let replay = Replay()
    func play(_ t: Telegram, slowly: Bool = true) {
        if playing != nil { stopPlaying() }
        replay.play(t, slowly: slowly, volume: volume)
    }

    /// The search for one thermometer, if there is one. It waits while another page is open.
    var hunt: Hunt?
    func find(_ s: Sensor?) {
        hunt = s.map { Hunt(key: $0.id, rhythm: $0.rhythm) }
        if listensAlone == .sensors { applied = nil }      // it has to know what to look for
        settle()
    }
    /// What the receiver needs to know for it.
    private func homing() -> Homing? {
        guard let hunt else { return nil }
        let id = session
        return Homing(hunt.key, every: hunt.rhythm.every) { news in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard self.session == id, self.hunt?.key == hunt.key else { return }
                switch news {
                case .level(let v): self.hunt?.level = v
                case .turned(let v): self.hunt?.down = v
                case .heard(let v, let cut):
                    self.hunt?.heard(.init(strength: v, isCut: cut), at: Date())
                    if self.beeps { self.beeper.beep(v) }
                }
            } }
        }
    }
    /// One tone for each transmission, higher when it's stronger, for people who look into drawers and not at the Mac.
    var beeps = UserDefaults.standard.object(forKey: "beeps") as? Bool ?? true { didSet { UserDefaults.standard.set(beeps, forKey: "beeps") } }
    private let beeper = Beeper()

    // MARK: Phone masts

    /// What phone masts sent when the bands were last measured, a range at a time. Not saved: they are measured again within minutes.
    private(set) var masts: [Masts.Sweep] = []
    var carriers: [Masts.Carrier] { masts.flatMap(\.carriers) }

    // MARK: Planes and ships

    /// Those heard within the last minutes. The diary keeps a line for each, and the archive where planes were.
    private(set) var crafts: [Craft] = []
    /// Where planes were in the last month, for the replay. The demo's is in memory and makes up its past.
    private(set) var planeArchive = PlaneArchive(folder: URL.applicationSupportDirectory.appending(path: "RabbitSDR/Planes"))
    func crafts(_ t: Craft.Traffic) -> [Craft] { crafts.filter { ($0.kind == .plane) == (t == .planes) } }
    /// Planes stay in their list for an hour, greyed once nothing was heard of them for five minutes: they have flown on.
    static let planesKept = 3_600.0, planeQuiet = 300.0
    static func isQuiet(_ c: Craft, at now: Date = Date()) -> Bool { c.kind == .plane && now.timeIntervalSince(c.lastSeen) >= planeQuiet }
    /// Those that are still around, to count and to say which is nearest.
    func inSight(_ t: Craft.Traffic) -> [Craft] { let now = Date(); return crafts(t).filter { !Self.isQuiet($0, at: now) } }
    /// What the second receiver was asked to listen for, if there is one.
    private var watched: Craft.Traffic?
    /// What a receiver listens for and for nothing else.
    var watching: Craft.Traffic? { if hasSensorReceiver { return watched }; if case .crafts(let t) = activity { return t }; return nil }
    /// Between turns, those heard the last time stay in sight.
    private static let remembered = 600.0

    private func received(_ c: [Craft]) {
        let here = harbour, now = Date()
        Planes.home = here.map { ($0.latitude, $0.longitude) }
        tell { $0.heard(c, at: now) }
        crafts = Craft.merging(c.map { var c = $0; c.measure(from: here); return c }, into: crafts)
        for x in c { known[x.id] = crafts.first { $0.id == x.id } }
        planeArchive.note(crafts(.planes), at: now)
        forgetCrafts()
    }
    /// Since when a receiver listens for nothing else. Those heard before keep their ten minutes.
    @ObservationIgnored private var watchingSince: (traffic: Craft.Traffic, at: Date)?
    private func forgetCrafts() {
        let now = Date(), w = watching
        // The diary keeps its lines as long as the recordings, and so long the planes and ships it names can be shown.
        known = known.filter { now.timeIntervalSince($0.value.lastSeen) < Double(daysKept) * 86_400 }
        if w != watchingSince?.traffic { watchingSince = w.map { ($0, now) } }
        let stays = crafts.filter { x in
            let t: Craft.Traffic = x.kind == .plane ? .planes : .ships
            // While the receiver listens all the time, one that falls silent is gone. The one somebody came for stays.
            let live = watchingSince.map { $0.traffic == t && x.lastSeen >= $0.at } ?? false
            return x.id == sought?.id || now.timeIntervalSince(x.lastSeen) < (t == .planes ? Self.planesKept : live ? CraftWatch.patience(t) : Self.remembered)
        }
        if stays.count < crafts.count { crafts = stays }
    }
    /// The last one in the diary, for when none is in sight.
    func lastHeard(_ t: Craft.Traffic) -> Craft? { known.values.filter { ($0.kind == .plane) == (t == .planes) && $0.kind != .mark }.max { $0.lastSeen < $1.lastSeen } }
    /// The planes and ships of the demo are where nothing is, in the Bermuda Triangle.
    var harbour: Globe? { isDemo ? Globe(zone: "America/Nassau") : place }
    /// From where the distances in the diary count: the same as on the page the line leads to.
    func origin(of e: Diary.Entry) -> Globe? { e.kind == .plane || e.kind == .ship ? harbour : place }
    /// Those in the diary, as they were heard last, and the one that was clicked there.
    @ObservationIgnored private var known: [String: Craft] = [:]
    private var sought: Craft?

    private func received(_ t: TyreCatcher.Heard) { Car.add(t, to: &cars); tell { $0.heard(t.tyre, snr: t.snr, at: t.time) } }
    private func received(_ b: Burst) {
        if let r = Sensors.read(b) {
            tell { $0.heard(r, snr: b.snr, hz: b.hz, at: b.time) }
            if let i = sensors.firstIndex(where: { $0.id == r.key }) { sensors[i].heard(r, b) } else { sensors.append(Sensor(r, b)) }
        } else if let p = Remotes.recognise(b) {
            pressed(p, b)
        } else if let d = Sensors.describe(b) {
            if let i = strangers.firstIndex(where: { $0.timing == d.timing }) {
                strangers[i].times += 1; strangers[i].lastSeen = b.time; strangers[i].snr = b.snr
                if !d.bits.isEmpty { strangers[i].bits = d.bits; if strangers[i].seen.count < 2 { strangers[i].seen.insert(d.bits) } }
            } else {
                strangers.append(Stranger(timing: d.timing, bits: d.bits, seen: d.bits.isEmpty ? [] : [d.bits], snr: b.snr, lastSeen: b.time))
                if strangers.count > 30 { strangers.removeFirst() }
            }
        }
    }

    /// Remote controls heard in this run of the app, without their codes.
    private var remoteLog = RemoteLog()
    var remotes: [Remote] { remoteLog.all }
    private func pressed(_ p: Press, _ b: Burst) {
        guard let r = remoteLog.add(p, b) else { return }
        tell { $0.pressed(r.name, p, hz: b.hz, snr: b.snr, at: b.time) }
    }

    // MARK: Diary

    /// Newest first. Only what somebody sees is here; the rest of the diary needs no redrawing.
    private(set) var diary: [Diary.Entry] = []
    @ObservationIgnored private var teller = Diary()
    var storageError: String?
    @ObservationIgnored private lazy var diaryStore = DiaryStore(file: home.appending(path: "diary.json")) { [weak self] message in
        DispatchQueue.main.async { self?.storageError = message }
    }
    private func tell(_ how: (inout Diary) -> Void) {
        let before = teller.version
        how(&teller)
        if teller.version != before { diary = teller.entries }
    }
    private func loadDiary() {
        teller = isDemo ? Diary() : diaryStore.load()
        teller.tidy(days: daysKept)
        known = [:]; diary = teller.entries
    }
    private func saveDiary() {
        tell { $0.tidy(days: daysKept) }
        if !isDemo { diaryStore.save(teller) }
    }

    var diaryShown: [Diary.Entry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let here = place
        return diary.filter { e in isOn(e.job) && (q.isEmpty || [e.text(from: here), e.details(from: here), megahertz(e.hz)].contains { $0?.lowercased().contains(q) == true }) }
    }

    // MARK: The receiver's plan

    /// Jobs the receiver doesn't do. The diary leaves them out too. Voices and satellites have settings of their own.
    /// What is switched on and off in the demo stays in the demo.
    private var leftOut = AppModel.savedLeftOut { didSet { if !isDemo { UserDefaults.standard.set(leftOut.map(\.rawValue).sorted(), forKey: "diaryWithout") }; settle() } }
    private static var savedLeftOut: Set<Job> { Set((UserDefaults.standard.stringArray(forKey: "diaryWithout") ?? []).compactMap(Job.init)).subtracting([.voices, .pictures]) }
    func isOn(_ j: Job) -> Bool { j == .voices ? plan.isOn && recordsConversations : j == .pictures ? watchesSatellites : !leftOut.contains(j) }
    func turn(_ j: Job, on: Bool) {
        switch j {
        // Recording conversations is the user's choice, so switching it on here is choosing it.
        case .voices: if isDemo { plan.isOn = on } else { chooseRecording(on) }
        case .pictures: watchesSatellites = on
        default: if on { leftOut.remove(j) } else { leftOut.insert(j) }
        }
        if !on, stay == j { takeTurns() }
    }
    func canHear(_ j: Job) -> Bool {
        switch j {
        case .sensors: canReachSensors || hasSensorReceiver
        case .planes: isDemo || receiver == .rtlsdr || hasSensorReceiver
        case .masts: isDemo || receiver == .rtlsdr
        default: true
        }
    }
    /// What the receiver is doing right now.
    var doing: Job? { running ? Job.of(activity) : nil }

    /// The job the receiver stays with because somebody asked for it on the page Now.
    private(set) var stay: Job?
    /// Some pages keep the receiver for themselves while they're open, because whoever opens them wants to see something.
    private var keeps = AppModel.savedKeeps { didSet { if !isDemo { UserDefaults.standard.set(keeps.map(\.rawValue).sorted(), forKey: "keeps") } } }
    private static var savedKeeps: Set<Job> { Set((UserDefaults.standard.stringArray(forKey: "keeps") ?? [Job.planes, .ships, .messages].map(\.rawValue)).compactMap(Job.init)) }
    private var visiting: Job?
    func visit(_ j: Job) { visiting = j; settle() }
    /// The next page may have come before the last one went.
    func leave(_ j: Job) { if visiting == j { visiting = nil; settle() } }

    /// What the receiver stays with. Nil means that it takes turns.
    var focus: Job? {
        if hunt != nil, visiting == .sensors { return .sensors }
        // A page keeps the receiver only for a job that is switched on. Stay Here is asked for, so it counts anyway.
        return (stay ?? visiting.flatMap { keeps.contains($0) && isOn($0) ? $0 : nil }).flatMap { canHear($0) ? $0 : nil }
    }
    func stay(with j: Job) {
        if visiting == j { stay = nil; keeps.insert(j) } else { stay = j }
        if playing == .live { stopPlaying() }
        settle()
    }
    func takeTurns() {
        if let visiting, stay == nil || stay == visiting { keeps.remove(visiting) }
        stay = nil
        settle()
    }

    /// Sensors, planes or ships, when the receiver is there and nowhere else.
    private var listensAlone: Job? { focus.flatMap { [.sensors, .planes, .ships].contains($0) ? $0 : nil } }
    /// What the scanner was told last, so that it's interrupted only when something changes.
    @ObservationIgnored private var applied: Job?
    /// Tells the receivers what to do. Whatever changes the plan ends here.
    private func settle() {
        guard running else { return }
        var jobs = Set(Job.allCases.filter { isOn($0) && canHear($0) }), alone = listensAlone
        if let sensorWatch {
            // A second receiver takes over what only it can hear, and whatever somebody wants to watch.
            // Without sensors it listens for planes all the time, which is a watch as well.
            watched = alone == .planes || alone == nil && !jobs.contains(.sensors) && jobs.contains(.planes) ? .planes : alone == .ships ? .ships : nil
            if let watched { sensorWatch.assign(.crafts(watched)) }
            else if alone == .sensors { sensorWatch.assign(.sensors, hunt: homing()) }
            else { sensorWatch.assign(.sharing(sensors: jobs.contains(.sensors), planes: jobs.contains(.planes))) }
            jobs.subtract([.sensors, .planes]); if let alone { jobs.remove(alone) }
            alone = nil
        } else if let focus { jobs = [focus] }
        if let focus, sensorWatch != nil, !hasItsOwn(focus) { jobs = [focus] }
        // The messages page explicitly allows weather satellite passes between slots.
        if focus == .messages, watchesSatellites { jobs.insert(.pictures) }
        // A map takes too long for a page that has the receiver for itself.
        scanner?.watchMaps(watchesMaps && focus == nil)
        scanner?.prefer(digital: focus == .messages)
        scanner?.share(jobs, converted: converted * 1e6)
        // Whoever listens live isn't interrupted. It comes back to this afterwards.
        guard playing != .live, alone != applied else { return }
        switch alone {
        case .sensors: scanner?.listenForSensors(true, converted: converted * 1e6, for: homing())
        case .planes: scanner?.watch(.planes)
        case .ships: scanner?.watch(.ships)
        default: if applied == .sensors { scanner?.listenForSensors(false) } else { scanner?.watch(nil) }
        }
        applied = alone
    }
    private func hasItsOwn(_ j: Job) -> Bool { [.sensors, .planes, .ships].contains(j) }

    /// What was clicked in the diary, until the page that shows it has picked it out.
    private var goal: Diary.Entry?
    /// Only a look, for pages that have to choose a part of themselves first.
    var arriving: Diary.Entry? { goal }
    @discardableResult func arrive(_ kinds: Diary.Kind...) -> Diary.Entry? { guard let g = goal, kinds.contains(g.kind) else { return nil }; goal = nil; return g }
    /// Goes to where there is more about it.
    func open(_ e: Diary.Entry) {
        defer { goal = e }       // changing the page forgets the last one
        let id = e.about.split(separator: " ").last.map(String.init), signal = signals.first { $0.id == id } ?? signals.filter { $0.station == e.about }.min { abs($0.hz - e.hz) < abs($1.hz - e.hz) }
        switch e.kind {
        case .thermometer, .tyre, .remote: page = .subject(.sensors)
        case .plane, .ship:
            page = .subject(e.kind == .plane ? .aircraft : .ships)
            sought = known[e.about]
            if let sought, !crafts.contains(where: { $0.id == sought.id }) { crafts.append(sought) }
        case .message: page = .subject(e.about.hasPrefix("ACARS") ? .aircraft : .data)
        case .beacon: page = .subject(signal.map(Subject.of) ?? .beacons); pick(signal)
        case .station, .morse:
            page = .subject(signal.map(Subject.of) ?? (e.kind == .station ? .localRadio : .people))
            pick(signal)
            if let signal, signal.loop != nil { playLoop(signal) }
        case .voice:
            page = .subject(.people); distance = nil
            if let r = recordings.first(where: { $0.id.uuidString == e.about }) { play(r) }
        case .picture: page = .subject(.images)
        }
    }

    // MARK: Bookmarks

    private(set) var bookmarks = Bookmarks() {
        didSet { if marks != plan.marks { plan.marks = marks; if marks.isEmpty, plan.onlyMarks { stopScanningMarks() } } }
    }
    /// The bookmarks where people talk, which the receiver can listen to alone.
    var marks: [Double] { bookmarks.all.filter { ChatterPlan.talks($0.mode) }.map(\.hz).sorted() }
    /// Like the memory scan of a scanner: the receiver goes round the bookmarks where people talk, and does nothing else.
    var scansMarks: Bool { plan.onlyMarks && stay == .voices }
    func scanMarks() { plan.isOn = true; plan.onlyMarks = true; stay(with: .voices) }
    func stopScanningMarks() { plan.onlyMarks = false; if stay == .voices { takeTurns() } }
    private var savedBookmarks: URL { home.appending(path: "bookmarks.json") }
    /// Those made in the demo are gone with it.
    private func loadBookmarks() { bookmarks = isDemo ? Bookmarks() : Bookmarks(all: SavedList.read(savedBookmarks).all) }
    private func change(_ how: (inout Bookmarks) -> Void) {
        how(&bookmarks)
        guard !isDemo else { return }
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        do { try JSONEncoder().encode(bookmarks).write(to: savedBookmarks, options: .atomic) } catch { storageError = "Could not save the bookmarks. \(error.localizedDescription)" }
    }
    func bookmark(_ s: Signal, _ on: Bool) { change { on ? $0.add(s) : $0.remove(s) } }
    func rename(_ s: Signal, _ name: String) { change { $0.add(s); $0.rename(s, name) } }
    /// Also those where nothing is received at the moment.
    func bookmarked(_ c: Choice) -> [Signal] {
        let now = sorted(matching(signals + bookmarks.missing(from: signals), c).filter { bookmarks.at($0) != nil })
        return still.map { $0.bookmarks.arrange(now) + $0.bookmarks.rest(now) } ?? now
    }

    // MARK: What to show

    /// Also signals without anything to hear or read.
    var showsAll = false { didSet { arrangeAgain() } }
    /// Signals with a recording that isn't their last minute.
    private var recorded: Set<String> = []
    private static func id(_ r: Recording) -> String { Signal.id(r.hz, r.mode) }

    /// During the first look around nothing has a recording yet.
    private func isWorthListing(_ s: Signal) -> Bool { s.hasContent || recorded.contains(s.id) || s.isHere() || firstSweep != nil || s.id == picked?.id || bookmarks.at(s) != nil }
    /// How strong a signal has to be, for each page on its own. Only what is shown changes, not what is received.
    var strengths = Strengths(UserDefaults.standard.dictionary(forKey: "strengths") as? [String: Int] ?? [:]) { didSet { UserDefaults.standard.set(strengths.saved, forKey: "strengths"); arrangeAgain() } }
    private func isStrong(_ s: Signal, on c: Subject?) -> Bool { strengths.shows(s, on: c) || s.id == picked?.id || bookmarks.at(s) != nil }

    /// How many signals there are of each subject, for all at once, because the list on the left shows them all.
    var counts: [Subject: Int] {
        var n: [Subject: Int] = [:]
        for s in rows { let c = Subject.of(s); if isStrong(s, on: c), showsAll || isWorthListing(s) { n[c, default: 0] += 1 } }
        return n
    }
    /// What the dial shows.
    func listed(_ c: Choice) -> [Signal] { rows.filter { c.fits($0) && isStrong($0, on: c.subject) && (showsAll || isWorthListing($0)) } }
    /// Everything that was received as a picture, newest first.
    var images: [Recording] { recordings.filter { $0.kind == .picture }.sorted { $0.start > $1.start } }
    /// The one that is coming in right now.
    var incoming: Picture? { picture.flatMap { $0.picture.progress < 1 && Date().timeIntervalSince($0.at) < 30 ? $0.picture : nil } }
    /// How many the list leaves out because there is nothing to hear or read.
    func unlisted(_ c: Choice) -> Int { matching(rows, c).count { isStrong($0, on: c.subject) && !isWorthListing($0) } }
    /// And how many because they are too weak.
    func weaker(_ c: Choice) -> Int { strengths[c.subject] == Strengths.any ? 0 : matching(rows, c).count { !isStrong($0, on: c.subject) && (showsAll || isWorthListing($0)) } }

    private func matching(_ list: [Signal], _ c: Choice) -> [Signal] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return list.filter { s in
            c.fits(s)
                && (q.isEmpty || bookmarks.at(s)?.name?.lowercased().contains(q) == true || s.title.lowercased().contains(q) || s.station?.lowercased().contains(q) == true || s.text?.lowercased().contains(q) == true || words(s)?.lowercased().contains(q) == true || s.band.lowercased().contains(q) || megahertz(s.hz).lowercased().contains(q))
        }
    }
    private func worthShowing(_ c: Choice) -> [Signal] { sorted(matching(rows, c).filter { isStrong($0, on: c.subject) && (showsAll || isWorthListing($0)) }) }
    func shown(_ c: Choice) -> [Signal] { held(c).map { $0.signals.arrange(rows.filter(c.fits)) } ?? worthShowing(c) }
    private func sorted(_ list: [Signal]) -> [Signal] {
        switch sort {
        case .strength: return list.sorted { ($0.bare ? 0 : 1, $0.snr, $0.hz) > ($1.bare ? 0 : 1, $1.snr, $1.hz) }
        case .frequency: return list.sorted { $0.hz < $1.hz }
        case .recent: return list.sorted { ($0.lastSeen, $0.hz) > ($1.lastSeen, $1.hz) }
        case .busy: return list.map { ($0, usage(of: $0)?.transmissions ?? 0) }.sorted { ($0.1, $0.0.snr, $0.0.hz) > ($1.1, $1.0.snr, $1.0.hz) }.map(\.0)
        }
    }
}

/// A wireless thermometer that has been understood.
struct Sensor: Identifiable {
    let id: String
    var rhythm = Rhythm()
    var reading: Reading
    var strengths: [Float]          // latest last, dB above the noise
    var offset: Double
    var lastSeen: Date
    var times = 1
    /// The last message as it was received. It is never saved.
    var telegram: Telegram?

    init(_ r: Reading, _ b: Burst) { id = r.key; telegram = Sensors.telegram(b); reading = r; strengths = [b.snr]; offset = b.offset; lastSeen = b.time; rhythm.add(b.time) }
    mutating func heard(_ r: Reading, _ b: Burst) {
        reading = r; telegram = Sensors.telegram(b); offset = b.offset; lastSeen = b.time; times += 1; rhythm.add(b.time)
        strengths = Array((strengths + [b.snr]).suffix(16))
    }
}

/// A transmission in a format the app doesn't know.
struct Stranger: Identifiable {
    var id: String { timing }
    let timing: String
    var bits: String
    /// The different messages it sent, up to two. One that never changes may be the key to a gate, so its bits are
    /// shown only once they have changed.
    var seen: Set<String> = []
    var showsBits: Bool { seen.count > 1 }
    var snr: Float
    var lastSeen: Date
    var times = 1
}

/// Strongest level seen in each column of one half of the map, dB above the noise.
struct Strip {
    static let columns = 1_200
    let range: ClosedRange<Double>
    private(set) var levels = [Float](repeating: 0, count: columns)

    init(range: ClosedRange<Double>) { self.range = range }
    var span: Double { range.upperBound - range.lowerBound }
    func fraction(_ hz: Double) -> Double { (hz - range.lowerBound) / span }
    mutating func clear() { levels = [Float](repeating: 0, count: Self.columns) }

    mutating func add(_ spectrum: [Float], centre: Double) {
        guard range.contains(centre) else { return }
        let bin = Rate.radio / Double(spectrum.count)
        var fresh: [Int: Float] = [:]
        for i in spectrum.indices {
            let offset = Double(i - spectrum.count / 2) * bin
            guard abs(offset) <= Detector.usable, centre + offset > 0 else { continue }
            let c = min(Self.columns - 1, max(0, Int(fraction(centre + offset) * Double(Self.columns))))
            fresh[c] = max(fresh[c] ?? 0, spectrum[i])
        }
        for (c, v) in fresh { levels[c] = max(v, levels[c] * 0.7) }
    }
}

/// Scrolling picture of the window around the station being listened to, newest line on top.
struct Waterfall {
    static let width = 768, height = 110
    private var pixels = [UInt8](repeating: 0, count: width * height * 4)
    private(set) var image: CGImage?
    private(set) var centre = 0.0

    /// One hue from dark to light, so brightness alone carries strength.
    private static let ramp: [(UInt8, UInt8, UInt8)] = (0..<256).map { i in
        let t = Double(i) / 255
        func mix(_ a: Double, _ b: Double, _ c: Double) -> UInt8 { UInt8(t < 0.5 ? a + (b - a) * t * 2 : b + (c - b) * (t - 0.5) * 2) }
        return (mix(10, 37, 225), mix(22, 125, 240), mix(34, 224, 255))
    }

    mutating func clear() { pixels = [UInt8](repeating: 0, count: Self.width * Self.height * 4); image = nil }

    mutating func add(_ spectrum: [Float], floor: Float, centre: Double) {
        self.centre = centre
        let row = Self.width * 4, per = spectrum.count / Self.width
        pixels.removeLast(row)
        var line = [UInt8](repeating: 255, count: row)
        let skip = (spectrum.count - per * Self.width) / 2
        for x in 0..<Self.width {
            let top = spectrum[(skip + x * per)..<(skip + (x + 1) * per)].max()!
            let c = Self.ramp[max(0, min(255, Int((dB(top / floor) - 3) / 42 * 255)))]
            line[x * 4] = c.0; line[x * 4 + 1] = c.1; line[x * 4 + 2] = c.2
        }
        pixels = line + pixels
        let data = CGDataProvider(data: Data(pixels) as CFData)!
        image = CGImage(width: Self.width, height: Self.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                        provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    /// Width of spectrum the picture shows.
    static let span = Rate.radio * Double(width * (4096 / width)) / 4096
}
