import Foundation
#if canImport(CoreText) && !PORTABLE
import CoreText
#endif

/// Writes on the demo's weather map, which is a field of grey points. Places are counted from the upper left corner.
final class DemoPen {
    #if canImport(CoreText) && !PORTABLE
    private let c: CGContext, h: Int
    init?(_ raw: UnsafeMutableRawBufferPointer, width w: Int, height h: Int) {
        guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        self.c = c; self.h = h
    }
    /// `y` is where the letters stand. Around them it gets white.
    func write(_ text: String, _ size: Double, _ x: Double, _ y: Double) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil), .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]))
        let box = CTLineGetBoundsWithOptions(line, [])
        c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: x - 8, y: Double(h) - y - 8, width: box.width + 16, height: size + 8))
        c.textPosition = CGPoint(x: x, y: Double(h) - y); CTLineDraw(line, c)
    }
    func erase(x: Int, y: Int, _ width: Int, _ height: Int) { c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: x, y: h - y - height, width: width, height: height)) }
    func frame(x: Int, y: Int, _ width: Int, _ height: Int, line: Double) { c.setStrokeColor(gray: 0, alpha: 1); c.setLineWidth(line); c.stroke(CGRect(x: x, y: h - y - height, width: width, height: height)) }
    #else
    private let dots: UnsafeMutableRawBufferPointer, w: Int, h: Int
    init?(_ raw: UnsafeMutableRawBufferPointer, width w: Int, height h: Int) {
        guard raw.count == w * h else { return nil }
        dots = raw; self.w = w; self.h = h
    }
    private func fill(_ x: Double, _ y: Double, _ right: Double, _ bottom: Double, _ grey: UInt8) {
        let left = max(0, Int(x.rounded())), end = min(w, Int(right.rounded()))
        guard left < end else { return }
        for j in stride(from: max(0, Int(y.rounded())), to: min(h, Int(bottom.rounded())), by: 1) { for i in left..<end { dots[j * w + i] = grey } }
    }
    /// `y` is where the letters stand. Around them it gets white.
    func write(_ text: String, _ size: Double, _ x: Double, _ y: Double) {
        let dot = size * 0.72 / 7, step = 6 * dot
        fill(x - 8, y - size, x + step * Double(text.count) - dot + 8, y + 8, 255)
        for (k, letter) in text.enumerated() {
            guard let l = DemoLetters.all[letter] else { continue }
            for row in 0..<7 { for column in 0..<5 where l >> (34 - 5 * row - column) & 1 == 1 {
                let left = x + Double(k) * step + Double(column) * dot, top = y - Double(7 - row) * dot
                fill(left, top, left + dot, top + dot, 0)
            } }
        }
    }
    func erase(x: Int, y: Int, _ width: Int, _ height: Int) { fill(Double(x), Double(y), Double(x + width), Double(y + height), 255) }
    func frame(x: Int, y: Int, _ width: Int, _ height: Int, line: Double) {
        let l = Double(x), t = Double(y), r = Double(x + width), b = Double(y + height), half = line / 2
        fill(l - half, t - half, r + half, t + half, 0); fill(l - half, b - half, r + half, b + half, 0)
        fill(l - half, t - half, l + half, b + half, 0); fill(r - half, t - half, r + half, b + half, 0)
    }
    #endif
}

/// Letters of five by seven dots, row by row from the upper left one, which is the highest bit.
enum DemoLetters {
    static let all: [Character: UInt64] = [
        "A": 0x3A31FC631, "B": 0x7A31F463E, "C": 0x3A308422E, "D": 0x7A318C63E, "E": 0x7E10F421F, "F": 0x7E10F4210, "G": 0x3A30BC62E, "H": 0x4631FC631,
        "I": 0x38842108E, "J": 0x1C4210A4C, "K": 0x4654C5251, "L": 0x42108421F, "M": 0x4775AC631, "N": 0x4735ACE31, "O": 0x3A318C62E, "P": 0x7A31F4210,
        "Q": 0x3A318D64D, "R": 0x7A31F5251, "S": 0x3E107043E, "T": 0x7C8421084, "U": 0x46318C62E, "V": 0x46318C544, "W": 0x4631AD771, "X": 0x462A22A31,
        "Y": 0x462A21084, "Z": 0x7C222221F, "0": 0x3A33AE62E, "1": 0x11842108E, "2": 0x3A213221F, "3": 0x78217043E, "4": 0x08CA97C42, "5": 0x7E1E0862E,
        "6": 0x1910F462E, "7": 0x7C2222108, "8": 0x3A317462E, "9": 0x3A317844C, ",": 0x000003088, ".": 0x00000018C, "-": 0x0000F8000
    ]
}
