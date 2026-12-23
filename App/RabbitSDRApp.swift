import SwiftUI

/// Closing the window doesn't end the recording. A click on the Dock icon opens it again.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
}

@main
struct RabbitSDRApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()
    var body: some Scene {
        Window("RabbitSDR", id: "main") {
            ContentView().environment(model)
                .alert("Storage error", isPresented: Binding(get: { model.storageError != nil }, set: { if !$0 { model.storageError = nil } })) {
                    Button("OK") { model.storageError = nil }
                } message: { Text(model.storageError ?? "") }
        }
        .defaultSize(width: 1_280, height: 860)
        .defaultLaunchBehavior(.presented)      // also when it was closed the last time
        .commands {
            CommandGroup(replacing: .appInfo) { Button("About \(SplashCard.name)") { model.splash = .about } }
            // macOS puts an item of its own there, which only says that there is no help.
            CommandGroup(replacing: .help) {
                Link("RabbitSDR Help", destination: URL(string: "https://rabbitsdr.com/support")!)
                Link("Privacy Policy", destination: SplashCard.privacy)
            }
            CommandMenu("Go") {
                ForEach(Array([("Now", AppModel.Page.now), ("Today", .today), ("People Talking", .subject(.people)), ("Bookmarks", .bookmarks), ("All Signals", .everything), ("How It Works", .howItWorks)].enumerated()), id: \.offset) { i, p in
                    Button(p.0) { model.page = p.1 }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                }
            }
            CommandMenu("Receiver") {
                Button(model.running ? "Stop Receiver" : "Start Receiver") { model.toggleReceiver() }.keyboardShortcut("r")
                Button(model.paused ? "Resume Exploring" : "Pause Exploring") { model.togglePause() }.disabled(!model.running)
                Button("Stop Playing") { model.stopPlaying() }.keyboardShortcut(".").disabled(model.playing == nil)
                Divider()
                Picker("Use", selection: $model.preferredReceiver) {
                    Text("Whichever Is Plugged In").tag(Receiver?.none)
                    ForEach(Receiver.allCases) { Text($0.rawValue).tag(Receiver?.some($0)) }
                }
                Button("Open Demo") { model.start(demo: true) }
            }
        }
        Settings { SettingsView().environment(model) }
    }
}

/// A colour for light windows and one for dark ones.
func pair(_ light: Int, _ dark: Int) -> Color {
    func ns(_ v: Int) -> NSColor { NSColor(srgbRed: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1) }
    return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(dark) : ns(light) })
}

extension Category {
    /// Colour-blind-checked palette; every use also carries an icon or a name.
    var color: Color {
        switch self {
        case .radio: pair(0x257DE0, 0x338CED)
        case .ham: pair(0xF47230, 0xE76624)
        case .aircraft: pair(0x00B894, 0x00A888)
        case .cb: pair(0x9A6B00, 0xB88A1E)
        case .digital: pair(0x6A4CE2, 0x9887EF)
        case .image: pair(0xB5174B, 0xD32F2F)
        case .satellite: pair(0xEE7FAC, 0xE24D8B)
        case .beacon: pair(0x008A17, 0x0AAC23)
        case .other: pair(0x7A848B, 0x8E999F)
        }
    }
}
