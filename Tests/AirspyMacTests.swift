#if canImport(IOKit) && !RABBITSDR_LIBUSB
import IOKit
import XCTest

/// What Apple's IOKit says about a request to the Airspy, and what libairspyhf makes of it.
final class AirspyMacTests: XCTestCase {
    private let sends: UInt8 = 0x40, receives: UInt8 = 0xC0
    private func result(_ type: UInt8, _ length: UInt16, _ r: Int32, _ moved: UInt32 = 0) -> Int32 { airspy_request_result(type, length, r, moved) }

    /// The library asks whether fewer than the four bytes of a frequency were moved, and compares without a sign.
    func testAFrequencyThatWasNotTakenIsNoSuccess() {
        for r in [kIOReturnNotResponding, kIOReturnNoDevice, kIOReturnTimeout, kIOReturnAborted, Int32(bitPattern: 0xE000_404F)] {    // the last is a refusal
            XCTAssertLessThan(UInt(bitPattern: Int(result(sends, 4, r))), 4)
            XCTAssertLessThan(result(sends, 0, r), 0, "nothing to send, so it's an error by its number")
            XCTAssertLessThan(result(receives, 4, r), 0)
        }
    }
    func testWhatWentWellIsCounted() {
        XCTAssertEqual(result(sends, 4, kIOReturnSuccess, 4), 4)
        XCTAssertEqual(result(sends, 0, kIOReturnSuccess), 0)
        XCTAssertEqual(result(receives, 64, kIOReturnUnderrun, 20), 20)
    }
    /// A frequency at the edge could be refused, and the app would then take the receiver for gone.
    func testTheSweepStaysWellInsideItsRange() {
        for hz in Scanner.windows.dropFirst() { XCTAssert(AirspySource.covers(hz - 300_000) && AirspySource.covers(hz + 300_000), "\(hz)") }
    }
}
#endif
