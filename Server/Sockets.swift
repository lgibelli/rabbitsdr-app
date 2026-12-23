import Foundation
#if os(Windows)
import WinSDK
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#else
import Darwin
#endif

/// A connection, or the place where connections arrive. The only file that knows how sockets differ between systems. None
/// of its calls waits longer than it is told to.
final class Socket: @unchecked Sendable {
    #if os(Windows)
    typealias Handle = SOCKET
    private static let none = INVALID_SOCKET
    private static let begun: Bool = { var d = WSADATA(); return WSAStartup(0x0202, &d) == 0 }()
    #else
    typealias Handle = Int32
    private static let none: Handle = -1
    #endif
    enum Failure: Error { case taken, system(String) }

    private let handle: Handle
    /// Who is at the other end, as numbers.
    let peer: String
    private let lock = NSLock()
    private var isClosed = false

    private init(_ h: Handle, peer: String = "") {
        handle = h; self.peer = peer
        // Nothing here ever waits inside a call to the system.
        #if os(Windows)
        var on: u_long = 1
        ioctlsocket(h, FIONBIO, &on)
        #else
        _ = fcntl(h, F_SETFL, fcntl(h, F_GETFL) | O_NONBLOCK)
        _ = fcntl(h, F_SETFD, FD_CLOEXEC)        // a browser started from here must not keep the port
        #endif
        #if canImport(Darwin)
        var one: Int32 = 1
        setsockopt(h, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }
    deinit { close() }

    func close() {
        guard lock.withLock({ if isClosed { return false }; isClosed = true; return true }) else { return }
        #if os(Windows)
        closesocket(handle)
        #elseif canImport(Glibc)
        _ = Glibc.close(handle)
        #elseif canImport(Musl)
        _ = Musl.close(handle)
        #else
        _ = Darwin.close(handle)
        #endif
    }

    private static func address(_ ip: UInt32, _ port: Int) -> sockaddr_in {
        var a = sockaddr_in()
        #if canImport(Darwin)
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        #if os(Windows)
        a.sin_family = ADDRESS_FAMILY(AF_INET)
        a.sin_addr.S_un.S_addr = ip.bigEndian
        #else
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = ip.bigEndian
        #endif
        a.sin_port = UInt16(truncatingIfNeeded: port).bigEndian
        return a
    }
    private static func new() throws -> Handle {
        #if os(Windows)
        guard begun else { throw Failure.system("Windows has no network") }
        let h = WinSDK.socket(AF_INET, SOCK_STREAM, Int32(IPPROTO_TCP.rawValue))
        #elseif canImport(Glibc)
        let h = Glibc.socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #elseif canImport(Musl)
        let h = Musl.socket(AF_INET, Int32(SOCK_STREAM), 0)
        #else
        let h = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard h != none else { throw Failure.system(problem) }
        return h
    }
    private static func reach(_ a: inout sockaddr_in, _ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    }

    /// Waits for connections: from this computer only, or from the whole network.
    static func listen(port: Int, everywhere: Bool) throws -> Socket {
        let h = try new(), s = Socket(h)
        var one: Int32 = 1
        #if os(Windows)
        // On Windows, others could take the port over without this.
        _ = withUnsafePointer(to: &one) { $0.withMemoryRebound(to: CChar.self, capacity: 4) { setsockopt(h, SOL_SOCKET, ~SO_REUSEADDR, $0, 4) } }
        #else
        // So that it can start again at once after it ended.
        setsockopt(h, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
        var a = address(everywhere ? 0 : 0x7F00_0001, port)
        guard reach(&a, { bind(h, $0, $1) }) == 0 else { throw isTaken ? Failure.taken : .system(problem) }
        #if os(Windows)
        let ok = WinSDK.listen(h, 64)
        #elseif canImport(Glibc)
        let ok = Glibc.listen(h, 64)
        #elseif canImport(Musl)
        let ok = Musl.listen(h, 64)
        #else
        let ok = Darwin.listen(h, 64)
        #endif
        guard ok == 0 else { throw isTaken ? Failure.taken : .system(problem) }
        return s
    }
    /// The port it listens at, for whoever asked for any.
    var port: Int {
        var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(handle, $0, &n) } }
        return Int(UInt16(bigEndian: a.sin_port))
    }
    /// The next one who calls, or nil if nobody does in time.
    func accept(within seconds: Double) -> Socket? {
        guard wait(toWrite: false, until: Date(timeIntervalSinceNow: seconds)) else { return nil }
        var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
        let h = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { p in
            #if os(Windows)
            WinSDK.accept(handle, p, &n)
            #elseif canImport(Glibc)
            Glibc.accept(handle, p, &n)
            #elseif canImport(Musl)
            Musl.accept(handle, p, &n)
            #else
            Darwin.accept(handle, p, &n)
            #endif
        } }
        guard h != Self.none else { return nil }
        #if os(Windows)
        let ip = UInt32(bigEndian: a.sin_addr.S_un.S_addr)
        #else
        let ip = UInt32(bigEndian: a.sin_addr.s_addr)
        #endif
        return Socket(h, peer: [24, 16, 8, 0].map { "\(ip >> $0 & 255)" }.joined(separator: "."))
    }
    /// Calls a server on this computer. The tests do.
    static func connect(port: Int) throws -> Socket {
        let h = try new()
        var a = address(0x7F00_0001, port)
        #if os(Windows)
        let ok = reach(&a) { WinSDK.connect(h, $0, $1) }
        #elseif canImport(Glibc)
        let ok = reach(&a) { Glibc.connect(h, $0, $1) }
        #elseif canImport(Musl)
        let ok = reach(&a) { Musl.connect(h, $0, $1) }
        #else
        let ok = reach(&a) { Darwin.connect(h, $0, $1) }
        #endif
        let s = Socket(h)
        guard ok == 0 else { throw Failure.system(problem) }
        return s
    }

    private func wait(toWrite: Bool, until limit: Date) -> Bool {
        while !lock.withLock({ isClosed }) {
            // Never too long at once, so that it notices when it was closed.
            let left = limit.timeIntervalSinceNow, ms = Int32(max(0, min(500, left * 1_000)).rounded(.up))
            #if os(Windows)
            var p = WSAPOLLFD(fd: handle, events: SHORT(toWrite ? POLLWRNORM : POLLRDNORM), revents: 0)
            let n = WSAPoll(&p, 1, ms)
            #else
            var p = pollfd(fd: handle, events: Int16(toWrite ? POLLOUT : POLLIN), revents: 0)
            let n = poll(&p, 1, ms)
            #endif
            if n > 0 { return true }
            if n < 0, !Self.isInterrupted { return false }
            if left <= 0 { return false }
        }
        return false
    }
    /// What has arrived, at most so much. Nil if nothing came in time; empty when the other end has closed or is gone.
    func read(_ most: Int, until limit: Date) -> Data? {
        while true {
            guard wait(toWrite: false, until: limit) else { return nil }
            var d = [UInt8](repeating: 0, count: most)
            #if os(Windows)
            let n = d.withUnsafeMutableBytes { Int(recv(handle, $0.baseAddress!.assumingMemoryBound(to: CChar.self), Int32(most), 0)) }
            #else
            let n = d.withUnsafeMutableBytes { recv(handle, $0.baseAddress!, most, 0) }
            #endif
            if n > 0 { return Data(d[..<n]) }
            if n < 0, Self.isInterrupted { continue }
            return Data()
        }
    }
    /// All of it. False if the other end is gone, or so slow that this took too long.
    func write(_ d: Data, until limit: Date) -> Bool {
        var at = 0
        let bytes = [UInt8](d)
        while at < bytes.count {
            guard wait(toWrite: true, until: limit) else { return false }
            let part = min(65_536, bytes.count - at)
            #if os(Windows)
            let n = bytes.withUnsafeBytes { Int(send(handle, $0.baseAddress!.advanced(by: at).assumingMemoryBound(to: CChar.self), Int32(part), 0)) }
            #elseif canImport(Darwin)
            let n = bytes.withUnsafeBytes { send(handle, $0.baseAddress! + at, part, 0) }
            #else
            let n = bytes.withUnsafeBytes { send(handle, $0.baseAddress! + at, part, Int32(MSG_NOSIGNAL)) }
            #endif
            if n > 0 { at += n } else if n == 0 || !Self.isInterrupted { return false }
        }
        return true
    }
    /// Nothing more will be written, so the other end can stop waiting.
    func finishWriting() {
        #if os(Windows)
        _ = shutdown(handle, SD_SEND)
        #else
        _ = shutdown(handle, Int32(SHUT_WR))
        #endif
    }

    // MARK: What went wrong

    #if os(Windows)
    private static var isTaken: Bool { [WSAEADDRINUSE, WSAEACCES].contains(WSAGetLastError()) }
    private static var isInterrupted: Bool { [WSAEINTR, WSAEWOULDBLOCK].contains(WSAGetLastError()) }
    private static var problem: String { "Windows error \(WSAGetLastError())" }
    #else
    private static var isTaken: Bool { errno == EADDRINUSE }
    private static var isInterrupted: Bool { errno == EINTR || errno == EAGAIN }
    private static var problem: String { String(cString: strerror(errno)) }
    #endif
}
