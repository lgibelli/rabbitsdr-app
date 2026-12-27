import SwiftUI

/// The tabs of Settings. The last one open comes back, and a button elsewhere in the app can open a given one.
enum SettingsTab: String { case general, receiver, recordings, transcripts, sound, online }

/// Settings in tabs, as Mac apps have them: one subject each, with what each choice means written under it.
struct SettingsView: View {
    @AppStorage("settingsTab") private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsTab.general)
            ReceiverSettings().tabItem { Label("Receiver", systemImage: "antenna.radiowaves.left.and.right") }.tag(SettingsTab.receiver)
            RecordingSettings().tabItem { Label("Recordings", systemImage: "waveform") }.tag(SettingsTab.recordings)
            TranscriptSettings().tabItem { Label("Transcripts", systemImage: "text.quote") }.tag(SettingsTab.transcripts)
            SoundSettings().tabItem { Label("Sound", systemImage: "speaker.wave.2") }.tag(SettingsTab.sound)
            OnlineSettings().tabItem { Label("Online", systemImage: "network") }.tag(SettingsTab.online)
        }
    }
}

/// Opens Settings on one tab, for a button where the setting is missed, such as "Set My Place".
struct SettingsButton: View {
    let title: String, tab: SettingsTab
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        Button(title) { UserDefaults.standard.set(tab.rawValue, forKey: "settingsTab"); openSettings() }
    }
}

private extension View {
    /// Each tab as tall as it needs, so the window changes size between them as other Mac apps' settings do.
    func settingsPane(height: CGFloat) -> some View { formStyle(.grouped).frame(width: 540, height: height) }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("statusSkin") private var skin = StatusSkin.plain
    @AppStorage("rabbit") private var showsRabbit = true
    var body: some View {
        @Bindable var model = model
        Form {
            Section("Where you are") {
                TextField("Town, locator or degrees", text: $model.typedPlace, prompt: Text("Berlin, JO62QN or 52.5, 13.4"))
                    .onSubmit { Task { await model.findPlace() } }
                PlaceNote()
            }
            Section {
                Picker("Status at the top", selection: $skin) { ForEach(StatusSkin.allCases) { Text($0.title).tag($0) } }
                Toggle("The rabbit beside it", isOn: $showsRabbit)
            } header: { Text("Look") } footer: {
                Text("Each shows what the receiver does, the frequency and how strong the signal is: a bar for every 3 dB above the noise. The amber and the glowing one look like the display of a radio of the nineties, with lights for scanning, busy or stopped and for how it is heard. The rabbit looks around while the receiver scans and hops each time it moves on, puts its ears out when it hears something, and sleeps when the receiver stops. With Reduce Motion on in System Settings, it keeps still.")
            }
        }
        .settingsPane(height: 400)
    }
}

private struct ReceiverSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Receiver", selection: $model.preferredReceiver) {
                    Text("Whichever is plugged in").tag(Receiver?.none)
                    ForEach(Receiver.allCases) { Text($0.rawValue).tag(Receiver?.some($0)) }
                }
            } footer: {
                Text("Only one receiver works at a time. What it takes turns between is chosen in the sidebar: each row has a switch, and Scan above them switches all. Each page says whether the receiver comes there, and can let it stay.")
            }
            Section {
                Picker("After five minutes live", selection: $model.longLive) {
                    Text("Ask, then go back to scanning").tag(AppModel.LongLive.ask)
                    Text("Keep listening").tag(AppModel.LongLive.stay)
                    Text("Go back to scanning").tag(AppModel.LongLive.goBack)
                }
            } header: { Text("Listening live") } footer: {
                Text(model.longLive == .ask && model.staysLiveToday ? "Today it keeps listening, as you chose. Tomorrow it asks again." : "While you listen live, the receiver picks up nothing else. After five minutes it can say so and go back to scanning a minute later, unless you keep listening.")
            }
            Section {
                Toggle("Receive the newest map four times a day", isOn: $model.watchesMaps)
            } header: { Text("Weather maps") } footer: {
                Text("The German weather service sends maps to ships by short-wave fax. The app takes the one with highs, lows and fronts over the North Atlantic and Europe, at \(WeatherMaps.mainTimes.map { $0.formatted(date: .omitted, time: .shortened) }.formatted()). Each takes twenty minutes, and nothing else is received meanwhile. While you use the receiver for something else, or a page keeps it, the map has to wait. It comes only if Satellites is switched on in the sidebar.")
            }
            DecoderSettings()
        }
        .settingsPane(height: 640)
    }
}

