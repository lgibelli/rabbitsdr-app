import SwiftUI

/// What is on the air, as it happens, in plain words.
struct DiaryView: View {
    @Environment(AppModel.self) private var model
    /// Only one at a time: when new lines push the others down, the pointer is suddenly over another one.
    @State private var over: UUID?

    var body: some View {
        let list = model.diaryShown
        VStack(spacing: 0) {
            PageHeader("Now", "What your antenna picks up, as it happens. Click a line to see more.", about: .plan)
            Divider()
            if list.isEmpty {
                ContentUnavailableView(model.query.isEmpty ? "Nothing to tell yet" : "Nothing found", systemImage: "book.pages",
                                       description: Text(model.query.isEmpty ? model.running ? "The first lines appear within a minute or two." : "Start the receiver to see what is on the air." : "No line here has “\(model.query)”."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(days(list), id: \.day) { d in
                        Section(dayTitle(d.day)) { ForEach(d.entries) { DiaryRow(entry: $0, over: $over).listRowInsets(.init(top: 0, leading: 8, bottom: 0, trailing: 8)) } }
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
                        Text(entry.text(from: model.origin(of: entry))).fixedSize(horizontal: false, vertical: true)
                        if let d = entry.details(from: model.origin(of: entry)) { Text(d).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(d) }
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
            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString([entry.time.formatted(date: .abbreviated, time: .shortened), entry.text(from: model.origin(of: entry)), entry.details(from: model.origin(of: entry)), megahertz(entry.hz)].compactMap { $0 }.joined(separator: ". "), forType: .string) }
            Button("Leave Out \(entry.job.rawValue)") { model.turn(entry.job, on: false) }
        }
    }
}

extension Diary.Kind {
    var symbol: String {
        switch self {
        case .thermometer: "thermometer.medium"
        case .tyre: "car.side"
        case .remote: "key.radiowaves.forward"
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
        case .ship: Job.ships.color
        case .thermometer, .tyre, .remote: Job.sensors.color
        case .message: Category.digital.color
        case .morse, .voice: Category.ham.color
        case .beacon: Category.beacon.color
        case .station: Category.radio.color
        case .picture: Category.image.color
        }
    }
    /// What a click does.
    var goal: String {
        switch self {
        case .thermometer, .tyre, .remote: "Show it with the other sensors"
        case .plane, .ship: "Show it on the map"
        case .message: "Show it with the other messages"
        case .voice: "Play the recording"
        case .morse, .station: "Show the signal, and play its recording if there is one"
        case .beacon: "Show it on the map of beacons"
        case .picture: "Show the pictures"
        }
    }
}
