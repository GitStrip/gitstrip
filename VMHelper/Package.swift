// swift-tools-version: 6.2
// GitStrip's built-in sandbox: a small helper that runs a cleaned project in its own Linux virtual
// machine with Apple's Containerization framework, so no container tool has to be installed.
// It is a separate package so that the app itself keeps running on macOS 14 and the
// command-line scanner still builds on Linux; the app offers the built-in sandbox on macOS 26 or later.
import PackageDescription

let package = Package(
    name: "gitstrip-vm",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(url: "https://github.com/apple/containerization.git", exact: "0.60.1"),
    ],
    targets: [
        .executableTarget(
            name: "gitstrip-vm",
            dependencies: [
                .product(name: "Containerization", package: "containerization"),
                .product(name: "ContainerizationOCI", package: "containerization"),
                .product(name: "ContainerizationOS", package: "containerization"),
                .product(name: "ContainerizationExtras", package: "containerization"),
            ]
        ),
    ]
)
