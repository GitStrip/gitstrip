// swift-tools-version:5.10
import PackageDescription

// The Mac app needs macOS. The scanner (gitstrip-scan) also builds on Linux, where swift-crypto
// stands in for CryptoKit: swift build --product gitstrip-scan
#if os(Linux)
let dependencies: [Package.Dependency] = [.package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0")]
let coreDependencies: [Target.Dependency] = [.product(name: "Crypto", package: "swift-crypto")]
let appDependencies: [Target.Dependency] = ["GitStripCore"]
#else
// Sparkle installs updates: each one is checked against GitStrip's EdDSA key and Developer ID signature.
let dependencies: [Package.Dependency] = [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")]
let coreDependencies: [Target.Dependency] = []
let appDependencies: [Target.Dependency] = ["GitStripCore", .product(name: "Sparkle", package: "Sparkle")]
#endif

let package = Package(
    name: "GitStrip",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "GitStrip", targets: ["GitStrip"]),
        .executable(name: "gitstrip-scan", targets: ["gitstrip-scan"]),
        .library(name: "GitStripCore", targets: ["GitStripCore"]),
    ],
    dependencies: dependencies,
    targets: [
        // Scanning, risk analysis, stripping and archive handling. No UI.
        .target(name: "GitStripCore", dependencies: coreDependencies),
        // The drag-and-drop macOS app.
        .executableTarget(name: "GitStrip", dependencies: appDependencies,
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        // Command-line scanner, handy for scripting and for checking the fixtures.
        .executableTarget(name: "gitstrip-scan", dependencies: ["GitStripCore"]),
        .testTarget(name: "GitStripCoreTests", dependencies: ["GitStripCore"]),
    ]
)
