// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MushroomSweeper",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MushroomSweeperCore", targets: ["MushroomSweeperCore"]),
    ],
    targets: [
        .target(name: "MushroomSweeperCore"),
        .target(
            name: "MushroomSweeperCallbackCore",
            linkerSettings: [.linkedFramework("ApplicationServices")]
        ),
        .testTarget(
            name: "MushroomSweeperCoreTests",
            dependencies: ["MushroomSweeperCore", "MushroomSweeperCallbackCore"],
            linkerSettings: [.linkedFramework("ApplicationServices")]
        ),
    ]
)
