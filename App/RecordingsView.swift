import SwiftUI

/// Recordings, newest first: conversations, everything, or only what was saved.
struct RecordingsView: View {
    @Environment(AppModel.self) private var model
    let page: AppModel.Page

    var body: some View {
        let (list, waiting) = model.listed(page), marked = page == .library ? model.bookmarked : [], skipped = page == .chatter ? model.skipped : [], showsSkipped = model.showsSkipped && !skipped.isEmpty, usage = page == .chatter && model.showsUsage ? model.usage : nil
        VStack(spacing: 0) {
            header(list, waiting, marked.count, skipped, usage).padding(16)
            if page == .chatter, usage == nil { SpeechModelOffer() }
            Divider()
            if let usage {
                if usage.isEmpty { noUsage.frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                    let most = usage.map { model.usageOrder == .seconds ? $0.seconds : Double($0.times) }.max()!
                    List { ForEach(usage) { UsageRow(usage: $0, share: (model.usageOrder == .seconds ? $0.seconds : Double($0.times)) / max(most, 1)).listRowInsets(Self.insets) } }
                        .listStyle(.plain).scrollContentBackground(.hidden)
                }
            } else if list.isEmpty, marked.isEmpty, !showsSkipped { empty.frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                List {
                    if !marked.isEmpty {
                        Section("Bookmarked frequencies") { ForEach(marked) { SignalRow(signal: $0).listRowInsets(Self.insets) } }
                        if !list.isEmpty { Section("Saved recordings") { rows(list) } }
                    } else if showsSkipped {
                        Section("Skipped frequencies") { ForEach(skipped) { SkippedRow(skipped: $0).listRowInsets(Self.insets) } }
                        if !list.isEmpty { Section("Recordings") { rows(list) } }
                    } else { rows(list) }
                }
                .listStyle(.plain).scrollContentBackground(.hidden).id(model.asked)
            }
        }
    }

    private static let insets = EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
    private func rows(_ list: [Recording]) -> some View { ForEach(list) { RecordingRow(recording: $0, inLibrary: page == .library).listRowInsets(Self.insets) } }

