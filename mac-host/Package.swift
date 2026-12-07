// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PokePadHost",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "PokePadHost", targets: ["PokePadHost"])
    ],
    targets: [
        .executableTarget(
            name: "PokePadHost",
            path: "Sources/PokePadHost"
        ),
        .testTarget(
            name: "PokePadHostTests",
            dependencies: ["PokePadHost"],
            path: "Tests/PokePadHostTests"
        )
    ]
)
