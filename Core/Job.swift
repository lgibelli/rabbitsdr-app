import Foundation

/// What one receiver takes turns between. The names are saved, so they stay as they are.
enum Job: String, CaseIterable, Identifiable {
    case sweep = "New signals", voices = "Voices", messages = "Messages", beacons = "Beacons and clocks", stations = "Radio stations", pictures = "Satellites and pictures", sensors = "Sensors", planes = "Planes", ships = "Ships", masts = "Phone masts"
    var id: String { rawValue }

    /// How long the receiver stays with sensors, planes and ships at a time, in seconds. Thermometers send about once a
    /// minute, planes twice a second, and ships every few seconds.
    static let sensorTurn = 60.0, skyTurn = 12.0, seaTurn = 20.0

    /// With one receiver they take time from people talking, more than a minute and a half a round, so they have every other
    /// round, and in the round between it goes to voices. When nothing else waits, they have all of them.
    static let everyOtherRound: Set<Job> = [.sensors, .planes, .ships]
    static func comes(_ j: Job, inRound n: Int, among jobs: Set<Job>) -> Bool {
        !everyOtherRound.contains(j) || n % 2 == 0 || jobs.isSubset(of: everyOtherRound.union([.pictures]))
    }

    /// The receiver can stay with one of them. Satellites come when they come.
    var canStay: Bool { self != .pictures && self != .sweep }

    static func of(_ a: Scanner.Activity) -> Job? {
        switch a {
        case .turn(let j): j
        case .decoding(_, Scanner.dabNames): .stations
        case .decoding(_, let what): ["FT8", "FT8 and JS8", "WSPR", "APRS", "ACARS", "what somebody types", "safety messages for ships", "the weather service’s teletype"].contains(what) ? .messages : what.contains("satellite") || what == "a weather map" ? .pictures : .beacons
        case .patrolling, .following: .voices
        case .sweeping: .sweep
        case .recording: .stations
        case .sensors: .sensors
        case .crafts(let t): t == .planes ? .planes : .ships
        case .listening, .paused, .idle, .stopped: nil
        }
    }
}

/// How the receiver shared its time between the jobs lately.
struct TurnLog: Equatable {
    static let span = 600.0
    struct Turn: Equatable {
        var job: Job?
        var from: Date, to: Date
        var seconds: Double { to.timeIntervalSince(from) }
    }
    private struct Start: Equatable { var job: Job?, at: Date }
    private var starts: [Start] = []

    var job: Job? { starts.last?.job }
    /// When the job now going on began.
    var since: Date? { starts.last?.at }
    var isEmpty: Bool { starts.isEmpty }

    /// Nil while it does none of them, because somebody listens live or it's off.
    mutating func note(_ job: Job?, at now: Date) {
        if let l = starts.last, l.job == job { return }
        if starts.isEmpty, job == nil { return }
        starts.append(Start(job: job, at: now))
        // The one that was going on when the span began still counts.
        if let first = starts.firstIndex(where: { $0.at > now.addingTimeInterval(-Self.span) }), first > 1 { starts.removeFirst(first - 1) }
    }
    /// One after another, oldest first. Nothing is told about the time before the first one.
    func turns(until now: Date) -> [Turn] {
        let begin = now.addingTimeInterval(-Self.span)
        return starts.indices.compactMap { i in
            let from = max(begin, starts[i].at), to = i + 1 < starts.count ? starts[i + 1].at : now
            return to > from ? Turn(job: starts[i].job, from: from, to: to) : nil
        }
    }
}
