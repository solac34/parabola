// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "parabola",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ParabolaCore", targets: ["ParabolaCore"]),
        .executable(name: "parabola", targets: ["parabola"]),
        .executable(name: "ParabolaApp", targets: ["ParabolaApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
    ],
    targets: [
        // Everything the app and the CLI share: the task file format, the
        // status rules, config, routing, the voice lint and the triage step.
        .target(name: "ParabolaCore", dependencies: ["Yams"]),
        .executableTarget(
            name: "parabola",
            dependencies: [
                "ParabolaCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        // The Mac app. Every action it offers is a call into ParabolaCore.
        .executableTarget(name: "ParabolaApp", dependencies: ["ParabolaCore"]),
        .testTarget(name: "ParabolaCoreTests", dependencies: ["ParabolaCore"]),
    ]
)
