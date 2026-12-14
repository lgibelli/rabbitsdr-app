import SwiftUI

/// Recordings, newest first: conversations, everything, or only what was saved.
struct RecordingsView: View {
    @Environment(AppModel.self) private var model
    let page: AppModel.Page
    @State private var showsBlocked = false

    private var list: [Recording] { page == .chatter ? model.chatter : page == .library ? model.library : model.everything }

    var body: some View {
        let list = list
        VStack(spacing: 0) {
            header(list).padding(16)
            if page == .chatter { SpeechModelOffer() }
            Divider()
            if list.isEmpty { empty.frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                List(list) { RecordingRow(recording: $0, inLibrary: page == .library).listRowInsets(.init(top: 0, leading: 8, bottom: 0, trailing: 8)) }
                    .listStyle(.plain).scrollContentBackground(.hidden)
            }
        }
    }

    private func header(_ list: [Recording]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(explanation)
                if !list.isEmpty {
                    let new = list.count { !$0.heard }
                    Text("\(list.count) \(list.count == 1 ? "recording" : "recordings"), \(new == 0 ? "all heard" : "\(new) not heard yet")").foregroundStyle(.secondary)
                }
            }
            Spacer()
            if page == .chatter {
                PlacesMenu().fixedSize()
                let hidden = model.plan.blocked.count + model.constant.count
                Button(hidden == 0 ? "Skipped" : "Skipped (\(hidden))") { showsBlocked = true }
                    .popover(isPresented: $showsBlocked, arrowEdge: .bottom) { ScrollView { SkippedList().padding(16) }.frame(width: 400).frame(maxHeight: 420) }
            }
            if page == .library { Button("Show in Finder") { model.showLibrary() } }
            // Like new mail: start with the oldest not heard yet and go on from there.
            let new = list.last { $0.kind != .picture && !$0.heard }
            Button(new == nil ? "Play All" : "Play New", systemImage: "play.fill") { if let first = new ?? list.last(where: { $0.kind != .picture }) { model.play(first) } }
                .disabled(!list.contains { $0.kind != .picture }).help("Play one after another, oldest first")
        }
    }

    private var explanation: String {
        let days = model.keepDays == 1 ? "a day" : "\(model.keepDays) days"
        switch page {
        case .chatter: return model.plan.isOn ? "Records whenever somebody talks and the receiver isn’t busy with you. Deleted after \(days) unless you save them." : "Recording conversations is switched off."
        case .library: return "Saved recordings stay until you delete them."
        default: return "Everything recorded. Deleted after \(days) unless you save it."
        }
    }

    @ViewBuilder private var empty: some View {
        if !model.query.isEmpty { ContentUnavailableView.search(text: model.query) } else {
            switch page {
            case .library: ContentUnavailableView("Nothing saved yet", systemImage: "bookmark", description: Text("Press the bookmark next to a recording to keep it for good."))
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

/// Blocked frequencies, and those left out because they never stop talking.
struct SkippedList: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Blocked by you").font(.headline)
            if model.plan.blocked.isEmpty { Text("Use Block next to a recording when a frequency only repeats itself.").foregroundStyle(.secondary) }
            ForEach(model.plan.blocked.sorted { $0.hz < $1.hz }) { b in
                HStack { Text(megahertz(b.hz)).monospacedDigit(); Text(b.name).foregroundStyle(.secondary).lineLimit(1); Spacer(); Button("Unblock") { model.unblock(b.hz) } }
            }
            if !model.constant.isEmpty {
                Text("Never pauses, skipped automatically").font(.headline).padding(.top, 8)
                ForEach(model.constant) { c in
                    HStack {
                        Text(megahertz(c.hz)).monospacedDigit()
                        Text(BandPlan.band(at: c.hz)?.name ?? "").foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        if model.plan.wants(c.hz) { Button("Skip Again") { model.plan.wanted.removeAll { abs($0 - c.hz) < ChatterPlan.width } } } else { Button("Record Anyway") { model.want(c.hz) } }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                    Button("Block", systemImage: "nosign") { model.block(r.hz, r.title) }.help("Never record \(megahertz(r.hz)) again. You can undo this under Skipped.")
                }
                Button(r.saved ? "Remove from Library" : "Save", systemImage: r.saved ? "bookmark.fill" : "bookmark") { model.save(r, !r.saved) }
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
