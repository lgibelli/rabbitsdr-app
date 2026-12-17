// Cuts the rabbit of the icon into the pieces that App/Rabbit.swift moves: the head without its eyes, and the three
// sections of each ear. Run it again if the icon changes, then copy the new places it prints into Rabbit.swift:
//   swift -O scripts/rabbit-pieces.swift App/AppIcon.icon/Assets/rabbit-ears.png App
// The ear axes and the joints between the sections were measured on the icon of 15 December 2026.
import AppKit
let src = CommandLine.arguments[1], outDir = CommandLine.arguments[2]
let img = NSImage(contentsOf: URL(fileURLWithPath: src))!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let W = img.width, H = img.height
var px = [UInt8](repeating: 0, count: W * H * 4)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let c0 = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
c0.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
// Straight (not premultiplied) colour, keyed against the blue.
let bg = (r: 0.0, g: 35.0, b: 250.0)
struct P { var r, g, b, a: Double }
func raw(_ x: Int, _ y: Int) -> P { let i = (y * W + x) * 4; let a = Double(px[i + 3]) / 255; return a == 0 ? P(r: 0, g: 0, b: 0, a: 0) : P(r: Double(px[i]) / a, g: Double(px[i + 1]) / a, b: Double(px[i + 2]) / a, a: a) }
func keyed(_ x: Int, _ y: Int) -> P {
    let p = raw(x, y)
    let a = max(0, min(1, (bg.b - bg.r - 18 - (p.b - p.r)) / (bg.b - bg.r - 18)))      // the blue isn't quite even: a margin keeps it out
    if a < 0.02 { return P(r: 0, g: 0, b: 0, a: 0) }
    func un(_ v: Double, _ b: Double) -> Double { max(0, min(255, (v - (1 - a) * b) / a)) }
    return P(r: un(p.r, bg.r), g: un(p.g, bg.g), b: un(p.b, bg.b), a: a * p.a)
}
func isBlue(_ x: Int, _ y: Int) -> Bool { keyed(x, y).a < 0.5 }
// Ears: base point, axis towards the tip, and the normal. The left one; the right one is its mirror about x = 511.
let mid = 511.0
struct Ear { var bx, by, ux, uy: Double; var ball: (Double, Double) }
let earL = Ear(bx: 432.75, by: 560, ux: -0.3511, uy: -0.9363, ball: (284.5, 163.5))
let earR = Ear(bx: 2 * mid - 432.75, by: 560, ux: 0.3511, uy: -0.9363, ball: (2 * mid - 284.5, 163.5))
let t1 = 179.0, t2 = 291.0
func part(_ e: Ear, _ x: Double, _ y: Double) -> Int? {   // 1 lowest, 2 middle, 3 rod and ball
    let dx = x - e.bx, dy = y - e.by, t = dx * e.ux + dy * e.uy, v = dx * -e.uy + dy * e.ux
    let db = ((x - e.ball.0) * (x - e.ball.0) + (y - e.ball.1) * (y - e.ball.1)).squareRoot()
    if db <= 43 { return 3 }
    if t >= t2 { return abs(v) <= 19 ? 3 : nil }
    if t >= t1 { return abs(v) <= 31 ? 2 : nil }
    if t >= -60 { return abs(v) <= 45 ? 1 : nil }
    return nil
}
func warm(_ p: P) -> Bool { p.r - p.b >= 9 && p.r > 170 }
// Layers, 1024 square each, straight colour.
var layers: [String: [P]] = [:]
func layer(_ n: String) -> [P] { layers[n] ?? [P](repeating: P(r: 0, g: 0, b: 0, a: 0), count: W * H) }
var head = layer("head"), ears: [String: [P]] = [:]
for n in ["L1", "L2", "L3", "R1", "R2", "R3"] { ears[n] = layer(n) }
for y in 0..<H { for x in 0..<W {
    let p = keyed(x, y); if p.a == 0 { continue }
    var placed = false
    if y < 620 {
        for (side, e) in [("L", earL), ("R", earR)] {
            if let k = part(e, Double(x), Double(y)), !(k == 1 && warm(p) && y > 520) { ears["\(side)\(k)"]![y * W + x] = p; placed = true; break }
        }
    }
    if !placed && y >= 520 && x > 190 && x < 834 { head[y * W + x] = p }
} }
// Lowest sections reach down behind the head, so that a tilt shows no gap.
for (side, e) in [("L", earL), ("R", earR)] {
    var l = ears["\(side)1"]!
    for vi in -90...90 {
        let v = Double(vi) / 2
        func pt(_ t: Double) -> (Int, Int) { (Int((e.bx + t * e.ux + v * -e.uy).rounded()), Int((e.by + t * e.uy + v * e.ux).rounded())) }
        var tj: Double? = nil
        var t = -60.0
        while t < 120 { let (x, y) = pt(t); if l[y * W + x].a > 0.9 { tj = t; break }; t += 0.5 }
        guard let j = tj else { continue }
        let (sx, sy) = pt(j + 5); let fill = l[sy * W + sx]; if fill.a < 0.9 { continue }
        t = -70; while t < j { let (x, y) = pt(t); if l[y * W + x].a < 0.9 { l[y * W + x] = fill }; t += 0.5 }
    }
    ears["\(side)1"] = l
}
// The eyes leave the head: each row is filled from the skin either side.
for (x0, x1) in [(298, 473), (548, 723)] { for y in 733...798 {
    let a = head[y * W + x0 - 1], b = head[y * W + x1 + 1]
    for x in x0...x1 { let f = Double(x - x0 + 1) / Double(x1 - x0 + 2); head[y * W + x] = P(r: a.r + (b.r - a.r) * f, g: a.g + (b.g - a.g) * f, b: a.b + (b.b - a.b) * f, a: 1) }
} }
// Save each piece cropped, at half size; note where it goes in the 1024 square.
var notes: [String] = []
func save(_ name: String, _ l: [P]) {
    var x0 = W, x1 = 0, y0 = H, y1 = 0
    for y in 0..<H { for x in 0..<W where l[y * W + x].a > 0.01 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
    x0 -= x0 % 2; y0 -= y0 % 2; let w = (x1 - x0 + 2) / 2 * 2, h = (y1 - y0 + 2) / 2 * 2
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    for y in 0..<h { for x in 0..<w where x0 + x < W && y0 + y < H {
        let p = l[(y0 + y) * W + x0 + x], i = (y * w + x) * 4
        buf[i] = UInt8(p.r * p.a); buf[i + 1] = UInt8(p.g * p.a); buf[i + 2] = UInt8(p.b * p.a); buf[i + 3] = UInt8(p.a * 255)
    } }
    let full = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    let half = CGContext(data: nil, width: w / 2, height: h / 2, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    half.interpolationQuality = .high; half.draw(full, in: CGRect(x: 0, y: 0, width: w / 2, height: h / 2))
    let rep = NSBitmapImageRep(cgImage: half.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/rabbit-\(name.lowercased()).png"))
    notes.append("\(name) \(x0) \(y0) \(w) \(h)")
}
save("Head", head)
for n in ["L1", "L2", "L3", "R1", "R2", "R3"] { save("Ear" + n, ears[n]!) }
print(notes.joined(separator: "\n"))
