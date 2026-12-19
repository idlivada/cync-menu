// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CyncMenu",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "CyncKit", targets: ["CyncKit"]),
        .executable(name: "cync-cli", targets: ["CyncCLI"]),
        .executable(name: "CyncMenu", targets: ["CyncMenu"])
    ],
    targets: [
        .target(
            name: "CyncKit",
            path: "Sources/CyncKit"
        ),
        .executableTarget(
            name: "CyncCLI",
            dependencies: ["CyncKit"],
            path: "Sources/CyncCLI"
        ),
        .executableTarget(
            name: "CyncMenu",
            dependencies: ["CyncKit"],
            path: "Sources/CyncMenu"
        ),
        .executableTarget(
            name: "CyncSelfTest",
            dependencies: ["CyncKit"],
            path: "Tests/CyncKitTests"
        )
    ]
)
