import SwiftUI

/// What every page begins with: its name, what it's about, and how that works.
struct PageHeader<Controls: View>: View {
    let title: String, text: String, about: HowItWorks?
    @ViewBuilder var controls: Controls
    init(_ title: String, _ text: String, about: HowItWorks? = nil, @ViewBuilder controls: () -> Controls) { self.title = title; self.text = text; self.about = about; self.controls = controls() }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) { words.frame(minWidth: 280, idealWidth: 280, maxWidth: .infinity, alignment: .leading); controls.fixedSize() }
            VStack(alignment: .leading, spacing: 8) { words.frame(maxWidth: .infinity, alignment: .leading); HStack { controls } }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) { Text(title).font(.title2.weight(.semibold)); if let about { InfoButton(about: about) } }
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
extension PageHeader where Controls == EmptyView {
    init(_ title: String, _ text: String, about: HowItWorks? = nil) { self.init(title, text, about: about) { EmptyView() } }
}

/// What belongs to a list, on one line or, where that is too short, on two.
struct TwoLines<First: View, Second: View>: View {
    @ViewBuilder var first: First
    @ViewBuilder var second: Second
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { first; Spacer(minLength: 0); second }
            VStack(spacing: 6) { HStack(spacing: 12) { first; Spacer(minLength: 0) }; HStack(spacing: 12) { Spacer(minLength: 0); second } }
        }
    }
}

/// The parts of a page, with how much there is in each.
struct PartPicker<Part: Hashable & RawRepresentable & CaseIterable>: View where Part.RawValue == String, Part.AllCases: RandomAccessCollection {
    @Binding var part: Part
    let count: (Part) -> Int
    var body: some View {
        ViewThatFits(in: .horizontal) { picker.pickerStyle(.segmented).fixedSize(); picker.pickerStyle(.menu).fixedSize() }
    }
    private var picker: some View {
        Picker("Show", selection: $part) { ForEach(Array(Part.allCases), id: \.self) { p in Text(count(p) == 0 ? p.rawValue : "\(p.rawValue) \(count(p))").tag(p) } }.labelsHidden()
    }
}

/// The dial and the list below it.
/// The signals of a page: above the list the part of the dial where they are, or, for one picked in the list, what it says.
struct SignalsView: View {
    @Environment(AppModel.self) private var model
    let choice: Choice
    /// Picked, but put away to see the dial again.
    @State private var hidden: String?
    init(_ c: Choice) { choice = c }
    var body: some View {
        let staged = model.picked.flatMap { p in p.id == hidden ? nil : model.listed(choice).first { $0.id == p.id } }.flatMap { DecodedView.suits($0, model) ? $0 : nil }
        VStack(spacing: 0) {
            if let s = staged {
                StageBar(signal: s, title: "What it says", back: "Show the Dial") { hidden = s.id }
                Divider()
                ScrollView { DecodedView(signal: s).frame(maxWidth: 760, alignment: .leading).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(minHeight: 140, maxHeight: 440)
                Divider()
            } else {
                MapView(choice: choice).padding([.horizontal, .top], 16)
            }
            SignalList(choice: choice)
        }
        .stages(staged?.id)
        .onChange(of: model.picked?.id) { hidden = nil }
    }
}

/// The line above what a page shows of a signal picked in its list, with the way back to what was there before.
struct StageBar: View {
    let signal: Signal, title: String, back: String
    let hide: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.headline)
            Text(signal.station.map { "\($0), \(megahertz(signal.hz))" } ?? megahertz(signal.hz)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 12)
            Button(back, action: hide)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
    }
}

/// Tells the column beside the page that the page itself shows what this signal says, so that it isn't shown twice.
private struct Stages: ViewModifier {
    @Environment(AppModel.self) private var model
    let id: String?
    /// Each page keeps its own entry, so that one going away doesn't take that of the next.
    @State private var token = UUID()
    func body(content: Content) -> some View {
        content.onChange(of: id, initial: true) { model.staging[token] = id }.onDisappear { model.staging[token] = nil }
    }
}
extension View { func stages(_ id: String?) -> some View { modifier(Stages(id: id)) } }

struct SubjectPage: View {
    let subject: Subject

