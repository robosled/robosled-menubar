// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "robosled-menubar",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "robosled-menubar", targets: ["RobosledMenubar"]),
    ],
    targets: [
        .target(name: "RobosledKit"),
        .executableTarget(name: "RobosledMenubar", dependencies: ["RobosledKit"]),
        .testTarget(
            name: "RobosledKitTests", dependencies: ["RobosledKit"], resources: [.copy("Fixtures")]),
        .testTarget(
            name: "RobosledMenubarTests", dependencies: ["RobosledMenubar", "RobosledKit"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