/// Where a decoder outside the app listens, and what it gets.
private struct DecoderSettings: View {
    @Environment(AppModel.self) private var model
    static let how = URL(string: "https://github.com/lgibelli/rabbitsdr-app/blob/main/docs/outside-decoders.md")!
    private func number(_ get: @escaping (OutsideDecoder) -> Double, _ range: ClosedRange<Double>, _ set: @escaping (inout OutsideDecoder, Double) -> Void) -> Binding<Double> {
        Binding { get(model.handover.decoder) } set: { v in if range.contains(v) { set(&model.handover.decoder, v) } }
    }
    var body: some View {
        Section {
            TextField("Frequency in MHz", value: number({ $0.hz / 1e6 }, 0.2...1_700) { $0.hz = ($1 * 1e6).rounded() }, format: .number.precision(.fractionLength(0...6)).grouping(.never))
            TextField("Width in kHz", value: number({ $0.width / 1_000 }, (OutsideDecoder.widths.lowerBound / 1_000)...(OutsideDecoder.widths.upperBound / 1_000)) { $0.width = $1 * 1_000 }, format: .number.precision(.fractionLength(0...3)).grouping(.never))
            TextField("Port", value: number({ Double($0.port) }, 1_024...65_535) { $0.port = UInt16($1) }, format: .number.precision(.fractionLength(0)).grouping(.never))
        } header: { Text("Your own decoder") } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("A program that you run beside the app can read what the app can’t. The app sends it what the receiver hears around this frequency and shows what it answers. It connects only to this Mac, and it never fetches or starts a program. You hand the receiver over on the page MeshCore, under Messages and data.")
                Link("How such a program talks with the app", destination: Self.how)
            }
        }
    }
}

private struct RecordingSettings: View {
    @Environment(AppModel.self) private var model
    @State private var sizes = (saved: 0, other: 0)
    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Record conversations and write down what is said", isOn: Binding(get: { model.recordingChoice == true }, set: { model.chooseRecording($0) }))
            } header: { Text("Conversations") } footer: {
                Text("Off, nothing of a conversation is kept: not the patrol’s recordings, not the last minute of a signal where people talk, not what you listen to live. Broadcasts, beacons, messages and pictures are kept either way. Check the law where you are.")
            }
            Section {
                Stepper(value: $model.keepDays, in: 1...90) { Text("Delete recordings after \(model.keepDays) \(model.keepDays == 1 ? "day" : "days")") }.help("A new number counts once it has stayed for ten seconds.")
                LabeledContent("Library") {
                    HStack {
                        Text(size(sizes.saved)).monospacedDigit()
                        Button("Show in Finder") { model.showLibrary() }
                    }
                }
                LabeledContent("Other recordings") { Text(size(sizes.other)).monospacedDigit() }
            } header: { Text("Keeping") } footer: {
                Text("Recordings saved to the library are never deleted automatically. FT8, FT4, JS8, WSPR, PSK31, RTTY, Olivia, MFSK, THOR, DominoEX, FSQ, MT63, Throb, packet radio, ACARS, teletype and MeshCore are kept as text for \(AppModel.messageDays) days, because they take almost no room. The lines in the diary, also those about planes and ships, are deleted after the same time as the recordings. Cars are never saved.")
            }
        }
        .settingsPane(height: 400)
        .onAppear { sizes = model.sizes() }
    }
    private func size(_ bytes: Int) -> String { bytes.formatted(.byteCount(style: .file)) }
}

private struct TranscriptSettings: View {
    var body: some View {
        Form { Section { SpeechSettings() } }
            .settingsPane(height: 380)
    }
}