    var body: some View {
        switch subject {
        case .sensors: SensorsView().visits(.sensors)
        case .aircraft: AircraftPage()
        case .ships: ShipsPage()
        case .masts: MastsPage()
        case .satellites: SatellitePage()
        case .beacons: BeaconPage(isForAircraft: false)
        case .people: PeoplePage()
        case .data: DataPage()
        case .images: ImagesPage()
        case .cb: list("Radio for everybody, without an exam, on 40 channels around 27 MHz. Mostly the neighbourhood and passing trucks. Conversations are under People talking too.", .citizens)
        case .localRadio: list("The stations on the towers around you, on FM and DAB. FM stations say their name and often what they play.", .radio)
        case .worldRadio: list("Long, medium and short wave, from the next country to other continents. More of them come in after dark.", .broadcast)
        case .unknown: list("Signals at places with no single use, so the app can’t say what they are. Many come from chargers and lamps in the house.", .unknown)
        }
    }
    private func list(_ text: String, _ about: HowItWorks?) -> some View {
        VStack(spacing: 0) {
            PageHeader(subject.title, text, about: about)
            Divider()
            if subject == .localRadio || subject == .worldRadio { ReceiverBar(job: .stations) }
            SignalsView(Choice(subject: subject))
        }
    }
}

/// Everything about planes: where they are, what pilots say, what the computers on board send, and the beacons they find their way by.
private struct AircraftPage: View {
    enum Part: String, CaseIterable { case map = "On the Map", talking = "Talking", texts = "Text Messages", beacons = "Beacons" }
    @Environment(AppModel.self) private var model
    @AppStorage("aircraftPart") private var part = Part.map

    private var texts: [Message] { model.messages.filter { $0.kind == .acars } }
    private func count(_ p: Part) -> Int {
        switch p {
        case .map: model.inSight(.planes).count
        case .talking: model.listed(Choice(subject: .aircraft, beacons: false)).count
        case .texts: texts.count
        case .beacons: model.listed(Choice(subject: .aircraft, beacons: true)).count
        }
    }
    private var words: (String, HowItWorks) {
        switch part {
        case .map: ("Planes say by radio who and where they are, at 1090 MHz.", .planes)
        case .talking: ("Pilots and controllers, and airports that read out their weather. Their conversations are under People talking too.", .airband)
        case .texts: ("The computers of airliners and of their companies send each other short texts.", .acars)
        case .beacons: ("They stand on the ground and show planes the way. They show you your direction too.", .vor)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(Subject.aircraft.title, words.0, about: words.1) { PartPicker(part: $part, count: count) }
            Divider()
            switch part {
            case .map: CraftsView(kind: .planes).visits(.planes)
            case .talking: SignalsView(Choice(subject: .aircraft, beacons: false))
            case .texts: MessagesView(messages: texts, waiting: "No text messages yet", detail: "The receiver looks for them at 131.5 to 131.8 MHz, together with the other messages.").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .beacons: BeaconPage(isForAircraft: true)
            }
        }
        .onAppear { switch model.arriving?.kind { case .plane: part = .map; case .message: part = .texts; case .beacon: part = .beacons; default: break } }
    }
}

/// Ships: where they are, what their crews say, and the warnings they're sent.
private struct ShipsPage: View {
    enum Part: String, CaseIterable { case map = "On the Map", talking = "Talking", warnings = "Safety Messages" }
    @Environment(AppModel.self) private var model
    @AppStorage("shipsPart") private var part = Part.map

