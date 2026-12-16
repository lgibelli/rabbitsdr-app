import Foundation

/// What somebody set by hand while listening to one frequency. Nil means: as in the general settings.
struct Habit: Codable, Equatable {
    var hz: Double
    var mode: Mode
    var filter: VoiceFilter.Use?
    var strength: VoiceFilter.Strength?
    var volume: Float?
}

/// Remembers those, apart from the signals, which are forgotten when they don't come back.
struct Habits: Codable, Equatable {
    private(set) var all: [Habit] = []

    /// A frequency is never measured quite the same twice.
    static func tolerance(_ m: Mode) -> Double {
        switch m {
        case .wfm: 30_000
        case .am, .nfm: 2_000
        case .usb, .lsb: 500
        case .cw, .lrpt, .none: 150
        case .dab: 1_000         // a block is always at the middle of its channel
        }
    }
    private func index(_ hz: Double, _ mode: Mode) -> Int? {
        all.indices.filter { all[$0].mode == mode && abs(all[$0].hz - hz) <= Self.tolerance(mode) }.min { abs(all[$0].hz - hz) < abs(all[$1].hz - hz) }
    }
    func at(_ hz: Double, _ mode: Mode) -> Habit? { index(hz, mode).map { all[$0] } }
    mutating func change(_ hz: Double, _ mode: Mode, _ how: (inout Habit) -> Void) {
        if let i = index(hz, mode) { how(&all[i]) } else { var new = Habit(hz: hz, mode: mode); how(&new); all.append(new) }
    }
    mutating func forget(_ hz: Double, _ mode: Mode) { if let i = index(hz, mode) { all.remove(at: i) } }
}
