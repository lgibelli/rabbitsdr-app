import XCTest
#if canImport(AppKit)
import AppKit
#endif

final class RecordingTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    override func setUp() { folder = URL.temporaryDirectory.appending(path: UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func recording(_ age: Double, _ kind: Recording.Kind = .chatter) -> Recording {
        Recording(kind: kind, hz: 145_650_000, mode: .nfm, name: "Test", band: "2 m", category: .ham, start: Date().addingTimeInterval(-age), seconds: 1, snr: 20)
    }
    private let sound = (0..<24_000).map { Int16(8_000 * sin(Double($0) * 0.1)) }

    func testOldOnesGoAndSavedOnesStay() throws {
        let store = RecordingStore(folder: folder)
        store.days = 2
        let new = recording(60), old = recording(3 * 86_400), kept = recording(1.9 * 86_400)
        for r in [new, kept] { store.add(r, samples: sound) }
        store.save(kept, true, note: "Keep this")
        store.mark([kept], heard: true)
        store.add(old, samples: sound)
        store.tidy(now: Date().addingTimeInterval(86_400))      // the next day
        store.wait()
        XCTAssertEqual(store.recordings.map(\.id), [new.id, kept.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(old).path))

        // Everything is still there after a restart, and the library even when the list is lost.
        XCTAssertEqual(RecordingStore(folder: folder).recordings.map(\.id), [new.id, kept.id])
        try FileManager.default.removeItem(at: folder.appending(path: "Recordings/recordings.json"))
        let again = RecordingStore(folder: folder).recordings
        XCTAssertEqual(again.map(\.id), [kept.id])
        XCTAssertEqual(again.first?.note, "Keep this")
        XCTAssertEqual(again.first?.heard, true)
    }

    /// A file the list never learned of, after a crash for example, goes when the others of its age do, and not before.
    func testLeftoverFilesGoWithTheirAge() throws {
        let store = RecordingStore(folder: folder)
        store.days = 2
        let r = recording(60)
        store.add(r, samples: sound)
        store.wait()
        let recordings = folder.appending(path: "Recordings"), young = recordings.appending(path: "\(UUID().uuidString).\(SoundFile.ending)"), old = recordings.appending(path: "\(UUID().uuidString).\(SoundFile.ending)")
        for f in [young, old] { try Data([1, 2, 3]).write(to: f) }
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3 * 86_400)], ofItemAtPath: old.path)
        store.tidy()
        store.wait()
        XCTAssertTrue(FileManager.default.fileExists(atPath: young.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(r).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recordings.appending(path: "recordings.json").path))
    }
    func testAFinishedFileCanGoStraightToTheLibrary() {
        let store = RecordingStore(folder: folder)
        let r = recording(10)
        store.add(r, samples: sound)
        store.wait()
        let copy = recording(5)
        store.keep(store.url(r), as: copy)
        store.wait()
        XCTAssertEqual(store.recordings.filter(\.saved).map(\.id), [copy.id])
        XCTAssertEqual(RecordingStore(folder: folder).recordings.count, 2)
    }

    func testOnlyTheNewestOfConstantSignalsAreKept() {
        let store = RecordingStore(folder: folder)
        for i in 0..<(RecordingStore.perSignal + 3) { store.add(recording(Double(i), .visit), samples: sound) }
        store.add(recording(500), samples: sound)
        store.wait()
        XCTAssertEqual(store.recordings.count, RecordingStore.perSignal + 1)
    }

    // MARK: Chatter

    func testConstantTransmissionsAreNotChatter() {
        let start = Date()
        var radio = Channel(hz: 128e6, mode: .am, since: start), tower = radio
        for i in 0..<60 { radio.look(true); tower.look(i % 3 == 0) }
        XCTAssertFalse(radio.isConstant(now: start.addingTimeInterval(600)))
        XCTAssertTrue(radio.isConstant(now: start.addingTimeInterval(2_000)))
        XCTAssertFalse(tower.isConstant(now: start.addingTimeInterval(2_000)))
    }
    func testWhatPausesAfterAllIsRecordedAgain() {
        let start = Date()
        var weather = Channel(hz: 124_350_000, mode: .am, since: start)
        // Long unused before, so only what comes after the second endless recording may count.
        for _ in 0..<300 { weather.look(false) }
        weather.goesOn(now: start); XCTAssertFalse(weather.isConstant(now: start))
        for _ in 0..<30 { weather.look(false) }
        weather.goesOn(now: start); XCTAssertTrue(weather.isConstant(now: start))
        var noise = weather
        // Weak, so one look in five misses it.
        for i in 0..<1_000 { weather.look(i % 5 != 0); XCTAssertTrue(weather.isConstant(now: start)) }
        for _ in 0..<20 { noise.look(false) }
        XCTAssertFalse(noise.isConstant(now: start)); XCTAssertEqual(noise.endless, 0)
        // Earlier versions kept such frequencies for ever. They are free at once.
        var old = Channel(hz: 124_350_000, mode: .am, since: start)
        old.looks = 250; old.hits = 2; old.endless = 2
        XCTAssertFalse(old.isConstant(now: start))
        old.hits = 200
        XCTAssertTrue(old.isConstant(now: start))
    }

    func testPlanFollowsTheUsersChoices() {
        func d(_ hz: Double, _ mode: Mode) -> Detection { Detection(hz: hz, mode: mode, name: "", band: "", category: .other, snr: 20, bare: false, tolerance: 1_000) }
        var plan = ChatterPlan()
        XCTAssertTrue(plan.covers(d(124_350_000, .am)))
        XCTAssertTrue(plan.covers(d(145_650_000, .nfm)))
        XCTAssertFalse(plan.covers(d(99_800_000, .wfm)))
        XCTAssertFalse(plan.covers(d(144_800_000, .nfm)), "packet radio")
        XCTAssertFalse(plan.covers(d(131_725_000, .am)), "aircraft data")
        plan.blocked = [.init(hz: 124_350_000, name: "", since: Date())]
        XCTAssertFalse(plan.covers(d(124_350_000, .am)))
        XCTAssertTrue(plan.covers(d(124_375_000, .am)))
        plan.places = [.ham]
        XCTAssertFalse(plan.covers(d(124_375_000, .am)))
        XCTAssertTrue(plan.windows().allSatisfy { w in BandPlan.bands.contains { ChatterPlan.place($0) == .ham && $0.range.upperBound > w - Detector.usable && $0.range.lowerBound < w + Detector.usable } })
    }

    func testOnlyBookmarksAreScannedWhenAsked() throws {
        func d(_ hz: Double, _ mode: Mode) -> Detection { Detection(hz: hz, mode: mode, name: "", band: "", category: .other, snr: 20, bare: false, tolerance: 1_000) }
        var plan = ChatterPlan()
        plan.marks = [27_185_000, 124_350_000, 124_450_000]
        XCTAssertTrue(plan.covers(d(124_375_000, .am)), "the bookmarks don't matter until asked")
        plan.onlyMarks = true
        XCTAssertTrue(plan.covers(d(124_351_000, .am)))
        XCTAssertFalse(plan.covers(d(124_375_000, .am)), "between two bookmarks")
        XCTAssertFalse(plan.covers(d(124_350_000, .wfm)), "nobody talks in that mode")
        plan.places = []
        XCTAssertTrue(plan.covers(d(27_185_000, .nfm)), "whatever the places")
        // One window for each bookmark, the nearest, and no repeaters on top of them.
        let windows = plan.windows()
        XCTAssertEqual(windows.count, 2)
        for m in plan.marks { XCTAssertEqual(windows.filter { abs($0 - m) < Detector.usable }.count, 1) }
        XCTAssertEqual(plan.repeaters(among: Scanner.windows), [])
        // The choice is saved, the bookmarks themselves are not.
        let saved = try JSONDecoder().decode(ChatterPlan.self, from: JSONEncoder().encode(plan))
        XCTAssertTrue(saved.onlyMarks)
        XCTAssertEqual(saved.marks, [])
        XCTAssertFalse(try JSONDecoder().decode(ChatterPlan.self, from: Data("{}".utf8)).onlyMarks)
    }

    // MARK: Voice filter

    private func filtered(_ x: [Float], _ strength: VoiceFilter.Strength) -> [Float] {
        let filter = VoiceFilter()
        filter.strength = strength
        XCTAssertTrue(filter.isReady)
        return stride(from: 0, to: x.count, by: 800).flatMap { filter(Array(x[$0..<min(x.count, $0 + 800)])) }
    }
    private func power(_ x: ArraySlice<Float>) -> Float { x.reduce(0) { $0 + $1 * $1 } / Float(x.count) }

    func testVoiceFilterTakesNoiseAway() {
        // The hiss of a sideband receiver: 300 to 2700 Hz.
        let low = FIR(lowpass(cutoff: 1_200, rate: 48_000, taps: 257)), up = Mixer(shift: -1_500, rate: 48_000)
        let noise = up(IQ(re: low((0..<240_000).map { _ in Float.random(in: -0.5...0.5) }), im: [Float](repeating: 0, count: 240_000))).re
        for (strength, least, most) in [(VoiceFilter.Strength.little, Float(-13), Float(-11)), (.most, -26, -21), (.all, -120, -30)] {
            let out = filtered(noise, strength)
            XCTAssertEqual(out.count, noise.count)
            let change = dB(power(out.suffix(48_000)) / power(noise.suffix(48_000)))
            XCTAssertGreaterThan(change, least, strength.rawValue); XCTAssertLessThan(change, most, strength.rawValue)
        }
    }

    /// The numbers come from ONNX Runtime 1.x, given the same input for 30 steps.
    func testNetworkGivesTheReferenceNumbers() throws {
        let url = try XCTUnwrap(BuiltIn.url("dpdfnet8_8khz", "onnx"))
        let net = try Network(Data(contentsOf: url)), state = net.inputs[1]
        let start = ["erb_norm_init", "spec_norm_init"].flatMap { net.notes[$0]!.split(separator: ",").map { Float($0)! } }
        for (i, x) in start.enumerated() { state.data[i] = x }
        for t in 0..<30 {
            for k in 0..<162 { net.inputs[0].data[k] = Float(0.1 * sin(0.37 * Double(k) + 0.9 * Double(t)) * exp(-Double(k) / 60)) }
            net.run()
            state.data.update(from: net.outputs[1].data, count: state.count)
        }
        for (i, x) in [10: -39.0496, 162: -0.0888057, 500: 0.0276395, 3_000: -0.345388, 9_000: 0.179147, 20_000: 0.396887, 30_002: 0.0342986, 40_002: 0.0560459, 50_000: 0.0725519, 55_124: -0.0232728] as [Int: Float] {
            XCTAssertEqual(state.data[i], x, accuracy: max(1e-4, abs(x) * 1e-4), "\(i)")
        }
    }

    func testNetworkRefusesDamagedFiles() {
        XCTAssertThrowsError(try Network(Data([58, 200, 1, 2, 3])))
        XCTAssertThrowsError(try Network(Data((0..<1_000).map { UInt8($0 * 31 % 251) })))
    }

    // MARK: Famous signals

    func testTimetable() {
        let all = Famous.list(FreshList.famous.builtIn!)!, vatican = all.first { $0.name == "Radio Vaticana" }!
        func utc(_ day: Int, _ hour: Int, _ minute: Int) -> Date { DateComponents(calendar: .init(identifier: .gregorian), timeZone: .gmt, year: 2026, month: 12, day: day, hour: hour, minute: minute).date! }
        XCTAssertEqual(vatican.onAir(utc(14, 17, 20)).map(\.what), ["French for Africa", "English"])     // a Monday
        XCTAssertEqual(vatican.onAir(utc(13, 6, 30)).map(\.what), ["Mass in Latin"])                    // a Sunday
        XCTAssertTrue(vatican.onAir(utc(14, 6, 30)).isEmpty)
        XCTAssertEqual(vatican.next(after: utc(14, 3, 0))?.slot.what, "Russian")
        XCTAssertEqual(vatican.next(after: utc(14, 3, 0))?.starts, utc(14, 5, 0))
        XCTAssertTrue(vatican.onAir(DateComponents(calendar: .init(identifier: .gregorian), timeZone: .gmt, year: 2027, month: 4, day: 5, hour: 17, minute: 20).date!).isEmpty)
        for f in all { for p in f.places { XCTAssertTrue(AirspySource.covers(p.hz), "\(f.name) \(p.hz)") } }
        XCTAssertEqual(all.count, 16); XCTAssertEqual(vatican.slots.count, 33)
        XCTAssertEqual(all.first { $0.name == "Weather satellites" }?.places.map(\.hz).sorted(), BandPlan.weatherSatellites.sorted())
        #if canImport(AppKit)       // the symbols are Apple's
        for f in all { XCTAssertNotNil(NSImage(systemSymbolName: f.symbol, accessibilityDescription: nil), f.symbol) }
        #endif
    }
    func testNewsAreShownUntilTheyAreOver() {
        let saq = Famous.list(FreshList.famous.builtIn!)!.first { $0.name == "SAQ Grimeton" }!, end = ISO8601DateFormatter().date(from: "2026-12-24T10:00:00Z")!
        XCTAssertEqual(saq.advice(end.addingTimeInterval(-60)), saq.news?.text); XCTAssertEqual(saq.advice(end.addingTimeInterval(60)), saq.tip)
    }
    func testDamagedListsOfFamousStationsAreRefused() throws {
        let data = FreshList.famous.builtIn!, text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(FreshList.famous.isSound(data))
        for (a, b) in [("\"khz\": 77.5", "\"khz\": 0"), ("\"05:00\"", "\"25:00\""), ("\"05:20\", \"what\": \"Russian\"", "\"04:20\", \"what\": \"Russian\""), ("\"days\": [7]", "\"days\": [8]"), ("\"mode\": \"lrpt\"", "\"mode\": \"tv\""), ("\"name\": \"The Buzzer\"", "\"name\": \"RWM Moscow\""), ("2027-03-28T00:00:00Z", "spring")] {
            let bad = text.replacingOccurrences(of: a, with: b)
            XCTAssertNotEqual(bad, text, a); XCTAssertFalse(FreshList.famous.isSound(Data(bad.utf8)), b)
        }
        XCTAssertFalse(FreshList.famous.isSound(data.prefix(5_000)))
        // What a later version adds doesn't disturb this one.
        XCTAssertTrue(FreshList.famous.isSound(Data(text.replacingOccurrences(of: "\"group\"", with: "\"link\": \"x\", \"group\"").utf8)))
    }
}

