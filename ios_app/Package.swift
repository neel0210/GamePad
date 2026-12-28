// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GamePadCore",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(name: "GamePadCore", targets: ["GamePadCore"]),
        .library(name: "GamePadHostKit", targets: ["GamePadHost"]),
        .executable(name: "GamePadHost", targets: ["GamePadHostCLI"])
    ],
    targets: [
        .target(
            name: "CBearSSL",
            path: "Sources/CBearSSL",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("."),
                .headerSearchPath("inc"),
            ]
        ),
        .target(
            name: "GamePadCore",
            dependencies: ["CBearSSL"],
            path: "Sources/GamePadCore"
        ),
        .target(
            name: "GamePadHost",
            dependencies: ["CBearSSL"],
            path: "Sources/GamePadHost"
        ),
        .executableTarget(
            name: "GamePadHostCLI",
            dependencies: ["GamePadHost"],
            path: "Sources/GamePadHostCLI"
        ),
        .testTarget(
            name: "GamePadCoreTests",
            dependencies: ["GamePadCore"],
            path: "Tests/GamePadCoreTests"
        ),
        .testTarget(
            name: "GamePadHostTests",
            dependencies: ["GamePadHost"],
            path: "Tests/GamePadHostTests"
        )
    ]
)
