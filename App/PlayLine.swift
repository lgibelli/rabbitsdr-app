import SwiftUI

/// Where the pointer drags the line to, for the time beside it.
final class PlayDrag { var to: Double? }

/// Draws itself when something in it has changed. In SwiftUI each step of what follows a recording made the whole window work out
/// its layout again, and that kept its thread busy for as long as something played.
class SelfDrawingView: NSView {
    private var clock: Timer?
    var pace: TimeInterval { 0.05 }
    /// Asked at that pace.
    var isOutOfDate: Bool { false }
    override var isFlipped: Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        clock?.invalidate(); clock = nil
        guard window != nil else { return }
        let t = Timer(timeInterval: pace, repeats: true) { [weak self] _ in MainActor.assumeIsolated { if let self, self.isOutOfDate { self.needsDisplay = true } } }
        t.tolerance = pace / 5
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }
}

/// The shape of a recording with the place that is being heard.
struct PlayLine: NSViewRepresentable {
    let outline: [Float], seconds: Double, color: Color, drag: PlayDrag
    let place: () -> Double, go: (Double) -> Void

    func makeNSView(context: Context) -> PlayLineView { PlayLineView() }
    func updateNSView(_ v: PlayLineView, context: Context) {
        v.outline = outline; v.seconds = seconds; v.color = NSColor(color); v.drag = drag; v.place = place; v.go = go
        v.needsDisplay = true
    }
}

final class PlayLineView: SelfDrawingView {
    var outline: [Float] = [], seconds = 0.0, color = NSColor.controlAccentColor, drag = PlayDrag()
    var place: () -> Double = { 0 }, go: (Double) -> Void = { _ in }
    private var drawn = -1.0
    private var at: Double { drag.to ?? min(1, max(0, place())) }
    /// In a long recording it takes seconds until the line is half a point further.
    override var isOutOfDate: Bool { abs(at - drawn) * bounds.width >= 0.5 }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); toolTip = "Click to play from there" }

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
    override func mouseDown(with e: NSEvent) { drag.to = spot(e); needsDisplay = true }
    override func mouseDragged(with e: NSEvent) { drag.to = spot(e); needsDisplay = true }
    override func mouseUp(with e: NSEvent) { go(spot(e)); drag.to = nil; needsDisplay = true }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { "Position" }
    override func accessibilityValue() -> Any? { "\(Int(at * seconds)) of \(Int(seconds)) seconds" }
    override func accessibilityPerformIncrement() -> Bool { go(max(0, min(0.99, place() + 0.05))); return true }
    override func accessibilityPerformDecrement() -> Bool { go(max(0, min(0.99, place() - 0.05))); return true }
}

/// The time that has been played. It takes the place of a hidden text as wide as the longest time.
struct PlayTime: NSViewRepresentable {
    let text: () -> String
    func makeNSView(context: Context) -> PlayTimeView { PlayTimeView() }
    func updateNSView(_ v: PlayTimeView, context: Context) { v.text = text; v.needsDisplay = true }
}

final class PlayTimeView: SelfDrawingView {
    var text: () -> String = { "" }
    private var drawn = ""
    override var pace: TimeInterval { 0.1 }
    override var isOutOfDate: Bool { text() != drawn }
    override func draw(_ dirty: NSRect) {
        drawn = text()
        let t = NSAttributedString(string: drawn, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor])
        t.draw(at: NSPoint(x: 0, y: (bounds.height - t.size().height) / 2))
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { text() }
}