final class TranscriptTests: XCTestCase {
    /// Invented, with the kind of mistakes the recogniser makes.
    func testAirportInformationIsToldFromConversations() {
        for text in ["This is Bermuda information Kilo, time one two five zero, runway three zero, temperature one niner, dupoint one one, visibility one zero kilometers",
                     "Broken, four thousand feet. Temperature two two, dew point one nine. Runway condition code six. End of information.", "Shannon Volmet, Dublin, wind two four zero, cloud few, temperature eight"] {
            XCTAssertTrue(Transcriber.isAirportInformation(text), text)
        }
        for text in ["Speedbird six two alpha, information Kilo, request approach runway three zero", "Wind two four zero, ten knots, runway three zero, cleared to land", "The temperature here is five degrees, and the information on the web is wrong", ""] {
            XCTAssertFalse(Transcriber.isAirportInformation(text), text)
        }
    }
    private func recording(_ c: Category, _ m: Mode = .am, _ kind: Recording.Kind = .chatter, seconds: Double = 8) -> Recording {
        Recording(kind: kind, hz: 124.35e6, mode: m, name: "Test", band: "", category: c, start: Date(), seconds: seconds, snr: 20)
    }
    func testLanguagesSuitTheRecording() {
        let all = ["en_US", "it_IT"]
        XCTAssertEqual(Transcriber.languages(for: recording(.aircraft), from: all), ["en_US"])
        XCTAssertEqual(Transcriber.languages(for: recording(.ham, .nfm), from: all), all)
        XCTAssertEqual(Transcriber.languages(for: recording(.radio), from: all), [])
        XCTAssertEqual(Transcriber.languages(for: recording(.ham, .cw), from: all), [])
        XCTAssertEqual(Transcriber.languages(for: recording(.ham, .nfm, .visit), from: all), all)
        XCTAssertEqual(Transcriber.languages(for: recording(.ham, .nfm, .picture), from: all), [])
        XCTAssertEqual(Transcriber.languages(for: recording(.ham, .nfm, seconds: 1), from: all), [])
    }
    func testInstalledModelsComeFirst() {
        let offered = ["en_AU", "en_GB", "en_NZ", "en_US", "fr_FR", "it_CH", "it_IT"]
        XCTAssertEqual(Transcriber.usual(["en-IT", "it-IT"], installed: ["en_US"], offered: offered), ["en_US", "it_IT"])
        XCTAssertEqual(Transcriber.usual(["en-IT", "it-IT"], installed: ["it_CH", "en_ZA", "en_US", "it_IT", "en_AU"], offered: offered), ["en_US", "it_IT"])
        XCTAssertEqual(Transcriber.usual(["it-IT", "en-GB"], installed: [], offered: offered), ["en_GB", "it_IT"])
        XCTAssertEqual(Transcriber.usual(["pl-PL"], installed: [], offered: offered), ["en_US"])
        // Polish comes with dictation.
        XCTAssertEqual(Transcriber.usual(["pl-PL"], installed: [], offered: offered + ["pl_PL"]), ["en_US", "pl_PL"])
    }
    #if canImport(Speech) && !PORTABLE      // elsewhere nothing is written down, so there is nothing to doubt
    func testDoubtfulWordsAreLeftOut() {
        let good = "good evening everybody, the weather is very nice here tonight"
        XCTAssertTrue(Transcriber.accepts(good, confidence: 0.6, in: "en_US", jargon: false))
        XCTAssertFalse(Transcriber.accepts(good, confidence: 0.2, in: "en_US", jargon: false))
        XCTAssertFalse(Transcriber.accepts(good, confidence: 0.6, in: "it_IT", jargon: false))
        XCTAssertFalse(Transcriber.accepts("okay", confidence: 0.9, in: "en_US", jargon: true))
        XCTAssertTrue(Transcriber.accepts("Speedbird 62 alpha flight level 100", confidence: 0.5, in: "en_US", jargon: true))
    }
    /// The Mac writes Cantonese down but has no name for it when it judges a language. All of it was turned down.
    func testCantoneseCountsAsChinese() {
        let text = "我哋 今晚 去 邊度 食飯 呀 你 鍾意 食 乜嘢"
        XCTAssertTrue(Transcriber.accepts(text, confidence: 0.9, in: "yue_CN", jargon: false)); XCTAssertFalse(Transcriber.accepts("good evening everybody, the weather is very nice", confidence: 0.9, in: "yue_CN", jargon: false))
        XCTAssertFalse(Transcriber.accepts(text, confidence: 0.9, in: "en_US", jargon: false))
    }
    /// Dictation gives no confidence. What it wrote, below, came from the Mac's voices sent through a noisy FM channel:
    /// Polish speech written down in Polish, and Italian and English speech that Polish dictation was asked to write.
    func testDictationCountsOnlyWhenNothingSurerWasHeard() {
        let polish = "Dzień dobry się na tej częstotliwości jadę w stronę krakowa jest duży Korek"
        XCTAssertTrue(Transcriber.accepts(polish, confidence: nil, in: "pl_PL", jargon: false))
        XCTAssertFalse(Transcriber.accepts("Chciała sta", confidence: nil, in: "pl_PL", jargon: false))     // Italian speech
        XCTAssertFalse(Transcriber.accepts("Good morning", confidence: nil, in: "pl_PL", jargon: false))    // English speech
        XCTAssertFalse(Transcriber.accepts("Good morning everybody here", confidence: nil, in: "pl_PL", jargon: false))

        // Polish speech: the Italian recogniser was fairly sure of words that aren't Italian, and is turned down.
        var best = Transcriber.choose(Transcript(), "Z dog, livosti, i verto predo prome Krakova ivekore.", confidence: 0.31, in: "it_IT", jargon: false)
        best = Transcriber.choose(best, polish, confidence: nil, in: "pl_PL", jargon: false)
        XCTAssertEqual(best.language, "pl_PL")
        XCTAssertEqual(best.text, polish)
        XCTAssertEqual(best.tried, ["it_IT", "pl_PL"])

        // Polish speech in more noise: the Italian recogniser wrote a few words that pass for Italian, but wasn't sure.
        let doubtful = Transcriber.choose(Transcript(), "In dogre, e protra cosa.", confidence: 0.41, in: "it_IT", jargon: false)
        XCTAssertEqual(doubtful.language, "it_IT")
        XCTAssertEqual(Transcriber.choose(doubtful, "Dzień dobry niestety w stronę krakowa", confidence: nil, in: "pl_PL", jargon: false).language, "pl_PL")

        // Italian speech, in the same noise, sure: dictation, before or after, doesn't replace it.
        let italian = "Ciao a tutti, sensazione no? ricevo forte e chiaro. Il tempo oggi è bello e c'è poco vento."
        let later = Transcriber.choose(Transcriber.choose(Transcript(), italian, confidence: 0.79, in: "it_IT", jargon: false), "Halo bardzo dobrze mogę", confidence: nil, in: "pl_PL", jargon: false)
        let first = Transcriber.choose(Transcriber.choose(Transcript(), "Halo bardzo dobrze mogę", confidence: nil, in: "pl_PL", jargon: false), italian, confidence: 0.79, in: "it_IT", jargon: false)
        XCTAssertEqual(later.language, "it_IT")
        XCTAssertEqual(first.language, "it_IT")
        XCTAssertEqual(first.text, italian)
    }
    #endif
    func testShipsAreShips() {
        XCTAssertEqual(Transcriber.mend("Bullshit, bullshit. This is a test.", band: "Marine VHF"), "All ships, all ships. This is a test.")
        XCTAssertEqual(Transcriber.mend("Bullshit.", band: "2 m ham band"), "Bullshit.")
    }
    func testWordsStayWithTheRecording() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RecordingStore(folder: folder), r = recording(.ham, .nfm), words = Transcript(text: "hello there", confidence: 0.7, language: "en_US", tried: ["en_US"])
        store.add(r, samples: [Int16](repeating: 100, count: 24_000)); store.write(words, for: r.id); store.save(r, true); store.wait()
        XCTAssertEqual(RecordingStore(folder: folder).recordings.first?.words, words)       // from the library's own description
        store.delete(store.recordings); store.write(words, for: r.id); store.wait()
        XCTAssertTrue(store.recordings.isEmpty)
    }
}

