import XCTest

/// What the user has collected survives damaged files, a full disk, a change of mind, and the receiver stopping in the middle.
final class KeepingTests: XCTestCase {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    override func setUp() { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func recording(_ days: Double, _ kind: Recording.Kind = .live, saved: Bool = false) -> Recording {
        Recording(kind: kind, hz: 90e6, mode: .wfm, name: "Test", band: "FM", category: .radio, start: Date(timeIntervalSinceNow: -86_400 * days), seconds: 1, snr: 5, saved: saved)
    }
    /// A store that finds these in its list, as if an earlier start had left them there.
    private func store(with some: [Recording], days: Int = 7, spoil: (String) -> String = { $0 }) throws -> RecordingStore {
        let first = RecordingStore(folder: folder, days: days)
        for r in some { try Data([1]).write(to: first.url(r)) }
        let list = folder.appending(path: "Recordings/recordings.json")
        try spoil(String(decoding: JSONEncoder().encode(some), as: UTF8.self)).write(to: list, atomically: true, encoding: .utf8)
        return RecordingStore(folder: folder, days: days)
    }

    func testAnEntryThatCannotBeReadCostsOnlyItself() throws {
        let some = [recording(1), recording(2), recording(3)]
        // As a newer version might write it, with a kind this one doesn't know.
        let s = try store(with: some) { t in t.replacing("\"\(some[1].id.uuidString)\"", with: "17") }
        XCTAssertEqual(s.recordings.map(\.id), [some[0].id, some[2].id])
        s.mark([some[0]], heard: true); s.wait()
        XCTAssertEqual(RecordingStore(folder: folder).recordings.count, 2)
        let aside = try String(contentsOf: folder.appending(path: "Recordings/recordings.json.damaged"), encoding: .utf8)
        XCTAssertTrue(aside.contains("17"), "the file as it was stays beside the new one")
    }
    func testAFileThatCannotBeReadAtAllIsPutAside() throws {
        let file = folder.appending(path: "diary.json")
        try Data("{ not a list".utf8).write(to: file)
        XCTAssertTrue(DiaryStore(file: file).load().entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file.appendingPathExtension("damaged")), Data("{ not a list".utf8))
        let none = SavedList.read(folder.appending(path: "nothing.json"), of: Signal.self)
        XCTAssertTrue(none.all.isEmpty && none.isWhole); XCTAssertFalse(SavedList.read(file, of: Signal.self).isWhole)
    }
    func testBookmarksAreReadOneByOne() throws {
        let file = folder.appending(path: "bookmarks.json")
        var b = Bookmarks()
        for hz in [90e6, 91e6] { b.add(Signal(id: "x", hz: hz, mode: .wfm, name: "Test", band: "FM", category: .radio, snr: 9, firstSeen: Date(), lastSeen: Date())) }
        try JSONEncoder().encode(b).write(to: file)
        XCTAssertEqual(Bookmarks(all: SavedList.read(file).all), b)
        let text = try String(contentsOf: file, encoding: .utf8)
        try text.replacingOccurrences(of: "91000000", with: "\"?\"").write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(SavedList.read(file, of: Bookmark.self).all.map(\.hz), [90e6])
    }

    func testWhatLeavesTheLibraryStaysAsLongAsANewOne() throws {
        let old = recording(30), other = recording(30), visit = recording(30, .visit)
        let s = try store(with: [old, other, visit], days: 60)
        for r in [old, visit] { s.save(r, true) }
        s.wait(); s.days = 7
        for r in [old, visit] { s.save(r, false) }
        s.tidy(); s.wait()
        XCTAssertEqual(Set(s.recordings.map(\.id)), [old.id, visit.id], "the one that was never saved is gone")
        s.tidy(now: Date(timeIntervalSinceNow: 6 * 86_400)); s.wait()
        XCTAssertEqual(RecordingStore(folder: folder, days: 7).recordings.count, 2, "it's known after a restart as well")
        s.tidy(now: Date(timeIntervalSinceNow: 8 * 86_400)); s.wait()
        XCTAssertTrue(s.recordings.isEmpty)
    }

