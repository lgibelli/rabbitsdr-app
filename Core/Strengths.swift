import Foundation

/// How strong a signal has to be for the list, separately for each kind: 15 dB is plenty for FT8 and little for a voice.
struct Strengths: Equatable {
    /// The weakest signals ever found have about 6 dB, so this shows all of them.
    static let any = 5, most = 40
    private(set) var saved: [String: Int]
    init(_ saved: [String: Int] = [:]) { self.saved = saved }

    /// Nil stands for the page with everything.
    subscript(_ c: Category?) -> Int {
        get { min(Self.most, max(Self.any, saved[c?.rawValue ?? "everything"] ?? Self.any)) }
        set { saved[c?.rawValue ?? "everything"] = newValue > Self.any ? newValue : nil }
    }

    /// What the app has read from a signal is worth more than its strength.
    func shows(_ s: Signal, on c: Category?) -> Bool { self[c] == Self.any || s.text != nil || s.station != nil || s.snr >= Float(self[c]) }
}
