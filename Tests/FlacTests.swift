import XCTest
#if canImport(AVFoundation)
import AVFoundation
#endif

/// The sound files of Linux and Windows. What is written is read back by the app itself and, on a Mac, also by the system.
final class FlacTests: XCTestCase {
    private var folder = URL.temporaryDirectory
    override func setUp() { folder = URL.temporaryDirectory.appending(path: UUID().uuidString); try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func written(_ x: [Int16], rate: Double = 24_000, pieces: Int = 10_000, tags: [(String, String)] = []) throws -> URL {
        let url = folder.appending(path: "\(UUID().uuidString).flac"), w = try FlacWriter(url, rate: rate, tags: tags.map { (name: $0.0, text: $0.1) })
        for i in stride(from: 0, to: x.count, by: pieces) { try w.write(x[i..<min(x.count, i + pieces)]) }
        try w.finish()
        return url
    }
    /// Sound of every kind that is hard on a coder in its own way.
    private static let sounds: [(name: String, x: [Int16])] = {
        var dice = TypingCase.Dice()
        func voice(_ i: Int) -> Double { let t = Double(i) / 24_000; return 6_000 * (1 + sin(2 * .pi * 3 * t)) * (sin(2 * .pi * 140 * t) + 0.5 * sin(2 * .pi * 840 * t) + 0.2 * sin(2 * .pi * 2_300 * t)) }
        return [
            ("nothing", []), ("one sample", [-7]), ("three samples", [1, -2, 3]), ("exactly a block", (0..<4_096).map { Int16($0 % 100) }), ("a block and one", (0..<4_097).map { Int16($0 % 100) }),
            ("silence", [Int16](repeating: 0, count: 50_000)), ("a steady level", [Int16](repeating: -12_345, count: 9_999)),
            ("as loud as can be", (0..<40_001).map { $0 / 50 % 2 == 0 ? .max : .min }), ("up and down with every sample", (0..<20_000).map { $0 % 2 == 0 ? .max : .min }),
            ("loud noise", (0..<60_000).map { _ in Int16.random(in: .min ... .max, using: &dice) }), ("soft noise", (0..<60_000).map { _ in Int16.random(in: -40...40, using: &dice) }),
            ("a tone", (0..<48_000).map { Int16(20_000 * sin(Double($0) * 0.13)) }), ("a voice with noise", (0..<100_003).map { Int16(voice($0) + Double.random(in: -300...300, using: &dice)) }),
            ("clicks in silence", (0..<50_000).map { $0 % 7_001 == 0 ? 32_000 : 0 }), ("silence that begins in the middle", (0..<30_000).map { $0 < 10_000 ? Int16($0 % 3_000) : 0 }),
        ]
    }()

    func testEverythingComesBackAsItWas() throws {
        for (name, x) in Self.sounds {
            for pieces in [1_000_000, 777] {
                let s = try Flac.read(written(x, pieces: pieces))
                XCTAssertEqual(s.samples, x, name); XCTAssertEqual(s.rate, 24_000, name); XCTAssertTrue(s.isWhole, name)
            }
        }
        for rate in [8_000.0, 11_025, 12_000, 48_000, 96_000] {
            let x = Self.sounds[12].x, s = try Flac.read(written(x, rate: rate))
            XCTAssertEqual(s.samples, x, "\(rate)"); XCTAssertEqual(s.rate, Int(rate))
        }
    }
    /// Blocks are counted in a way that takes more bytes from the 128th on, and more again from the 2,048th.
    func testLongRecordingsComeBack() throws {
        let n = 4_096 * 2_100 + 99, x = (0..<n).map { Int16(truncatingIfNeeded: ($0 &* $0) >> 7 & 0xFF) }
        let start = Date(), url = try written(x, pieces: 100_000), wrote = Date().timeIntervalSince(start)
        let s = try Flac.read(url)
        XCTAssertTrue(s.isWhole); XCTAssertEqual(s.samples, x)
        print("FLAC: \(Int(Double(n) / 24_000 / wrote)) times as fast as real time")
        XCTAssertLessThan(wrote, Double(n) / 24_000 / 20, "writing a recording must not hold up the receiver")
    }
    func testItIsSmallerThanWithout() throws {
        func size(_ i: Int) throws -> Double { let x = Self.sounds[i].x; return try Double(Data(contentsOf: written(x)).count) / Double(2 * x.count) }
        XCTAssertLessThan(try size(5), 0.01); XCTAssertLessThan(try size(10), 0.5); XCTAssertLessThan(try size(12), 0.75)
        XCTAssertLessThan(try size(9), 1.01, "noise can't be made smaller, but it mustn't get larger either")
    }
    func testTextsStayWithTheSound() throws {
        let tags = [("TITLE", "145.650 MHz FM Q0DEMO, 2026-12-23T10:00:00Z"), ("ARTIST", "Čeština = ☂️"), ("COMMENT", "2 m ham band. 21 dB above the noise")]
        XCTAssertEqual(try Flac.read(written([1, 2, 3], tags: tags)).tags, Dictionary(uniqueKeysWithValues: tags))
    }

    /// When the program is killed, what was written until then can be played.
    func testWhatWasWrittenIsThereWithoutAnEnd() throws {
        let x = Self.sounds[12].x, url = folder.appending(path: "cut.flac"), w = try FlacWriter(url, rate: 24_000)
        try w.write(x[..<50_000])
        // Nobody says `finish`.
        let s = try Flac.read(url)
        XCTAssertFalse(s.isWhole); XCTAssertEqual(s.samples, Array(x[..<(50_000 / 4_096 * 4_096)]))
        #if canImport(AVFoundation)
        XCTAssertEqual(try system(url), s.samples)
        #endif
        // Ended in the middle of a block, that one is lost.
        let shorter = folder.appending(path: "shorter.flac")        // Windows wouldn't let go of the one that is still being written
        try Data(contentsOf: url).dropLast(100).write(to: shorter)
        XCTAssertEqual(try Flac.read(shorter).samples, Array(x[..<(50_000 / 4_096 * 4_096 - 4_096)]))
        withExtendedLifetime(w) {}
    }
    func testDamageIsNoticed() throws {
        let x = Self.sounds[12].x
        var b = [UInt8](try Data(contentsOf: written(x)))
        b[b.count / 2] ^= 4
        let s = try Flac.read(b)
        XCTAssertFalse(s.isWhole); XCTAssertEqual(s.samples, Array(x.prefix(s.samples.count))); XCTAssertGreaterThan(s.samples.count, 20_000)
        XCTAssertThrowsError(try Flac.read([1, 2, 3])); XCTAssertThrowsError(try Flac.read([UInt8](repeating: 7, count: 100)))
        // Whatever is in a file, reading it ends.
        var dice = TypingCase.Dice()
        let short = [UInt8](try Data(contentsOf: written(Array(x[..<9_000]))))
        for _ in 0..<300 {
            var bad = short
            for _ in 0..<3 { bad[Int.random(in: 4..<bad.count, using: &dice)] = UInt8.random(in: 0...255, using: &dice) }
            _ = try? Flac.read(bad); _ = try? Flac.read(Array(bad[..<Int.random(in: 0..<bad.count, using: &dice)]))
        }
    }
    /// The examples of RFC 1321.
    func testChecksum() {
        func md5(_ s: String) -> String { var m = MD5(); m.add(Array(s.utf8)); return MeshCore.hex(m.finish()) }
        XCTAssertEqual(md5(""), "d41d8cd98f00b204e9800998ecf8427e"); XCTAssertEqual(md5("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(md5("12345678901234567890123456789012345678901234567890123456789012345678901234567890"), "57edf4a22be3c955ac49da2e2107b67a")
    }

    #if canImport(AVFoundation)
    /// What macOS reads from the file.
    private func system(_ url: URL) throws -> [Int16] {
        let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        XCTAssertEqual(f.fileFormat.channelCount, 1)
        var out: [Int16] = []
        let b = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 65_536))
        while true {
            // The end is an error to macOS if the file doesn't say how long it is.
            do { try f.read(into: b) } catch { if f.length > out.count { throw error }; break }
            guard b.frameLength > 0 else { break }
            out += UnsafeBufferPointer(start: b.int16ChannelData![0], count: Int(b.frameLength))
        }
        return out
    }
    func testTheSystemReadsTheSame() throws {
        for (name, x) in Self.sounds where !x.isEmpty {
            let url = try written(x)
            XCTAssertEqual(try AVAudioFile(forReading: url).length, Int64(x.count), name)
            XCTAssertEqual(try system(url), x, name)
        }
        for rate in [8_000.0, 11_025, 48_000] { XCTAssertEqual(try AVAudioFile(forReading: written(Self.sounds[12].x, rate: rate)).fileFormat.sampleRate, rate) }
    }
    #endif

    /// What the app keeps, through the parts of the app that keep it.
    func testRecordingsAndLoopsAreSoundFilesOfTheirKind() throws {
        let store = RecordingStore(folder: folder), x = Self.sounds[12].x
        let r = Recording(kind: .chatter, hz: 145_650_000, mode: .nfm, name: "Test", band: "2 m", category: .ham, start: Date(), seconds: 4, snr: 20, text: "Hello")
        store.add(r, samples: x); store.wait()
        let file = try XCTUnwrap(store.recordings.first.map(store.url))
        XCTAssertEqual(file.pathExtension, SoundFile.ending)
        let loops = LoopStore(folder: folder.appending(path: "Loops"))
        var lengths: [Double] = []
        for _ in 0..<2 { loops.append(Array(x[..<48_000]), to: "1456500-nfm") { lengths.append($0) } }
        loops.wait()
        XCTAssertEqual(lengths, [2, 4])
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Loops").path)), ["1456500-nfm.pcm", "1456500-nfm.\(SoundFile.ending)"], "nothing half-finished stays behind")
        #if !canImport(AVFoundation) || PORTABLE
        let s = try Flac.read(file)
        XCTAssertEqual(s.samples, x); XCTAssertTrue(s.isWhole)
        XCTAssertEqual(s.tags["TITLE"], RecordingStore.title(r)); XCTAssertEqual(s.tags["COMMENT"], "2 m. 20 dB above the noise. Hello")
        XCTAssertEqual(try Flac.read(loops.audio("1456500-nfm")).samples, Array(x[..<48_000]) + Array(x[..<48_000]))
        #else
        XCTAssertEqual(Double(try AVAudioFile(forReading: file).length), Double(x.count), accuracy: 3_000)
        #endif
    }
}