private struct SoundSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Noise filter", selection: $model.filtering) { ForEach(VoiceFilter.Use.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Noise to take away", selection: $model.filterStrength) { ForEach(VoiceFilter.Strength.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).disabled(model.filtering == .off)
            } footer: {
                Text("Automatic cleans up voices and leaves music, Morse code and data alone. Recordings are stored unfiltered, so you can change this at any time. With some noise left, voices sound more natural.")
            }
            Section {
                LabeledContent("Volume") { Slider(value: $model.volume, in: 0...1).frame(width: 200) }
                let n = model.habits.all.count
                LabeledContent("Each frequency") {
                    HStack {
                        Text(n == 0 ? "None has its own settings yet" : "\(n) \(n == 1 ? "has" : "have") settings of \(n == 1 ? "its" : "their") own")
                        if n > 0 { Button("Forget Them") { model.forgetHabits() } }
                    }
                }
            } footer: {
                Text("What you change beside a signal, such as its volume or filter, is remembered for that frequency.")
            }
        }
        .settingsPane(height: 320)
    }
}

/// Everything that goes online, in one place, so that it's easy to see and to switch off.
private struct OnlineSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Text("What the receiver picks up stays on this Mac. The app goes online for the map pictures from OpenStreetMap while a map is open, for what is switched on below, and to find your town in Apple’s maps when you press Find under General. Links open in your browser only when you click them.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Link("Privacy Policy", destination: SplashCard.privacy)
            }
            Section {
                Toggle("Look up the planes you open", isOn: $model.looksUpPlanes)
            } header: { Text("Planes") } footer: {
                Text("The receiver hears a plane’s number, call sign, position, height and speed. Its type, registration, owner, route and a photo come from adsbdb.com, adsb.lol and Planespotters.net, only for the plane you open, and are kept for an hour. These sites learn which plane you looked at and your internet address. Since the plane is near you, that tells them roughly where you are.")
            }
            Section {
                Toggle("Get fresh lists once a day", isOn: $model.getsLists)
            } header: { Text("Satellites, beacons and famous signals") } footer: {
                Text("The orbits of satellites change from day to day, and other lists now and then: which satellites work, where the beacons for aircraft are, and when famous stations are on the air. The app gets them from rabbitsdr.com, or the orbits from celestrak.org if that doesn’t answer. It sends nothing about you or what you receive. New beacons count from the next start on.")
            }
        }
        .settingsPane(height: 505)
    }
}

/// What the place typed in Settings counts as, and whether a town still has to be looked up.
private struct PlaceNote: View {
    @Environment(AppModel.self) private var model
    private let use = "For the times when satellites pass, and for how far planes, ships and stations are from you."

    var body: some View {
        let typed = model.typedPlace.trimmingCharacters(in: .whitespaces)
        Group {
            if typed.isEmpty, let city = model.place?.name {
                Text("Distances and the times when satellites pass are worked out for \(city), the city of your time zone. Type your town, locator or latitude and longitude, and they are worked out for you.")
            } else if Globe(typed) != nil {
                Text("\(use) It stays on this Mac.")
            } else if let f = model.foundPlace, f.fits(typed) {
                Text("**\(f.about)**, at \(String(format: "%.2f, %.2f", f.latitude, f.longitude)). \(use) It stays on this Mac. Not the right one? Add the country.")
            } else {
                switch model.placeSearch {
                case .searching:
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Asking Apple’s maps where it is…") }
                case .notFound:
                    Text("Apple’s maps don’t know “\(typed)”. Add the country, or type a locator such as JO62QN, or latitude and longitude such as 52.5, 13.4.").foregroundStyle(.red)
                case .failed:
                    Text("Apple’s maps didn’t answer. Is this Mac online? A locator or latitude and longitude work without a connection.").foregroundStyle(.red)
                case .idle:
                    HStack(alignment: .firstTextBaseline) {
                        Text("Press Return or Find to look it up in Apple’s maps. macOS sends what you typed to Apple, nothing else, and the place found stays on this Mac.")
                        Spacer()
                        Button("Find") { Task { await model.findPlace() } }
                    }
                }
            }
        }
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