final class BookmarkTests: XCTestCase {
    private func signal(_ hz: Double, _ mode: Mode, station: String? = nil) -> Signal {
        Signal(id: "\(Int(hz / 100))-\(mode.rawValue)", hz: hz, mode: mode, name: "", band: "Band", category: BandPlan.band(at: hz)?.category ?? .other, snr: 20, firstSeen: Date(), lastSeen: Date(), station: station)
    }
    func testBookmarksFindTheirSignalAgain() throws {
        var b = Bookmarks()
        let station = signal(99.8e6, .wfm, station: "DEMO FM"), ham = signal(145.5e6, .nfm)
        b.add(station); b.add(station); b.add(ham)
        XCTAssertEqual(b.all.count, 2)
        XCTAssertEqual(b.at(signal(99.81e6, .wfm))?.title, "DEMO FM", "measured a little differently")
        XCTAssertNil(b.at(signal(99.9e6, .wfm)), "the next station")
        XCTAssertNil(b.at(signal(145.5e6, .am)), "another kind of signal")
        b.rename(ham, "  Sunday round "); XCTAssertEqual(b.at(ham)?.name, "Sunday round")
        XCTAssertEqual(try JSONDecoder().decode(Bookmarks.self, from: JSONEncoder().encode(b)), b)
        b.rename(ham, " "); XCTAssertNil(b.at(ham)?.name)
        b.remove(signal(145.501e6, .nfm)); XCTAssertNil(b.at(ham))
    }
    func testBookmarksStayWithoutASignal() {
        var b = Bookmarks()
        let station = signal(99.8e6, .wfm, station: "DEMO FM")
        XCTAssertTrue(b.missing(from: []).isEmpty)
        b.add(station)
        XCTAssertTrue(b.missing(from: [signal(99.79e6, .wfm)]).isEmpty)
        let lost = b.missing(from: [signal(101e6, .wfm)])
        XCTAssertEqual(lost.map(\.title), ["DEMO FM"]); XCTAssertTrue(lost[0].isAway); XCTAssertTrue(lost[0].playable)
        XCTAssertNotNil(b.at(lost[0]), "so that it can be removed")
    }
}

