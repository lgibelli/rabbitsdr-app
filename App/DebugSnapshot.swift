#if DEBUG
import AppKit

/// With `-snapshot YES`, saves a picture of the window every two seconds to the app's temporary folder,
/// so the interface can be checked without bringing the app to the front. Not part of release builds.
enum DebugSnapshot {
    static func startIfAsked() {
        guard UserDefaults.standard.bool(forKey: "snapshot") else { return }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            for window in NSApp.windows where window.isVisible {
                guard let view = window.contentView?.superview, view.bounds.width > 400, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                let name = window.title.contains("Settings") ? "settings.png" : "window.png"
                try? rep.representation(using: .png, properties: [:])?.write(to: URL.temporaryDirectory.appending(path: name))
                if name == "window.png", let full = own(window) { try? NSBitmapImageRep(cgImage: full).representation(using: .png, properties: [:])?.write(to: URL.temporaryDirectory.appending(path: "screen.png")) }
            }
        }
    }

    /// Maps don't draw themselves into the picture above, so this asks the window server. An app may see its own windows without asking for permission.
    private static func own(_ w: NSWindow) -> CGImage? {
        typealias Take = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(f, to: Take.self)(.null, 1 << 3, UInt32(w.windowNumber), 1 << 0)?.takeRetainedValue()
    }
}
#endif
