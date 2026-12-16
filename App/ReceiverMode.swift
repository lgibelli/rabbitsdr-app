import SwiftUI

/// Whether the receiver goes round the bands by itself or stays where somebody tuned it. The two must look different at a
/// glance: scanning is green and moving, listening live is red and still, like the light of a studio that is on air.
enum ReceiverMode: Equatable {
    case off, paused, scanning
    /// The frequency and how it's heard, such as "145.65 MHz Narrow FM".
    case live(String)
}

struct ReceiverModeBadge: View {
    let mode: ReceiverMode
    /// Off where the frequency is shown beside it anyway.
    var showsTuned = true

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).symbolEffect(.variableColor.iterative.dimInactiveLayers, isActive: mode == .scanning)
            Text(title).fontWeight(.semibold)
            if showsTuned, case .live(let tuned) = mode { Text(tuned).monospacedDigit() }
        }
        .font(.callout)
        .foregroundStyle(isLive ? AnyShapeStyle(.white) : AnyShapeStyle(color))
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(isLive ? AnyShapeStyle(color) : AnyShapeStyle(color.opacity(0.16)), in: .capsule)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private var isLive: Bool { if case .live = mode { true } else { false } }
    private var title: String {
        switch mode {
        case .off: "Off"
        case .paused: "Paused"
        case .scanning: "Scanning"
        case .live: "Live"
        }
    }
    private var symbol: String {
        switch mode {
        case .off: "power"
        case .paused: "pause.fill"
        case .scanning: "antenna.radiowaves.left.and.right"
        case .live: "speaker.wave.2.fill"
        }
    }
    private var color: Color {
        switch mode {
        case .off: .secondary
        case .paused: .orange
        case .scanning: .green
        case .live: .red
        }
    }
}
