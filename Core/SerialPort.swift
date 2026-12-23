import Foundation
#if canImport(IOKit) && !PORTABLE
import IOKit
import IOKit.serial
#endif

/// Something on USB that presents itself as a serial port, such as a MeshCore radio.
struct SerialDevice: Identifiable, Codable, Equatable {
    var path: String, name: String
    var vendor: Int, product: Int, serial: String?
    var id: String { path }

    /// The path can change from socket to socket. These numbers stay.
    func isSame(_ o: SerialDevice) -> Bool { vendor == o.vendor && product == o.product && serial == o.serial }

    #if canImport(IOKit) && !PORTABLE
    /// Those plugged in. None of them is opened, because some devices start anew when somebody does that.
    static var connected: [SerialDevice] {
        var all: io_iterator_t = 0, out: [SerialDevice] = []
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOSerialBSDServiceValue), &all) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(all) }
        while case let port = IOIteratorNext(all), port != 0 {
            defer { IOObjectRelease(port) }
            func above(_ key: String) -> Any? { IORegistryEntrySearchCFProperty(port, kIOServicePlane, key as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) }
            guard let path = IORegistryEntryCreateCFProperty(port, kIOCalloutDeviceKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                  let vendor = above("idVendor") as? Int, let product = above("idProduct") as? Int else { continue }       // not on USB
            let name = (above("USB Product Name") as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            out.append(.init(path: path, name: name.isEmpty ? String(path.dropFirst("/dev/cu.".count)) : name, vendor: vendor, product: product, serial: above("USB Serial Number") as? String))
        }
        return out.sorted { $0.path < $1.path }
    }
    #endif
}

#if !os(Windows)
/// The C function, which the link's own `close` hides.
private func closeFile(_ f: Int32) { _ = close(f) }

/// An open serial port at 115,200 bits a second. To be used on the queue it was opened with.
final class SerialLink: MeshWire {
    enum Problem: LocalizedError {
        case busy, failed(Int32)
        var errorDescription: String? {
            switch self {
            case .busy: "Another program is using it."
            #if os(Linux)
            case .failed(EACCES): "This system doesn’t let you open it. On most Linux systems, whoever uses serial ports has to be in the group “dialout”, on some “uucp”."
            #endif
            case .failed(let e): "It can’t be opened: \(String(cString: strerror(e)))."
            }
        }
    }
    private let file: Int32, source: DispatchSourceRead

    init(path: String, queue: DispatchQueue, received: @escaping (Data) -> Void, ended: @escaping () -> Void) throws {
        let f = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard f >= 0 else { throw errno == EBUSY ? Problem.busy : .failed(errno) }
        var t = termios()
        guard tcgetattr(f, &t) == 0 else { let e = errno; closeFile(f); throw Problem.failed(e) }
        // TIOCEXCL, which Swift doesn't know: nobody else may open it meanwhile
        #if canImport(Darwin)
        _ = ioctl(f, 0x2000_740D)
        #else
        _ = ioctl(f, 0x540C)
        #endif
        cfmakeraw(&t)
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        cfsetspeed(&t, speed_t(B115200))
        guard tcsetattr(f, TCSANOW, &t) == 0 else { let e = errno; closeFile(f); throw Problem.failed(e) }
        tcflush(f, TCIOFLUSH)
        file = f
        source = DispatchSource.makeReadSource(fileDescriptor: f, queue: queue)
        source.setEventHandler { [source] in
            var b = [UInt8](repeating: 0, count: 4_096)
            let n = read(f, &b, b.count)
            if n > 0 { received(Data(b[..<n])) } else if n == 0 || errno != EAGAIN && errno != EINTR { source.cancel(); ended() }      // unplugged
        }
        source.setCancelHandler { closeFile(f) }
        source.resume()
    }
    /// The questions are a few bytes long, so they always fit. If not, they are asked again.
    func send(_ d: Data) { if !source.isCancelled { _ = d.withUnsafeBytes { write(file, $0.baseAddress, $0.count) } } }
    func close() { source.cancel() }
}
#endif
