import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// A decoder that somebody runs beside the app, as a program of its own. The app sends it what the receiver hears around one
/// frequency and shows what it answers. It never fetches, installs or starts such a program. How they talk is in
/// docs/outside-decoders.md.
struct OutsideDecoder: Codable, Equatable {
    /// Where MeshCore is in most of Europe.
    var hz = 869_618_000.0, width = 62_500.0
    var port: UInt16 = 8_690

    static let widths = 1_000.0...250_000
    /// The middle of what is received has a small blemish, so the signal is kept beside it.
    var centre: Double { hz - max(100_000, width / 2 + 25_000) }
    /// Whether a receiver gets there, with as much on both sides as it needs to receive well.
    func isReached(_ covers: (Double) -> Bool) -> Bool { covers(centre) && covers(centre + Detector.usable) && (centre < 2 * Detector.usable || covers(centre - Detector.usable)) }
    /// At least four times the width, as far as the receiver delivers that much.
    var factor: Int { [16, 12, 8, 6, 4, 3, 2].first { Rate.radio / Double($0) >= 4 * width } ?? 1 }
    var rate: Double { Rate.radio / Double(factor) }

    /// The first line, before the samples begin.
    var greeting: Data {
        struct Line: Encodable { let program = "RabbitSDR", version = 1, format = "cf32le"; let hz, width, rate: Double }
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        return try! e.encode(Line(hz: hz, width: width, rate: rate)) + [10]
    }

    /// Moves the signal to zero and leaves out what is too far beside it.
    final class Feed {
        private let mixer: Mixer, filters: (FIR, FIR)?
        init(_ d: OutsideDecoder) {
            mixer = Mixer(shift: d.hz - d.centre, rate: Rate.radio)
            let n = d.factor, taps = lowpass(cutoff: d.rate / 3, rate: Rate.radio, taps: 16 * n + 1)
            filters = n > 1 ? (FIR(taps, by: n), FIR(taps, by: n)) : nil
        }
        /// Pairs of 32-bit numbers, the smallest byte first, as GNU Radio and others read them.
        func callAsFunction(_ x: IQ) -> Data {
            var y = mixer(x)
            if let filters { y = IQ(re: filters.0(y.re), im: filters.1(y.im)) }
            var both = [Float](repeating: 0, count: 2 * y.count)
            for i in 0..<y.count { both[2 * i] = y.re[i]; both[2 * i + 1] = y.im[i] }
            return both.withUnsafeBytes { Data($0) }
        }
    }

    /// What a decoder says, one thing on each line.
    enum Said: Equatable {
        case hello(String)
        /// A packet of MeshCore as it was sent, which the app reads itself.
        case packet([UInt8], snr: Float?, rssi: Int?)
        case text(String, from: String?, snr: Float?)
        case trouble(String)
    }

    enum Event { case connected, said(Said), lost(Problem) }
    enum Problem: LocalizedError {
        case nobody(UInt16), failed(Int32), gone, notHere
        var errorDescription: String? {
            switch self {
            case .nobody(let p): "Nothing answers at port \(p). Is the decoder running?"
            case .failed(let e): "The decoder can’t be reached: \(String(cString: strerror(e)))."
            case .gone: "The decoder has ended the connection."
            case .notHere: "On Windows the app can’t do this yet."
            }
        }
    }

    /// Puts lines together from what arrives. Whatever isn't understood is left out, because another program wrote it.
    struct Lines {
        static let longest = 16_384
        private var line = Data(), isTooLong = false

        mutating func add(_ d: Data) -> [Said] {
            var out: [Said] = []
            for part in d.split(separator: 10, omittingEmptySubsequences: false).enumerated() {
                if part.offset > 0 {
                    if !isTooLong, let s = Self.read(line) { out.append(s) }
                    line = Data(); isTooLong = false
                }
                if line.count + part.element.count > Self.longest { isTooLong = true; line = Data() } else if !isTooLong { line += part.element }
            }
            return out
        }

        private struct Line: Decodable { var hello, packet, text, from, error: String?, snr: Float?, rssi: Double? }
        static func read(_ d: Data) -> Said? {
            guard let l = try? JSONDecoder().decode(Line.self, from: d) else { return nil }
            func clean(_ s: String, _ most: Int = 2_000) -> String? { let t = String(Packet.printable(s.utf8).prefix(most)); return t.isEmpty ? nil : t }
            let snr = l.snr.flatMap { $0.isFinite && abs($0) < 200 ? $0 : nil }
            if let p = l.packet { return bytes(p).map { .packet($0, snr: snr, rssi: l.rssi.flatMap { abs($0) < 300 ? Int($0) : nil }) } }
            if let t = l.text.flatMap({ clean($0) }) { return .text(t, from: l.from.flatMap { clean($0, 60) }, snr: snr) }
            if let e = l.error.flatMap({ clean($0, 300) }) { return .trouble(e) }
            return l.hello.flatMap { clean($0, 60) }.map(Said.hello)
        }
        /// No packet of LoRa is longer than 255 bytes.
        private static func bytes(_ hex: String) -> [UInt8]? {
            let h = Array(hex.utf8)
            guard !h.isEmpty, h.count % 2 == 0, h.count <= 510 else { return nil }
            func digit(_ c: UInt8) -> UInt8? { switch c { case 48...57: c - 48; case 65...70: c - 55; case 97...102: c - 87; default: nil } }
            var out: [UInt8] = []
            for i in stride(from: 0, to: h.count, by: 2) { guard let a = digit(h[i]), let b = digit(h[i + 1]) else { return nil }; out.append(a << 4 | b) }
            return out
        }
    }
}

