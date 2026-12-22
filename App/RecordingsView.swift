import SwiftUI

/// Conversations between people, the signals that carry them, and how much each frequency is used.
struct PeoplePage: View {
    enum Part: String, CaseIterable { case conversations = "Conversations", signals = "On the Air", frequencies = "Frequencies", skipped = "Skipped" }
    @Environment(AppModel.self) private var model
    @Environment(\.isNarrow) private var isNarrow
    @AppStorage("peoplePart") private var part = Part.conversations

    private func count(_ p: Part) -> Int {
        switch p {
        case .conversations: model.conversations.count
        case .signals: model.listed(Choice(subject: .people)).count
        case .frequencies: model.usage.count
        case .skipped: model.skipped.count { $0.why != .wanted }
        }
    }
    private var words: String {
        let days = model.keepDays == 1 ? "a day" : "\(model.keepDays) days"
        switch part {
        case .conversations: return model.isOn(.voices) ? "The app records whenever somebody talks and the receiver isn’t busy with you. Deleted after \(days) unless you save them." : "Recording conversations is switched off."
        case .signals: return "Where the receiver heard somebody on the ham bands, on CB and on walkie-talkies. Click one to hear its last minute."
        case .frequencies: return "Where people talk, and how much, as far as the receiver was there."
        case .skipped: return "Frequencies you blocked, and those that never pause, such as recorded airport information. When one of those falls silent more often than not, it’s recorded again by itself."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(Subject.people.title, words, about: .narrow) { PartPicker(part: $part, count: count) }
            Divider()
            ReceiverBar(job: .voices)
            switch part {
            case .conversations: conversations
            case .signals: SignalsView(Choice(subject: .people))
            case .frequencies: frequencies
            case .skipped: skipped
            }
        }
        .onAppear { if model.arrive(.voice) != nil { part = .conversations } else if model.arrive(.morse) != nil { part = .signals } }
    }

