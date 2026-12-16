import XCTest

/// DMR's protection against wrong bits and what its link control says, checked against ETSI TS 102 361-1 and -2 in ways
/// that don't depend on how the tables were copied.
final class DMRTests: XCTestCase {
    private var seed: UInt64 = 5
    private func randomBits(_ n: Int) -> [Bool] { DMR.random(n, &seed) }

    // MARK: The codes

    /// x^power modulo the generator polynomial `g` of degree `degree`.
    private func remainder(_ power: Int, _ g: Int, _ degree: Int) -> Int {
        var r = 1
        for _ in 0..<power { r <<= 1; if r >> degree & 1 == 1 { r ^= g } }
        return r
    }
    private func parity(_ v: Int) -> Int { v.nonzeroBitCount & 1 }

    func testTheTablesBeginWithTheIdentity() {
        for (name, code) in [("Golay", DMR.golay), ("QR", DMR.quadratic), ("H16", DMR.hamming16), ("H7", DMR.hamming7)] {
            XCTAssertEqual(code.left, (0..<code.k).map { 1 << (code.k - 1 - $0) }, name)
        }
    }
    /// Each table is the code the standard names, made from the generator polynomial it gives.
    func testTheTablesFollowFromTheirPolynomials() {
        // Hamming (16,11) is (15,11) from x⁴ + x + 1 with a bit that makes every word even.
        XCTAssertEqual(DMR.hamming16.rows, (0..<11).map { remainder(14 - $0, 0b10011, 4) }.map { $0 << 1 | parity(1 << 4 | $0) })
        // Hamming (7,4) from x³ + x + 1.
        XCTAssertEqual(DMR.hamming7.rows, (0..<4).map { remainder(6 - $0, 0b1011, 3) })
        // Golay (23,12) from 61658 (octal), extended to (24,12) and shortened by four to (20,8).
        XCTAssertEqual(DMR.golay.rows, (4..<12).map { i in let p = remainder(22 - i, 0o6165, 11); return p << 1 | (1 + p.nonzeroBitCount) & 1 })
        // Quadratic residue (17,9) from 471 (octal), the first two information bits left out and a parity bit added.
        XCTAssertEqual(DMR.quadratic.rows, (2..<9).map { i in let p = remainder(16 - i, 0o471, 8); return p << 1 | (1 + p.nonzeroBitCount) & 1 })
    }
    func testEachCodeIsAsStrongAsItsName() {
        for (name, code, distance) in [("Golay", DMR.golay, 8), ("QR", DMR.quadratic, 6), ("H16", DMR.hamming16, 4), ("H7", DMR.hamming7, 3)] {
            XCTAssertEqual((1..<(1 << code.k)).map { code.encode($0).nonzeroBitCount }.min(), distance, name)
        }
    }
    func testCodesPutRightWhatTheyCan() {
        let word = DMR.golay.encode(0b0001_0001)
        XCTAssertEqual(DMR.golay.decode(word ^ 0b1000_0000_0100_0000_0001), 0b0001_0001, "three wrong bits")
        XCTAssertNil(DMR.golay.decode(word ^ 0b1001_0000_0100_0000_0001), "four")
        XCTAssertEqual(DMR.quadratic.decode(DMR.quadratic.encode(0b1010_101) ^ 0b1000_0000_0000_0001), 0b1010_101)
        XCTAssertNil(DMR.hamming16.decode(DMR.hamming16.encode(1_234) ^ 0b11), "two wrong bits are seen, not mended")
    }

    // MARK: Link control during the voice

    func testThePiecesAreSentColumnByColumn() {
        let lc = DMR.bytes(randomBits(72)), b = DMR.bits(lc), pieces = DMR.Spread.encode(lc)
        // Table E.6: LC(71), LC(60), LC(49), LC(39), LC(29), LC(19), LC(9), then a parity bit.
        XCTAssertEqual(Array(pieces[0][..<7]), [0, 11, 22, 32, 42, 52, 62].map { b[$0] })
        XCTAssertEqual(pieces.map(\.count), [32, 32, 32, 32])
    }
    func testThePiecesSurviveAWrongBitInEachRow() {
        for _ in 0..<20 {
            let lc = DMR.bytes(randomBits(72))
            var pieces = DMR.Spread.encode(lc)
            XCTAssertEqual(DMR.Spread.decode(pieces), lc)
            pieces[0][0].toggle(); pieces[1][9].toggle(); pieces[3][31].toggle()   // the last in the row of column checks
            XCTAssertEqual(DMR.Spread.decode(pieces), lc)
            pieces[0][8].toggle(); pieces[0][16].toggle()   // two in the first row: seen, not mended
            XCTAssertNil(DMR.Spread.decode(pieces))
        }
    }

    // MARK: What it says

    func testACall() {
        XCTAssertEqual(DMR.Link([0, 0, 0, 0, 0, 9, 0x12, 0xD6, 0x87]), .call(group: true, to: 9, from: 1_234_567))
        XCTAssertEqual(DMR.Link([3, 0, 0, 0x74, 0xCB, 0xB1, 0x12, 0xD6, 0x87]), .call(group: false, to: 7_654_321, from: 1_234_567))
        XCTAssertEqual(DMR.Link([0, 0x10, 0x20, 0, 0, 9, 0, 0, 1]), .call(group: true, to: 9, from: 1), "a maker's feature set")
        XCTAssertNil(DMR.Link([4, 0x10, 0, 0, 0, 0, 0, 0, 0]), "a maker's name format isn't known")
    }
    func testNamesInEveryCoding() {
        for (text, format, parts) in [("Q1DMR", 0, 1), ("Q1DMR Demo", 0, 2), ("Q1DMR Demonstration radio 12345", 0, 4), ("Zoë", 1, 1), ("Łukasz Q1DMR", 2, 2), ("Ω Q1DMR", 3, 3)] {
            let links = DMR.Link.alias(text, format: format)
            XCTAssertEqual(links.count, parts, text)
            var alias = DMR.Alias()
            for l in links.dropLast() { alias.add(DMR.Link(l.bytes)!) }
            XCTAssertNil(alias.text, "incomplete: \(text)")
            alias.add(DMR.Link(links.last!.bytes)!)
            XCTAssertEqual(alias.text, text)
        }
    }
    func testAPlace() {
        guard case .place(let lat, let lon, let error)? = DMR.Link(DMR.Link.place(latitude: -33.8568, longitude: 151.2153, error: 1).bytes) else { return XCTFail() }
        XCTAssertEqual(lat, -33.8568, accuracy: 0.00002); XCTAssertEqual(lon, 151.2153, accuracy: 0.00002); XCTAssertEqual(error, 1)
    }
    func testAnotherSpeakerForgetsTheName() {
        var t = DMR.Turn()
        t.add(.call(group: true, to: 9, from: 1))
        DMR.Link.alias("Q1ONE").forEach { t.add($0) }
        t.add(.call(group: true, to: 9, from: 1))
        XCTAssertEqual(t.alias.text, "Q1ONE")
        t.add(.call(group: true, to: 9, from: 2))
        XCTAssertNil(t.alias.text)
    }

    // MARK: Turns

    func testTheTurnBeforeEachBurst() {
        for turn in [0, 1] {
            var s: UInt64 = 9
            let b = DMR.cach(turn: turn, &s).flatMap { l -> [Bool] in let d = DigitalVoice.dibit(l); return [d & 2 != 0, d & 1 != 0] }
            XCTAssertEqual(DMR.turn(cach: b), turn + 1)
        }
    }
}
