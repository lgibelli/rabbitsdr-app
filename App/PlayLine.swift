import SwiftUI

/// The shape of a recording with the place that is being heard. It draws itself, twenty times a second. In SwiftUI each of those
/// steps made the whole window work out its layout again, and that kept a processor core busy for as long as something played.
struct PlayLine: NSViewRepresentable {
    let outline: [Float], seconds: Double, color: Color
    let place: () -> Double, go: (Double) -> Void

    func makeNSView(context: Context) -> PlayLineView { PlayLineView() }
    func updateNSView(_ v: PlayLineView, context: Context) {
        v.outline = outline; v.seconds = seconds; v.color = NSColor(color); v.place = place; v.go = go
        v.needsDisplay = true
    }
}

final class PlayLineView: NSView {
    var outline: [Float] = [], seconds = 0.0, color = NSColor.controlAccentColor
    var place: () -> Double = { 0 }, go: (Double) -> Void = { _ in }
    private var drag: Double?, clock: Timer?, drawn = -1.0
    private var at: Double { drag ?? min(1, max(0, place())) }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        clock?.invalidate(); clock = nil
        guard window != nil else { return }
        toolTip = "Click to play from there"
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { if let self, self.at != self.drawn { self.needsDisplay = true } } }
        t.tolerance = 0.01
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }

    override func draw(_ dirty: NSRect) {
        let size = bounds.size, now = at
        drawn = now
        let bars = Outline.fit(outline, Int(size.width / 4)), wide = size.width / Double(max(1, bars.count)), middle = size.height / 2
        for (k, v) in bars.enumerated() {
            let h = max(2, Double(v) * size.height), x = Double(k) * wide
            ((x + wide / 2) / size.width <= now ? color : .secondaryLabelColor.withAlphaComponent(0.35)).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: middle - h / 2, width: max(1, wide - 1.5), height: h), xRadius: 1, yRadius: 1).fill()
        }
        NSColor.labelColor.setFill()
        NSRect(x: min(size.width - 2, now * size.width), y: 0, width: 2, height: size.height).fill()
    }

    // MARK: Going to another place

    private func spot(_ e: NSEvent) -> Double { max(0, min(1, convert(e.locationInWindow, from: nil).x / max(1, bounds.width))) }
    override func mouseDown(with e: NSEvent) { drag = spot(e); needsDisplay = true }
    override func mouseDragged(with e: NSEvent) { drag = spot(e); needsDisplay = true }
    override func mouseUp(with e: NSEvent) { go(spot(e)); drag = nil; needsDisplay = true }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { "Position" }
    override func accessibilityValue() -> Any? { "\(Int(at * seconds)) of \(Int(seconds)) seconds" }
    override func accessibilityPerformIncrement() -> Bool { go(max(0, min(0.99, place() + 0.05))); return true }
    override func accessibilityPerformDecrement() -> Bool { go(max(0, min(0.99, place() - 0.05))); return true }
}
