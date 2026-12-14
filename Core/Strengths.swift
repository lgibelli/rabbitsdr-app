import Foundation

/// How strong a signal has to be for the list, separately for each subject: 15 dB is plenty for FT8 and little for a voice.
struct Strengths: Equatable {
    /// The weakest signals ever found have about 6 dB, so this shows all of them.
    static let any = 5, most = 40
    private(set) var saved: [String: Int]
    /// Versions before this had a page for each category.
    private static let before: [String: [Subject]] = ["radio": [.localRadio, .worldRadio], "ham": [.people], "digital": [.data], "image": [.images], "satellite": [.satellites], "beacon": [.beacons], "other": [.ships, .cb, .unknown]]
    init(_ old: [String: Int] = [:]) {
        saved = old.filter { Self.before[$0.key] == nil }
        for (name, subjects) in Self.before { if let v = old[name] { for s in subjects where saved[s.rawValue] == nil { saved[s.rawValue] = v } } }
    }

    /// Nil stands for the page with everything.
    subscript(_ s: Subject?) -> Int {
        get { min(Self.most, max(Self.any, saved[s?.rawValue ?? "everything"] ?? Self.any)) }
        set { saved[s?.rawValue ?? "everything"] = newValue > Self.any ? newValue : nil }
    }

    /// What the app has read from a signal is worth more than its strength.
    func shows(_ s: Signal, on page: Subject?) -> Bool { self[page] == Self.any || s.text != nil || s.station != nil || s.snr >= Float(self[page]) }
}
