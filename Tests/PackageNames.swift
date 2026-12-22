#if SWIFT_PACKAGE
@testable import rabbitsdr

// In the Swift package the core is a module of its own, and Apple has types with these names too.
typealias Category = rabbitsdr.Category
typealias Picture = rabbitsdr.Picture
typealias Scanner = rabbitsdr.Scanner
#endif
