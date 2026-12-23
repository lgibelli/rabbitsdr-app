import Foundation
#if os(Windows)
import CTray
import WinSDK

let isSeen = tray_voice(nil) == 1
#endif

func say(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }
func give(up why: String) -> Never {
    #if os(Windows)
    if !isSeen { tray_warn(why); exit(1) }
    #endif
    FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1)
}

let options: Options
do { options = try Options(Array(CommandLine.arguments.dropFirst())) } catch { give(up: "\((error as? Options.Wrong)?.why ?? "\(error)") See rabbitsdr --help.") }
switch options.shows {
case .help: say(Options.help); exit(0)
case .version: say("RabbitSDR \(appVersion)"); exit(0)
case nil: break
}

if let d = options.data { Folders.data = URL(fileURLWithPath: d, isDirectory: true) } else if Folders.usual == nil {
    // On a Mac the app keeps its recordings in a folder that this program must leave alone.
    give(up: "Say where to keep recordings and settings, with --data. On a Mac, better use the app: https://rabbitsdr.com")
}
do { try Folders.make() } catch { give(up: "The folder \(Folders.data.path) can’t be made. \(error.localizedDescription)") }
#if os(Windows)
if !options.demo, options.data == nil, tray_is_second() != 0 { exit(0) }        // the one that runs shows its page
if !isSeen { _ = tray_voice(Folders.data.appending(path: "rabbitsdr.log").path) }
#endif
guard Files.isComplete else { give(up: "The files of the page are missing beside the program. Install it again.") }
/// Before the model, which reads what is in the folder and tidies it. Kept as long as the program runs.
let folderLock: FolderLock
do { folderLock = try FolderLock(Folders.data) } catch FolderLock.Failure.taken {
    give(up: "RabbitSDR is running already with the folder \(Folders.data.path). Open its page, or choose another folder for this one with --data.")
} catch FolderLock.Failure.system(let why) { give(up: "The folder \(Folders.data.path) can’t be locked, and two programs in one folder would lose recordings. Choose another one with --data. \(why)") }

let model = MainActor.assumeIsolated { AppModel(demo: options.demo) }
let site: Site
do { site = try MainActor.assumeIsolated { try Site(model: model, port: options.port, isOpen: options.isOpen, folder: Folders.data) } } catch Socket.Failure.taken {
    give(up: "Port \(options.port) is taken. Is RabbitSDR running already? Otherwise choose another one with --port.")
} catch Socket.Failure.system(let why) { give(up: "The page can’t be served. \(why)") }
MainActor.assumeIsolated { site.start() }

let address = "http://127.0.0.1:\(site.port)/"
say("RabbitSDR \(appVersion) is running. Its page: \(address)")
if options.demo { say("This is the demo: everything in it is invented.") }
if let p = site.door.password {
    say("From other computers and telephones on your network: http://\(ProcessInfo.processInfo.hostName):\(site.port)/")
    say("The password: \(p)")
}
#if os(Windows)
let kept = Folders.data.path.replacingOccurrences(of: "/", with: "\\")
#else
let kept = Folders.data.path
#endif
say("It keeps what it hears in \(kept). Ctrl-C ends it.")
if options.opensBrowser { Browser.open(address) }

/// Finishes what is being recorded, writes down what isn't saved yet, and ends.
@MainActor func finish() {
    site.stop()
    model.end()
    UserDefaults.standard.flush()
    #if os(Windows)
    tray_stop()
    #endif
    exit(0)
}
#if os(Windows)
_ = tray_start("RabbitSDR", address, { DispatchQueue.main.async { MainActor.assumeIsolated { finish() } } })
Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in MainActor.assumeIsolated { tray_says("RabbitSDR\n\(model.status.prefix(100))") } }
SetConsoleCtrlHandler({ _ in
    DispatchQueue.main.async { MainActor.assumeIsolated { finish() } }
    Sleep(10_000)       // Windows ends the program as soon as this returns
    return true
}, true)
#else
signal(SIGPIPE, SIG_IGN)
let ends = [SIGINT, SIGTERM, SIGHUP].map { s in
    signal(s, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: s, queue: .main)
    source.setEventHandler { MainActor.assumeIsolated { finish() } }
    source.resume()
    return source
}
#endif
while true { RunLoop.main.run(mode: .default, before: .distantFuture) }
