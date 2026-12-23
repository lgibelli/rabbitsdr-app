import Foundation

/// How texts call what the app runs on.
enum ThisComputer {
    #if os(macOS) && !PORTABLE
    static let name = "Mac"
    #else
    static let name = "computer"
    #endif
}

/// A line in the system's log, whatever letters are in it.
func logLine(_ s: String) { NSLog(s.replacingOccurrences(of: "%", with: "%%")) }
