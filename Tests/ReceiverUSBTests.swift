#if RABBITSDR_FAKE_USB
import XCTest

/// The receivers as the app opens them, on a made-up libusb: RABBITSDR_LIBUSB=fake swift test --filter ReceiverUSBTests
final class ReceiverUSBTests: XCTestCase {
    override func setUp() { fake_reset(); fake_pace(1) }
    override func tearDown() {
        XCTAssertNil(fake_misuse().map { String(cString: $0) })
        fake_reset()
    }
    /// What had already arrived can still be read.
    private func ends(_ source: RadioSource) -> Bool { (0..<400).contains { _ in source.read() == nil } }
    private func took(_ work: () throws -> Void) rethrows -> TimeInterval { let since = Date(); try work(); return Date().timeIntervalSince(since) }

    func testAnRTLSDRTunesAndDelivers() throws {
        fake_plug(FAKE_RTL)
        XCTAssertEqual(Receiver.connected, [.rtlsdr]); XCTAssertEqual(Receiver.choose(.airspy), .rtlsdr)
        let before = fake_alive(), source = try RTLSource()
        XCTAssertEqual(fake_rate(), RTLSource.rate, accuracy: 1)
        for hz in [100e6, 433.92e6, 24.5e6, 1_090e6] {
            source.tune(hz)
            XCTAssertEqual(fake_oscillator(), hz + 3.57e6, accuracy: 500, "one step of its divider")
            for _ in 0..<20 { XCTAssertEqual(source.read()?.re.count, Rate.block) }
        }
        source.tune(7e6)                                        // below its tuner
        XCTAssertEqual(source.read()?.re.count, Rate.block)
        XCTAssertNotNil(source.tuneToPlanes())
        XCTAssertEqual(source.read()?.re.count, 3 * Rate.block)
        source.close()
        XCTAssertTrue(ends(source))
        XCTAssertEqual(fake_alive(), before, "something wasn't given back")
    }
    func testAnAirspyTunesAndDelivers() throws {
        fake_plug(FAKE_AIRSPY)
        XCTAssertEqual(Receiver.connected, [.airspy])
        let before = fake_alive(), source = try AirspySource()
        for hz in [7e6, 100e6, 145.8e6] {
            source.tune(hz)
            XCTAssertEqual(Double(fake_airspy_khz()), hz / 1e3, accuracy: 6)
            for _ in 0..<20 { XCTAssertEqual(source.read()?.re.count, Rate.block) }
        }
        source.close()
        XCTAssertTrue(ends(source))
        XCTAssertEqual(fake_alive(), before, "something wasn't given back")
    }
    /// It must not go on listening at the old frequency, so it's opened afresh and tuned again.
    func testAnAirspyThatDoesNotTuneStartsAfresh() throws {
        fake_plug(FAKE_AIRSPY)
        XCTAssertEqual(Receiver.connected, [.airspy])           // opens the lookout, which stays
        let before = fake_alive(), source = try AirspySource()
        source.tune(7e6)
        XCTAssertNotNil(source.read())
        fake_control_fails(FAKE_AIRSPY, 1, -9)                  // LIBUSB_ERROR_PIPE: the second try does it
        source.tune(100e6)
        XCTAssertEqual(fake_airspy_khz(), 100_005)
        fake_control_fails(FAKE_AIRSPY, 2, -9)
        source.tune(145.8e6)
        XCTAssertEqual(fake_airspy_khz(), 100_005)
        XCTAssertNotNil(source.read())
        XCTAssertEqual(fake_airspy_khz(), 145_805)
        source.close()
        XCTAssertTrue(ends(source))
        XCTAssertEqual(fake_alive(), before, "something wasn't given back")
    }
    /// A loose plug shouldn't end anything, and it goes on where it was tuned to.
    func testBothComeBackAfterALoosePlug() throws {
        for (kind, receiver) in [(FAKE_RTL, Receiver.rtlsdr), (FAKE_AIRSPY, .airspy)] {
            fake_plug(kind)
            let source = try receiver.open()
            source.tune(100e6)
            for trouble in [FAKE_GONE, FAKE_GONE, FAKE_STALL, FAKE_ERROR] {
                for _ in 0..<5 { XCTAssertNotNil(source.read()) }
                // The RTL-SDR's reader tries five times before it leaves the rest to the app.
                for _ in 0..<(trouble == FAKE_GONE ? 1 : kind == FAKE_RTL ? 8 : 2) { fake_next(kind, trouble, 0) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { fake_plug(kind) }
                for _ in 0..<200 { XCTAssertNotNil(source.read()) }
            }
            if kind == FAKE_RTL { XCTAssertEqual(fake_oscillator(), 103.57e6, accuracy: 500) } else { XCTAssertEqual(fake_airspy_khz(), 100_005) }
            source.close()
            fake_unplug(kind)
        }
    }
    /// Stop has to work at once, also while it waits for a receiver that is gone.
    func testStoppingDoesNotWaitForAReceiverThatIsGone() throws {
        for (kind, receiver) in [(FAKE_RTL, Receiver.rtlsdr), (FAKE_AIRSPY, .airspy)] {
            fake_plug(kind)
            let source = try receiver.open()
            source.tune(100e6)
            fake_unplug(kind)
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { source.interrupt() }
            XCTAssertLessThan(took { while source.read() != nil {} }, 4)
            XCTAssertLessThan(took { source.close() }, 1)
        }
    }
    func testWhyItCannotBeOpened() {
        func reason(_ r: Receiver) -> RadioError? { do { _ = try r.open(); return nil } catch { return error as? RadioError } }
        for (kind, receiver) in [(FAKE_RTL, Receiver.rtlsdr), (FAKE_AIRSPY, .airspy)] {
            XCTAssertEqual(reason(receiver), .notFound)
            fake_plug(kind)
            fake_take(kind, 1)
            XCTAssertTrue(receiver.isConnected); XCTAssertEqual(reason(receiver), .busy)
            fake_take(kind, 0)
            fake_refuse(kind, -12)                              // LIBUSB_ERROR_NOT_SUPPORTED, from Windows without the driver
            XCTAssertTrue(receiver.isConnected); XCTAssertEqual(reason(receiver), .refused)
            fake_refuse(kind, 0)
        }
    }
    func testItNoticesAReceiverAtOnce() {
        let first = expectation(description: "plugged in"), second = expectation(description: "plugged out")
        let since = Date()
        let seen = Seen(first, second)
        Receiver.watch { seen.look() }
        Thread.sleep(forTimeInterval: 0.2)
        fake_plug(FAKE_RTL)
        wait(for: [first], timeout: 1)
        fake_unplug(FAKE_RTL)
        wait(for: [second], timeout: 1)
        XCTAssertLessThan(Date().timeIntervalSince(since), 1.5, "it only looked after two seconds")
    }
    private final class Seen: @unchecked Sendable {
        private let lock = NSLock(), first: XCTestExpectation, second: XCTestExpectation
        private var step = 0
        init(_ a: XCTestExpectation, _ b: XCTestExpectation) { first = a; second = b }
        func look() {
            lock.lock(); defer { lock.unlock() }
            let there = RTLSource.isConnected
            if step == 0, there { step = 1; first.fulfill() } else if step == 1, !there { step = 2; second.fulfill() }
        }
    }
}
#endif
