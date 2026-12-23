import Foundation

/// What was written behind the name of the program.
struct Options: Equatable {
    var demo = false, port = 8073, data: String?, isOpen = false, opensBrowser = true, shows: Shows?
    enum Shows { case help, version }
    struct Wrong: Error, Equatable { let why: String }

    init() {}
    init(_ words: [String]) throws {
        var left = words[...]
        while let w = left.popFirst() {
            // --port 8073 and --port=8073 are the same.
            let halves = w.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init), name = halves[0]
            func value(_ what: String) throws -> String {
                if halves.count > 1 { if !halves[1].isEmpty { return halves[1] } } else if let v = left.popFirst(), !v.hasPrefix("--") { return v }
                throw Wrong(why: "\(name) needs \(what) behind it.")
            }
            if halves.count > 1, !["--port", "--data"].contains(name) { throw Wrong(why: "\(name) takes nothing behind it.") }
            switch name {
            case "--demo": demo = true
            case "--port":
                let v = try value("a number")
                guard let n = Int(v), (1...65_535).contains(n) else { throw Wrong(why: "\(v) is no port. Take a number between 1024 and 65535.") }
                port = n
            case "--data": data = try value("a folder")
            case "--open-to-network": isOpen = true
            case "--no-browser": opensBrowser = false
            case "--version": shows = shows ?? .version
            case "--help", "-h": shows = .help
            default: throw Wrong(why: "\(w) is unknown.")
            }
        }
    }

    static let help = """
        RabbitSDR \(appVersion): an automatic scanner for Airspy HF+ and RTL-SDR receivers.
        It runs beside the antenna, and its page opens in your browser.

        rabbitsdr [--demo] [--port 8073] [--data DIR] [--open-to-network] [--no-browser]

          --demo             A made-up radio world, to try the program without a receiver
          --port NUMBER      Where the page is, 8073 if you say nothing
          --data DIR         Where recordings, messages and settings are kept
          --open-to-network  Others on your network can open the page too, with a password that
                             the program makes and prints. The connection isn’t encrypted, so
                             use it at home and never open it to the internet.
          --no-browser       Don’t open the page at the start
          --version          Says which version this is
          --help             Says this

        Ctrl-C ends it. What is being recorded is finished first.
        """
}

/// Opens the page where there is a desktop to open it on.
enum Browser {
    static func open(_ address: String) {
        let p = Process(), all = ProcessInfo.processInfo.environment
        #if os(Windows)
        p.executableURL = URL(fileURLWithPath: (all["SystemRoot"] ?? "C:\\Windows") + "\\System32\\rundll32.exe")
        p.arguments = ["url.dll,FileProtocolHandler", address]
        #elseif os(macOS)
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = [address]
        #else
        // Over the network or from a service there is no screen here.
        guard all["DISPLAY"] != nil || all["WAYLAND_DISPLAY"] != nil, all["SSH_CONNECTION"] == nil,
              let tool = (all["PATH"] ?? "/usr/bin").split(separator: ":").map({ "\($0)/xdg-open" }).first(where: FileManager.default.isExecutableFile) else { return }
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = [address]
        #endif
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}