    /// People talk near and far, so here the distance is a choice and not a page.
    private var distance: some View {
        @Bindable var model = model
        return Picker("Distance", selection: $model.distance) {
            Text("All distances").tag(Distance?.none)
            Text(Distance.sight.title).tag(Distance?.some(.sight))
            Text(Distance.horizon.title).tag(Distance?.some(.horizon))
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize().help("Above 30 MHz waves travel straight. Below, they reach beyond the horizon.")
    }

    private var conversations: some View {
        let (list, waiting) = model.listed(.subject(.people)), all = model.conversations, new = all.count { !$0.heard }, first = all.last { !$0.heard } ?? all.last
        return VStack(spacing: 0) {
            SpeechModelOffer()
            TwoLines {
                distance
                if !all.isEmpty, !isNarrow { Text("\(all.count) \(all.count == 1 ? "recording" : "recordings"), \(new == 0 ? "all heard" : "\(new) not heard yet")").foregroundStyle(.secondary).lineLimit(1) }
                if waiting > 0 { Waiting(new: waiting) }
            } second: {
                PlacesMenu()
                // Like new mail: start with the oldest not heard yet and go on from there.
                Button(new == 0 ? "Play All" : "Play New", systemImage: "play.fill") { if let first { model.play(first, all: true) } }.buttonStyle(.borderedProminent).disabled(first == nil).help("Play one after another, oldest first")
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
            if list.isEmpty { empty.frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                List {
                    ForEach(days(list), id: \.day) { d in
                        Section(dayTitle(d.day)) { ForEach(d.all) { RecordingRow(recording: $0, inLibrary: false).listRowInsets(rowInsets) } }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden).id(model.asked)
            }
        }
    }
    private func days(_ list: [Recording]) -> [(day: Date, all: [Recording])] {
        Dictionary(grouping: list) { Calendar.current.startOfDay(for: $0.start) }.map { ($0.key, $0.value) }.sorted { $0.0 > $1.0 }
    }
    @ViewBuilder private var empty: some View {
        if !model.query.isEmpty { ContentUnavailableView.search(text: model.query) }
        else if !model.isOn(.voices) { ContentUnavailableView { Label("Not recording conversations", systemImage: "bubble.left.and.bubble.right") } description: { Text("You can still tune in and listen live.") } actions: { Button("Record Conversations") { model.turn(.voices, on: true) } } }
        else if let d = model.distance, !model.chatter.isEmpty { ContentUnavailableView { Label("Nothing \(d == .sight ? "in line of sight" : "from over the horizon") yet", systemImage: "bubble.left.and.bubble.right") } actions: { Button("Show All Distances") { model.distance = nil } } }
        else { ContentUnavailableView("Nothing yet", systemImage: "bubble.left.and.bubble.right", description: Text(model.firstSweep == nil ? "Voices come and go. Leave the app running and look again later." : "Recording starts after the first look around.")) }
    }

    private var frequencies: some View {
        @Bindable var model = model
        let usage = model.usage, n = usage.reduce(0) { $0 + $1.times }, bySeconds = model.usageOrder == .seconds
        let most = usage.map { bySeconds ? $0.seconds : Double($0.times) }.max() ?? 1
        return VStack(spacing: 0) {
            TwoLines {
                distance
                if !usage.isEmpty, !isNarrow {
                    Text("\(n) \(n == 1 ? "transmission" : "transmissions"), \(length(usage.reduce(0) { $0 + $1.seconds })) in all, since \(clock(usage.map(\.since).min()!))").foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .help("Beacons, clocks, sensors, broadcasters and everything else that never stops are left out, and so are digital messages.")
                }
            } second: {
                Picker("Sort by", selection: $model.usageOrder) { ForEach(AppModel.Usage.Order.allCases, id: \.self) { Text($0.rawValue) } }.fixedSize()
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
            if usage.isEmpty {
                Group {
                    if !model.query.isEmpty { ContentUnavailableView.search(text: model.query) } else {
                        ContentUnavailableView("Nothing counted yet", systemImage: "chart.bar.xaxis", description: Text("Each time somebody talks, the app counts the transmission and how long it took."))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List { ForEach(usage) { UsageRow(usage: $0, share: (bySeconds ? $0.seconds : Double($0.times)) / max(most, 1)).listRowInsets(rowInsets) } }
                    .listStyle(.plain).scrollContentBackground(.hidden)
            }
        }
    }

    @ViewBuilder private var skipped: some View {
        let list = model.skipped
        if list.isEmpty {
            ContentUnavailableView(model.query.isEmpty ? "No frequency skipped" : "Nothing found", systemImage: "nosign", description: Text("To stop recording conversations on a frequency, press the crossed circle beside one of its recordings."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else { List { ForEach(list) { SkippedRow(skipped: $0).listRowInsets(rowInsets) } }.listStyle(.plain).scrollContentBackground(.hidden) }
    }
}

private let rowInsets = EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)

/// Today, yesterday, or the date.
func dayTitle(_ day: Date) -> String {
    Calendar.current.isDateInToday(day) ? "Today" : Calendar.current.isDateInYesterday(day) ? "Yesterday" : day.formatted(.dateTime.weekday(.wide).day().month(.wide))
}

/// Recordings, newest first: everything, or only what was saved.
struct RecordingsView: View {
    @Environment(AppModel.self) private var model
    let page: AppModel.Page

    private func rows(_ list: [Recording], _ inLibrary: Bool) -> some View { ForEach(list) { RecordingRow(recording: $0, inLibrary: inLibrary).listRowInsets(rowInsets) } }

    var body: some View {
        let inLibrary = page == .library, (list, waiting) = model.listed(page), marked = inLibrary ? model.bookmarked(.all) : [], sounds = model.all(page).filter { $0.kind != .picture }, new = sounds.last { !$0.heard }, unheard = list.count { !$0.heard }
        VStack(spacing: 0) {
            PageHeader(inLibrary ? "Library" : "All recordings", inLibrary ? "What you want to keep: frequencies you bookmarked, and recordings you saved." : "Everything recorded, conversations and all the rest. Deleted after \(model.keepDays == 1 ? "a day" : "\(model.keepDays) days") unless you save it.") {
                HStack(spacing: 12) {
                    if !list.isEmpty { Text("\(list.count) \(list.count == 1 ? "recording" : "recordings"), \(unheard == 0 ? "all heard" : "\(unheard) not heard yet")").foregroundStyle(.secondary) }
                    if waiting > 0 { Waiting(new: waiting) }
                    if inLibrary { Button("Show in Finder") { model.showLibrary() } }
                    Button(new == nil ? "Play All" : "Play New", systemImage: "play.fill") { if let first = new ?? sounds.last { model.play(first, all: true) } }.disabled(sounds.isEmpty).help("Play one after another, oldest first")
                }
            }
            Divider()
            if list.isEmpty, marked.isEmpty {
                Group {
                    if !model.query.isEmpty { ContentUnavailableView.search(text: model.query) }
                    else if inLibrary { ContentUnavailableView("Nothing saved yet", systemImage: "books.vertical", description: Text("Press the books next to a recording to keep it for good, or the bookmark next to a signal to find its frequency again.")) }
                    else { ContentUnavailableView("Nothing yet", systemImage: "waveform", description: Text(model.firstSweep == nil ? "Leave the app running and look again later." : "Recording starts after the first look around.")) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if marked.isEmpty { rows(list, inLibrary) } else {
                        Section("Bookmarked frequencies") { ForEach(marked) { SignalRow(signal: $0).listRowInsets(rowInsets) } }
                        if !list.isEmpty { Section("Saved recordings") { rows(list, inLibrary) } }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden).id(model.asked)
            }
        }
    }
}

func length(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return s < 60 ? "\(s) s" : s < 3_600 ? "\(s / 60):\(String(format: "%02d", s % 60)) min" : "\(s / 3_600) h \(s % 3_600 / 60) min"
}

/// Where to listen for conversations, and how long. Not a menu, because that would close after every click.
struct PlacesMenu: View {
    @Environment(AppModel.self) private var model
    @State private var shows = false
    var body: some View {
        @Bindable var model = model
        Button("Where to Listen…") { shows.toggle() }.help("Fewer places means each is checked more often")
            .popover(isPresented: $shows, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Record whenever somebody talks", isOn: Binding(get: { model.isOn(.voices) }, set: { model.turn(.voices, on: $0) }))
                    Divider()
                    Toggle("Only at my bookmarks", isOn: $model.plan.onlyMarks).disabled(model.marks.isEmpty && !model.plan.onlyMarks)
                    ForEach(ChatterPlan.Place.allCases) { p in
                        Toggle(p.rawValue, isOn: Binding(get: { model.plan.places.contains(p) }, set: { if $0 { model.plan.places.insert(p) } else { model.plan.places.remove(p) } }))
                    }
                    .disabled(model.plan.onlyMarks)
                    Text(model.plan.onlyMarks ? "It goes round the bookmarks where people talk, in AM, FM or SSB, and nowhere else."
                         : model.marks.isEmpty ? "The receiver hears 0.6 MHz at a time. The fewer places you choose, the less it misses. Bookmark frequencies where people talk to listen only there."
                         : "The receiver hears 0.6 MHz at a time. The fewer places you choose, the less it misses.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Toggle("Stay until a conversation is over", isOn: $model.plan.staysUntilOver)
                    Text("It waits half a minute or more for an answer on the ham bands, some seconds elsewhere, and records everything, however long it takes. Meanwhile nothing else is received. Switched off, it moves on after a short silence, and after three minutes at the latest.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(18).frame(width: 340)
            }
    }
}

/// A frequency, with how often somebody transmitted there and for how long.
private struct UsageRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isNarrow) private var isNarrow
    let usage: AppModel.Usage, share: Double
    @State private var over = false

    var body: some View {
        let u = usage, r = model.latest(on: u.hz), active = r != nil && model.playing == .recording(r!.id), color = BandPlan.band(at: u.hz)?.category.color ?? .secondary
        HStack(spacing: 12) {
            Button { if let r { active ? model.stopPlaying() : model.play(r) } else { model.listen(hz: u.hz, mode: u.mode) } } label: {
                HStack(spacing: 12) {
                    Image(systemName: active ? "stop.fill" : over && r != nil ? "play.fill" : "bubble.left.and.bubble.right").foregroundStyle(color).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(megahertz(u.hz)).font(.title3).monospacedDigit().lineLimit(1)
                        Text(u.name).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(minWidth: 110, idealWidth: 190, maxWidth: 230, alignment: .leading).layoutPriority(isNarrow ? 1 : 0)
                    if isNarrow { Spacer(minLength: 0) } else { GeometryReader { g in Capsule().fill(color.opacity(0.75)).frame(width: max(4, g.size.width * share), height: 8).frame(maxHeight: .infinity) }.frame(minWidth: 30, maxWidth: .infinity).accessibilityHidden(true) }
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(u.times) \(u.times == 1 ? "transmission" : "transmissions")")
                        Text("\(length(u.seconds)) in all").font(.callout).foregroundStyle(.secondary)
                    }
                    .monospacedDigit().lineLimit(1).fixedSize(horizontal: isNarrow, vertical: false).frame(width: isNarrow ? nil : 130, alignment: .trailing)
                    .help("About \(length(u.seconds / Double(u.times))) each. Counted since \(clock(u.since)), whenever the receiver was there.")
                    if !isNarrow { Since(date: u.last) { Text(ago(u.last)) }.foregroundStyle(.secondary).frame(width: 86, alignment: .trailing).help("Last heard \(u.last.formatted(date: .abbreviated, time: .standard))") }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(r == nil && !model.running)
            .help(r == nil ? "No recording from here is left, so a click tunes in" : "Play the last recording from here")
            TuneIn(isSmall: isNarrow) { model.listen(hz: u.hz, mode: u.mode) }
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

/// Goes to a frequency. Where there's little room, only the picture is left of it.
private struct TuneIn: View {
    @Environment(AppModel.self) private var model
    let isSmall: Bool, go: () -> Void
    var body: some View {
        let button = Button("Tune In", systemImage: "antenna.radiowaves.left.and.right", action: go).buttonStyle(.bordered).disabled(!model.running).help("Tune In: go to this frequency and listen live")
        if isSmall { button.labelStyle(.iconOnly) } else { button }
    }
}

/// A frequency that is left out, with what was recorded there last, so that it's easy to tell whether that's right.
private struct SkippedRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isNarrow) private var isNarrow
    let skipped: AppModel.Skipped
    @State private var over = false

    var body: some View {
        let s = skipped, r = model.latest(on: s.hz), active = r != nil && model.playing == .recording(r!.id), color = BandPlan.band(at: s.hz)?.category.color ?? .secondary
        HStack(spacing: 12) {
            Button { if let r { active ? model.stopPlaying() : model.play(r) } else { model.listen(hz: s.hz) } } label: {
                HStack(spacing: 12) {
                    Image(systemName: active ? "stop.fill" : over && r != nil ? "play.fill" : s.why == .blocked ? "nosign" : s.why == .wanted ? "record.circle" : "infinity").foregroundStyle(color).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(megahertz(s.hz)).font(.title3).monospacedDigit().lineLimit(1)
                        Text([s.name, why].filter { !$0.isEmpty }.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .layoutPriority(1)
                    if !isNarrow, let text = r?.words?.text, !text.isEmpty { Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading).padding(.leading, 12).help("\(text)\n\nWritten down by the Mac, so expect mistakes.") }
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
            TuneIn(isSmall: isNarrow) { model.listen(hz: s.hz) }
            Group {
                switch s.why {
                case .blocked: Button("Unblock") { model.unblock(s.hz) }.help("Record conversations here again")
                case .constant: Button("Record Anyway") { model.want(s.hz) }.help("Record here although it never pauses")
                case .wanted: Button("Skip Again") { model.unwant(s.hz) }.help("Leave it out again because it never pauses")
                }
            }
            .fixedSize().frame(width: isNarrow ? nil : 116, alignment: .trailing)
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
    @Environment(\.isNarrow) private var isNarrow
    let recording: Recording
    let inLibrary: Bool
    @State private var over = false
    @State private var asksDelete = false
    @State private var editsNote = false
    @State private var note = ""

    var body: some View {
        let r = recording, playing = model.playing == .recording(r.id), active = playing || model.pickedRecording?.id == r.id
        HStack(spacing: 12) {
            Button { playing ? model.stopPlaying() : model.play(r) } label: {
                HStack(spacing: 12) {
                    if r.kind == .picture { PictureThumbnail(url: model.file(r)) { model.mark([r], heard: true) }.frame(width: 64, height: 48) }
                    else { Image(systemName: playing ? "stop.fill" : "play.fill").foregroundStyle(r.category.color).frame(width: 26) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(megahertz(r.hz)).font(.title3).fontWeight(r.heard ? .regular : .bold).monospacedDigit().lineLimit(1)
                        Text([r.note ?? r.title, r.extras].compactMap { $0 }.joined(separator: ", ")).font(.callout).fontWeight(r.heard ? .regular : .semibold).foregroundStyle(r.heard ? .secondary : .primary).lineLimit(1)
                        if isNarrow { says(r) }
                    }
                    .layoutPriority(1)
                    if !isNarrow { says(r).padding(.leading, 12) }
                    Spacer(minLength: 8)
                    if isNarrow {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(clock(r.start)).fontWeight(r.heard ? .regular : .semibold)
                            if r.kind != .picture { Text(length(r.seconds)).font(.callout).foregroundStyle(.secondary) }
                        }
                        .monospacedDigit().fixedSize()
                    } else {
                        Text(r.kind == .picture ? "" : length(r.seconds)).fontWeight(r.heard ? .regular : .semibold).monospacedDigit().frame(width: 72, alignment: .trailing)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(r.start, format: .dateTime.hour().minute().second()).fontWeight(r.heard ? .regular : .semibold).monospacedDigit()
                            Since(date: r.start) { Text(inLibrary || !Calendar.current.isDateInToday(r.start) ? r.start.formatted(.dateTime.day().month().year()) : ago(r.start)) }.font(.callout).foregroundStyle(.secondary)
                        }
                        .frame(width: 100, alignment: .trailing)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(r.kind == .picture)
            .accessibilityLabel("\(playing ? "Stop" : "Play") \(megahertz(r.hz)), \(r.title), \(Int(r.seconds)) seconds, \(ago(r.start))\(r.heard ? "" : ", not heard yet")")
            HStack(spacing: 4) {
                if r.kind == .chatter, !inLibrary, !isNarrow {      // the column beside it has it too
                    Button("Block", systemImage: "nosign") { model.block(r.hz, r.title) }.help("Never record \(megahertz(r.hz)) again. You can undo this under People talking, Skipped.")
                }
                Button(r.saved ? "Remove from Library" : "Save", systemImage: r.saved ? "books.vertical.fill" : "books.vertical") { model.save(r, !r.saved) }
                    .help(r.saved ? "Remove from the library. It stays \(model.keepDays) more \(model.keepDays == 1 ? "day" : "days"), like a new recording, and is then deleted." : "Keep in the library")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3).frame(width: isNarrow ? 28 : 60, alignment: .trailing)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(active ? AnyShapeStyle(r.category.color.opacity(0.16)) : over ? AnyShapeStyle(.primary.opacity(0.05)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .onHover { over = $0 }
        .contextMenu {
            Button("Tune In") { model.listen(hz: r.hz, mode: r.mode) }.disabled(!model.running)
            ShareLink("Share…", item: model.file(r))
            Button(r.heard ? "Mark as Not Heard" : "Mark as Heard") { model.mark([r], heard: !r.heard) }
            Button("Mark All as Heard") { model.mark(inLibrary ? model.library : model.page == .recordings ? model.everything : model.conversations, heard: true) }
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

extension RecordingRow {
    /// What was said or read.
    @ViewBuilder private func says(_ r: Recording) -> some View {
        if let w = r.words, !w.text.isEmpty {
            Text(w.text).font(.callout).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading).help("\(w.text)\n\nWritten down by the Mac, so expect mistakes.")
        } else if let t = r.text, r.kind != .chatter { Text(t.onOneLine).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(t) }
    }
}

private struct PictureThumbnail: View {
    let url: URL, opened: () -> Void
    var body: some View {
        Button { NSWorkspace.shared.open(url); opened() } label: { Thumbnail(url: url) }.buttonStyle(.plain).help("Open the picture")
    }
}