    private func header(_ list: [Recording], _ waiting: Int, _ marked: Int, _ skipped: [AppModel.Skipped], _ usage: [AppModel.Usage]?) -> some View {
        @Bindable var model = model
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(usage == nil ? explanation : "Where people talk, and how much, as far as the receiver was there.")
                if let usage {
                    let n = usage.reduce(0) { $0 + $1.times }
                    Text(usage.isEmpty ? "Nothing counted yet" : "\(n) \(n == 1 ? "transmission" : "transmissions") on \(usage.count) \(usage.count == 1 ? "frequency" : "frequencies"), \(length(usage.reduce(0) { $0 + $1.seconds })) in all, since \(clock(usage.map(\.since).min()!))").foregroundStyle(.secondary).monospacedDigit()
                        .help("Beacons, clocks, sensors, broadcasters and everything else that never stops are left out, and so are digital messages.")
                } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if marked > 0 { Text(marked == 1 ? "1 bookmark" : "\(marked) bookmarks").foregroundStyle(.secondary) }
                    if !list.isEmpty {
                        let new = list.count { !$0.heard }
                        Text("\(list.count) \(list.count == 1 ? "recording" : "recordings"), \(new == 0 ? "all heard" : "\(new) not heard yet")").foregroundStyle(.secondary).padding(.leading, marked > 0 ? 12 : 0)
                    }
                    if waiting > 0 { Waiting(new: waiting) }
                    if !skipped.isEmpty {
                        let n = skipped.count { $0.why != .wanted }
                        Text(n == 0 ? "No frequency skipped" : n == 1 ? "1 frequency skipped" : "\(n) frequencies skipped").foregroundStyle(.secondary).padding(.leading, list.isEmpty ? 0 : 12)
                            .help("Frequencies you blocked, and those that never pause, such as recorded airport information. When one of those falls silent more often than not, it’s recorded again by itself.")
                        Button(model.showsSkipped ? "Hide" : "Show") { model.showsSkipped.toggle() }.buttonStyle(.link)
                    }
                }
                }
            }
            Spacer()
            if page == .chatter {
                Picker("Show", selection: $model.showsUsage) { Text("Recordings").tag(false); Text("Frequencies").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                if usage != nil { Picker("Sort by", selection: $model.usageOrder) { ForEach(AppModel.Usage.Order.allCases, id: \.self) { Text($0.rawValue) } }.fixedSize() }
                else { PlacesMenu().fixedSize() }
            }
            if page == .library { Button("Show in Finder") { model.showLibrary() } }
            // Like new mail: start with the oldest not heard yet and go on from there.
            let list = model.all(page), new = list.last { $0.kind != .picture && !$0.heard }
            if usage == nil { Button(new == nil ? "Play All" : "Play New", systemImage: "play.fill") { if let first = new ?? list.last(where: { $0.kind != .picture }) { model.play(first) } }
                .disabled(!list.contains { $0.kind != .picture }).help("Play one after another, oldest first") }
        }
    }

    private var explanation: String {
        let days = model.keepDays == 1 ? "a day" : "\(model.keepDays) days"
        switch page {
        case .chatter: return model.plan.isOn ? "Records whenever somebody talks and the receiver isn’t busy with you. Deleted after \(days) unless you save them." : "Recording conversations is switched off."
        case .library: return "What you want to keep: frequencies you bookmarked, and recordings you saved."
        default: return "Everything recorded. Deleted after \(days) unless you save it."
        }
    }

    @ViewBuilder private var noUsage: some View {
        if !model.query.isEmpty { ContentUnavailableView.search(text: model.query) } else {
            ContentUnavailableView("Nothing counted yet", systemImage: "chart.bar.xaxis", description: Text("Each time somebody talks, the app counts the transmission and how long it took."))
        }
    }
    @ViewBuilder private var empty: some View {
        if !model.query.isEmpty { ContentUnavailableView.search(text: model.query) } else {
            switch page {
            case .library: ContentUnavailableView("Nothing saved yet", systemImage: "books.vertical", description: Text("Press the books next to a recording to keep it for good, or the bookmark next to a signal to find its frequency again."))
            case .chatter where !model.plan.isOn:
                ContentUnavailableView { Label("Not recording conversations", systemImage: "bubble.left.and.bubble.right") } actions: { Button("Start Recording Them") { model.plan.isOn = true } }
            default: ContentUnavailableView("Nothing yet", systemImage: "bubble.left.and.bubble.right", description: Text(model.firstSweep == nil ? "Voices come and go. Leave the app running and look again later." : "Recording starts after the first look around."))
            }
        }
    }
}

func length(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return s < 60 ? "\(s) s" : s < 3_600 ? "\(s / 60):\(String(format: "%02d", s % 60)) min" : "\(s / 3_600) h \(s % 3_600 / 60) min"
}

struct PlacesMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Menu("Where to Listen") {
            Toggle("Record Conversations", isOn: $model.plan.isOn)
            Divider()
            ForEach(ChatterPlan.Place.allCases) { p in
                Toggle(p.rawValue, isOn: Binding(get: { model.plan.places.contains(p) }, set: { if $0 { model.plan.places.insert(p) } else { model.plan.places.remove(p) } })).disabled(!model.plan.isOn)
            }
        }
        .help("Fewer places means each is checked more often")
    }
}

/// A frequency, with how often somebody transmitted there and for how long.
private struct UsageRow: View {
    @Environment(AppModel.self) private var model
    let usage: AppModel.Usage, share: Double
    @State private var over = false

