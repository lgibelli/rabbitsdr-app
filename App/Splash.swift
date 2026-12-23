import SwiftUI

/// What the window shows for a moment when the app opens, and again from About in the app menu: the rabbit waking up on
/// the blue of the icon, the version, the home page and who made it.
struct SplashCard: View {
    var close: () -> Void
    @State private var mood = RabbitView.Mood.stop

    var body: some View {
        VStack(spacing: 0) {
            RabbitView(mood: mood, wave: RabbitView.cream)
                .frame(width: 176, height: 176)
                .background(RabbitView.blue)
                .clipShape(.rect(cornerRadius: 40))
                .padding(.bottom, 18)
            Text(Self.name).font(.system(size: 30, weight: .bold))
            Text("Version \(Self.version)").foregroundStyle(.secondary).padding(.top, 2)
            Link("rabbitsdr.com", destination: URL(string: "https://rabbitsdr.com")!).padding(.top, 14)
            Link("Privacy Policy", destination: Self.privacy).padding(.top, 4)
            Text("By IU1AMD").foregroundStyle(.secondary).padding(.top, 4)
        }
        .padding(.horizontal, 44).padding(.vertical, 32)
        .background(.regularMaterial, in: .rect(cornerRadius: 24))
        .shadow(color: .black.opacity(0.25), radius: 30, y: 12)
        .contentShape(.rect)
        .onTapGesture(perform: close)
        // It wakes up: the ears come out and the tips light up.
        .task { try? await Task.sleep(for: .seconds(0.4)); mood = .caught }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Close", close)
    }

    /// Apple wants it easy to find in the app, so it's also in the Help menu and in Settings.
    static let privacy = URL(string: "https://rabbitsdr.com/privacy")!
    static var name: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "RabbitSDR" }
    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return b.map { "\(v) (\($0))" } ?? v
    }
}

extension View {
    /// The card over the window while `shown` is set. At launch it goes by itself after a few seconds; from About it stays
    /// until clicked or Escape.
    func splash(_ shown: Binding<AppModel.Splash?>) -> some View {
        overlay {
            if let s = shown.wrappedValue {
                ZStack {
                    Color.black.opacity(0.12).ignoresSafeArea().onTapGesture { withAnimation { shown.wrappedValue = nil } }
                    SplashCard { withAnimation { shown.wrappedValue = nil } }
                }
                .transition(.opacity)
                .onKeyPress(.escape) { withAnimation { shown.wrappedValue = nil }; return .handled }
                .task(id: s) {
                    guard s == .launch else { return }
                    try? await Task.sleep(for: .seconds(3.2))
                    if !Task.isCancelled { withAnimation(.easeOut(duration: 0.4)) { shown.wrappedValue = nil } }
                }
            }
        }
    }
}
