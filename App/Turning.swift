import Foundation

/// What the receiver takes turns between, as the rows of the sidebar show it.
extension AppModel {
    enum TurnState { case on, off, cannot }

    /// Whether the receiver in use reaches any band of the place.
    func canHear(_ p: ChatterPlan.Place) -> Bool { BandPlan.bands.contains { ChatterPlan.place($0) == p && receiver.covers($0.range.lowerBound) } }

    /// On while any part of it is in the round. What the receiver can't reach doesn't count.
    func state(_ t: Turnable) -> TurnState {
        let jobs = t.jobs.filter(canHear), places = t.places.filter(canHear)
        if jobs.isEmpty, places.isEmpty { return .cannot }
        let voices = isOn(.voices) && !plan.onlyMarks
        // Staying with a job that was left out receives it all the same.
        let focus = focus
        return jobs.contains { isOn($0) || $0 == focus } || voices && places.contains(where: plan.places.contains) ? .on : .off
    }

    /// All of it at once. False when it is only voices and recording them hasn't been chosen, which the user has to do.
    @discardableResult func flip(_ t: Turnable) -> Bool {
        let on = state(t) == .on, jobs = t.jobs.filter(canHear)
        if !on, jobs.isEmpty, !t.places.isEmpty, !recordsConversations { return false }
        if on, let f = focus, jobs.contains(f) { takeTurns() }
        for j in jobs where isOn(j) == on { turn(j, on: !on) }
        var p = plan
        if on { p.places.subtract(t.places) } else { p.places.formUnion(t.places); if recordsConversations { p.isOn = true } }
        if p != plan { plan = p }
        return true
    }

    /// Switched to that, whatever it was before.
    func turn(_ t: Turnable, on: Bool) { if (state(t) == .on) != on { flip(t) } }

    /// The rows of the sidebar with a switch: what the receiver takes turns between while it scans.
    var turnables: [Turnable] { Subject.allCases.compactMap(\.turnable) + [.sweep] }
    /// How many of the rows this receiver reaches are on, of how many.
    var turnedOn: (on: Int, of: Int) {
        let states = turnables.map(state).filter { $0 != .cannot }
        return (states.count { $0 == .on }, states.count)
    }
    /// Every row at once. Rows of only voices stay off while recording them hasn't been chosen.
    func turnAll(on: Bool) {
        for t in turnables where state(t) != .cannot { turn(t, on: on) }
    }

    /// The row the receiver is at right now. Voices belong to the page of their place, a recording to the radio it comes from.
    var subjectNow: Subject? {
        guard running else { return nil }
        switch activity {
        case .patrolling(let hz), .following(let hz, _): return placeNear(hz).map(Subject.of)
        case .recording(let hz, _): return Distance.of(hz) == .horizon ? .worldRadio : .localRadio
        default:
            switch doing {
            case .sensors: return .sensors
            case .planes: return .aircraft
            case .ships: return .ships
            case .masts: return .masts
            case .messages: return .data
            case .beacons: return .beacons
            case .pictures: return .satellites
            default: return nil
            }
        }
    }

    /// What it hears is a window around `hz`, so the nearest band where people talk counts.
    private func placeNear(_ hz: Double) -> ChatterPlan.Place? {
        func distance(_ r: ClosedRange<Double>) -> Double { r.contains(hz) ? 0 : min(abs(r.lowerBound - hz), abs(r.upperBound - hz)) }
        let near = BandPlan.bands.filter { ChatterPlan.place($0) != nil && $0.range.upperBound > hz - Detector.usable && $0.range.lowerBound < hz + Detector.usable }
        return near.min { distance($0.range) < distance($1.range) }.flatMap(ChatterPlan.place)
    }
}