final class HabitTests: XCTestCase {
    func testEachFrequencyKeepsItsOwn() throws {
        var h = Habits()
        h.change(124.350e6, .am) { $0.filter = .off }
        h.change(124.3507e6, .am) { $0.volume = 0.3 }                  // the same one, measured a little differently
        h.change(124.3584e6, .am) { $0.strength = .little }            // the next channel, 8.33 kHz higher
        XCTAssertEqual(h.all.count, 2)
        XCTAssertEqual(h.at(124.3498e6, .am), Habit(hz: 124.350e6, mode: .am, filter: .off, volume: 0.3))
        XCTAssertNil(h.at(124.350e6, .nfm)); XCTAssertNil(h.at(124.375e6, .am))
        XCTAssertEqual(try JSONDecoder().decode(Habits.self, from: JSONEncoder().encode(h)), h)
        h.forget(124.350e6, .am)
        XCTAssertNil(h.at(124.350e6, .am)); XCTAssertNotNil(h.at(124.358e6, .am))
    }
}

final class VisitTests: XCTestCase {
    func testFMStationsAreVisitedOnlyForTheirName() {
        var v = Visits(); let now = Date()
        var fm = Signal(id: "fm", hz: 95.1e6, mode: .wfm, name: "", band: "FM radio", category: .radio, snr: 40, firstSeen: now, lastSeen: now)
        XCTAssertTrue(v.wants(fm, now: now))
        _ = v.go(95e6, [fm], now: now)
        XCTAssertFalse(v.wants(fm, now: now.addingTimeInterval(3_600)), "one without a name waits six hours")
        XCTAssertTrue(v.wants(fm, now: now.addingTimeInterval(22_000)))
        fm.station = "CLASSIC"
        XCTAssertFalse(v.wants(fm, now: now.addingTimeInterval(22_000)))
        XCTAssertTrue(v.wants(signal(9.42, 40, recorded: now), now: now), "AM stations are recorded as before")
        var byHand = fm; byHand.mode = .nfm
        XCTAssertTrue(byHand.isFMRadio, "listened to in another mode, it's still a station of the FM band")
        XCTAssertFalse(signal(108.0, 30).isFMRadio, "aircraft beacons begin at 108 MHz")
    }
    func testAVisitToAnFMStationKeepsItsNameButNoSound() {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var out: [Signal] = [], c = Scanner.Callbacks()
        c.signals = { s in out = s }
        let fm = Signal(id: "fm", hz: 88.5e6, mode: .wfm, name: "", band: "FM radio", category: .radio, snr: 40, firstSeen: Date(), lastSeen: Date())
        let store = RecordingStore(folder: dir), scanner = Scanner(source: DemoSource(), loops: LoopStore(folder: dir), recordings: store, known: [fm], callbacks: c)
        XCTAssertTrue(scanner.record(88.6e6, [fm]))
        scanner.settle(); store.wait()
        let after = out.first { $0.id == "fm" }
        XCTAssertEqual(after?.station, "DEMO ONE"); XCTAssertNil(after?.loop)
        XCTAssertTrue(store.recordings.isEmpty)
    }
    /// Until the user chooses to record conversations, the receiver keeps no sound where people may talk, but still that of
    /// a broadcast. The choice is the receiver's own, so nothing that drives it can get around it.
    func testWithoutTheUsersChoiceNoConversationIsKept() {
        for keeps in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            var out: [Signal] = [], c = Scanner.Callbacks()
            c.signals = { s in out = s }
            // The demo's tower, which talks every 25 seconds. Sound is kept only while somebody is on the air.
            let talk = Signal(id: "tower", hz: 124.35e6, mode: .am, name: "", band: "Airband", category: .aircraft, snr: 30, firstSeen: Date(), lastSeen: Date())
            let station = Signal(id: "am", hz: 9.42e6, mode: .am, name: "", band: "31 m", category: .radio, snr: 30, firstSeen: Date(), lastSeen: Date())
            let store = RecordingStore(folder: dir)
            let scanner = Scanner(source: DemoSource(realtime: false), loops: LoopStore(folder: dir), recordings: store, known: [talk, station], keepsTalk: keeps, callbacks: c)
            XCTAssertTrue(scanner.record(124.4e6, [talk]))
            XCTAssertTrue(scanner.record(9.5e6, [station]))
            scanner.settle(); store.wait()
            XCTAssertEqual(out.first { $0.id == "tower" }?.loop != nil, keeps, "chosen: \(keeps)")
            XCTAssertEqual(store.recordings.contains { $0.hz == talk.hz }, keeps, "chosen: \(keeps)")
            XCTAssertNotNil(out.first { $0.id == "am" }?.loop, "chosen: \(keeps)")
            XCTAssertTrue(store.recordings.contains { $0.hz == station.hz }, "chosen: \(keeps)")
        }
    }

    func testWhatCanCarryAConversation() {
        func s(_ mhz: Double, _ mode: Mode, _ c: Category) -> Bool { Signal(id: "x", hz: mhz * 1e6, mode: mode, name: "", band: "", category: c, snr: 20, firstSeen: Date(), lastSeen: Date()).carriesTalk }
        XCTAssertTrue(s(145.5, .nfm, .ham)); XCTAssertTrue(s(27.185, .am, .cb)); XCTAssertTrue(s(118.1, .am, .aircraft)); XCTAssertTrue(s(446.1, .nfm, .other))
        XCTAssertFalse(s(9.42, .am, .radio)); XCTAssertFalse(s(113.0, .am, .beacon)); XCTAssertFalse(s(14.03, .cw, .ham)); XCTAssertFalse(s(137.1, .nfm, .satellite))
    }

    private func signal(_ mhz: Double, _ snr: Float, recorded: Date? = nil) -> Signal {
        var s = Signal(id: "\(mhz)", hz: mhz * 1e6, mode: .am, name: "", band: "", category: .radio, snr: snr, firstSeen: Date(), lastSeen: Date())
        s.loop = recorded.map { .init(recorded: $0, seconds: 60) }
        return s
    }

    func testNewStrongStationsComeFirst() {
        var v = Visits(); let now = Date()
        let busy = [7.0: [signal(7.1, 40, recorded: now.addingTimeInterval(-9_000))], 15.0: [signal(15.32, 41), signal(15.35, 12)], 16.0: [signal(16.1, 9)]]
        XCTAssertEqual(v.urgent(busy, now: now), 15)
        XCTAssertEqual(v.go(15, busy[15]!, now: now).map(\.hz), [15.32e6, 15.35e6])
        // Nothing came of it, or not yet: no reason to go back at once. A weak one isn't worth an extra visit.
        XCTAssertNil(v.urgent(busy, now: now.addingTimeInterval(60)))
        XCTAssertEqual(v.urgent(busy, now: now.addingTimeInterval(1_900)), 15)
        XCTAssertNotEqual(v.patient(busy), 15)
    }

    func testEveryPlaceGetsItsTurn() {
        var v = Visits(); let now = Date()
        let busy = Dictionary(uniqueKeysWithValues: (1...5).map { (Double($0), [signal(Double($0), 30, recorded: now)]) })
        XCTAssertNil(v.urgent(busy, now: now))
        var seen: [Double] = []
        for i in 0..<5 { let c = v.patient(busy)!; seen.append(c); _ = v.go(c, busy[c]!, now: now.addingTimeInterval(Double(i))) }
        XCTAssertEqual(Set(seen).count, 5)
        XCTAssertEqual(v.patient(busy), seen[0])
    }

    func testCrowdedPlaceIsDoneInParts() {
        var v = Visits(); let now = Date()
        let all = (0..<30).map { signal(9.5 + Double($0) / 100, Float(60 - $0)) }
        let first = v.go(9.6, all, now: now), second = v.go(9.6, all, now: now.addingTimeInterval(20))
        XCTAssertEqual(first.count, Visits.atOnce)
        XCTAssertEqual(first[0].snr, 60)
        XCTAssertTrue(Set(first.map(\.id)).isDisjoint(with: second.map(\.id)))
        XCTAssertEqual(v.urgent([9.6: all], now: now.addingTimeInterval(40)), 9.6)
    }
}

