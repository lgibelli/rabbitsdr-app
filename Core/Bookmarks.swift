import Foundation

/// A frequency somebody likes. It stays in the list also while nothing is received there.
struct Bookmark: Codable, Equatable, Identifiable {
    var id: String { "bookmark-\(Int(hz.rounded()))-\(mode.rawValue)" }
    var hz: Double
    var mode: Mode
    var category: Category
    var band: String
    /// What the app called it at the time, such as the name of the station.
    var title: String
    /// What the user calls it.
    var name: String?
    var added = Date()

    /// Stands in for the signal while there is none.
    var placeholder: Signal { Signal(id: id, hz: hz, mode: mode, name: title, band: band, category: category, snr: 0, firstSeen: .distantPast, lastSeen: .distantPast) }
}

struct Bookmarks: Codable, Equatable {
    private(set) var all: [Bookmark] = []

    /// A frequency is never measured quite the same twice, so it's enough to be as near as for the habits.
    private func index(_ hz: Double, _ mode: Mode) -> Int? {
        all.indices.filter { all[$0].mode == mode && abs(all[$0].hz - hz) <= Habits.tolerance(mode) }.min { abs(all[$0].hz - hz) < abs(all[$1].hz - hz) }
    }
    func at(_ s: Signal) -> Bookmark? { all.isEmpty ? nil : index(s.hz, s.mode).map { all[$0] } }
    func name(_ hz: Double, _ mode: Mode) -> String? { all.isEmpty ? nil : index(hz, mode).flatMap { all[$0].name } }
    mutating func add(_ s: Signal) {
        guard at(s) == nil else { return }
        all.append(Bookmark(hz: s.hz, mode: s.mode, category: s.category, band: s.band, title: s.station ?? s.title))
    }
    mutating func remove(_ s: Signal) { if let i = index(s.hz, s.mode) { all.remove(at: i) } }
    mutating func rename(_ s: Signal, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = index(s.hz, s.mode) { all[i].name = name.isEmpty ? nil : name }
    }

    /// Those without a signal in the list.
    func missing(from signals: [Signal]) -> [Signal] {
        guard !all.isEmpty else { return [] }
        let there = Set(signals.compactMap { at($0)?.id })
        return all.filter { !there.contains($0.id) }.map(\.placeholder)
    }
}

extension Signal {
    /// Stands for a bookmark where nothing has been received lately.
    var isAway: Bool { lastSeen == .distantPast }
}
