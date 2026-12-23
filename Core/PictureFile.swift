import Foundation
#if canImport(ImageIO) && !PORTABLE
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#endif

// How pictures become files and what can be shown: with Apple's own means on a Mac, with a few lines of ours elsewhere.

#if canImport(ImageIO) && !PORTABLE
/// What the globe is drawn into.
typealias GlobePicture = CGImage

extension Picture {
    /// Writes a PNG that carries its own title and description. False if there is no picture.
    func write(to url: URL, title: String, description: String) throws -> Bool {
        guard let image else { return false }
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(out, image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGTitle: title, kCGImagePropertyPNGDescription: description]] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
        return true
    }

    var image: CGImage? {
        guard let data = CGDataProvider(data: Data(rgb) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: width * 3, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension GlobeCamera {
    /// `points` in the order alpha, red, green, blue, the colours already multiplied by alpha.
    static func image(_ points: inout [UInt32], width: Int, height: Int) -> CGImage? {
        points.withUnsafeMutableBytes { b in
            CGContext(data: b.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4 * width, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
        }
    }
}
#else
typealias GlobePicture = Bitmap

extension Picture {
    /// Writes a PNG that carries its own title and description. False if there is no picture.
    func write(to url: URL, title: String, description: String) throws -> Bool {
        guard let image else { return false }
        try image.png(["Title": title, "Description": description]).write(to: url)
        return true
    }

    var image: Bitmap? { Bitmap(width: width, height: height, kind: .colour, bytes: rgb) }
}

extension GlobeCamera {
    /// `points` in the order alpha, red, green, blue, the colours already multiplied by alpha.
    static func image(_ points: inout [UInt32], width: Int, height: Int) -> Bitmap? {
        var out = [UInt8](repeating: 0, count: 4 * points.count)
        for (i, p) in points.enumerated() where p >> 24 > 0 {
            let a = p >> 24
            for k in 0..<3 { out[4 * i + k] = UInt8(min(255, ((p >> UInt32(16 - 8 * k) & 255) * 255 + a / 2) / a)) }
            out[4 * i + 3] = UInt8(a)
        }
        return Bitmap(width: width, height: height, kind: .colourAndAlpha, bytes: out)
    }
}
#endif
