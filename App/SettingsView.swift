import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var sizes = (saved: 0, other: 0)
    @AppStorage("statusSkin") private var skin = StatusSkin.plain

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Receiver") {
                Text("What it takes turns between is lit in the sidebar. Each row has a switch: off, the receiver leaves it out and the row fades. Each page says whether the receiver comes there, and can let it stay.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Picker("After five minutes live", selection: $model.longLive) {
                    Text("Ask, then go back to scanning").tag(AppModel.LongLive.ask)
                    Text("Keep listening").tag(AppModel.LongLive.stay)
                    Text("Go back to scanning").tag(AppModel.LongLive.goBack)
                }
                Text(model.longLive == .ask && model.staysLiveToday ? "Today it keeps listening, as you chose. Tomorrow it asks again." : "While you listen live, the receiver picks up nothing else. After five minutes it can say so and go back to scanning a minute later, unless you keep listening.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Look") {
                Picker("Status at the top", selection: $skin) { ForEach(StatusSkin.allCases) { Text($0.title).tag($0) } }
                Text("Each shows what the receiver does, the frequency and how strong the signal is: a bar for every 3 dB above the noise. The amber and the glowing one look like the display of a radio of the nineties, with lights for scanning, busy or stopped and for how it is heard.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Recordings") {
                Toggle("Record conversations and write down what is said", isOn: Binding(get: { model.recordingChoice == true }, set: { model.chooseRecording($0) }))
                Text("Off, nothing of a conversation is kept: not the patrol’s recordings, not the last minute of a signal where people talk, not what you listen to live. Broadcasts, beacons, messages and pictures are kept either way. Check the law where you are.").font(.callout).foregroundStyle(.secondary)
                Stepper(value: $model.keepDays, in: 1...90) { Text("Delete after \(model.keepDays) \(model.keepDays == 1 ? "day" : "days")") }
                Text("Recordings saved to the library are never deleted automatically. The library uses \(size(sizes.saved)), everything else \(size(sizes.other)).").font(.callout).foregroundStyle(.secondary)
                Text("FT8, FT4, WSPR, PSK31, RTTY, packet radio, ACARS and teletype are kept as text for \(AppModel.messageDays) days, because they take almost no room. The lines in the diary, also those about planes and ships, are deleted after the same time as the recordings. Cars are never saved.").font(.callout).foregroundStyle(.secondary)
                Button("Show Library in Finder") { model.showLibrary() }
            }
            Section("Transcripts") { SpeechSettings() }
            Section("Where you are") {
                TextField("Town, locator or degrees", text: $model.typedPlace, prompt: Text("Berlin, JO62QN or 52.5, 13.4"))
                    .onSubmit { Task { await model.findPlace() } }
                PlaceNote()
            }
            Section("Weather maps") {
                Toggle("Receive the newest map four times a day", isOn: $model.watchesMaps)
                Text("The German weather service sends maps to ships by short-wave fax. The app takes the one with highs, lows and fronts over the North Atlantic and Europe, at \(WeatherMaps.mainTimes.map { $0.formatted(date: .omitted, time: .shortened) }.formatted()). Each takes twenty minutes, and nothing else is received meanwhile. While you use the receiver for something else, or a page keeps it, the map has to wait. It comes only if Satellites and pictures are switched on in the receiver’s plan.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Planes") {
                Toggle("Look up the planes you open", isOn: $model.looksUpPlanes)
                Text("The receiver hears a plane’s number, call sign, position, height and speed. Its type, registration, owner, route and a photo come from adsbdb.com, adsb.lol and Planespotters.net, only for the plane you open, and are kept for an hour. These sites learn which plane you looked at and your internet address. Since the plane is near you, that tells them roughly where you are.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Fresh lists") {
                Toggle("Get them once a day", isOn: $model.getsLists)
                Text("The orbits of satellites change from day to day, and other lists now and then: which satellites work, where the beacons for aircraft are, and when famous stations are on the air. The app gets them from sdrspy.com, or the orbits from celestrak.org if that doesn’t answer. It sends nothing about you or what you receive. New beacons count from the next start on.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Sound") {
                Picker("Noise filter", selection: $model.filtering) { ForEach(VoiceFilter.Use.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Noise to take away", selection: $model.filterStrength) { ForEach(VoiceFilter.Strength.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).disabled(model.filtering == .off)
                Text("Automatic cleans up voices and leaves music, Morse code and data alone. Recordings are stored unfiltered, so you can change this at any time. With some noise left, voices sound more natural.").font(.callout).foregroundStyle(.secondary)
                LabeledContent("Volume") { Slider(value: $model.volume, in: 0...1).frame(width: 200) }
                let n = model.habits.all.count
                HStack {
                    Text(n == 0 ? "What you change beside a signal is remembered for that frequency." : "\(n) \(n == 1 ? "frequency has" : "frequencies have") settings of \(n == 1 ? "its" : "their") own.").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    if n > 0 { Button("Forget Them") { model.forgetHabits() } }
                }
            }
        }
        .formStyle(.grouped).frame(width: 520, height: 640)
        .onAppear { sizes = model.sizes() }
    }
    private func size(_ bytes: Int) -> String { bytes.formatted(.byteCount(style: .file)) }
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
