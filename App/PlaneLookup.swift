import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

/// Looks planes up on the internet: only the plane that somebody opens, and only when that is switched on in Settings.
/// What the services answer, also that they don't know a plane, is kept in memory for an hour and asked again after.
@MainActor @Observable
final class PlaneLookup {
    enum State: Equatable { case looking, found(PlaneFacts), unknown, failed }
    private(set) var states: [String: State] = [:]
    @ObservationIgnored private var asked: [String: Date] = [:]
    static let keep: TimeInterval = 3_600

    /// Without a cache on disk: the services ask that their answers and photos aren't stored.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral.discreet(["Accept": "application/json"])
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    /// A plane flies under another call sign on its next flight, with another route.
    static func key(_ c: Craft) -> String { c.id.uppercased() + "/" + call(c) }
    private static func call(_ c: Craft) -> String { (c.name ?? "").uppercased().filter { $0.isLetter || $0.isNumber } }

    func state(of c: Craft) -> State? { states[Self.key(c)] }

    func lookUp(_ c: Craft) {
        let k = Self.key(c), now = Date()
        for (old, t) in asked where now.timeIntervalSince(t) > Self.keep { asked[old] = nil; states[old] = nil }
        guard c.kind == .plane, asked[k] == nil, c.id.range(of: "^[0-9A-Fa-f]{6}$", options: .regularExpression) != nil else { return }
        asked[k] = now
        states[k] = .looking
        let hex = c.id.uppercased(), call = Self.call(c)
        Task {
            let (s, isWhole) = await Self.facts(hex: hex, call: call.isEmpty ? nil : call)
            states[k] = s
            // Without an answer from each of them, try again in five minutes rather than in an hour.
            if !isWhole { asked[k] = Date(timeIntervalSinceNow: 300 - Self.keep) }
        }
    }

    private nonisolated static func facts(hex: String, call: String?) async -> (State, isWhole: Bool) {
        async let main = adsbdb(hex: hex, call: call)
        async let pictures = get("https://api.planespotters.net/pub/photos/hex/\(hex)")
        var f = PlaneFacts(), isWhole = true
        if let (data, status) = await main { if status == 200, let a = data.flatMap(PlaneFacts.adsbdb) { f.fill(from: a) } } else { isWhole = false }
        if f.registration == nil || f.type == nil {
            if let (data, status) = await get("https://api.adsb.lol/v2/hex/\(hex)") {
                if status == 200, let l = data.flatMap({ PlaneFacts.adsbLol($0, hex: hex) }) { f.fill(from: l) }
            } else { isWhole = false }
        }
        if let (data, status) = await pictures {
            if status == 200 { f.photo = data.flatMap { PlaneFacts.planespotters($0, registration: f.registration) } }
        } else { isWhole = false }
        // Nobody can say that a plane isn't known while one of them hasn't answered.
        return (!f.isEmpty ? .found(f) : isWhole ? .unknown : .failed, isWhole)
    }

    /// adsbdb answers about the plane and its call sign at once. A plane it doesn't know may still fly a known route.
    private nonisolated static func adsbdb(hex: String, call: String?) async -> (Data?, Int)? {
        let both = await get("https://api.adsbdb.com/v0/aircraft/\(hex)" + (call.map { "?callsign=\($0)" } ?? ""))
        guard let call, both?.1 == 404 else { return both }
        return await get("https://api.adsbdb.com/v0/callsign/\(call)")
    }

    /// The answer and its status, or nil when there was none, as from a service that is overloaded or turns us away.
    private nonisolated static func get(_ address: String) async -> (Data?, Int)? {
        guard let url = URL(string: address), let (data, answer) = try? await session.data(from: url), let h = answer as? HTTPURLResponse, PlaneFacts.isAnswer(h.statusCode) else { return nil }
        return (data.count < 1_000_000 ? data : nil, h.statusCode)
    }
}