#if !os(Windows)
/// The connection to a decoder on this computer, and nowhere else. What it says is told on a queue of its own.
final class OutsideLink: @unchecked Sendable {
    /// A decoder that falls behind by more than two seconds misses something, instead of filling the memory.
    static let patience = 2.0
    /// A program that has the port open but takes no connections isn't waited for any longer.
    static let deadline = 3.0

    private let queue = DispatchQueue(label: "outside", qos: .userInitiated)
    private let feed: OutsideDecoder.Feed, most: Int
    private let tell: (OutsideDecoder.Event) -> Void
    // Behind the lock: what waits to be sent, whole blocks only, so that the decoder never gets half a number.
    private let lock = NSLock()
    private var waiting: Data, isOpen = true, lost = 0
    // Only on the queue.
    private var file: Int32 = -1, isConnected = false, reads: DispatchSourceRead?, connects: DispatchSourceWrite?, lines = OutsideDecoder.Lines()

    /// Blocks that the decoder didn't get, because it was too slow.
    var missed: Int { lock.withLock { lost } }

    init(_ d: OutsideDecoder, tell: @escaping (OutsideDecoder.Event) -> Void) {
        feed = .init(d); most = Int(d.rate * Self.patience) * 8; self.tell = tell; waiting = d.greeting
        queue.async { [self] in connect(d.port) }
    }
    private func connect(_ port: UInt16) {
        guard lock.withLock({ isOpen }) else { return }
        #if canImport(Glibc)
        let f = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let f = socket(AF_INET, Int32(SOCK_STREAM), 0)
        #endif
        guard f >= 0 else { return stop(.failed(errno)) }
        file = f
        _ = fcntl(f, F_SETFL, fcntl(f, F_GETFL) | O_NONBLOCK); _ = fcntl(f, F_SETFD, FD_CLOEXEC)
        #if canImport(Darwin)
        var one: Int32 = 1
        setsockopt(f, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
        // The file is closed only when both sources have let go of it.
        let users = DispatchGroup()
        users.enter(); users.enter()
        users.notify(queue: queue) { shut(f) }
        let r = DispatchSource.makeReadSource(fileDescriptor: f, queue: queue), w = DispatchSource.makeWriteSource(fileDescriptor: f, queue: queue)
        r.setCancelHandler { users.leave() }; w.setCancelHandler { users.leave() }
        r.setEventHandler { [weak self] in self?.read() }
        w.setEventHandler { [weak self] in self?.connected(port) }
        (reads, connects) = (r, w)
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        let done = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { reach(f, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }, e = errno
        r.activate(); w.activate()
        if done != 0, e != EINPROGRESS { return stop(e == ECONNREFUSED ? .nobody(port) : .failed(e)) }
        queue.asyncAfter(deadline: .now() + Self.deadline) { [weak self] in if let self, file >= 0, !isConnected { stop(.nobody(port)) } }
    }
    /// There is an answer to the call, good or bad.
    private func connected(_ port: UInt16) {
        guard file >= 0, !isConnected else { return }
        var e: Int32 = 0, n = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(file, SOL_SOCKET, SO_ERROR, &e, &n)
        guard e == 0 else { return stop(e == ECONNREFUSED ? .nobody(port) : .failed(e)) }
        isConnected = true
        connects?.cancel(); connects = nil
        tell(.connected)
        flush()
    }
    private func read() {
        guard file >= 0, isConnected else { return }
        var b = [UInt8](repeating: 0, count: 16_384)
        let n = recv(file, &b, b.count, 0)
        if n > 0 { lines.add(Data(b[..<n])).forEach { tell(.said($0)) } } else if n == 0 || errno != EAGAIN && errno != EINTR { stop(.gone) }
    }

    /// Called by whoever reads the receiver, for each block.
    func push(_ x: IQ) {
        let d = feed(x)
        let goesOn = lock.withLock {
            guard isOpen else { return false }
            if waiting.count + d.count > most { lost += 1 } else { waiting += d }
            return true
        }
        // Also when there was no room for this one, because that is when something has to leave.
        if goesOn { queue.async { [weak self] in self?.flush() } }
    }
    func close() { lock.withLock { isOpen = false; waiting = Data() }; queue.async { [self] in stop(nil) } }

    private func flush() {
        #if canImport(Darwin)
        let how: Int32 = 0
        #else
        let how = Int32(MSG_NOSIGNAL)
        #endif
        while file >= 0, isConnected {
            let part = lock.withLock { Data(waiting.prefix(262_144)) }
            guard !part.isEmpty else { return }
            let n = part.withUnsafeBytes { send(file, $0.baseAddress, $0.count, how) }
            if n > 0 { lock.withLock { if isOpen { waiting = Data(waiting.dropFirst(n)) } } } else if errno == EINTR { continue } else { if errno != EAGAIN { stop(.gone) }; return }
        }
    }
    /// Says why, unless `close` was called.
    private func stop(_ why: OutsideDecoder.Problem?) {
        let wasOpen = lock.withLock { defer { isOpen = false; waiting = Data() }; return isOpen }
        file = -1; isConnected = false
        reads?.cancel(); connects?.cancel(); reads = nil
        connects = nil
        if wasOpen, let why { tell(.lost(why)) }
    }
}
/// The C functions, which the link's own names hide.
private func shut(_ f: Int32) { _ = close(f) }
private func reach(_ f: Int32, _ a: UnsafePointer<sockaddr>, _ n: socklen_t) -> Int32 { connect(f, a, n) }
#else
final class OutsideLink {
    init(_ d: OutsideDecoder, tell: @escaping (OutsideDecoder.Event) -> Void) { tell(.lost(.notHere)) }
    func push(_ x: IQ) {}
    func close() {}
}
#endif
