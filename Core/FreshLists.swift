import Foundation

/// Lists that change between two versions of the app. rabbitsdr.com has the newest ones, and the app asks once a day.
/// It comes with a copy of each, for a Mac that has never been online.
enum FreshList: String, CaseIterable {
    case satellites = "satellites.json", orbits = "orbits.json", beacons = "navaids.tsv", famous = "famous.json"

    /// The number is the format. Lists that an older app couldn't read get a new one.
    var address: URL { URL(string: "https://rabbitsdr.com/data/1/\(rawValue)")! }
    /// Where the lists are kept that were loaded. Set once, before anything reads them.
    static var folder: URL?
    var saved: URL? { Self.folder?.appending(path: rawValue) }

    /// Whatever comes over the network may be wrong or cut off.
    func isSound(_ d: Data) -> Bool {
        guard d.count < 4_000_000 else { return false }
        return switch self {
        case .satellites: Satellite.list(d) != nil
        case .orbits: !Orbit.weatherSatellites(d).isEmpty
        case .famous: Famous.list(d) != nil
        case .beacons: AircraftBeacons(String(decoding: d, as: UTF8.self)).count > 8_000
        }
    }
    /// What was loaded, or else what the app came with.
    var data: Data? {
        if let saved, let d = try? Data(contentsOf: saved), isSound(d) { return d }
        return builtIn
    }
    var builtIn: Data? {
        let parts = rawValue.split(separator: ".").map(String.init)
        return [Bundle.main, Bundle(for: AircraftBeacons.self)].lazy.compactMap { $0.url(forResource: parts[0], withExtension: parts[1]) }.first.flatMap { try? Data(contentsOf: $0) }
    }
    /// A new version of the app may come with newer lists than the ones loaded before.
    static func forget(unlessFrom version: String) {
        guard let folder, let mark = Optional(folder.appending(path: "version")), (try? String(contentsOf: mark, encoding: .utf8)) != version else { return }
        for l in allCases where l != .orbits { l.saved.map { try? FileManager.default.removeItem(at: $0) } }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(version.utf8).write(to: mark)
    }
}
