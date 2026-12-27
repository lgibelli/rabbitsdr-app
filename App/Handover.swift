import Foundation
import Observation

/// Hands the receiver to a decoder that somebody runs beside the app, for as long as they want. Then it does nothing else.
@MainActor @Observable
final class Handover {
    enum State: Equatable { case off, calling, connected, lost(String) }
    private(set) var state = State.off
    /// What the decoder calls itself.
    private(set) var name: String?
    /// What it said last was wrong.
    private(set) var trouble: String?
    /// What it answered since it was switched on: packets and texts.
    private(set) var answers: (count: Int, last: Date?) = (0, nil)
    /// Whether any of them was a text, because those are on another page.
    private(set) var hasTexts = false

    private static let key = "outsideDecoder"
    var decoder = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(OutsideDecoder.self, from: $0) } ?? OutsideDecoder() {
        didSet { if decoder != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(decoder), forKey: Self.key); begin() } }
    }
    /// Always begins switched off, because nothing else is received meanwhile.
    var isOn = false {
        didSet { if isOn != oldValue { answers = (0, nil); hasTexts = false; begin() } }
    }
    /// Whatever an earlier connection still says doesn't count any more: it may be about another frequency.
    @ObservationIgnored private(set) var session = 0
    private func begin() { session += 1; state = isOn ? .calling : .off; name = nil; trouble = nil; changed() }

    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored var station: (MeshCore.Station) -> Void = { _ in }
    @ObservationIgnored var message: (Message) -> Void = { _ in }

    func received(_ e: OutsideDecoder.Event, session: Int, at now: Date = Date()) {
        guard isOn, session == self.session else { return }
        switch e {
        case .connected: state = .connected; trouble = nil
        case .lost(let p): state = .lost(p.errorDescription ?? ""); name = nil
        case .said(.hello(let n)): name = n
        case .said(.trouble(let t)): trouble = t
        case .said(.text(let t, let from, let snr)):
            answers = (answers.count + 1, now); hasTexts = true
            message(Message(time: now, hz: decoder.hz, kind: .outside, from: from, text: t, snr: snr))
        case .said(.packet(let b, let snr, let rssi)):
            answers = (answers.count + 1, now)
            guard var s = MeshCore.Packet(b)?.station else { return }
            (s.heard, s.snr, s.rssi) = (now, snr, rssi)
            station(s)
        }
    }
}
