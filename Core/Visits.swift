import Foundation

/// Decides where to record next. Finding a signal takes a moment, recording it a visit of its own, and there are far
/// more signals than visits. So strong signals that were never recorded come first: a station on the short waves may
/// be gone within the hour.
struct Visits {
    /// Signals one visit can record at the same time.
    static let atOnce = 12
    private var visited: [Double: Date] = [:]
    /// When a signal was last listened to, whether or not it left a recording.
    private var tried: [String: Date] = [:]

    private func isNew(_ s: Signal, _ now: Date) -> Bool { s.loop == nil && now.timeIntervalSince(tried[s.id] ?? .distantPast) > 1_800 }
    /// How much would be missed if this one went unrecorded.
    private static func appeal(_ s: Signal) -> Double {
        let kind: Double = [.other, .cb, .beacon].contains(s.category) ? 1 : s.mode == .wfm ? 8 : 4
        return s.snr > 20 ? kind : kind / 4
    }

    /// An FM station only until its name is known. One that sends none is tried again every six hours.
    func wants(_ s: Signal, now: Date = Date()) -> Bool {
        !s.isFMRadio || s.station == nil && now.timeIntervalSince(tried[s.id] ?? .distantPast) > 21_600
    }
    /// The part of the spectrum with the most to lose, if it is worth an extra visit.
    func urgent(_ busy: [Double: [Signal]], now: Date = Date()) -> Double? {
        let worth = busy.mapValues { $0.filter { isNew($0, now) }.map(Self.appeal).sorted(by: >).prefix(Self.atOnce).reduce(0, +) }
        return worth.filter { $0.value >= 4 }.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }
    /// The one that has waited longest.
    func patient(_ busy: [Double: [Signal]]) -> Double? {
        busy.keys.min { (visited[$0] ?? .distantPast, $0) < (visited[$1] ?? .distantPast, $1) }
    }
    /// What to record there: new signals, the strongest first, then those recorded longest ago.
    mutating func go(_ centre: Double, _ here: [Signal], now: Date = Date()) -> [Signal] {
        visited[centre] = now
        let new = here.filter { isNew($0, now) }.sorted { (Self.appeal($0), $0.snr) > (Self.appeal($1), $1.snr) }
        let old = here.filter { !isNew($0, now) }.sorted { ($0.loop?.recorded ?? tried[$0.id] ?? .distantPast) < ($1.loop?.recorded ?? tried[$1.id] ?? .distantPast) }
        let chosen = Array((new + old).prefix(Self.atOnce))
        for s in chosen { tried[s.id] = now }
        return chosen
    }
}