    func testAFullDiskIsReportedOnce() throws {
        let s = RecordingStore(folder: folder), sounds = folder.appending(path: "Recordings")
        var said: [String] = []
        s.onError = { said.append($0) }
        let sound = [Int16](repeating: 0, count: 24_000)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: sounds.path)
        try XCTSkipIf(FileManager.default.isWritableFile(atPath: sounds.path), "Windows, and the administrator of a Linux system, may write there all the same")
        for _ in 0..<3 { s.add(recording(0), samples: sound) }
        s.wait()
        XCTAssertEqual(said.count, 1); XCTAssertTrue(s.recordings.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sounds.path)
        s.add(recording(0), samples: sound); s.wait()
        XCTAssertEqual(s.recordings.count, 1); XCTAssertEqual(said.count, 1)
    }

    // MARK: The receiver

    /// Hears nothing but noise. As with a plug that came loose, tuning to the planes fails until it has been read a few times.
    private final class Noise: RadioSource {
        let title = "Noise", coverage: [ClosedRange<Double>]
        private let lock = NSLock()
        private var tunes: [String] = [], loose: Int
        var tuned: [String] { lock.withLock { tunes } }
        init(loose: Int = 0, coverage: [ClosedRange<Double>] = [9_000.0...1_200_000_000.0]) { self.loose = loose; self.coverage = coverage }
        func tune(_ hz: Double) { lock.withLock { tunes.append("\(hz)") } }
        func tuneToSensors(converted: Double?) -> Bool { false }
        func tuneToPlanes() -> Double? { lock.withLock { tunes.append(loose > 0 ? "refused" : "planes"); return loose > 0 ? nil : 2_400_000 } }
        func read() -> IQ? {
            Thread.sleep(forTimeInterval: 0.001)
            lock.withLock { loose -= 1 }
            return IQ(re: (0..<Rate.block).map { _ in Float.random(in: -1e-3...1e-3) }, im: (0..<Rate.block).map { _ in Float.random(in: -1e-3...1e-3) })
        }
        func close() {}
    }
    private func until(_ seconds: Double, _ test: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end { if test() { return true }; Thread.sleep(forTimeInterval: 0.01) }
        return test()
    }

    func testListeningLiveEndsAPause() {
        let live = expectation(description: "live"), paused = expectation(description: "paused")
        paused.assertForOverFulfill = false; live.assertForOverFulfill = false
        let scanner = Scanner(source: Noise(), loops: LoopStore(folder: folder), callbacks: .init(activity: { a, _ in
            if a == .paused { paused.fulfill() }; if a == .listening(98e6) { live.fulfill() }
        }))
        scanner.pause(true); scanner.start()
        wait(for: [paused], timeout: 5)
        scanner.listen(98e6, .wfm)
        wait(for: [live], timeout: 5)
        scanner.stop(); scanner.wait(atMost: 5)
    }
    /// A plug that came loose during a pause: the first tuning fails, and the next read mends it.
    func testPlanesAreTriedAgainWhenTuningFailed() {
        let radio = Noise(loose: 3), scanner = Scanner(source: radio, loops: LoopStore(folder: folder), callbacks: .init())
        scanner.watch(.planes); scanner.start()
        XCTAssertTrue(until(5) { radio.tuned.contains("planes") }); XCTAssertEqual(radio.tuned.prefix(4), ["refused", "refused", "refused", "planes"])
        scanner.stop(); scanner.wait(atMost: 5)
        // Where the receiver can't go, it doesn't try for ever.
        let short = Noise(loose: .max, coverage: [9_000.0...31e6]), other = Scanner(source: short, loops: LoopStore(folder: folder), callbacks: .init())
        other.share([]); other.watch(.planes); other.start()
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(short.tuned, ["refused"])
        other.stop(); other.wait(atMost: 5)
    }
    func testWhoStopsCanWaitForTheEnd() {
        let radio = Noise(), scanner = Scanner(source: radio, loops: LoopStore(folder: folder), callbacks: .init())
        scanner.start(); scanner.stop()
        let began = Date()
        scanner.wait(atMost: 20); scanner.wait(atMost: 20)
        XCTAssertLessThan(Date().timeIntervalSince(began), 10)
        let after = radio.tuned.count
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(radio.tuned.count, after)
    }
    /// A weather satellite that is there for half a minute. Then somebody pulls the plug.
    private final class Satellite: RadioSource {
        let title = "Satellite", coverage = [60e6...260e6], sender = LRPTSender { c, x, y in UInt8(60 + (x / 8 + c) % 100 + (y / 16) % 40) }
        private var centre = 0.0, phase = 0.0
        private(set) var blocks = 0
        var reached: (Int) -> Void = { _ in }
        func tune(_ hz: Double) { centre = hz }
        func tuneToSensors(converted: Double?) -> Bool { false }
        func close() {}
        func read() -> IQ? {
            var x = IQ(re: (0..<Rate.block).map { _ in Float.random(in: -1e-4...1e-4) }, im: (0..<Rate.block).map { _ in Float.random(in: -1e-4...1e-4) })
            let hz = BandPlan.weatherSatellites[0], step = 2 * .pi * (hz - centre + 1_000) / Rate.radio
            guard abs(hz - centre) < 200_000 else { return x }
            blocks += 1; reached(blocks)
            guard blocks < 3_300 else { return nil }
            let z = sender.samples(Rate.block)
            for i in 0..<Rate.block {
                phase += step; let c = Float(cos(phase)) * 0.01, s = Float(sin(phase)) * 0.01
                x.re[i] += z.re[i] * c - z.im[i] * s; x.im[i] += z.re[i] * s + z.im[i] * c
            }
            phase.formTruncatingRemainder(dividingBy: 2 * .pi)
            return x
        }
    }
    /// Opening another page in the middle of a pass would leave two pictures too short to keep, and the plug none at all.
    func testAPassIsOnePictureWhateverHappens() throws {
        let radio = Satellite(), lock = NSLock()
        var pictures: [Picture] = []
        let scanner = Scanner(source: radio, loops: LoopStore(folder: folder), skipFirstSweep: true, callbacks: .init(decoded: { _, d in
            if case .picture(let p) = d, p.progress == 1 { lock.withLock { pictures.append(p) } }
        }))
        scanner.findMap = { _ in nil }
        scanner.share([.pictures])
        radio.reached = { [unowned scanner] n in if n == 1_600 { scanner.share([.pictures, .messages]) } }
        scanner.start()
        scanner.wait(atMost: 120)
        let all = lock.withLock { pictures }
        XCTAssertGreaterThanOrEqual(radio.blocks, 3_300); XCTAssertFalse(all.isEmpty)
        XCTAssertGreaterThan(all.first?.height ?? 0, 170, "the whole pass, not a part of it")
    }

    func testEveryReadingHasItsJob() {
        let all: [Scanner.Reading: Job] = [.ft8: .messages, .ft8AndJS8: .messages, .wspr: .messages, .aprs: .messages, .acars: .messages, .typing: .messages, .navtex: .messages, .teletype: .messages,
                                           .satellite: .pictures, .map: .pictures, .dab: .stations, .longWaves: .beacons, .project: .beacons, .names: .beacons]
        for (r, j) in all { XCTAssertEqual(Job.of(.decoding(1e6, r)), j) }
    }
}
