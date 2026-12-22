import XCTest

/// A tune ends the test reception. No physical radio or audio encoder is needed.
private final class TestReceiver: RadioSource {
    let title = "Test receiver"
    let coverage = [9_000.0...1_200_000_000.0]
    private let lock = NSLock()
    private var tunes: [String] = []
    var received: [String] { lock.withLock { tunes } }
    let closed = DispatchSemaphore(value: 0)

    func tune(_ hz: Double) { lock.withLock { tunes.append("other") } }
    func tuneToSensors(converted: Double?) -> Bool { lock.withLock { tunes.append("sensors") }; return true }
    func tuneToPlanes() -> Double? { lock.withLock { tunes.append("planes") }; return 2_400_000 }
    func read() -> IQ? { nil }
    func close() { closed.signal() }
}

final class ReceiverStateTests: XCTestCase {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testPausePrecedesDedicatedReceptionAndPreservesIt() {
        let radio = TestReceiver(), paused = expectation(description: "paused")
        let scanner = Scanner(source: radio, loops: LoopStore(folder: folder), callbacks: .init(
            activity: { a, _ in if a == .paused { paused.fulfill() } }))
        scanner.watch(.planes)
        scanner.pause(true)
        scanner.start()
        defer { scanner.stop() }
        wait(for: [paused], timeout: 2)
        XCTAssertTrue(radio.received.isEmpty)
        scanner.pause(false)
        XCTAssertEqual(radio.closed.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(radio.received, ["planes"])
    }

    func testSensorsOnlySkipsSweepAndSatelliteSearch() {
        let radio = TestReceiver()
        let scanner = Scanner(source: radio, loops: LoopStore(folder: folder), callbacks: .init())
        scanner.share([.sensors])
        scanner.start()
        defer { scanner.stop() }
        XCTAssertEqual(radio.closed.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(radio.received, ["sensors"])
    }

    func testEmptyAssignmentDoesNotTune() {
        let radio = TestReceiver(), idle = DispatchSemaphore(value: 0)
        let scanner = Scanner(source: radio, loops: LoopStore(folder: folder), callbacks: .init(
            activity: { a, _ in if a == .idle { idle.signal() } }))
        scanner.share([])
        scanner.start()
        XCTAssertEqual(idle.wait(timeout: .now() + 2), .success)
        scanner.stop()
        XCTAssertEqual(radio.closed.wait(timeout: .now() + 2), .success)
        XCTAssertTrue(radio.received.isEmpty)
    }

    func testSecondaryAssignmentsAndPause() {
        typealias A = SensorWatch.Assignment
        XCTAssertEqual(A.sharing(sensors: false, planes: false), .idle)
        XCTAssertEqual(A.sharing(sensors: true, planes: false), .sensors)
        XCTAssertEqual(A.sharing(sensors: false, planes: true), .crafts(.planes))
        XCTAssertEqual(A.sharing(sensors: true, planes: true), .rotate)
        let radio = TestReceiver()
        let watch = SensorWatch(radio, burst: { _ in }, tyre: { _ in }, crafts: { _ in })
        defer { watch.stop() }
        watch.pause(true)
        watch.assign(.crafts(.planes))
        XCTAssertEqual(radio.closed.wait(timeout: .now() + 0.1), .timedOut)
        watch.assign(.sensors)
        watch.pause(false)
        XCTAssertEqual(radio.closed.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(radio.received, ["sensors"])
    }

    private func indexedRecording() throws -> Recording {
        let store = RecordingStore(folder: folder)
        let r = Recording(kind: .live, hz: 90e6, mode: .wfm, name: "Test", band: "FM", category: .radio, start: Date(timeIntervalSinceNow: -172_800), seconds: 1, snr: 5)
        let url = store.url(r)
        try Data([1]).write(to: url)
        try JSONEncoder().encode([r]).write(to: url.deletingLastPathComponent().appending(path: "recordings.json"))
        return r
    }

    func testRetentionIsAvailableBeforeFirstCleanup() throws {
        let r = try indexedRecording()
        let store = RecordingStore(folder: folder, days: 7)
        store.tidy()
        store.wait()
        XCTAssertEqual(store.recordings.map(\.id), [r.id])
        store.tidy(now: Date(timeIntervalSinceNow: 6 * 86_400))
        store.wait()
        XCTAssertTrue(store.recordings.isEmpty)
    }

    func testFailedDescriptionPreservesOriginal() throws {
        let r = try indexedRecording()
        let store = RecordingStore(folder: folder)
        let description = store.libraryFolder.appending(path: "\(r.id.uuidString).json")
        try FileManager.default.createDirectory(at: description, withIntermediateDirectories: false)
        let reported = expectation(description: "failed save")
        store.onError = { _ in reported.fulfill() }
        store.save(r, true)
        store.wait()
        wait(for: [reported], timeout: 1)
        XCTAssertEqual(try Data(contentsOf: store.url(r)), Data([1]))
        XCTAssertEqual(RecordingStore(folder: folder).recordings.map(\.id), [r.id])
    }

    func testInterruptedLibraryMoveCanBeRecoveredAndReversed() throws {
        let r = try indexedRecording()
        let store = RecordingStore(folder: folder)
        try FileManager.default.moveItem(at: store.url(r), to: store.libraryFolder.appending(path: r.file))
        let recovered = RecordingStore(folder: folder)
        XCTAssertEqual(recovered.recordings.first?.saved, true)
        recovered.save(r, false)
        recovered.wait()
        var back = try XCTUnwrap(RecordingStore(folder: folder).recordings.first)
        XCTAssertNotNil(back.released)
        back.released = nil
        XCTAssertEqual(back, r)
    }

    func testRecoveryDoesNotExpireSavedMediaWhenLibraryIsUnwritable() throws {
        let r = try indexedRecording()
        let store = RecordingStore(folder: folder)
        let description = store.libraryFolder.appending(path: "\(r.id.uuidString).json")
        try FileManager.default.createDirectory(at: description, withIntermediateDirectories: false)
        try FileManager.default.moveItem(at: store.url(r), to: store.libraryFolder.appending(path: r.file))
        let recovered = RecordingStore(folder: folder)
        recovered.tidy()
        recovered.mark([r], heard: true)
        recovered.wait()
        try FileManager.default.removeItem(at: description)
        let again = RecordingStore(folder: folder)
        XCTAssertEqual(again.recordings.first?.saved, true)
        XCTAssertEqual(again.recordings.first?.heard, true)
    }

    func testDiaryReloadWaitsForWritesAndRetriesAfterFailure() throws {
        let url = folder.appending(path: "diary.json")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let store = DiaryStore(file: url, onError: { _ in })
        var diary = Diary()
        for id in 1...3 {
            diary.heard(Reading(model: "Nexus", id: id, channel: 1, temperature: 20, humidity: 45), snr: 10, hz: 433.92e6, at: Date())
            store.save(diary)
        }
        XCTAssertEqual(store.load().entries, diary.entries)
        try FileManager.default.removeItem(at: url)
        store.save(diary)
        store.flush()
        XCTAssertEqual(DiaryStore(file: url).load().entries, diary.entries)
    }
}
