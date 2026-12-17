import SwiftUI

/// The rabbit of the icon, whose ears are telescopic antennas. It is the icon cut into pieces (scripts/rabbit-pieces.swift),
/// so that it can move: it looks left and right while the receiver scans and hops each time it moves on, puts its ears
/// all the way out when a signal is heard, puts headphones on to play a recording, and sleeps when the receiver stops.
/// Only the eyes, the waves and the headphones are drawn here.
struct RabbitView: View {
    enum Mood: Equatable { case scan, caught, live, playback, stop }
    var mood: Mood
    /// The frequency the receiver is on: each new one is a hop.
    var dial: Double? = nil
    /// The waves that come off the tips.
    var wave = Color.accentColor
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var from = Pose.of(.scan)
    @State private var changed = Date.distantPast
    @State private var hopped = Date.distantPast
    @State private var asleep = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: still || asleep)) { t in
            Canvas { c, size in draw(&c, size, at: t.date) }
        }
        .aspectRatio(1, contentMode: .fit)
        .onChange(of: mood) { old, new in
            let now = Date()
            from = pose(of: old, at: now); changed = now
            if new == .caught { hopped = now }
        }
        .onChange(of: dial) { if mood == .scan, Date().timeIntervalSince(hopped) > 1.5 { hopped = Date() } }
        // Once asleep it keeps still, and nothing has to be drawn again.
        .task(id: mood) { asleep = false; if mood == .stop { try? await Task.sleep(for: .seconds(1)); asleep = !Task.isCancelled } }
        .accessibilityElement().accessibilityLabel(label)
    }

    private var label: String {
        switch mood {
        case .scan: "The rabbit looks around while the receiver scans"
        case .caught: "The rabbit has its ears out: a signal is being received"
        case .live: "The rabbit listens with its ears out"
        case .playback: "The rabbit listens to a recording with headphones on"
        case .stop: "The rabbit sleeps: the receiver is stopped"
        }
    }

    // MARK: How it stands

    /// What a mood does with the ears and eyes. The ears lean in degrees, outward when negative; the two upper sections slide
    /// down into the lower ones by so many pixels of the 1024 square of the icon.
    struct Pose {
        var lean = 0.0, middle = 0.0, top = 0.0, lit = 0.0, waves = 0.0, wide = 0.0, shut = 0.0, phones = 0.0
        static func of(_ m: Mood) -> Pose {
            switch m {
            case .scan: Pose(top: 70, waves: 1)
            case .caught: Pose(lean: 6, lit: 1, waves: 1, wide: 1)
            case .live: Pose(lean: 4, lit: 0.8, waves: 1)
            case .playback: Pose(lean: -4, top: 70, phones: 1)
            case .stop: Pose(lean: -30, middle: 100, top: 85, shut: 1)
            }
        }
        /// Part of the way from `a` to `b`: the ears overshoot a little, as a spring would, the rest fades.
        static func mix(_ a: Pose, _ b: Pose, _ f: Double) -> Pose {
            let s = 1 + 2.2 * pow(f - 1, 3) + 1.2 * pow(f - 1, 2), e = f * f * (3 - 2 * f)
            func m(_ x: Double, _ y: Double, _ k: Double) -> Double { x + (y - x) * k }
            return Pose(lean: m(a.lean, b.lean, s), middle: m(a.middle, b.middle, s), top: m(a.top, b.top, s),
                        lit: m(a.lit, b.lit, e), waves: m(a.waves, b.waves, e), wide: m(a.wide, b.wide, e), shut: m(a.shut, b.shut, e), phones: m(a.phones, b.phones, e))
        }
    }

    private func pose(of m: Mood, at now: Date) -> Pose {
        if still { return .of(m) }
        let f = min(1, now.timeIntervalSince(changed) / 0.5)
        return .mix(from, .of(m), f)
    }

    // MARK: The pieces, where they are in the 1024 square of the icon

    private struct Piece { let image: NSImage; let rect: CGRect }
    private struct Ear { let lower, middle, top: Piece; let base, ball: CGPoint; let axis: CGVector; let side: Double }
    private static func piece(_ name: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Piece {
        Piece(image: NSImage(named: "rabbit-\(name)") ?? NSImage(), rect: CGRect(x: x, y: y, width: w, height: h))
    }
    private static let head = piece("head", 204, 520, 610, 504)
    private static let ears = [
        Ear(lower: piece("earl1", 340, 382, 154, 258), middle: piece("earl2", 310, 282, 86, 122), top: piece("earl3", 244, 122, 102, 174),
            base: CGPoint(x: 432.75, y: 560), ball: CGPoint(x: 284.5, y: 163.5), axis: CGVector(dx: -0.3511, dy: -0.9363), side: 1),
        Ear(lower: piece("earr1", 528, 382, 158, 258), middle: piece("earr2", 626, 282, 90, 122), top: piece("earr3", 674, 122, 106, 174),
            base: CGPoint(x: 589.25, y: 560), ball: CGPoint(x: 737.5, y: 163.5), axis: CGVector(dx: 0.3511, dy: -0.9363), side: -1),
    ]
    /// The ground and the waves of the icon.
    static let blue = Color(red: 0, green: 0.16, blue: 0.93)
    static let cream = Color(red: 0.95, green: 0.93, blue: 0.9)
    private static let ink = Color(red: 0.12, green: 0.12, blue: 0.12)
    private static let amber = Color(red: 1, green: 0.78, blue: 0.24)
    /// The nose's colour, for the headphones.
    private static let coral = Color(red: 0.98, green: 0.44, blue: 0.39)

    // MARK: Drawing

    private func draw(_ c: inout GraphicsContext, _ size: CGSize, at now: Date) {
        let p = pose(of: mood, at: now), t = now.timeIntervalSinceReferenceDate
        // While scanning it looks left, then right, every ten seconds, and the ears lean the same way.
        var look = mood == .live ? 0.9 : 0
        if mood == .scan, !still {
            let k = t.truncatingRemainder(dividingBy: 10) / 10
            func ease(_ x: Double) -> Double { let x = min(1, max(0, x)); return x * x * (3 - 2 * x) }
            look = k < 0.15 ? -1 : k < 0.35 ? -1 + 2 * ease((k - 0.15) / 0.2) : k < 0.65 ? 1 : k < 0.85 ? 1 - 2 * ease((k - 0.65) / 0.2) : -1
            look *= min(1, now.timeIntervalSince(changed) / 0.5)
        }
        let since = now.timeIntervalSince(hopped)
        let hop = still || since > 0.35 ? 0 : sin(.pi * since / 0.35) * (mood == .caught ? 70 : 40)
        let period = mood == .caught ? 1.1 : mood == .playback ? 0.9 : 2.6
        // The waves of the icon stay while it scans; when something is heard they pulse, slowly while listening live.
        func pulse(_ shift: Double) -> Double {
            if still || mood == .scan { return 1 }
            let k = (t / period - shift).truncatingRemainder(dividingBy: 1)
            return k < 0.3 ? k / 0.3 : 1 - (k - 0.3) / 0.7
        }
        let glow = still ? p.lit : p.lit * (mood == .caught ? 0.55 + 0.45 * (0.5 + 0.5 * sin(2 * .pi * t / period)) : 0.8)

        // The square shown: the rabbit and its waves, with the head down to the bottom edge.
        let k = size.width / 984
        c.scaleBy(x: k, y: k); c.translateBy(x: -20, y: -40 - hop)
        // With headphones on it sways a little to what it hears.
        if p.phones > 0.01, !still {
            c.translateBy(x: 512, y: 1_000); c.rotate(by: .degrees(3 * p.phones * sin(2 * .pi * t / 1.8))); c.translateBy(x: -512, y: -1_000)
        }

        for ear in Self.ears {
            var e = c
            e.translateBy(x: ear.base.x, y: ear.base.y)
            e.rotate(by: .degrees(ear.side * p.lean + 4 * look))
            e.translateBy(x: -ear.base.x, y: -ear.base.y)
            let up = p.middle + p.top
            let ball = CGPoint(x: ear.ball.x - ear.axis.dx * up, y: ear.ball.y - ear.axis.dy * up)
            if glow > 0.01 {
                e.fill(Path(ellipseIn: CGRect(x: ball.x - 95, y: ball.y - 95, width: 190, height: 190)),
                       with: .radialGradient(Gradient(colors: [Self.amber.opacity(0.9 * glow), Self.amber.opacity(0)]), center: ball, startRadius: 0, endRadius: 95))
            }
            for (piece, shift) in [(ear.top, up), (ear.middle, p.middle), (ear.lower, 0)] {
                e.draw(Image(nsImage: piece.image), in: piece.rect.offsetBy(dx: -ear.axis.dx * shift, dy: -ear.axis.dy * shift))
            }
            if p.lit > 0.01 { e.fill(Path(ellipseIn: CGRect(x: ball.x - 41, y: ball.y - 41, width: 82, height: 82)), with: .color(Self.amber.opacity(0.6 * p.lit))) }
            if p.waves > 0.01 {
                for (radius, width, shift) in [(104.0, 30.0, 0.0), (166.0, 34.0, 0.25)] {
                    var arc = Path()
                    arc.addRelativeArc(center: ball, radius: radius, startAngle: .degrees(ear.side > 0 ? 145 : -35), delta: .degrees(70))
                    e.stroke(arc, with: .color(wave.opacity(p.waves * pulse(shift))), style: StrokeStyle(lineWidth: width, lineCap: .round))
                }
            }
        }
        c.draw(Image(nsImage: Self.head.image), in: Self.head.rect)
        eyes(c, p, look)
        if p.phones > 0.01 { phones(c, p.phones, pulse) }
    }

    /// A band over the head, between the ears, and a cup on each side where its widest, with sound coming out.
    private func phones(_ c: GraphicsContext, _ on: Double, _ pulse: (Double) -> Double) {
        // The band follows an ellipse just above the head, from the top of one cup to the other. It comes down from above.
        let drop = 120 * (1 - on), centre = CGPoint(x: 507, y: 836 - drop)
        var band = Path()
        band.addLines(stride(from: 198.0, through: 342, by: 3).map { a in
            CGPoint(x: centre.x + 301 * cos(a * .pi / 180), y: centre.y + 280 * sin(a * .pi / 180))
        })
        c.stroke(band, with: .color(Self.coral.opacity(on)), style: StrokeStyle(lineWidth: 34, lineCap: .round, lineJoin: .round))
        for (x, side) in [(206.0, -1.0), (808.0, 1.0)] {
            let cup = CGRect(x: x - 52, y: centre.y - 92, width: 104, height: 184)
            c.fill(Path(roundedRect: cup, cornerRadius: 48), with: .color(Self.coral.opacity(on)))
            // The cushion against the head.
            let pad = CGRect(x: side < 0 ? cup.maxX - 30 : cup.minX + 4, y: cup.minY + 26, width: 26, height: cup.height - 52)
            c.fill(Path(roundedRect: pad, cornerRadius: 13), with: .color(Self.ink.opacity(0.75 * on)))
            for (radius, width, shift) in [(112.0, 26.0, 0.0), (168.0, 30.0, 0.25)] {
                var arc = Path()
                // Aimed a little upward, away from the rounded corners.
                arc.addRelativeArc(center: CGPoint(x: x, y: centre.y), radius: radius, startAngle: .degrees(side < 0 ? 165 : -55), delta: .degrees(70))
                c.stroke(arc, with: .color(wave.opacity(on * pulse(shift))), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
        }
    }

    /// The eyes of the icon: a bar for the lid with half a pupil under it. Wide open, the bar goes up and the pupils are
    /// whole; shut, only the bars are left.
    private func eyes(_ c: GraphicsContext, _ p: Pose, _ look: Double) {
        let centres = [386.0, 636.0]
        func bars(_ y: Double, _ o: Double) {
            for x in centres { c.fill(Path(roundedRect: CGRect(x: x - 78.5, y: y, width: 157, height: 16), cornerRadius: 7), with: .color(Self.ink.opacity(o))) }
        }
        let lazy = (1 - p.wide) * (1 - p.shut)
        if lazy > 0.01 {
            for x in centres {
                var h = c
                let cx = x + 36 * look
                h.clip(to: Path(CGRect(x: cx - 40, y: 754, width: 80, height: 40)))
                h.fill(Path(ellipseIn: CGRect(x: cx - 37.5, y: 716.5, width: 75, height: 75)), with: .color(Self.ink.opacity(lazy)))
            }
            bars(740, lazy)
        }
        if p.wide > 0.01 {
            for x in centres {
                c.fill(Path(ellipseIn: CGRect(x: x - 36, y: 736, width: 72, height: 72)), with: .color(Self.ink.opacity(p.wide)))
                c.fill(Path(ellipseIn: CGRect(x: x + 3, y: 751, width: 18, height: 18)), with: .color(.white.opacity(p.wide)))
            }
            bars(712, p.wide)
        }
        if p.shut > 0.01 { bars(750, p.shut * (1 - p.wide)) }
    }
}

extension AppModel {
    /// What the rabbit does: it puts headphones on while a recording plays, sleeps while the receiver is stopped or paused,
    /// listens when somebody listens live, puts its ears out while a signal is recorded, followed or read, and otherwise
    /// looks around.
    var rabbitMood: RabbitView.Mood {
        if let playing, playing != .live { return .playback }
        return switch mode {
        case .off, .paused: .stop
        case .live: .live
        case .scanning:
            switch activity {
            case .recording, .following, .decoding: .caught
            default: .scan
            }
        }
    }
}
