import SwiftUI

/// Wireless thermometers within range: what they say and how strongly they arrive.
struct SensorsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            controls.padding(16)
            Divider()
            if model.sensors.isEmpty, model.strangers.isEmpty {
                ContentUnavailableView(model.listeningForSensors ? "Waiting for a transmission" : "No thermometers yet", systemImage: "thermometer.medium",
                                       description: Text(model.listeningForSensors ? "Most send every 30 to 60 seconds." : "Start listening to find them."))
            } else { list }
        }
    }

    @ViewBuilder private var controls: some View {
        @Bindable var model = model
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Wireless thermometers and weather sensors send short messages at 433.92 MHz.")
                if model.hasSensorReceiver { Text("Your RTL-SDR listens for them all the time, while the Airspy does the rest.").foregroundStyle(.secondary) }
                else if !model.isDemo, model.receiver == .airspy {
                    Text("The Airspy HF+ can’t tune there by itself. It needs an RTL-SDR beside it, or a converter between the antenna and the receiver.").foregroundStyle(.secondary)
                    HStack {
                        Text("My converter moves 433.92 MHz to")
                        TextField("MHz", value: $model.converted, format: .number.precision(.fractionLength(0...4)).grouping(.never))
                            .frame(width: 90).multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder).disabled(model.listeningForSensors)
                        Text("MHz")
                        if model.converted > 0, !model.canReachSensors { Text("The receiver can’t hear that.").foregroundStyle(.red) }
                    }
                }
            }
            Spacer()
            if model.hasSensorReceiver { EmptyView() }
            else if model.listeningForSensors { Button("Stop Listening") { model.stopSensors() } }
            else { Button("Listen") { model.startSensors() }.buttonStyle(.borderedProminent).disabled(!model.running || !model.canReachSensors) }
        }
    }

    private var list: some View {
        // Not a List: that keeps its scroll position when a stronger sensor moves to the top, hiding it.
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.sensors.sorted { ($0.strengths.last ?? 0) > ($1.strengths.last ?? 0) }) { s in
                    SensorRow(sensor: s)
                    Divider()
                }
                if !model.sensors.isEmpty {
                    Text("The bars show the last transmissions. Move the antenna and watch them grow or shrink. Walls and reflections change the strength too, so it can’t be turned into a distance.")
                        .font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
                }
                if !model.strangers.isEmpty {
                    Text("Formats this app doesn’t know").font(.headline).padding(.top, 12)
                    ForEach(model.strangers.sorted { $0.lastSeen > $1.lastSeen }) { s in
                        StrangerRow(stranger: s)
                        Divider()
                    }
                }
            }
            .padding(.horizontal, 16)
            .animation(.default, value: model.sensors.map(\.strengths.last))
        }
    }
}

private struct StrangerRow: View {
    let stranger: Stranger

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(stranger.timing)
                Spacer()
                Text("\(Int(stranger.snr)) dB").monospacedDigit()
                Text(stranger.times == 1 ? "once" : "\(stranger.times) times").foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
                Text(ago(stranger.lastSeen)).foregroundStyle(.secondary).frame(width: 92, alignment: .trailing)
            }
            if !stranger.bits.isEmpty { Text(stranger.bits).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .padding(.vertical, 8)
    }
}

private struct SensorRow: View {
    let sensor: Sensor

    var body: some View {
        let r = sensor.reading
        HStack(spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(r.temperature, format: .number.precision(.fractionLength(1))).font(.largeTitle.weight(.semibold)).monospacedDigit()
                Text("°C").font(.title3).foregroundStyle(.secondary)
            }
            .frame(width: 112, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.model).font(.headline)
                Text(details(r)).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(sensor.strengths.enumerated()), id: \.offset) { i, v in
                    RoundedRectangle(cornerRadius: 1.5).fill(i == sensor.strengths.count - 1 ? Color.accentColor : Color.secondary.opacity(0.5))
                        .frame(width: 6, height: max(3, CGFloat(min(50, v)) / 50 * 34))
                }
            }
            .frame(height: 34, alignment: .bottom).accessibilityHidden(true)
            Text("\(Int(sensor.strengths.last ?? 0)) dB").monospacedDigit().frame(width: 52, alignment: .trailing).help("Strength above the noise")
            Text(ago(sensor.lastSeen)).foregroundStyle(.secondary).frame(width: 92, alignment: .trailing)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func details(_ r: Reading) -> String {
        var parts: [String] = []
        if let h = r.humidity { parts.append("\(h) % humidity") }
        if let c = r.channel { parts.append("channel \(c)") }
        parts.append("ID \(r.id)")
        if r.batteryLow == true { parts.append("battery low") }
        return parts.joined(separator: ", ")
    }
}
