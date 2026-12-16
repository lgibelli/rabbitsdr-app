import XCTest

final class DialTests: XCTestCase {
    func testTheDialShowsMegahertzKilohertzAndTensOfHertz() {
        XCTAssertEqual(Dial.text(1_090e6), "1090.000.00")
        XCTAssertEqual(Dial.text(145.5e6), " 145.500.00")
        XCTAssertEqual(Dial.text(7_074_120), "   7.074.12")
        XCTAssertEqual(Dial.text(nil), " ---.---.--")
    }
}