    private var warnings: [Message] { model.messages.filter { $0.kind == .navtex } }
    private func count(_ p: Part) -> Int { switch p { case .map: model.crafts(.ships).count; case .talking: model.listed(Choice(subject: .ships)).count; case .warnings: warnings.count } }
    private var words: (String, HowItWorks) {
        switch part {
        case .map: ("Ships say by radio who they are and where they are going, at 161.975 and 162.025 MHz.", .ships)
        case .talking: ("Crews, ports and locks on marine radio. Their conversations are under People talking too.", .narrow)
        case .warnings: ("Warnings and forecasts for ships, sent as text on medium wave. Not for navigation.", .navtex)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(Subject.ships.title, words.0, about: words.1) { PartPicker(part: $part, count: count) }
            Divider()
            switch part {
            case .map: CraftsView(kind: .ships).visits(.ships)
            case .talking: SignalsView(Choice(subject: .ships))
            case .warnings: MessagesView(messages: warnings, waiting: "No safety messages yet", detail: "The transmitters on 518 and 490 kHz take turns of ten minutes. The receiver comes by every half an hour.").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { if model.arriving?.kind == .ship { part = .map } }
    }
}

/// What computers send each other: on a map with who talks to whom, or as signals on the dial.
private struct DataPage: View {
    enum Part: String, CaseIterable { case messages = "Messages", mesh = "MeshCore", signals = "Signals" }
    @Environment(AppModel.self) private var model
    @AppStorage("dataPart") private var part = Part.messages
    @AppStorage("mapSpan") private var span = MessagesPage.Span.day
    private func count(_ p: Part) -> Int {
        switch p {
        case .messages: model.messages.count { $0.time >= span.start }
        case .mesh: model.messages.count { $0.kind == .mesh && $0.time >= span.start }
        case .signals: model.listed(Choice(subject: .data)).count
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(Subject.data.title, part == .mesh ? "Small radios that pass each other’s messages on, from pocket to roof to hill. A MeshCore radio of your own listens to them." : "Radio amateurs on FT8, JS8, WSPR, PSK31, RTTY, Olivia, MFSK, THOR, DominoEX, FSQ, MT63, Throb and packet radio, the German weather service, and navies that write to their submarines.", about: part == .mesh ? .meshCore : .ft8) {
                PartPicker(part: $part, count: count)
            }
            Divider()
            // MeshCore has a radio of its own, so the receiver needn't stay for it.
            switch part {
            case .mesh: MeshPage()
            case _ where !model.running && model.signals.isEmpty && model.messages.isEmpty: Welcome().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .messages: VStack(spacing: 0) { ReceiverBar(job: .messages); MessagesPage() }.visits(.messages)
            case .signals: VStack(spacing: 0) { ReceiverBar(job: .messages); SignalsView(Choice(subject: .data)) }.visits(.messages)
            }
        }
        .onAppear { if let e = model.arriving, e.kind == .message { part = e.about.hasPrefix("MeshCore ") ? .mesh : .messages } }
    }
}

/// Frequencies with a bookmark, whatever they carry.
struct BookmarksPage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Bookmarks", "The frequencies you marked. They are also listed first on their own page.")
            Divider()
            ScanBar()
            if model.bookmarked(.all).isEmpty {
                ContentUnavailableView(model.query.isEmpty ? "No bookmarks yet" : "Nothing found", systemImage: "bookmark", description: Text("Click the bookmark next to a signal to keep its frequency here, with a name of your own if you like."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { SignalList(choice: .all, onlyMarked: true) }
        }
    }
}

/// Whether the receiver goes round the bookmarks alone, like the memory scan of a scanner, and how to start or stop that.
private struct ScanBar: View {
    @Environment(AppModel.self) private var model
    @State private var asksToRecord = false
    var body: some View {
        if model.running, !model.bookmarks.all.isEmpty {
            let n = model.marks.count { model.receiver.covers($0) }, scanning = model.scansMarks
            HStack(spacing: 10) {
                Circle().fill(scanning ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary.opacity(0.6))).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(text(n, scanning)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if scanning { Button("Stop Scanning") { model.stopScanningMarks() }.help("The receiver takes turns between its jobs again, and listens for voices everywhere") } else {
                    if model.plan.onlyMarks { Button("Listen Everywhere") { model.plan.onlyMarks = false }.help("Listen for voices in all the places chosen under Where to Listen") }
                    if n > 0 {
                        // Scanning is for recording whoever talks, which the user has to have chosen.
                        Button("Scan Bookmarks") { if model.recordsConversations { model.scanMarks() } else { asksToRecord = true } }
                            .help("Listen only at these frequencies, record whoever talks, and receive nothing else")
                            .confirmationDialog("Scanning records whoever talks at your bookmarks", isPresented: $asksToRecord) {
                                Button("Record Conversations and Scan") { model.chooseRecording(true); model.scanMarks() }
                            } message: { Text("You chose to listen without recording. Scanning needs recording to be on, for this and from now on, until you switch it off in Settings.") }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(scanning ? AnyShapeStyle(.green.opacity(0.14)) : AnyShapeStyle(.quaternary.opacity(0.4)))
            Divider()
        }
    }
    private func text(_ n: Int, _ scanning: Bool) -> String {
        if n == 0 { return "Bookmark frequencies where people talk, in AM, FM or SSB, and the receiver can go round them alone, like the memory of a scanner." }
        let these = n == 1 ? "the bookmark" : "the \(n) bookmarks"
        if scanning { return "The receiver goes round \(these) where people talk, and records whoever does. Nothing else is received." }
        if model.plan.onlyMarks { return "Between its other jobs, the receiver listens for voices only at \(these) where people talk." }
        let all = model.bookmarks.all.count
        return (n == all ? (n == 1 ? "This bookmark is" : "These \(n) bookmarks are") : "\(n) of these \(all) bookmarks \(n == 1 ? "is" : "are")") + " where people talk. The receiver can go round them alone, like the memory of a scanner."
    }
}

/// Everything the app can explain, in one place.
struct HowItWorksPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isNarrow) private var isNarrow
    @State private var chosen: String?

    var body: some View {
        let q = model.query.trimmingCharacters(in: .whitespaces).lowercased()
        let groups = HowItWorks.groups.map { g in (name: g.name, all: g.all.filter { h in q.isEmpty || [h.name, h.kind, h.idea, h.more, h.reading].contains { $0.lowercased().contains(q) } }) }.filter { !$0.all.isEmpty }
        let shown = groups.flatMap(\.all).first { $0.name == chosen } ?? groups.first?.all.first
        if let shown {
            HStack(spacing: 0) {
                List(selection: Binding(get: { shown.name }, set: { chosen = $0 ?? chosen })) {
                    ForEach(groups, id: \.name) { g in Section(g.name) { ForEach(g.all, id: \.name) { Text($0.name).lineLimit(1).help($0.name) } } }
                }
                .frame(width: isNarrow ? 190 : 300)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) { Text(shown.name).font(.title.weight(.semibold)); Text(shown.kind).font(.title3).foregroundStyle(.secondary) }
                        Explanation(about: shown).font(.title3)
                    }
                    .padding(isNarrow ? 18 : 28).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(shown.name)
            }
        } else { ContentUnavailableView.search(text: model.query).frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
}

// MARK: How wide there is

extension EnvironmentValues {
    /// Rows put on two lines what doesn't fit beside each other while the column on the right is open.
    @Entry var isNarrow = false
    /// Narrower still, in a small window with that column open: tables leave out what matters least. They need a new `id` then,
    /// because the columns that stay don't take the room by themselves.
    @Entry var isTight = false
}
extension View { func measuresWidth() -> some View { modifier(MeasuresWidth()) } }
private struct MeasuresWidth: ViewModifier {
    @State private var isNarrow = false
    @State private var isTight = false
    func body(content: Content) -> some View {
        content.environment(\.isNarrow, isNarrow).environment(\.isTight, isTight)
            .onGeometryChange(for: Bool.self) { $0.size.width < 760 } action: { isNarrow = $0 }
            .onGeometryChange(for: Bool.self) { $0.size.width < 640 } action: { isTight = $0 }
    }
}

extension Subject {
    var symbol: String {
        switch self {
        case .sensors: "thermometer.medium"
        case .localRadio: Category.radio.symbol
        case .cb: Category.cb.symbol
        case .aircraft: "airplane"
        case .ships: "ferry"
        case .masts: Job.masts.symbol
        case .satellites: Category.satellite.symbol
        case .worldRadio: "globe"
        case .beacons: Category.beacon.symbol
        case .people: "bubble.left.and.bubble.right"
        case .data: "text.bubble"
        case .images: Category.image.symbol
        case .unknown: Category.other.symbol
        }
    }
    var color: Color {
        switch self {
        case .sensors: Job.sensors.color
        case .localRadio, .worldRadio: Category.radio.color
        case .cb: Category.cb.color
        case .aircraft: Category.aircraft.color
        case .ships: Job.ships.color
        case .masts: Job.masts.color
        case .satellites: Category.satellite.color
        case .beacons: Category.beacon.color
        case .people: Category.ham.color
        case .data: Category.digital.color
        case .images: Category.image.color
        case .unknown: Category.other.color
        }
    }
}
