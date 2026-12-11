// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Gecit",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Gecit", targets: ["Gecit"]),
        .executable(name: "gecit-engine", targets: ["gecit-engine"]),
        .executable(name: "gecit-helper", targets: ["gecit-helper"]),
        .executable(name: "gecit-probe", targets: ["gecit-probe"]),
    ],
    targets: [
        .target(name: "GecitCore"),
        .target(name: "GecitAppCore", dependencies: ["GecitCore"]),
        .executableTarget(name: "gecit-engine", dependencies: ["GecitCore"]),
        .executableTarget(name: "gecit-helper", dependencies: ["GecitCore"], linkerSettings: [.linkedFramework("SystemConfiguration"), .linkedFramework("Security")]),
        .executableTarget(name: "Gecit", dependencies: ["GecitAppCore", "GecitCore"]),
        .executableTarget(name: "gecit-probe", dependencies: ["GecitAppCore", "GecitCore"],
                          path: "Tools/Diagnostics", exclude: ["gateway_probe.py", "split_probe.py"]),
        .testTarget(name: "GecitCoreTests", dependencies: ["GecitCore"], swiftSettings: [.swiftLanguageMode(.v6)]),
        .testTarget(name: "GecitAppCoreTests", dependencies: ["GecitAppCore", "GecitCore"], swiftSettings: [.swiftLanguageMode(.v6)]),
    ],
    swiftLanguageModes: [.v5]
)
