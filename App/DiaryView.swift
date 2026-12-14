import SwiftUI

/// What is on the air, as it happens, in plain words.
struct DiaryView: View {
    @Environment(AppModel.self) private var model
    /// Only one at a time: when new lines push the others down, the pointer is suddenly over another one.
    @State private var over: UUID?

    var body: some View {
        let list = model.diaryShown
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    HStack(spacing: 6) { Text("What your antenna picks up, as it happens. Click a line to see more."); InfoButton(about: .diary) }.layoutPriority(1)
                    Spacer()
                    WhyNot()
                }
                Flow(spacing: 8) {
                    Chip(title: "Everything", symbol: "square.grid.2x2", on: model.diaryOnly.isEmpty, now: false) { model.diaryChosen = [] }
                        .help(model.diaryOnly.isEmpty ? "The receiver takes turns between everything. Click something else to receive only that." : "Click to receive everything again.")
                        .accessibilityValue(model.diaryOnly.isEmpty ? "On" : "Off")
                    ForEach(Diary.Topic.allCases) { TopicButton(topic: $0) }
                }
                Text("Click what you want to receive, one or several. The ring shows where the receiver is now.").font(.callout).foregroundStyle(.secondary)
            }
            .padding(16)
            Divider()
            if list.isEmpty {
                ContentUnavailableView(model.query.isEmpty ? "Nothing to tell yet" : "Nothing found", systemImage: "book.pages",
                                       description: Text(model.query.isEmpty ? model.running ? "The first lines appear within a minute or two." : "Start the receiver to see what is on the air." : "No line in the diary has “\(model.query)”."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(days(list), id: \.day) { d in
                        Section(title(d.day)) { ForEach(d.entries) { DiaryRow(entry: $0, over: $over).listRowInsets(.init(top: 0, leading: 8, bottom: 0, trailing: 8)) } }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .animation(.default, value: list.first?.id)
            }
        }
    }

    private func days(_ list: [Diary.Entry]) -> [(day: Date, entries: [Diary.Entry])] {
        Dictionary(grouping: list) { Calendar.current.startOfDay(for: $0.time) }.map { ($0.key, $0.value) }.sorted { $0.0 > $1.0 }
    }
    private func title(_ day: Date) -> String {
        Calendar.current.isDateInToday(day) ? "Today" : Calendar.current.isDateInYesterday(day) ? "Yesterday" : day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

/// Why nothing new comes at the moment. On its own, because it changes several times a second.
private struct WhyNot: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Group {
            if model.playing == .live { Text("It waits while you listen live.") }
            else if model.firstSweep != nil { Text("First it looks at everything once, which takes two or three minutes.") }
            else if model.running, model.paused { Text("Paused") }
            else if !model.running { Text("The receiver is off.") }
        }
        .foregroundStyle(.secondary)
    }
}

/// Chooses one kind of news. Those that are lit are included, as many as you like, and the receiver takes turns between them. With none
/// lit it goes everywhere. A ring shows where it is at the moment.
private struct TopicButton: View {
    @Environment(AppModel.self) private var model
    let topic: Diary.Topic

    var body: some View {
        let can = model.canHear(topic), on = model.diaryOnly.contains(topic), all = model.diaryOnly.isEmpty, now = can && (on || all) && model.running && model.diaryTurn == topic
        Chip(title: topic.rawValue, symbol: topic.symbol, on: on, now: now) { if on { model.diaryChosen.remove(topic) } else { model.diaryChosen.insert(topic) } }
            .disabled(!can).opacity(can ? 1 : 0.5)
            .help(!can ? "The Airspy HF+ stops at 260 MHz. This needs an RTL-SDR." : (now ? "The receiver is here right now. " : "") + (on ? "Included. Click to take it out." : all ? "Click to receive only this, then others to add them." : "Not included. Click to add it."))
            .accessibilityValue(!can ? "Needs an RTL-SDR" : (on ? "On" : "Off") + (now ? ", being received now" : ""))
    }
}

private struct Chip: View {
    let title: String, symbol: String, on: Bool, now: Bool, act: () -> Void
    var body: some View {
        Button(action: act) {
            Label(title, systemImage: symbol).font(.callout).padding(.horizontal, 10).frame(height: 26)
                .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: .capsule)
                .overlay { if now { Capsule().inset(by: -3).stroke(Color.accentColor, lineWidth: 2) } }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(.isToggle)
    }
}

private struct DiaryRow: View {
    @Environment(AppModel.self) private var model
    let entry: Diary.Entry
    @Binding var over: UUID?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button { model.open(entry) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(entry.time, format: .dateTime.hour().minute()).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 40, alignment: .trailing)
                    Image(systemName: entry.kind.symbol).foregroundStyle(entry.kind.color).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.text).fixedSize(horizontal: false, vertical: true)
                        if let d = entry.details { Text(d).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(d) }
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(megahertz(entry.hz)).monospacedDigit()
                        if let s = entry.snr, s != 0 { Text("\(Int(s)) dB").monospacedDigit().help("Strength above the noise") }
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).help(entry.kind.goal)
            if !model.isDemo, let l = entry.links.first { Link(l.name, destination: l.url).font(.callout).help("Opens \(l.url.host() ?? "") in your browser") }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(over == entry.id ? AnyShapeStyle(.primary.opacity(0.05)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .onHover { if $0 { over = entry.id } else if over == entry.id { over = nil } }
        .contextMenu {
            Button("Show") { model.open(entry) }
            if !model.isDemo { ForEach(entry.links, id: \.name) { l in Link(l.name, destination: l.url) } }
            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString([entry.time.formatted(date: .abbreviated, time: .shortened), entry.text, entry.details, megahertz(entry.hz)].compactMap { $0 }.joined(separator: ". "), forType: .string) }
            Button("Leave Out \(entry.topic.rawValue)") { model.leaveOut(entry.topic) }.disabled(!model.canLeaveOut(entry.topic))
        }
    }
}

extension Diary.Topic {
    var symbol: String {
        switch self {
        case .sensors: "thermometer.medium"
        case .planes: "airplane.departure"
        case .ships: "ferry"
        case .messages: "text.bubble"
        case .voices: "bubble.left.and.bubble.right"
        case .beacons: Category.beacon.symbol
        case .stations: Category.radio.symbol
        case .pictures: "cloud.sun.rain"
        }
    }
}

extension Diary.Kind {
    var symbol: String {
        switch self {
        case .thermometer: "thermometer.medium"
        case .tyre: "car.side"
        case .plane: "airplane"
        case .ship: "ferry"
        case .message: "text.bubble"
        case .morse: "ellipsis.message"
        case .voice: "bubble.left.and.bubble.right"
        case .beacon: Category.beacon.symbol
        case .station: Category.radio.symbol
        case .picture: "photo"
        }
    }
    var color: Color {
        switch self {
        case .plane: Category.aircraft.color
        case .message: Category.digital.color
        case .morse, .voice: Category.ham.color
        case .beacon: Category.beacon.color
        case .station: Category.radio.color
        case .picture: Category.satellite.color
        case .thermometer, .tyre, .ship: Category.other.color
        }
    }
    /// What a click does.
    var goal: String {
        switch self {
        case .thermometer, .tyre: "Show it on the Sensors page"
        case .plane, .ship: "Show it on the map"
        case .message: "Show it with the other messages"
        case .voice: "Play the recording"
        case .morse, .station: "Show the signal, and play its recording if there is one"
        case .beacon: "Show it on the map of beacons"
        case .picture: "Show the pictures"
        }
    }
}
