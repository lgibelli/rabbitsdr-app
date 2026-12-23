import AppKit

// What the model needs from the system it runs on. The program for Linux and Windows has its own of each, in Server/.

let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

/// Where the app keeps what it hears, and where the demo keeps what it makes up.
enum Folders {
    static let data = URL.applicationSupportDirectory.appending(path: "RabbitSDR"), demo = URL.temporaryDirectory
}

/// macOS slows down apps whose windows can't be seen, and then the receiver would lose samples. The Mac itself may still go to sleep.
final class Awake {
    private var activity: NSObjectProtocol?
    var isOn = false {
        didSet {
            if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
            if isOn { activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Receiving radio signals") }
        }
    }
}

extension AppModel {
    func endWithApp() {
        _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.end() } }
        #if DEBUG
        DebugSnapshot.startIfAsked()
        #endif
    }
    func showLibrary() { NSWorkspace.shared.activateFileViewerSelecting([libraryFolder]) }
}

/// Scrolling picture of the window around the station being listened to, newest line on top.
struct Waterfall {
    static let width = 768, height = 110
    private var pixels = [UInt8](repeating: 0, count: width * height * 4)
    private(set) var image: CGImage?
    private(set) var centre = 0.0

    /// One hue from dark to light, so brightness alone carries strength.
    private static let ramp: [(UInt8, UInt8, UInt8)] = (0..<256).map { i in
        let t = Double(i) / 255
        func mix(_ a: Double, _ b: Double, _ c: Double) -> UInt8 { UInt8(t < 0.5 ? a + (b - a) * t * 2 : b + (c - b) * (t - 0.5) * 2) }
        return (mix(10, 37, 225), mix(22, 125, 240), mix(34, 224, 255))
    }

    mutating func clear() { pixels = [UInt8](repeating: 0, count: Self.width * Self.height * 4); image = nil }

    mutating func add(_ spectrum: [Float], floor: Float, centre: Double) {
        self.centre = centre
        let row = Self.width * 4, per = spectrum.count / Self.width
        pixels.removeLast(row)
        var line = [UInt8](repeating: 255, count: row)
        let skip = (spectrum.count - per * Self.width) / 2
        for x in 0..<Self.width {
            let top = spectrum[(skip + x * per)..<(skip + (x + 1) * per)].max()!
            let c = Self.ramp[max(0, min(255, Int((dB(top / floor) - 3) / 42 * 255)))]
            line[x * 4] = c.0; line[x * 4 + 1] = c.1; line[x * 4 + 2] = c.2
        }
        pixels = line + pixels
        let data = CGDataProvider(data: Data(pixels) as CFData)!
        image = CGImage(width: Self.width, height: Self.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                        provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    /// Width of spectrum the picture shows.
    static let span = Rate.radio * Double(width * (4096 / width)) / 4096
}
