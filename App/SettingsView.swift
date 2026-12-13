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
                Text("FT8 and FT4 are kept as text only. Text read from them and from other digital modes is deleted after the same time.").font(.callout).foregroundStyle(.secondary)
                Button("Show Library in Finder") { model.showLibrary() }
            }
            Section("Conversations") {
                Toggle("Record whenever somebody talks", isOn: $model.plan.isOn)
                ForEach(ChatterPlan.Place.allCases) { p in
                    Toggle(p.rawValue, isOn: Binding(get: { model.plan.places.contains(p) }, set: { if $0 { model.plan.places.insert(p) } else { model.plan.places.remove(p) } })).disabled(!model.plan.isOn)
                }
                Text("The receiver hears 0.6 MHz at a time. The fewer places you choose, the less it misses.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Weather satellites") {
                Toggle("Receive their pictures when they pass", isOn: $model.watchesSatellites)
                Text("It looks for them every 40 seconds. During a pass, up to a quarter of an hour, nothing else is received, and one processor core is kept busy: an idle Mac can make noise on the satellites' frequency.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Sound") {
                Picker("Noise filter", selection: $model.filtering) { ForEach(AppModel.Filtering.allCases) { Text($0.rawValue).tag($0) } }
                Text("Automatic cleans up voices and leaves music, Morse code and data alone. Recordings are stored unfiltered, so you can switch it at any time.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Skipped frequencies") { SkippedList() }
        }
        .formStyle(.grouped).frame(width: 520, height: 640)
        .onAppear { sizes = model.sizes() }
    }
    private func size(_ bytes: Int) -> String { bytes.formatted(.byteCount(style: .file)) }
}