    var body: some View {
        let u = usage, r = model.latest(on: u.hz), active = r != nil && model.playing == .recording(r!.id), color = BandPlan.band(at: u.hz)?.category.color ?? .secondary
        HStack(spacing: 12) {
            Button { if let r { active ? model.stopPlaying() : model.play(r) } else { model.listen(hz: u.hz, mode: u.mode) } } label: {
                HStack(spacing: 12) {
                    Image(systemName: active ? "stop.fill" : over && r != nil ? "play.fill" : "bubble.left.and.bubble.right").foregroundStyle(color).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(megahertz(u.hz)).font(.title3).monospacedDigit()
                        Text(u.name).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(minWidth: 120, idealWidth: 190, maxWidth: 230, alignment: .leading)
                    GeometryReader { g in Capsule().fill(color.opacity(0.75)).frame(width: max(4, g.size.width * share), height: 8).frame(maxHeight: .infinity) }.frame(minWidth: 30, maxWidth: .infinity).accessibilityHidden(true)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(u.times) \(u.times == 1 ? "transmission" : "transmissions")")
                        Text("\(length(u.seconds)) in all").font(.callout).foregroundStyle(.secondary)
                    }
                    .monospacedDigit().frame(width: 130, alignment: .trailing)
                    .help("About \(length(u.seconds / Double(u.times))) each. Counted since \(clock(u.since)), whenever the receiver was there.")
                    Text(ago(u.last)).foregroundStyle(.secondary).frame(width: 86, alignment: .trailing).help("Last heard \(u.last.formatted(date: .abbreviated, time: .standard))")
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(r == nil && !model.running)
            .help(r == nil ? "No recording from here is left, so a click tunes in" : "Play the last recording from here")
            Button("Tune In", systemImage: "antenna.radiowaves.left.and.right") { model.listen(hz: u.hz, mode: u.mode) }.buttonStyle(.bordered).disabled(!model.running).help("Go to this frequency and listen live")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 48 }
        .background(active ? AnyShapeStyle(color.opacity(0.16)) : over ? AnyShapeStyle(.primary.opacity(0.05)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .onHover { over = $0 }
        .contextMenu {
            if model.plan.blocks(u.hz) { Button("Unblock \(megahertz(u.hz))") { model.unblock(u.hz) } } else { Button("Block \(megahertz(u.hz))") { model.block(u.hz, u.name) } }
        }
    }
}

/// A frequency that is left out, with what was recorded there last, so that it's easy to tell whether that's right.
private struct SkippedRow: View {
    @Environment(AppModel.self) private var model
    let skipped: AppModel.Skipped
    @State private var over = false

    var body: some View {
        let s = skipped, r = model.latest(on: s.hz), active = r != nil && model.playing == .recording(r!.id), color = BandPlan.band(at: s.hz)?.category.color ?? .secondary
        HStack(spacing: 12) {
            Button { if let r { active ? model.stopPlaying() : model.play(r) } else { model.listen(hz: s.hz) } } label: {
                HStack(spacing: 12) {
                    Image(systemName: active ? "stop.fill" : over && r != nil ? "play.fill" : s.why == .blocked ? "nosign" : s.why == .wanted ? "record.circle" : "infinity").foregroundStyle(color).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(megahertz(s.hz)).font(.title3).monospacedDigit()
                        Text([s.name, why].filter { !$0.isEmpty }.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .layoutPriority(1)
                    if let text = r?.words?.text, !text.isEmpty { Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading).padding(.leading, 12).help("\(text)\n\nWritten down by the Mac, so expect mistakes.") }
                    Spacer(minLength: 8)
                    if let r {
                        VStack(alignment: .trailing, spacing: 2) {
                            Label(length(r.seconds), systemImage: "play.fill").monospacedDigit()
                            Text(clock(r.start)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .fixedSize()
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(r == nil && !model.running)
            .help(r == nil ? "Nothing recorded here is left, so a click tunes in" : "Play the last recording from here")
            Button("Tune In", systemImage: "antenna.radiowaves.left.and.right") { model.listen(hz: s.hz) }.disabled(!model.running).help("Go to this frequency and listen live")
            Group {
                switch s.why {
                case .blocked: Button("Unblock") { model.unblock(s.hz) }.help("Record conversations here again")
                case .constant: Button("Record Anyway") { model.want(s.hz) }.help("Record here although it never pauses")
                case .wanted: Button("Skip Again") { model.unwant(s.hz) }.help("Leave it out again because it never pauses")
                }
            }
            .frame(width: 116, alignment: .trailing)
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 48 }
        .background(active ? AnyShapeStyle(color.opacity(0.16)) : over ? AnyShapeStyle(.primary.opacity(0.05)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .onHover { over = $0 }
    }
    private var why: String {
        switch skipped.why {
        case .blocked: "blocked by you"
        case .constant: "never pauses"
        case .wanted: "never pauses, recorded anyway"
        }
    }
}

struct RecordingRow: View {
    @Environment(AppModel.self) private var model
    let recording: Recording
    let inLibrary: Bool
    @State private var over = false
    @State private var asksDelete = false
    @State private var editsNote = false
    @State private var note = ""

    var body: some View {
        let r = recording, active = model.playing == .recording(r.id)
        HStack(spacing: 12) {
            Button { active ? model.stopPlaying() : model.play(r) } label: {
                HStack(spacing: 12) {
                    if r.kind == .picture { PictureThumbnail(url: model.file(r)) { model.mark([r], heard: true) }.frame(width: 64, height: 48) }
                    else { Image(systemName: active ? "stop.fill" : "play.fill").foregroundStyle(r.category.color).frame(width: 26) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(megahertz(r.hz)).font(.title3).fontWeight(r.heard ? .regular : .bold).monospacedDigit()
                        Text([r.note ?? r.title, r.extras].compactMap { $0 }.joined(separator: ", ")).font(.callout).fontWeight(r.heard ? .regular : .semibold).foregroundStyle(r.heard ? .secondary : .primary).lineLimit(1)
                    }
                    if let w = r.words, !w.text.isEmpty {
                        Text(w.text).font(.callout).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading).padding(.leading, 12).help("\(w.text)\n\nWritten down by the Mac, so expect mistakes.")
                    } else if let t = r.text, r.kind != .chatter { Text(t.onOneLine).font(.callout).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 12).help(t) }
                    Spacer(minLength: 8)
                    Text(r.kind == .picture ? "" : length(r.seconds)).fontWeight(r.heard ? .regular : .semibold).monospacedDigit().frame(width: 72, alignment: .trailing)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(r.start, format: .dateTime.hour().minute().second()).fontWeight(r.heard ? .regular : .semibold).monospacedDigit()
                        Text(inLibrary || !Calendar.current.isDateInToday(r.start) ? r.start.formatted(.dateTime.day().month().year()) : ago(r.start)).font(.callout).foregroundStyle(.secondary)
                    }
                    .frame(width: 100, alignment: .trailing)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(r.kind == .picture)
            .accessibilityLabel("\(active ? "Stop" : "Play") \(megahertz(r.hz)), \(r.title), \(Int(r.seconds)) seconds, \(ago(r.start))\(r.heard ? "" : ", not heard yet")")
            HStack(spacing: 4) {
                if r.kind == .chatter, !inLibrary {
                    Button("Block", systemImage: "nosign") { model.block(r.hz, r.title) }.help("Never record \(megahertz(r.hz)) again. You can undo this on the Chatter page, under skipped frequencies.")
                }
                Button(r.saved ? "Remove from Library" : "Save", systemImage: r.saved ? "books.vertical.fill" : "books.vertical") { model.save(r, !r.saved) }
                    .help(r.saved ? "Remove from the library. It will be deleted with the other recordings." : "Keep in the library")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3).frame(width: 60, alignment: .trailing)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(active ? AnyShapeStyle(r.category.color.opacity(0.16)) : over ? AnyShapeStyle(.primary.opacity(0.05)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .onHover { over = $0 }
        .contextMenu {
            Button("Tune In") { model.listen(hz: r.hz, mode: r.mode) }.disabled(!model.running)
            ShareLink("Share…", item: model.file(r))
            Button(r.heard ? "Mark as Not Heard" : "Mark as Heard") { model.mark([r], heard: !r.heard) }
            Button("Mark All as Heard") { model.mark(inLibrary ? model.library : model.page == .chatter ? model.chatter : model.everything, heard: true) }
            Divider()
            Button("Add a Note…") { note = r.note ?? ""; editsNote = true }
            Divider()
            if model.plan.blocks(r.hz) { Button("Unblock \(megahertz(r.hz))") { model.unblock(r.hz) } } else { Button("Block \(megahertz(r.hz))") { model.block(r.hz, r.title) } }
            Button("Delete", role: .destructive) { if r.saved { asksDelete = true } else { model.delete(r) } }
        }
        .confirmationDialog("Delete this recording from the library?", isPresented: $asksDelete) { Button("Delete", role: .destructive) { model.delete(r) } } message: { Text("It can’t be brought back.") }
        .alert("Note", isPresented: $editsNote) {
            TextField("Who or what is it?", text: $note)
            Button("Save to Library") { model.save(r, true, note: note) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The recording is kept in the library with your note.") }
    }
}

private struct PictureThumbnail: View {
    let url: URL, opened: () -> Void
    var body: some View {
        Button { NSWorkspace.shared.open(url); opened() } label: { Thumbnail(url: url) }.buttonStyle(.plain).help("Open the picture")
    }
}
