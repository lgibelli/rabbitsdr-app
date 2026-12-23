import XCTest
#if canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

/// The picture files of Linux and Windows.
final class PNGTests: XCTestCase {
    private func picture(_ w: Int, _ h: Int, _ kind: Bitmap.Kind, _ f: (Int, Int, Int) -> Int) -> Bitmap {
        Bitmap(width: w, height: h, kind: kind, bytes: (0..<h).flatMap { y in (0..<w).flatMap { x in (0..<kind.rawValue).map { UInt8(truncatingIfNeeded: f(x, y, $0)) } } })!
    }
    private func sky(_ x: Int, _ y: Int, _ k: Int) -> Int { min(255, 60 + y * (k + 1) / 2 + Int(20 * sin(Double(x) / 30))) }

    func testRefusesWhatDoesNotFit() {
        XCTAssertNil(Bitmap(width: 2, height: 2, kind: .colour, bytes: [1, 2, 3])); XCTAssertNil(Bitmap(width: 0, height: 2, kind: .grey, bytes: []))
    }
    func testAFileIsMadeOfItsParts() {
        let b = [UInt8](picture(5, 4, .colour, sky).png(["Title": "7.878 MHz", "Description": "Größe"]))
        XCTAssertEqual(Array(b[..<8]), [0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10])
        var at = 8, names: [String] = []
        while at + 12 <= b.count {
            let n = b[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            names.append(String(decoding: b[at + 4..<at + 8], as: UTF8.self))
            XCTAssertEqual(b[at + 8 + n..<at + 12 + n].reduce(0) { $0 << 8 | UInt32($1) }, Deflate.crc32(b[at + 4..<at + 8 + n]))
            at += 12 + n
        }
        XCTAssertEqual(at, b.count); XCTAssertEqual(names, ["IHDR", "sRGB", "tEXt", "iTXt", "IDAT", "IEND"])
    }
    func testChecksum() { XCTAssertEqual(Deflate.crc32(Array("123456789".utf8)), 0xCBF4_3926) }

    #if canImport(ImageIO)
    /// What macOS sees in the file: the points, how many bytes each has, and the texts.
    private func system(_ d: Data, _ kind: Bitmap.Kind = .colour) throws -> (bytes: [UInt8], width: Int, height: Int, title: String?, about: String?) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(d as CFData, nil)), i = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(CGImageSourceGetStatus(source), .statusComplete)
        let png = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        let data = try XCTUnwrap(i.dataProvider?.data as Data?), each = i.bitsPerPixel / 8
        var rows = (0..<i.height).flatMap { y in data[y * i.bytesPerRow..<y * i.bytesPerRow + i.width * each] }
        // What had no colours was written without them, and macOS may fill up each point to four bytes.
        if each == 1, kind != .grey { rows = rows.flatMap { [$0, $0, $0] } }
        if each == 4, kind == .colour { rows = rows.indices.filter { $0 % 4 < 3 }.map { rows[$0] } }
        return (rows, i.width, i.height, png?[kCGImagePropertyPNGTitle] as? String, png?[kCGImagePropertyPNGDescription] as? String)
    }
    func testTheSystemSeesTheSamePicture() throws {
        var dice = TypingCase.Dice()
        let all: [(String, Bitmap)] = [
            ("one point", picture(1, 1, .colour) { _, _, k in 50 * k }), ("sky", picture(320, 240, .colour, sky)), ("a line", picture(1_000, 1, .grey) { x, _, _ in x }), ("a column", picture(1, 1_000, .colour) { _, y, k in y * k }),
            ("noise", picture(300, 200, .colour) { _, _, _ in Int.random(in: 0...255, using: &dice) }), ("nothing", picture(700, 500, .colour) { _, _, _ in 0 }),
            ("a map", picture(1_809, 300, .grey) { x, y, _ in (x * y / 900) % 40 < 2 ? 0 : 255 }), ("seen through", picture(200, 100, .colourAndAlpha) { x, y, k in k == 3 ? 255 : sky(x, y, k) }),
            ("many blocks", picture(900, 700, .colour) { x, y, k in sky(x, y, k) + Int.random(in: 0...7, using: &dice) }),
        ]
        for (name, p) in all {
            let s = try system(p.png(), p.kind)
            XCTAssertEqual([s.width, s.height], [p.width, p.height], name)
            XCTAssertTrue(s.bytes == p.bytes, name)
        }
    }
    func testTextsAreFound() throws {
        for (title, about) in [("7.878 MHz USB Weather maps, 2026-12-23T10:00:00Z", "A map"), ("Città di Genova ☀️", "Größe: groß")] {
            let s = try system(picture(9, 9, .colour, sky).png(["Title": title, "Description": about]))
            XCTAssertEqual(s.title, title); XCTAssertEqual(s.about, about)
        }
    }
    func testItIsAboutAsSmallAsTheSystems() throws {
        let p = picture(900, 700, .colour, sky), own = p.png().count
        let i = try XCTUnwrap(CGImageSourceCreateWithData(p.png() as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }), out = NSMutableData()
        let d = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(d, i, nil); XCTAssertTrue(CGImageDestinationFinalize(d))
        print("PNG: \(own) bytes, the system's \(out.length)")
        XCTAssertLessThan(own, 2 * out.length); XCTAssertLessThan(own, p.bytes.count / 4)
    }
    #endif

    /// Through the part of the app that keeps pictures.
    func testReceivedPicturesAreKept() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RecordingStore(folder: folder), p = picture(320, 240, .colour, sky)
        let r = Recording(kind: .picture, hz: 14.23e6, mode: .usb, name: "Pictures (SSTV)", band: "20 m", category: .image, start: Date(), seconds: 36, snr: 20, text: "Robot 36")
        store.add(r, picture: Picture(mode: "Robot 36", width: 320, height: 240, rgb: p.bytes, progress: 1)); store.wait()
        let d = try Data(contentsOf: store.url(try XCTUnwrap(store.recordings.first)))
        #if canImport(ImageIO)
        let s = try system(d)
        XCTAssertEqual([s.width, s.height], [320, 240]); XCTAssertEqual(s.title, RecordingStore.title(r)); XCTAssertEqual(s.about, "Robot 36")
        XCTAssertTrue(s.bytes == p.bytes)
        #else
        XCTAssertGreaterThan(d.count, 1_000)
        #endif
        store.add(r, picture: Picture(mode: "", width: 3, height: 3, rgb: [], progress: 0)); store.wait()
        XCTAssertEqual(store.recordings.count, 1, "an empty picture is none")
    }
}
