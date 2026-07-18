// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MushroomSweeper",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MushroomSweeperCore", targets: ["MushroomSweeperCore"]),
        .executable(name: "MushroomSweeperApp", targets: ["MushroomSweeperApp"]),
    ],
    targets: [
        .binaryTarget(
            name: "GLTFKit2",
            path: "Vendor/GLTFKit2/GLTFKit2.xcframework"
        ),
        .target(name: "MushroomSweeperCore"),
        .target(
            name: "MushroomSweeperCallbackCore",
            linkerSettings: [.linkedFramework("ApplicationServices")]
        ),
        .executableTarget(
            name: "MushroomSweeperApp",
            dependencies: ["MushroomSweeperCore", "MushroomSweeperCallbackCore", "GLTFKit2"],
            resources: [.process("Resources")],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("SceneKit"),
            ]
        ),
        .testTarget(
            name: "MushroomSweeperCoreTests",
            dependencies: ["MushroomSweeperCore", "MushroomSweeperCallbackCore"],
            linkerSettings: [.linkedFramework("ApplicationServices")]
        ),
    ]
)
