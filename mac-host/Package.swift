// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GamePadHost",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "GamePadHost", targets: ["GamePadHost"])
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
        .executableTarget(
            name: "GamePadHost",
            dependencies: ["CBearSSL"],
            path: "Sources/GamePadHost"
        ),
        .testTarget(
            name: "GamePadHostTests",
            dependencies: ["GamePadHost"],
            path: "Tests/GamePadHostTests"
        )
    ]
)
