import Foundation

/// The files the app comes with: lists, words and the trained network.
enum BuiltIn {
    private final class Here {}
    static func url(_ name: String, _ kind: String) -> URL? {
        #if SWIFT_PACKAGE
        return Bundle.module.url(forResource: name, withExtension: kind)
        #else
        // In tests they belong to the bundle of the tests.
        return [Bundle.main, Bundle(for: Here.self)].lazy.compactMap { $0.url(forResource: name, withExtension: kind) }.first
        #endif
    }
}
