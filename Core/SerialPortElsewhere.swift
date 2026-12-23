import Foundation
#if os(Windows)
import CTray
import WinSDK
#endif

// Serial ports on Linux and Windows. What a list is made of can be tried anywhere; only asking Windows needs Windows.

extension SerialDevice {
    #if !(canImport(IOKit) && !PORTABLE)
    /// Those plugged in. None of them is opened, because some devices start anew when somebody does that.
    static var connected: [SerialDevice] {
        #if os(Windows)
        windows(ports: WindowsPorts.present, WindowsPorts.known)
        #else
        linux()
        #endif
    }
    #endif

    // MARK: Linux

    #if !os(Windows)
    /// Linux lists every port in /sys, and above it the USB device it belongs to. `root` is for the tests.
    static func linux(root: String = "") -> [SerialDevice] {
        func names(_ folder: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: root + folder)) ?? []).sorted() }
        func real(_ path: String) -> String? { realpath(path, nil).map { defer { free($0) }; return String(cString: $0) } }
        func text(_ path: String) -> String? {
            (try? String(contentsOfFile: path, encoding: .utf8)).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        // The names in here stay the same from socket to socket, as far as the device has a number of its own.
        var lasting: [String: String] = [:]
        for n in names("/dev/serial/by-id") { if let to = real(root + "/dev/serial/by-id/" + n), lasting[to] == nil { lasting[to] = root + "/dev/serial/by-id/" + n } }
        return names("/dev").filter { $0.hasPrefix("ttyACM") || $0.hasPrefix("ttyUSB") }.compactMap { tty in
            let path = root + "/dev/" + tty
            var device = SerialDevice(path: real(path).flatMap { lasting[$0] } ?? path, name: tty, vendor: 0, product: 0, serial: nil)
            var place = real(root + "/sys/class/tty/" + tty + "/device") ?? ""
            while place.count > 1 {
                if let v = text(place + "/idVendor").flatMap({ Int($0, radix: 16) }), let p = text(place + "/idProduct").flatMap({ Int($0, radix: 16) }) {
                    device.vendor = v; device.product = p; device.serial = text(place + "/serial")
                    if let n = text(place + "/product") { device.name = n }
                    break
                }
                place = (place as String).split(separator: "/", omittingEmptySubsequences: false).dropLast().joined(separator: "/")
            }
            return device
        }
    }
    #endif

    // MARK: Windows

    /// One entry of what Windows remembers of a USB device, whether it is plugged in or not.
    struct Remembered {
        /// Such as `VID_303A&PID_1001`, `VID_303A&PID_1001&MI_00` for one part of a device with several, or `VID_0403+PID_6001+A50285BIA`.
        var kind: String
        /// The serial number, or if it has none something with `&` that depends on the socket.
        var instance: String
        /// `COM3`.
        var port: String?
        var name: String?
        /// How the instances of its parts begin.
        var parts: String?
    }
    static func windows(ports: Set<String>, _ all: [Remembered]) -> [SerialDevice] {
        func number(_ kind: String, _ key: String) -> Int? { kind.range(of: key).flatMap { Int(kind[$0.upperBound...].prefix(4), radix: 16) } }
        var out: [SerialDevice] = [], seen = Set<String>()
        for r in all {
            guard let port = r.port, ports.contains(port), !seen.contains(port), let vendor = number(r.kind, "VID_"), let product = number(r.kind, "PID_") else { continue }
            seen.insert(port)
            var serial: String? = r.instance
            if r.kind.contains("+") {
                // FTDI's driver writes the number behind the kind, with one more letter for the part.
                serial = r.kind.split(separator: "+").dropFirst(2).first.map { String($0.dropLast()) }
            } else if let part = r.kind.range(of: "&MI_") {
                // One part of a device: the whole device has the serial number.
                serial = all.first { $0.kind == r.kind[..<part.lowerBound] && $0.parts.map { !$0.isEmpty && r.instance.hasPrefix($0) } == true }?.instance
            }
            if serial?.contains("&") == true || serial?.isEmpty == true { serial = nil }
            let name = r.name?.replacingOccurrences(of: " (\(port))", with: "").trimmingCharacters(in: .whitespaces) ?? ""
            out.append(.init(path: port, name: name.isEmpty ? port : name, vendor: vendor, product: product, serial: serial))
        }
        return out.sorted { ($0.path.count, $0.path) < ($1.path.count, $1.path) }      // COM9 before COM10
    }
}

