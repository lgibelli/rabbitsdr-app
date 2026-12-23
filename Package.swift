// swift-tools-version: 6.0
// The core of RabbitSDR without the Mac app, for Linux and Windows. The Mac app is built from project.yml, not from here.
import PackageDescription

// RABBITSDR_LIBUSB=1 uses libusb on a Mac too, to try that out. RABBITSDR_LIBUSB=fake uses a made-up libusb on any system,
// so that the tests can plug receivers in and out.
let asked = Context.environment["RABBITSDR_LIBUSB"] ?? ""
#if os(macOS)
let libusb = !asked.isEmpty && asked != "0"
#else
let libusb = true
#endif
let fake = asked == "fake"
let elsewhere = ["App", "Core", "Tests", "Server", "Data", "docs", "scripts", "contrib", "packaging"]

// The receivers and other C code. On a Mac Apple's IOKit reaches the receivers, as in the app, and libairspyhf comes compiled.
// Elsewhere it's libusb, which is only linked, never compiled in, because of its licence.
let receivers: [Target]
if !libusb {
    receivers = [.target(name: "CReceivers", path: ".", exclude: elsewhere,
        sources: ["USB", "Vendor/ft8_lib/ft8"], publicHeadersPath: "Portable/CReceivers/include",
        cSettings: [.headerSearchPath("Vendor/ft8_lib"), .unsafeFlags(["-w"])],
        linkerSettings: [.unsafeFlags(["-L\(Context.packageDirectory)/Vendor/airspyhf"]), .linkedLibrary("airspyhf"), .linkedFramework("IOKit")])]
} else {
    var settings: [CSetting] = [.headerSearchPath("Vendor/ft8_lib"), .define("RABBITSDR_LIBUSB"), .define("STATIC_AIRSPYHFPLUS"), .unsafeFlags(["-w"])]
    var links: [LinkerSetting] = [.linkedLibrary("m", .when(platforms: [.linux]))]
    #if os(Windows)
    // The folder of libusb's own release for Windows, or one of vcpkg's. The program needs libusb-1.0.dll beside it.
    guard let folder = Context.environment["LIBUSB_DIR"] else { fatalError("Unpack libusb's release for Windows and set LIBUSB_DIR to that folder. See docs/windows-usb.md.") }
    #if arch(arm64)
    let machine = ["ARM64", "MS-ARM64"]
    #else
    let machine = ["MS64", "x64"]
    #endif
    let places = ["lib"] + ["VS2022", "VS2019", "VS2017", "VS2015"].flatMap { v in machine.map { "\(v)/\($0)/dll" } }
    settings += [.headerSearchPath("Portable/CReceivers/windows"), .unsafeFlags(["-I\(folder)/include", "-I\(folder)/include/libusb-1.0", "-include", "\(Context.packageDirectory)/Portable/CReceivers/windows/missing.h"])]
    links += [.unsafeFlags(places.map { "-L\(folder)/\($0)" }), .linkedLibrary("libusb-1.0")]
    let system: [Target] = []
    #else
    let system: [Target] = [.systemLibrary(name: "CLibUSB", path: "Portable/CLibUSB", pkgConfig: "libusb-1.0", providers: [.apt(["libusb-1.0-0-dev"]), .brew(["libusb"])])]
    #endif
    if fake { settings.append(.define("RABBITSDR_FAKE_USB")) }
    receivers = system + [.target(name: "CReceivers", dependencies: system.map { .target(name: $0.name) }, path: ".", exclude: elsewhere,
        sources: ["USB/rtl_usb_libusb.c", "USB/airspy_libusb.c", "USB/receivers_libusb.c", "Vendor/airspyhf/src/iqbalancer.c", "Vendor/ft8_lib/ft8"]
            + (fake ? ["Portable/CReceivers/test/fake_libusb.c"] : []),
        publicHeadersPath: "Portable/CReceivers/include", cSettings: settings, linkerSettings: links)]
}
let choices: [SwiftSetting] = (libusb ? [.define("RABBITSDR_LIBUSB")] : []) + (fake ? [.define("RABBITSDR_FAKE_USB"), .unsafeFlags(["-Xcc", "-DRABBITSDR_FAKE_USB"])] : [])

// The maths functions of Apple's Accelerate, for the systems that don't have it. On a Mac they have another name and only their
// own tests use them, unless RABBITSDR_PORTABLE_MATHS=1 is set: then `import Accelerate` means them everywhere.
#if os(macOS)
let mathsName = "PortableMaths", mathsIsOurs = Context.environment["RABBITSDR_PORTABLE_MATHS"] == "1"
let mathsFlags = mathsIsOurs ? ["-module-alias", "Accelerate=PortableMaths"] : []
#else
let mathsName = "Accelerate", mathsIsOurs = true, mathsFlags: [String] = []
#endif
let mathsNeeded: [Target.Dependency] = mathsIsOurs ? [.target(name: mathsName)] : []
let maths: [Target] = [
    // With -O3 whatever the build, because otherwise Xcode's tools make the code small instead of fast.
    .target(name: "PortableKernels", path: "Portable/Accelerate/Kernels", cSettings: [.unsafeFlags(["-O3"])], linkerSettings: [.linkedLibrary("m", .when(platforms: [.linux]))]),
    .target(name: mathsName, dependencies: ["PortableKernels"], path: "Portable/Accelerate/Swift"),
    .testTarget(name: "MathsTests", dependencies: [.target(name: mathsName)], path: "Portable/Accelerate/Tests"),
]

let package = Package(
    name: "rabbitsdr",
    platforms: [.macOS("27.0")],
    targets: maths + receivers + [
        .executableTarget(name: "rabbitsdr", dependencies: ["CReceivers"] + mathsNeeded, path: ".",
            exclude: ["App", "Tests", "USB", "docs", "scripts", "contrib", "packaging", "Portable", "project.yml", "LICENSE", "NOTICE", "README.md", "CHANGELOG.md", "THIRD-PARTY.txt", "release.env.example",
                      "Vendor/ft8_lib", "Vendor/airspyhf", "Vendor/README.md"],
            sources: ["Core", "Server"],
            resources: [.copy("Vendor/dpdfnet/dpdfnet8_8khz.onnx"), .copy("Vendor/ourairports/navaids.tsv"), .copy("Vendor/js8core/jsc-words.lzma"), .copy("Data/satellites.json"), .copy("Data/famous.json")],
            swiftSettings: choices + [.enableUpcomingFeature("BareSlashRegexLiterals"), .unsafeFlags(["-Xcc", "-DACCELERATE_NEW_LAPACK", "-Xfrontend", "-import-module", "-Xfrontend", "CReceivers"] + mathsFlags)]),
        // The app's own tests. They name the module nowhere, because in Xcode they are compiled together with the core.
        .testTarget(name: "CoreTests", dependencies: ["rabbitsdr", "CReceivers"] + mathsNeeded, path: "Tests",
            swiftSettings: choices + [.enableUpcomingFeature("BareSlashRegexLiterals"),
                .unsafeFlags(["-Xcc", "-DACCELERATE_NEW_LAPACK", "-Xfrontend", "-import-module", "-Xfrontend", "CReceivers", "-Xfrontend", "-testable-import-module", "-Xfrontend", "rabbitsdr"] + mathsFlags)]),
    ],
    swiftLanguageModes: [.v5]
)