final class MessageTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    override func setUp() { folder = URL.temporaryDirectory.appending(path: UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private let noon = Date(timeIntervalSince1970: 1_797_163_200)      // 13 December 2026, 12:00 UTC
    private func message(_ text: String, _ t: Date) -> Message { Message(time: t, hz: 14_074_700, kind: .ft8, text: text, snr: -7) }

    func testMessagesSurviveARestartAndGoAfterSomeDays() {
        let store = MessageStore(folder: folder)
        store.days = 2
        store.add([message("old", noon.addingTimeInterval(-3 * 86_400))])
        store.add([message("first", noon.addingTimeInterval(-86_400))])
        store.add([message("strong", noon), message("weak", noon)])         // one slot, strongest first
        XCTAssertEqual(store.newest(10).map(\.text), ["strong", "weak", "first", "old"])
        store.tidy(now: noon)
        let again = MessageStore(folder: folder)
        XCTAssertEqual(store.newest(10).count, 3)
        XCTAssertEqual(again.newest(10).map(\.text), ["strong", "weak", "first"])
        XCTAssertEqual(again.newest(2).map(\.text), ["strong", "weak"])
        XCTAssertEqual(again.newest(1).first?.time, noon)
        XCTAssertEqual(again.newest(1).first?.snr, -7)
    }
    func testABrokenLineCostsOnlyItself() throws {
        let store = MessageStore(folder: folder)
        store.add([message("one", noon)])
        XCTAssertEqual(store.newest(5).count, 1)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder.appending(path: "Messages"), includingPropertiesForKeys: nil).first)
        try (Data(contentsOf: file) + Data("{\"time\":\n".utf8)).write(to: file)
        store.add([message("two", noon)])
        XCTAssertEqual(store.newest(5).map(\.text), ["two", "one"])
    }
    func testWhatIsReadAsTextKeepsNoSound() {
        func signal(_ hz: Double, _ mode: Mode) -> Signal { Signal(id: "t", hz: hz, mode: mode, name: "", band: "", category: .digital, snr: 0, firstSeen: noon, lastSeen: noon) }
        XCTAssertTrue(signal(7_074_000, .usb).isOnlyText)
        XCTAssertTrue(signal(14_080_000, .usb).isOnlyText)
        XCTAssertTrue(signal(144_800_000, .nfm).isOnlyText)
        XCTAssertTrue(signal(131_725_000, .am).isOnlyText)
        // Pictures, voices and what is played in another mode.
        XCTAssertFalse(signal(145_500_000, .nfm).isOnlyText)
        XCTAssertFalse(signal(7_074_000, .lsb).isOnlyText)
        XCTAssertFalse(signal(14_230_000, .usb).isOnlyText)
    }
}