#if os(Windows)
/// What the registry says about serial ports. It may be read by everybody.
private enum WindowsPorts {
    private final class Key {
        let key: HKEY
        init?(_ parent: HKEY?, _ path: String) {
            var k: HKEY?
            guard path.withCString(encodedAs: UTF16.self, { RegOpenKeyExW(parent, $0, 0, 0x2_0019, &k) }) == 0, let k else { return nil }      // KEY_READ
            key = k
        }
        deinit { RegCloseKey(key) }
        var keys: [String] {
            var out: [String] = []
            while true {
                var name = [WCHAR](repeating: 0, count: 256), n = DWORD(name.count)
                guard RegEnumKeyExW(key, DWORD(out.count), &name, &n, nil, nil, nil, nil) == 0 else { return out }
                out.append(String(decoding: name.prefix(Int(n)), as: UTF16.self))
            }
        }
        /// All texts in it.
        var texts: [String: String] {
            var out: [String: String] = [:], i: DWORD = 0
            while true {
                var name = [WCHAR](repeating: 0, count: 256), n = DWORD(name.count), kind: DWORD = 0, data = [BYTE](repeating: 0, count: 4_096), size = DWORD(data.count)
                let answer = RegEnumValueW(key, i, &name, &n, nil, &kind, &data, &size)
                i += 1
                if answer == 234 { continue }       // longer than anything of interest
                guard answer == 0 else { return out }
                guard kind == 1 else { continue }   // REG_SZ
                let letters = stride(from: 0, to: Int(size) - 1, by: 2).map { UInt16(data[$0]) | UInt16(data[$0 + 1]) << 8 }
                out[String(decoding: name.prefix(Int(n)), as: UTF16.self)] = String(decoding: letters.prefix { $0 != 0 }, as: UTF16.self)
            }
        }
    }
    /// HKEY_LOCAL_MACHINE.
    private static let machine = HKEY(bitPattern: Int(Int32(bitPattern: 0x8000_0002)))

    /// Those there now.
    static var present: Set<String> { Set((Key(machine, "HARDWARE\\DEVICEMAP\\SERIALCOMM")?.texts ?? [:]).values) }
    static var known: [SerialDevice.Remembered] {
        ["USB", "FTDIBUS"].flatMap { bus -> [SerialDevice.Remembered] in
            guard let all = Key(machine, "SYSTEM\\CurrentControlSet\\Enum\\" + bus) else { return [] }
            return all.keys.flatMap { kind -> [SerialDevice.Remembered] in
                guard let k = Key(all.key, kind) else { return [] }
                // The list also has what was plugged in years ago, and its port may belong to something else by now.
                return k.keys.filter { tray_has_device("\(bus)\\\(kind)\\\($0)") != 0 }.map { instance in
                    let own = Key(k.key, instance)?.texts ?? [:]
                    return .init(kind: kind, instance: instance, port: Key(k.key, instance + "\\Device Parameters")?.texts["PortName"], name: own["FriendlyName"], parts: own["ParentIdPrefix"])
                }
            }
        }
    }
}

/// An open serial port at 115,200 bits a second. To be used on the queue it was opened with.
final class SerialLink: MeshWire {
    enum Problem: LocalizedError {
        case busy, failed(UInt32)
        var errorDescription: String? {
            switch self {
            case .busy: "Another program is using it."
            case .failed(2): "It can’t be opened: it isn’t there any more."
            case .failed(let e): "It can’t be opened (Windows error \(e))."
            }
        }
    }
    private let file: HANDLE, lock = NSLock()
    private var isOpen = true

    init(path: String, queue: DispatchQueue, received: @escaping (Data) -> Void, ended: @escaping () -> Void) throws {
        // To read and write, for nobody else meanwhile, and only if it exists.
        let opened = ("\\\\.\\" + path).withCString(encodedAs: UTF16.self) { CreateFileW($0, 0xC000_0000, 0, nil, 3, 0, nil) }
        guard let f = opened, f != INVALID_HANDLE_VALUE else { let e = GetLastError(); throw e == 5 || e == 32 ? Problem.busy : .failed(e) }
        func failed() -> Problem { let e = GetLastError(); CloseHandle(f); return .failed(e) }
        var settings = DCB()
        settings.DCBlength = DWORD(MemoryLayout<DCB>.size)
        guard GetCommState(f, &settings), "baud=115200 parity=N data=8 stop=1 dtr=on rts=on".withCString(encodedAs: UTF16.self, { BuildCommDCBW($0, &settings) }), SetCommState(f, &settings) else { throw failed() }
        // Reading returns with the first byte, or after a twentieth of a second with none. Until then writing has to wait.
        var patience = COMMTIMEOUTS(ReadIntervalTimeout: .max, ReadTotalTimeoutMultiplier: .max, ReadTotalTimeoutConstant: 50, WriteTotalTimeoutMultiplier: 0, WriteTotalTimeoutConstant: 1_000)
        guard SetCommTimeouts(f, &patience) else { throw failed() }
        PurgeComm(f, 0x0F)
        file = f
        let t = Thread { [self] in
            var b = [UInt8](repeating: 0, count: 4_096)
            while lock.withLock({ isOpen }) {
                var n: DWORD = 0
                guard ReadFile(f, &b, DWORD(b.count), &n, nil) else {
                    // Unplugged.
                    if lock.withLock({ defer { isOpen = false }; return isOpen }) { queue.async { ended() } }
                    break
                }
                if n > 0 { let d = Data(b[..<Int(n)]); queue.async { received(d) } }
            }
            CloseHandle(f)
        }
        t.name = "serial"
        t.start()
    }
    /// The questions are a few bytes long, so they always fit. If not, they are asked again.
    func send(_ d: Data) {
        lock.withLock {
            guard isOpen else { return }
            var n: DWORD = 0
            _ = d.withUnsafeBytes { WriteFile(file, $0.baseAddress, DWORD($0.count), &n, nil) }
        }
    }
    func close() { lock.withLock { isOpen = false } }
}
#endif
