import XCTest

final class HeldTests: XCTestCase {
    private struct Line: Identifiable, Equatable { let id: Int; var text = "" }
    func testNewLinesWait() {
        let held = Held([5, 3, 1]), now = [Line(id: 9), Line(id: 1, text: "changed"), Line(id: 7), Line(id: 5), Line(id: 3)]
        XCTAssertEqual(held.arrange(now), [Line(id: 5), Line(id: 3), Line(id: 1, text: "changed")], "the order of before, with what they say now")
        XCTAssertEqual(held.rest(now).map(\.id), [9, 7]); XCTAssertTrue(held.contains(3)); XCTAssertFalse(held.contains(9))
    }
    func testDeletedLinesGo() {
        let held = Held([5, 3, 1])
        XCTAssertEqual(held.arrange([Line(id: 1), Line(id: 5)]).map(\.id), [5, 1]); XCTAssertEqual(held.arrange([Line]()), []); XCTAssertEqual(held.rest([Line(id: 1)]), [])
    }
}
