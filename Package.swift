// swift-tools-version: 6.0
// The core of RabbitSDR without the Mac app, for Linux and Windows. The Mac app is built from project.yml, not from here.
import PackageDescription

#if os(macOS)
// Here only to try things out: Apple's own frameworks, and the receivers over IOKit as in the app.
let receivers = Target.target(name: "CReceivers", path: ".", exclude: ["App", "Core", "Tests", "Server", "Data", "docs", "scripts", "contrib"],
    sources: ["USB", "Vendor/ft8_lib/ft8"], publicHeadersPath: "Portable/CReceivers/include",
    cSettings: [.headerSearchPath("Vendor/ft8_lib"), .unsafeFlags(["-w"])],
    linkerSettings: [.unsafeFlags(["-L\(Context.packageDirectory)/Vendor/airspyhf"]), .linkedLibrary("airspyhf"), .linkedFramework("IOKit")])
#endif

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
    targets: maths + [
        receivers,
        .executableTarget(name: "rabbitsdr", dependencies: ["CReceivers"] + mathsNeeded, path: ".",
            exclude: ["App", "Tests", "USB", "docs", "scripts", "Portable", "project.yml", "LICENSE", "NOTICE", "README.md", "CHANGELOG.md", "THIRD-PARTY.txt", "release.env.example",
                      "Vendor/ft8_lib", "Vendor/airspyhf", "Vendor/README.md"],
            sources: ["Core", "Server"],
            resources: [.copy("Vendor/dpdfnet/dpdfnet8_8khz.onnx"), .copy("Vendor/ourairports/navaids.tsv"), .copy("Vendor/js8core/jsc-words.lzma"), .copy("Data/satellites.json"), .copy("Data/famous.json")],
            swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals"), .unsafeFlags(["-Xcc", "-DACCELERATE_NEW_LAPACK", "-Xfrontend", "-import-module", "-Xfrontend", "CReceivers"] + mathsFlags)]),
        // The app's own tests. They name the module nowhere, because in Xcode they are compiled together with the core.
        .testTarget(name: "CoreTests", dependencies: ["rabbitsdr", "CReceivers"] + mathsNeeded, path: "Tests",
            swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals"),
                .unsafeFlags(["-Xcc", "-DACCELERATE_NEW_LAPACK", "-Xfrontend", "-import-module", "-Xfrontend", "CReceivers", "-Xfrontend", "-testable-import-module", "-Xfrontend", "rabbitsdr"] + mathsFlags)]),
    ],
    swiftLanguageModes: [.v5]
)
