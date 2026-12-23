import Foundation
#if canImport(IOKit) && !PORTABLE
import IOKit.ps

/// The power adapter of a Mac with little to do can make noise from 70 to 180 MHz, probably because it works in bursts at
/// light loads. Measured on one MacBook Air M5 with the antenna touching its adapter: 10 dB at 137.9 MHz. One busy core
/// ended it within 0.2 s and takes about 6 W. With the antenna elsewhere the noise was gone, so this may not be needed then.
/// Work at background priority, or with short pauses, isn't enough.
final class BusyCore {
    private var thread: Thread?

    var on: Bool {
        get { thread != nil }
        set {
            guard newValue != on else { return }
            thread?.cancel()
            thread = newValue ? Self.work() : nil
        }
    }
    deinit { thread?.cancel() }

    private static func work() -> Thread {
        let t = Thread {
            var x = 1.0
            while !Thread.current.isCancelled, x > 0 { for _ in 0..<100_000 { x = (x + 1).squareRoot() } }
        }
        t.qualityOfService = .userInteractive
        t.start()
        return t
    }

    static var pluggedIn: Bool { IOPSGetProvidingPowerSourceType(nil)?.takeUnretainedValue() as String? == kIOPMACPowerKey }
}
#else
/// Only the adapters of Macs are known to do that, so elsewhere no core is kept busy.
final class BusyCore {
    var on: Bool { get { false } set {} }
    static var pluggedIn: Bool { false }
}
#endif
