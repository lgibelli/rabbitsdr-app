// swift-tools-version: 6.0
// The core of RabbitSDR without the Mac app, for Linux and Windows. The Mac app is built from project.yml, not from here.
import PackageDescription

/// RABBITSDR_PORTABLE=1 leaves out Apple's frameworks on a Mac too, so that what Linux and Windows get can be tried and tested here.
let portable: [SwiftSetting] = Context.environment["RABBITSDR_PORTABLE"] == "1" ? [.define("PORTABLE")] : []

#if os(macOS)
// Here only to try things out: Apple's own frameworks, and the receivers over IOKit as in the app.
let receivers = Target.target(name: "CReceivers", path: ".", exclude: ["App", "Core", "Tests", "Server", "Data", "docs", "scripts", "contrib"],
    sources: ["USB", "Vendor/ft8_lib/ft8"], publicHeadersPath: "Portable/CReceivers/include",
    cSettings: [.headerSearchPath("Vendor/ft8_lib"), .unsafeFlags(["-w"])],
    linkerSettings: [.unsafeFlags(["-L\(Context.packageDirectory)/Vendor/airspyhf"]), .linkedLibrary("airspyhf"), .linkedFramework("IOKit")])
#endif

let package = Package(
    name: "rabbitsdr",
    platforms: [.macOS("27.0")],
    targets: [
        receivers,
        .executableTarget(name: "rabbitsdr", dependencies: ["CReceivers"], path: ".",
            exclude: ["App", "Tests", "USB", "docs", "scripts", "Portable", "project.yml", "LICENSE", "NOTICE", "README.md", "CHANGELOG.md", "THIRD-PARTY.txt", "release.env.example",
                      "Vendor/ft8_lib", "Vendor/airspyhf", "Vendor/README.md"],
            sources: ["Core", "Server"],
            resources: [.copy("Vendor/dpdfnet/dpdfnet8_8khz.onnx"), .copy("Vendor/ourairports/navaids.tsv"), .copy("Vendor/js8core/jsc-words.lzma"), .copy("Data/satellites.json"), .copy("Data/famous.json")],
            swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals"), .unsafeFlags(["-Xcc", "-DACCELERATE_NEW_LAPACK", "-Xfrontend", "-import-module", "-Xfrontend", "CReceivers"])] + portable),
        // The app's own tests. They name the module nowhere, because in Xcode they are compiled together with the core.
        .testTarget(name: "CoreTests", dependencies: ["rabbitsdr", "CReceivers"], path: "Tests",
            swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals"),
                .unsafeFlags(["-Xcc", "-DACCELERATE_NEW_LAPACK", "-Xfrontend", "-import-module", "-Xfrontend", "CReceivers", "-Xfrontend", "-testable-import-module", "-Xfrontend", "rabbitsdr"])] + portable),
    ],
    swiftLanguageModes: [.v5]
)
