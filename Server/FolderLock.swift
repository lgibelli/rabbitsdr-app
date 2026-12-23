import Foundation
#if os(Windows)
import WinSDK
#endif

/// One program at a time keeps its things in a folder. Two would write over each other's lists, and recordings would be lost.
/// The system holds the lock and lets go of it however the program ends. The file stays behind, and alone it means nothing.
final class FolderLock {
    enum Failure: Error, Equatable { case taken, system(String) }
    #if os(Windows)
    private typealias Handle = HANDLE
    #else
    private typealias Handle = Int32
    #endif
    private let handle: Handle

    /// One that is just ending gets `patience` seconds.
    init(_ folder: URL, patience: Double = 1) throws {
        let file = folder.appending(path: "lock").path, limit = Date(timeIntervalSinceNow: patience)
        while true {
            if let h = try Self.take(file) { handle = h; return }
            guard Date() < limit else { throw Failure.taken }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// Nil if another one has it.
    private static func take(_ file: String) throws -> Handle? {
        #if os(Windows)
        // Opened without sharing, so nobody else can open it.
        let (opened, e) = file.withCString(encodedAs: UTF16.self) { p in
            let h = CreateFileW(p, 0xC000_0000, 0, nil, DWORD(OPEN_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
            return (h, GetLastError())
        }
        if let h = opened, h != INVALID_HANDLE_VALUE { return h }
        if e == DWORD(ERROR_SHARING_VIOLATION) { return nil }
        throw Failure.system("Windows error \(e)")
        #else
        // Closed in the programs this one starts, such as the browser, or they would keep the lock.
        let h = open(file, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard h >= 0 else { throw Failure.system(String(cString: strerror(errno))) }
        if flock(h, LOCK_EX | LOCK_NB) == 0 { return h }
        let e = errno
        close(h)
        if e == EWOULDBLOCK || e == EINTR { return nil }
        throw Failure.system(String(cString: strerror(e)))
        #endif
    }

    deinit {
        #if os(Windows)
        CloseHandle(handle)
        #else
        close(handle)
        #endif
    }
}
