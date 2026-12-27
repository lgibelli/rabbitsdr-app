import XCTest
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

#if !os(Windows)
/// The C function, which XCTestCase's own `bind` hides.
private func settle(_ f: Int32, _ a: UnsafeMutablePointer<sockaddr>, _ n: socklen_t) -> Int32 { bind(f, a, n) }
#endif

/// Talks to a small stand-in for a decoder over a real connection on this computer.
final class OutsideDecoderTests: XCTestCase {
    private typealias Said = OutsideDecoder.Said

    func testTheRateFitsTheWidth() {
        func rate(_ w: Double) -> Double { OutsideDecoder(hz: 869e6, width: w).rate }
        XCTAssertEqual([1_000, 12_500, 62_500, 125_000, 250_000].map(rate), [48_000, 64_000, 256_000, 768_000, 768_000])
        for w in [1_000.0, 62_500, 250_000] {
            let d = OutsideDecoder(hz: 869e6, width: w), side = d.hz - d.centre
            XCTAssertGreaterThan(side, w / 2, "clear of the middle"); XCTAssertLessThanOrEqual(side + w / 2, Detector.usable, "within what is received well")
            XCTAssertEqual(Rate.block % d.factor, 0)
        }
        // At the edge of what a receiver covers, the page and the scanner have to agree.
        let edge = OutsideDecoder(hz: 30_900_000)
        XCTAssertTrue(AirspySource.covers(edge.hz)); XCTAssertFalse(edge.isReached(AirspySource.covers))
        XCTAssertTrue(OutsideDecoder().isReached(Receiver.rtlsdr.covers)); XCTAssertFalse(OutsideDecoder().isReached(Receiver.airspy.covers))
    }

    func testTheSignalArrivesInTheMiddleAndItsNeighbourDoesnt() {
        let d = OutsideDecoder(), n = 20 * Rate.block
        func strength(_ hz: Double, at tone: Double) -> Double {
            let step = 2 * Double.pi * (hz - d.centre) / Rate.radio, feed = OutsideDecoder.Feed(d)
            var out: [Float] = []
            for b in 0..<20 {
                let i = (b * Rate.block)..<((b + 1) * Rate.block)
                feed(IQ(re: i.map { Float(cos(step * Double($0))) }, im: i.map { Float(sin(step * Double($0))) })).withUnsafeBytes { out += $0.bindMemory(to: Float.self) }
            }
            XCTAssertEqual(out.count, 2 * n / d.factor)
            var re = 0.0, im = 0.0
            let from = out.count / 4, count = out.count / 2 - from
            for k in from..<(from + count) {
                let a = -2 * Double.pi * tone * Double(k) / d.rate, x = Double(out[2 * k]), y = Double(out[2 * k + 1])
                re += x * cos(a) - y * sin(a); im += x * sin(a) + y * cos(a)
            }
            return (re * re + im * im).squareRoot() / Double(count)
        }
        XCTAssertEqual(strength(d.hz, at: 0), 1, accuracy: 0.02)
        XCTAssertEqual(strength(d.hz + 20_000, at: 20_000), 1, accuracy: 0.02, "above stays above")
        XCTAssertLessThan(strength(d.hz + d.rate + 10_000, at: 10_000), 0.001, "nothing folds into it")
    }

    func testLinesAreReadHoweverTheyArrive() {
        let all = Data("{\"hello\":\"Made up\"}\n{\"packet\":\"11aF\",\"snr\":-3.5,\"rssi\":-113}\nnonsense\n\n{\"text\":\"Ship!\",\"from\":\"Robinson\"}\n{\"error\":\"no antenna\"}\n{\"new\":1}\n".utf8)
        let wanted: [Said] = [.hello("Made up"), .packet([0x11, 0xAF], snr: -3.5, rssi: -113), .text("Ship!", from: "Robinson", snr: nil), .trouble("no antenna")]
        for size in [1, 7, all.count] {
            var l = OutsideDecoder.Lines(), out: [Said] = []
            for i in stride(from: 0, to: all.count, by: size) { out += l.add(all[i..<min(all.count, i + size)]) }
            XCTAssertEqual(out, wanted, "\(size) at a time")
        }
    }

