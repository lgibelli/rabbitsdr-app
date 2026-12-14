import XCTest

final class OutlineTests: XCTestCase {
    func testShowsWhereARecordingIsLoud() {
        // A second of silence, one of something loud, one half as loud.
        let x = [Float](repeating: 0, count: 24_000) + (0..<24_000).map { 0.4 * sin(Float($0)) } + (0..<24_000).map { 0.2 * sin(Float($0)) }
        let o = Outline.of(x, points: 300)
        XCTAssertEqual(o.count, 300)
        XCTAssertEqual(o[50], 0); XCTAssertEqual(o[150], 1, accuracy: 0.02); XCTAssertEqual(o[250], 0.5, accuracy: 0.02)
        let f = Outline.fit(o, 30)
        XCTAssertEqual(f.count, 30); XCTAssertEqual(f[5], 0); XCTAssertEqual(f[15], 1, accuracy: 0.02)
    }
    func testAShortWordIsStillVisibleInALongRecording() {
        var x = [Float](repeating: 0.01, count: 24_000 * 600); for i in 5_000_000..<5_002_400 { x[i] = 0.5 }
        XCTAssertEqual(Outline.fit(Outline.of(x), 150).max(), 1)
    }
    func testSilenceStaysFlatAndNothingIsNothing() {
        XCTAssertLessThan(Outline.of([Float](repeating: 0.001, count: 5_000)).max()!, 0.1)
        XCTAssertEqual(Outline.of([]), []); XCTAssertEqual(Outline.of([0.5]), [1]); XCTAssertEqual(Outline.fit([], 10), [])
    }
}
