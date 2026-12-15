import SwiftUI

/// What is on the air as it happens. What the receiver does opens from the status at the top of the window.
struct NowPage: View {
    var body: some View { DiaryView().frame(maxWidth: .infinity) }
}

/// The receiver's plan: what it does right now, what it takes turns between, and where to stop it.
struct PlanView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                now
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) { Text(model.stay == nil ? "It takes turns between" : "When it takes turns").font(.headline); InfoButton(about: .plan) }
                    ForEach(Job.allCases) { JobRow(job: $0) }
                }
                Text("A receiver hears less than a hundredth of the air at once. The fewer jobs it has, the less it misses of the others. While you listen live, everything else waits.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.quaternary.opacity(0.25))
    }

    private var now: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("The receiver’s plan").font(.title3.weight(.semibold))
                Spacer()
                Picker("Receiver", selection: $model.preferredReceiver) {
                    Text("Any receiver").tag(Receiver?.none)
                    ForEach(Receiver.allCases) { Text($0.rawValue).tag(Receiver?.some($0)) }
                }
                .labelsHidden().fixedSize().help("Which receiver to use when both are plugged in")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(model.status).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                if let t = hint { Text(t).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                if !model.turns.isEmpty { TurnBar() }
                HStack {
                    if model.running { Button(model.paused ? "Resume" : "Pause") { model.togglePause() }.help("The receiver keeps its place and receives nothing") }
                    Button(model.running ? "Stop Receiver" : "Start Receiver") { model.toggleReceiver() }
                    if model.stay != nil { Spacer(); Button("Take Turns") { model.takeTurns() }.buttonStyle(.borderedProminent) }
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.background, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).stroke(.quaternary) }
        }
    }
    private var hint: String? {
        if !model.running { return nil }
        if model.playing == .live { return "It goes on when you stop listening." }
        if let j = model.focus { return "It stays with \(j.noun) until you press Take Turns." }
        if model.firstSweep != nil { return "First it looks at everything once, which takes two or three minutes." }
        return model.doing?.about
    }
}

/// How the last ten minutes were shared between the jobs.
private struct TurnBar: View {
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
                HStack { Text(whole > 570 ? "ten minutes ago" : "\(length(whole)) ago"); Spacer(); Text("now") }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement().accessibilityLabel("How the last minutes were shared").accessibilityValue(shares)
    }
    private var shares: String {
        let all = model.turns.turns(until: Date()), sums = Dictionary(grouping: all.filter { $0.job != nil }, by: { $0.job! }).mapValues { $0.reduce(0) { $0 + $1.seconds } }
        return sums.sorted { $0.value > $1.value }.map { "\($0.key.rawValue) \(length($0.value))" }.joined(separator: ", ")
    }
}

private struct JobRow: View {
    @Environment(AppModel.self) private var model
    let job: Job

    var body: some View {
        let can = model.canHear(job), on = can && model.isOn(job), now = model.doing == job
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: job.symbol).foregroundStyle(on ? job.color : .secondary).frame(width: 22).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(job.rawValue).fontWeight(.medium)
                    if now { Text("now").font(.caption.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 1).background(.green.opacity(0.25), in: .capsule) }
                }
                Text(text(can, on)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if on, model.running, job == .voices || job.canStay {
                    HStack(spacing: 8) {
                        if job == .voices { PlacesMenu().fixedSize() }
                        if model.stay == job { Text("It stays here").font(.callout).foregroundStyle(.secondary) } else if job.canStay { Button("Stay Here") { model.stay(with: job) }.help("The receiver does nothing else until you press Take Turns") }
                    }
                    .controlSize(.small)
                }
            }
            Spacer(minLength: 4)
            Toggle(job.rawValue, isOn: Binding(get: { on }, set: { model.turn(job, on: $0) })).toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(!can)
        }
    }
    private func text(_ can: Bool, _ on: Bool) -> String {
        if !can { return "The Airspy HF+ stops at 260 MHz. This needs an RTL-SDR." }
        if !on { return job == .voices ? "Conversations aren’t recorded." : "Left out, so the others have their turn more often." }
        if job == .voices, model.plan.onlyMarks { return "Records when somebody talks, only at your bookmarks" }
        if job == .pictures {
            let pass = model.nextPass.map { $0.rises <= Date() ? "A satellite is passing until \(moment($0.sets))." : "The next satellite passes at \($0.begins)." }
            let map = model.watchesMaps ? WeatherMaps.next(after: Date()).map { "The next weather map comes at \(moment($0))." } : nil
            let all = [pass, map].compactMap(\.self)
            if !all.isEmpty { return all.joined(separator: " ") + " Meanwhile nothing else is received." }
        }
        return job.about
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
                    if focus == job { if model.hunt == nil { Button("Take Turns Instead") { model.takeTurns() }.help("The receiver does its other jobs too. This page keeps what it has and goes on from there.") } } else {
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
        }
    }
    /// For the middle of a sentence.
    var noun: String { self == .stations ? "radio stations and other recordings" : self == .pictures ? "satellites" : rawValue.lowercased() }
    /// What it's for, in one sentence.
    var about: String {
        switch self {
        case .sweep: "A look at everything, a fifth of a second at each place"
        case .voices: "Records when somebody talks"
        case .messages: "FT8, WSPR, PSK31, RTTY, packet radio, teletype. Stations on FT8 take turns of 15 seconds."
        case .beacons: "Their names, the clocks, and the 18 world beacons every 40 minutes"
        case .stations: "The names of FM stations, and 12 seconds of the others to play"
        case .pictures: "Weather satellites, when they pass" + (WeatherMaps.timetable == nil ? "" : ", and a weather map four times a day")
        case .sensors: "Thermometers, tyres and remotes at 433.92, 868.3 and 315 MHz, a minute at a time"
        case .planes: "At 1090 MHz, twelve seconds at a time"
        case .ships: "At 162 MHz, twenty seconds at a time"
        }
    }
}
