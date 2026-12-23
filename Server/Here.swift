import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

// What the model needs from the system it runs on. The Mac app has its own of each, most of them in App/OnThisMac.swift.
// Some have the names of Apple's types, so that the model needs no change.

/// The same as in project.yml. A test compares the two.
let appVersion = "0.2.0"

/// Where the program keeps what it hears, and where the demo keeps what it makes up. Set before the model is made.
enum Folders {
    static var data = usual ?? URL(fileURLWithPath: ".").appending(path: "rabbitsdr-data")
    static var demo: URL { data.appending(path: "Demo") }

    /// Nil on a Mac, where the app has a folder of its own that this program must not touch.
    static var usual: URL? {
        let all = ProcessInfo.processInfo.environment
        func folder(_ name: String) -> URL? { all[name].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) } }
        #if os(Windows)
        return folder("LOCALAPPDATA")?.appending(path: "RabbitSDR")
        #elseif os(macOS)
        return nil
        #else
        // A path that isn't whole doesn't count, says the standard.
        if let x = folder("XDG_DATA_HOME"), all["XDG_DATA_HOME"]!.hasPrefix("/") { return x.appending(path: "rabbitsdr") }
        return folder("HOME")?.appending(path: ".local/share/rabbitsdr")
        #endif
    }
    /// Only for the user, because recordings are nobody else's business.
    static func make() throws {
        #if os(Windows)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        #else
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        #endif
    }
}

/// The settings, in one file in the data folder.
final class UserDefaults: @unchecked Sendable {
    static let standard = UserDefaults(Folders.data.appending(path: "settings.plist"))
    private let file: URL, lock = NSLock(), queue = DispatchQueue(label: "settings", qos: .utility)
    private var all: [String: Any], isDue = false

    init(_ file: URL) {
        self.file = file
        all = (try? Data(contentsOf: file)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]
    }
    func object(forKey k: String) -> Any? { lock.withLock { all[k] } }
    func string(forKey k: String) -> String? { object(forKey: k) as? String }
    func data(forKey k: String) -> Data? { object(forKey: k) as? Data }
    func stringArray(forKey k: String) -> [String]? { object(forKey: k) as? [String] }
    func dictionary(forKey k: String) -> [String: Any]? { object(forKey: k) as? [String: Any] }
    func bool(forKey k: String) -> Bool { object(forKey: k) as? Bool ?? false }
    func integer(forKey k: String) -> Int { object(forKey: k) as? Int ?? Int(double(forKey: k)) }
    func float(forKey k: String) -> Float { Float(double(forKey: k)) }
    func double(forKey k: String) -> Double {
        let v = object(forKey: k)
        let d = v as? Double ?? (v as? Int).map { Double($0) } ?? 0
        return d.isFinite && abs(d) < 1e15 ? d : 0
    }
    func removeObject(forKey k: String) { set(nil, forKey: k) }
    func set(_ v: Any?, forKey k: String) {
        let first = lock.withLock { all[k] = (v as? Float).map { Double($0) } ?? v; defer { isDue = true }; return !isDue }
        // A slider changes many times while it moves.
        if first { queue.asyncAfter(deadline: .now() + 0.5) { self.save() } }
    }
    private func save() {
        let now: [String: Any]? = lock.withLock { defer { isDue = false }; return isDue ? all : nil }
        guard let now else { return }
        do { try PropertyListSerialization.data(fromPropertyList: now, format: .xml, options: 0).write(to: file, options: .atomic) }
        catch { NSLog("Could not save the settings. \(error.localizedDescription)") }
    }
    /// Before the program ends.
    func flush() { queue.sync { save() } }
}

/// Only macOS slows programs down that nobody sees.
final class Awake { var isOn = false }

extension AppModel {
    /// The program says itself when it ends, in main.swift.
    func endWithApp() {}
}

/// The places of towns come from Apple's maps in the Mac app. Here a locator or latitude and longitude are needed.
enum PlaceFinder { static func find(_ typed: String) async throws -> FoundPlace? { nil } }

/// Nobody writes down here what people say: the Mac app does it with macOS.
@MainActor @Observable final class Scribe {
    struct Piece { var key: String, recording: Recording, file: URL }
    @ObservationIgnored var pieces: [() -> [Piece]] = []
    @ObservationIgnored var finished: (Piece, Transcript) -> Void = { _, _ in }
    var isAllowed = false
    func start() {}
    func wake() {}
}

/// The window around the station being listened to, line by line. Whoever watches keeps the lines.
struct Waterfall {
    static let width = 768, height = 110
    private(set) var centre = 0.0
    /// Width of spectrum it shows.
    static let span = Rate.radio * Double(width * (4096 / width)) / 4096

    mutating func clear() { Air.shared.clear() }
    mutating func add(_ spectrum: [Float], floor: Float, centre: Double) {
        self.centre = centre
        let per = spectrum.count / Self.width
        guard per > 0 else { return }
        let skip = (spectrum.count - per * Self.width) / 2
        Air.shared.line((0..<Self.width).map { x in
            let top = spectrum[(skip + x * per)..<(skip + (x + 1) * per)].max()!
            return UInt8(max(0, min(255, (dB(top / floor) - 3) / 42 * 255)))
        }, centre: centre)
    }
}
