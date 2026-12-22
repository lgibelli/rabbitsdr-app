import SwiftUI

/// What is on the air as it happens. What the receiver takes turns between is lit in the sidebar.
struct NowPage: View {
    var body: some View { DiaryView().frame(maxWidth: .infinity) }
}

/// How the last ten minutes were shared between the jobs.
struct TurnBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { time in
            let turns = model.turns.turns(until: time.date), began = turns.first?.from ?? time.date, whole = max(1, time.date.timeIntervalSince(began))
            VStack(spacing: 3) {
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(Array(turns.enumerated()), id: \.offset) { _, t in
                            Rectangle().fill(t.job?.color ?? Color.secondary.opacity(0.25)).frame(width: geo.size.width * t.seconds / whole)
                                .help("\(t.job?.rawValue ?? (model.running ? "Listening live, or paused" : "Off")), \(length(t.seconds)), from \(t.from.formatted(.dateTime.hour().minute()))")
                        }
                    }
                }
                .frame(height: 8).clipShape(.capsule)
                HStack(spacing: 0) { Text(whole > 570 ? "ten minutes ago" : "\(length(whole)) ago"); Spacer(minLength: 4); Text("now") }.lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement().accessibilityLabel("How the last minutes were shared").accessibilityValue(shares)
    }
    private var shares: String {
        let all = model.turns.turns(until: Date()), sums = Dictionary(grouping: all.filter { $0.job != nil }, by: { $0.job! }).mapValues { $0.reduce(0) { $0 + $1.seconds } }
        return sums.sorted { $0.value > $1.value }.map { "\($0.key.rawValue) \(length($0.value))" }.joined(separator: ", ")
    }
}

/// On the pages of things that have the receiver for themselves: whether it's there, and how to change that.
struct ReceiverBar: View {
    @Environment(AppModel.self) private var model
    let job: Job

    var body: some View {
        if model.running, model.canHear(job) {
            let focus = model.focus
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Circle().fill(focus == job ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary.opacity(0.6))).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(text(focus)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    // Recording conversations is the user's choice, so it's asked for in those words.
                    if job == .voices, !model.recordsConversations {
                        Button("Record Conversations") { model.chooseRecording(true) }.help("The receiver records whoever talks, and writes down what is said, all on this Mac. You can switch it off in Settings.")
                    } else if focus == job { if model.hunt == nil { Button("Take Turns Instead") { model.takeTurns() }.help("The receiver does its other jobs too. This page keeps what it has and goes on from there.") } } else {
                        if focus == nil, !model.isOn(job) { Button("Take Turns With \(job.rawValue)") { model.turn(job, on: true) } }
                        Button("Stay Here") { model.stay(with: job) }.help("Receive nothing else while this page is open")
                    }
                }
                if focus == job, job != .messages, !model.hasSensorReceiver { MissedPass() }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(focus == job ? AnyShapeStyle(.green.opacity(0.14)) : AnyShapeStyle(.quaternary.opacity(0.4)))
            Divider()
        }
    }
    private func text(_ focus: Job?) -> String {
        if model.playing == .live { return "The receiver waits while you listen live." }
        let second = model.hasSensorReceiver && [.sensors, .planes, .ships].contains(job)
        if focus == job {
            if second { return "Your RTL-SDR stays with \(job.noun). The Airspy does the rest." }
            return "The receiver stays with \(job.noun)" + (model.stay == nil ? " while this page is open" : "") + ". Meanwhile nothing else is received" + (job == .messages ? ", apart from weather satellites." : ".")
        }
        if let focus { return "The receiver stays with \(focus.noun), as you asked." }
        if job == .voices, !model.recordsConversations { return "You chose not to record conversations, so the receiver doesn’t listen for them." }
        if !model.isOn(job) { return "\(job.rawValue) are left out, so nothing new arrives here." }
        if second, job != .ships { return "Your RTL-SDR takes turns between sensors and planes. The Airspy does the rest." }
        return model.doing == job ? "The receiver is here right now, and goes on in a moment." : "The receiver comes here in turn, every few minutes."
    }
}

extension View {
    /// For pages whose subject can have the receiver for itself.
    func visits(_ job: Job) -> some View { modifier(HasReceiver(job: job)) }
}
private struct HasReceiver: ViewModifier {
    @Environment(AppModel.self) private var model
    let job: Job
    func body(content: Content) -> some View { content.onAppear { model.visit(job) }.onDisappear { model.leave(job) } }
}

extension Job {
    var symbol: String {
        switch self {
        case .sweep: "dot.radiowaves.left.and.right"
        case .voices: "bubble.left.and.bubble.right"
        case .messages: "text.bubble"
        case .beacons: Category.beacon.symbol
        case .stations: Category.radio.symbol
        case .pictures: "cloud.sun.rain"
        case .sensors: "thermometer.medium"
        case .planes: "airplane"
        case .ships: "ferry"
        case .masts: "cellularbars"
        }
    }
    var color: Color {
        switch self {
        case .sweep: Category.other.color
        case .voices: Category.ham.color
        case .messages: Category.digital.color
        case .beacons: Category.beacon.color
        case .stations: Category.radio.color
        case .pictures: Category.satellite.color
        case .sensors: pair(0x9A6A3C, 0xC48F5C)
        case .planes: Category.aircraft.color
        case .ships: pair(0x1795BD, 0x34AFD6)
        case .masts: pair(0x6E5BBF, 0x9583E0)
        }
    }
    /// For the middle of a sentence.
    var noun: String { self == .stations ? "radio stations and other recordings" : self == .pictures ? "satellites" : rawValue.lowercased() }
    /// What it's for, in one sentence.
    var about: String {
        switch self {
        case .sweep: "A look at everything, a fifth of a second at each place"
        case .voices: "Records when somebody talks"
        case .messages: "FT8, JS8, WSPR, PSK31, RTTY, Olivia, MFSK, THOR, DominoEX, FSQ, MT63, Throb, packet radio, teletype. Stations on FT8 and JS8 take turns of 15 seconds."
        case .beacons: "Their names, the clocks, and the 18 world beacons every 40 minutes"
        case .stations: "The names of FM stations, and 12 seconds of the others to play"
        case .pictures: "Weather satellites, when they pass" + (WeatherMaps.timetable == nil ? "" : ", and a weather map four times a day")
        case .sensors: "Thermometers, tyres and remotes at 433.92, 868.3 and 315 MHz, a minute at a time"
        case .planes: "At 1090 MHz, twelve seconds at a time"
        case .ships: "At 162 MHz, twenty seconds at a time"
        case .masts: "What they send between 700 and 1500 MHz, about 40 seconds once an hour"
        }
    }
}
