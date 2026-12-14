import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var sizes = (saved: 0, other: 0)

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Recordings") {
                Stepper(value: $model.keepDays, in: 1...90) { Text("Delete after \(model.keepDays) \(model.keepDays == 1 ? "day" : "days")") }
                Text("Recordings saved to the library are never deleted automatically. The library uses \(size(sizes.saved)), everything else \(size(sizes.other)).").font(.callout).foregroundStyle(.secondary)
                Text("FT8, FT4, WSPR, PSK31, RTTY, packet radio, ACARS and teletype are kept as text only, and deleted after the same time. So are the lines in the diary, also those about planes and ships. Cars are never saved.").font(.callout).foregroundStyle(.secondary)
                Button("Show Library in Finder") { model.showLibrary() }
            }
            Section("Conversations") {
                Toggle("Record whenever somebody talks", isOn: $model.plan.isOn)
                ForEach(ChatterPlan.Place.allCases) { p in
                    Toggle(p.rawValue, isOn: Binding(get: { model.plan.places.contains(p) }, set: { if $0 { model.plan.places.insert(p) } else { model.plan.places.remove(p) } })).disabled(!model.plan.isOn)
                }
                Toggle("Stay until a conversation is over", isOn: $model.plan.staysUntilOver).disabled(!model.plan.isOn)
                Text("It waits half a minute or more for an answer on the ham bands, some seconds elsewhere, and records everything, however long it takes. Meanwhile nothing else is received. Switched off, it moves on after a short silence, and after three minutes at the latest.").font(.callout).foregroundStyle(.secondary)
                Text("The receiver hears 0.6 MHz at a time. The fewer places you choose, the less it misses.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Transcripts") { SpeechSettings() }
            Section("Weather satellites") {
                Toggle("Receive their pictures when they pass", isOn: $model.watchesSatellites)
                TextField("Where you are", text: $model.typedPlace, prompt: Text("JO62QN or 52.5, 13.4"))
                Group {
                    if !model.typedPlace.isEmpty, Globe(model.typedPlace) == nil { Text("Type a locator such as JO62QN, or latitude and longitude such as 52.5, 13.4.").foregroundStyle(.red) }
                    else if model.typedPlace.isEmpty, let city = model.place?.name { Text("Pass times are worked out for \(city), the city of your time zone. With your own place they are exact, and so are the distances to planes and ships.") }
                    else { Text("For the times of the passes, and for how far planes and ships are from you. It stays on this Mac.") }
                }.font(.callout).foregroundStyle(.secondary)
                Text("The app looks for them about once a minute, but not while you listen to a frequency or to the sensors. During a pass, up to a quarter of an hour, nothing else is received. Keep the antenna away from the Mac's power adapter, which can make noise on the satellites' frequency. With the Airspy, one processor core is kept busy as well, because that can make the adapter quieter.").font(.callout).foregroundStyle(.secondary)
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
                    Text(n == 0 ? "What you change in the player is remembered for that frequency." : "\(n) \(n == 1 ? "frequency has" : "frequencies have") settings of \(n == 1 ? "its" : "their") own, made in the player.").font(.callout).foregroundStyle(.secondary)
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