    func testNonsenseDoesNoHarm() {
        func read(_ s: String) -> Said? { OutsideDecoder.Lines.read(Data(s.utf8)) }
        for s in ["{\"packet\":\"1\"}", "{\"packet\":\"zz\"}", "{\"packet\":\"\"}", "{\"packet\":\"\(String(repeating: "00", count: 256))\"}", "{\"text\":\"\"}", "[]", "7", "{\"text\":5}"] { XCTAssertNil(read(s), s) }
        XCTAssertEqual(read("{\"packet\":\"00\",\"snr\":1e30,\"rssi\":1e30}"), .packet([0], snr: nil, rssi: nil))
        XCTAssertEqual(read("{\"text\":\"a\\u0007\\nb\"}"), .text("a b", from: nil, snr: nil), "no control characters")
        var l = OutsideDecoder.Lines()
        XCTAssertEqual(l.add(Data(repeating: 65, count: 100_000)), [])
        XCTAssertEqual(l.add(Data("\n{\"hello\":\"again\"}\n".utf8)), [.hello("again")], "a line without an end doesn't stop the next one")
    }

    #if !os(Windows)
    /// Takes one connection, as a decoder would.
    private final class Tool {
        let listener: Int32, port: UInt16
        private(set) var other: Int32 = -1
        init() {
            #if canImport(Darwin)
            listener = socket(AF_INET, SOCK_STREAM, 0)
            #else
            listener = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
            #endif
            var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
            a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
            let f = listener
            withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = settle(f, $0, n); _ = listen(f, 1); _ = getsockname(f, $0, &n) } }
            port = UInt16(bigEndian: a.sin_port)
        }
        /// Nothing here waits for ever.
        private func hurry(_ f: Int32) { var t = timeval(tv_sec: 10, tv_usec: 0); setsockopt(f, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size)) }
        func take() { hurry(listener); other = accept(listener, nil, nil); XCTAssertGreaterThanOrEqual(other, 0, "nobody came"); if other >= 0 { hurry(other) } }
        func say(_ s: String) { _ = Array(s.utf8).withUnsafeBytes { write(other, $0.baseAddress, $0.count) } }
        func hear(_ n: Int) -> Data {
            var out = Data(), b = [UInt8](repeating: 0, count: 65_536)
            while out.count < n { let k = read(other, &b, min(b.count, n - out.count)); if k <= 0 { break }; out += b[..<k] }
            return out
        }
        func hang() { if other >= 0 { _ = close(other); other = -1 } }
        deinit { hang(); _ = close(listener) }
    }
    private let quiet = IQ(re: [Float](repeating: 0, count: Rate.block), im: [Float](repeating: 0, count: Rate.block))

    func testADecoderGetsSamplesAndAnswers() throws {
        let tool = Tool(), d = OutsideDecoder(port: tool.port), answered = expectation(description: "answered"), gone = expectation(description: "gone")
        var said: [Said] = [], isThere = false
        let link = OutsideLink(d, tell: {
            switch $0 { case .said(let s): said.append(s); if said.count == 2 { answered.fulfill() }; case .lost(.gone): gone.fulfill(); case .connected: isThere = true; default: XCTFail("\($0)") }
        })
        tool.take()
        let first = tool.hear(d.greeting.count), about = try XCTUnwrap(JSONSerialization.jsonObject(with: first) as? [String: Any])
        XCTAssertEqual(first.last, 10); XCTAssertEqual(about["program"] as? String, "RabbitSDR"); XCTAssertEqual(about["format"] as? String, "cf32le")
        XCTAssertEqual(about["hz"] as? Double, 869_618_000); XCTAssertEqual(about["rate"] as? Double, 256_000)
        for _ in 0..<3 { link.push(quiet) }
        XCTAssertEqual(tool.hear(3 * Rate.block / 3 * 8).count, 3 * Rate.block / 3 * 8)
        tool.say("{\"hello\":\"Made up\"}\n{\"packet\":\"0102\"}\n")
        wait(for: [answered], timeout: 5)
        XCTAssertEqual(said, [.hello("Made up"), .packet([1, 2], snr: nil, rssi: nil)]); XCTAssertTrue(isThere)
        tool.hang()
        wait(for: [gone], timeout: 5)
        link.push(quiet)        // nobody is there any more
        link.close()
    }

    /// From the scanner's round to the decoder and back again.
    func testTheReceiverIsHandedOverUntilItIsTakenBack() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), tool = Tool()
        defer { try? FileManager.default.removeItem(at: folder) }
        let d = OutsideDecoder(hz: 14_100_000, width: 3_000, port: tool.port), there = expectation(description: "there"), read = expectation(description: "read"), back = expectation(description: "back")
        read.assertForOverFulfill = false; back.assertForOverFulfill = false
        var isBack = false      // on the scanner's thread, like all of its activity
        let scanner = Scanner(source: DemoSource(), loops: LoopStore(folder: folder), skipFirstSweep: true, callbacks: .init(
            activity: { a, _ in if case .outside(let hz) = a { XCTAssertEqual(hz, 14_100_000); XCTAssertFalse(isBack); there.fulfill() } else if a != .idle { isBack = true; back.fulfill() } },
            outside: { if case .said(.text("CQ", from: nil, snr: nil)) = $0 { XCTAssertEqual($1, 7); read.fulfill() } }))
        scanner.hand(to: d, session: 7)
        scanner.start()
        defer { scanner.stop() }
        tool.take()
        XCTAssertEqual(tool.hear(d.greeting.count), d.greeting)
        XCTAssertEqual(tool.hear(8 * 4_800).count, 8 * 4_800, "a tenth of a second at 48 kHz")
        tool.say("{\"text\":\"CQ\"}\n")
        wait(for: [there, read], timeout: 10)
        scanner.stopListening()     // as when a recording begins to play
        XCTAssertEqual(tool.hear(8 * 48_000).count, 8 * 48_000, "it goes on for another second")
        scanner.hand(to: nil)
        wait(for: [back], timeout: 10)
        XCTAssertLessThan(tool.hear(1 << 24).count, 1 << 24, "it hangs up")
    }

    func testNobodyAtThePortIsSaid() {
        let free = Tool().port, told = expectation(description: "told")     // closed again at once
        let link = OutsideLink(OutsideDecoder(port: free), tell: {
            guard case .lost(let p) = $0 else { return XCTFail("\($0)") }
            XCTAssertEqual(p.errorDescription, "Nothing answers at port \(free). Is the decoder running?"); told.fulfill()
        })
        wait(for: [told], timeout: 5)
        link.close()
    }

    func testADecoderThatStallsMissesWholeBlocks() {
        let tool = Tool(), d = OutsideDecoder(port: tool.port), link = OutsideLink(d, tell: { _ in })
        tool.take()
        for _ in 0..<1_000 { link.push(quiet) }        // ten seconds, which nobody fetches
        let limit = Date(timeIntervalSinceNow: 5)
        while link.missed == 0, Date() < limit { usleep(10_000) }
        XCTAssertGreaterThan(link.missed, 0)
        // What waited is still there, in one piece, and goes on as soon as the next block comes.
        let whole = d.greeting.count + 100 * Rate.block / 3 * 8, fed = expectation(description: "fed")
        DispatchQueue.global().async { for _ in 0..<200 { link.push(self.quiet); usleep(5_000) }; fed.fulfill() }
        let got = tool.hear(whole)
        XCTAssertEqual(got.count, whole); XCTAssertEqual(got.prefix(d.greeting.count), d.greeting)
        wait(for: [fed], timeout: 10)
        link.close()
    }
    #endif
}
