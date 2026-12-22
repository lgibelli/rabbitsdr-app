// swift-tools-version: 6.0
// Only a trial, to be removed: does this machine have what RabbitSDR needs?
import PackageDescription
#if os(Windows)
let usb = Context.environment["LIBUSB_DIR"] ?? "."
let c: [CSetting] = [.unsafeFlags(["-I\(usb)/include"])], link: [LinkerSetting] = [.unsafeFlags(["-L\(usb)/VS2022/MS64/dll"]), .linkedLibrary("libusb-1.0")]
let swift: [SwiftSetting] = [.unsafeFlags(["-Xcc", "-I\(usb)/include"])]
#else
let c: [CSetting] = [.unsafeFlags(["-I/usr/include/libusb-1.0"])], link: [LinkerSetting] = [.linkedLibrary("usb-1.0")], swift: [SwiftSetting] = []
#endif
let package = Package(name: "trial", targets: [
    .target(name: "CUsb", cSettings: c, linkerSettings: link),
    .executableTarget(name: "trial", dependencies: ["CUsb"], swiftSettings: swift + [.enableUpcomingFeature("BareSlashRegexLiterals")]),
], swiftLanguageModes: [.v5])
